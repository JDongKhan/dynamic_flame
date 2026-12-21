import 'package:flutter/services.dart';

/// 逻辑键名映射：脚本里用 Flutter 逻辑键名（如 `'Space'`、`'KeyA'`）。
final Map<LogicalKeyboardKey, String> kLogicalKeyNames = {
  LogicalKeyboardKey.space: 'Space',
  LogicalKeyboardKey.enter: 'Enter',
  LogicalKeyboardKey.escape: 'Escape',
  LogicalKeyboardKey.arrowLeft: 'ArrowLeft',
  LogicalKeyboardKey.arrowRight: 'ArrowRight',
  LogicalKeyboardKey.arrowUp: 'ArrowUp',
  LogicalKeyboardKey.arrowDown: 'ArrowDown',
  LogicalKeyboardKey.keyW: 'KeyW',
  LogicalKeyboardKey.keyA: 'KeyA',
  LogicalKeyboardKey.keyS: 'KeyS',
  LogicalKeyboardKey.keyD: 'KeyD',
  LogicalKeyboardKey.keyR: 'KeyR',
};

String logicalKeyName(LogicalKeyboardKey key) =>
    kLogicalKeyNames[key] ?? key.keyLabel;

/// 输入采集器（宿主侧）：收集键盘按键与指针状态。
///
/// 输入是宿主当前状态，脚本读取 `Input.*`（无论 Dart 原生调用还是 JS 脚本经
/// `_app_host_.invoke` 通道）都同步查询这里；UI 层（DynamicFlameView）用
/// Focus / Listener 喂事件。`tapped` 是边沿触发（仅本帧有效），宿主每帧在
/// 脚本 tick 之后调用 [endFrame] 清空。
class InputState {
  final Set<String> _pressed = <String>{};
  final Set<String> _tapped = <String>{};
  double _pointerLocalX = 0;
  double _pointerLocalY = 0;
  bool _pointerDown = false;

  Set<String> get pressedKeys => Set.unmodifiable(_pressed);
  bool get pointerDown => _pointerDown;

  /// 指针位置（组件本地坐标；世界坐标由宿主经 `screenToWorld` 换算）。
  double get pointerLocalX => _pointerLocalX;
  double get pointerLocalY => _pointerLocalY;

  /// 键盘事件入口（KeyDown 记为按住 + 本帧 tapped；KeyUp 移除）。
  void handleKeyEvent(KeyEvent event) {
    final name = logicalKeyName(event.logicalKey);
    if (event is KeyDownEvent) {
      if (_pressed.add(name)) {
        _tapped.add(name);
      }
    } else if (event is KeyUpEvent) {
      _pressed.remove(name);
    }
  }

  void handlePointerDown(double localX, double localY) {
    _pointerLocalX = localX;
    _pointerLocalY = localY;
    _pointerDown = true;
  }

  void handlePointerMove(double localX, double localY) {
    _pointerLocalX = localX;
    _pointerLocalY = localY;
  }

  void handlePointerUp(double localX, double localY) {
    _pointerLocalX = localX;
    _pointerLocalY = localY;
    _pointerDown = false;
  }

  bool _hasAny(List<String> names) {
    for (final n in names) {
      if (_pressed.contains(n)) return true;
    }
    return false;
  }

  /// 水平轴 -1..1：右（ArrowRight / KeyD）为 +1，左（ArrowLeft / KeyA）为 -1。
  double get axisX => (_hasAny(const ['ArrowRight', 'KeyD']) ? 1.0 : 0.0) -
      (_hasAny(const ['ArrowLeft', 'KeyA']) ? 1.0 : 0.0);

  /// 垂直轴 -1..1：下（ArrowDown / KeyS）为 +1，上（ArrowUp / KeyW）为 -1。
  double get axisY => (_hasAny(const ['ArrowDown', 'KeyS']) ? 1.0 : 0.0) -
      (_hasAny(const ['ArrowUp', 'KeyW']) ? 1.0 : 0.0);

  /// 某个逻辑键当前是否按住。
  bool isKeyDown(String key) => _pressed.contains(key);

  /// 某个逻辑键是否在本帧刚刚按下（边沿触发，[endFrame] 前有效）。
  bool isKeyTapped(String key) => _tapped.contains(key);

  /// 帧末清空本帧 tapped（脚本 tick 之后由宿主调用）。
  void endFrame() {
    _tapped.clear();
  }

  /// 清空所有输入状态（失焦 / 场景销毁时调用，避免按键卡住）。
  void reset() {
    _pressed.clear();
    _tapped.clear();
    _pointerDown = false;
  }
}