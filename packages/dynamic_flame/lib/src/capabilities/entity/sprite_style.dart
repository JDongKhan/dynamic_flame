import 'dart:ui';

/// 宿主主题里的精灵样式：v1 用基础形状（圆 / 圆角矩形 / 三角 / 菱形）绘制，
/// 由基座代码注册为“精灵键 → 样式”的映射；脚本只引用精灵键。
enum SpriteShape { circle, rect, triangle, diamond }

class SpriteStyle {
  final SpriteShape shape;
  final Color color;
  final double width;
  final double height;

  const SpriteStyle({
    required this.shape,
    required this.color,
    required this.width,
    required this.height,
  });

  const SpriteStyle.circle({required double size, required Color color})
      : shape = SpriteShape.circle,
        width = size,
        height = size,
        color = color;

  const SpriteStyle.rect({
    required double width,
    required double height,
    required Color color,
  })  : shape = SpriteShape.rect,
        width = width,
        height = height,
        color = color;

  const SpriteStyle.triangle({
    required double width,
    required double height,
    required Color color,
  })  : shape = SpriteShape.triangle,
        width = width,
        height = height,
        color = color;

  const SpriteStyle.diamond({
    required double width,
    required double height,
    required Color color,
  })  : shape = SpriteShape.diamond,
        width = width,
        height = height,
        color = color;
}