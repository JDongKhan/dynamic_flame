import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/source/line_info.dart';
import 'package:path/path.dart' as p;
import 'package:dynamic_flame_script/dynamic_flame_script.dart' show runtimeSupportJs;

import 'errors.dart';
import 'host_binding.dart';
import 'script_project.dart';

const _mathFunctions = <String, String>{
  'sin': 'sin',
  'cos': 'cos',
  'tan': 'tan',
  'asin': 'asin',
  'acos': 'acos',
  'atan': 'atan',
  'atan2': 'atan2',
  'sqrt': 'sqrt',
  'pow': 'pow',
  'exp': 'exp',
  'log': 'log',
  'ln': 'log',
  'abs': 'abs',
  'min': 'min',
  'max': 'max',
  'floor': 'floor',
  'ceil': 'ceil',
  'round': 'round',
};

const _mathConstants = <String, String>{
  'pi': 'PI',
  'e': 'E',
};

/// 一个函数的 JS 形参计划（见 [ModuleTranslator._paramPlan]）。
class _ParamPlan {
  final List<String> jsParams = [];
  final List<String> prologue = [];
  final List<String> fieldFormals = [];
}

/// Flame 框架对象代理模块（补丁根目录 `flame.js`）：只放 `flame.dart` 里的
/// Flame 对象代理类（`World / Component / PositionComponent / ShapeComponent` 等）。
/// 三方组件（如 `SvgComponent`）由宿主 `js/*.js` 提供，位于 `packages/` 下。
const String kFlameModule = 'flame.js';

/// 补丁运行时框架能力模块（`runtime.js`）：`GameScene / Input / Hud / View / Stage`
/// 等 `dynamic_flame_script` 自定义框架类；`GameScene` 是手写 JS 基线类。
const String kRuntimeModule = 'runtime.js';

/// 保留模块名（脚本源文件镜像路径不能与之重名）。
const Set<String> kReservedModules = {kFlameModule, kRuntimeModule};

/// 能力类归属的补丁核心模块：`flame.dart` → `flame.js`，其余脚本 API → `runtime.js`。
String coreModuleOfClass(ClassElement el) {
  final uri = el.library.uri.toString();
  return uri == 'package:dynamic_flame_script/src/flame.dart'
      ? kFlameModule
      : kRuntimeModule;
}

/// JS 版 `GameScene` 基类：手写封装，不经由 Dart 源码翻译。
///
/// 只提供运行时维护字段 `restored`、生命周期空实现、不进入快照的 `__host`
/// 上下文注入点：JS runtime 在激活场景时把宿主传来的 `world / camera / size`
/// 实时代理经 `bindHost(host)` 注入实例；`add / addAll / remove / removeAll /
/// children` 直接经唯一宿主出口调用 `Game.*` 通道。
/// 生命周期与 `FlameGame` 保持一致。
const String kGameSceneJs = '''export class GameScene {
  constructor() {
    this.restored = false;
    // 宿主上下文（world / camera / size 的实时代理），由 JS runtime 在实例激活时
    // 通过 bindHost 注入，不进入状态快照。
    Object.defineProperty(this, "__host", {
      value: null,
      writable: true,
      enumerable: false
    });
  }
  bindHost(host) {
    this.__host = host || {};
  }
  _requireHost() {
    if (!this.__host) {
      throw new Error("GameScene 宿主上下文尚未注入：请通过 DynamicFlameGame / JS runtime 启动脚本");
    }
    return this.__host;
  }
  get world() {
    return this._requireHost().world;
  }
  get camera() {
    return this._requireHost().camera;
  }
  get size() {
    return this._requireHost().size;
  }
  get children() {
    return __df.flame.decode(_app_host_.invoke("Game.children", []));
  }
  add(component) {
    return __df.flame.decode(_app_host_.invoke("Game.add", [component]));
  }
  addAll(components) {
    return __df.flame.decode(_app_host_.invoke("Game.addAll", [components]));
  }
  remove(component) {
    return __df.flame.decode(_app_host_.invoke("Game.remove", [component]));
  }
  removeAll(components) {
    return __df.flame.decode(_app_host_.invoke("Game.removeAll", [components]));
  }
  onLoad() {}
  onMount() {}
  update(dt) {}
  onRemove() {}
  onDispose() {}
}''';

/// 一个 Dart 源文件翻译出的 JS 模块。
class ModuleOutput {
  /// 模块相对路径（posix，相对补丁产物根目录），如 `model/bullet.js`。
  final String path;

  /// 源文件相对 `srcDir` 的路径（posix），如 `model/bullet.dart`。
  final String source;

  final String js;

  const ModuleOutput({required this.path, required this.source, required this.js});
}

class _PrefixTarget {
  final bool isApi;

  /// API 前缀对应的补丁核心模块（`flame.js` 或 `runtime.js`）；本地前缀为 null。
  final String? apiModule;
  final String? path;
  const _PrefixTarget.api(String this.apiModule)
      : isApi = true,
        path = null;
  const _PrefixTarget.local(String this.path)
      : isApi = false,
        apiModule = null;

  bool sameAs(_PrefixTarget? other) =>
      other != null &&
      other.isApi == isApi &&
      other.apiModule == apiModule &&
      other.path == path;
}

/// 把一个 Dart 源文件翻译成一个 JS 模块（与 dynamic_flutter 同一套 ES module 约定）。
///
/// - **一个 Dart 文件 → 一个同名 JS 模块**：模块路径 = 源文件相对 `srcDir` 的路径把
///   `.dart` 换成 `.js`，目录结构原样镜像；
/// - 顶层公开声明用 `export` 导出（类 / 顶层函数 / 顶层变量），私有（`_` 开头）不导出；
/// - 引用了其它脚本文件里的类 / 函数 / 变量 → 自动生成
///   `import { Foo } from './rel.js'`（相对路径按模块所在目录计算，支持子目录 `../`）；
/// - Dart `import 'x.dart' as p;` → `import * as p from './rel.js';`（命名空间，
///   `p.Foo` / `p.fn()` 原样保留，同名类用前缀天然区分）；
/// - 引用的能力类按归属分别由补丁根目录 `flame.js`（Flame 对象代理）与
///   `runtime.js`（GameScene / Input / Hud / View / Stage）导出；
/// - Dart `export 'x.dart' [show/hide ...];` → `export { A, B } from './x.js';`（桶文件）。
///
/// 模块文本是 ES module 语法；`flutter_js` 没有原生 module，由运行时模块加载器
/// （`dynamic_flame/lib/src/script/module_loader.dart`）按相对路径递归加载并改写为
/// 脚本模式执行。
///
/// 设计原则（沿用 dynamic_flutter）：
/// - 源码级静态翻译，不执行业务代码；
/// - 一条语法一个规则，不按类名/方法名做白名单猜测（宿主注入来自 `@HostInjected`）；
/// - 不支持的语法/引用直接报错（带源码位置），绝不静默降级；
/// - 调用约定唯一：位置实参在前、具名实参合并成尾参对象（与 dynamic_flutter 一致）。
class ModuleTranslator {
  final ScriptProject project;

  /// 源文件绝对路径（规范化）。
  final String path;

  ResolvedUnitResult? _unit;
  LineInfo? _lineInfo;
  String _currentPath = '';
  String _currentClass = '';
  bool _inClass = false;
  Set<String> _mathPrefixes = const {};

  /// Dart import 前缀 → 目标（`dynamic_flame_script` 或脚本目录内某文件）。
  final Map<String, _PrefixTarget> _prefixes = {};

  /// 本模块实际用到的 import 前缀（生成 `import * as p from ...`）。
  final Set<String> _usedPrefixes = {};

  /// 命名 import 依赖：目标源文件绝对路径 → 需要的导出名集合。
  final Map<String, Set<String>> _imports = {};

  /// 宿主 `js/` 目录提供的三方库 JS 类（类名 → 补丁内模块路径，如
  /// `SvgComponent` → `packages/flame_svg.js`）。
  final Map<String, String> _thirdPartyClasses;

  /// 本模块引用的 `dynamic_flame_script` 能力类（类名 → 元素）。
  final Map<String, ClassElement> _apiClasses = {};

  /// 模块路径 → 本模块需要以命名 import 引入的类名。
  /// 覆盖 `runtime.js`、`flame.js` 与宿主三方模块 `packages/*.js`。
  final Map<String, Set<String>> _namedImports = {};

  /// `export ... from` 转发：(指令, 目标源文件绝对路径)。
  final List<(ExportDirective, String)> _reExports = [];

  ModuleTranslator({
    required this.project,
    required this.path,
    Map<String, String> thirdPartyClasses = const {},
  }) : _thirdPartyClasses = thirdPartyClasses;

  /// 仅用于生成核心模块（`flame.js` / `runtime.js`）的内部实例（没有源文件）。
  ModuleTranslator._api(this.project)
      : path = '',
        _thirdPartyClasses = const {};

  String get absPath => p.normalize(p.absolute(path));

  String get _relSource =>
      p.posix.joinAll(p.split(p.relative(absPath, from: project.srcDir)));

  String get modulePath => _relSource.replaceAll(RegExp(r'\.dart$'), '.js');

  /// 本模块引用到的能力类（类名 → 元素），供补丁生成 `flame.js` / `runtime.js`。
  Map<String, ClassElement> get apiClassesUsed => Map.unmodifiable(_apiClasses);

  Future<ModuleOutput> translate() async {
    final unit = await project.resolve(absPath);
    _unit = unit;
    _lineInfo = unit.lineInfo;
    _currentPath = absPath;
    _mathPrefixes = _collectMathPrefixes(unit);
    try {
      _validateDirectives(unit);
      final decl = StringBuffer();
      _emitDeclarations(unit, decl, 0);
      final reExportLines = await _buildReExportLines(unit);
      final importLines = _buildImportLines();
      final out = StringBuffer();
      out.writeln('// dynamic_flame generated module — DO NOT EDIT.');
      out.writeln('// module: $modulePath | source: $_relSource');
      for (final l in importLines) {
        out.writeln(l);
      }
      for (final l in reExportLines) {
        out.writeln(l);
      }
      out.write(decl);
      return ModuleOutput(path: modulePath, source: _relSource, js: out.toString());
    } finally {
      _unit = null;
      _lineInfo = null;
      _currentPath = '';
    }
  }

