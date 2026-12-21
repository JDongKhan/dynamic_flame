import 'dart:ui';

import 'package:flame/camera.dart';
import 'package:flame/components.dart';

import '../handle/handle_registry.dart';
import '../script/host_bridge.dart';

/// 宿主侧 Flame 代理对象工厂：把 JS / Dart 代理类的构造参数变成真实 Flame 对象。
///
/// 注册表本身不认识任何具体组件包（`flame_svg` 等由业务侧注册工厂）：
/// `args` 已按与宿主通道相同的约定拆成位置实参 / 具名实参，其中的对象引用也已
/// 还原成真实 Flame 实例。
typedef FlameProxyFactory = Object? Function(FlameProxyArgs args);

/// 代理对象构造 / 方法调用参数。
class FlameProxyArgs {
  FlameProxyArgs({required this.positional, required this.named});

  final List<Object?> positional;
  final Map<String, Object?> named;

  Object? _pick(String key, int? at) {
    if (named.containsKey(key)) return named[key];
    if (at != null && at < positional.length) return positional[at];
    return null;
  }

  Object? raw(String key, {int? at}) => _pick(key, at);

  double number(String key, {int? at, double fallback = 0}) {
    final v = _pick(key, at);
    if (v == null) return fallback;
    if (v is num) return v.toDouble();
    throw FormatException('Flame 代理参数 "$key" 需要数字，实际: $v');
  }

  int integer(String key, {int? at, int fallback = 0}) {
    final v = _pick(key, at);
    if (v == null) return fallback;
    if (v is num) return v.toInt();
    throw FormatException('Flame 代理参数 "$key" 需要整数，实际: $v');
  }

  String text(String key, {int? at, String fallback = '', bool required = false}) {
    final v = _pick(key, at);
    if (v == null) {
      if (required) throw StateError('Flame 代理构造缺少必填参数 "$key"');
      return fallback;
    }
    if (v is String) return v;
    throw FormatException('Flame 代理参数 "$key" 需要字符串，实际: $v');
  }

  List<Object?> list(String key, {int? at}) {
    final v = _pick(key, at);
    if (v == null) return const [];
    if (v is List) return List<Object?>.of(v);
    if (v is Iterable) return List<Object?>.of(v);
    throw FormatException('Flame 代理参数 "$key" 需要数组，实际: $v');
  }
}


/// 宿主侧 Flame 对象映射表：句柄 ↔ 真实 Flame 实例（World / Component ...）。
///
/// JS 侧代理对象（`__df.FlameProxy` 子类）与 Dart 侧代理类（`World` /
/// `PositionComponent` 等）都只持有一个整型句柄；所有成员访问都落到这里，
/// 由宿主在真实实例上执行同名方法/属性读取。
class FlameProxyRegistry extends HandleRegistry {
  FlameProxyRegistry({
    required World world,
    required ErrorSink onError,
    CameraComponent? camera,
    Component? game,
    Vector2? size,
  }) : _onError = onError {
    registerKind(HandleKind(
      kind: 'flame',
      create: _createFlame,
      call: _callFlame,
      get: _getFlame,
      set: _setFlame,
    ));
    final cameraComp = camera ??
        CameraComponent.withFixedResolution(
          width: size?.x ?? 480,
          height: size?.y ?? 800,
        );
    final gameRoot = game ?? Component();
    final gameSize = size ?? cameraComp.viewport.virtualSize;
    _worldEntry = _registerFlame('World', world);
    _gameEntry = _registerFlame('Game', gameRoot);
    _cameraEntry = _registerFlame('CameraComponent', cameraComp);
    _sizeEntry = _registerFlame('Vector2', gameSize);
    _registerFlame('Viewfinder', cameraComp.viewfinder);
    _registerFlame('Viewport', cameraComp.viewport);
    registerType('Vector2', (args) {
      return Vector2(
        args.number('x', at: 0),
        args.number('y', at: 1),
      );
    });
    registerType('CameraComponent', (args) => CameraComponent());
    registerType('PositionComponent', (args) {
      return _ProxyRectComponent(
        position: Vector2(args.number('x'), args.number('y')),
        size: Vector2(args.number('width'), args.number('height')),
        angle: args.number('angle'),
        priority: args.integer('priority'),
      );
    });
    registerType('ShapeComponent', (args) {
      final shape = args.text('shape', required: true);
      if (!_kShapeNames.contains(shape)) {
        throw StateError(
          '不支持的 ShapeComponent.shape: "$shape"（可选: ${_kShapeNames.join(', ')}）',
        );
      }
      return _ProxyShapeComponent(
        shape: shape,
        color: args.integer('color', fallback: 0xFFFFFFFF),
        alpha: args.number('alpha', fallback: 1),
        position: Vector2(args.number('x'), args.number('y')),
        size: Vector2(
          args.number('width', fallback: 20),
          args.number('height', fallback: 20),
        ),
        angle: args.number('angle'),
        priority: args.integer('priority'),
      );
    });
  }

