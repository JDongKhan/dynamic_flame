import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';

import 'native_host.dart';

/// Flame 宿主对象代理基类：Dart 侧只持有宿主注册表里的句柄。
///
/// 这是框架内部契约，游戏脚本不需要直接使用；[World] / [Component] 及其子类
/// 实现它，宿主用 `handle` 把原生 Dart 调用还原成真实的 Flame 对象。
@PatchIgnore()
abstract class FlameObject {
  int get handle;
}

/// Flame `World` 的命令式代理（对应 `package:flame` 的 `World`）。
///
/// - **Dart 原生模式**：方法直接经 [FlameNative.host] 调宿主注册表里的真实
///   `World`；
/// - **JS 翻译模式**：类被翻译成同名 `class World extends Component`，
///   成员调用发回宿主同名操作（Flame 中 `World` 本身也是 `Component`）。
@HostInjected('World')
class World extends Component {
  World._(int handle) : super._(handle);

  void add(Component component) {
    FlameNative.host.flameCall(handle, 'add', [component]);
  }

  void remove(Component component) {
    FlameNative.host.flameCall(handle, 'remove', [component]);
  }

  List<Component> get children {
    final raw = FlameNative.host.flameGet(handle, 'children');
    return (decodeFlameValue(raw) as List).cast<Component>();
  }
}

/// Flame `Component` 的命令式代理（对应 `package:flame/components.dart`）。
@HostInjected('Component')
class Component implements FlameObject {
  @override
  final int handle;

  Component._(this.handle);

  Component._create(String type, Map<String, Object?> args)
      : handle = FlameNative.host.flameCreate(type, args);

  int get priority =>
      (FlameNative.host.flameGet(handle, 'priority') as num).toInt();

  set priority(num value) {
    FlameNative.host.flameSet(handle, 'priority', value);
  }

  void setPriority(int value) {
    FlameNative.host.flameCall(handle, 'setPriority', [value]);
  }

  void removeFromParent() {
    FlameNative.host.flameCall(handle, 'removeFromParent', const []);
  }
}

/// Flame `PositionComponent` 的命令式代理。
@HostInjected('PositionComponent')
class PositionComponent extends Component {
  PositionComponent({
    num x = 0,
    num y = 0,
    num width = 0,
    num height = 0,
    num angle = 0,
    int priority = 0,
  }) : super._create('PositionComponent', {
          'x': x,
          'y': y,
          'width': width,
          'height': height,
          'angle': angle,
          'priority': priority,
        });

  PositionComponent._host(String type, Map<String, Object?> args)
      : super._create(type, args);

  PositionComponent._fromHandle(int handle) : super._(handle);

  double get x => (FlameNative.host.flameGet(handle, 'x') as num).toDouble();

  set x(num value) {
    FlameNative.host.flameSet(handle, 'x', value);
  }

  double get y => (FlameNative.host.flameGet(handle, 'y') as num).toDouble();

  set y(num value) {
    FlameNative.host.flameSet(handle, 'y', value);
  }

  double get width =>
      (FlameNative.host.flameGet(handle, 'width') as num).toDouble();

  set width(num value) {
    FlameNative.host.flameSet(handle, 'width', value);
  }

  double get height =>
      (FlameNative.host.flameGet(handle, 'height') as num).toDouble();

  set height(num value) {
    FlameNative.host.flameSet(handle, 'height', value);
  }

  double get angle =>
      (FlameNative.host.flameGet(handle, 'angle') as num).toDouble();

  set angle(num value) {
    FlameNative.host.flameSet(handle, 'angle', value);
  }

  void moveTo(num x, num y) {
    FlameNative.host.flameCall(handle, 'moveTo', [x, y]);
  }

  void resize(num width, num height) {
    FlameNative.host.flameCall(handle, 'resize', [width, height]);
  }

  void setAngle(num angle) {
    FlameNative.host.flameCall(handle, 'setAngle', [angle]);
  }
}

/// 数据驱动的通用形状组件代理（圆 / 圆角矩形 / 三角 / 菱形）。
///
/// 引擎只认识这些绘制图元，不认识任何“精灵键”；角色 / 子弹 / 敌人的外观完全由
/// 脚本里的配置决定。新增外观类型只需在热更补丁里传入不同的 `shape / color /
/// width / height`，无需修改宿主。
@HostInjected('ShapeComponent')
class ShapeComponent extends PositionComponent {
  ShapeComponent({
    required String shape,
    int color = 0xFFFFFFFF,
    num x = 0,
    num y = 0,
    num width = 20,
    num height = 20,
    num angle = 0,
    num alpha = 1,
    int priority = 0,
  }) : super._host('ShapeComponent', {
          'shape': shape,
          'color': color,
          'x': x,
          'y': y,
          'width': width,
          'height': height,
          'angle': angle,
          'alpha': alpha,
          'priority': priority,
        });

  ShapeComponent._fromHandle(int handle) : super._fromHandle(handle);

  String get shape =>
      FlameNative.host.flameGet(handle, 'shape') as String;