  /// 生成补丁根目录的核心模块（`flame.js` 或 `runtime.js`）：把引用闭包里归属
  /// [module] 的能力类按同一套规则翻译成同名 JS 类（`GameScene` 排最前，其余按
  /// 类名排序），全部 `export`。没有归属该模块的类时返回 null。
  static String? renderCoreModule({
    required ScriptProject project,
    required String module,
    required Map<String, ClassElement> classes,
    Set<String> externalClasses = const {},
  }) {
    // 能力类引用闭包：脚本 API 类的父类、成员签名里出现的脚本 API 类型一并发射
    // （World.children 的 List<Component> → Component；PositionComponent 的父类
    // Component 等），保证代理类的继承链与返回对象都能在 JS 侧还原成代理实例。
    final all = <String, ClassElement>{};
    late void Function(DartType? type) addType;
    void addClass(ClassElement el) {
      final name = el.name;
      if (name == null || name.isEmpty || all.containsKey(name)) return;
      all[name] = el;
      // 宿主 js/ 提供的三方类不发射进 flame.js / runtime.js，但仍沿着它的父类/成员签名
      // 递归（宿主 JS 会 `import { PositionComponent } from '../flame.js'`）。
      // JS 版 GameScene 是手写基线类，不遍历 Dart 源码的成员签名
      //（否则会把 GameScene 的宿主注入辅助类型带进 runtime.js）。
      if (name == 'GameScene') return;
      final superEl = el.supertype?.element;
      if (superEl is ClassElement && isScriptApiElement(superEl)) {
        addClass(superEl);
      }
      for (final m in el.methods) {
        addType(m.returnType);
        for (final p in m.formalParameters) {
          addType(p.type);
        }
      }
      for (final f in el.fields) {
        addType(f.type);
      }
    }

    addType = (DartType? type) {
      if (type is! InterfaceType) return;
      final el = type.element;
      if (el is ClassElement && isScriptApiElement(el)) addClass(el);
      for (final arg in type.typeArguments) {
        addType(arg);
      }
    };

    // 只从归属本模块的引用类出发做闭包：脚本同时引用了 runtime 与 flame 类时，
    // 两个模块各自独立，不会仅因「同一补丁里被用到」而互相 import/循环依赖。
    for (final el in classes.values) {
      if (coreModuleOfClass(el) == module) addClass(el);
    }
    if (all.isEmpty && module != kRuntimeModule) return null;

    // 父类先于子类；GameScene 仍排最前，其余按类名稳定排序。
    final alpha = all.values.toList()
      ..sort((a, b) => (a.name ?? '').compareTo(b.name ?? ''));
    final ordered = <ClassElement>[];
    final visited = <String>{};
    void visit(ClassElement el) {
      final name = el.name ?? '';
      if (!visited.add(name)) return;
      final superEl = el.supertype?.element;
      if (superEl is ClassElement &&
          isScriptApiElement(superEl) &&
          all.containsKey(superEl.name)) {
        visit(all[superEl.name!]!);
      }
      ordered.add(el);
    }

    for (final el in alpha) {
      if (el.name == 'GameScene') visit(el);
    }
    for (final el in alpha) {
      if (el.name != 'GameScene') visit(el);
    }

    final owned = <ClassElement>[];
    final cross = <String, Set<String>>{};
    for (final el in ordered) {
      final name = el.name ?? '';
      if (externalClasses.contains(name)) continue;
      final target = coreModuleOfClass(el);
      if (target != module) {
        (cross[target] ??= <String>{}).add(name);
        continue;
      }
      owned.add(el);
    }
    if (owned.isEmpty && module != kRuntimeModule) return null;

    final sb = StringBuffer();
    sb.writeln('// dynamic_flame generated module — DO NOT EDIT.');
    sb.writeln(module == kFlameModule
        ? '// module: $kFlameModule | source: package:dynamic_flame_script/flame.dart'
        : '// module: $kRuntimeModule | source: package:dynamic_flame_script (runtime.js)');
    for (final target in cross.keys.toList()..sort()) {
      final names = cross[target]!.toList()..sort();
      sb.writeln("import { ${names.join(', ')} } from './$target';");
    }
    if (module == kRuntimeModule) {
      // 运行时支撑代码（FlameProxy / df.flame / 宿主上下文注入 / 集合原语 /
      // _activateScene 等）随 runtime.js 一起下发，可随补丁热更新；
      // 同一 buildId 由模块注册表保证只执行一次。
      sb.writeln(runtimeSupportJs.trimRight());
      sb.writeln();
    }
    final emitter = ModuleTranslator._api(project);
    for (final el in owned) {
      if (module == kRuntimeModule && el.name == 'GameScene') {
        // JS 版 GameScene 是手写基类（HostInjected world + 生命周期 + restored），
        // 不翻译 Dart GameScene 的字段/方法实现。
        sb.writeln(kGameSceneJs);
        sb.writeln();
        continue;
      }
      final sourcePath = el.library.firstFragment.source.fullName;
      final content = File(sourcePath).readAsStringSync();
      final parsed = parseString(
        content: content,
        path: sourcePath,
        throwIfDiagnostics: false,
      );
      ClassDeclaration? decl;
      for (final d in parsed.unit.declarations) {
        if (d is ClassDeclaration && d.name.lexeme == el.name) {
          decl = d;
          break;
        }
      }
      if (decl == null) {
        throw TranslationException(
          '无法在脚本 API 源码中找到类 ${el.name}',
          file: sourcePath,
        );
      }
      emitter._unit = null;
      emitter._lineInfo = LineInfo.fromContent(content);
      emitter._currentPath = sourcePath;
      emitter._mathPrefixes = const {};
      emitter._currentClass = '';
      emitter._inClass = false;
      emitter._emitClass(decl, sb, 0, exportPrefix: 'export ');
    }
    return sb.toString();
  }

  // ---------------------------------------------------------------------------
  // 指令（import / export）与跨模块依赖
  // ---------------------------------------------------------------------------

  Set<String> _collectMathPrefixes(ResolvedUnitResult unit) {
    final out = <String>{};
    for (final d in unit.unit.directives) {
      if (d is ImportDirective && d.uri.stringValue == 'dart:math') {
        final prefix = d.prefix?.name;
        if (prefix != null) out.add(prefix);
      }
    }
    return out;
  }

  /// 校验本文件全部指令并建立 import 前缀表 / export 转发表。
  void _validateDirectives(ResolvedUnitResult unit) {
    for (final d in unit.unit.directives) {
      if (d is LibraryDirective) continue;
      if (d is ImportDirective) {
        final lib = d.libraryImport?.importedLibrary;
        final uri = lib?.uri.toString() ?? d.uri.stringValue ?? '<unknown>';
        if (uri == 'dart:math' ||
            uri.startsWith('package:dynamic_flame_annotations/')) {
          continue;
        }
        final prefix = d.prefix?.name;
        if (uri.startsWith('package:dynamic_flame_script/')) {
          if (prefix != null) {
            final module = uri == 'package:dynamic_flame_script/flame.dart'
                ? kFlameModule
                : kRuntimeModule;
            final target = _PrefixTarget.api(module);
            final existing = _prefixes[prefix];
            if (existing != null && !existing.sameAs(target)) {
              _fail(d, 'import 前缀 $prefix 同时指向多个目标（$module / ${existing.apiModule ?? existing.path}），无法映射为单一 JS 命名空间；请拆成不同前缀');
            }
            _prefixes[prefix] = target;
          }
          continue;
        }
        final sourcePath = lib?.firstFragment.source.fullName;
        if (sourcePath != null && project.isInside(sourcePath)) {
          final abs = p.normalize(sourcePath);
          if (prefix != null) {
            final target = _PrefixTarget.local(abs);
            final existing = _prefixes[prefix];
            if (existing != null && !existing.sameAs(target)) {
              _fail(d, 'import 前缀 $prefix 同时指向多个目标，无法映射为 JS 命名空间；请拆成不同前缀');
            }
            _prefixes[prefix] = target;
          }
          continue;
        }
        _fail(
          d,
          '不支持的 import：$uri（脚本只能引用 dart:math、dynamic_flame_script、'
          'dynamic_flame_annotations 以及脚本目录内的文件）',
        );
      }
      if (d is ExportDirective) {
        final lib = d.libraryExport?.exportedLibrary;
        final uri = lib?.uri.toString() ?? d.uri.stringValue ?? '<unknown>';
        final sourcePath = lib?.firstFragment.source.fullName;
        if (sourcePath != null && project.isInside(sourcePath)) {
          _reExports.add((d, p.normalize(sourcePath)));
          continue;
        }
        _fail(d, '不支持的 export：$uri（只能转发脚本目录内的文件）');
      }
      if (d is PartDirective || d is PartOfDirective) {
        _fail(d, '不支持 part / part of');
      }
      _fail(d, '不支持的指令：${d.runtimeType}');
    }
  }

  /// 目标源文件对外可导出的名字：公开顶层类（非 `@PatchIgnore`）、公开顶层函数
  /// （非顶层 `@HostInjected`，它没有 JS 载体）、公开顶层变量，加上它自己
  /// `export ... from` 转发的名字（桶文件透明转发）。
  Future<Set<String>> _exportedNamesOf(String sourceAbs, Set<String> visiting) async {
    if (!visiting.add(sourceAbs)) return <String>{};
    final unit = await project.resolve(sourceAbs);
    final names = <String>{};
    for (final d in unit.unit.declarations) {
      if (d is ClassDeclaration) {
        if (d.name.lexeme.startsWith('_')) continue;
        if (hasAnnotation(d, 'PatchIgnore')) continue;
        names.add(d.name.lexeme);
      } else if (d is FunctionDeclaration) {
        if (d.name.lexeme.startsWith('_')) continue;
        if (hostChannelOf(d, d.name.lexeme) != null) continue;
        names.add(d.name.lexeme);
      } else if (d is TopLevelVariableDeclaration) {
        for (final v in d.variables.variables) {
          if (!v.name.lexeme.startsWith('_')) names.add(v.name.lexeme);
        }
      }
    }
    for (final d in unit.unit.directives) {
      if (d is! ExportDirective) continue;
      final target = d.libraryExport?.exportedLibrary?.firstFragment.source.fullName;
      if (target == null || !project.isInside(target)) continue;
      var sub = await _exportedNamesOf(p.normalize(target), visiting);
      sub = _applyCombinators(sub, d.combinators);
      names.addAll(sub);
    }
    visiting.remove(sourceAbs);
    return names;
  }

  static Set<String> _applyCombinators(
    Set<String> names,
    List<Combinator> combinators,
  ) {
    var out = names;
    for (final c in combinators) {
      if (c is ShowCombinator) {
        final shown = c.shownNames.map((s) => s.name).toSet();
        out = out.where(shown.contains).toSet();
      } else if (c is HideCombinator) {
        final hidden = c.hiddenNames.map((s) => s.name).toSet();
        out = out.where((n) => !hidden.contains(n)).toSet();
      }
    }
    return out;
  }

  Future<List<String>> _buildReExportLines(ResolvedUnitResult unit) async {
    final out = <String>[];
    for (final (d, target) in _reExports) {
      var names = await _exportedNamesOf(target, <String>{});
      names = _applyCombinators(names, d.combinators);
      if (names.isEmpty) continue;
      final sorted = names.toList()..sort();
      out.add("export { ${sorted.join(', ')} } from '${_relSpec(_modulePathOfSource(target))}';");
    }
    return out;
  }

  List<String> _buildImportLines() {
    final out = <String>[];
    final namedModules = _namedImports.keys.toList()..sort();
    for (final module in namedModules) {
      final names = _namedImports[module]!.toList()..sort();
      if (names.isEmpty) continue;
      out.add("import { ${names.join(', ')} } from '${_relSpec(module)}';");
    }
    final prefixes = _usedPrefixes.toList()..sort();
    for (final prefix in prefixes) {
      final target = _prefixes[prefix];
      if (target == null) continue;
      final module = target.isApi
          ? target.apiModule!
          : _modulePathOfSource(target.path!);
      out.add("import * as $prefix from '${_relSpec(module)}';");
    }
    final targets = _imports.keys.toList()..sort();
    for (final target in targets) {
      final names = (_imports[target]!.toList()..sort());
      if (names.isEmpty) continue;
      out.add("import { ${names.join(', ')} } from '${_relSpec(_modulePathOfSource(target))}';");
    }
    return out;
  }

  String _modulePathOfSource(String sourceAbs) {
    final rel = p.posix.joinAll(p.split(p.relative(sourceAbs, from: project.srcDir)));
    return rel.replaceAll(RegExp(r'\.dart$'), '.js');
  }

  String _relSpec(String targetModule) {
    final fromDir = p.posix.dirname(modulePath);
    var rel = p.posix.relative(targetModule, from: fromDir);
    if (!rel.startsWith('.')) rel = './$rel';
    return rel;
  }

