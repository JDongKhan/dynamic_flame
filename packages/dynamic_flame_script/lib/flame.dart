/// Flame 命令式对象代理 API（与 `package:flame` 同名的 `World` / `Component` /
/// `PositionComponent` / `SvgComponent` 以及顶层 `world`）。
///
/// 单独作为 `flame.dart` 库导出，避免与真实的 `package:flame` 导入产生同名冲突；
/// 脚本文件里按需 `import 'package:dynamic_flame_script/flame.dart';`。
library;

export 'src/flame.dart';