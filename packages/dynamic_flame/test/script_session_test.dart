import 'package:dynamic_flame/dynamic_flame.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

const _entry = ScriptEntry(
  id: 'scene',
  entry: 'Scene',
  file: 'scene.js',
  sha256: 'unused',
  size: 0,
);

void _keyDown(InputState input, LogicalKeyboardKey key) {
  input.handleKeyEvent(KeyDownEvent(
    physicalKey: _physicalOf(key),
    logicalKey: key,
    timeStamp: Duration.zero,
  ));
}

void _keyUp(InputState input, LogicalKeyboardKey key) {
  input.handleKeyEvent(KeyUpEvent(
    physicalKey: _physicalOf(key),
    logicalKey: key,
    timeStamp: Duration.zero,
  ));
}

PhysicalKeyboardKey _physicalOf(LogicalKeyboardKey key) {
  if (key == LogicalKeyboardKey.arrowRight) return PhysicalKeyboardKey.arrowRight;
  if (key == LogicalKeyboardKey.arrowLeft) return PhysicalKeyboardKey.arrowLeft;
  if (key == LogicalKeyboardKey.keyW) return PhysicalKeyboardKey.keyW;
  if (key == LogicalKeyboardKey.space) return PhysicalKeyboardKey.space;
  return PhysicalKeyboardKey.keyA;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestRig rig;
  late List<String> calls;
  late List<Object?> lastArgs;

  /// 与宿主帧循环一致：tick 之后清空本帧 tapped。
  bool tick(ScriptSession session, double dt) {
    final ok = session.tick(dt);
    rig.input.endFrame();
    return ok;
  }

  ScriptSession load(
    String entryJs, {
    String buildId = 'b1',
    String? snapshotJson,
    Map<String, String> extraModules = const {},
    ScriptEntry entry = _entry,
  }) {
    final modules = withRuntimeSupport(<String, String>{
      entry.file: entryJs,
      ...extraModules,
    });
    return ScriptSession.load(
      buildId: buildId,
      entry: entry,
      moduleSources: modules,
      engine: rig.engine,
      onError: rig.errors.add,
      snapshotJson: snapshotJson,
    );
  }

  setUp(() {
    calls = [];
    lastArgs = [];
    rig = TestRig(hostMethods: {
      'probe.record': (Object? arg) {
        calls.add('probe.record');
        lastArgs.add(arg);
        return 'ok';
      },
    });
  });

  tearDown(() => rig.dispose());

  test('load, tick, snapshot: exported entry class + host-injected classes via bridge', () {
    final session = load(sceneV1Js);
    addTearDown(session.dispose);

    // onLoad() 生成实体（Stage.spawn 具名实参 → 宿主 Dart 方法）
    expect(rig.store.entityCount, 1);
    expect(rig.store.recordOf(1)!.sprite, 'player');
    expect(rig.store.recordOf(1)!.x, 100);
    expect(rig.store.recordOf(1)!.y, 200);

    // 第 1 帧：按住 ArrowRight → Input.axisX=1 → x = 100 + 1*1
    _keyDown(rig.input, LogicalKeyboardKey.arrowRight);
    expect(tick(session, 0.016), isTrue);
    expect(rig.store.recordOf(1)!.x, 101);
    expect(rig.errors, isEmpty);

    // 第 2 帧：松开方向键，按 Space（tapped）→ score += 10
    _keyUp(rig.input, LogicalKeyboardKey.arrowRight);
    _keyDown(rig.input, LogicalKeyboardKey.space);
    expect(tick(session, 0.016), isTrue);
    expect(rig.store.recordOf(1)!.x, 100);
    expect(rig.hud.value.value.score, 10);

    final snap = session.snapshotJson();
    expect(snap, isNotNull);
    expect(snap, contains('"score":10'));
    expect(snap, contains('"frames":2'));
    expect(snap, contains('"entityId":1'));
    expect(rig.errors, isEmpty);
  });

  test('restore from snapshot keeps host entity id and script fields', () {
    final first = load(sceneV1Js);
    _keyDown(rig.input, LogicalKeyboardKey.space);
    _keyUp(rig.input, LogicalKeyboardKey.space);
    tick(first, 0.016);
    _keyDown(rig.input, LogicalKeyboardKey.space);
    _keyUp(rig.input, LogicalKeyboardKey.space);
    tick(first, 0.016);
    final snapshot = first.snapshotJson()!;
    expect(snapshot, contains('"score":20'));

    // 恢复：不重新 spawn（实体仍是 1 个），字段来自快照
    final restored = load(sceneV1Js, buildId: 'b2', snapshotJson: snapshot);
    addTearDown(restored.dispose);
    expect(rig.store.entityCount, 1);
    expect(rig.store.spawnCount, 1);

    // 恢复后继续移动的是原实体 id=1，且 frames 从 2 继续
    _keyDown(rig.input, LogicalKeyboardKey.arrowRight);
    tick(restored, 0.016);
    expect(rig.store.recordOf(1)!.x, 100 + 3);
    expect(rig.errors, isEmpty);
    expect(restored.snapshotJson(), contains('"frames":3'));
  });

  test('GameScene 生命周期对齐 FlameGame：onLoad → onMount → update → onRemove → onDispose', () {
    String sceneJs(String tag) => '''
export class Scene {
  constructor() { this.tag = "$tag"; }
  onLoad() { _app_host_.invoke("probe.record", ["$tag.load:" + this.restored]); }
  onMount() { _app_host_.invoke("probe.record", ["$tag.mount"]); }
  update(dt) { _app_host_.invoke("probe.record", ["$tag.update:" + dt]); }
  onRemove() { _app_host_.invoke("probe.record", ["$tag.remove"]); }
  onDispose() { _app_host_.invoke("probe.record", ["$tag.dispose"]); }
}
''';

    List<String> events() =>
        lastArgs.map((e) => e as String).toList();

    final v1 = load(sceneJs('v1'), buildId: 'b1');
    addTearDown(v1.dispose);
    expect(events(), ['v1.load:false', 'v1.mount']);

    expect(tick(v1, 0.016), isTrue);
    expect(events(), ['v1.load:false', 'v1.mount', 'v1.update:0.016']);
    final snap = v1.snapshotJson()!;
    // restored 是运行时维护字段，不进入快照
    expect(snap, isNot(contains('restored')));

    lastArgs.clear();
    final v2 = load(sceneJs('v2'), buildId: 'b2', snapshotJson: snap);
    addTearDown(v2.dispose);
    // 新场景先完成 onLoad/onMount，随后旧场景依次 onRemove/onDispose
    expect(events(), ['v2.load:true', 'v2.mount', 'v1.remove', 'v1.dispose']);

    lastArgs.clear();
    expect(tick(v2, 0.016), isTrue);
    expect(events(), ['v2.update:0.016']);

    lastArgs.clear();
    v2.stop();
    expect(events(), ['v2.remove', 'v2.dispose']);
  });

  test('hot swap between versions: same module path re-executes under new buildId', () {
    final v1 = load(sceneV1Js, buildId: 'b1');
    _keyDown(rig.input, LogicalKeyboardKey.space);
    _keyUp(rig.input, LogicalKeyboardKey.space);
    tick(v1, 0.016);
    final snapshot = v1.snapshotJson()!;

    // 同一模块路径 scene.js，但 buildId 不同 → 命名空间不同，加载 v2 模块文本
    final v2 = load(sceneV2Js, buildId: 'b2', snapshotJson: snapshot);
    addTearDown(v2.dispose);

    // v2 onLoad() 且 restored=true 不走 spawn（实体仍只有 1 个），设置了新提示
    expect(rig.store.entityCount, 1);
    expect(rig.store.spawnCount, 1);
    expect(rig.hud.value.value.message, 'v2 running');

    // v2 每帧 +1 分：v1 留下 10 分 → 11 分，且 x 按 v2 的 *2 速度移动
    _keyDown(rig.input, LogicalKeyboardKey.arrowRight);
    tick(v2, 0.016);
    final snap = v2.snapshotJson()!;
    expect(snap, contains('"score":11'));
    expect(rig.store.recordOf(1)!.x, 100 + 2 * 2);
    expect(rig.errors, isEmpty);
  });

  test('unknown channel and failing host method report errors without crashing tick', () {
    final session = load('''
export class Scene {
  onLoad() { this.n = 0; }
  update(dt) {
    this.n += 1;
    _app_host_.invoke("no.such.op", [1]);
    _app_host_.invoke("Stage.destroy", [999]); // 不存在的实体
    _app_host_.invoke("probe.record", [{ n: this.n }]);
  }
}
''');
    addTearDown(session.dispose);

    expect(tick(session, 0.016), isTrue, reason: rig.errors.join(' | '));
    expect(tick(session, 0.016), isTrue, reason: rig.errors.join(' | '));
    expect(calls, ['probe.record', 'probe.record']);
    expect(lastArgs.last, {'n': 2});
    expect(rig.errors.where((e) => e.contains('未知宿主通道: no.such.op')), hasLength(2));
    expect(rig.errors.where((e) => e.contains('实体不存在')), hasLength(2));
  });

  test('update exception is reported and returns false', () {
    final session = load('''
export class Scene {
  onLoad() { this.ok = true; }
  update(dt) { if (this.ok) { throw new Error("boom"); } }
}
''');
    addTearDown(session.dispose);

    expect(tick(session, 0.016), isFalse);
    expect(rig.errors.single, contains('boom'));
  });

  test('syntax error / missing entry export / startup exception throw ScriptSessionException', () {
    expect(
      () => load('class { syntax error', buildId: 'syntax_err'),
      throwsA(isA<ScriptSessionException>()
          .having((e) => e.message, 'message', contains('scene.js'))),
    );

    expect(
      () => load('var x = 1;', buildId: 'no_scene'),
      throwsA(isA<ScriptSessionException>()
          .having((e) => e.message, 'message', contains('Scene'))),
    );

    expect(
      () => load('''
export class Scene {
  onLoad() { throw new Error("start failed"); }
}
''', buildId: 'start_fail'),
      throwsA(isA<ScriptSessionException>()
          .having((e) => e.message, 'message', contains('start failed'))),
    );
    expect(rig.store.entityCount, 0);
  });

  test('input / view getters reflect host state via capability channels', () {
    final session = load('''
export class Scene {
  onLoad() { this.out = ""; }
  update(dt) {
    this.out = [
      _app_host_.invoke("View.width", []),
      _app_host_.invoke("View.height", []),
      _app_host_.invoke("Input.axisX", []),
      _app_host_.invoke("Input.axisY", []),
      _app_host_.invoke("Input.pointerX", []),
      _app_host_.invoke("Input.pointerY", []),
      _app_host_.invoke("Input.pointerDown", []),
      _app_host_.invoke("Input.isKeyDown", ["KeyW"]),
      _app_host_.invoke("Input.isKeyTapped", ["Space"]),
      _app_host_.invoke("Input.isKeyTapped", ["KeyA"]),
    ].join(",");
  }
}
''');
    addTearDown(session.dispose);

    _keyDown(rig.input, LogicalKeyboardKey.keyW);
    _keyDown(rig.input, LogicalKeyboardKey.space);
    rig.input.handlePointerDown(6.25, 17.25);
    tick(session, 0.016);
    final out = session.snapshotJson()!;
    // TestNativeHost: pointerX/Y = local * 2（12.5 / 34.5）
    expect(out, contains('480,800,0,-1,12.5,34.5,true,true,true,false'));
    expect(rig.errors, isEmpty);
  });

  group('ES module 加载器：跨文件 import / export', () {
    const apiJs = '''
export class GameScene {
  constructor() {}
  onLoad() {}
  update(dt) {}
  onRemove() {}
}
export class Stage {
  static spawn(__o) {
    return _app_host_.invoke("Stage.spawn", arguments.length ? arguments[0] : {});
  }
  static moveTo(id, x, y) {
    return _app_host_.invoke("Stage.moveTo", Array.prototype.slice.call(arguments));
  }
}
export class Hud {
  static setScore(score) {
    return _app_host_.invoke("Hud.setScore", Array.prototype.slice.call(arguments));
  }
}
''';

    test('nested modules, named imports, namespace import, shared dep evaluated once per buildId', () {
      const entryJs = '''
import { GameScene, Stage, Hud } from '../flame_api.js';
import { Mover, speedOf, kGain } from '../model/entity.js';
import * as counter from '../util/counter.js';
export class Scene extends GameScene {
  constructor() {
    super();
    this.mover = null;
    this.frames = 0;
  }
  onLoad() {
    this.mover = new Mover(Stage.spawn({ sprite: "player", x: 100, y: 200 }));
    this.frames = 0;
  }
  update(dt) {
    this.frames += 1;
    const v = speedOf(counter.bump(1)) + kGain;
    this.mover.step(v * this.frames);
    Hud.setScore(v);
  }
}
''';
      const entityJs = '''
import { Stage } from '../flame_api.js';
export class Mover {
  constructor(id) { this.id = id; }
  step(n) { Stage.moveTo(this.id, 100 + n, 200); }
}
export function speedOf(base) { return base * 2; }
export let kGain = 5;
''';
      const counterJs = '''
_app_host_.invoke("probe.record", ["counter-load"]);
export function bump(n) { return n + 1; }
''';
      final modules = {
        'flame_api.js': apiJs,
        'model/entity.js': entityJs,
        'util/counter.js': counterJs,
      };
      final entry = const ScriptEntry(
        id: 'scene',
        entry: 'Scene',
        file: 'scenes/main.js',
        sha256: 'unused',
        size: 0,
      );

      final session = load(entryJs, extraModules: modules, entry: entry);
      addTearDown(session.dispose);
      // 依赖模块的执行顺序：flame_api → entity → counter → entry；
      // 依赖的顶层代码在加载期恰好执行一次（同一 buildId 不重复执行）。
      expect(calls, ['probe.record']);
      expect(lastArgs.single, 'counter-load');

      // 入口跨文件 new Mover / 调用 speedOf / 读取 kGain / 命名空间 counter.bump
      expect(rig.store.entityCount, 1);
      expect(tick(session, 0.016), isTrue, reason: rig.errors.join(' | '));
      // counter.bump(1)=2 → speedOf=4 → +kGain(5)=9 → Mover.step(9*1) → x=109
      expect(rig.store.recordOf(1)!.x, 109);
      expect(rig.store.recordOf(1)!.y, 200);
      expect(rig.hud.value.value.score, 9);
      expect(rig.errors, isEmpty);

      // 同一 buildId 再加载一次场景（例如重新 applyPatch 同版本）：
      // 模块已在 JS 注册表就绪 → 不重新执行模块顶层代码，只新建场景实例。
      final again = load(entryJs, extraModules: modules, entry: entry);
      addTearDown(again.dispose);
      expect(calls, ['probe.record']);
      expect(rig.store.entityCount, 2);

      // 换 buildId（新版本）：模块命名空间不同 → 重新执行模块顶层代码。
      final nextBuild = load(entryJs, buildId: 'b2', extraModules: modules, entry: entry);
      addTearDown(nextBuild.dispose);
      expect(calls, ['probe.record', 'probe.record']);
      expect(rig.store.entityCount, 3);
    });

    test('Dart import 前缀 → import * as；export 桶文件转发', () {
      const entryJs = '''
import * as m from './math/barrel.js';
export class Scene {
  constructor() {
    this.v = null;
    this.n = 0;
  }
  onLoad() {
    this.v = new m.Vec(3, 4);
    this.n = m.twice(21);
  }
  update(dt) {}
}
''';
      const vecJs = '''
export class Vec {
  constructor(x, y) { this.x = x; this.y = y; }
}
export function twice(v) { return v * 2; }
''';
      const barrelJs = "export { Vec, twice } from './vec.js';";
      final session = load(entryJs, extraModules: {
        'math/vec.js': vecJs,
        'math/barrel.js': barrelJs,
      });
      addTearDown(session.dispose);
      final snap = session.snapshotJson()!;
      expect(snap, contains('"x":3'));
      expect(snap, contains('"y":4'));
      expect(snap, contains('"n":42'));
      expect(rig.errors, isEmpty);
    });

    test('circular import: placeholder + fixup makes deferred references work', () {
      const aJs = '''
import { B } from './b.js';
export class A {
  make() { return new B(); }
}
export function aTag() { return 'a'; }
''';
      const bJs = '''
import { A, aTag } from './a.js';
export class B {
  describe() { return 'B(' + aTag() + ')'; }
}
''';
      final warnings = <String>[];
      final loader = ScriptModuleLoader(
        engine: rig.engine,
        buildId: 'cyc',
        moduleSources: {
          'cycle/a.js': aJs,
          'cycle/b.js': bJs,
        },
        onWarning: warnings.add,
      );
      loader.ensureLoaded('cycle/a.js');
      expect(warnings.single, contains('循环 import'));
      expect(warnings.single, contains('cycle/a.js'));
      expect(warnings.single, contains('cycle/b.js'));

      // 模块加载完成后，b.js 里对 a.js 的导入绑定已被 fixup 回填：
      // A.make() → new B() → B.describe() → aTag() → 'B(a)'
      final entry = const ScriptEntry(
        id: 'scene',
        entry: 'A',
        file: 'cycle/a.js',
        sha256: 'unused',
        size: 0,
      );
      final session = ScriptSession.load(
        buildId: 'cyc',
        entry: entry,
        moduleSources: withRuntimeSupport(const {
          'cycle/a.js': aJs,
          'cycle/b.js': bJs,
        }),
        engine: rig.engine,
        onError: rig.errors.add,
      );
      addTearDown(session.dispose);
      // 没有 onLoad 的类也能被激活：直接调用方法验证绑定（经快照拿不到方法，
      // 这里用动态脚本在引擎里验证）
      expect(
        rig.engine.evaluate(
          'var a = __df._module("cyc/cycle/a.js"); a.A.prototype.make.call(new a.A()).describe();',
        ),
        'B(a)',
      );
      expect(rig.errors, isEmpty);
    });

    test('missing dependency / non-relative import / dependency error / missing export are rejected', () {
      expect(
        () => load("import { x } from './nope.js';\nexport class Scene {}"),
        throwsA(isA<ScriptSessionException>().having(
            (e) => e.message, 'message', allOf(contains('nope.js'), contains('不存在')))),
      );

      expect(
        () => load("import { x } from 'lodash';\nexport class Scene {}"),
        throwsA(isA<ScriptSessionException>()
            .having((e) => e.message, 'message', contains('相对路径'))),
      );

      expect(
        () => load("import './../../outside.js';\nexport class Scene {}"),
        throwsA(isA<ScriptSessionException>()
            .having((e) => e.message, 'message', contains('超出'))),
      );

      expect(
        () => load(
          "import { x } from './dep.js';\nexport class Scene {}",
          extraModules: const {'dep.js': 'class {'},
        ),
        throwsA(isA<ScriptSessionException>()
            .having((e) => e.message, 'message', allOf(contains('dep.js'), contains('执行失败')))),
      );

      // dep.js 与入口都合法（入口未引用 x）→ 正常加载并激活
      final ok = load(
        "import { x } from './dep.js';\nexport class Scene { onLoad() {} update(dt) {} }",
        extraModules: const {'dep.js': 'export const x = 1;'},
      );
      addTearDown(ok.dispose);


      expect(
        () => load('export const x = 1;', buildId: 'no_export'),
        throwsA(isA<ScriptSessionException>()
            .having((e) => e.message, 'message', contains('入口类未导出'))),
      );
    });
  });
}