  /// 跨文件依赖登记：引用了目标源文件（非本文件、且在脚本目录内）的导出名 [name]。
  void _dep(Element? el, String name) {
    final target = _localLibraryPathOf(el);
    if (target == null || target == absPath || name.isEmpty) return;
    (_imports[target] ??= <String>{}).add(name);
  }

  /// 引用一个脚本 API 类（可能由宿主 js/ 目录以同名类提供）：
  /// 返回 JS 侧应写的类名引用（三方类去掉 Dart import 前缀）。
  String _apiRef(ClassElement el, {String? prefix}) {
    final name = el.name ?? '';
    final thirdPartyModule = _thirdPartyClasses[name];
    if (thirdPartyModule != null) {
      _requireNamed(name, thirdPartyModule);
      _apiClasses.putIfAbsent(name, () => el);
      return name;
    }
    if (prefix != null) {
      _requireApiViaPrefix(el, prefix);
      return '$prefix.$name';
    }
    _requireApiNamed(el);
    return name;
  }

  void _requireNamed(String name, String modulePath) {
    (_namedImports[modulePath] ??= <String>{}).add(name);
  }

  void _requireApiNamed(ClassElement el) {
    final name = el.name ?? '';
    final thirdPartyModule = _thirdPartyClasses[name];
    if (thirdPartyModule != null) {
      _requireNamed(name, thirdPartyModule);
      _apiClasses.putIfAbsent(name, () => el);
      return;
    }
    _apiClasses.putIfAbsent(name, () => el);
    _requireNamed(name, coreModuleOfClass(el));
  }

  void _requireApiViaPrefix(ClassElement el, String prefix) {
    final name = el.name ?? '';
    final thirdPartyModule = _thirdPartyClasses[name];
    if (thirdPartyModule != null) {
      _requireNamed(name, thirdPartyModule);
      _apiClasses.putIfAbsent(name, () => el);
      return;
    }
    _apiClasses.putIfAbsent(name, () => el);
    _usedPrefixes.add(prefix);
  }

  /// 登记类型表达式里出现的脚本 API 类（含泛型实参），保证代理类在核心模块里
  /// 发射、脚本 import 该核心模块（从而加载并注册对应 JS 代理类）。
  void _requireApiType(DartType? type) {
    if (type is! InterfaceType) return;
    final el = type.element;
    if (el is ClassElement && isScriptApiElement(el)) {
      _requireApiNamed(el);
    }
    for (final arg in type.typeArguments) {
      _requireApiType(arg);
    }
  }

  /// 登记 GameScene 成员的返回类型；访问 `children` 时根节点可能包含
  /// CameraComponent / World 等宿主内置子组件，一并登记其代理类，保证
  /// JS 侧 `__df.flame.decode` 能还原成对应代理实例。
  void _requireGameSceneAccessorTypes(
    ClassElement gameScene,
    PropertyAccessorElement accessor,
  ) {
    _requireApiType(accessor.returnType);
    if (accessor.name == 'children') {
      for (final getter in gameScene.getters) {
        _requireApiType(getter.returnType);
      }
    }
  }

  void _requireLocalPrefix(AstNode node, String prefix) {
    final target = _prefixes[prefix];
    if (target == null || target.isApi) {
      _fail(node, '无法解析的 import 前缀：$prefix');
    }
  }

  String _accessorBaseName(PropertyAccessorElement el) {
    final v = el.variable.name ?? '';
    if (v.isNotEmpty) return v;
    final n = el.name ?? '';
    return n.endsWith('=') ? n.substring(0, n.length - 1) : n;
  }

  String? _localLibraryPathOf(Element? el) {
    if (el == null) return null;
    final LibraryElement? lib;
    if (el is LibraryElement) {
      lib = el;
    } else if (el is PropertyAccessorElement) {
      lib = el.variable.library;
    } else {
      lib = el.library;
    }
    final sourcePath = lib?.firstFragment.source.fullName;
    if (sourcePath == null) return null;
    final abs = p.normalize(sourcePath);
    return project.isInside(abs) ? abs : null;
  }

  bool _isLocalClass(ClassElement el) => _localLibraryPathOf(el) != null;

  bool _isLocalLibrary(LibraryElement lib) => _localLibraryPathOf(lib) != null;

  bool _isIgnoredClass(ClassElement el) => hasElementAnnotation(el, 'PatchIgnore');

  void _emitDeclarations(ResolvedUnitResult unit, StringBuffer sb, int ind) {
    final classes = <ClassDeclaration>[];
    for (final d in unit.unit.declarations) {
      if (d is ClassDeclaration) {
        if (hasAnnotation(d, 'PatchIgnore')) continue;
        classes.add(d);
      } else if (d is FunctionDeclaration) {
        if (hostChannelOf(d, d.name.lexeme) != null) {
          continue; // 顶层宿主函数：没有 JS 载体，不产出同名函数
        }
        final public = !d.name.lexeme.startsWith('_');
        _emitTopLevelFunction(d, sb, ind, exportPrefix: public ? 'export ' : '');
      } else if (d is TopLevelVariableDeclaration) {
        _emitTopLevelVariable(d, sb, ind);
      } else if (d is FunctionTypeAlias ||
          d is GenericTypeAlias ||
          d is EnumDeclaration ||
          d is ClassTypeAlias ||
          d is MixinDeclaration ||
          d is ExtensionDeclaration) {
        _fail(d, '不支持的顶层声明：${d.runtimeType}');
      } else {
        _fail(d, '不支持的顶层声明：${d.runtimeType}');
      }
    }
    // 同类之间按继承关系拓扑排序（父类先发射，避免 JS 类声明 TDZ）
    final byName = <String, ClassDeclaration>{
      for (final c in classes) c.name.lexeme: c,
    };
    final done = <String>{};
    void emit(ClassDeclaration c) {
      final name = c.name.lexeme;
      if (!done.add(name)) return;
      final sup = c.extendsClause?.superclass.element;
      if (sup is ClassElement && byName.containsKey(sup.name)) {
        emit(byName[sup.name]!);
      }
      final public = !name.startsWith('_');
      _emitClass(c, sb, ind, exportPrefix: public ? 'export ' : '');
    }

    for (final c in classes) {
      emit(c);
    }
  }

  void _emitTopLevelFunction(
    FunctionDeclaration d,
    StringBuffer sb,
    int ind, {
    String exportPrefix = '',
  }) {
    final fe = d.functionExpression;
    if (fe.typeParameters != null) _fail(d, '不支持泛型函数：${d.name.lexeme}');
    if (fe.body.isAsynchronous) _fail(d, '不支持 async/await');
    if (fe.body.isGenerator) _fail(d, '不支持生成器函数（sync*/async*）');
    final plan = _paramPlan(fe.parameters, ind);
    final body = _functionBody(fe.body, ind, prologue: plan.prologue);
    sb.writeln('${_ind(ind)}${exportPrefix}function ${d.name.lexeme}(${plan.jsParams.join(', ')}) $body');
  }

  void _emitTopLevelVariable(TopLevelVariableDeclaration d, StringBuffer sb, int ind) {
    for (final v in d.variables.variables) {
      final name = v.name.lexeme;
      final init = v.initializer == null ? 'null' : _expr(v.initializer!, ind);
      final exportPrefix = name.startsWith('_') ? '' : 'export ';
      sb.writeln('${_ind(ind)}${exportPrefix}let $name = $init;');
    }
  }

  // ---------------------------------------------------------------------------
  // 类
  // ---------------------------------------------------------------------------

  void _emitClass(
    ClassDeclaration node,
    StringBuffer sb,
    int ind, {
    String exportPrefix = '',
  }) {
    final className = node.name.lexeme;
    // 宿主对象代理类：类上的 @HostInjected('Type') → 同名 JS 类继承
    // __df.FlameProxy（继承 __df.HandleObject），成员访问经 __memberGet/Set/Call 分派到 Handle.call/get/set 通道。
    final proxyType = hostChannelOf(node, className);
    if (proxyType != null) {
      _emitProxyClass(
        node,
        sb,
        ind,
        exportPrefix: exportPrefix,
        proxyType: proxyType,
      );
      return;
    }
    // 宿主注入类：类照常产出同名 JS 类，只保留被 @HostInjected 标注的成员，
    // 方法体整体换成 `_app_host_.invoke(通道, 载荷)`；字段 / 其它方法 / import
    // 不产出（Dart 方法体不翻译，它引用的类型也不会进入产物）。
    if (node.members.whereType<MethodDeclaration>().any(
        (m) => m.isStatic && hostChannelOf(m, m.name.lexeme) != null)) {
      _emitHostClass(node, sb, ind, exportPrefix: exportPrefix);
      return;
    }
    if (node.abstractKeyword != null) _fail(node, '不支持抽象类：$className');
    if (node.withClause != null) {
      _fail(node, '不支持 mixin / with：$className');
    }
    if (node.typeParameters != null) _fail(node, '不支持泛型类：$className');
    if (node.implementsClause != null) _fail(node, '不支持 implements：$className');

    String? superJs;
    final ext = node.extendsClause?.superclass;
    if (ext != null) {
      final el = ext.element;
      if (el is! ClassElement) {
        _fail(node, '无法解析的父类：${ext.name.lexeme}');
      }
      final prefix = ext.importPrefix?.name.lexeme;
      if (isScriptApiElement(el)) {
        if (prefix != null) {
          final target = _prefixes[prefix];
          if (target == null || !target.isApi) {
            _fail(node, '无法解析的父类：$prefix.${ext.name.lexeme}');
          }
          superJs = _apiRef(el, prefix: prefix);
        } else {
          superJs = _apiRef(el);
        }
      } else if (_isLocalClass(el)) {
        if (_isIgnoredClass(el)) {
          _fail(node, '不能继承被 @PatchIgnore 标记的类：${el.name}');
        }
        if (prefix != null) {
          _requireLocalPrefix(node, prefix);
          _usedPrefixes.add(prefix);
          superJs = '$prefix.${el.name}';
        } else {
          _dep(el, el.name ?? '');
          superJs = el.name;
        }
      } else {
        _fail(node, '不支持的父类：${el.name}');
      }
    }

    final prevClass = _currentClass;
    final prevInClass = _inClass;
    _currentClass = className;
    _inClass = true;
    try {
      final staticFields = <String>[];
      final instanceFields = <String, String>{};
      final ctors = <ConstructorDeclaration>[];
      final methods = <MethodDeclaration>[];

      for (final m in node.members) {
        if (m is FieldDeclaration) {
          for (final v in m.fields.variables) {
            final name = v.name.lexeme;
            final init = v.initializer == null ? 'null' : _expr(v.initializer!, ind + 1);
            if (m.isStatic) {
              staticFields.add('static $name = $init;');
            } else {
              instanceFields[name] = init;
            }
          }
        } else if (m is ConstructorDeclaration) {
          ctors.add(m);
        } else if (m is MethodDeclaration) {
          methods.add(m);
        } else {
          _fail(m, '不支持的类成员：${m.runtimeType}');
        }
      }

      if (ctors.length > 1) {
        _fail(node, '每个类仅支持一个构造函数（不支持命名构造函数重载）');
      }
      if (ctors.isNotEmpty && ctors.single.name != null) {
        _fail(ctors.single, '不支持命名构造函数：$className.${ctors.single.name!.lexeme}');
      }

      sb.writeln('${_ind(ind)}${exportPrefix}class $className${superJs != null ? ' extends $superJs' : ''} {');
      for (final f in staticFields) {
        sb.writeln('${_ind(ind + 1)}$f');
      }
      if (ctors.isEmpty) {
        _emitSyntheticCtor(sb, ind + 1, hasSuper: superJs != null, instanceFields: instanceFields);
      } else {
        _emitCtor(ctors.single, sb, ind + 1, hasSuper: superJs != null, instanceFields: instanceFields);
      }
      for (final m in methods) {
        _emitMethod(m, sb, ind + 1);
      }
      sb.writeln('${_ind(ind)}}');
    } finally {
      _currentClass = prevClass;
      _inClass = prevInClass;
    }
  }

