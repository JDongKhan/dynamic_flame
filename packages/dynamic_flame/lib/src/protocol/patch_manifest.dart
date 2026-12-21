import 'dart:convert';

/// 运行时支持的补丁协议版本。补丁 manifest 的 `protocol` 主版本必须一致。
///
/// - `1.0`：`scripts[]` 单文件脚本（内联全部本地 import）；
/// - `1.1`：一个 Dart 源文件 = 一个 JS 模块，清单新增 `modules[]` 全量模块表，
///   模块之间用相对 `import { A } from './rel.js'` / `export { A } from './rel.js'`
///   关联。运行时按主版本 `1` 兼容两者（1.0 清单按 `scripts[].file` 推导模块表）。
const String kRuntimeProtocolVersion = '1.1';

/// 补丁清单 / 包格式错误（协议不兼容、校验失败、字段缺失等）。
class PatchFormatException implements Exception {
  final String message;
  const PatchFormatException(this.message);

  @override
  String toString() => 'PatchFormatException: $message';
}

/// 校验模块相对路径：posix、相对路径、无 `..` / `.` 段、以 `.js` 结尾。
String validateModulePath(String path, {String where = 'manifest'}) {
  if (path.isEmpty || path.contains('\\') || path.startsWith('/')) {
    throw PatchFormatException('$where 模块路径不合法: "$path"');
  }
  final segments = path.split('/');
  for (final seg in segments) {
    if (seg.isEmpty || seg == '.' || seg == '..') {
      throw PatchFormatException('$where 模块路径不合法: "$path"');
    }
  }
  if (!path.endsWith('.js')) {
    throw PatchFormatException('$where 模块路径必须以 .js 结尾: "$path"');
  }
  return path;
}

class ScriptEntry {
  final String id;
  final String entry;

  /// 入口模块的相对路径（posix，如 `shooter_scene.js` / `scenes/main.js`）。
  final String file;
  final String sha256;
  final int size;

  const ScriptEntry({
    required this.id,
    required this.entry,
    required this.file,
    required this.sha256,
    required this.size,
  });

  factory ScriptEntry.fromJson(Map<String, dynamic> json) {
    String reqString(String key) {
      final v = json[key];
      if (v is! String || v.isEmpty) {
        throw PatchFormatException('manifest.scripts[] 字段 "$key" 缺失或类型错误');
      }
      return v;
    }

    final size = json['size'];
    if (size is! int) {
      throw const PatchFormatException('manifest.scripts[] 字段 "size" 缺失或类型错误');
    }
    return ScriptEntry(
      id: reqString('id'),
      entry: reqString('entry'),
      file: validateModulePath(reqString('file'), where: 'manifest.scripts[]'),
      sha256: reqString('sha256'),
      size: size,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'entry': entry,
        'file': file,
        'sha256': sha256,
        'size': size,
      };
}

/// 补丁中的一个 JS 模块（`manifest.json` 的 `modules[]`）。
class ModuleEntry {
  final String path;
  final String sha256;
  final int size;

  const ModuleEntry({
    required this.path,
    required this.sha256,
    required this.size,
  });

  factory ModuleEntry.fromJson(Map<String, dynamic> json) {
    final path = json['path'];
    final sha = json['sha256'];
    final size = json['size'];
    if (path is! String || path.isEmpty) {
      throw const PatchFormatException('manifest.modules[] 字段 "path" 缺失或类型错误');
    }
    if (sha is! String || sha.isEmpty) {
      throw const PatchFormatException('manifest.modules[] 字段 "sha256" 缺失或类型错误');
    }
    if (size is! int) {
      throw const PatchFormatException('manifest.modules[] 字段 "size" 缺失或类型错误');
    }
    return ModuleEntry(
      path: validateModulePath(path, where: 'manifest.modules[]'),
      sha256: sha,
      size: size,
    );
  }

  Map<String, dynamic> toJson() => {
        'path': path,
        'sha256': sha256,
        'size': size,
      };
}

class PatchManifest {
  final String protocol;
  final String buildId;
  final String generator;
  final List<ScriptEntry> scripts;

  /// 全量模块表（含入口模块、依赖模块、`flame.js`/`runtime.js` 与宿主 `packages/*.js`）。协议 1.0 的旧清单
  /// 没有该字段，解析时按 `scripts[].file` 推导。
  final List<ModuleEntry> modules;

  const PatchManifest({
    required this.protocol,
    required this.buildId,
    required this.generator,
    required this.scripts,
    required this.modules,
  });

