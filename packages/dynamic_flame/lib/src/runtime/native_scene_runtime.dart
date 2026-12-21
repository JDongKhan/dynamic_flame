import 'package:dynamic_flame_script/dynamic_flame_script.dart';
import 'package:dynamic_flame_script/flame.dart'
    show cameraFromHandle, vector2FromHandle, worldFromHandle;

import '../game/dynamic_flame_runtime.dart';

/// Dart 原生场景运行时：直接驱动一个 [GameScene] 子类。
///
/// 与 JS 补丁运行时共用同一套宿主能力（[DynamicFlameGameHost] → `FlameNative`），
/// 同一个 `GameScene` 类既可以在 Dart 原生侧这样运行，也可以被生成器一比一
/// 翻译成 JS 后交给 [ScriptPatchRuntime] 动态加载。
class NativeSceneRuntime extends DynamicFlameRuntime {
  NativeSceneRuntime(this.scene);

  final GameScene scene;

  bool _started = false;
  bool _disposed = false;

  bool get isRunning => _started;

  void _publishStatus() {
    host.updateStatus('Dart 原生脚本 · ${_started ? '运行中' : '未启动'}');
  }

  @override
  void onAttach() => _publishStatus();

  @override
  Future<void> onLoad() async {
    if (_started || _disposed) return;
    try {
      // 把 DynamicFlameGame 的 world 直接交给原生 GameScene。
      scene.bindGame(
        world: worldFromHandle(host.flameRegistry.worldHandle),
        camera: cameraFromHandle(host.flameRegistry.cameraHandle),
        size: vector2FromHandle(host.flameRegistry.sizeHandle),
      );
      scene.restored = false;
      await scene.onLoad();
      scene.onMount();
      _started = true;
      _publishStatus();
    } catch (e, st) {
      host.reportError('Dart 场景 onLoad 失败: $e\n$st');
    }
  }

  @override
  void update(double dt) {
    if (!_started || _disposed) return;
    try {
      scene.update(dt);
    } catch (e, st) {
      host.reportError('Dart 场景 update 异常: $e\n$st');
    }
    // 脚本 tick 结束后消费本帧 tapped（边沿触发只在本帧有效）。
    host.input.endFrame();
  }

  @override
  void onRemove() => _stop();

  @override
  void onDispose() => _stop();

  void _stop() {
    if (_disposed) return;
    _disposed = true;
    if (!_started) return;
    _started = false;
    try {
      scene.onRemove();
    } catch (e) {
      host.reportError('Dart 场景 onRemove 异常: $e');
    }
    try {
      scene.onDispose();
    } catch (e) {
      host.reportError('Dart 场景 onDispose 异常: $e');
    }
  }
}
