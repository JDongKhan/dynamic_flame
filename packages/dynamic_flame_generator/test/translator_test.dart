import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:dynamic_flame_generator/dynamic_flame_generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _imports = '''
import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart';
''';

/// 在 generator 包内创建临时脚本目录（保证 analyzer 能沿目录树找到 workspace 的 package_config）。
Directory _tempSrc(String name) {
  final base = Directory(p.join(Directory.current.path, 'packages', 'dynamic_flame_generator', 'test'));
  // flutter/dart test 的 cwd 可能是 workspace 根，也可能是包目录；两种都兼容。
  final root = Directory(p.join(base.path)).existsSync()
      ? base
      : Directory(p.join(Directory.current.path, 'test'));
  final dir = Directory(p.join(root.path, '.tmp_${name}_${DateTime.now().microsecondsSinceEpoch}'));
  dir.createSync(recursive: true);
  return dir;
}

void _write(Directory dir, String name, String content) {
  final file = File(p.joinAll([dir.path, ...p.posix.split(name)]));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

void main() {
  late Directory src;
  late Directory out;

  setUp(() {
    src = _tempSrc('src');
    out = _tempSrc('out');
  });

  tearDown(() {
    for (final d in [src, out]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    final zip = File('${out.path}.zip');
    if (zip.existsSync()) zip.deleteSync();
  });

  test('builds deterministic manifest + 1:1 JS module for a minimal script', () async {
    _write(src, 'ping_scene.dart', '''
$_imports
@PatchEntry()
class PingScene extends GameScene {
  int count = 0;

  @override
  void onLoad() {
    if (restored) {
      return;
    }
    Stage.spawn(sprite: 'player', x: 1, y: 2);
    Hud.setScore(0);
  }

  @override
  void update(double dt) {
    count += 1;
    if (Input.isKeyTapped('Space')) {
      Hud.setScore(count);
    }
  }
}
''');

    final result = await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    expect(result.scripts, hasLength(1));
    final artifact = result.scripts.single;
    expect(artifact.id, 'ping_scene');
    expect(artifact.entry, 'PingScene');
    expect(artifact.file, 'ping_scene.js');
    expect(result.buildId, matches(RegExp(r'^[0-9a-f]{12}$')));

    final jsFile = File(p.join(out.path, 'ping_scene.js'));
    expect(jsFile.existsSync(), isTrue);
    final js = jsFile.readAsStringSync();
    expect(sha256.convert(utf8.encode(js)).toString(), artifact.sha256);
    expect(artifact.size, utf8.encode(js).length);

    // 一源文件 = 一个同名 ES module：公开声明 export，跨文件靠 import 关联
    expect(js, contains('// dynamic_flame generated module — DO NOT EDIT.'));
    expect(js, contains('// module: ping_scene.js | source: ping_scene.dart'));
    expect(js, contains("import { GameScene, Hud, Input, Stage } from './runtime.js';"));
    expect(js, isNot(contains('flame.js')), reason: '只用到框架能力类时不生成 flame.js');
    expect(js, contains('export class PingScene extends GameScene'));
    // GameScene 继承字段 restored 在脚本里应翻译为 this.restored（不能是裸标识符）
    expect(js, contains('if (this.restored)'));
    // 旧的 entry 注册 / 宿主通道语法已完全移除
    expect(js, isNot(contains('__df.')));
    expect(js, isNot(contains('registerEntry')));
    // 调用点与 Dart 一比一（具名实参压成尾参对象）
    expect(js, contains('Stage.spawn({"sprite": "player", "x": 1, "y": 2});'));
    expect(js, contains('Hud.setScore(0);'));
    expect(js, contains('Input.isKeyTapped("Space")'));
    expect(js, contains('this.count += 1'));

    // 补丁同时打成 zip（默认在产物目录同级 <out>.zip），条目与目录产物一致
    final zipFile = File('${out.path}.zip');
    expect(zipFile.existsSync(), isTrue);
    expect(result.zipPath, zipFile.path);
    expect(result.zipSize, zipFile.lengthSync());
    final archive = ZipDecoder().decodeBytes(zipFile.readAsBytesSync());
    final names = archive.files.map((f) => f.name).toList();
    expect(names, ['manifest.json', 'ping_scene.js', 'runtime.js']);
    // runtime.js 顶部带可随补丁热更的运行时支撑代码，同一 buildId 由模块注册表防重
    final runtimeJs = File(p.join(out.path, kRuntimeModule)).readAsStringSync();
    expect(runtimeJs, contains('var df = globalThis.__df;'));
    expect(runtimeJs, contains('df.FlameProxy = class FlameProxy'));
    expect(runtimeJs, contains('var flame = {'));
    expect(runtimeJs, contains('df._activateScene = function'));
    expect(runtimeJs, contains('df.tick = function'));
    expect(runtimeJs, contains('export class GameScene'));
    expect(runtimeJs.indexOf('df._activateScene = function'),
        lessThan(runtimeJs.indexOf('export class GameScene')));
    // runtime.js 不依赖 / 不 import flame.js，加载顺序由运行时先加载 runtime 保证
    expect(runtimeJs, isNot(contains('flame.js')));
    // 生成脚本只 import GameScene/Hud/Input/Stage，不重复内嵌运行时支撑
    expect(js, isNot(contains('df.FlameProxy')));
    expect(js, isNot(contains('df._activateScene')));
    final zippedManifest = utf8.decode(
      archive.findFile('manifest.json')!.content as List<int>,
    );
    expect(zippedManifest, File(result.manifestPath).readAsStringSync());
    final zippedScene = utf8.decode(
      archive.findFile('ping_scene.js')!.content as List<int>,
    );
    expect(zippedScene, js);

    // 自定义框架能力类由补丁根 runtime.js 导出（与脚本模块同一套翻译规则）
    final apiFile = File(p.join(out.path, kRuntimeModule));
    expect(apiFile.existsSync(), isTrue);
    expect(File(p.join(out.path, kFlameModule)).existsSync(), isFalse);
    final api = apiFile.readAsStringSync();
    expect(api, contains('// module: runtime.js | source: package:dynamic_flame_script (runtime.js)'));
    expect(api, contains('export class GameScene'));
    expect(api, contains('this.restored = false;'));
    expect(api, contains('onLoad()'));
    expect(api, contains('onMount()'));
    expect(api, contains('update(dt)'));
    expect(api, contains('onRemove()'));
    expect(api, contains('onDispose()'));
    expect(api, contains('export class Stage {'));
    expect(api, contains('export class Input {'));
    expect(api, contains('export class Hud {'));
    expect(api.indexOf('export class GameScene'), lessThan(api.indexOf('export class Stage')));
    // 宿主注入成员：类/方法名/签名照常，只把方法体换成唯一出口
    expect(api, contains('static spawn(__o)'));
    expect(api, contains('return _app_host_.invoke("Stage.spawn", arguments.length ? arguments[0] : {});'));
    expect(api, contains('return _app_host_.invoke("Hud.setScore", Array.prototype.slice.call(arguments));'));
    expect(api, contains('static get axisX()'));
    expect(api, contains('return _app_host_.invoke("Input.axisX", []);'));
    // 未引用的能力类不会出现在 runtime.js
    expect(api, isNot(contains('class View')));
    expect(api, isNot(contains('FlameNative')));
    expect(js, isNot(contains('__df.op(')));
    expect(js, isNot(contains('__df.get(')));
    expect(js, isNot(contains('__df.helper(')));
    expect(js, isNot(contains('__df.GameScene')));

    // 多模块产物：runtime.js + ping_scene.js
    expect(result.modules.map((m) => m.path).toSet(), {kRuntimeModule, 'ping_scene.js'});
    final apiArtifact = result.modules.singleWhere((m) => m.path == kRuntimeModule);
    expect(apiArtifact.sha256, sha256.convert(utf8.encode(api)).toString());
    expect(apiArtifact.size, utf8.encode(api).length);

    final manifest =
        jsonDecode(File(p.join(out.path, 'manifest.json')).readAsStringSync())
            as Map<String, dynamic>;
    expect(manifest['protocol'], kProtocolVersion);
    expect(manifest['buildId'], result.buildId);
    expect(manifest['generator'], kGeneratorVersion);
    final scripts = manifest['scripts'] as List;
    expect(scripts.single['id'], 'ping_scene');
    expect(scripts.single['file'], 'ping_scene.js');
    expect(scripts.single['sha256'], artifact.sha256);
    expect(scripts.single['size'], artifact.size);
    final modules = manifest['modules'] as List;
    expect(modules.map((m) => m['path']).toSet(), {kRuntimeModule, 'ping_scene.js'});
    expect(modules.map((m) => m['sha256']).toSet(),
        {apiArtifact.sha256, artifact.sha256});

    // 同一份源码重复构建：buildId 稳定（内容指纹）
    final again = await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    expect(again.buildId, result.buildId);
  });

  test('@PatchEntry(name) overrides script id; JS class keeps the Dart class name', () async {
    _write(src, 'my_scene.dart', '''
$_imports
@PatchEntry('custom_scene')
class MyScene extends GameScene {
  @override
  void update(double dt) {}
}
''');
    final result = await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    expect(result.scripts.single.id, 'custom_scene');
    expect(result.scripts.single.entry, 'MyScene');
    final js = File(p.join(out.path, 'my_scene.js')).readAsStringSync();
    expect(js, contains('// module: my_scene.js | source: my_scene.dart'));
    expect(js, contains('export class MyScene extends GameScene'));
    expect(js, isNot(contains('registerEntry')));
  });

  test('removes stale js files registered by previous manifest', () async {
    const body = '''
@PatchEntry()
class CLASS_NAME extends GameScene {
  @override
  void update(double dt) {}
}
''';
    _write(src, 'a_scene.dart', '$_imports${body.replaceAll('CLASS_NAME', 'AScene')}');
    _write(src, 'b_scene.dart', '$_imports${body.replaceAll('CLASS_NAME', 'BScene')}');
    final first = await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    expect(first.scripts.map((s) => s.file).toSet(), {'a_scene.js', 'b_scene.js'});
    expect(first.modules.map((m) => m.path).toSet(),
        {kRuntimeModule, 'a_scene.js', 'b_scene.js'});
    expect(File(p.join(out.path, 'b_scene.js')).existsSync(), isTrue);

    // 删掉 b_scene 源文件后重建：旧产物 b_scene.js 必须被清理
    File(p.join(src.path, 'b_scene.dart')).deleteSync();
    final second = await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    expect(second.scripts.map((s) => s.file).toSet(), {'a_scene.js'});
    expect(second.modules.map((m) => m.path).toSet(), {kRuntimeModule, 'a_scene.js'});
    expect(File(p.join(out.path, 'b_scene.js')).existsSync(), isFalse);
    expect(second.buildId, isNot(first.buildId));
  });

  test('all capability classes are emitted from the same Dart source with host channels', () async {
    _write(src, 'all_apis.dart', '''
$_imports
class Particle {
  final int id;
  double x;
  Particle(this.id, this.x);
}

double twice(double v) {
  return v * 2;
}

@PatchEntry()
class AllApis extends GameScene {
  final List<Particle> parts = [];
  int id = 0;

  double pick(double a, double b) {
    return a > b ? a : b;
  }

  @override
  void onLoad() {
    final w = View.width;
    final h = View.height;
    id = Stage.spawn(sprite: 'player', x: w / 2, y: h - 10, rotation: 0.5, scale: 1.5, alpha: 0.8, layer: 2);
    Hud.setMessage(Input.isKeyDown('KeyA') ? "\${View.height}" : 'idle');
    Hud.setGameOver(Input.isKeyTapped('Space'));
    parts.add(Particle(id, 1));
  }

  @override
  void update(double dt) {
    final ax = Input.axisX;
    final ay = Input.axisY;
    final px = Input.pointerX;
    final py = Input.pointerY;
    final down = Input.pointerDown;
    Stage.moveTo(id, px + ax + pick(1, 2), py + ay);
    Stage.setRotation(id, 0.1);
    Stage.setScale(id, twice(1.5));
    Stage.setAlpha(id, down ? 0.5 : 1);
    Stage.setSprite(id, 'plasma');
    Hud.setScore(parts.length);
    parts.clear();
    Stage.destroy(id);
  }
}
''');

    final result = await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    final js = File(p.join(out.path, 'all_apis.js')).readAsStringSync();
    final api = File(p.join(out.path, kRuntimeModule)).readAsStringSync();
    expect(result.scripts.single.id, 'all_apis');
    expect(js, contains('export class AllApis extends GameScene'));
    expect(
      js,
      contains("import { GameScene, Hud, Input, Stage, View } from './runtime.js';"),
    );

    // 每个宿主注入通道都出现在 runtime.js 里（能力类方法体 = 唯一出口）
    for (final channel in [
      'Stage.spawn',
      'Stage.destroy',
      'Stage.moveTo',
      'Stage.setRotation',
      'Stage.setScale',
      'Stage.setAlpha',
      'Stage.setSprite',
      'Input.axisX',
      'Input.axisY',
      'Input.pointerX',
      'Input.pointerY',
      'Input.pointerDown',
      'Input.isKeyDown',
      'Input.isKeyTapped',
      'Hud.setScore',
      'Hud.setGameOver',
      'Hud.setMessage',
      'View.width',
      'View.height',
    ]) {
      expect(api, contains('_app_host_.invoke("$channel"'), reason: '缺少宿主通道 $channel');
    }
    // 调用点与 Dart 1:1：Stage.moveTo(id, ...) / Input.axisX / Hud.setScore(...) 原样
    expect(js, contains('Stage.moveTo(this.id,'));
    expect(js, contains('let ax = Input.axisX;'));
    expect(js, contains('Hud.setScore(this.parts.length);'));
    expect(js, contains('Stage.destroy(this.id);'));
    // 静态 getter 的通道：无参取值
    expect(api, contains('static get width()'));
    expect(api, contains('return _app_host_.invoke("View.width", []);'));
    // 顶层数据类与函数也被翻译并导出（同一文件内的其它模块可 import）
    expect(js, contains('export class Particle'));
    expect(js, contains('export function twice(v)'));
    expect(js, contains('((this.parts).length = 0)'));
    // 能力类的普通成员（非宿主注入）不产出：GameScene 是普通类，Stage 等只有注入成员
    expect(js, isNot(contains('FlameNative')));
    expect(api, isNot(contains('FlameNative')));
  });

  test('named parameters: declaration uses trailing __o object, calls merge named args', () async {
    _write(src, 'named_scene.dart', '''
$_imports
class Vec {
  final double x;
  final double y;
  Vec({this.x = 0, this.y = 0});
  double len({double scale = 1}) => (x + y) * scale;
}

double lerp(double a, double b, {double t = 0.5}) => a + (b - a) * t;

double opt(double a, [double b = 2]) => a + b;

@PatchEntry()
class NamedScene extends GameScene {
  double v = lerp(1, 3, t: 0.25);
  Vec? p;

  @override
  void onLoad() {
    p = Vec(x: 2, y: 3);
    v = p!.len(scale: 2) + lerp(1, 2) + opt(1);
  }

  @override
  void update(double dt) {
    final items = [1, 2, 3];
    items.forEach((n) => v += lerp(n, 10, t: 0.5));
  }
}
''');
    await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    final js = File(p.join(out.path, 'named_scene.js')).readAsStringSync();

    // 函数声明：位置形参按原名，具名形参进 __o 尾参对象并补默认值
    expect(js, contains('export function lerp(a, b, __o) {'));
    expect(js, contains('let t = (__o && __o.t !== undefined) ? __o.t : 0.5;'));
    // 可选位置形参在函数体开头补缺省
    expect(js, contains('export function opt(a, b) {'));
    expect(js, contains('b = (b === undefined) ? 2 : b;'));
    expect(js, contains('export class Vec {'));
    // 构造函数：具名字段形参 → 先解构 __o，再赋值 this.x
    expect(js, contains('constructor(__o) {'));
    expect(js, contains('let x = (__o && __o.x !== undefined) ? __o.x : 0;'));
    expect(js, contains('this.x = x;'));
    // 方法：具名形参
    expect(js, contains('len(__o) {'));
    expect(js, contains('let scale = (__o && __o.scale !== undefined) ? __o.scale : 1;'));
    // 调用约定：具名实参合并成尾参对象（混合 = 位置在前 + 对象在后）
    expect(js, contains('this.v = lerp(1, 3, {"t": 0.25});'));
    expect(js, contains('new Vec({"x": 2, "y": 3})'));
    expect(js, contains('.len({"scale": 2})'));
    expect(js, contains('lerp(1, 2)'));
    expect(js, contains('opt(1)'));
    // 闭包内调用同样遵守约定
    expect(js, contains('lerp(n, 10, {"t": 0.5})'));
  });

  test('@HostInjected class keeps only annotated members; top-level @HostInjected is invoked at call sites', () async {
    _write(src, 'host_scene.dart', '''
$_imports
class Analytics {
  static int counter = 5;
  static int helper() => 1;
  static String _unused = 'x';

  @HostInjected('Analytics.track')
  static void track(String name, {int value = 0}) {
    counter += value;
  }

  @HostInjected()
  static int flush() => counter;

  @HostInjected('Analytics.board')
  static Map<String, int> get board => {'a': 1};
}

@HostInjected('util.now')
int nowMs() => 123;

@PatchEntry()
class HostScene extends GameScene {
  @override
  void update(double dt) {
    Analytics.track('tick', value: 3);
    final n = Analytics.flush();
    final b = Analytics.board;
    final t = nowMs();
    Hud.setMessage("\${n + b.length + t}");
  }
}
''');
    await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    final js = File(p.join(out.path, 'host_scene.js')).readAsStringSync();

    // 类照常产出同名 JS 类；只保留被标注成员
    expect(js, contains('export class Analytics {'));
    expect(js, contains('static track(name, __o) {'));
    expect(js, contains('const __positional = Array.prototype.slice.call(arguments, 0, 1);'));
    expect(js, contains('const __named = arguments.length > 1 ? arguments[1] : {};'));
    expect(js,
        contains('return _app_host_.invoke("Analytics.track", Object.assign({ "@args": __positional }, __named));'));
    expect(js, contains('static flush() {'));
    // 注解缺省通道名 = 声明名（与 dynamic_flutter 一致）
    expect(js, contains('return _app_host_.invoke("flush", Array.prototype.slice.call(arguments));'));
    expect(js, contains('static get board() {'));
    expect(js, contains('return _app_host_.invoke("Analytics.board", []);'));
    expect(js, isNot(contains('counter')));
    expect(js, isNot(contains('helper')));
    expect(js, isNot(contains('_unused')));

    // 顶层宿主函数没有 JS 载体：不产出同名函数，调用点直接走通道
    expect(js, isNot(contains('function nowMs')));
    expect(js, isNot(contains('export function nowMs')));
    expect(js, contains('_app_host_.invoke("util.now", [])'));

    // 调用点与 Dart 一比一
    expect(js, contains('Analytics.track("tick", {"value": 3});'));
    expect(js, contains('let n = Analytics.flush();'));
    expect(js, contains('let b = Analytics.board;'));
  });

  test('@PatchIgnore class is not emitted when unreferenced', () async {
    _write(src, 'ignore_scene.dart', '''
$_imports
@PatchIgnore()
class NativeOnly {
  void heavy() {}
}

@PatchEntry()
class IgnoreScene extends GameScene {
  @override
  void update(double dt) {}
}
''');
    await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    final js = File(p.join(out.path, 'ignore_scene.js')).readAsStringSync();
    expect(js, isNot(contains('NativeOnly')));
    expect(js, contains('export class IgnoreScene extends GameScene'));
  });

  test('local imports become separate ES modules linked by relative import', () async {
    _write(src, 'math_utils.dart', '''
double triple(double v) {
  return v * 3;
}
''');
    _write(src, 'local_scene.dart', '''
$_imports
import 'math_utils.dart';

@PatchEntry()
class LocalScene extends GameScene {
  double v = 0;

  @override
  void update(double dt) {
    v = triple(v);
  }
}
''');
    final result = await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    final js = File(p.join(out.path, 'local_scene.js')).readAsStringSync();
    final util = File(p.join(out.path, 'math_utils.js')).readAsStringSync();
    // 入口模块 import 依赖模块，不再内联
    expect(js, contains("import { triple } from './math_utils.js';"));
    expect(js, isNot(contains('function triple')));
    expect(js, contains('export class LocalScene extends GameScene'));
    expect(util, contains('// module: math_utils.js | source: math_utils.dart'));
    expect(util, contains('export function triple(v)'));
    expect(util, isNot(contains('LocalScene')));
    expect(result.scripts.single.source, 'local_scene.dart');
    expect(result.modules.map((m) => m.path).toSet(),
        {kRuntimeModule, 'local_scene.js', 'math_utils.js'});
  });

  test('nested directories, import prefixes (Dart `as`) and export barrels', () async {
    _write(src, 'model/entities.dart', '''
import 'package:dynamic_flame_script/dynamic_flame_script.dart';

class Stats {
  int hp = 100;
}

double clamp01(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);
''');
    _write(src, 'model/barrel.dart', '''
export 'entities.dart';
''');
    _write(src, 'scenes/main_scene.dart', '''
import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart' as df;
import '../model/barrel.dart' as m;

@PatchEntry()
class MainScene extends df.GameScene {
  final m.Stats stats = m.Stats();
  double v = 0;

  @override
  void update(double dt) {
    v = m.clamp01(v + 0.5);
    df.Hud.setScore(stats.hp);
  }
}
''');
    final result = await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    final main = File(p.join(out.path, 'scenes', 'main_scene.js')).readAsStringSync();
    expect(main, contains('// module: scenes/main_scene.js | source: scenes/main_scene.dart'));
    expect(main, contains("import * as df from '../runtime.js';"));
    expect(main, contains("import * as m from '../model/barrel.js';"));
    expect(main, contains('export class MainScene extends df.GameScene'));
    expect(main, contains('new m.Stats()'));
    expect(main, contains('m.clamp01('));
    expect(main, contains('(df.Hud).setScore(this.stats.hp);'));

    final barrel = File(p.join(out.path, 'model', 'barrel.js')).readAsStringSync();
    expect(barrel, contains("export { Stats, clamp01 } from './entities.js';"));

    final entities = File(p.join(out.path, 'model', 'entities.js')).readAsStringSync();
    expect(entities, contains('export class Stats {'));
    expect(entities, contains('export function clamp01(v) {'));

    // 入口条目的 file 指向嵌套模块路径；manifest modules 列出全部模块（含桶文件）
    expect(result.scripts.single.file, 'scenes/main_scene.js');
    expect(result.modules.map((m) => m.path).toSet(), {
      kRuntimeModule,
      'model/entities.js',
      'model/barrel.js',
      'scenes/main_scene.js',
    });
    final manifest =
        jsonDecode(File(p.join(out.path, 'manifest.json')).readAsStringSync())
            as Map<String, dynamic>;
    expect(
      (manifest['modules'] as List).map((m) => m['path']).toSet(),
      {kRuntimeModule, 'model/entities.js', 'model/barrel.js', 'scenes/main_scene.js'},
    );
    expect((manifest['scripts'] as List).single['file'], 'scenes/main_scene.js');
  });

  test('multiple entries share imported modules; cross-file host function / class calls', () async {
    _write(src, 'shared/model.dart', '''
import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart';

class Score {
  static int value = 0;

  @HostInjected('Score.push')
  static void push(int n) {
    value += n;
  }
}

@HostInjected('util.clock')
int clockMs() => 0;
''');
    _write(src, 'a_scene.dart', '''
$_imports
import 'shared/model.dart';

@PatchEntry()
class AScene extends GameScene {
  @override
  void update(double dt) {
    Score.push(clockMs());
  }
}
''');
    _write(src, 'b_scene.dart', '''
$_imports
import 'shared/model.dart';

@PatchEntry()
class BScene extends GameScene {
  @override
  void update(double dt) {
    Hud.setScore(clockMs());
  }
}
''');
    final result = await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    expect(result.scripts.map((s) => s.id).toSet(), {'a_scene', 'b_scene'});
    // 两个入口共享同一份 shared/model.js（只产出一次）
    expect(result.modules.where((m) => m.path == 'shared/model.js').length, 1);
    expect(result.modules.map((m) => m.path).toSet(),
        {kRuntimeModule, 'a_scene.js', 'b_scene.js', 'shared/model.js'});

    final model = File(p.join(out.path, 'shared', 'model.js')).readAsStringSync();
    expect(model, contains('export class Score {'));
    expect(model, contains('static push(n) {'));
    expect(model, contains('return _app_host_.invoke("Score.push"'));
    // 顶层宿主函数不产出载体
    expect(model, isNot(contains('export function clockMs')));
    expect(model, isNot(contains('function clockMs')));

    final a = File(p.join(out.path, 'a_scene.js')).readAsStringSync();
    // 顶层宿主函数没有 JS 载体，不产生 import；调用点直接走唯一宿主出口
    expect(a, contains("import { Score } from './shared/model.js';"));
    expect(a, contains("import { GameScene } from './runtime.js';"));
    expect(a, contains('Score.push(_app_host_.invoke("util.clock", []));'));
    expect(a, contains('_app_host_.invoke("util.clock", [])'));

    final b = File(p.join(out.path, 'b_scene.js')).readAsStringSync();
    expect(b, isNot(contains("from './shared/model.js'")));
    expect(b, contains('Hud.setScore(_app_host_.invoke("util.clock", []));'));
  });

  test('removes stale nested modules and empty directories on rebuild', () async {
    _write(src, 'shared/old.dart', '''
class Old {
  int v = 1;
}
''');
    _write(src, 'a_scene.dart', '''
$_imports
import 'shared/old.dart';

@PatchEntry()
class AScene extends GameScene {
  final Old old = Old();

  @override
  void update(double dt) {}
}
''');
    _write(src, 'b_scene.dart', '''
$_imports
@PatchEntry()
class BScene extends GameScene {
  @override
  void update(double dt) {}
}
''');
    final first = await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    expect(first.modules.map((m) => m.path).toSet(),
        {kRuntimeModule, 'a_scene.js', 'b_scene.js', 'shared/old.js'});
    expect(File(p.join(out.path, 'shared', 'old.js')).existsSync(), isTrue);

    // 删除 b_scene 与对 shared/old.dart 的引用后重建：旧模块与空目录被清理
    File(p.join(src.path, 'b_scene.dart')).deleteSync();
    _write(src, 'a_scene.dart', '''
$_imports
@PatchEntry()
class AScene extends GameScene {
  @override
  void update(double dt) {}
}
''');
    final second = await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    expect(second.modules.map((m) => m.path).toSet(), {kRuntimeModule, 'a_scene.js'});
    expect(File(p.join(out.path, 'b_scene.js')).existsSync(), isFalse);
    expect(File(p.join(out.path, 'shared', 'old.js')).existsSync(), isFalse);
    expect(Directory(p.join(out.path, 'shared')).existsSync(), isFalse);
    expect(second.buildId, isNot(first.buildId));
  });

  test('rejects part directives and import prefix conflicts', () async {
    _write(src, 'bad_part.dart', '''
$_imports
part 'other.dart';
@PatchEntry()
class PartScene extends GameScene {
  @override
  void update(double dt) {}
}
''');
    await expectLater(
      PatchBuilder.build(srcDir: src.path, outDir: out.path),
      throwsA(isA<TranslationException>()
          .having((e) => e.message, 'message', contains('part'))),
    );
  });

  test('rejects disallowed imports with file location', () async {
    _write(src, 'bad_import.dart', '''
import 'dart:io';
$_imports
@PatchEntry()
class BadImport extends GameScene {
  @override
  void update(double dt) {}
}
''');
    await expectLater(
      PatchBuilder.build(srcDir: src.path, outDir: out.path),
      throwsA(isA<TranslationException>()
          .having((e) => e.message, 'message', contains('不支持的 import'))
          .having((e) => e.line, 'line', 1)),
    );
  });

  test('rejects unsupported syntax / references instead of silently degrading', () async {
    final cases = <String, String>{
      'async_method': '''
@PatchEntry()
class AsyncScene extends GameScene {
  Future<void> load() async {}
  @override
  void update(double dt) {}
}
''',
      'abstract_class': '''
abstract class Base {
  void run();
}
@PatchEntry()
class AbsScene extends GameScene {
  @override
  void update(double dt) {}
}
''',
      'generics': '''
class Box<T> {
  T? value;
}
@PatchEntry()
class GenScene extends GameScene {
  @override
  void update(double dt) {}
}
''',
      'instance_host_injected': '''
class BadHost {
  @HostInjected('X.y')
  void m() {}
}
@PatchEntry()
class HostBadScene extends GameScene {
  @override
  void update(double dt) {}
}
''',
      'ignored_class_referenced': '''
@PatchIgnore()
class Hidden {
  void run() {}
}
@PatchEntry()
class IgnoreRefScene extends GameScene {
  @override
  void onLoad() {
    final h = Hidden();
    h.run();
  }
  @override
  void update(double dt) {}
}
''',
      'host_function_as_value': '''
@HostInjected('util.now')
int nowMs() => 1;
@PatchEntry()
class HostFnValueScene extends GameScene {
  @override
  void update(double dt) {
    final f = nowMs;
  }
}
''',
    };

    for (final entry in cases.entries) {
      _write(src, 'bad_${entry.key}.dart', '$_imports${entry.value}');
    }

    await expectLater(
      PatchBuilder.build(srcDir: src.path, outDir: out.path),
      throwsA(isA<TranslationException>()),
    );

    // 逐个校验错误文案，避免“碰巧因为别的文件失败”
    final caseMessages = <String, String>{
      'bad_async_method.dart': '不支持 async/await',
      'bad_abstract_class.dart': '不支持抽象类',
      'bad_generics.dart': '不支持泛型类',
      'bad_instance_host_injected.dart': '@HostInjected 只能标注 static',
      'bad_ignored_class_referenced.dart': '@PatchIgnore',
      'bad_host_function_as_value.dart': '只能直接调用',
    };
    for (final entry in caseMessages.entries) {
      final single = _tempSrc('single');
      try {
        _write(single, entry.key, File(p.join(src.path, entry.key)).readAsStringSync());
        await expectLater(
          PatchBuilder.build(srcDir: single.path, outDir: p.join(single.path, '_out')),
          throwsA(isA<TranslationException>()
              .having((e) => e.message, 'message', contains(entry.value))),
          reason: entry.key,
        );
      } finally {
        if (single.existsSync()) single.deleteSync(recursive: true);
      }
    }
  });

  test('reports Dart compile errors as TranslationException with line info', () async {
    _write(src, 'broken_scene.dart', '''
$_imports
@PatchEntry()
class BrokenScene extends GameScene {
  @override
  void update(double dt) {
    final x = missingSymbol + 1;
    Hud.setScore(x);
  }
}
''');
    await expectLater(
      PatchBuilder.build(srcDir: src.path, outDir: out.path),
      throwsA(isA<TranslationException>()
          .having((e) => e.file, 'file', endsWith('broken_scene.dart'))
          .having((e) => e.line, 'line', isNotNull)),
    );
  });

  test('@PatchEntry class must directly extend GameScene', () async {
    _write(src, 'not_scene.dart', '''
$_imports
@PatchEntry()
class NotScene {
  void update(double dt) {}
}
''');
    await expectLater(
      PatchBuilder.build(srcDir: src.path, outDir: out.path),
      throwsA(isA<TranslationException>()
          .having((e) => e.message, 'message', contains('必须直接继承 GameScene'))),
    );
  });

  test('GameScene 继承 FlameGame 能力：camera / size / add / children', () async {
    _write(src, 'camera_scene.dart', r"""
import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart';
import 'package:dynamic_flame_script/flame.dart';

@PatchEntry()
class CameraScene extends GameScene {
  PositionComponent? target;
  double zoom = 1;

  @override
  void onLoad() {
    final p = PositionComponent(x: 0, y: 0, width: 10, height: 10);
    add(p);
    target = p;
    camera.follow(p, maxSpeed: 200);
    camera.viewfinder.zoom = 1.5;
    camera.viewfinder.position = Vector2(size.x / 2, size.y / 2);
    final center = size.clone();
    center.setValues(1, 2);
  }

  @override
  void update(double dt) {
    final p = target;
    if (p != null) {
      p.x = size.x / 2;
    }
    zoom = camera.viewfinder.zoom;
    final count = children.length;
    if (count > 0) {
      remove(p!);
    }
  }
}
""");
    await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    final js = File(p.join(out.path, 'camera_scene.js')).readAsStringSync();
    expect(js, contains("import { GameScene } from './runtime.js';"));
    expect(js, contains("from './flame.js'"));
    expect(js, contains('this.add(p)'));
    expect(js, contains('this.camera.follow(p'));
    expect(js, contains('(this.camera.viewfinder).zoom = 1.5'));
    expect(js, contains('(this.camera.viewfinder).position = new Vector2((this.size.x / 2), (this.size.y / 2))'));
    expect(js, contains('this.size.clone()'));
    expect(js, contains('this.size.x / 2'));
    expect(js, contains('this.children.length'));
    expect(js, contains('this.remove((p))'));
    expect(js, isNot(contains('__df.flame.getter')), reason: 'GameScene 成员统一走 this.xxx');

    final flame = File(p.join(out.path, kFlameModule)).readAsStringSync();
    expect(flame, contains('export class Vector2 extends __df.FlameProxy'));
    expect(flame, contains('export class CameraComponent extends Component'));
    expect(flame, contains('export class Viewfinder extends __df.FlameProxy'));
    expect(flame, contains('__df.flame.register("Vector2", Vector2);'));
    expect(flame, contains('__df.flame.register("CameraComponent", CameraComponent);'));
    expect(flame, contains('__df.flame.register("Viewfinder", Viewfinder);'));

    final runtime = File(p.join(out.path, kRuntimeModule)).readAsStringSync();
    expect(runtime, contains('get camera()'));
    expect(runtime, contains('get size()'));
    expect(runtime, contains('get children()'));
    expect(runtime, contains('add(component)'));
    expect(runtime, contains('addAll(components)'));
    expect(runtime, contains('remove(component)'));
    expect(runtime, contains('removeAll(components)'));
    expect(runtime, isNot(contains('flame.js')));
  });

  test('empty script directory fails', () async {
    await expectLater(
      PatchBuilder.build(srcDir: src.path, outDir: out.path),
      throwsA(isA<TranslationException>()
          .having((e) => e.message, 'message', contains('未找到 @PatchEntry'))),
    );
  });

  test('Flame 命令式对象代理：@HostInjected 类 → FlameProxy，world getter 与实例化', () async {
    _write(src, 'world_scene.dart', """
import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart';
import 'package:dynamic_flame_script/flame.dart';

@PatchEntry()
class WorldScene extends GameScene {
  PositionComponent? marker;
  int frames = 0;

  @override
  void onLoad() {
    if (restored) {
      return;
    }
    final p = PositionComponent(x: 10, y: 20, width: 30, height: 40);
    world.add(p);
    marker = p;
  }

  @override
  void update(double dt) {
    frames += 1;
    final p = marker;
    if (p != null) {
      p.moveTo(10 + frames, 20);
      p.angle = frames * 0.5;
    }
  }
}
""");
    await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    final js = File(p.join(out.path, 'world_scene.js')).readAsStringSync();
    // Flame 对象代理与自定义框架类拆成两个模块分别 import
    expect(js, contains("import { GameScene } from './runtime.js';"));
    expect(js, contains("import { PositionComponent, World } from './flame.js';"));
    expect(js, contains('this.world.add(p)'));
    expect(js, isNot(contains('__df.flame.getter')));
    expect(js, contains('new PositionComponent({"x": 10, "y": 20, "width": 30, "height": 40})'));
    expect(js, contains('.moveTo('));
    expect(js, contains('.angle ='));

    final flame = File(p.join(out.path, kFlameModule)).readAsStringSync();
    final runtime = File(p.join(out.path, kRuntimeModule)).readAsStringSync();
    final manifest = jsonDecode(File(p.join(out.path, 'manifest.json')).readAsStringSync()) as Map;
    expect((manifest['modules'] as List).map((m) => (m as Map)['path']).toSet(),
        containsAll([kRuntimeModule, kFlameModule, 'world_scene.js']));

    // runtime.js = 可热更运行时支撑代码（顶部） + 自定义框架类（GameScene 手写基线）
    expect(runtime, contains('// module: runtime.js | source: package:dynamic_flame_script (runtime.js)'));
    expect(runtime, contains('var df = globalThis.__df;'));
    expect(runtime, contains('var shared = df._state;'));
    expect(runtime, contains('df.FlameProxy = class FlameProxy'));
    expect(runtime, contains('var flame = {'));
    expect(runtime, contains('df._activateScene = function'));
    expect(runtime, contains('df.tick = function'));
    expect(runtime, contains('df.snapshot = function'));
    expect(runtime, contains('df.stop = function'));
    expect(runtime.indexOf('df.FlameProxy = class FlameProxy'),
        lessThan(runtime.indexOf('export class GameScene')));
    expect(runtime, contains('export class GameScene'));
    expect(runtime, contains('get world() {'));
    expect(runtime, contains('bindHost(host)'));
    expect(runtime, contains('return this._requireHost().world;'));
    expect(runtime, contains('_app_host_.invoke("Game.add"'));
    expect(runtime, isNot(contains('gameHost')));
    expect(runtime, contains('df._activateScene = function (moduleKey, entryName, snapshotJson, hostJson)'));
    // JS 版 GameScene 是手写封装，不翻译 Dart 实现（StateError / Dart 注入字段等）
    expect(runtime, isNot(contains('GameSceneHost')));
    expect(runtime, isNot(contains('StateError')));
    expect(runtime, isNot(contains('class World')));

    // flame.js 只放 Flame 框架代理类
    expect(flame, contains('// module: flame.js | source: package:dynamic_flame_script/flame.dart'));
    expect(flame, isNot(contains('GameScene')));
    expect(flame, isNot(contains('Hud')));
    expect(flame, isNot(contains('Input')));
    expect(flame, isNot(contains('runtime.js')));
    expect(runtime, isNot(contains('flame.js')));
    expect(flame, contains('export class World extends Component'));
    expect(flame, contains('__df.flame.register("World", World);'));
    expect(flame, contains('export class Component extends __df.FlameProxy'));
    expect(flame, contains('export class PositionComponent extends Component'));
    expect(flame, contains('__df.flame.register("PositionComponent", PositionComponent);'));
    expect(
      flame.indexOf('class Component extends'),
      lessThan(flame.indexOf('class PositionComponent extends')),
    );
    expect(flame, contains('this.__memberGet('));
    expect(flame, contains('this.__memberSet('));
    expect(flame, contains('this.__memberCall('));
    expect(runtime, contains('__memberCall(method, args)'));
    expect(runtime, contains('_app_host_.invoke("Handle.call"'));
    expect(runtime, contains('_app_host_.invoke("Handle.get"'));
    expect(runtime, contains('_app_host_.invoke("Handle.set"'));
    // 未用到的 SvgComponent 不会发射
    expect(flame, isNot(contains('class SvgComponent')));
  });


  test('ShapeComponent 代理：数据驱动的通用形状组件可直接实例化并读写属性', () async {
    _write(src, 'shape_scene.dart', """
import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart';
import 'package:dynamic_flame_script/flame.dart';

@PatchEntry()
class ShapeScene extends GameScene {
  ShapeComponent? actor;
  double opacity = 1;

  @override
  void onLoad() {
    if (restored) {
      return;
    }
    final c = ShapeComponent(
      shape: 'diamond',
      color: 0xFFC77DFF,
      x: 10,
      y: 20,
      width: 26,
      height: 26,
      alpha: 0.75,
    );
    world.add(c);
    actor = c;
  }

  @override
  void update(double dt) {
    final c = actor;
    if (c != null) {
      c.color = 0xFFFF0000;
      c.alpha = opacity;
      c.shape = 'circle';
    }
  }
}
""");
    await PatchBuilder.build(srcDir: src.path, outDir: out.path);
    final js = File(p.join(out.path, 'shape_scene.js')).readAsStringSync();
    expect(js, contains("import { ShapeComponent, World } from './flame.js';"));
    expect(js, contains("import { GameScene } from './runtime.js';"));
    expect(js, contains('new ShapeComponent({'));
    expect(js, contains('"shape": "diamond"'));
    expect(js, contains('"color": 4291263999'));
    expect(js, contains('this.world.add(c)'));
    expect(js, isNot(contains('__df.flame.getter')));

    final flame = File(p.join(out.path, kFlameModule)).readAsStringSync();
    expect(flame, contains('export class ShapeComponent extends PositionComponent'));
    expect(flame, contains('__df.flame.register("ShapeComponent", ShapeComponent);'));
    expect(flame, contains('return this.__memberGet("alpha");'));
    expect(flame, contains('this.__memberSet("shape", value);'));
    expect(flame, isNot(contains('GameScene')));
  });

  test('宿主 js/ 三方库：flame_svg.js 原样拷贝到 packages/，SvgComponent 改为 import 该模块', () async {
    final js = _tempSrc('js');
    addTearDown(() {
      if (js.existsSync()) js.deleteSync(recursive: true);
    });
    final flameSvgJs = """
// host-maintained flame_svg
import { PositionComponent } from '../flame.js';
export class SvgComponent extends PositionComponent {
  constructor(__o) {
    super(__df.FlameProxy.__init("SvgComponent", { "filename": __o && __o.filename }));
  }
}
__df.flame.register("SvgComponent", SvgComponent);
""";
    _write(js, 'flame_svg.js', flameSvgJs);
    _write(src, 'scripts/svg_scene.dart', """
import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart';
import 'package:dynamic_flame_script/flame.dart';

@PatchEntry()
class SvgScene extends GameScene {
  @override
  void onLoad() {
    final svg = SvgComponent(filename: 'player.svg', x: 1, y: 2, width: 3, height: 4);
    world.add(svg);
  }
}
""");

    final result = await PatchBuilder.build(
      srcDir: src.path,
      outDir: out.path,
      jsDir: js.path,
    );
    final scene = File(p.join(out.path, 'scripts', 'svg_scene.js')).readAsStringSync();
    expect(
      scene,
      contains("import { SvgComponent } from '../packages/flame_svg.js';"),
    );
    expect(scene, isNot(contains('SvgComponent,')), reason: '三方类不能混入 flame.js/runtime.js import');
    expect(scene, contains('new SvgComponent({'));

    final copied = File(p.join(out.path, 'packages', 'flame_svg.js'));
    expect(copied.existsSync(), isTrue);
    expect(copied.readAsStringSync(), flameSvgJs);

    final flame = File(p.join(out.path, kFlameModule)).readAsStringSync();
    final runtime = File(p.join(out.path, kRuntimeModule)).readAsStringSync();
    expect(flame, isNot(contains('class SvgComponent')));
    // 三方 JS 自身 import 的父类仍由 flame.js 提供；GameScene 在 runtime.js
    expect(flame, contains('export class PositionComponent extends Component'));
    expect(flame, contains('__df.flame.register("Component", Component);'));
    expect(runtime, contains('export class GameScene'));
    expect(runtime, isNot(contains('SvgComponent')));
    expect(scene, contains("import { World } from '../flame.js';"));
    expect(scene, contains("import { GameScene } from '../runtime.js';"));

    final manifest = jsonDecode(
      File(p.join(out.path, 'manifest.json')).readAsStringSync(),
    ) as Map<String, dynamic>;
    final modulePaths =
        (manifest['modules'] as List).map((m) => (m as Map)['path']).toList();
    expect(modulePaths, contains('packages/flame_svg.js'));
    expect(result.modules.map((m) => m.path), contains('packages/flame_svg.js'));

    final archive = ZipDecoder().decodeBytes(File('${out.path}.zip').readAsBytesSync());
    final zipNames = archive.files.map((f) => f.name).toList();
    expect(zipNames, contains('packages/flame_svg.js'));
    expect(
      utf8.decode(archive.files.firstWhere((f) => f.name == 'packages/flame_svg.js').content as List<int>),
      flameSvgJs,
    );

    // 三方 JS 内容变化会改变 buildId（随补丁一起热更）
    final oldBuildId = result.buildId;
    _write(js, 'flame_svg.js', '$flameSvgJs// v2\n');
    final rebuilt = await PatchBuilder.build(
      srcDir: src.path,
      outDir: out.path,
      jsDir: js.path,
    );
    expect(rebuilt.buildId, isNot(oldBuildId));
    expect(
      File(p.join(out.path, 'packages', 'flame_svg.js')).readAsStringSync(),
      contains('// v2'),
    );
  });
}