  void _emitSyntheticCtor(
    StringBuffer sb,
    int ind, {
    required bool hasSuper,
    required Map<String, String> instanceFields,
  }) {
    final lines = <String>[];
    if (hasSuper) lines.add('super();');
    for (final e in instanceFields.entries) {
      lines.add('this.${e.key} = ${e.value};');
    }
    if (lines.isEmpty) {
      sb.writeln('${_ind(ind)}constructor() {}');
      return;
    }
    sb.writeln('${_ind(ind)}constructor() {');
    for (final l in lines) {
      sb.writeln('${_ind(ind + 1)}$l');
    }
    sb.writeln('${_ind(ind)}}');
  }

  void _emitCtor(
    ConstructorDeclaration ctor,
    StringBuffer sb,
    int ind, {
    required bool hasSuper,
    required Map<String, String> instanceFields,
  }) {
    if (ctor.factoryKeyword != null) _fail(ctor, '不支持 factory 构造函数');
    if (ctor.constKeyword != null) _fail(ctor, '不支持 const 构造函数');
    if (ctor.body.isAsynchronous || ctor.body.isGenerator) {
      _fail(ctor, '不支持 async / 生成器构造函数');
    }

    final plan = _paramPlan(ctor.parameters, ind + 1, isCtor: true);

    String? superCall;
    final initializerLines = <String>[];
    for (final init in ctor.initializers) {
      if (init is ConstructorFieldInitializer) {
        final field = init.fieldName.name;
        initializerLines.add('this.$field = ${_expr(init.expression, ind + 1)};');
      } else if (init is SuperConstructorInvocation) {
        if (init.constructorName != null) _fail(init, '不支持命名 super 构造函数');
        superCall = 'super(${_callArgs(init.argumentList, ind + 1)});';
      } else {
        _fail(init, '不支持的构造函数初始化项：${init.runtimeType}');
      }
    }

    final bodyLines = <String>[];
    final body = ctor.body;
    if (body is BlockFunctionBody) {
      for (final s in body.block.statements) {
        bodyLines.add(_stmt(s, ind + 1));
      }
    } else if (body is EmptyFunctionBody) {
      // no body
    } else {
      _fail(body, '不支持的构造函数体：${body.runtimeType}');
    }

    sb.writeln('${_ind(ind)}constructor(${plan.jsParams.join(', ')}) {');
    // 具名/可选位置形参的缺省局部变量先声明（不触碰 this），再调用 super：
    // JS 派生类构造函数里访问 this 之前必须先调用 super。
    for (final p in plan.prologue) {
      sb.writeln('${_ind(ind + 1)}$p');
    }
    if (superCall != null) {
      sb.writeln('${_ind(ind + 1)}$superCall');
    } else if (hasSuper) {
      sb.writeln('${_ind(ind + 1)}super();');
    }
    for (final e in instanceFields.entries) {
      sb.writeln('${_ind(ind + 1)}this.${e.key} = ${e.value};');
    }
    for (final f in plan.fieldFormals) {
      sb.writeln('${_ind(ind + 1)}this.$f = $f;');
    }
    for (final l in initializerLines) {
      sb.writeln('${_ind(ind + 1)}$l');
    }
    for (final l in bodyLines) {
      sb.writeln('${_ind(ind + 1)}${_indentMultiline(l, ind + 1)}');
    }
    sb.writeln('${_ind(ind)}}');
  }

  void _emitMethod(MethodDeclaration m, StringBuffer sb, int ind) {
    if (hostChannelOf(m, m.name.lexeme) != null) {
      _fail(m, '@HostInjected 只能标注 static 方法 / static getter：${m.name.lexeme}');
    }
    if (m.isOperator) _fail(m, '不支持运算符重载：${m.name.lexeme}');
    if (m.isAbstract) _fail(m, '不支持抽象方法：${m.name.lexeme}');
    if (m.typeParameters != null) _fail(m, '不支持泛型方法：${m.name.lexeme}');
    final body = m.body;
    if (body.isAsynchronous) _fail(m, '不支持 async/await（方法 ${m.name.lexeme}）');
    if (body.isGenerator) _fail(m, '不支持生成器方法（方法 ${m.name.lexeme}）');

    final staticPrefix = m.isStatic ? 'static ' : '';
    final name = m.name.lexeme;
    if (m.isGetter) {
      sb.writeln('${_ind(ind)}${staticPrefix}get $name() ${_functionBody(body, ind)}');
      return;
    }
    if (m.isSetter) {
      final plan = _paramPlan(m.parameters, ind);
      sb.writeln('${_ind(ind)}${staticPrefix}set $name(${plan.jsParams.join(', ')}) '
          '${_functionBody(body, ind, prologue: plan.prologue)}');
      return;
    }
    final plan = _paramPlan(m.parameters, ind);
    sb.writeln('${_ind(ind)}${staticPrefix}$name(${plan.jsParams.join(', ')}) '
        '${_functionBody(body, ind, prologue: plan.prologue)}');
  }

  /// 宿主注入类：类照常产出同名 JS 类，只保留被 `@HostInjected` 标注的成员，
  /// 方法体整体换成 `_app_host_.invoke(通道, 载荷)`（与 dynamic_flutter 一致）。
  ///
  /// 载荷形态与调用点的通用约定一致（位置实参在前、具名实参压成尾参对象），
  /// 因此从 `arguments` 重建：
  /// - 纯位置：`arguments` 原样（可选位置缺省的不补 undefined，宿主走默认值）；
  /// - 纯具名：调用点把具名实参压成第一个实参，整个对象就是具名表；
  /// - 混合：前 N 个是位置实参，第 N 个是具名对象 → `{"@args": [...], ...named}`。
  void _emitHostClass(
    ClassDeclaration node,
    StringBuffer sb,
    int ind, {
    String exportPrefix = '',
  }) {
    final className = node.name.lexeme;
    sb.writeln('${_ind(ind)}${exportPrefix}class $className {');
    for (final m in node.members.whereType<MethodDeclaration>()) {
      final channel = hostChannelOf(m, m.name.lexeme);
      if (channel == null) continue;
      if (m.isOperator) _fail(m, '不支持运算符重载：${m.name.lexeme}');
      if (m.isAbstract) _fail(m, '宿主注入成员不能是抽象方法：${m.name.lexeme}');
      if (m.typeParameters != null) _fail(m, '不支持泛型方法：${m.name.lexeme}');
      if (!m.isStatic) {
        _fail(m, '@HostInjected 只能标注 static 方法 / static getter：${m.name.lexeme}');
      }
      if (m.isSetter) _fail(m, '@HostInjected 不支持 setter：${m.name.lexeme}');
      final chJs = jsonEncode(channel);
      final bodyInd = ind + 2;
      final String invokeBody;
      if (m.isGetter) {
        invokeBody = '{\n${_ind(bodyInd)}return _app_host_.invoke($chJs, []);\n${_ind(ind + 1)}}';
        sb.writeln('${_ind(ind + 1)}static get ${m.name.lexeme}() $invokeBody');
        continue;
      }
      final params = m.parameters?.parameters ?? const <FormalParameter>[];
      final positionalCount = params.where((p) => !p.isNamed).length;
      final hasNamed = params.any((p) => p.isNamed);
      if (!hasNamed) {
        invokeBody = '{\n'
            '${_ind(bodyInd)}return _app_host_.invoke($chJs, '
            'Array.prototype.slice.call(arguments));\n'
            '${_ind(ind + 1)}}';
      } else if (positionalCount == 0) {
        invokeBody = '{\n'
            '${_ind(bodyInd)}return _app_host_.invoke($chJs, '
            'arguments.length ? arguments[0] : {});\n'
            '${_ind(ind + 1)}}';
      } else {
        invokeBody = '{\n'
            '${_ind(bodyInd)}const __positional = '
            'Array.prototype.slice.call(arguments, 0, $positionalCount);\n'
            '${_ind(bodyInd)}const __named = arguments.length > $positionalCount '
            '? arguments[$positionalCount] : {};\n'
            '${_ind(bodyInd)}return _app_host_.invoke($chJs, '
            'Object.assign({ "@args": __positional }, __named));\n'
            '${_ind(ind + 1)}}';
      }
      // 声明签名照常按 1:1 翻译（位置形参按原名；有具名形参时追加尾参对象）。
      final sig = _paramPlan(m.parameters, ind + 1).jsParams.join(', ');
      sb.writeln('${_ind(ind + 1)}static ${m.name.lexeme}($sig) $invokeBody');
    }
    sb.writeln('${_ind(ind)}}');
  }