  static const Set<String> _kShapeNames = {
    'circle',
    'rect',
    'triangle',
    'diamond',
  };

  final ErrorSink _onError;
  final Map<String, FlameProxyFactory> _factories = {};
  late final HandleEntry _worldEntry;
  late final HandleEntry _gameEntry;
  late final HandleEntry _cameraEntry;
  late final HandleEntry _sizeEntry;

  int get worldHandle => _worldEntry.handle;

  /// 当前游戏根对象（`FlameGame`）的句柄，支持 `add/addAll/remove/removeAll/children`。
  int get gameHandle => _gameEntry.handle;

  /// 当前游戏相机 `CameraComponent` 的句柄。
  int get cameraHandle => _cameraEntry.handle;

  /// 当前游戏逻辑视口尺寸 `Vector2` 的句柄。
  int get sizeHandle => _sizeEntry.handle;

  /// `World` 引用（`{"$ref": "World", "h": 1}`），供 `Flame.world` 通道返回。
  Map<String, Object?> get worldRef => refMap(_worldEntry);

  /// 注册/覆盖一个代理类型工厂。例如宿主接入 `flame_svg` 时：
  /// `flameRegistry.registerType('SvgComponent', (args) => SvgComponent(...));`
  void registerType(String type, FlameProxyFactory factory) {
    _factories[type] = factory;
  }

  bool hasType(String type) => _factories.containsKey(type);

  /// 创建 Flame 代理对象并分配句柄；[payload] 与宿主调用载荷同一约定。
  /// 等价于通用协议 `Handle.create(kind: "flame", type, args)`。
  int create(String type, Object? payload) =>
      createHandle('flame', type, payload) as int;

  Object _createFlame(String type, Object? payload) {
    final factory = _factories[type];
    if (factory == null) {
      throw StateError(
        '未注册的 Flame 代理类型: $type'
        '（请用 game.flameRegistry.registerType("$type", ...) 注册工厂）',
      );
    }
    final args = _argsOf(payload);
    final target = factory(args);
    if (target == null) {
      throw StateError('Flame 代理工厂 "$type" 返回了 null');
    }
    return target;
  }

  /// 在真实对象上调用同名方法（等价于通用协议 `Handle.call`）。
  Object? call(int handle, String member, Object? payload) =>
      callHandle(handle, member, payload);

