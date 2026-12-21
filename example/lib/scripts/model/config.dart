/// 玩法配置（会被翻译成独立 ES 模块，随补丁热更）。
///
/// 这里只放数据：角色 / 子弹 / 敌人外观、伤害、血量、速度、轨迹类型与参数。
/// 引擎只认识通用绘制图元（circle / rect / triangle / diamond），不认识任何
/// “精灵键”；新增一种子弹或敌人只需要改本文件里的配置即可。

class VisualSpec {
  final String shape;
  final int color;
  final double width;
  final double height;

  VisualSpec(this.shape, this.color, this.width, this.height);
}

class PlayerSpec {
  final VisualSpec visual;
  final double speed;
  final double radius;
  final double fireInterval;

  /// 预加载的 SVG 资源名（宿主通过 `registerFlameSvgTypes` 注册）。
  final String svg;

  PlayerSpec(this.visual, this.speed, this.radius, this.fireInterval, this.svg);
}

class BulletSpec {
  final String kind;
  final double damage;
  final double speed;
  final double radius;
  final VisualSpec visual;

  BulletSpec(this.kind, this.damage, this.speed, this.radius, this.visual);
}

class EnemySpec {
  final String kind;
  final double hp;
  final double speedBase;
  final double speedGrowth;
  final double speedJitter;
  final String trajectory;
  final double swayAmp;
  final double swayFreq;
  final double radius;
  final int score;
  final VisualSpec visual;

  EnemySpec(
    this.kind,
    this.hp,
    this.speedBase,
    this.speedGrowth,
    this.speedJitter,
    this.trajectory,
    this.swayAmp,
    this.swayFreq,
    this.radius,
    this.score,
    this.visual,
  );
}

class GameConfig {
  static final PlayerSpec player = PlayerSpec(
    VisualSpec('svg', 0xFF34E1FF, 44, 46),
    340,
    24,
    0.2,
    'player.svg',
  );

  static final List<String> firePattern = ['normal'];

  static final List<BulletSpec> bulletSpecs = [
    BulletSpec('normal', 10, 560, 7, VisualSpec('rect', 0xFFFFE066, 8, 18)),
  ];

  static final List<EnemySpec> enemySpecs = [
    EnemySpec(
      'drone',
      10,
      110,
      7,
      50,
      'sine',
      46,
      2.4,
      26,
      10,
      VisualSpec('circle', 0xFFFF5A6E, 30, 30),
    ),
  ];

  static BulletSpec bulletSpecOf(String kind) {
    for (final s in bulletSpecs) {
      if (s.kind == kind) {
        return s;
      }
    }
    return bulletSpecs[0];
  }

  static EnemySpec enemySpecOf(String kind) {
    for (final s in enemySpecs) {
      if (s.kind == kind) {
        return s;
      }
    }
    return enemySpecs[0];
  }

  static EnemySpec nextEnemySpec(double roll) {
    return enemySpecs[0];
  }
}
