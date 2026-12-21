import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'errors.dart';
import 'script_project.dart';
import 'translator.dart';

/// 补丁协议版本（运行时按主版本兼容；1.1 起清单含 `modules` 全量模块表）。
const String kProtocolVersion = '1.1';

/// 生成器版本标识。
const String kGeneratorVersion = 'dynamic_flame_generator 0.1.0';

/// 入口脚本产物记录（`manifest.json` 的 `scripts[]`）。
class ScriptArtifact {
  final String id;
  final String entry;

  /// 入口模块的相对路径（posix），如 `shooter_scene.js` 或 `scenes/main.js`。
  final String file;
  final String sha256;
  final int size;
  final String source;

  const ScriptArtifact({
    required this.id,
    required this.entry,
    required this.file,
    required this.sha256,
    required this.size,
    required this.source,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'entry': entry,
        'file': file,
        'sha256': sha256,
        'size': size,
      };
}

/// 一个 JS 模块产物（`manifest.json` 的 `modules[]`，含入口模块、依赖模块与
/// `flame.js` / `runtime.js` 与宿主 `packages/*.js`），运行时按此表拉取、校验并供模块加载器解析相对 import。
class ModuleArtifact {
  final String path;
  final String sha256;
  final int size;

  const ModuleArtifact({
    required this.path,
    required this.sha256,
    required this.size,
  });

  Map<String, dynamic> toJson() => {
        'path': path,
        'sha256': sha256,
        'size': size,
      };
}

/// 宿主工程 `js/` 下的三方库 JS 模块：构建时原样拷贝到补丁 `packages/` 下。
///
/// 文件名即模块名（`js/flame_svg.js` → `packages/flame_svg.js`），模块导出的
/// 类名（`export class SvgComponent`）登记为「宿主维护的三方类」：脚本引用该
/// 类时生成 `import { SvgComponent } from '.../packages/flame_svg.js'`，
/// 生成器不再把它发射进 `flame.js`。
class _ThirdPartyModule {
  final String path;
  final String source;
  final String content;
  final Set<String> exportedClasses;

  const _ThirdPartyModule({
    required this.path,
    required this.source,
    required this.content,
    required this.exportedClasses,
  });
}

class PatchBuildResult {
  final String buildId;
  final String outDir;
  final String manifestPath;
  final List<ScriptArtifact> scripts;
  final List<ModuleArtifact> modules;

  /// 本次构建打出的补丁 zip（默认在产物目录同级，`<outDir>.zip`）。
  final String zipPath;
  final int zipSize;
  final String zipSha256;

  const PatchBuildResult({
    required this.buildId,
    required this.outDir,
    required this.manifestPath,
    required this.scripts,
    required this.modules,
    required this.zipPath,
    required this.zipSize,
    required this.zipSha256,
  });
}

/// 构建补丁：扫描 srcDir 中所有 `@PatchEntry` 入口，把**每个可达 Dart 源文件**
/// 翻译成一个同名 JS 模块（镜像目录结构），写出全部模块与 `manifest.json`。
///
/// 产物布局示例（入口 `shooter_scene.dart` import `model/entities.dart`）：
/// ```
/// outDir/
///   manifest.json      # scripts[] 入口表 + modules[] 全量模块表（path/sha256/size）
///   runtime.js         # 自定义框架类（GameScript / Input / Hud / View / Stage）
///   flame.js           # Flame 对象代理类（World / Component / PositionComponent / ShapeComponent）
///   shooter_scene.js   # import { Bullet } from './model/entities.js';
///   model/entities.js  # export class Bullet / Enemy
/// ```
class PatchBuilder {
  static Future<PatchBuildResult> build({
    required String srcDir,
    required String outDir,
    String? zipPath,
    String? jsDir,
  }) async {
    final project = await ScriptProject.create(srcDir);
    try {
      return await _buildWithProject(project, outDir, zipPath, jsDir);
    } finally {
      project.dispose();
    }
  }