  Object? _callFlame(HandleEntry entry, String member, Object? payload) {
    final target = entry.target;
    final args = _argsOf(payload);
    final pos = args.positional;
    final named = args.named;

    if (identical(target, _gameEntry.target)) {
      switch (member) {
        case 'add':
          targetComponent(target).add(_componentArg(pos, named, 0, 'component'));
          return null;
        case 'addAll':
          for (final item in _componentList(pos, named)) {
            targetComponent(target).add(item);
          }
          return null;
        case 'remove':
          targetComponent(target).remove(_componentArg(pos, named, 0, 'component'));
          return null;
        case 'removeAll':
          targetComponent(target).removeAll(_componentList(pos, named));
          return null;
      }
      _unknown(entry, '方法', member);
    }

    if (target is Vector2) {
      switch (member) {
        case 'setValues':
          final x = _doubleArg(pos, named, 0, 'x');
          final yValue = pos.length > 1 ? _requireNumber(pos[1], 'y') : named['y'];
          target.setValues(x, yValue is num ? yValue.toDouble() : x);
          return null;
        case 'setFrom':
          final other = pos.isNotEmpty ? pos[0] : named['other'];
          if (other is! Vector2) {
            throw StateError('Vector2.setFrom 需要 Vector2 实参，实际: $other');
          }
          target.setFrom(other);
          return null;
        case 'setZero':
          target.setZero();
          return null;
        case 'clone':
          return refMap(_registerFlame('Vector2', target.clone()));
        case 'add':
          final other = pos.isNotEmpty ? pos[0] : named['other'];
          if (other is! Vector2) {
            throw StateError('Vector2.add 需要 Vector2 实参，实际: $other');
          }
          target.add(other);
          return null;
        case 'subtract':
          final other = pos.isNotEmpty ? pos[0] : named['other'];
          if (other is! Vector2) {
            throw StateError('Vector2.subtract 需要 Vector2 实参，实际: $other');
          }
          target.sub(other);
          return null;
        case 'scaled':
          final factor = _doubleArg(pos, named, 0, 'factor');
          return refMap(_registerFlame('Vector2', target.scaled(factor)));
      }
      _unknown(entry, '方法', member);
    }

    if (target is CameraComponent) {
      switch (member) {
        case 'follow':
          final component = _componentArg(pos, named, 0, 'target');
          if (component is! PositionComponent) {
            throw StateError('CameraComponent.follow 需要 PositionComponent 实参，实际: $component');
          }
          final maxSpeed = named['maxSpeed'];
          target.follow(
            component,
            maxSpeed: maxSpeed is num ? maxSpeed.toDouble() : double.infinity,
            horizontalOnly: named['horizontalOnly'] == true,
            verticalOnly: named['verticalOnly'] == true,
            snap: named['snap'] == true,
          );
          return null;
        case 'stop':
          target.stop();
          return null;
        case 'moveTo':
          final point = _vectorArg(pos, named, 0, 'point');
          final speed = named['speed'];
          target.moveTo(point, speed: speed is num ? speed.toDouble() : double.infinity);
          return null;
        case 'moveBy':
          final offset = _vectorArg(pos, named, 0, 'offset');
          final speed = named['speed'];
          target.moveBy(offset, speed: speed is num ? speed.toDouble() : double.infinity);
          return null;
      }
      _unknown(entry, '方法', member);
    }

    if (target is Viewfinder) {
      switch (member) {
        case 'globalToLocal':
          return refMap(_registerFlame('Vector2', target.globalToLocal(_vectorArg(pos, named, 0, 'point'))));
        case 'localToGlobal':
          return refMap(_registerFlame('Vector2', target.localToGlobal(_vectorArg(pos, named, 0, 'point'))));
      }
      _unknown(entry, '方法', member);
    }

    if (target is Viewport) {
      switch (member) {
        case 'globalToLocal':
          return refMap(_registerFlame('Vector2', target.globalToLocal(_vectorArg(pos, named, 0, 'point'))));
        case 'localToGlobal':
          return refMap(_registerFlame('Vector2', target.localToGlobal(_vectorArg(pos, named, 0, 'point'))));
      }
      _unknown(entry, '方法', member);
    }

    if (target is World) {
      switch (member) {
        case 'add':
          final component = _componentArg(pos, named, 0, 'component');
          target.add(component);
          return null;
        case 'addAll':
          final items = pos.length == 1 && pos.first is List
              ? (pos.first as List).cast<Object?>()
              : pos;
          for (final item in items) {
            target.add(_asComponent(item, 'addAll'));
          }
          return null;
        case 'remove':
          final component = _componentArg(pos, named, 0, 'component');
          component.removeFromParent();
          return null;
      }
      _unknown(entry, '方法', member);
    }

    if (target is PositionComponent) {
      switch (member) {
        case 'moveTo':
          target.position.setValues(
            _doubleArg(pos, named, 0, 'x'),
            _doubleArg(pos, named, 1, 'y'),
          );
          return null;
        case 'resize':
          target.size.setValues(
            _doubleArg(pos, named, 0, 'width'),
            _doubleArg(pos, named, 1, 'height'),
          );
          return null;
        case 'setAngle':
          target.angle = _doubleArg(pos, named, 0, 'angle');
          return null;
      }
    }

    if (target is Component) {
      switch (member) {
        case 'removeFromParent':
          target.removeFromParent();
          return null;
        case 'setPriority':
          target.priority = _intArg(pos, named, 0, 'value');
          return null;
      }
    }

    _unknown(entry, '方法', member);
  }

