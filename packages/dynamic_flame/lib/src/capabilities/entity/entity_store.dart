import 'package:flame/components.dart';

import '../../script/host_bridge.dart';
import 'entity_component.dart';
import 'entity_record.dart';
import 'sprite_style.dart';

/// 宿主实体存储：id → 记录 + Flame 组件。
///
/// 生命周期跨热更新保持（切换脚本不会清空实体）；实体 id 单调递增不复用。
class EntityStore {
  final World world;
  final Map<String, SpriteStyle> theme;
  final ErrorSink onError;

  final Map<int, EntityRecord> _records = {};
  final Map<int, EntityComponent> _components = {};
  int _nextId = 1;
  int _spawnCount = 0;

  EntityStore({required this.world, required this.theme, required this.onError});

  int get entityCount => _records.length;
  int get spawnCount => _spawnCount;

  EntityRecord? recordOf(int id) => _records[id];

  int spawn({
    required String sprite,
    double x = 0,
    double y = 0,
    double rotation = 0,
    double scale = 1,
    double alpha = 1,
    int layer = 0,
  }) {
    final id = _nextId++;
    final style = theme[sprite];
    if (style == null) {
      onError('未知精灵键 "$sprite"：请在宿主精灵主题中注册（或检查补丁与基座版本是否匹配）');
    }
    final record = EntityRecord(
      id: id,
      sprite: sprite,
      x: x,
      y: y,
      rotation: rotation,
      scale: scale,
      alpha: alpha.clamp(0.0, 1.0).toDouble(),
      layer: layer,
    );
    final component = EntityComponent(record, style);
    _records[id] = record;
    _components[id] = component;
    world.add(component);
    _spawnCount++;
    return id;
  }

  EntityRecord _require(int id, String op) {
    final record = _records[id];
    if (record == null) {
      throw StateError('实体不存在或已销毁：id=$id（操作 $op）');
    }
    return record;
  }

  void moveTo(int id, double x, double y) {
    final r = _require(id, 'stage.moveTo');
    r.x = x;
    r.y = y;
    _components[id]!.position.setValues(x, y);
  }

  void setRotation(int id, double rotation) {
    final r = _require(id, 'stage.setRotation');
    r.rotation = rotation;
    _components[id]!.angle = rotation;
  }

  void setScale(int id, double scale) {
    final r = _require(id, 'stage.setScale');
    r.scale = scale;
    _components[id]!.scale = Vector2.all(scale);
  }

  void setAlpha(int id, double alpha) {
    final r = _require(id, 'stage.setAlpha');
    r.alpha = alpha.clamp(0.0, 1.0).toDouble();
  }

  void setSprite(int id, String sprite) {
    final r = _require(id, 'stage.setSprite');
    r.sprite = sprite;
    final style = theme[sprite];
    if (style == null) {
      onError('未知精灵键 "$sprite"（stage.setSprite，实体 id=$id）');
    }
    _components[id]!.style = style;
  }

  void destroy(int id) {
    final component = _components.remove(id);
    if (component == null) {
      throw StateError('实体不存在或已销毁：id=$id（操作 stage.destroy）');
    }
    _records.remove(id);
    component.removeFromParent();
  }

  /// 清空全部实体（场景销毁 / 测试清理）。
  void disposeAll() {
    for (final c in _components.values) {
      c.removeFromParent();
    }
    _components.clear();
    _records.clear();
  }
}