  /// 解析三方库 JS 目录：显式传入优先；未传入时若 `<srcDir 的父目录>/js`
  /// 存在则自动使用（`example/lib` → `example/js`）。
  static String? _resolveJsDir(String srcAbs, String? jsDir) {
    if (jsDir != null) {
      final abs = p.normalize(p.absolute(jsDir));
      if (!Directory(abs).existsSync()) {
        throw TranslationException('三方库 JS 目录不存在：$abs', file: abs);
      }
      return abs;
    }
    final inferred = p.join(p.dirname(srcAbs), 'js');
    if (Directory(inferred).existsSync()) return inferred;
    return null;
  }

  /// 读取宿主维护的三方库 JS：原样保留内容，并静态扫描 `export class X`。
  static List<_ThirdPartyModule> _loadThirdPartyModules(String? jsDir) {
    if (jsDir == null) return const [];
    final root = Directory(jsDir);
    final files = root
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((f) => f.path.endsWith('.js'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    final out = <_ThirdPartyModule>[];
    final exportClass = RegExp(r'\bexport\s+class\s+([A-Za-z_$][A-Za-z0-9_$]*)');
    for (final f in files) {
      final rel = p.posix.joinAll(
        p.split(p.relative(f.path, from: root.path)).map((s) => s),
      );
      final modulePath = p.posix.join('packages', rel);
      final content = f.readAsStringSync();
      final classes = <String>{
        for (final m in exportClass.allMatches(content))
          if (!m.group(1)!.startsWith('_')) m.group(1)!,
      };
      out.add(_ThirdPartyModule(
        path: modulePath.replaceAll(r'\', '/'),
        source: rel.replaceAll(r'\', '/'),
        content: content,
        exportedClasses: classes,
      ));
    }
    return out;
  }

  static Future<PatchBuildResult> _buildWithProject(
    ScriptProject project,
    String outDir,
    String? zipPath,
    String? jsDir,
  ) async {
    final entries = await project.findEntries();
    if (entries.isEmpty) {
      throw TranslationException(
        '未找到 @PatchEntry 入口类（脚本需继承 GameScript 并标注 @PatchEntry）',
        file: project.srcDir,
      );
    }
    final seenIds = <String>{};
    for (final e in entries) {
      if (!seenIds.add(e.scriptId)) {
        throw TranslationException(
          '脚本 id 冲突：${e.scriptId}（类名 ${e.className}）',
          file: e.path,
        );
      }
    }

    final outAbs = p.normalize(p.absolute(outDir));
    Directory(outAbs).createSync(recursive: true);

    // 宿主维护的三方库 JS（`example/js/*.js` → `patch/packages/*.js`）：
    // 原样拷贝；导出类登记为三方类，脚本引用时改为 import 对应模块。
    final thirdPartyModules = _loadThirdPartyModules(
      _resolveJsDir(project.srcDir, jsDir),
    );
    final thirdPartyClasses = <String, String>{};
    final thirdPartyContents = <String, String>{};
    for (final m in thirdPartyModules) {
      if (thirdPartyContents.containsKey(m.path)) {
        throw TranslationException('三方库 JS 模块路径冲突：${m.path}', file: m.source);
      }
      thirdPartyContents[m.path] = m.content;
      for (final cls in m.exportedClasses) {
        final existing = thirdPartyClasses[cls];
        if (existing != null && existing != m.path) {
          throw TranslationException(
            '三方库 JS 导出类名冲突：$cls（${existing} 与 ${m.path}）',
            file: m.source,
          );
        }
        thirdPartyClasses[cls] = m.path;
      }
    }

    // 1) 从所有入口出发，沿 import / export 收集可达的脚本源文件。
    final reachable = await _collectReachable(project, entries);

    // 2) 每个源文件 → 一个模块（相对路径镜像，.dart → .js）。
    final outputs = <String, ModuleOutput>{};
    final apiClasses = <String, ClassElement>{};
    for (final sourcePath in reachable.toList()..sort()) {
      final translator = ModuleTranslator(
        project: project,
        path: sourcePath,
        thirdPartyClasses: thirdPartyClasses,
      );
      final output = await translator.translate();
      if (kReservedModules.contains(output.path)) {
        throw TranslationException(
          '源文件 $sourcePath 的模块路径与保留模块冲突（${output.path}），请改名',
          file: sourcePath,
        );
      }
      if (outputs.containsKey(output.path)) {
        throw TranslationException(
          '模块路径冲突：${output.path}（来自 $sourcePath）',
          file: sourcePath,
        );
      }
      if (thirdPartyContents.containsKey(output.path)) {
        throw TranslationException(
          '脚本模块 ${output.path} 与三方库 JS 产物路径冲突（packages/ 保留给宿主 js/ 目录）',
          file: sourcePath,
        );
      }
      outputs[output.path] = output;
      translator.apiClassesUsed.forEach((name, el) {
        apiClasses.putIfAbsent(name, () => el);
      });
    }

    // 3) 被引用的能力类按归属拆成两个补丁根模块：
    //    - runtime.js：自定义框架类（GameScript / Input / Hud / View / Stage）；
    //    - flame.js  ：Flame 对象代理（World / Component / PositionComponent / ShapeComponent）；
    //    宿主 js/ 提供的三方类不在此发射（只沿父类链补齐它们依赖的内建能力类）。
    if (apiClasses.isNotEmpty) {
      final externalClasses = thirdPartyClasses.keys.toSet();
      for (final module in const [kRuntimeModule, kFlameModule]) {
        final js = ModuleTranslator.renderCoreModule(
          project: project,
          module: module,
          classes: apiClasses,
          externalClasses: externalClasses,
        );
        if (js != null) {
          outputs[module] = ModuleOutput(
            path: module,
            source: module == kFlameModule
                ? 'package:dynamic_flame_script/flame.dart'
                : 'package:dynamic_flame_script (runtime.js)',
            js: js,
          );
        }
      }
    }

    // 4) 清理上一轮清单登记过、本轮不再产出的旧模块（含旧协议 scripts[].file）。
    final manifestPath = p.join(outAbs, 'manifest.json');
    final manifestFile = File(manifestPath);
    if (manifestFile.existsSync()) {
      _cleanupStaleModules(outAbs, manifestFile);
    }

    // 5) 写出所有模块（生成模块 + 原样拷贝的三方库 JS；先写临时文件再原子改名）。
    final allJs = <String, String>{
      for (final e in outputs.entries) e.key: e.value.js,
      ...thirdPartyContents,
    };
    final modulePaths = allJs.keys.toList()..sort();
    final modules = <ModuleArtifact>[];
    final moduleSha = <String, String>{};
    final moduleSize = <String, int>{};
    for (final relPath in modulePaths) {
      final js = allJs[relPath]!;
      final target = File(p.joinAll([outAbs, ...p.posix.split(relPath)]));
      target.parent.createSync(recursive: true);
      final tmp = File('${target.path}.tmp');
      tmp.writeAsStringSync(js, flush: true);
      tmp.renameSync(target.path);
      final bytes = utf8.encode(js);
      final sha = sha256.convert(bytes).toString();
      moduleSha[relPath] = sha;
      moduleSize[relPath] = bytes.length;
      modules.add(ModuleArtifact(path: relPath, sha256: sha, size: bytes.length));
    }

    // 6) 入口记录：file 指向入口模块（必须在 modules 表里）。
    ScriptArtifact modulePathOfEntry(EntryClass entry) {
      final rel = p.posix.joinAll(p.split(p.relative(entry.path, from: project.srcDir)));
      final file = rel.replaceAll(RegExp(r'\.dart$'), '.js');
      return ScriptArtifact(
        id: entry.scriptId,
        entry: entry.className,
        file: file,
        sha256: moduleSha[file] ?? '',
        size: moduleSize[file] ?? 0,
        source: rel,
      );
    }

    final artifacts = <ScriptArtifact>[
      for (final entry in entries) modulePathOfEntry(entry),
    ];
    for (final a in artifacts) {
      if (a.sha256.isEmpty) {
        throw TranslationException(
          '入口 ${a.id} 的模块 ${a.file} 未产出（入口类所在文件不可达）',
          file: a.source,
        );
      }
    }

    final fingerprint =
        modules.map((m) => '${m.path}:${m.sha256}').join('|');
    final buildId =
        sha256.convert(utf8.encode('$kProtocolVersion|$fingerprint')).toString().substring(0, 12);

    final manifest = <String, dynamic>{
      'protocol': kProtocolVersion,
      'buildId': buildId,
      'generator': kGeneratorVersion,
      'scripts': artifacts.map((a) => a.toJson()).toList(),
      'modules': modules.map((m) => m.toJson()).toList(),
    };
    final manifestJson = const JsonEncoder.withIndent('  ').convert(manifest);
    final tmpManifest = File('$manifestPath.tmp');
    tmpManifest.writeAsStringSync(manifestJson, flush: true);
    tmpManifest.renameSync(manifestPath);

    // 7) 把本次补丁目录打成一个 zip（供服务端 / CDN 直接下发；条目按路径排序保证字节稳定）。
    final zipAbs = p.normalize(p.absolute(zipPath ?? '$outAbs.zip'));
    Directory(p.dirname(zipAbs)).createSync(recursive: true);
    final archive = Archive();
    final zipEntries = <String, List<int>>{
      'manifest.json': utf8.encode(manifestJson),
      for (final relPath in modulePaths) relPath: utf8.encode(allJs[relPath]!),
    };
    for (final relPath in zipEntries.keys.toList()..sort()) {
      final bytes = zipEntries[relPath]!;
      archive.addFile(ArchiveFile(relPath, bytes.length, bytes));
    }
    final encoded = ZipEncoder().encode(archive);
    if (encoded == null) {
      throw TranslationException('补丁 zip 编码失败', file: zipAbs);
    }
    final tmpZip = File('$zipAbs.tmp');
    tmpZip.writeAsBytesSync(encoded, flush: true);
    tmpZip.renameSync(zipAbs);
    final zipBytes = File(zipAbs).readAsBytesSync();

    return PatchBuildResult(
      buildId: buildId,
      outDir: outAbs,
      manifestPath: manifestPath,
      scripts: artifacts,
      modules: modules,
      zipPath: zipAbs,
      zipSize: zipBytes.length,
      zipSha256: sha256.convert(zipBytes).toString(),
    );
  }

  /// 删除上一轮 manifest 登记过的旧模块文件（路径必须安全地落在 outDir 内）。
  static void _cleanupStaleModules(String outAbs, File manifestFile) {
    try {
      final old = jsonDecode(manifestFile.readAsStringSync());
      final stale = <String>{};
      if (old is Map) {
        for (final m in (old['modules'] as List? ?? const [])) {
          if (m is Map && m['path'] is String) stale.add(m['path'] as String);
        }
        for (final s in (old['scripts'] as List? ?? const [])) {
          if (s is Map && s['file'] is String) stale.add(s['file'] as String);
        }
      }
      for (final rel in stale) {
        if (rel.isEmpty || rel == 'manifest.json') continue;
        if (p.posix.isAbsolute(rel)) continue;
        if (p.posix.split(rel).contains('..')) continue;
        final f = File(p.joinAll([outAbs, ...p.posix.split(rel)]));
        if (f.existsSync()) {
          f.deleteSync();
          // 顺手清理因模块迁移而变空的子目录（停留在 outAbs 内）。
          var dir = f.parent;
          while (p.isWithin(outAbs, dir.path) && dir.existsSync() && dir.listSync().isEmpty) {
            dir.deleteSync();
            dir = dir.parent;
          }
        }
      }
    } catch (_) {
      // 旧清单损坏则忽略，直接覆盖。
    }
  }

  /// 从入口文件出发，沿 import / export 指令收集脚本目录内可达的源文件。
  ///
  /// 只收集 `srcDir` 内的文件；不合法的 import 由 [ModuleTranslator] 在翻译
  /// 对应文件时带源码位置报错。
  static Future<Set<String>> _collectReachable(
    ScriptProject project,
    List<EntryClass> entries,
  ) async {
    final seen = <String>{};
    final queue = <String>[
      for (final e in entries) p.normalize(p.absolute(e.path)),
    ];
    while (queue.isNotEmpty) {
      final sourcePath = queue.removeLast();
      if (!seen.add(sourcePath)) continue;
      final ResolvedUnitResult unit = await project.resolve(sourcePath);
      for (final d in unit.unit.directives) {
        String? target;
        if (d is ImportDirective) {
          target = d.libraryImport?.importedLibrary?.firstFragment.source.fullName;
        } else if (d is ExportDirective) {
          target = d.libraryExport?.exportedLibrary?.firstFragment.source.fullName;
        }
        if (target == null) continue;
        final abs = p.normalize(target);
        if (project.isInside(abs)) queue.add(abs);
      }
    }
    return seen;
  }
}