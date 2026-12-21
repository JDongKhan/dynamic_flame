import 'dart:ui';

import 'package:flame/components.dart';

import 'entity_record.dart';
import 'sprite_style.dart';

/// 承载一个 [EntityRecord] 的 Flame 组件：渲染时按精灵样式绘制基础形状。
class EntityComponent extends PositionComponent {
  final EntityRecord record;
  SpriteStyle? style;

  EntityComponent(this.record, this.style)
      : super(anchor: Anchor.center, priority: record.layer) {
    syncFromRecord();
  }

  /// 把记录上的位置 / 旋转 / 缩放 / 层级同步到组件。
  void syncFromRecord() {
    position.setValues(record.x, record.y);
    angle = record.rotation;
    scale = Vector2.all(record.scale);
    priority = record.layer;
  }

  @override
  void render(Canvas canvas) {
    final s = style;
    if (s == null) return;
    final paint = Paint()
      ..color = s.color.withValues(alpha: s.color.a * record.alpha)
      ..isAntiAlias = true;
    final w = s.width;
    final h = s.height;
    switch (s.shape) {
      case SpriteShape.circle:
        canvas.drawCircle(Offset.zero, w / 2, paint);
      case SpriteShape.rect:
        final r = Rect.fromCenter(center: Offset.zero, width: w, height: h);
        canvas.drawRRect(
          RRect.fromRectAndRadius(r, Radius.circular([w, h].reduce((a, b) => a < b ? a : b) * 0.22)),
          paint,
        );
      case SpriteShape.triangle:
        final path = Path()
          ..moveTo(0, -h / 2)
          ..lineTo(w / 2, h / 2)
          ..lineTo(-w / 2, h / 2)
          ..close();
        canvas.drawPath(path, paint);
      case SpriteShape.diamond:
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