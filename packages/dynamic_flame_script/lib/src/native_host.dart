/// 原生侧宿主能力接口 + 绑定入口。
///
/// `Stage` / `Input` / `Hud` / `View` 的 Dart 实现（也是被翻译成 JS 的同一份源码）
/// 直接调用这里的方法；宿主（`DynamicFlameGame`）启动时绑定自己的实现，所以在
/// Dart 里直接写 `Stage.spawn(...)` 就是「原生能力调用」。
///
/// 数值参数约定为 `num`：JS 只有 number 一种数字类型，跨桥后整数值会解成 int、
/// 非整数解成 double，`num` 两种都能接住（需要小数时由实现侧 `.toDouble()`）。
abstract class FlameNativeHost {
  // ---- Stage ----
  int spawn({
    required String sprite,
    num x,
    num y,
    num rotation,
    num scale,
    num alpha,
    int layer,
  });
  void destroy(int id);
  void moveTo(int id, num x, num y);
  void setRotation(int id, num rotation);
  void setScale(int id, num scale);
  void setAlpha(int id, num alpha);
  void setSprite(int id, String sprite);

  // ---- Input ----
  double get axisX;
  double get axisY;
  double get pointerX;
  double get pointerY;
  bool get pointerDown;
  bool isKeyDown(String key);
  bool isKeyTapped(String key);

  // ---- Hud ----
  void setScore(int score);
  void setGameOver(bool over);
  void setMessage(String text);

  // ---- View ----
  double get viewWidth;
  double get viewHeight;

  // ---- Flame 对象代理（world / Component / PositionComponent 等） ----
  /// 当前游戏真实 `World` 的宿主句柄。
  int get flameWorldHandle;

  /// 当前游戏根对象（`FlameGame`）的宿主句柄：承载 `add/addAll/remove/removeAll/children`。
  int get flameGameHandle;

  /// 当前游戏相机 `CameraComponent` 的宿主句柄。
  int get flameCameraHandle;

  /// 当前游戏逻辑视口尺寸 `Vector2` 的宿主句柄。
  int get flameSizeHandle;

  // ---- 通用跨端 HandleObject 协议（未来其他对象类别复用同一套） ----
  /// 创建某类跨端对象（[kind] + [type]），返回宿主句柄。
  int handleCreate(String kind, String type, Object? args);

  /// 调用句柄对应真实对象的方法（[args] 沿用位置数组 / 具名对象 / `@args` 混合约定）。
  Object? handleCall(int handle, String member, Object? args);

  /// 读取句柄对应真实对象的属性；对象引用按 `{"$ref": type, "h": handle}` 返回。
  Object? handleGet(int handle, String property);

  /// 写入句柄对应真实对象的属性。
  void handleSet(int handle, String property, Object? value);

  /// Flame 对象便捷入口：等价于 kind = `flame` 的通用 handle 调用。
  int flameCreate(String type, Object? args) => handleCreate('flame', type, args);
  Object? flameCall(int handle, String member, Object? args) =>
      handleCall(handle, member, args);
  Object? flameGet(int handle, String property) => handleGet(handle, property);
  void flameSet(int handle, String property, Object? value) =>
      handleSet(handle, property, value);
}

/// 原生能力绑定：宿主在运行期绑入 [FlameNativeHost] 实现。
///
/// 单进程同一时刻只有一个绑定（与单 JS 引擎约束一致）；[unbind] 只在当前绑定
/// 就是传入的那个宿主时清空，避免旧游戏释放时误清新游戏的绑定。
class FlameNative {
  FlameNative._();

  static FlameNativeHost? _host;

  static bool get isBound => _host != null;

  static FlameNativeHost get host =>
      _host ??
      (throw StateError(
        'FlameNative 未绑定宿主：脚本 API 需要宿主实现。'
        '请通过 DynamicFlameGame 运行，或先调用 FlameNative.bind(host)。',
      ));

  static void bind(FlameNativeHost host) {
    _host = host;
  }

  static void unbind(FlameNativeHost host) {
    if (identical(_host, host)) _host = null;
  }
}