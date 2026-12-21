/// dynamic_flame_script —— 可热更场景脚本的 Dart API（原生与脚本双用）。
///
/// 游戏玩法逻辑用普通 Dart 编写（只依赖本包），构建期由
/// dynamic_flame_generator 按一比一原则翻译为同名 JS 类：
/// - 生成的脚本模块在 JS 引擎里热更新执行；
/// - 同一份类源码在 Dart 侧也能直接实例化、直接调用（原生能力），
///   宿主能力经 [FlameNativeHost] 绑定实现。
library;

export 'src/handle.dart';
export 'src/hud.dart';
export 'src/input.dart';
export 'src/native_host.dart';
export 'src/game_scene.dart';
export 'src/runtime_js.dart' show runtimeSupportJs;
export 'src/stage.dart';
export 'src/view.dart';