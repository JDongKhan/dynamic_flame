import 'package:dynamic_flame/dynamic_flame.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

/// 回归：Flame `GameWidget` 默认 `autofocus: true` 会抢走 primary focus 并吞掉按键，
/// 导致宿主键盘事件永远进不了 `InputState`。本测试走真实 Focus 链路
/// （tester.sendKeyDownEvent → FocusManager → DynamicFlameView 的 Focus → InputState → JS 脚本）。
void main() {
  testWidgets('DynamicFlameView: 按键经焦点链路送达脚本并驱动玩法', (tester) async {
    final js = sceneV1Js;
    final files = buildPatchFiles(
      buildId: 'viewtest',
      id: 'scene',
      entry: 'Scene',
      file: 'scene.js',
      modules: {'scene.js': js},
    );
    final runtime = ScriptPatchRuntime(
      scriptId: 'scene',
      patchManager: PatchManager(MemoryPatchSource(files)),
    );
    final game = DynamicFlameGame(
      runtime: runtime,
      spriteTheme: const {
        'player': SpriteStyle.circle(size: 20, color: Color(0xFFFFFFFF)),
      },
    );

    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: DynamicFlameView(game: game))),
    );
    for (var i = 0; i < 200 && runtime.session == null; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(runtime.session, isNotNull,
        reason: game.status.value.lastError ?? 'initial patch load timed out');
    expect(game.status.value.lastError, isNull);

    // 1) 按住 ArrowRight：事件进入 InputState，脚本按 axisX=1 把玩家向右移动。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(game.input.pressedKeys, contains('ArrowRight'),
        reason: '键盘事件没有到达 InputState（焦点被 GameWidget 抢走了？）');
    final x0 = game.entities.recordOf(1)!.x;
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(game.entities.recordOf(1)!.x, greaterThan(x0));

    // 2) 松开后主动画不再移动。
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 100));
    expect(game.input.pressedKeys, isEmpty);
    final x1 = game.entities.recordOf(1)!.x;
    await tester.pump(const Duration(milliseconds: 100));
    expect(game.entities.recordOf(1)!.x, x1);

    // 3) 空格边沿触发（tapped）：score += 10 并写入 HUD。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.pump(const Duration(milliseconds: 50));
    expect(game.hud.value.value.score, 10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.pump();

    // 4) 焦点被其它控件抢走时点击画面可恢复键盘控制。
    final other = FocusNode();
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(height: 40, child: Focus(focusNode: other, child: const SizedBox.expand())),
            Expanded(child: DynamicFlameView(game: game)),
          ],
        ),
      ),
    );
    other.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(game.input.pressedKeys, isNot(contains('ArrowLeft')));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    await tester.tapAt(const Offset(400, 400));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(game.input.pressedKeys, contains('ArrowLeft'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    other.dispose();

    game.disposeForTest();
  });
}