// dynamic_flame generated module — DO NOT EDIT.
// module: scripts/model/config.js | source: scripts/model/config.dart
export class VisualSpec {
  constructor(shape, color, width, height) {
    this.shape = null;
    this.color = null;
    this.width = null;
    this.height = null;
    this.shape = shape;
    this.color = color;
    this.width = width;
    this.height = height;
  }
}
export class PlayerSpec {
  constructor(visual, speed, radius, fireInterval, svg) {
    this.visual = null;
    this.speed = null;
    this.radius = null;
    this.fireInterval = null;
    this.svg = null;
    this.visual = visual;
    this.speed = speed;
    this.radius = radius;
    this.fireInterval = fireInterval;
    this.svg = svg;
  }
}
export class BulletSpec {
  constructor(kind, damage, speed, radius, visual) {
    this.kind = null;
    this.damage = null;
    this.speed = null;
    this.radius = null;
    this.visual = null;
    this.kind = kind;
    this.damage = damage;
    this.speed = speed;
    this.radius = radius;
    this.visual = visual;
  }
}
export class EnemySpec {
  constructor(kind, hp, speedBase, speedGrowth, speedJitter, trajectory, swayAmp, swayFreq, radius, score, visual) {
    this.kind = null;
    this.hp = null;
    this.speedBase = null;
    this.speedGrowth = null;
    this.speedJitter = null;
    this.trajectory = null;
    this.swayAmp = null;
    this.swayFreq = null;
    this.radius = null;
    this.score = null;
    this.visual = null;
    this.kind = kind;
    this.hp = hp;
    this.speedBase = speedBase;
    this.speedGrowth = speedGrowth;
    this.speedJitter = speedJitter;
    this.trajectory = trajectory;
    this.swayAmp = swayAmp;
    this.swayFreq = swayFreq;
    this.radius = radius;
    this.score = score;
    this.visual = visual;
  }
}
export class GameConfig {
  static player = new PlayerSpec(new VisualSpec("svg", 4281655807, 44, 46), 340, 24, 0.2, "player.svg");
  static firePattern = ["normal"];
  static bulletSpecs = [new BulletSpec("normal", 10, 560, 7, new VisualSpec("rect", 4294959206, 8, 18))];
  static enemySpecs = [new EnemySpec("drone", 10, 110, 7, 50, "sine", 46, 2.4, 26, 10, new VisualSpec("circle", 4294924910, 30, 30))];
  constructor() {}
  static bulletSpecOf(kind) {
    for (const s of GameConfig.bulletSpecs) {
          if ((s.kind == kind)) {
                  return s;
                }
        }
    return (GameConfig.bulletSpecs)[0];
  }
  static enemySpecOf(kind) {
    for (const s of GameConfig.enemySpecs) {
          if ((s.kind == kind)) {
                  return s;
                }
        }
    return (GameConfig.enemySpecs)[0];
  }
  static nextEnemySpec(roll) {
    return (GameConfig.enemySpecs)[0];
  }
}
