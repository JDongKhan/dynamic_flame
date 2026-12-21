import 'package:dynamic_flame_script/dynamic_flame_script.dart';
import 'package:flame/components.dart';
import 'package:flame/game.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../capabilities/entity/entity_store.dart';
import '../capabilities/entity/sprite_style.dart';
import '../capabilities/hud/hud_state.dart';
import '../capabilities/input/input_state.dart';
import '../flame/flame_proxy_registry.dart';
import '../handle/handle_registry.dart';
import '../script/flame_capability_channels.dart';
import '../script/host_bridge.dart';
import 'dynamic_flame_runtime.dart';

/// 运行时状态（运行时自述的摘要 / 最近错误），供 UI 展示与测试断言。
@immutable
class RuntimeStatus {
  final String summary;
  final String? lastError;

  const RuntimeStatus({
    this.summary = '',
    this.lastError,
  });
}

/// 基于 Flame 的游戏宿主外壳。
///
/// [DynamicFlameGame] 只负责长期稳定的 Flame 宿主能力：World / 相机 / 实体渲染 /
/// HUD / 输入采集 / 宿主通道 / Flame 对象代理注册表，并把 Flame 生命周期
/// （attach / onLoad / update / onRemove / onDispose）转交给注入的
/// [DynamicFlameRuntime]。
///
/// 具体运行模式由运行时实现：
/// - JS 热更补丁：`ScriptPatchRuntime(patchManager: ..., scriptId: ...)`；
/// - Dart 原生场景：`NativeSceneRuntime(MyScene())`；
/// - 未来 Lua 等后端：新增 [DynamicFlameRuntime] 子类即可，宿主不用改。
class DynamicFlameGame extends FlameGame implements DynamicFlameGameHost {
  /// 游戏逻辑运行时（生命周期与逻辑执行全部委托给它）。
  final DynamicFlameRuntime runtime;

  final double logicalWidth;
  final double logicalHeight;

  /// 旧 `Stage.spawn(sprite: ...)` 兼容层使用的精灵键表；新玩法直接操作 Flame 组件时不需要。
  final Map<String, SpriteStyle> spriteTheme;

  /// Flame 对象代理映射表（句柄 ↔ 真实 Flame 实例），由本游戏持有并共享给运行时。
  late final FlameProxyRegistry flameRegistry;

  @override
  HandleRegistry get handleRegistry => flameRegistry;

  /// JS → 宿主唯一出口 `_app_host_.invoke` 的落点（通道 → Dart 方法）。
  final HostBridge bridge = HostBridge();

  /// 输入采集器（由 UI 层喂事件）。
  final InputState input = InputState();

  /// HUD 状态（脚本通过 `Hud.*` 修改）。
  final HudState hud = HudState();

  /// 运行时状态（运行时摘要 / 最近错误），由运行时上报、宿主统一展示。
  final ValueNotifier<RuntimeStatus> status;

  late final EntityStore entities;

  late final _GameNativeHost _nativeHost;

  String _statusSummary = '';
  String? _lastError;
  bool _resourcesDisposed = false;

