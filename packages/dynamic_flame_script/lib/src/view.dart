import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';

import 'native_host.dart';

/// 逻辑视口尺寸（世界坐标，固定分辨率）。
///
/// 「原生能力 + 脚本 API」双用类：Dart 侧直接读取时返回宿主逻辑视口尺寸，
/// 翻译成 JS 后经 `_app_host_.invoke` 同步读取宿主。
class View {
  @HostInjected('View.width')
  static double get width => FlameNative.host.viewWidth;

  @HostInjected('View.height')
  static double get height => FlameNative.host.viewHeight;
}