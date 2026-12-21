import 'package:dynamic_flame_script/dynamic_flame_script.dart';

import 'host_bridge.dart';

/// 把 `dynamic_flame_script` 的宿主注入能力（Stage / Input / Hud / View）注册到桥。
///
/// 注册的就是同一份 Dart 方法 / 取值器：JS 侧的 `Stage.spawn(...)` 经
/// `_app_host_.invoke` → [HostBridge.dispatch] → `Function.apply` 调回
/// `Stage.spawn`，再落到已绑定的 [FlameNativeHost]（由 [DynamicFlameGame] 绑定
/// 到实体 / 输入 / HUD / 视口）。通道名与 API 源码里的 `@HostInjected('...')`
/// 注解一一对应；脚本里 `Input.axisX` 这类 getter 表现为无参取值。
void registerFlameCapabilityChannels(
  HostBridge bridge, {
  FlameNativeHost? nativeHost,
}) {
  if (nativeHost == null) {
    bridge.registerHostMethod('Stage.spawn', Stage.spawn);
    bridge.registerHostMethod('Stage.destroy', Stage.destroy);
    bridge.registerHostMethod('Stage.moveTo', Stage.moveTo);
    bridge.registerHostMethod('Stage.setRotation', Stage.setRotation);
    bridge.registerHostMethod('Stage.setScale', Stage.setScale);
    bridge.registerHostMethod('Stage.setAlpha', Stage.setAlpha);
    bridge.registerHostMethod('Stage.setSprite', Stage.setSprite);

    bridge.registerHostMethod('Input.axisX', () => Input.axisX);
    bridge.registerHostMethod('Input.axisY', () => Input.axisY);
    bridge.registerHostMethod('Input.pointerX', () => Input.pointerX);
    bridge.registerHostMethod('Input.pointerY', () => Input.pointerY);
    bridge.registerHostMethod('Input.pointerDown', () => Input.pointerDown);
    bridge.registerHostMethod('Input.isKeyDown', Input.isKeyDown);
    bridge.registerHostMethod('Input.isKeyTapped', Input.isKeyTapped);

    bridge.registerHostMethod('Hud.setScore', Hud.setScore);
    bridge.registerHostMethod('Hud.setGameOver', Hud.setGameOver);
    bridge.registerHostMethod('Hud.setMessage', Hud.setMessage);

    bridge.registerHostMethod('View.width', () => View.width);
    bridge.registerHostMethod('View.height', () => View.height);
    return;
  }
  final host = nativeHost;
  bridge.registerHostMethod('Stage.spawn', ({
    required String sprite,
    num x = 0,
    num y = 0,
    num rotation = 0,
    num scale = 1,
    num alpha = 1,
    int layer = 0,
  }) =>
      host.spawn(
        sprite: sprite,
        x: x,
        y: y,
        rotation: rotation,
        scale: scale,
        alpha: alpha,
        layer: layer,
      ));
  bridge.registerHostMethod('Stage.destroy', host.destroy);
  bridge.registerHostMethod('Stage.moveTo', host.moveTo);
  bridge.registerHostMethod('Stage.setRotation', host.setRotation);
  bridge.registerHostMethod('Stage.setScale', host.setScale);
  bridge.registerHostMethod('Stage.setAlpha', host.setAlpha);
  bridge.registerHostMethod('Stage.setSprite', host.setSprite);

  bridge.registerHostMethod('Input.axisX', () => host.axisX);
  bridge.registerHostMethod('Input.axisY', () => host.axisY);
  bridge.registerHostMethod('Input.pointerX', () => host.pointerX);
  bridge.registerHostMethod('Input.pointerY', () => host.pointerY);
  bridge.registerHostMethod('Input.pointerDown', () => host.pointerDown);
  bridge.registerHostMethod('Input.isKeyDown', host.isKeyDown);
  bridge.registerHostMethod('Input.isKeyTapped', host.isKeyTapped);

  bridge.registerHostMethod('Hud.setScore', host.setScore);
  bridge.registerHostMethod('Hud.setGameOver', host.setGameOver);
  bridge.registerHostMethod('Hud.setMessage', host.setMessage);

  bridge.registerHostMethod('View.width', () => host.viewWidth);
  bridge.registerHostMethod('View.height', () => host.viewHeight);
}
/// 把 Flame 对象代理通道（`Flame.create/call/get/set/world`）注册到桥。
///
/// JS 侧生成的代理类（`__df.FlameProxy` 子类）只发这 5 个通道；宿主的
/// [FlameProxyRegistry] 把句柄还原成真实 Flame 实例并调用同名方法/属性，
/// Dart 原生代理类（`World` / `PositionComponent` 等）走的是同一套宿主接口。
void registerFlameProxyChannels(
  HostBridge bridge, {
  FlameNativeHost? nativeHost,
}) {
  final host = nativeHost ?? FlameNative.host;
  bridge.registerHostMethod('Flame.create', (
    {required String type, required Object? args}) {
    return host.flameCreate(type, args);
  });
  bridge.registerHostMethod('Flame.call', (
    {required num h, required String m, required Object? a}) {
    return host.flameCall(h.toInt(), m, a);
  });
  bridge.registerHostMethod('Flame.get', ({required num h, required String p}) {
    return host.flameGet(h.toInt(), p);
  });
  bridge.registerHostMethod('Flame.set', (
    {required num h, required String p, required Object? v}) {
    host.flameSet(h.toInt(), p, v);
    return null;
  });
  // 返回本桥绑定的宿主（即当前 DynamicFlameGame）的真实 world。
  bridge.registerHostMethod('Flame.world', () {
    return <String, Object?>{
      r'$ref': 'World',
      'h': host.flameWorldHandle,
    };
  });
  // 相机与游戏逻辑视口尺寸（GameScene.camera / GameScene.size）。
  bridge.registerHostMethod('Flame.camera', () {
    return <String, Object?>{
      r'$ref': 'CameraComponent',
      'h': host.flameCameraHandle,
    };
  });
  bridge.registerHostMethod('Flame.size', () {
    return <String, Object?>{
      r'$ref': 'Vector2',
      'h': host.flameSizeHandle,
    };
  });

  // GameScene 继承自 FlameGame 的根组件能力：add/addAll/remove/removeAll/children。
  bridge.registerHostMethod('Game.add', (Object? component) {
    host.flameCall(host.flameGameHandle, 'add', [component]);
  });
  bridge.registerHostMethod('Game.addAll', (Object? components) {
    host.flameCall(host.flameGameHandle, 'addAll', [components]);
  });
  bridge.registerHostMethod('Game.remove', (Object? component) {
    host.flameCall(host.flameGameHandle, 'remove', [component]);
  });
  bridge.registerHostMethod('Game.removeAll', (Object? components) {
    host.flameCall(host.flameGameHandle, 'removeAll', [components]);
  });
  bridge.registerHostMethod('Game.children', () {
    return host.flameGet(host.flameGameHandle, 'children');
  });
}