  /// [hostMethods]：业务侧额外注入的宿主方法（通道 → Dart 函数），
  /// 与脚本里 `@HostInjected` 顶层函数/静态方法的通道对应；在框架能力通道
  /// 之后注册，重复通道会直接抛错。
  ///
  /// [runtime] 必填：JS 热更、Dart 原生或其它后端都通过 [DynamicFlameRuntime]
  /// 子类注入，宿主本身不再区分运行模式。
  DynamicFlameGame({
    required DynamicFlameRuntime runtime,
    this.spriteTheme = const {},
    this.logicalWidth = 480,
    this.logicalHeight = 800,
    Map<String, Function> hostMethods = const {},
  })  : runtime = runtime,
        status = ValueNotifier(const RuntimeStatus()),
        super(
          world: World(),
          camera: CameraComponent.withFixedResolution(
            width: logicalWidth,
            height: logicalHeight,
          ),
        ) {
    // 让世界坐标 (0,0) 对齐逻辑视口左上角：逻辑坐标范围 = [0,logicalWidth] × [0,logicalHeight]。
    camera.viewfinder.position = Vector2(logicalWidth / 2, logicalHeight / 2);
    bridge.addErrorSink(reportError);
    flameRegistry = FlameProxyRegistry(
      world: world,
      camera: camera,
      game: this,
      size: size,
      onError: reportError,
    );
    entities = EntityStore(world: world, theme: spriteTheme, onError: reportError);
    // 绑定原生能力宿主：Dart 侧直接调用 Stage.* / Input.* / Hud.* / View.*
    // 以及 Flame 代理类时落到这里；JS 脚本则经通道调回同名 Dart 方法后同样落到这里。
    _nativeHost = _GameNativeHost(this);
    FlameNative.bind(_nativeHost);
    // 通道闭包绑定本游戏宿主，JS 引擎与其它同时存活的 DynamicFlameGame 互不串绑。
    registerFlameCapabilityChannels(bridge, nativeHost: _nativeHost);
    registerHandleChannels(bridge, nativeHost: _nativeHost);
    hostMethods.forEach(bridge.registerHostMethod);
    world.add(_BackdropComponent(logicalWidth, logicalHeight));
    // 宿主共享状态就绪后再绑定运行时，运行时可在 onAttach 里创建自己的引擎等资源。
    runtime.attach(this);
  }

  /// 原生能力宿主（[FlameNativeHost] 实现），把脚本 API 落到本游戏的状态。
  FlameNativeHost get nativeHost => _nativeHost;

  /// 屏幕（组件本地）坐标 → 世界坐标（用于指针输入快照）。
  @override
  (double, double) screenToWorld(double localX, double localY) {
    if (!hasLayout) return (localX, localY);
    final p = camera.globalToLocal(Vector2(localX, localY));
    return (p.x, p.y);
  }

  @override
  Future<void> onLoad() async {
    await super.onLoad();
    await runtime.onLoad();
  }

  @override
  void update(double dt) {
    runtime.update(dt);
    super.update(dt);
  }

  /// 上报运行期错误（写入 `RuntimeStatus.lastError` 并打印日志）。
  @override
  void reportError(String message) {
    _lastError = message;
    debugPrint('[dynamic_flame] $message');
    _updateStatus();
  }

  /// 运行时状态摘要变化后刷新 [status]（由运行时调用）。
  @override
  void updateStatus(String summary) {
    _statusSummary = summary;
    _updateStatus();
  }

  void _updateStatus() {
    if (_resourcesDisposed) return;
    status.value = RuntimeStatus(
      summary: _statusSummary,
      lastError: _lastError,
    );
  }

  @override
  void onRemove() {
    super.onRemove();
    runtime.onRemove();
    _releaseResources();
  }

  /// GameWidget 从组件树卸载时会调用 [onDispose]（根游戏不一定会走 [onRemove]）。
  /// 在这里同样释放运行时资源 / FlameNative 绑定，保证切换场景后可以重新创建游戏。
  @override
  void onDispose() {
    _releaseResources();
    super.onDispose();
  }

  /// 释放运行时与宿主共享资源（幂等；测试里可手动调用）。
  void _releaseResources() {
    if (_resourcesDisposed) return;
    _resourcesDisposed = true;
    runtime.onDispose();
    FlameNative.unbind(_nativeHost);
    input.reset();
    entities.disposeAll();
    hud.dispose();
    status.dispose();
  }

  @visibleForTesting
  void disposeForTest() => _releaseResources();
}

/// 把 `dynamic_flame_script` 的原生能力接口落到本游戏（实体 / 输入 / HUD / 视口）。
///
/// 由 [DynamicFlameGame] 构造时通过 `FlameNative.bind` 绑定；解绑时调用
/// `FlameNative.unbind`，不会误清随后创建的新游戏绑定。
class _GameNativeHost implements FlameNativeHost {
  _GameNativeHost(this.game);

  final DynamicFlameGame game;

  EntityStore get _entities => game.entities;

