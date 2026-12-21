import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'script_engine.dart';

/// 场景脚本加载/启动失败（模块缺失、语法错误、import 不合法、入口未导出、
/// onLoad 抛异常等）。
class ScriptSessionException implements Exception {
  final String message;
  const ScriptSessionException(this.message);

  @override
  String toString() => 'ScriptSessionException: $message';
}

/// 补丁模块加载器：按 ES module 语法递归加载一个 buildId 下的全部模块。
///
/// 生成器产物是「一个 Dart 文件 = 一个 ES module 文本」（`export class` /
/// `import { A } from './rel.js'` / `import * as p from './rel.js'` /
/// `export { A } from './rel.js'`），而 `flutter_js` 没有原生 module：
/// 这里负责
/// 1. 从入口模块出发解析相对 import / export 依赖，**先依赖后自身**递归加载；
/// 2. 循环 import 时先用 `__df._module(key)` 占位，真实模块执行完再通过
///    `__df._onImportReady` 回填绑定（与 dynamic_flutter 的循环 fixup 一致）；
/// 3. 把每个模块文本改写为脚本模式（IIFE）：`export` 声明去掉前缀并在末尾
///    `Object.assign` 到模块导出对象；`import` 改写为从 `__df._module(key)` 绑定；
/// 4. 用 `engine.evaluate` 执行改写后的代码。
///
/// 模块注册表在 JS 侧按 `<buildId>/<模块路径>` 建键：同一 buildId 的模块只执行
/// 一次（重复 apply 同版本不重跑）；热切换的新版本用新 key，与旧版本互不干扰。
class ScriptModuleLoader {
  final ScriptEngine engine;

  /// 补丁 buildId（模块注册表命名空间）。
  final String buildId;

  /// 模块相对路径 → ES module 源码。
  final Map<String, String> sources;

  /// 非致命提示（目前只有循环 import 提示）；缺省走 [debugPrint]。
  final void Function(String message)? onWarning;

  final Set<String> _loaded = {};

  /// 补丁运行时基线模块名：先于入口及其依赖执行并安装 `__df.flame / tick /
  /// snapshot / stop / _activateScene` 等能力（见生成器产物 runtime.js）。
  static const String runtimeSupportModule = 'runtime.js';

  ScriptModuleLoader({
    required this.engine,
    required this.buildId,
    required Map<String, String> moduleSources,
    this.onWarning,
  }) : sources = moduleSources;

  /// 模块在 JS 注册表里的 key（与 bootstrap 的 `__df._module` 一致）。
  String moduleKeyOf(String modulePath) => '$buildId/$modulePath';

  /// 递归加载 [entryModulePath] 及其全部依赖；失败抛 [ScriptSessionException]。
  ///
  /// 若补丁里带 [runtimeSupportModule]（`runtime.js`，正常产物都有），先加载它：
  /// 让可热更的运行时支撑层先于 `flame.js` 与脚本类安装/替换；同一 buildId
  /// 已就绪时由 JS 模块注册表拦截，不会重复执行（防重）。
  void ensureLoaded(String entryModulePath) {
    if (entryModulePath != runtimeSupportModule &&
        sources.containsKey(runtimeSupportModule)) {
      _ensure(runtimeSupportModule, const <String>[]);
    }
    _ensure(entryModulePath, const <String>[]);
  }

  void _ensure(String path, List<String> chain) {
    final key = moduleKeyOf(path);
    if (_loaded.contains(key)) return;
    if (_isReadyInJs(key)) {
      _loaded.add(key);
      return;
    }
    if (chain.contains(path)) {
      _warn('检测到循环 import：${[...chain, path].join(' → ')}；循环处使用占位导出，依赖方稍后回填');
      _ensurePlaceholder(key);
      return;
    }
    final source = sources[path];
    if (source == null) {
      final from = chain.isEmpty ? '入口' : chain.last;
      throw ScriptSessionException(
        '模块 $path 不存在（由 $from 引用，补丁清单 modules 未包含）',
      );
    }
    for (final dep in parseDependencies(source, path)) {
      _ensure(dep, [...chain, path]);
    }
    final processed = preprocessModule(source, path);
    try {
      engine.evaluate(processed, source: 'df_module:$key');
    } on ScriptEvalException catch (e) {
      throw ScriptSessionException('模块 $path 执行失败: ${e.message}');
    }
    _loaded.add(key);
  }

