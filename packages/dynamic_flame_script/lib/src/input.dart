import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';

import 'native_host.dart';

/// 输入快照（只读，宿主每帧采集）。
///
/// 与 [Stage] 一样是「原生能力 + 脚本 API」双用类：Dart 侧直接读取时返回宿主
/// 当前输入状态，翻译成 JS 后统一经 `_app_host_.invoke` 同步读取宿主。
class Input {
  /// 主轴输入 -1..1：方向键 / WASD 合成的水平轴（对向同时按住抵消为 0）。
  @HostInjected('Input.axisX')
  static double get axisX => FlameNative.host.axisX;

  /// 主轴输入 -1..1：方向键 / WASD 合成的垂直轴。
  @HostInjected('Input.axisY')
  static double get axisY => FlameNative.host.axisY;

  /// 指针在世界坐标（= 逻辑视口坐标）下的 X。
  @HostInjected('Input.pointerX')
  static double get pointerX => FlameNative.host.pointerX;

  /// 指针在世界坐标（= 逻辑视口坐标）下的 Y。
  @HostInjected('Input.pointerY')
  static double get pointerY => FlameNative.host.pointerY;

  /// 指针当前是否按下。
  @HostInjected('Input.pointerDown')
  static bool get pointerDown => FlameNative.host.pointerDown;

  /// 某个键当前是否按住（键名用 Flutter 逻辑键名，如 `'Space'`、`'KeyA'`）。
  @HostInjected('Input.isKeyDown')
  static bool isKeyDown(String key) => FlameNative.host.isKeyDown(key);

  /// 某个键是否在本帧刚刚按下（边沿触发，仅本帧有效）。
  @HostInjected('Input.isKeyTapped')
  static bool isKeyTapped(String key) => FlameNative.host.isKeyTapped(key);
}