  /// 宿主对象代理类：类照常产出同名 JS 类并 `extends __df.FlameProxy`。
  ///
  /// - 构造函数把 Dart 构造实参打成载荷发 `Handle.create`（kind='flame'）换回宿主句柄；
  /// - getter / setter / 方法分别经基类 `this.__memberGet/Set/Call` 分派，
  ///   与 dynamic_flutter 的 `JsHandleObject.__memberGet/Set/Call` 同一约定；
  ///   同一句柄在宿主侧对应真实 Flame 实例（World / PositionComponent ...）；
  /// - 子类构造函数用 `__df.FlameProxy.__init` 作为隐藏令牌沿继承链传递，
  ///   最终只创建一次宿主对象；
  /// - 类定义后执行 `__df.flame.register(type, ClassName)`，供宿主返回的对象
  ///   引用按类型还原成对应代理类实例。
  void _emitProxyClass(
    ClassDeclaration node,
    StringBuffer sb,
    int ind, {
    String exportPrefix = '',
    required String proxyType,
  }) {
    final className = node.name.lexeme;
    if (node.typeParameters != null) {
      _fail(node, '代理类不支持泛型类：$className');
    }
    if (node.withClause != null) _fail(node, '代理类不支持 with：$className');

    String? parentJs;
    final ext = node.extendsClause?.superclass;
    if (ext != null) {
      if (ext.importPrefix != null) {
        _fail(node, '代理类的父类不支持 import 前缀：${ext.toSource()}');
      }
      parentJs = ext.name.lexeme;
    }

    ConstructorDeclaration? ctor;
    for (final m in node.members) {
      if (m is ConstructorDeclaration) {
        if (m.name == null) {
          ctor = m;
        } else if (!m.name!.lexeme.startsWith('_')) {
          _fail(m, '代理类不支持命名构造函数：$className.${m.name!.lexeme}');
        }
      }
    }

    sb.writeln(
      '${_ind(ind)}${exportPrefix}class $className '
      'extends ${parentJs ?? '__df.FlameProxy'} {',
    );
    if (ctor == null) {
      // 没有公开无名构造（如 World / Component）：只接受子类令牌透传。
      sb.writeln('${_ind(ind + 1)}constructor(__init) {');
      sb.writeln('${_ind(ind + 2)}if (__df.FlameProxy.__isInit(__init)) {');
      sb.writeln('${_ind(ind + 3)}super(__init);');
      sb.writeln('${_ind(ind + 2)}} else {');
      sb.writeln(
        '${_ind(ind + 3)}super(__df.FlameProxy.__init(${jsonEncode(proxyType)}, {}));',
      );
      sb.writeln('${_ind(ind + 2)}}');
      sb.writeln('${_ind(ind + 1)}}');
    } else {
      if (ctor.factoryKeyword != null) {
        _fail(ctor, '代理类不支持 factory 构造函数');
      }
      if (ctor.body.isAsynchronous || ctor.body.isGenerator) {
        _fail(ctor, '代理类构造函数不支持 async / 生成器');
      }
      final spec = _proxyArgs(ctor.parameters, ind + 2, isCtor: true);
      sb.writeln(
        '${_ind(ind + 1)}constructor(${spec.jsParams.join(', ')}) {',
      );
      // 子类构造时父类收到隐藏令牌：直接透传，不按普通参数解构。
      sb.writeln('${_ind(ind + 2)}if (__df.FlameProxy.__isInit(arguments[0])) {');
      sb.writeln('${_ind(ind + 3)}super(arguments[0]);');
      sb.writeln('${_ind(ind + 2)}} else {');
      for (final p in spec.prologue) {
        sb.writeln('${_ind(ind + 3)}$p');
      }
      sb.writeln(
        '${_ind(ind + 3)}super(__df.FlameProxy.__init(${jsonEncode(proxyType)}, ${spec.payload}));',
      );
      sb.writeln('${_ind(ind + 2)}}');
      sb.writeln('${_ind(ind + 1)}}');
    }

    for (final m in node.members.whereType<MethodDeclaration>()) {
      final name = m.name.lexeme;
      if (name.startsWith('_')) continue;
      if (m.isStatic) _fail(m, '代理类不支持 static 成员：$className.$name');
      if (m.isOperator) _fail(m, '代理类不支持运算符重载：$className.$name');
      if (m.typeParameters != null) {
        _fail(m, '代理类不支持泛型方法：$className.$name');
      }
      if (m.isGetter) {
        sb.writeln('${_ind(ind + 1)}get $name() {');
        sb.writeln(
          '${_ind(ind + 2)}return this.__memberGet(${jsonEncode(name)});',
        );
        sb.writeln('${_ind(ind + 1)}}');
        continue;
      }
      if (m.isSetter) {
        final params = m.parameters?.parameters ?? const <FormalParameter>[];
        if (params.length != 1 || params.single.isNamed) {
          _fail(m, '代理类 setter 必须恰好一个位置形参：$className.$name');
        }
        final raw = params.single;
        final inner = raw is DefaultFormalParameter ? raw.parameter : raw;
        final pname = inner.name?.lexeme;
        if (pname == null) _fail(m, '代理类 setter 缺少形参名：$className.$name');
        sb.writeln('${_ind(ind + 1)}set $name($pname) {');
        sb.writeln(
          '${_ind(ind + 2)}this.__memberSet(${jsonEncode(name)}, $pname);',
        );
        sb.writeln('${_ind(ind + 1)}}');
        continue;
      }
      final spec = _proxyArgs(m.parameters, ind + 2);
      sb.writeln('${_ind(ind + 1)}$name(${spec.jsParams.join(', ')}) {');
      for (final p in spec.prologue) {
        sb.writeln('${_ind(ind + 2)}$p');
      }
      sb.writeln(
        '${_ind(ind + 2)}return this.__memberCall(${jsonEncode(name)}, ${spec.payload});',
      );
      sb.writeln('${_ind(ind + 1)}}');
    }
    sb.writeln('${_ind(ind)}}');
    sb.writeln(
      '${_ind(ind)}__df.flame.register(${jsonEncode(proxyType)}, $className);',
    );
  }

  /// 代理类构造/方法实参 → JS 形参 + 前导 + 宿主载荷。
  ({List<String> jsParams, List<String> prologue, String payload}) _proxyArgs(
    FormalParameterList? params,
    int ind, {
    bool isCtor = false,
  }) {
    final plan = _paramPlan(params, ind, isCtor: isCtor);
    final pos = <String>[];
    final named = <String>[];
    for (final param in params?.parameters ?? const <FormalParameter>[]) {
      final inner = param is DefaultFormalParameter ? param.parameter : param;
      if (inner is FieldFormalParameter) {
        _fail(param, '代理类不支持字段形参');
      }
      final name = inner.name?.lexeme;
      if (name == null) _fail(param, '代理类形参缺少名字');
      if (param.isNamed) {
        named.add('${jsonEncode(name)}: $name');
      } else {
        pos.add(name);
      }
    }
    final String payload;
    if (named.isEmpty) {
      payload = '[${pos.join(', ')}]';
    } else if (pos.isEmpty) {
      payload = '{${named.join(', ')}}';
    } else {
      payload = '{"@args": [${pos.join(', ')}], ${named.join(', ')}}';
    }
    return (jsParams: plan.jsParams, prologue: plan.prologue, payload: payload);
  }

  String _functionBody(FunctionBody body, int ind, {List<String> prologue = const []}) {
    if (body is BlockFunctionBody) {
      final sb = StringBuffer('{\n');
      for (final p in prologue) {
        sb.writeln('${_ind(ind + 1)}$p');
      }
      for (final s in body.block.statements) {
        sb.writeln('${_ind(ind + 1)}${_indentMultiline(_stmt(s, ind + 1), ind + 1)}');
      }
      sb.write('${_ind(ind)}}');
      return sb.toString();
    }
    if (body is ExpressionFunctionBody) {
      final e = body.expression;
      final sb = StringBuffer('{\n');
      for (final p in prologue) {
        sb.writeln('${_ind(ind + 1)}$p');
      }
      if (e is ThrowExpression) {
        sb.writeln('${_ind(ind + 1)}throw ${_expr(e.expression, ind + 1)};');
      } else {
        sb.writeln('${_ind(ind + 1)}return ${_expr(e, ind + 1)};');
      }
      sb.write('${_ind(ind)}}');
      return sb.toString();
    }
    _fail(body, '不支持的函数体：${body.runtimeType}');
  }

  /// Dart 形参表 → JS 签名 + 函数体前导（构造函数 / 方法 / 顶层函数 / 闭包共用）。
  ///
  /// 调用约定（全仓库唯一，与 dynamic_flutter 一致）：位置实参在前、**具名实参
  /// 合并成一个尾参对象**。位置形参按原名进 JS 签名；可选位置形参在函数体开头
  /// 补缺省（Dart 缺省即 null，显式默认值按源码翻译）；具名形参不占位置，函数
  /// 体开头从尾参对象 `__o` 解构出同名局部变量。`required` 具名由 Dart 编译期
  /// 保证调用点会传，运行期不重复检查。
  _ParamPlan _paramPlan(
    FormalParameterList? params,
    int ind, {
    bool isCtor = false,
  }) {
    final plan = _ParamPlan();
    var hasNamed = false;
    for (final param in params?.parameters ?? const <FormalParameter>[]) {
      if (param is FunctionTypedFormalParameter) _fail(param, '不支持函数类型形参');
      final inner = param is DefaultFormalParameter ? param.parameter : param;
      if (inner is FunctionTypedFormalParameter) _fail(param, '不支持函数类型形参');
      final name = inner.name?.lexeme;
      if (name == null) _fail(param, '不支持匿名的函数类型形参');
      if (inner is SuperFormalParameter) _fail(param, '不支持 super 形参');
      if (inner is FieldFormalParameter) {
        if (!isCtor) _fail(param, '字段形参只能出现在构造函数');
        if (inner.parameters != null) _fail(param, '不支持带参数列表的字段形参');
        plan.fieldFormals.add(name);
      }
      String? defaultJs;
      if (param is DefaultFormalParameter && param.defaultValue != null) {
        defaultJs = _expr(param.defaultValue!, ind);
      }
      if (param.isNamed) {
        hasNamed = true;
        plan.prologue.add(
          'let $name = (__o && __o.$name !== undefined) ? __o.$name : ${defaultJs ?? 'null'};',
        );
      } else {
        plan.jsParams.add(name);
        if (param is DefaultFormalParameter) {
          plan.prologue.add(
            '$name = ($name === undefined) ? ${defaultJs ?? 'null'} : $name;',
          );
        }
      }
    }
    if (hasNamed) plan.jsParams.add('__o');
    return plan;
  }

  List<Expression> _posArgExpressions(ArgumentList args) {
    final out = <Expression>[];
    for (final a in args.arguments) {
      if (a is NamedExpression) {
        _fail(a, '该调用不支持具名实参：${a.name.label.name}');
      }
      out.add(a);
    }
    return out;
  }

  String _posArgs(ArgumentList args, int ind) {
    return _posArgExpressions(args).map((e) => _expr(e, ind)).join(', ');
  }

  /// 通用调用实参：位置实参按序、具名实参合并成一个尾参对象（唯一的调用约定，
  /// 与形参声明的 `__o` 解构一一对应）。宿主侧由 `Function.apply` 还原。
  String _callArgs(ArgumentList args, int ind) {
    final pos = <String>[];
    final named = <String>[];
    for (final a in args.arguments) {
      if (a is NamedExpression) {
        named.add('${jsonEncode(a.name.label.name)}: ${_expr(a.expression, ind)}');
      } else {
        pos.add(_expr(a, ind));
      }
    }
    if (named.isEmpty) return pos.join(', ');
    return [...pos, '{${named.join(', ')}}'].join(', ');
  }

  /// 顶层 `@HostInjected` 函数调用点的载荷：纯位置 → 数组；纯具名 → 对象；
  /// 混合 → 对象 + `"@args"` 键装位置实参（与 dynamic_flutter 同一约定）。
  String _hostPayload(ArgumentList args, int ind) {
    final pos = <String>[];
    final named = <String>[];
    for (final a in args.arguments) {
      if (a is NamedExpression) {
        named.add('${jsonEncode(a.name.label.name)}: ${_expr(a.expression, ind)}');
      } else {
        pos.add(_expr(a, ind));
      }
    }
    if (named.isEmpty) return '[${pos.join(', ')}]';
    if (pos.isEmpty) return '{${named.join(', ')}}';
    return '{"@args": [${pos.join(', ')}], ${named.join(', ')}}';
  }

  // ---------------------------------------------------------------------------
  // 语句
  // ---------------------------------------------------------------------------