  /// 读取真实对象属性（对象引用编码回 `$ref` 结构；等价于 `Handle.get`）。
  Object? get(int handle, String property) => getHandle(handle, property);

  Object? _getFlame(HandleEntry entry, String property) {
    final target = entry.target;

    if (target is World) {
      if (property == 'children') {
        final out = <Object?>[];
        for (final child in target.children) {
          final childEntry = _registerFlame(_guessType(child), child);
          out.add(refMap(childEntry));
        }
        return out;
      }
      if (property == 'childCount') {
        return target.children.whereType<Component>().length;
      }
      _unknown(entry, '属性', property);
    }

    if (identical(target, _gameEntry.target)) {
      if (property == 'children') {
        return _componentRefs((target as Component).children);
      }
      if (property == 'childCount') {
        return (target as Component).children.length;
      }
      _unknown(entry, '属性', property);
    }

    if (target is CameraComponent) {
      switch (property) {
        case 'viewfinder':
          return refMap(_registerFlame('Viewfinder', target.viewfinder));
        case 'viewport':
          return refMap(_registerFlame('Viewport', target.viewport));
        case 'world':
          final w = target.world;
          return w == null ? null : refMap(_registerFlame('World', w));
      }
    }

    if (target is Viewfinder) {
      switch (property) {
        case 'position':
          return refMap(_registerFlame('Vector2', target.position));
        case 'zoom':
          return target.zoom;
        case 'angle':
          return target.angle;
        case 'visibleGameSize':
          final v = target.visibleGameSize;
          return v == null ? null : refMap(_registerFlame('Vector2', v));
      }
      _unknown(entry, '属性', property);
    }

    if (target is Viewport) {
      switch (property) {
        case 'size':
          return refMap(_registerFlame('Vector2', target.size));
        case 'virtualSize':
          return refMap(_registerFlame('Vector2', target.virtualSize));
        case 'position':
          return refMap(_registerFlame('Vector2', target.position));
      }
      _unknown(entry, '属性', property);
    }

    if (target is Vector2) {
      switch (property) {
        case 'x':
          return target.x;
        case 'y':
          return target.y;
        case 'length':
          return target.length;
        case 'lengthSquared':
          return target.length2;
      }
      _unknown(entry, '属性', property);
    }

    if (target is _ProxyShapeComponent) {
      switch (property) {
        case 'shape':
          return target.shape;
        case 'color':
          return target.color;
        case 'alpha':
          return target.alpha;
      }
    }

    if (target is PositionComponent) {
      switch (property) {
        case 'x':
          return target.position.x;
        case 'y':
          return target.position.y;
        case 'width':
          return target.size.x;
        case 'height':
          return target.size.y;
        case 'angle':
          return target.angle;
      }
    }

    if (target is Component) {
      if (property == 'priority') return target.priority;
    }

    _unknown(entry, '属性', property);
  }

  /// 写入真实对象属性（等价于通用协议 `Handle.set`）。
  void set(int handle, String property, Object? value) =>
      setHandle(handle, property, value);

