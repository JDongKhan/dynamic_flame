// dynamic_flame generated module — DO NOT EDIT.
// module: scripts/model/entities.js | source: scripts/model/entities.dart
export function clamp(v, lo, hi) {
  if ((v < lo)) {
      return lo;
    }
  if ((v > hi)) {
      return hi;
    }
  return v;
}
export class Bullet {
  constructor(kind, x, y, visual) {
    this.kind = null;
    this.x = null;
    this.y = null;
    this.visual = null;
    this.kind = kind;
    this.x = x;
    this.y = y;
    this.visual = visual;
  }
}
export class Enemy {
  constructor(kind, x, y, hp, speed, phase, visual) {
    this.kind = null;
    this.x = null;
    this.y = null;
    this.hp = null;
    this.speed = null;
    this.phase = null;
    this.visual = null;
    this.kind = kind;
    this.x = x;
    this.y = y;
    this.hp = hp;
    this.speed = speed;
    this.phase = phase;
    this.visual = visual;
  }
}