  String _stmt(Statement s, int ind) {
    if (s is Block) return _block(s, ind);
    if (s is VariableDeclarationStatement) {
      final decls = s.variables.variables;
      final lines = <String>[];
      for (final v in decls) {
        final name = v.name.lexeme;
        final init = v.initializer == null ? 'null' : _expr(v.initializer!, ind + 1);
        lines.add('let $name = $init;');
      }
      if (lines.length == 1) return lines.single;
      final sb = StringBuffer('{\n');
      for (final l in lines) {
        sb.writeln('${_ind(ind + 1)}$l');
      }
      sb.write('${_ind(ind)}}');
      return sb.toString();
    }
    if (s is ExpressionStatement) {
      return '${_expr(s.expression, ind)};';
    }
    if (s is IfStatement) {
      final sb = StringBuffer('if (${_expr(s.expression, ind)}) ');
      sb.write(_asBlock(s.thenStatement, ind));
      if (s.elseStatement != null) {
        sb.write(' else ');
        sb.write(_asBlock(s.elseStatement!, ind));
      }
      return sb.toString();
    }
    if (s is ForStatement) {
      final parts = s.forLoopParts;
      if (parts is ForParts) {
        String init = '';
        if (parts is ForPartsWithDeclarations) {
          init = parts.variables.variables.map((v) {
            final initExpr = v.initializer == null ? 'null' : _expr(v.initializer!, ind);
            return 'let ${v.name.lexeme} = $initExpr';
          }).join(', ');
        } else if (parts is ForPartsWithExpression) {
          init = parts.initialization == null ? '' : _expr(parts.initialization!, ind);
        } else {
          _fail(parts, '不支持的 for 循环头部：${parts.runtimeType}');
        }
        final cond = parts.condition == null ? '' : _expr(parts.condition!, ind);
        final upd = parts.updaters.map((u) => _expr(u, ind)).join(', ');
        return 'for ($init; $cond; $upd) ${_asBlock(s.body, ind)}';
      }
      if (parts is ForEachPartsWithDeclaration) {
        final name = parts.loopVariable.name.lexeme;
        return 'for (const $name of ${_expr(parts.iterable, ind)}) ${_asBlock(s.body, ind)}';
      }
      if (parts is ForEachPartsWithIdentifier) {
        final name = parts.identifier.name;
        return 'for (const $name of ${_expr(parts.iterable, ind)}) ${_asBlock(s.body, ind)}';
      }
      _fail(parts, '不支持的 for-in 头部（v1 不支持 for-in 模式解构）');
    }
    if (s is WhileStatement) {
      return 'while (${_expr(s.condition, ind)}) ${_asBlock(s.body, ind)}';
    }
    if (s is DoStatement) {
      return 'do ${_asBlock(s.body, ind)} while (${_expr(s.condition, ind)});';
    }
    if (s is ReturnStatement) {
      if (s.expression == null) return 'return;';
      return 'return ${_expr(s.expression!, ind)};';
    }
    if (s is BreakStatement) {
      if (s.label != null) _fail(s, '不支持带标签的 break');
      return 'break;';
    }
    if (s is ContinueStatement) {
      if (s.label != null) _fail(s, '不支持带标签的 continue');
      return 'continue;';
    }
    if (s is SwitchStatement) {
      final sb = StringBuffer('switch (${_expr(s.expression, ind)}) {\n');
      for (final member in s.members) {
        if (member.labels.isNotEmpty) _fail(member, '不支持带标签的 switch case');
        if (member is SwitchCase) {
          sb.writeln('${_ind(ind + 1)}case ${_expr(member.expression, ind + 1)}:');
          for (final st in member.statements) {
            sb.writeln('${_ind(ind + 2)}${_indentMultiline(_stmt(st, ind + 2), ind + 2)}');
          }
        } else if (member is SwitchDefault) {
          sb.writeln('${_ind(ind + 1)}default:');
          for (final st in member.statements) {
            sb.writeln('${_ind(ind + 2)}${_indentMultiline(_stmt(st, ind + 2), ind + 2)}');
          }
        } else {
          _fail(member, '不支持的 switch 分支：${member.runtimeType}');
        }
      }
      sb.write('${_ind(ind)}}');
      return sb.toString();
    }
    if (s is TryStatement) {
      final clauses = s.catchClauses;
      if (clauses.length > 1) _fail(s, 'v1 仅支持单个 catch 子句');
      final sb = StringBuffer('try ${_block(s.body, ind)}');
      if (clauses.isNotEmpty) {
        final c = clauses.single;
        if (c.exceptionType != null || c.onKeyword != null) {
          _fail(c, 'v1 不支持 on 类型捕获（请用 catch (e)）');
        }
        if (c.stackTraceParameter != null) _fail(c, 'v1 不支持 catch 的堆栈参数');
        final param = c.exceptionParameter?.name.lexeme;
        if (param == null) _fail(c, 'catch 缺少异常参数');
        sb.write(' catch ($param) ${_block(c.body, ind)}');
      }
      if (s.finallyBlock != null) {
        sb.write(' finally ${_block(s.finallyBlock!, ind)}');
      }
      return sb.toString();
    }
    if (s is EmptyStatement) return ';';
    _fail(s, '不支持的语句：${s.runtimeType}（${s.toSource()}）');
  }

  String _asBlock(Statement st, int ind) {
    if (st is Block) return _block(st, ind);
    return '{\n${_ind(ind + 1)}${_indentMultiline(_stmt(st, ind + 1), ind + 1)}\n${_ind(ind)}}';
  }

  String _block(Block b, int ind) {
    final sb = StringBuffer('{\n');
    for (final s in b.statements) {
      sb.writeln('${_ind(ind + 1)}${_indentMultiline(_stmt(s, ind + 1), ind + 1)}');
    }
    sb.write('${_ind(ind)}}');
    return sb.toString();
  }

  String _indentMultiline(String text, int ind) {
    final lines = text.split('\n');
    if (lines.length <= 1) return text;
    final pad = _ind(ind);
    return [lines.first, ...lines.skip(1).map((l) => l.isEmpty ? l : '$pad$l')].join('\n');
  }

  String _ind(int n) => '  ' * n;

  // ---------------------------------------------------------------------------
  // 表达式
  // ---------------------------------------------------------------------------

  String _expr(Expression e, int ind, {bool writeTarget = false, Element? writeElement}) {
    if (e is ParenthesizedExpression) {
      return '(${_expr(e.expression, ind, writeTarget: writeTarget, writeElement: writeElement)})';
    }
    if (e is IntegerLiteral) return _intLiteral(e);
    if (e is DoubleLiteral) return e.literal.lexeme.replaceAll('_', '');
    if (e is BooleanLiteral) return e.value ? 'true' : 'false';
    if (e is NullLiteral) return 'null';
    if (e is SimpleStringLiteral) return jsonEncode(e.value);
    if (e is StringInterpolation) return _stringInterpolation(e, ind);
    if (e is AdjacentStrings) {
      return '(${e.strings.map((s) => _expr(s, ind)).join(' + ')})';
    }
    if (e is ListLiteral) return _listLiteral(e, ind);
    if (e is SetOrMapLiteral) return _mapLiteral(e, ind);
    if (e is SimpleIdentifier) {
      return _simpleIdentifier(e, writeTarget: writeTarget, writeElement: writeElement);
    }
    if (e is PrefixedIdentifier) return _prefixedIdentifier(e, ind);
    if (e is PropertyAccess) return _propertyAccess(e, ind);
    if (e is MethodInvocation) return _methodInvocation(e, ind);
    if (e is InstanceCreationExpression) return _instanceCreation(e, ind);
    if (e is FunctionExpression) return _closure(e, ind);
    if (e is FunctionExpressionInvocation) {
      final fn = _expr(e.function, ind);
      return '($fn)(${_callArgs(e.argumentList, ind)})';
    }
    if (e is IndexExpression) {
      final target = _expr(e.realTarget, ind);
      final index = _expr(e.index, ind);
      return e.isNullAware == true ? '($target)?.[$index]' : '($target)[$index]';
    }
    if (e is AssignmentExpression) {
      final lhs = _expr(e.leftHandSide, ind, writeTarget: true, writeElement: e.writeElement);
      final rhs = _expr(e.rightHandSide, ind);
      final op = e.operator.lexeme;
      if (op == '~/=') return '($lhs = Math.trunc(($lhs) / ($rhs)))';
      return '($lhs $op $rhs)';
    }
    if (e is BinaryExpression) {
      final l = _expr(e.leftOperand, ind);
      final r = _expr(e.rightOperand, ind);
      final op = e.operator.lexeme;
      if (op == '~/') return 'Math.trunc(($l) / ($r))';
      return '($l $op $r)';
    }
    if (e is PrefixExpression) {
      final op = e.operator.lexeme;
      return '($op${_expr(e.operand, ind)})';
    }
    if (e is PostfixExpression) {
      final op = e.operator.lexeme;
      final operand = _expr(e.operand, ind);
      if (op == '!') return '($operand)'; // 非空断言：JS 侧擦除
      return '($operand$op)';
    }
    if (e is ConditionalExpression) {
      final c = _expr(e.condition, ind);
      final t = _expr(e.thenExpression, ind);
      final f = _expr(e.elseExpression, ind);
      return '($c ? $t : $f)';
    }
    if (e is IsExpression) return _isExpression(e, ind);
    if (e is AsExpression) return '(${_expr(e.expression, ind)})';
    if (e is ThrowExpression) {
      return '(() => { throw ${_expr(e.expression, ind)}; })()';
    }
    if (e is ThisExpression) return 'this';
    _fail(e, '不支持的表达式：${e.runtimeType}（${e.toSource()}）');
  }

  String _intLiteral(IntegerLiteral e) {
    final lex = e.literal.lexeme.replaceAll('_', '');
    if (lex.startsWith('0x') || lex.startsWith('0X')) {
      return '${e.value ?? BigInt.parse(lex.substring(2), radix: 16)}';
    }
    return lex;
  }

  String _stringInterpolation(StringInterpolation e, int ind) {
    final parts = <String>[];
    for (final el in e.elements) {
      if (el is InterpolationString) {
        parts.add(jsonEncode(el.value));
      } else if (el is InterpolationExpression) {
        parts.add('(${_expr(el.expression, ind)})');
      } else {
        _fail(el, '不支持的字符串插值片段：${el.runtimeType}');
      }
    }
    if (parts.isEmpty) return '""';
    if (e.elements.first is InterpolationExpression) {
      parts.insert(0, '""');
    }
    return '(${parts.join(' + ')})';
  }

  String _listLiteral(ListLiteral e, int ind) {
    final items = <String>[];
    for (final el in e.elements) {
      if (el is Expression) {
        items.add(_expr(el, ind));
      } else if (el is SpreadElement) {
        items.add('...(${_expr(el.expression, ind)})');
      } else {
        _fail(el, '不支持的集合元素：${el.runtimeType}');
      }
    }
    return '[${items.join(', ')}]';
  }

  String _mapLiteral(SetOrMapLiteral e, int ind) {
    final entries = <String>[];
    for (final el in e.elements) {
      if (el is MapLiteralEntry) {
        entries.add('[${_expr(el.key, ind)}]: ${_expr(el.value, ind)}');
      } else if (el is SpreadElement) {
        entries.add('...(${_expr(el.expression, ind)})');
      } else {
        _fail(el, 'v1 仅支持 Map 字面量（不支持 Set 字面量）');
      }
    }
    return '{${entries.join(', ')}}';
  }

  String _simpleIdentifier(SimpleIdentifier e, {bool writeTarget = false, Element? writeElement}) {
    final el = e.element ?? writeElement;
    if (el != null && el.library?.uri.toString() == 'dart:math') {
      final mapped = _mathFunctions[el.name] ?? _mathConstants[el.name];
      if (mapped != null) return 'Math.$mapped';
      _fail(e, '不支持的 dart:math 成员：${e.name}');
    }
    if (el is ClassElement) {
      if (isScriptApiElement(el)) {
        _requireApiNamed(el);
        return e.name;
      }
      if (_isIgnoredClass(el)) {
        _fail(e, '类 ${el.name} 被 @PatchIgnore 标记，不能参与翻译');
      }
      _dep(el, e.name);
      return e.name;
    }
    if (el is PropertyAccessorElement) {
      // 字段 / 顶层变量的读取在 resolved AST 中解析为隐式 getter（PropertyAccessorElement）。
      final enc = el.enclosingElement;
      if (enc is ClassElement && isScriptApiElement(enc) && enc.name == 'GameScene') {
        // GameScene 由 runtime.js 手写基线提供：world / camera / size / children /
        // restored 等成员在脚本里统一翻译成 this.xxx（JS 版 getter 走宿主通道）。
        _requireApiNamed(enc);
        _requireGameSceneAccessorTypes(enc, el);
        return el.isStatic ? 'GameScene.${e.name}' : 'this.${e.name}';
      }
      if (isScriptApiElement(el)) {
        final channel = hostChannelOfElement(el);
        if (channel != null) {
          _requireApiType(el.returnType);
          return '__df.flame.getter(${jsonEncode(channel)})';
        }
      }
      if (enc is ClassElement && _isLocalClass(enc)) {
        if (_isIgnoredClass(enc)) {
          _fail(e, '类 ${enc.name} 被 @PatchIgnore 标记，不能参与翻译');
        }
        _dep(enc, enc.name ?? '');
        return el.isStatic ? '${enc.name}.${e.name}' : 'this.${e.name}';
      }
      if (enc is LibraryElement && _isLocalLibrary(enc)) {
        _dep(el, _accessorBaseName(el));
        return e.name;
      }
    }
    if (el is TopLevelVariableElement) {
      _dep(el, e.name);
      return e.name;
    }
    if (el is TopLevelFunctionElement) {
      if (hostChannelOfElement(el) != null) {
        _fail(e, '@HostInjected 顶层函数 ${e.name} 只能直接调用');
      }
      _dep(el, e.name);
      return e.name;
    }
    if (el == null) {
      // 赋值左侧的纯写入引用在 resolved AST 中 element / staticType 均为 null
      // （写元素挂在 AssignmentExpression 上），此处仅接受赋值目标位置；
      // 其余未解析引用一律失败（编译错误已在 ScriptProject.resolve 阶段拦截）。
      if (writeTarget) return e.name;
      _fail(e, '无法解析的引用：${e.name}');
    }
    return e.name;
  }