  set shape(String value) {
    FlameNative.host.flameSet(handle, 'shape', value);
  }

  int get color =>
      (FlameNative.host.flameGet(handle, 'color') as num).toInt();

  set color(num value) {
    FlameNative.host.flameSet(handle, 'color', value);
  }

  double get alpha =>
      (FlameNative.host.flameGet(handle, 'alpha') as num).toDouble();

  set alpha(num value) {
    FlameNative.host.flameSet(handle, 'alpha', value);
  }
}

/// Flame `flame_svg` 的 `SvgComponent` 代理。
///
/// 核心运行时不为 `flame_svg` 增加强制依赖：宿主侧自行导入 `flame_svg` 并调用
/// `game.flameRegistry.registerType('SvgComponent', ...)` 注册工厂即可；
/// 未注册时创建会报错。
@HostInjected('SvgComponent')
class SvgComponent extends PositionComponent {
  SvgComponent({
    required String filename,
    num x = 0,
    num y = 0,
    num width = 0,
    num height = 0,
    num angle = 0,
    int priority = 0,
  }) : super._host('SvgComponent', {
          'filename': filename,
          'x': x,
          'y': y,
          'width': width,
          'height': height,
          'angle': angle,
          'priority': priority,
        });

  SvgComponent._fromHandle(int handle) : super._fromHandle(handle);
}

/// Flame `Vector2` 的命令式代理（对应 `package:vector_math/vector_math_64.dart` 的 `Vector2`）。
///
/// 脚本中的 `Vector2(x, y)` 会在宿主侧创建一个真实 `Vector2`；`GameScene.size`、
/// `viewfinder.position` 等返回的对象也是它的句柄代理。
@HostInjected('Vector2')
class Vector2 implements FlameObject {
  @override
  final int handle;

  Vector2(num x, [num y = 0])
      : handle = FlameNative.host.flameCreate('Vector2', [x, y]);

  Vector2._fromHandle(this.handle);

  double get x => (FlameNative.host.flameGet(handle, 'x') as num).toDouble();

  set x(num value) {
    FlameNative.host.flameSet(handle, 'x', value);
  }

  double get y => (FlameNative.host.flameGet(handle, 'y') as num).toDouble();

  set y(num value) {
    FlameNative.host.flameSet(handle, 'y', value);
  }

  double get length =>
      (FlameNative.host.flameGet(handle, 'length') as num).toDouble();

  void setValues(num x, [num? y]) {
    FlameNative.host.flameCall(handle, 'setValues', [x, y ?? x]);
  }

  void setFrom(Vector2 other) {
    FlameNative.host.flameCall(handle, 'setFrom', [other]);
  }

  void setZero() {
    FlameNative.host.flameCall(handle, 'setZero', const []);
  }

  Vector2 clone() {
    return decodeFlameValue(
      FlameNative.host.flameCall(handle, 'clone', const []),
    ) as Vector2;
  }

  void add(Vector2 other) {
    FlameNative.host.flameCall(handle, 'add', [other]);
  }

  void subtract(Vector2 other) {
    FlameNative.host.flameCall(handle, 'subtract', [other]);
  }

  Vector2 scaled(num factor) {
    return decodeFlameValue(
      FlameNative.host.flameCall(handle, 'scaled', [factor]),
    ) as Vector2;
  }
}

/// Flame `Viewfinder` 的命令式代理（`CameraComponent.viewfinder`）。
///
/// 常见用法与 Flame 完全一致：
/// `camera.viewfinder.zoom = 1.5;`、`camera.viewfinder.position = Vector2(x, y);`。
@HostInjected('Viewfinder')
class Viewfinder implements FlameObject {
  @override
  final int handle;

  Viewfinder._fromHandle(this.handle);

  Vector2 get position =>
      decodeFlameValue(FlameNative.host.flameGet(handle, 'position')) as Vector2;

  set position(Vector2 value) {
    FlameNative.host.flameSet(handle, 'position', value);
  }

  double get zoom =>
      (FlameNative.host.flameGet(handle, 'zoom') as num).toDouble();

  set zoom(num value) {
    FlameNative.host.flameSet(handle, 'zoom', value);
  }

  double get angle =>
      (FlameNative.host.flameGet(handle, 'angle') as num).toDouble();

  set angle(num value) {
    FlameNative.host.flameSet(handle, 'angle', value);
  }

  Vector2? get visibleGameSize {
    final raw = FlameNative.host.flameGet(handle, 'visibleGameSize');
    return raw == null ? null : decodeFlameValue(raw) as Vector2;
  }

  set visibleGameSize(Vector2? value) {
    FlameNative.host.flameSet(handle, 'visibleGameSize', value);
  }

  Vector2 globalToLocal(Vector2 point) {
    return decodeFlameValue(
      FlameNative.host.flameCall(handle, 'globalToLocal', [point]),
    ) as Vector2;
  }

  Vector2 localToGlobal(Vector2 point) {
    return decodeFlameValue(
      FlameNative.host.flameCall(handle, 'localToGlobal', [point]),
    ) as Vector2;
  }
}

