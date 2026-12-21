import 'package:dynamic_flame_script/flame.dart';

/// 子弹记录：行为在 ShooterScene 中按 `kind` 从热更配置读取，快照只保存数据与
/// 宿主组件代理（代理以 `$ref` 序列化，热切换后仍指向同一个真实 Flame 组件）。
class Bullet {
  final String kind;
  double x;
  double y;
  final ShapeComponent visual;

  Bullet(this.kind, this.x, this.y, this.visual);
}

/// 敌人记录：血量 / 轨迹种类都来自热更配置，已有敌人热切换后沿用同一组件句柄。
class Enemy {
  final String kind;
  double x;
  double y;
  double hp;
  final double speed;
  final double phase;
  final ShapeComponent visual;

  Enemy(this.kind, this.x, this.y, this.hp, this.speed, this.phase, this.visual);
}

double clamp(double v, double lo, double hi) {
  if (v < lo) {
    return lo;
  }
  if (v > hi) {
    return hi;
  }
  return v;
}
