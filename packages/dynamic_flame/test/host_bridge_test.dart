import 'package:dynamic_flame/dynamic_flame.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HostBridge', () {
    test('registerHostMethod + dispatch 按载荷形态用 Function.apply 还原调用语义', () {
      final bridge = HostBridge();
      final errors = <String>[];
      bridge.addErrorSink(errors.add);

      bridge.registerHostMethod('Probe.pos', (int id, num x, [num y = 7]) => '$id/${x.toDouble()}/$y');
      bridge.registerHostMethod(
        'Probe.named',
        ({required String sprite, num x = 0, int layer = 1}) => '$sprite:$x:$layer',
      );
      bridge.registerHostMethod('Probe.mixed', (String a, num b, {num c = 3}) => '$a/$b/$c');

      expect(bridge.hasHostMethod('Probe.pos'), isTrue);
      expect(bridge.registeredChannels,
          containsAll(['Probe.pos', 'Probe.named', 'Probe.mixed']));

      // 纯位置：数组，缺省的可选位置实参走 Dart 默认值
      expect(bridge.dispatch('Probe.pos', [5, 1.5]), '5/1.5/7');
      expect(bridge.dispatch('Probe.pos', [5, 2, 9]), '5/2.0/9');

      // 纯具名：对象，未传的具名形参走 Dart 默认值
      expect(bridge.dispatch('Probe.named', {'sprite': 'player', 'x': 10}), 'player:10:1');
      expect(bridge.dispatch('Probe.named', {'sprite': 'e', 'layer': 4}), 'e:0:4');

      // 混合：对象 + "@args" 装位置实参
      expect(bridge.dispatch('Probe.mixed', {'@args': ['hi', 2], 'c': 5}), 'hi/2/5');
      expect(bridge.dispatch('Probe.mixed', {'@args': ['hi', 2]}), 'hi/2/3');

      expect(errors, isEmpty);
    });

    test('重复注册抛错；未注册通道 / 实参不匹配 / 实现异常一律上报', () {
      final bridge = HostBridge();
      final errors = <String>[];
      bridge.addErrorSink(errors.add);
      bridge.registerHostMethod('Probe.echo', (String s) => s);
      expect(() => bridge.registerHostMethod('Probe.echo', (String s) => s), throwsStateError);

      // 未注册
      expect(bridge.dispatch('No.such', [1]), isNull);
      expect(errors.last, contains('未知宿主通道: No.such'));

      // 类型不匹配（Dart 方法要求 String，收到 int）
      expect(bridge.dispatch('Probe.echo', [1]), isNull);
      expect(errors.last, contains('宿主方法 Probe.echo 执行失败'));

      // 载荷形态非法
      expect(bridge.dispatch('Probe.echo', 42), isNull);
      expect(errors.last, contains('数组或对象'));

      expect(bridge.dispatch('Probe.echo', ['ok']), 'ok');
    });
  });

  group('FlameNative（脚本 API 的原生能力身份）', () {
    test('Stage / Input / Hud / View 直接调用即操作已绑定的宿主', () {
      final rig = TestRig();
      addTearDown(rig.dispose);

      final id = Stage.spawn(sprite: 'player', x: 12, y: 34, layer: 2);
      expect(id, 1);
      expect(rig.store.entityCount, 1);
      expect(rig.store.recordOf(id)!.sprite, 'player');
      expect(rig.store.recordOf(id)!.x, 12.0);
      expect(rig.store.recordOf(id)!.y, 34.0);
      expect(rig.store.recordOf(id)!.layer, 2);

      Stage.moveTo(id, 50, 60);
      Stage.setRotation(id, 0.5);
      Stage.setScale(id, 2);
      Stage.setAlpha(id, 0.25);
      Stage.setSprite(id, 'player');
      final rec = rig.store.recordOf(id)!;
      expect(rec.x, 50.0);
      expect(rec.y, 60.0);
      expect(rec.rotation, 0.5);
      expect(rec.scale, 2.0);
      expect(rec.alpha, 0.25);

      Hud.setScore(42);
      Hud.setGameOver(true);
      Hud.setMessage('原生 HUD');
      expect(rig.hud.value.value.score, 42);
      expect(rig.hud.value.value.gameOver, isTrue);
      expect(rig.hud.value.value.message, '原生 HUD');

      rig.input.handleKeyEvent(const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.arrowDown,
        logicalKey: LogicalKeyboardKey.arrowDown,
        timeStamp: Duration.zero,
      ));
      expect(Input.axisY, 1.0);
      expect(Input.isKeyDown('ArrowDown'), isTrue);
      expect(Input.isKeyTapped('ArrowDown'), isTrue);

      rig.input.handlePointerDown(5, 6);
      expect(Input.pointerX, 10.0); // TestNativeHost: local * 2
      expect(Input.pointerY, 12.0);
      expect(Input.pointerDown, isTrue);

      expect(View.width, 480);
      expect(View.height, 800);

      Stage.destroy(id);
      expect(rig.store.entityCount, 0);
      // 原生直接调用不经过桥，宿主异常按 Dart 语义抛出
      expect(() => Stage.destroy(99), throwsStateError);
    });

    test('未绑定宿主时调用脚本 API 直接报错（不静默）', () {
      final rig = TestRig();
      rig.dispose();
      expect(FlameNative.isBound, isFalse);
      expect(() => View.width, throwsA(isA<StateError>()));
    });

    test('同一份 Dart 类既原生可调，也被生成器翻译成同名 JS 类（见 translator 测试）', () {
      // 本测试只校验原生侧：Stage.spawn 的具名参数（含默认值）与 JS 侧约定一致。
      final rig = TestRig();
      addTearDown(rig.dispose);
      final id = Stage.spawn(sprite: 'player');
      final rec = rig.store.recordOf(id)!;
      expect(rec.x, 0.0);
      expect(rec.y, 0.0);
      expect(rec.rotation, 0.0);
      expect(rec.scale, 1.0);
      expect(rec.alpha, 1.0);
      expect(rec.layer, 0);
    });
  });
}