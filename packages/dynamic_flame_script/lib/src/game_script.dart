import 'dart:async';

import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';

import 'flame.dart';

/// 场景脚本基类。被 `@PatchEntry` 标注的子类会被一比一翻译为同名 JS 类。
///
/// 它是普通 Dart 类：既可以作为原生场景在 Dart VM 里直接实例化运行，也可以由
/// 生成器翻译成 JS 模块后被热更新动态加载。类名、方法名与 JS 侧完全一致。
///
/// 生命周期与 Flame 的 `FlameGame` 保持一致（命名与参数语义相同）：
/// 1. [onLoad]：场景加载 / 初始化；[restored] 为 true 表示状态快照已回填；
/// 2. [onMount]：`onLoad` 完成后调用；
/// 3. [update]：每帧调用，[dt] 为距上一帧的**秒数**（与 Flame 相同）；
/// 4. [onRemove]：热更新切换成功或场景从游戏移除前调用；
/// 5. [onDispose]：场景最终释放时调用（在 `onRemove` 之后）。
///
/// 热更新时宿主会先取出旧脚本实例的全部可序列化字段作为状态快照，再创建新
/// 实例、回填快照（[restored] 由运行时维护，不进入快照）并调用 `onLoad()`；
/// 宿主侧实体保持不变，因此快照里保存的实体 id 在新脚本里继续有效。
class GameScript {
  World? _world;

  /// 由宿主直接注入当前游戏的 `World` 代理（`DynamicFlameGame` 的 world）。
  ///
  /// Dart 原生运行时 / 驱动在调用 `onLoad` 前调用；JS 侧不调用该方法，
  /// 由 JS runtime 调 `bindHost(gameHost)` 注入宿主对象集合，再经 HostInjected getter 取 world。
  void bindWorld(World world) {
    _world = world;
  }

  /// 当前游戏自己的 Flame `World` 代理。
  ///
  /// Dart 原生侧直接使用宿主通过 [bindWorld] 传入的 `DynamicFlameGame.world`；
  /// JS 侧由手写的 JS `GameScript` 基类从 `this.__host.world` 获取
  /// （`gameHost.world` 是走 `__df.flame.getter("Flame.world")` 的 HostInjected getter）。
  @HostInjected('Flame.world')
  World get world {
    final world = _world;
    if (world == null) {
      throw StateError(
        'GameScript.world 尚未注入：请通过 DynamicFlameGame / NativeSceneRunner 启动脚本',
      );
    }
    return world;
  }

  /// 当前场景是否由快照恢复而来。
  ///
  /// 由运行时在调用 [onLoad] 之前设置；字段本身不进入状态快照。
  bool restored = false;

  /// 场景加载回调。对应 `FlameGame.onLoad`。
  ///
  /// [restored] 为 true 时不要重复做首次初始化（避免重复创建组件、清零分数等）。
  /// v1 的 JS 翻译子集不支持 async/await，脚本应以同步写法覆盖本方法；
  /// Dart 原生场景可返回 `Future`，运行时也会等待其完成。
  FutureOr<void> onLoad() {}

  /// 场景挂载回调。对应 `FlameGame.onMount`，在 [onLoad] 完成后调用。
  void onMount() {}

  /// 帧回调。对应 `FlameGame.update`。[dt] 为距上一帧的秒数。
  void update(double dt) {}

  /// 场景移除前回调。对应 `FlameGame.onRemove`（热更新切换成功或游戏销毁时）。
  void onRemove() {}

  /// 场景最终释放回调。对应 `FlameGame.onDispose`（在 [onRemove] 之后调用）。
  void onDispose() {}
}