/// Flame `Viewport` 的命令式代理（`CameraComponent.viewport`）。
@HostInjected('Viewport')
class Viewport implements FlameObject {
  @override
  final int handle;

  Viewport._fromHandle(this.handle);

  Vector2 get size =>
      decodeFlameValue(FlameNative.host.flameGet(handle, 'size')) as Vector2;

  Vector2 get virtualSize =>
      decodeFlameValue(FlameNative.host.flameGet(handle, 'virtualSize')) as Vector2;

  Vector2 get position =>
      decodeFlameValue(FlameNative.host.flameGet(handle, 'position')) as Vector2;

  set position(Vector2 value) {
    FlameNative.host.flameSet(handle, 'position', value);
  }

  Vector2 globalToLocal(Vector2 point) {
    return decodeFlameValue(
      FlameNative.host.flameCall(handle, 'globalToLocal', [point]),
    ) as Vector2;
  }

  Vector2 localToGlobal(Vector2 point) {
    return decodeFlameValue(
      FlameNative.host.flameCall(handle, 'localToGlobal', [point]),
    ) as Vector2;
  }
}

/// Flame `CameraComponent` 的命令式代理（对应 `FlameGame.camera`）。
@HostInjected('CameraComponent')
class CameraComponent extends Component {
  /// 创建一个额外的相机（主相机由宿主游戏持有，通过 `GameScene.camera` 获取）。
  CameraComponent() : super._create('CameraComponent', const {});

  CameraComponent._fromHandle(int handle) : super._(handle);

  Viewfinder get viewfinder =>
      decodeFlameValue(FlameNative.host.flameGet(handle, 'viewfinder')) as Viewfinder;

  Viewport get viewport =>
      decodeFlameValue(FlameNative.host.flameGet(handle, 'viewport')) as Viewport;

  World? get world {
    final raw = FlameNative.host.flameGet(handle, 'world');
    return raw == null ? null : decodeFlameValue(raw) as World;
  }

  set world(World? value) {
    FlameNative.host.flameSet(handle, 'world', value);
  }

  /// 相机跟随目标组件（对应 `CameraComponent.follow`）。
  void follow(
    Component target, {
    num? maxSpeed,
    bool horizontalOnly = false,
    bool verticalOnly = false,
    bool snap = false,
  }) {
    FlameNative.host.flameCall(handle, 'follow', {
      '@args': [target],
      'maxSpeed': maxSpeed,
      'horizontalOnly': horizontalOnly,
      'verticalOnly': verticalOnly,
      'snap': snap,
    });
  }

  /// 停止相机当前的跟随/移动效果。
  void stop() {
    FlameNative.host.flameCall(handle, 'stop', const []);
  }

  /// 相机移动到世界坐标 [point]（对应 `CameraComponent.moveTo`）。
  void moveTo(Vector2 point, {num? speed}) {
    FlameNative.host.flameCall(handle, 'moveTo', {
      '@args': [point],
      'speed': speed,
    });
  }

  /// 相机按偏移量移动（对应 `CameraComponent.moveBy`）。
  void moveBy(Vector2 offset, {num? speed}) {
    FlameNative.host.flameCall(handle, 'moveBy', {
      '@args': [offset],
      'speed': speed,
    });
  }
}

/// 按宿主句柄构造 `World` 命令式代理（宿主向 `GameScene` 注入游戏对象时使用）。
@PatchIgnore()
World worldFromHandle(int handle) => World._(handle);

/// 按宿主句柄构造 `CameraComponent` 命令式代理。
@PatchIgnore()
CameraComponent cameraFromHandle(int handle) => CameraComponent._fromHandle(handle);

/// 按宿主句柄构造 `Vector2` 命令式代理。
@PatchIgnore()
Vector2 vector2FromHandle(int handle) => Vector2._fromHandle(handle);

/// 宿主返回值（`{ "$ref": type, "h": handle }`）→ 对应的代理对象 / 列表 / 普通 Map。
Object? decodeFlameValue(Object? value) {
  if (value is List) return value.map(decodeFlameValue).toList();
  if (value is Map) {
    final ref = value[r'$ref'];
    final handle = value['h'];
    if (ref is String && handle is num) {
      final h = handle.toInt();
      switch (ref) {
        case 'World':
          return World._(h);
        case 'Vector2':
          return Vector2._fromHandle(h);
        case 'Viewfinder':
          return Viewfinder._fromHandle(h);
        case 'Viewport':
          return Viewport._fromHandle(h);
        case 'CameraComponent':
          return CameraComponent._fromHandle(h);
        case 'Component':
          return Component._(h);
        case 'PositionComponent':
          return PositionComponent._fromHandle(h);
        case 'ShapeComponent':
          return ShapeComponent._fromHandle(h);
        case 'SvgComponent':
          return SvgComponent._fromHandle(h);
        default:
          return Component._(h);
      }
    }
    return value.map((k, v) => MapEntry(k, decodeFlameValue(v)));
  }
  return value;
}