  void _setFlame(HandleEntry entry, String property, Object? value) {
    final target = entry.target;
    final decoded = value;

    if (target is Vector2) {
      if (property == 'x') {
        target.x = _requireNumber(decoded, property);
        return;
      }
      if (property == 'y') {
        target.y = _requireNumber(decoded, property);
        return;
      }
      _unknown(entry, '属性', property);
    }

    if (target is CameraComponent) {
      if (property == 'world') {
        final value = decoded;
        if (value != null && value is! World) {
          throw StateError('CameraComponent.world 需要 World 或 null，实际: $value');
        }
        target.world = value as World?;
        return;
      }
      _unknown(entry, '属性', property);
    }

    if (target is Viewfinder) {
      switch (property) {
        case 'position':
          target.position = _vectorFrom(decoded, property);
          return;
        case 'zoom':
          target.zoom = _requireNumber(decoded, property);
          return;
        case 'angle':
          target.angle = _requireNumber(decoded, property);
          return;
        case 'visibleGameSize':
          target.visibleGameSize =
              decoded == null ? null : _vectorFrom(decoded, property);
          return;
      }
      _unknown(entry, '属性', property);
    }

    if (target is Viewport) {
      if (property == 'position') {
        target.position = _vectorFrom(decoded, property);
        return;
      }
      _unknown(entry, '属性', property);
    }

    if (target is _ProxyShapeComponent) {
      switch (property) {
        case 'shape':
          if (decoded is! String || !_kShapeNames.contains(decoded)) {
            throw StateError('不支持的 ShapeComponent.shape: "$decoded"');
          }
          target.shape = decoded;
          return;
        case 'color':
          target.color = _requireNumber(decoded, property).toInt();
          return;
        case 'alpha':
          target.alpha = _requireNumber(decoded, property);
          return;
      }
    }

    if (target is PositionComponent) {
      final numValue = _requireNumber(decoded, property);
      switch (property) {
        case 'x':
          target.position.x = numValue;
          return;
        case 'y':
          target.position.y = numValue;
          return;
        case 'width':
          target.size.x = numValue;
          return;
        case 'height':
          target.size.y = numValue;
          return;
        case 'angle':
          target.angle = numValue;
          return;
        case 'priority':
          target.priority = numValue.toInt();
          return;
      }
    }

    if (target is Component) {
      if (property == 'priority') {
        target.priority = _requireNumber(decoded, property).toInt();
        return;
      }
    }

    _unknown(entry, '属性', property);
  }

  // ---------------------------------------------------------------------------
  // 句柄 / 编码 / 解码
  // ---------------------------------------------------------------------------

  HandleEntry _registerFlame(String type, Object target) =>
      registerHandle(kind: 'flame', type: type, target: target);

  String _guessType(Component component) {
    if (component is World) return 'World';
    if (component is CameraComponent) return 'CameraComponent';
    if (component is _ProxyShapeComponent) return 'ShapeComponent';
    if (component is PositionComponent) return 'PositionComponent';
    return 'Component';
  }

  FlameProxyArgs _argsOf(Object? payload) {
    if (payload == null) {
      return FlameProxyArgs(positional: const [], named: const {});
    }
    if (payload is List) {
      return FlameProxyArgs(positional: List<Object?>.of(payload), named: const {});
    }
    if (payload is Map) {
      final positional = <Object?>[];
      final named = <String, Object?>{};
      payload.forEach((key, value) {
        if (key == kHostPositionalArgsKey) {
          if (value is! List) {
            throw FormatException('"$kHostPositionalArgsKey" 必须是位置实参数组，实际: $value');
          }
          positional.addAll(value);
        } else if (key is String) {
          named[key] = value;
        } else {
          throw FormatException('具名实参键必须是字符串，实际: $key');
        }
      });
      return FlameProxyArgs(positional: positional, named: named);
    }
    throw FormatException('Flame 代理载荷只能是数组或对象，实际: ${payload.runtimeType}');
  }

  Component _componentArg(
    List<Object?> pos,
    Map<String, Object?> named,
    int index,
    String name,
  ) {
    final value = index < pos.length ? pos[index] : named[name];
    return _asComponent(value, name);
  }

  Component _asComponent(Object? value, String op) {
    if (value is Component) return value;
    throw StateError('$op 需要 Component 实参，实际: $value');
  }

