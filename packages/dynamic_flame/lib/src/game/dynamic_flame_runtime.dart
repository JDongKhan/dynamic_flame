import 'package:flame/components.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart';

import '../capabilities/entity/entity_store.dart';
import '../capabilities/hud/hud_state.dart';
import '../capabilities/input/input_state.dart';
import '../flame/flame_proxy_registry.dart';
import '../handle/handle_registry.dart';
import '../script/host_bridge.dart';

/// [DynamicFlameGame] 暴露给运行时的宿主能力（共享的 Flame 世界与脚本基础能力）。
///
/// 运行时只通过这个接口访问宿主，不依赖 [DynamicFlameGame] 的具体实现；
/// 不同运行模式（JS 补丁热更 / Dart 原生场景 / 未来 Lua）各自基于它实现生命周期。
abstract interface class DynamicFlameGameHost {
  World get world;
  CameraComponent get camera;
  double get logicalWidth;
  double get logicalHeight;
  bool get hasLayout;

  HostBridge get bridge;
  FlameProxyRegistry get flameRegistry;

  /// 通用跨端 HandleObject 注册表（Flame 对象是其中的 `flame` kind）。
  HandleRegistry get handleRegistry;
  InputState get input;
  HudState get hud;
  EntityStore get entities;
  FlameNativeHost get nativeHost;

  /// 屏幕（组件本地）坐标 → 世界坐标。
  (double, double) screenToWorld(double localX, double localY);

  /// 上报运行期错误（写入 `RuntimeStatus.lastError` 并打印日志）。
  void reportError(String message);

  /// 上报运行时自述的状态摘要（展示在 `RuntimeStatus.summary` / 状态条）。
  /// 具体展示什么由运行时实现决定，宿主与抽象层不感知补丁等概念。
  void updateStatus(String summary);
}

/// 游戏逻辑运行时的抽象生命周期。
///
/// [DynamicFlameGame] 只作为 Flame 外壳：持有 World / Camera / 输入 / HUD /
/// 组件代理与宿主通道，并把 Flame 的生命周期（attach / onLoad / update /
/// onRemove / onDispose）原样转交给注入的 [DynamicFlameRuntime]。
///
/// 具体实现：
/// - JS 补丁热更：`ScriptPatchRuntime`（补丁拉取、JS 引擎、会话、热切换、轮询）；
/// - Dart 原生实现：`NativeSceneRuntime`（直接驱动 `GameScene`）；
/// - 未来 Lua 等后端只需新增一个该类的子类，宿主 `DynamicFlameGame` 不变。
abstract class DynamicFlameRuntime {
  DynamicFlameGameHost? _host;

  /// 已绑定的宿主；构造阶段尚未 [attach] 时访问会抛 [StateError]。
  DynamicFlameGameHost get host {
    final value = _host;
    if (value == null) {
      throw StateError('DynamicFlameRuntime 尚未绑定 DynamicFlameGame');
    }
    return value;
  }

  /// 由 [DynamicFlameGame] 构造时调用一次，随后触发 [onAttach]。
  void attach(DynamicFlameGameHost host) {
    if (_host != null) {
      throw StateError('DynamicFlameRuntime 已绑定宿主，不能重复 attach');
    }
    _host = host;
    onAttach();
  }

  /// 宿主实例就绪（共享状态、通道、代理注册表均已创建），运行时在此创建
  /// 自己的引擎等资源。
  void onAttach() {}

  /// 对应 Flame `onLoad`：启动首次场景 / 加载首个补丁。
  Future<void> onLoad();

  /// 对应 Flame 每帧更新：驱动脚本/场景 tick；宿主随后执行 `super.update(dt)`。
  void update(double dt);

  /// 对应 Flame `onRemove`。
  void onRemove() {}

  /// 对应 Flame `onDispose`：释放运行时资源（必须幂等）。
  void onDispose() {}
}