  factory PatchManifest.parse(String source) {
    dynamic decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (e) {
      throw PatchFormatException('manifest.json 不是合法 JSON: ${e.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const PatchFormatException('manifest.json 顶层必须是对象');
    }
    return PatchManifest.fromJson(decoded);
  }

  factory PatchManifest.fromJson(Map<String, dynamic> json) {
    String reqString(String key) {
      final v = json[key];
      if (v is! String || v.isEmpty) {
        throw PatchFormatException('manifest 字段 "$key" 缺失或类型错误');
      }
      return v;
    }

    final scriptsRaw = json['scripts'];
    if (scriptsRaw is! List) {
      throw const PatchFormatException('manifest 字段 "scripts" 缺失或类型错误');
    }
    final scripts = <ScriptEntry>[];
    final seen = <String>{};
    for (final item in scriptsRaw) {
      if (item is! Map<String, dynamic>) {
        throw const PatchFormatException('manifest.scripts[] 元素必须是对象');
      }
      final entry = ScriptEntry.fromJson(item);
      if (!seen.add(entry.id)) {
        throw PatchFormatException('manifest 中脚本 id 重复: ${entry.id}');
      }
      scripts.add(entry);
    }
    if (scripts.isEmpty) {
      throw const PatchFormatException('manifest 中没有任何脚本');
    }

    final modules = <ModuleEntry>[];
    final modulesRaw = json['modules'];
    final byPath = <String, ModuleEntry>{};
    if (modulesRaw == null) {
      // 协议 1.0 兼容：每个 scripts[].file 即一个模块，清单里没有依赖模块。
      for (final s in scripts) {
        final m = ModuleEntry(path: s.file, sha256: s.sha256, size: s.size);
        if (byPath.containsKey(m.path)) continue;
        byPath[m.path] = m;
        modules.add(m);
      }
    } else {
      if (modulesRaw is! List) {
        throw const PatchFormatException('manifest 字段 "modules" 类型错误');
      }
      for (final item in modulesRaw) {
        if (item is! Map<String, dynamic>) {
          throw const PatchFormatException('manifest.modules[] 元素必须是对象');
        }
        final m = ModuleEntry.fromJson(item);
        if (byPath.containsKey(m.path)) {
          throw PatchFormatException('manifest 中模块路径重复: ${m.path}');
        }
        byPath[m.path] = m;
        modules.add(m);
      }
      if (modules.isEmpty) {
        throw const PatchFormatException('manifest.modules 不能为空');
      }
      // 入口必须指向模块表里的模块，且哈希 / 大小一致（只是引用，不重复校验）。
      for (final s in scripts) {
        final m = byPath[s.file];
        if (m == null) {
          throw PatchFormatException('入口 ${s.id} 的模块 ${s.file} 不在 manifest.modules 中');
        }
        if (m.sha256 != s.sha256 || m.size != s.size) {
          throw PatchFormatException(
            '入口 ${s.id} 的 sha256/size 与模块 ${s.file} 不一致',
          );
        }
      }
    }

    return PatchManifest(
      protocol: reqString('protocol'),
      buildId: reqString('buildId'),
      generator: json['generator'] is String ? json['generator'] as String : '',
      scripts: scripts,
      modules: modules,
    );
  }

  String get protocolMajor => protocol.split('.').first;

  /// 协议主版本一致才允许加载（未做兼容层，不做降级）。
  bool get isProtocolCompatible =>
      protocolMajor == kRuntimeProtocolVersion.split('.').first;

  Map<String, dynamic> toJson() => {
        'protocol': protocol,
        'buildId': buildId,
        'generator': generator,
        'scripts': [for (final s in scripts) s.toJson()],
        'modules': [for (final m in modules) m.toJson()],
      };

  ScriptEntry? scriptById(String id) {
    for (final s in scripts) {
      if (s.id == id) return s;
    }
    return null;
  }

  ModuleEntry? moduleByPath(String path) {
    for (final m in modules) {
      if (m.path == path) return m;
    }
    return null;
  }
}

/// 一次校验通过、可直接激活的补丁（清单 + 全量 JS 模块源码，按模块相对路径索引）。
class ResolvedPatch {
  final PatchManifest manifest;

  /// 模块相对路径（posix，如 `shooter_scene.js`、`model/entities.js`、`packages/flame_svg.js`）
  /// → 模块源码（ES module 文本）。
  final Map<String, String> moduleSources;

  const ResolvedPatch({required this.manifest, required this.moduleSources});

  String get buildId => manifest.buildId;
}