  bool _isReadyInJs(String key) {
    try {
      return engine.evaluate('__df._isModuleReady(${jsonEncode(key)})') == 'true';
    } catch (_) {
      return false;
    }
  }

  void _ensurePlaceholder(String key) {
    try {
      engine.evaluate('__df._module(${jsonEncode(key)})');
    } on ScriptEvalException catch (e) {
      throw ScriptSessionException('创建循环模块占位失败: ${e.message}');
    }
  }

  void _warn(String message) {
    final sink = onWarning;
    if (sink != null) {
      sink(message);
    } else {
      debugPrint('[dynamic_flame] $message');
    }
  }

  // ---------------------------------------------------------------------------
  // 模块文本解析 / 改写
  // ---------------------------------------------------------------------------

  static final RegExp _namedImportRe = RegExp(
    r'''^\s*import\s*\{([^}]*)\}\s*from\s*['"]([^'"]+)['"]\s*;\s*$''',
  );
  static final RegExp _nsImportRe = RegExp(
    r'''^\s*import\s*\*\s*as\s+([A-Za-z_$][\w$]*)\s+from\s+['"]([^'"]+)['"]\s*;\s*$''',
  );
  static final RegExp _reexportRe = RegExp(
    r'''^\s*export\s*\{([^}]*)\}\s*from\s+['"]([^'"]+)['"]\s*;\s*$''',
  );
  static final RegExp _sideEffectImportRe = RegExp(
    r'''^\s*import\s*['"]([^'"]+)['"]\s*;\s*$''',
  );
  static final RegExp _exportDeclRe = RegExp(
    r'''^(\s*)export\s+(class|function|let|const|var)\s+([A-Za-z_$][\w$]*)''',
  );
  static final RegExp _identifierRe = RegExp(r'^[A-Za-z_$][\w$]*$');

  /// 解析模块源码里的依赖（相对路径解析后的模块路径，按出现顺序去重）。
  static List<String> parseDependencies(String source, String modulePath) {
    final deps = <String>[];
    for (final line in const LineSplitter().convert(source)) {
      final t = line.trim();
      if (t.isEmpty || t.startsWith('//')) continue;
      final named = _namedImportRe.firstMatch(line);
      if (named != null) {
        _addDep(deps, _resolveSpecifier(modulePath, named.group(2)!));
        continue;
      }
      final ns = _nsImportRe.firstMatch(line);
      if (ns != null) {
        _addDep(deps, _resolveSpecifier(modulePath, ns.group(2)!));
        continue;
      }
      final re = _reexportRe.firstMatch(line);
      if (re != null) {
        _addDep(deps, _resolveSpecifier(modulePath, re.group(2)!));
        continue;
      }
      final sideEffect = _sideEffectImportRe.firstMatch(line);
      if (sideEffect != null) {
        _addDep(deps, _resolveSpecifier(modulePath, sideEffect.group(1)!));
        continue;
      }
      if (t.startsWith('import ') || t.startsWith('export ')) {
        if (t.startsWith('export ') && _exportDeclRe.firstMatch(line) != null) {
          continue; // export class/function/let/const/var：本模块自身的导出声明
        }
        throw ScriptSessionException(
          '模块 $modulePath 含不支持的 import/export 语法: $t'
          '（支持 import { A } from、import * as p from、export { A } from、'
          'export class/function/let/const/var）',
        );
      }
    }
    return deps;
  }

  static void _addDep(List<String> deps, String resolved) {
    if (!deps.contains(resolved)) deps.add(resolved);
  }

  /// 相对说明符 → 模块相对路径（posix）；只允许 `./`、`../` 且不能越出模块根目录。
  static String _resolveSpecifier(String fromPath, String spec) {
    if (!spec.startsWith('./') && !spec.startsWith('../')) {
      throw ScriptSessionException(
        '模块 $fromPath 的 import "$spec" 必须是以 ./ 或 ../ 开头的相对路径',
      );
    }
    final dir = p.posix.dirname(fromPath);
    final resolved = p.posix.normalize(p.posix.join(dir, spec));
    if (resolved == '..' ||
        resolved.startsWith('../') ||
        p.posix.isAbsolute(resolved)) {
      throw ScriptSessionException(
        '模块 $fromPath 的 import "$spec" 超出补丁模块目录',
      );
    }
    return resolved;
  }