  Component targetComponent(Object? target) => target as Component;

  List<Component> _componentList(List<Object?> pos, Map<String, Object?> named) {
    final raw = pos.length == 1 && pos.first is List
        ? (pos.first as List).cast<Object?>()
        : (pos.isNotEmpty ? pos : (named['components'] as List?)?.cast<Object?>() ?? const []);
    return raw.map((e) => _asComponent(e, 'addAll/removeAll')).toList();
  }

  Vector2 _vectorArg(
    List<Object?> pos,
    Map<String, Object?> named,
    int index,
    String name,
  ) {
    final value = index < pos.length ? pos[index] : named[name];
    return _vectorFrom(value, name);
  }

  Vector2 _vectorFrom(Object? value, String name) {
    if (value is Vector2) return value;
    throw StateError('Flame 代理参数 "$name" 需要 Vector2，实际: $value');
  }

  List<Object?> _componentRefs(Iterable<Component> children) {
    final out = <Object?>[];
    for (final child in children) {
      final entry = _registerFlame(_guessType(child), child);
      out.add(refMap(entry));
    }
    return out;
  }

  double _doubleArg(
    List<Object?> pos,
    Map<String, Object?> named,
    int index,
    String name,
  ) {
    final value = index < pos.length ? pos[index] : named[name];
    return _requireNumber(value, name);
  }

  int _intArg(
    List<Object?> pos,
    Map<String, Object?> named,
    int index,
    String name,
  ) {
    return _requireNumber(
      index < pos.length ? pos[index] : named[name],
      name,
    ).toInt();
  }

  double _requireNumber(Object? value, String name) {
    if (value is num) return value.toDouble();
    throw StateError('Flame 代理参数 "$name" 需要数字，实际: $value');
  }

  Never _unknown(HandleEntry entry, String kind, String name) {
    final message = '不支持的 Flame 对象$kind: ${entry.type}.$name';
    _onError(message);
    throw StateError(message);
  }
}

class _ProxyRectComponent extends PositionComponent {
  _ProxyRectComponent({
    super.position,
    super.size,
    super.angle,
    super.priority,
  });

  @override
  void render(Canvas canvas) {
    super.render(canvas);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.x, size.y),
      Paint()..color = const Color(0xCC55AAFF),
    );
  }
}

/// 数据驱动的通用形状渲染组件：绘制图元与外观参数全部来自脚本/热更加载的配置，
/// 宿主不认识“精灵键”。坐标原点为组件中心（anchor = center）。
class _ProxyShapeComponent extends PositionComponent {
  _ProxyShapeComponent({
    required this.shape,
    required this.color,
    double alpha = 1,
    super.position,
    super.size,
    super.angle,
    super.priority,
  })  : alpha = alpha.clamp(0.0, 1.0),
        super(anchor: Anchor.center);

  String shape;
  int color;
  double alpha;

  @override
  void render(Canvas canvas) {
    final paint = Paint()
      ..color = Color(color).withValues(alpha: Color(color).a * alpha)
      ..isAntiAlias = true;
    final w = size.x;
    final h = size.y;
    switch (shape) {
      case 'circle':
        canvas.drawCircle(Offset.zero, w / 2, paint);
      case 'rect':
        final r = Rect.fromCenter(center: Offset.zero, width: w, height: h);
        final radius = (w < h ? w : h) * 0.22;
        canvas.drawRRect(
          RRect.fromRectAndRadius(r, Radius.circular(radius)),
          paint,
        );
      case 'triangle':
        final path = Path()
          ..moveTo(0, -h / 2)
          ..lineTo(w / 2, h / 2)
          ..lineTo(-w / 2, h / 2)
          ..close();
        canvas.drawPath(path, paint);
      case 'diamond':
        final path = Path()
          ..moveTo(0, -h / 2)
          ..lineTo(w / 2, 0)
          ..lineTo(0, h / 2)
          ..lineTo(-w / 2, 0)
          ..close();
        canvas.drawPath(path, paint);
    }
  }
}
