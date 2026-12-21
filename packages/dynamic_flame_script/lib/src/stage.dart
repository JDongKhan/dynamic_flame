import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';

import 'native_host.dart';

/// 舞台：实体的创建、销毁与声明式属性修改。
///
/// 同一份 Dart 源码有两种用法：
/// - **原生能力**：Dart 侧直接调用静态方法，落到 [FlameNativeHost]（宿主启动时绑定），
///   立即操作宿主的实体；
/// - **脚本 API**：脚本引用它时，生成器把它一比一翻译成同名 JS 类 `Stage`，
///   `@HostInjected` 成员的函数体替换为 `_app_host_.invoke(通道, 载荷)`，调用点
///   与 Dart 写法完全一致（如 `Stage.spawn(sprite: 'player', x: 10)`）。
///
/// 返回的实体 id 在热更新切换后保持不变；坐标与旋转原点为实体中心。
class Stage {
  /// 创建一个精灵实体并返回实体 id（未知精灵键会被宿主上报错误并返回 0）。
  ///
  /// [sprite] 是宿主主题里注册的精灵键。
  @HostInjected('Stage.spawn')
  static int spawn({
    required String sprite,
    num x = 0,
    num y = 0,
    num rotation = 0,
    num scale = 1,
    num alpha = 1,
    int layer = 0,
  }) =>
      FlameNative.host.spawn(
        sprite: sprite,
        x: x,
        y: y,
        rotation: rotation,
        scale: scale,
        alpha: alpha,
        layer: layer,
      );

  /// 销毁实体。
  @HostInjected('Stage.destroy')
  static void destroy(int id) => FlameNative.host.destroy(id);

  /// 移动实体到 ([x], [y])。
  @HostInjected('Stage.moveTo')
  static void moveTo(int id, num x, num y) =>
      FlameNative.host.moveTo(id, x, y);

  /// 设置实体旋转（弧度）。
  @HostInjected('Stage.setRotation')
  static void setRotation(int id, num rotation) =>
      FlameNative.host.setRotation(id, rotation);

  /// 设置实体缩放（等比）。
  @HostInjected('Stage.setScale')
  static void setScale(int id, num scale) =>
      FlameNative.host.setScale(id, scale);

  /// 设置实体不透明度 0..1。
  @HostInjected('Stage.setAlpha')
  static void setAlpha(int id, num alpha) =>
      FlameNative.host.setAlpha(id, alpha);

  /// 切换实体使用的精灵键。
  @HostInjected('Stage.setSprite')
  static void setSprite(int id, String sprite) =>
      FlameNative.host.setSprite(id, sprite);
}