  String _prefixedIdentifier(PrefixedIdentifier e, int ind) {
    final prop = e.identifier;
    final prefixName = e.prefix.name;
    if (_mathPrefixes.contains(prefixName)) {
      final mapped = _mathFunctions[prop.name] ?? _mathConstants[prop.name];
      if (mapped != null) return 'Math.$mapped';
      _fail(e, '不支持的 dart:math 成员：$prefixName.${prop.name}');
    }
    // `p.Foo` / `p.value`：Dart import 前缀 → JS 命名空间（import * as p）
    if (e.prefix.element is PrefixElement) {
      final target = _prefixes[prefixName];
      if (target != null) {
        final propEl = prop.element;
        if (target.isApi) {
          if (propEl is ClassElement && isScriptApiElement(propEl)) {
            return _apiRef(propEl, prefix: prefixName);
          }
          if (propEl is PropertyAccessorElement && isScriptApiElement(propEl)) {
            final channel = hostChannelOfElement(propEl);
            if (channel != null) {
              final rt = propEl.returnType.element;
              if (rt is ClassElement && isScriptApiElement(rt)) {
                _requireApiViaPrefix(rt, prefixName);
              }
              return '__df.flame.getter(${jsonEncode(channel)})';
            }
          }
          _fail(e, '脚本 API 只能通过前缀引用能力类：$prefixName.${prop.name}');
        }
        if (propEl is TopLevelFunctionElement) {
          if (hostChannelOfElement(propEl) != null) {
            _fail(e, '@HostInjected 顶层函数 ${prop.name} 只能直接调用');
          }
        }
        if (propEl is ClassElement && _isIgnoredClass(propEl)) {
          _fail(e, '类 ${propEl.name} 被 @PatchIgnore 标记，不能参与翻译');
        }
        _usedPrefixes.add(prefixName);
        return '$prefixName.${prop.name}';
      }
    }
    final targetType = e.prefix.staticType;
    if (isCoreType(targetType, 'Map')) {
      final mapped = _mapProperty(e.prefix, targetType, prop.name, ind);
      if (mapped != null) return mapped;
    }
    return '${_expr(e.prefix, ind)}.${prop.name}';
  }

  /// 目标是否是 `GameScene` 的成员（源码里的 `world` / `camera` / `size` /
  /// `children` 或显式 `this.world` 等）；命中时登记返回类型对应的代理类
  /// （flame.js）与 `GameScene`，返回成员名供翻译为 `this.<member>.<prop>`。
  String? _gameSceneGetterName(Expression target) {
    Element? el;
    if (target is SimpleIdentifier) {
      el = target.element;
    } else if (target is PropertyAccess) {
      if (target.realTarget is! ThisExpression) return null;
      el = target.propertyName.element;
    } else {
      return null;
    }
    if (el is! PropertyAccessorElement) return null;
    final enc = el.enclosingElement;
    if (enc is! ClassElement ||
        !isScriptApiElement(enc) ||
        enc.name != 'GameScene') {
      return null;
    }
    _requireApiNamed(enc);
    _requireGameSceneAccessorTypes(enc, el);
    return el.name;
  }

  String _propertyAccess(PropertyAccess e, int ind) {
    final prop = e.propertyName;
    final target = e.realTarget;
    final targetType = target.staticType;
    if (isCoreType(targetType, 'Map')) {
      final mapped = _mapProperty(target, targetType, prop.name, ind);
      if (mapped != null) return mapped;
    }
    final op = e.operator.lexeme;
    final propElement = prop.element;
    if (propElement is PropertyAccessorElement) {
      _requireApiType(propElement.returnType);
    }
    final receiver = _gameSceneGetterName(target);
    if (receiver != null) {
      return 'this.$receiver${op == '?.' ? '?.' : '.'}${prop.name}';
    }
    return '(${_expr(target, ind)})${op == '?.' ? '?.' : '.'}${prop.name}';
  }

  String? _mapProperty(Expression target, DartType? targetType, String name, int ind) {
    final t = '(${_expr(target, ind)})';
    switch (name) {
      case 'keys':
        return 'Object.keys($t)';
      case 'values':
        return 'Object.values($t)';
      case 'length':
        return 'Object.keys($t).length';
      case 'isEmpty':
        return '(Object.keys($t).length === 0)';
      case 'isNotEmpty':
        return '(Object.keys($t).length > 0)';
    }
    return null;
  }

  String _methodInvocation(MethodInvocation e, int ind) {
    final el = e.methodName.element;
    final name = e.methodName.name;
    final target = e.target;
    final args = e.argumentList;

    // 顶层 @HostInjected 函数：没有 JS 载体，调用点直接走宿主通道（跨文件/带前缀调用同样适用）。
    if (el is ExecutableElement && el.enclosingElement is LibraryElement) {
      final channel = hostChannelOfElement(el);
      if (channel != null) {
        return '_app_host_.invoke(${jsonEncode(channel)}, ${_hostPayload(args, ind)})';
      }
    }

    if (target == null) {
      if (el == null) _fail(e, '无法解析的方法调用：$name');
      if (name == 'print' &&
          el.library?.uri.toString() == 'dart:core') {
        return 'console.log(${_posArgs(args, ind)})';
      }
      if (el is MethodElement && !el.isStatic) {
        return 'this.$name(${_callArgs(args, ind)})';
      }
      if (el is MethodElement && el.isStatic) {
        final enc = el.enclosingElement;
        if (enc is ClassElement) {
          if (isScriptApiElement(enc)) _requireApiNamed(enc);
          if (_isIgnoredClass(enc)) {
            _fail(e, '类 ${enc.name} 被 @PatchIgnore 标记，不能参与翻译');
          }
          _dep(enc, enc.name ?? '');
          return '${enc.name}.$name(${_callArgs(args, ind)})';
        }
      }
      if (el is ExecutableElement && el.enclosingElement is LibraryElement) {
        _dep(el, name);
      }
      return '$name(${_callArgs(args, ind)})';
    }

    if (target is SuperExpression) {
      return 'super.$name(${_callArgs(args, ind)})';
    }

    if (target is SimpleIdentifier && _mathPrefixes.contains(target.name)) {
      final mapped = _mathFunctions[name];
      if (mapped == null) {
        _fail(e, '不支持的 dart:math 成员：${target.name}.$name');
      }
      return 'Math.$mapped(${_posArgs(args, ind)})';
    }

    if (target is SimpleIdentifier && target.element is PrefixElement) {
      final prefixName = target.name;
      final prefixTarget = _prefixes[prefixName];
      if (prefixTarget != null) {
        if (prefixTarget.isApi) {
          _fail(e, '脚本 API 只能通过前缀访问能力类的静态成员：$prefixName.$name');
        }
        _usedPrefixes.add(prefixName);
        return '$prefixName.$name(${_callArgs(args, ind)})';
      }
    }

    if (target is SimpleIdentifier && target.element is ClassElement) {
      final cls = target.element as ClassElement;
      if (isScriptApiElement(cls)) _requireApiNamed(cls);
      if (_isIgnoredClass(cls)) {
        _fail(e, '类 ${cls.name} 被 @PatchIgnore 标记，不能参与翻译');
      }
      _dep(cls, cls.name ?? '');
      return '${cls.name}.$name(${_callArgs(args, ind)})';
    }

    final rt = target.staticType;
    if (isCoreType(rt, 'List')) return _listMethod(e, target, name, args, ind);
    if (isCoreType(rt, 'String')) return _stringMethod(e, target, name, args, ind);
    if (isCoreType(rt, 'int') || isCoreType(rt, 'double') || isCoreType(rt, 'num')) {
      return _numMethod(e, target, name, args, ind);
    }
    if (isCoreType(rt, 'Map')) return _mapMethod(e, target, name, args, ind);
    if (isCoreType(rt, 'Iterable')) return _iterableMethod(e, target, name, args, ind);
    if (el is MethodElement && isScriptApiElement(el.enclosingElement)) {
      _requireApiType(el.returnType);
    }
    final receiver = _gameSceneGetterName(target);
    if (receiver != null) {
      return 'this.$receiver.$name(${_callArgs(args, ind)})';
    }
    return '(${_expr(target, ind)}).$name(${_callArgs(args, ind)})';
  }

  String _oneArg(ArgumentList args, int ind, String api) {
    if (args.arguments.length != 1) {
      _fail(args, '$api 需要 1 个实参，实际 ${args.arguments.length} 个');
    }
    return _expr(args.arguments.single, ind);
  }

  String _listMethod(
    MethodInvocation e,
    Expression target,
    String name,
    ArgumentList args,
    int ind,
  ) {
    final t = '(${_expr(target, ind)})';
    switch (name) {
      case 'add':
        return '$t.push(${_oneArg(args, ind, 'List.add')})';
      case 'addAll':
        return '__df.addAll($t, ${_oneArg(args, ind, 'List.addAll')})';
      case 'remove':
        return '__df.listRemove($t, ${_oneArg(args, ind, 'List.remove')})';
      case 'removeAt':
        return '__df.listRemoveAt($t, ${_oneArg(args, ind, 'List.removeAt')})';
      case 'removeWhere':
        return '__df.listRemoveWhere($t, ${_oneArg(args, ind, 'List.removeWhere')})';
      case 'clear':
        return '($t.length = 0)';
      case 'contains':
        return '$t.includes(${_oneArg(args, ind, 'List.contains')})';
      case 'indexOf':
        return '$t.indexOf(${_oneArg(args, ind, 'List.indexOf')})';
      case 'isEmpty':
        return '($t.length === 0)';
      case 'isNotEmpty':
        return '($t.length > 0)';
      case 'first':
        return '$t[0]';
      case 'last':
        return '$t[$t.length - 1]';
      case 'join':
        return args.arguments.isEmpty ? '$t.join("")' : '$t.join(${_oneArg(args, ind, 'List.join')})';
      case 'forEach':
        return '$t.forEach(${_oneArg(args, ind, 'List.forEach')})';
      case 'map':
        return '$t.map(${_oneArg(args, ind, 'List.map')})';
      case 'where':
        return '$t.filter(${_oneArg(args, ind, 'List.where')})';
      case 'any':
        return '$t.some(${_oneArg(args, ind, 'List.any')})';
      case 'every':
        return '$t.every(${_oneArg(args, ind, 'List.every')})';
      case 'fold':
        if (args.arguments.length != 2) _fail(e, 'List.fold 需要 2 个实参');
        final init = _expr(args.arguments[0], ind);
        final fn = _expr(args.arguments[1], ind);
        return '__df.fold($t, $init, $fn)';
      case 'reduce':
        return '__df.reduce($t, ${_oneArg(args, ind, 'List.reduce')})';
      case 'expand':
        return '__df.flatMap($t, ${_oneArg(args, ind, 'List.expand')})';
      case 'sort':
        if (args.arguments.isEmpty) return '__df.listSort($t)';
        return '$t.sort(${_oneArg(args, ind, 'List.sort')})';
      case 'toList':
        return 'Array.from($t)';
      case 'sublist':
        if (args.arguments.isEmpty || args.arguments.length > 2) {
          _fail(e, 'List.sublist 需要 1~2 个实参');
        }
        final a = args.arguments.map((x) => _expr(x, ind)).join(', ');
        return '$t.slice($a)';
      case 'toString':
        return '$t.toString()';
    }
    _fail(e, '不支持的 List 方法：$name');
  }

