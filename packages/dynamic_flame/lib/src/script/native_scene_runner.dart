import 'package:dynamic_flame_script/dynamic_flame_script.dart';
import 'package:dynamic_flame_script/flame.dart'
    show cameraFromHandle, vector2FromHandle, worldFromHandle;

import '../game/dynamic_flame_game.dart';

/// 原生场景驱动：在 Dart VM 里直接运行一个 [GameScene] 子类。
///
/// 与 JS 热更脚本共用同一套宿主绑定（[FlameNative.host] 由 [DynamicFlameGame]
/// 绑定）——同一个脚本类既可以这样原生运行，也可以被生成器按一比一原则翻译成
/// 同名 JS 类后由 [DynamicFlameGame] 动态加载热更，行为一致。
///
/// 宿主帧循环里由调用方驱动：每帧先 `game.update(dt)`（渲染/实体更新），再
/// [tick]（脚本逻辑）；或只用 [tick] 推进逻辑。生命周期命名与 `FlameGame` 一致：
/// `onLoad / onMount / update / onRemove / onDispose`。
class NativeSceneRunner {
  NativeSceneRunner(this.game, this.scene);

  final DynamicFlameGame game;
  final GameScene scene;

  bool _started = false;
  bool get isRunning => _started;

  /// 启动场景：设置 [GameScene.restored]，依次调用 `onLoad()`（等待完成）与 `onMount()`。
  Future<void> start({bool restored = false}) async {
    if (_started) {
      throw StateError('原生场景已启动，不能重复 start');
    }
    _started = true;
    scene.bindGame(
      world: worldFromHandle(game.flameRegistry.worldHandle),
      camera: cameraFromHandle(game.flameRegistry.cameraHandle),
      size: vector2FromHandle(game.flameRegistry.sizeHandle),
    );
    scene.restored = restored;
    await scene.onLoad();
    scene.onMount();
  }

  /// 驱动一帧脚本逻辑；[dt] 为秒（与 Flame `update(double dt)` 一致）。
  /// 帧末清空本帧 tapped（与 JS 会话的宿主驱动一致）。
  void tick(double dt) {
    if (!_started) return;
    scene.update(dt);
    game.input.endFrame();
  }

  /// 停止场景：依次回调 `onRemove()` / `onDispose()`。
  void stop() {
    if (!_started) return;
    _started = false;
    scene.onRemove();
    scene.onDispose();
  }
}