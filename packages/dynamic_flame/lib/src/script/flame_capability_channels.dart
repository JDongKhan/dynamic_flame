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
/// 把通用跨端 HandleObject 通道（`Handle.create/call/get/set`）与 `Game.*` 根组件操作通道注册到桥。
///
/// JS 侧所有 `__df.HandleObject` 子类（内置的 `__df.FlameProxy` 以及未来其它对象）
/// 只发这 4 个通用对象通道；宿主 `HandleRegistry` 按 `kind` 分派到对应处理器
/// （Flame 对象为 `flame` kind），把句柄还原成真实对象并执行同名方法/属性。
void registerHandleChannels(
  HostBridge bridge, {
  FlameNativeHost? nativeHost,
}) {
  final host = nativeHost ?? FlameNative.host;
  bridge.registerHostMethod('Handle.create', ({
    required String kind,
    required String type,
    Object? args,
  }) {
    return host.handleCreate(kind, type, args);
  });
  bridge.registerHostMethod('Handle.call', ({
    required num h,
    required String m,
    Object? a,
  }) {
    return host.handleCall(h.toInt(), m, a);
  });
  bridge.registerHostMethod('Handle.get', ({required num h, required String p}) {
    return host.handleGet(h.toInt(), p);
  });
  bridge.registerHostMethod('Handle.set', ({
    required num h,
    required String p,
    Object? v,
  }) {
    host.handleSet(h.toInt(), p, v);
    return null;
  });
  // GameScene 的根组件操作通道：add/addAll/remove/removeAll/children 由 JS 版
  // GameScene 方法/取值器直接经唯一宿主出口调用；world/camera/size 在激活时由宿主注入。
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
