/// 实体记录：宿主侧的纯数据（位置 / 精灵 / 显示属性 / 层级）。
///
/// 实体归宿主所有，热更新切换脚本时实体保持不变（脚本状态快照里的实体 id 继续有效）。
class EntityRecord {
  final int id;
  String sprite;
  double x;
  double y;
  double rotation;
  double scale;
  double alpha;
  int layer;

  EntityRecord({
    required this.id,
    required this.sprite,
    required this.x,
    required this.y,
    required this.rotation,
    required this.scale,
    required this.alpha,
    required this.layer,
  });
}