  // ---- Stage ----
  @override
  int spawn({
    required String sprite,
    num x = 0,
    num y = 0,
    num rotation = 0,
    num scale = 1,
    num alpha = 1,
    int layer = 0,
  }) =>
      _entities.spawn(
        sprite: sprite,
        x: x.toDouble(),
        y: y.toDouble(),
        rotation: rotation.toDouble(),
        scale: scale.toDouble(),
        alpha: alpha.toDouble(),
        layer: layer,
      );

  @override
  void destroy(int id) => _entities.destroy(id);

  @override
  void moveTo(int id, num x, num y) =>
      _entities.moveTo(id, x.toDouble(), y.toDouble());

  @override
  void setRotation(int id, num rotation) =>
      _entities.setRotation(id, rotation.toDouble());

  @override
  void setScale(int id, num scale) =>
      _entities.setScale(id, scale.toDouble());

  @override
  void setAlpha(int id, num alpha) =>
      _entities.setAlpha(id, alpha.toDouble());

  @override
  void setSprite(int id, String sprite) => _entities.setSprite(id, sprite);

  // ---- Input ----
  @override
  double get axisX => game.input.axisX;

  @override
  double get axisY => game.input.axisY;

  @override
  double get pointerX => game
      .screenToWorld(game.input.pointerLocalX, game.input.pointerLocalY)
      .$1;

  @override
  double get pointerY => game
      .screenToWorld(game.input.pointerLocalX, game.input.pointerLocalY)
      .$2;

  @override
  bool get pointerDown => game.input.pointerDown;

  @override
  bool isKeyDown(String key) => game.input.isKeyDown(key);

  @override
  bool isKeyTapped(String key) => game.input.isKeyTapped(key);

  // ---- Hud ----
  @override
  void setScore(int score) => game.hud.setScore(score);

  @override
  void setGameOver(bool over) => game.hud.setGameOver(over);

  @override
  void setMessage(String text) => game.hud.setMessage(text);

  // ---- View ----
  @override
  double get viewWidth => game.logicalWidth;

  @override
  double get viewHeight => game.logicalHeight;

  // ---- Flame 对象代理 ----
  @override
  int get flameWorldHandle => game.flameRegistry.worldHandle;

  @override
  int get flameGameHandle => game.flameRegistry.gameHandle;

  @override
  int get flameCameraHandle => game.flameRegistry.cameraHandle;

  @override
  int get flameSizeHandle => game.flameRegistry.sizeHandle;

  @override
  int handleCreate(String kind, String type, Object? args) =>
      game.flameRegistry.createHandle(kind, type, args) as int;

  @override
  Object? handleCall(int handle, String member, Object? args) =>
      game.flameRegistry.callHandle(handle, member, args);

  @override
  Object? handleGet(int handle, String property) =>
      game.flameRegistry.getHandle(handle, property);

  @override
  void handleSet(int handle, String property, Object? value) =>
      game.flameRegistry.setHandle(handle, property, value);

  @override
  int flameCreate(String type, Object? args) =>
      game.flameRegistry.create(type, args);

  @override
  Object? flameCall(int handle, String member, Object? args) =>
      game.flameRegistry.call(handle, member, args);

  @override
  Object? flameGet(int handle, String property) =>
      game.flameRegistry.get(handle, property);

  @override
  void flameSet(int handle, String property, Object? value) =>
      game.flameRegistry.set(handle, property, value);
}

class _BackdropComponent extends Component {
  final double width;
  final double height;

  _BackdropComponent(this.width, this.height) : super(priority: -100000);

  @override
  void render(Canvas canvas) {
    final rect = Rect.fromLTWH(0, 0, width, height);
    final bg = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF141E3C), Color(0xFF070B18)],
      ).createShader(rect);
    canvas.drawRect(rect, bg);
    final star = Paint()..color = const Color(0x33FFFFFF);
    for (var i = 0; i < 70; i++) {
      final x = (i * 97.0) % width;
      final y = (i * 53.0) % height;
      canvas.drawCircle(Offset(x, y), 0.8 + (i % 3) * 0.5, star);
    }
  }
}
