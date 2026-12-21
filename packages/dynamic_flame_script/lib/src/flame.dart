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
/// - **JS 翻译模式**：类被翻译成同名 `class World extends __df.FlameProxy`，
///   成员调用发回宿主同名操作。
@HostInjected('World')
class World implements FlameObject {
  @override
  final int handle;

  World._(this.handle);

  void add(Component component) {
    FlameNative.host.flameCall(handle, 'add', [component]);
  }

  void remove(Component component) {
    FlameNative.host.flameCall(handle, 'remove', [component]);
  }

  List<Component> get children {
    final raw = FlameNative.host.flameGet(handle, 'children');
    return (_decodeFlameValue(raw) as List).cast<Component>();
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

/// 按宿主句柄构造 `World` 命令式代理（宿主向 `GameScript` 注入游戏对象时使用）。
@PatchIgnore()
World worldFromHandle(int handle) => World._(handle);

/// 宿主返回值（`{ "$ref": type, "h": handle }`）→ 对应的代理对象 / 列表 / 普通 Map。
Object? _decodeFlameValue(Object? value) {
  if (value is List) return value.map(_decodeFlameValue).toList();
  if (value is Map) {
    final ref = value[r'$ref'];
    final handle = value['h'];
    if (ref is String && handle is num) {
      final h = handle.toInt();
      switch (ref) {
        case 'World':
          return World._(h);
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
    return value.map((k, v) => MapEntry(k, _decodeFlameValue(v)));
  }
  return value;
}