  String _stringMethod(
    MethodInvocation e,
    Expression target,
    String name,
    ArgumentList args,
    int ind,
  ) {
    final t = '(${_expr(target, ind)})';
    switch (name) {
      case 'contains':
        return '$t.includes(${_oneArg(args, ind, 'String.contains')})';
      case 'isEmpty':
        return '($t.length === 0)';
      case 'isNotEmpty':
        return '($t.length > 0)';
      case 'substring':
        final a = args.arguments.map((x) => _expr(x, ind)).join(', ');
        return '$t.substring($a)';
      case 'split':
      case 'startsWith':
      case 'endsWith':
      case 'indexOf':
      case 'lastIndexOf':
      case 'toUpperCase':
      case 'toLowerCase':
      case 'trim':
      case 'replaceAll':
      case 'replaceFirst':
      case 'toString':
        return '$t.$name(${_posArgs(args, ind)})';
    }
    _fail(e, '不支持的 String 方法：$name');
  }

  String _numMethod(
    MethodInvocation e,
    Expression target,
    String name,
    ArgumentList args,
    int ind,
  ) {
    final t = '(${_expr(target, ind)})';
    switch (name) {
      case 'round':
        return 'Math.round($t)';
      case 'floor':
        return 'Math.floor($t)';
      case 'ceil':
        return 'Math.ceil($t)';
      case 'abs':
        return 'Math.abs($t)';
      case 'clamp':
        if (args.arguments.length != 2) _fail(e, 'clamp 需要 2 个实参');
        final a = args.arguments.map((x) => _expr(x, ind)).join(', ');
        return '__df.clamp($t, $a)';
      case 'toInt':
        return 'Math.trunc($t)';
      case 'toDouble':
        return t;
      case 'toString':
        return '$t.toString()';
      case 'toStringAsFixed':
        return '$t.toFixed(${_oneArg(args, ind, 'toStringAsFixed')})';
      case 'isNaN':
        return 'Number.isNaN($t)';
    }
    _fail(e, '不支持的数值方法：$name');
  }

  String _mapMethod(
    MethodInvocation e,
    Expression target,
    String name,
    ArgumentList args,
    int ind,
  ) {
    final t = '(${_expr(target, ind)})';
    switch (name) {
      case 'containsKey':
        return '__df.containsKey($t, ${_oneArg(args, ind, 'Map.containsKey')})';
      case 'remove':
        return '__df.mapRemove($t, ${_oneArg(args, ind, 'Map.remove')})';
      case 'clear':
        return '__df.mapClear($t)';
      case 'forEach':
        return '__df.mapForEach($t, ${_oneArg(args, ind, 'Map.forEach')})';
    }
    _fail(e, '不支持的 Map 方法：$name');
  }

  String _iterableMethod(
    MethodInvocation e,
    Expression target,
    String name,
    ArgumentList args,
    int ind,
  ) {
    final t = '(${_expr(target, ind)})';
    switch (name) {
      case 'toList':
        return 'Array.from($t)';
      case 'forEach':
        return '$t.forEach(${_oneArg(args, ind, 'Iterable.forEach')})';
      case 'map':
        return '$t.map(${_oneArg(args, ind, 'Iterable.map')})';
      case 'where':
        return '$t.filter(${_oneArg(args, ind, 'Iterable.where')})';
      case 'any':
        return '$t.some(${_oneArg(args, ind, 'Iterable.any')})';
      case 'every':
        return '$t.every(${_oneArg(args, ind, 'Iterable.every')})';
      case 'fold':
        if (args.arguments.length != 2) _fail(e, 'Iterable.fold 需要 2 个实参');
        final init = _expr(args.arguments[0], ind);
        final fn = _expr(args.arguments[1], ind);
        return '__df.fold($t, $init, $fn)';
      case 'length':
        return '$t.length';
    }
    _fail(e, '不支持的 Iterable 方法：$name');
  }

  String _instanceCreation(InstanceCreationExpression e, int ind) {
    final ctorName = e.constructorName;
    final type = ctorName.type;
    final cls = type.element;
    if (cls is! ClassElement) {
      _fail(e, '无法解析的构造调用：${e.toSource()}');
    }
    if (cls.name == 'List' && cls.library.uri.toString() == 'dart:core') {
      final named = ctorName.name?.name;
      switch (named) {
        case 'filled':
          final args = _posArgExpressions(e.argumentList);
          if (args.length != 2) _fail(e, 'List.filled 需要 2 个实参');
          return '__df.listFilled(${_expr(args[0], ind)}, ${_expr(args[1], ind)})';
        case 'generate':
          final args = _posArgExpressions(e.argumentList);
          if (args.length != 2) _fail(e, 'List.generate 需要 2 个实参');
          return '__df.listGenerate(${_expr(args[0], ind)}, ${_expr(args[1], ind)})';
        case 'empty':
          return '[]';
        case 'of':
          final args = _posArgExpressions(e.argumentList);
          if (args.isEmpty) _fail(e, 'List.of 需要 at least 1 个实参');
          return 'Array.from(${_expr(args[0], ind)})';
        default:
          _fail(e, '不支持的 List 构造：${e.toSource()}');
      }
    }
    if (isScriptApiElement(cls)) {
      if (hostChannelOfElement(cls) == null) {
        _fail(e, '不能直接实例化脚本 API 类：${cls.name}');
      }
      if (ctorName.name != null) {
        _fail(e, '不支持具名构造函数：${cls.name}.${ctorName.name!.name}');
      }
      final prefix = type.importPrefix?.name.lexeme;
      if (prefix != null) {
        final target = _prefixes[prefix];
        if (target == null || !target.isApi) {
          _fail(e, '无法解析的构造调用：${e.toSource()}');
        }
        final ref = _apiRef(cls, prefix: prefix);
        return 'new $ref(${_callArgs(e.argumentList, ind)})';
      }
      final ref = _apiRef(cls);
      return 'new $ref(${_callArgs(e.argumentList, ind)})';
    }
    if (!_isLocalClass(cls)) {
      _fail(e, '不支持实例化非脚本目录内的类：${cls.name}');
    }
    if (_isIgnoredClass(cls)) {
      _fail(e, '类 ${cls.name} 被 @PatchIgnore 标记，不能参与翻译');
    }
    if (ctorName.name != null) {
      _fail(e, '不支持具名构造函数：${cls.name}.${ctorName.name!.name}');
    }
    final prefix = type.importPrefix?.name.lexeme;
    if (prefix != null) {
      _requireLocalPrefix(e, prefix);
      _usedPrefixes.add(prefix);
      return 'new $prefix.${cls.name}(${_callArgs(e.argumentList, ind)})';
    }
    _dep(cls, cls.name ?? '');
    return 'new ${cls.name}(${_callArgs(e.argumentList, ind)})';
  }

  String _closure(FunctionExpression e, int ind) {
    final body = e.body;
    if (body.isAsynchronous) _fail(e, '不支持 async 闭包');
    if (body.isGenerator) _fail(e, '不支持生成器闭包');
    final plan = _paramPlan(e.parameters, ind);
    final params = plan.jsParams.join(', ');
    if (body is ExpressionFunctionBody) {
      if (plan.prologue.isEmpty) {
        return '(($params) => ${_expr(body.expression, ind)})';
      }
      final sb = StringBuffer('(($params) => {\n');
      for (final p in plan.prologue) {
        sb.writeln('${_ind(ind + 1)}$p');
      }
      sb.writeln('${_ind(ind + 1)}return ${_expr(body.expression, ind + 1)};');
      sb.write('${_ind(ind)}})');
      return sb.toString();
    }
    if (body is BlockFunctionBody) {
      if (plan.prologue.isEmpty) return '(($params) => ${_block(body.block, ind)})';
      final sb = StringBuffer('(($params) => {\n');
      for (final p in plan.prologue) {
        sb.writeln('${_ind(ind + 1)}$p');
      }
      for (final s in body.block.statements) {
        sb.writeln('${_ind(ind + 1)}${_indentMultiline(_stmt(s, ind + 1), ind + 1)}');
      }
      sb.write('${_ind(ind)}})');
      return sb.toString();
    }
    _fail(e, '不支持的闭包体：${body.runtimeType}');
  }

  String _isExpression(IsExpression e, int ind) {
    final lhs = '(${_expr(e.expression, ind)})';
    final type = e.type;
    if (type is! NamedType) _fail(e, '不支持的 is 类型：${type.toSource()}');
    final name = type.name.lexeme;
    String test;
    switch (name) {
      case 'String':
        test = 'typeof $lhs === "string"';
      case 'num':
      case 'double':
        test = 'typeof $lhs === "number"';
      case 'int':
        test = 'Number.isInteger($lhs)';
      case 'bool':
        test = 'typeof $lhs === "boolean"';
      case 'List':
        test = 'Array.isArray($lhs)';
      case 'Map':
        test = '($lhs !== null && typeof $lhs === "object" && !Array.isArray($lhs))';
      default:
        final el = type.element;
        final prefix = type.importPrefix?.name.lexeme;
        if (el is ClassElement && isScriptApiElement(el)) {
          if (prefix != null) {
            final target = _prefixes[prefix];
            if (target == null || !target.isApi) {
              _fail(e, '不支持的 is 类型：$prefix.$name');
            }
            final ref = _apiRef(el, prefix: prefix);
            test = '($lhs instanceof $ref)';
          } else {
            final ref = _apiRef(el);
            test = '($lhs instanceof $ref)';
          }
        } else if (el is ClassElement && _isLocalClass(el)) {
          if (_isIgnoredClass(el)) {
            _fail(e, '类 ${el.name} 被 @PatchIgnore 标记，不能参与翻译');
          }
          if (prefix != null) {
            _requireLocalPrefix(e, prefix);
            _usedPrefixes.add(prefix);
            test = '($lhs instanceof $prefix.${el.name})';
          } else {
            _dep(el, el.name ?? '');
            test = '($lhs instanceof $name)';
          }
        } else {
          _fail(e, '不支持的 is 类型：$name');
        }
    }
    return e.notOperator != null ? '!($test)' : test;
  }

  Never _fail(AstNode node, String message) {
    final li = _lineInfo;
    final loc = li?.getLocation(node.offset);
    throw TranslationException(
      message,
      file: _unit?.path ?? (_currentPath.isEmpty ? null : _currentPath),
      line: loc?.lineNumber,
      column: loc?.columnNumber,
    );
  }
}