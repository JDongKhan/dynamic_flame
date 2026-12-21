import 'dart:convert';

import 'package:dynamic_flame/dynamic_flame.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart';
import 'package:flame/game.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

const _theme = {'player': SpriteStyle.circle(size: 20, color: Color(0xFFFFFFFF))};

Map<String, String> _patchFiles({
  required String buildId,
  required String js,
  String protocol = '1.1',
  String? overrideHash,
}) {
  return buildPatchFiles(
    buildId: buildId,
    id: 'scene',
    entry: 'Scene',
    file: 'scene.js',
    modules: {'scene.js': js},
    protocol: protocol,
    overrideEntrySha: overrideHash,
  );
}

class _MutablePatchSource implements PatchSource {
  Map<String, String> files;
  _MutablePatchSource(this.files);

  @override
  Future<PatchManifest?> loadManifest() => MemoryPatchSource(files).loadManifest();

  @override
  Future<String> loadModule(String path) =>
      MemoryPatchSource(files).loadModule(path);
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() ready, {
  String? reason,
}) async {
  for (var i = 0; i < 200 && !ready(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await tester.pump();
  }
  expect(ready(), isTrue, reason: reason);
}

void main() {
  const v1Js = sceneV1Js;
  const v2Js = sceneV2Js;

  testWidgets('DynamicFlameGame: initial load, script ops, hot swap keeps state',
      (tester) async {
    final source = _MutablePatchSource(_patchFiles(buildId: 'b1', js: v1Js));
    final runtime = ScriptPatchRuntime(
      scriptId: 'scene',
      patchManager: PatchManager(source),
    );
    final game = DynamicFlameGame(runtime: runtime, spriteTheme: _theme);

    await tester.runAsync(() async {
      await tester.pumpWidget(GameWidget(game: game));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => runtime.session != null || game.status.value.lastError != null,
        reason: 'initial patch load timed out',
      );
      expect(game.status.value.lastError, isNull);
      expect(runtime.buildId, 'b1');
      expect(game.entities.entityCount, 1);
      expect(game.entities.recordOf(1)!.sprite, 'player');
      expect(game.entities.recordOf(1)!.x, 100);

      int frames() =>
          (jsonDecode(runtime.session!.snapshotJson()!) as Map)['frames'] as int;

      // 注：GameWidget 每次 pump 也会驱动一次 update（dt=0），因此按脚本内
      // frames 计数推算期望值，而不是假设固定帧数。
      // 按住 D → axisX=1 → x = 100 + frames * 1
      game.input.handleKeyEvent(const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyD,
        logicalKey: LogicalKeyboardKey.keyD,
        timeStamp: Duration.zero,
      ));
      final f1 = frames() + 1;
      game.update(0.016);
      expect(game.entities.recordOf(1)!.x, 100 + f1);
      // 松开 D
      game.input.handleKeyEvent(const KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.keyD,
        logicalKey: LogicalKeyboardKey.keyD,
        timeStamp: Duration.zero,
      ));

      // 按 Space（tapped）→ score += 10 并写 HUD；松开方向键后 x 回到 100
      game.input.handleKeyEvent(const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.space,
        logicalKey: LogicalKeyboardKey.space,
        timeStamp: Duration.zero,
      ));
      game.update(0.016);
      expect(game.hud.value.value.score, 10);
      expect(game.entities.recordOf(1)!.x, 100);
      game.input.handleKeyEvent(const KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.space,
        logicalKey: LogicalKeyboardKey.space,
        timeStamp: Duration.zero,
      ));

      // 热切换到 v2（补丁源换成新 buildId）
      source.files = _patchFiles(buildId: 'b2', js: v2Js);
      final swapped = await runtime.checkForPatch();
      expect(swapped, isTrue, reason: game.status.value.lastError ?? '');
      expect(runtime.buildId, 'b2');
      expect(runtime.hotSwapCount, 1);
      expect(game.status.value.lastError, isNull);

      // 实体保留（未重新 spawn），HUD 与脚本状态来自 v2 的 onLoad()（restored=true）
      expect(game.entities.entityCount, 1);
      expect(game.entities.spawnCount, 1);
      expect(game.entities.recordOf(1), isNotNull);
      expect(game.hud.value.value.score, 10);
      expect(game.hud.value.value.message, 'v2 running');

      // v2：每帧 +1 分；按下 D 后 x = 100 + frames * 2（frames 从 v1 续上）
      final f2 = frames() + 1;
      game.input.handleKeyEvent(const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyD,
        logicalKey: LogicalKeyboardKey.keyD,
        timeStamp: Duration.zero,
      ));
      game.update(0.016);
      expect(game.hud.value.value.score, 11);
      expect(game.entities.recordOf(1)!.x, 100 + f2 * 2);
      game.input.handleKeyEvent(const KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.keyD,
        logicalKey: LogicalKeyboardKey.keyD,
        timeStamp: Duration.zero,
      ));

      // 同一个 buildId 再检查：不重复切换
      expect(await runtime.checkForPatch(), isFalse);
      expect(runtime.hotSwapCount, 1);

      // 损坏补丁（hash 不匹配）：保持 b2 继续运行并上报错误
      source.files = _patchFiles(buildId: 'b3', js: v2Js, overrideHash: 'deadbeef');
      expect(await runtime.checkForPatch(), isFalse);
      expect(runtime.buildId, 'b2');
      expect(game.status.value.lastError, contains('sha256'));
      game.update(0.016);
      expect(game.hud.value.value.score, 12);

      // 协议不兼容：保持 b2
      source.files = _patchFiles(buildId: 'b4', js: v2Js, protocol: '9.0');
      expect(await runtime.checkForPatch(), isFalse);
      expect(runtime.buildId, 'b2');
      expect(game.status.value.lastError, contains('协议'));

      // 卸载视图，释放资源
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });

  testWidgets('DynamicFlameGame: broken new script keeps old version running',
      (tester) async {
    final source = _MutablePatchSource(_patchFiles(buildId: 'b1', js: v2Js));
    final runtime = ScriptPatchRuntime(
      scriptId: 'scene',
      patchManager: PatchManager(source),
    );
    final game = DynamicFlameGame(runtime: runtime, spriteTheme: _theme);

    await tester.runAsync(() async {
      await tester.pumpWidget(GameWidget(game: game));
      await tester.pump();
      await _pumpUntil(tester, () => runtime.session != null);
      final s0 = game.hud.value.value.score;
      game.update(0.016);
      expect(game.hud.value.value.score, s0 + 1);

      // 新版本语法错误 → 新引擎启动失败，旧会话继续跑
      final s1 = game.hud.value.value.score;
      source.files = _patchFiles(buildId: 'b2', js: 'class { broken');
      expect(await runtime.checkForPatch(), isFalse);
      expect(runtime.buildId, 'b1');
      expect(game.status.value.lastError, isNotNull);
      expect(runtime.isRunning, isTrue);

      game.update(0.016);
      expect(game.hud.value.value.score, s1 + 1);

      // 新版本入口模块 import 了不存在的依赖模块 → 模块加载失败，旧版本继续运行
      const badImport = "import { x } from './gone.js';\nexport class Scene {}";
      source.files = buildPatchFiles(
        buildId: 'b3',
        id: 'scene',
        entry: 'Scene',
        file: 'scene.js',
        modules: const {'scene.js': badImport},
      );
      expect(await runtime.checkForPatch(), isFalse);
      expect(runtime.buildId, 'b1');
      expect(game.status.value.lastError, contains('gone.js'));
      expect(runtime.isRunning, isTrue);
      game.update(0.016);
      expect(game.hud.value.value.score, s1 + 2);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });

  testWidgets('DynamicFlameGame: missing patch surfaces error, no crash',
      (tester) async {
    final runtime = ScriptPatchRuntime(
      scriptId: 'scene',
      patchManager: PatchManager(MemoryPatchSource({})),
    );
    final game = DynamicFlameGame(runtime: runtime, spriteTheme: _theme);
    await tester.runAsync(() async {
      await tester.pumpWidget(GameWidget(game: game));
      await tester.pump();
      await _pumpUntil(tester, () => game.status.value.lastError != null);
      expect(game.status.value.lastError, contains('未找到补丁'));
      expect(runtime.isRunning, isFalse);
      game.update(0.016); // 无脚本也不崩
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });

  testWidgets('DynamicFlameGame: wrong scriptId in patch reports error',
      (tester) async {
    final runtime = ScriptPatchRuntime(
      scriptId: 'other_scene',
      patchManager: PatchManager(
        MemoryPatchSource(_patchFiles(buildId: 'b1', js: v1Js)),
      ),
    );
    final game = DynamicFlameGame(runtime: runtime, spriteTheme: _theme);
    await tester.runAsync(() async {
      await tester.pumpWidget(GameWidget(game: game));
      await tester.pump();
      await _pumpUntil(tester, () => game.status.value.lastError != null);
      expect(game.status.value.lastError, contains('other_scene'));
      expect(runtime.isRunning, isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });

  testWidgets('DynamicFlameGame 只做宿主外壳：生命周期全部委托给 DynamicFlameRuntime',
      (tester) async {
    final runtime = _RecordingRuntime();
    final game = DynamicFlameGame(runtime: runtime);
    addTearDown(game.disposeForTest);

    await tester.runAsync(() async {
      await tester.pumpWidget(GameWidget(game: game));
      await tester.pump();
      expect(runtime.events.take(2), ['attach', 'load']);
      expect(identical(runtime.host, game), isTrue);
      expect(game.status.value.summary, 'custom_runtime');

      game.update(0.016);
      expect(runtime.events, contains('update:0.016'));

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(runtime.events, containsAll(['remove', 'dispose']));
    });
  });

  group('InputState', () {
    test('axis, keys, tapped edge semantics and pointer local state', () {
      final input = InputState();
      input.handleKeyEvent(const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.arrowRight,
        logicalKey: LogicalKeyboardKey.arrowRight,
        timeStamp: Duration.zero,
      ));
      input.handleKeyEvent(const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyW,
        logicalKey: LogicalKeyboardKey.keyW,
        timeStamp: Duration.zero,
      ));
      input.handlePointerDown(10, 20);
      expect(input.axisX, 1.0);
      expect(input.axisY, -1.0);
      expect(input.pointerLocalX, 10.0);
      expect(input.pointerLocalY, 20.0);
      expect(input.pointerDown, isTrue);
      expect(input.pressedKeys, containsAll(['ArrowRight', 'KeyW']));
      expect(input.isKeyDown('ArrowRight'), isTrue);
      expect(input.isKeyTapped('ArrowRight'), isTrue);
      expect(input.isKeyTapped('KeyW'), isTrue);

      // 下一帧：仍然按住（isKeyDown 保留），但 tapped 已清空
      input.endFrame();
      expect(input.axisX, 1.0);
      expect(input.isKeyDown('ArrowRight'), isTrue);
      expect(input.isKeyTapped('ArrowRight'), isFalse);

      input.handleKeyEvent(const KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.arrowRight,
        logicalKey: LogicalKeyboardKey.arrowRight,
        timeStamp: Duration.zero,
      ));
      expect(input.axisX, 0.0);
      expect(input.pressedKeys, ['KeyW']);

      input.reset();
      expect(input.pressedKeys, isEmpty);
      expect(input.pointerDown, isFalse);
    });
  });

  testWidgets('NativeSceneRunner: 同一个 GameScript 类可以在 Dart 侧原生运行',
      (tester) async {
    final runtime = ScriptPatchRuntime(
      scriptId: 'scene',
      patchManager: PatchManager(MemoryPatchSource({})),
    );
    final game = DynamicFlameGame(runtime: runtime, spriteTheme: _theme);
    final scene = _NativeScene();
    final runner = NativeSceneRunner(game, scene);
    addTearDown(game.disposeForTest);

    await runner.start();
    expect(game.entities.entityCount, 1);
    expect(game.entities.recordOf(1)!.sprite, 'player');
    expect(game.entities.recordOf(1)!.x, 100);
    expect(game.hud.value.value.score, 0);

    // 方向键 → Input.axisX（原生静态 getter → FlameNative.host → InputState）
    game.input.handleKeyEvent(const KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.arrowRight,
      logicalKey: LogicalKeyboardKey.arrowRight,
      timeStamp: Duration.zero,
    ));
    runner.tick(0.016); // frames=1，x = 100 + 1*1
    expect(game.entities.recordOf(1)!.x, 101);

    game.input.handleKeyEvent(const KeyUpEvent(
      physicalKey: PhysicalKeyboardKey.arrowRight,
      logicalKey: LogicalKeyboardKey.arrowRight,
      timeStamp: Duration.zero,
    ));
    game.input.handleKeyEvent(const KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.space,
      logicalKey: LogicalKeyboardKey.space,
      timeStamp: Duration.zero,
    ));
    runner.tick(0.016); // frames=2，x 回到 100，Space tapped → score=10
    expect(game.entities.recordOf(1)!.x, 100);
    expect(game.hud.value.value.score, 10);
    expect(runner.isRunning, isTrue);
    // runner.tick 末尾消费 tapped（与 JS 会话的宿主驱动一致）
    expect(game.input.isKeyTapped('Space'), isFalse);

    runner.stop();
    expect(game.hud.value.value.message, 'stopped');
    expect(runner.isRunning, isFalse);
  });
}

/// 测试用原生场景（普通 Dart 类：可直接 NativeSceneRunner 运行，也可被生成器
/// 一比一翻译成 JS 热更加载）。
class _NativeScene extends GameScript {
  int entityId = 0;
  int score = 0;
  int frames = 0;

  @override
  void onLoad() {
    entityId = Stage.spawn(sprite: 'player', x: 100, y: 200);
    Hud.setScore(0);
  }

  @override
  void update(double dt) {
    frames += 1;
    Stage.moveTo(entityId, 100 + Input.axisX * frames, 200);
    if (Input.isKeyTapped('Space')) {
      score += 10;
      Hud.setScore(score);
    }
  }

  @override
  void onRemove() {
    Hud.setMessage('stopped');
  }
}


class _RecordingRuntime extends DynamicFlameRuntime {
  final List<String> events = [];

  @override
  void onAttach() {
    events.add('attach');
    // onAttach 时宿主共享状态已经就绪，运行时可以通过 host 访问 world/bridge 等。
    expect(host.world, isNotNull);
    host.updateStatus('custom_runtime');
  }

  @override
  Future<void> onLoad() async {
    events.add('load');
  }

  @override
  void update(double dt) {
    events.add('update:$dt');
  }

  @override
  void onRemove() {
    events.add('remove');
  }

  @override
  void onDispose() {
    events.add('dispose');
  }
}
