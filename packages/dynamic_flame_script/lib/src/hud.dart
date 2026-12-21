import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';

import 'native_host.dart';

/// 宿主渲染的 HUD（屏幕空间，不受相机变换影响）。
///
/// 「原生能力 + 脚本 API」双用类：Dart 侧直接调用时修改宿主 HUD，翻译成 JS 后
/// 经 `_app_host_.invoke` 同步调用宿主。
class Hud {
  /// 设置分数文本（由宿主 HUD 展示）。
  @HostInjected('Hud.setScore')
  static void setScore(int score) => FlameNative.host.setScore(score);

  /// 设置游戏结束状态；为 true 时宿主展示“游戏结束”遮罩。
  @HostInjected('Hud.setGameOver')
  static void setGameOver(bool over) => FlameNative.host.setGameOver(over);

  /// 设置一行提示文本（空字符串隐藏）。
  @HostInjected('Hud.setMessage')
  static void setMessage(String text) => FlameNative.host.setMessage(text);
}