  /// 把 ES module 文本改写为脚本模式（IIFE），并包装为可直接求值的 JS。
  ///
  /// 改写规则：
  /// - `import { A, B } from './rel.js';`
  ///   → `const __impN = __df._module(key); let { A, B } = __impN;`
  ///     `__df._onImportReady(key, function () { A = __impN.A; B = __impN.B; });`
  /// - `import * as p from './rel.js';` → `const p = __df._module(key);`
  /// - `export { A, B } from './rel.js';` → 同上绑定，并把 A、B 记为本模块导出；
  /// - `export class X` / `export function f` / `export let v`（含 const/var）
  ///   → 去掉 `export `，并把名字记为本模块导出；
  /// - 末尾：`Object.assign(__df._module(key), { A: A, ... });`
  ///   `__df._flushImportFixups(key);`
  String preprocessModule(String source, String modulePath) {
    final body = StringBuffer();
    final exported = <String>[];
    var counter = 0;

    void addExport(String name) {
      if (!_identifierRe.hasMatch(name)) {
        throw ScriptSessionException('模块 $modulePath 导出名不合法: $name');
      }
      if (exported.contains(name)) {
        throw ScriptSessionException('模块 $modulePath 重复导出: $name');
      }
      exported.add(name);
    }

    void emitNamedBind(List<String> names, String spec, String where) {
      for (final n in names) {
        if (!_identifierRe.hasMatch(n)) {
          throw ScriptSessionException('模块 $modulePath 的 $where 名字不合法: $n');
        }
      }
      final dep = _resolveSpecifier(modulePath, spec);
      final depKey = moduleKeyOf(dep);
      final id = '__imp${counter++}';
      body.writeln('const $id = __df._module(${jsonEncode(depKey)});');
      body.writeln('let { ${names.join(', ')} } = $id;');
      final fixups = names.map((n) => '$n = $id.$n').join('; ');
      body.writeln(
        '__df._onImportReady(${jsonEncode(depKey)}, function () { $fixups; });',
      );
    }

    List<String> splitNames(String raw) => raw
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    for (final line in const LineSplitter().convert(source)) {
      final t = line.trim();
      if (t.isEmpty || t.startsWith('//')) {
        body.writeln(line);
        continue;
      }
      final named = _namedImportRe.firstMatch(line);
      if (named != null) {
        emitNamedBind(splitNames(named.group(1)!), named.group(2)!, 'import');
        continue;
      }
      final ns = _nsImportRe.firstMatch(line);
      if (ns != null) {
        final dep = _resolveSpecifier(modulePath, ns.group(2)!);
        final depKey = moduleKeyOf(dep);
        body.writeln(
          'const ${ns.group(1)} = __df._module(${jsonEncode(depKey)});',
        );
        continue;
      }
      final re = _reexportRe.firstMatch(line);
      if (re != null) {
        final names = splitNames(re.group(1)!);
        emitNamedBind(names, re.group(2)!, 'export');
        for (final n in names) {
          addExport(n);
        }
        continue;
      }
      final decl = _exportDeclRe.firstMatch(line);
      if (decl != null) {
        final name = decl.group(3)!;
        addExport(name);
        // `export class Foo ...` → `class Foo ...`（声明本身不变）
        body.writeln(
          line.replaceFirst(RegExp(r'^(\s*)export\s+'), decl.group(1)!),
        );
        continue;
      }
      final sideEffect = _sideEffectImportRe.firstMatch(line);
      if (sideEffect != null) {
        // 依赖模块已由加载器先行执行（仅为副作用），改写时移除该行。
        continue;
      }
      if (t.startsWith('import ') || t.startsWith('export ')) {
        throw ScriptSessionException(
          '模块 $modulePath 含不支持的 import/export 语法: $t',
        );
      }
      body.writeln(line);
    }

    final key = moduleKeyOf(modulePath);
    final exportsJs = exported.map((n) => '$n: $n').join(', ');
    final sb = StringBuffer()
      ..writeln('(function () {')
      ..write(body)
      ..writeln('var __moduleSelf = __df._module(${jsonEncode(key)});')
      ..writeln('Object.assign(__moduleSelf, { $exportsJs });')
      ..writeln('__df._flushImportFixups(${jsonEncode(key)});')
      ..writeln('})();');
    return sb.toString();
  }
}