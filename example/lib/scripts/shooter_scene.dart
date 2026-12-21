import 'dart:math' as math;

import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart';
import 'package:dynamic_flame_script/flame.dart';

import 'model/config.dart';
import 'model/entities.dart';

/// v1 玩法：全部角色直接由脚本创建为通用 Flame 组件（ShapeComponent）并加入 world。
/// 外观、伤害、血量、轨迹全部来自 `model/config.dart`，随补丁一起热更。
@PatchEntry()
class ShooterScene extends GameScript {
  final List<Bullet> bullets = [];
  final List<Enemy> enemies = [];

  SvgComponent? player;
  double playerX = 240;
  double playerY = 690;
  int score = 0;
  bool gameOver = false;
  double elapsed = 0;
  double spawnTimer = 0;
  double fireCooldown = 0;
  double rngState = 20261219;

  /// 确定性伪随机（逻辑全部在脚本侧，便于回放与调试）。
  double nextRand() {
    rngState = (rngState * 1103515245 + 12345) % 2147483648;
    return rngState / 2147483648;
  }

  @override
  void onLoad() {
    if (restored) {
      return;
    }
    startFresh();
  }

  void startFresh() {
    final spec = GameConfig.player;
    playerX = View.width / 2;
    playerY = View.height - 110;
    // 玩家使用 flame_svg 的 SvgComponent（宿主预加载并注册同名工厂）：
    // 资源名与尺寸都在热更配置里，原生 Dart 与 JS 翻译脚本写法完全一致。
    final visual = SvgComponent(
      filename: spec.svg,
      x: playerX,
      y: playerY,
      width: spec.visual.width,
      height: spec.visual.height,
      priority: 3,
    );
    player = visual;
    world.add(visual);
    bullets.clear();
    enemies.clear();
    score = 0;
    gameOver = false;
    elapsed = 0;
    spawnTimer = 0;
    fireCooldown = 0;
    rngState = 20261219;
    Hud.setScore(0);
    Hud.setGameOver(false);
    Hud.setMessage('方向键/WASD 移动，自动射击');
  }

  void spawnEnemy() {
    final spec = GameConfig.nextEnemySpec(nextRand());
    final x = 30 + nextRand() * (View.width - 60);
    final speed =
        spec.speedBase + elapsed * spec.speedGrowth + nextRand() * spec.speedJitter;
    final phase = nextRand() * math.pi * 2;
    final visual = ShapeComponent(
      shape: spec.visual.shape,
      color: spec.visual.color,
      x: x,
      y: -24,
      width: spec.visual.width,
      height: spec.visual.height,
      priority: 1,
    );
    world.add(visual);
    enemies.add(Enemy(spec.kind, x, -24, spec.hp, speed, phase, visual));
  }

  void fire() {
    for (int i = 0; i < GameConfig.firePattern.length; i++) {
      final kind = GameConfig.firePattern[i];
      final spec = GameConfig.bulletSpecOf(kind);
      final offset = (i - (GameConfig.firePattern.length - 1) / 2) * 18;
      final bx = playerX + offset;
      final by = playerY - 28;
      final visual = ShapeComponent(
        shape: spec.visual.shape,
        color: spec.visual.color,
        x: bx,
        y: by,
        width: spec.visual.width,
        height: spec.visual.height,
        priority: 2,
      );
      world.add(visual);
      bullets.add(Bullet(kind, bx, by, visual));
    }
  }

  void removeBulletAt(int index) {
    bullets[index].visual.removeFromParent();
    bullets.removeAt(index);
  }

  void removeEnemyAt(int index) {
    enemies[index].visual.removeFromParent();
    enemies.removeAt(index);
  }

  void restart() {
    for (int i = enemies.length - 1; i >= 0; i--) {
      enemies[i].visual.removeFromParent();
    }
    for (int i = bullets.length - 1; i >= 0; i--) {
      bullets[i].visual.removeFromParent();
    }
    final current = player;
    if (current != null) {
      current.removeFromParent();
    }
    player = null;
    startFresh();
  }

  @override
  void update(double dt) {
    final p = player;
    if (p == null) {
      return;
    }
    if (gameOver) {
      if (Input.isKeyTapped('Space') || Input.pointerDown) {
        restart();
      }
      return;
    }
    elapsed += dt;

    // 1. 玩家移动（速度来自热更配置）
    final pSpec = GameConfig.player;
    playerX = clamp(
      playerX + Input.axisX * pSpec.speed * dt,
      24,
      View.width - 24,
    );
    playerY = clamp(
      playerY + Input.axisY * pSpec.speed * dt,
      40,
      View.height - 30,
    );
    p.moveTo(playerX, playerY);

    // 2. 自动射击（弹种与射速来自热更配置）
    fireCooldown -= dt;
    if (fireCooldown <= 0) {
      fire();
      fireCooldown = pSpec.fireInterval;
    }

    // 3. 刷怪（种类与概率来自热更配置）
    spawnTimer -= dt;
    if (spawnTimer <= 0) {
      spawnEnemy();
      spawnTimer = math.max(0.28, 0.85 - elapsed * 0.012);
    }

    // 4. 子弹前进（轨迹 / 速度来自弹种配置）
    for (int i = bullets.length - 1; i >= 0; i--) {
      final b = bullets[i];
      final bSpec = GameConfig.bulletSpecOf(b.kind);
      b.y -= bSpec.speed * dt;
      if (b.y < -40) {
        removeBulletAt(i);
      } else {
        b.visual.moveTo(b.x, b.y);
      }
    }

    // 5. 敌人前进 + 轨迹（轨迹种类与参数来自敌人配置，已有敌人热更后立即生效）
    for (int i = enemies.length - 1; i >= 0; i--) {
      final e = enemies[i];
      final eSpec = GameConfig.enemySpecOf(e.kind);
      e.y += e.speed * dt;
      if (eSpec.trajectory == 'zigzag') {
        e.x = clamp(
          e.x +
              math.cos(elapsed * eSpec.swayFreq * 1.8 + e.phase) *
                  eSpec.swayAmp *
                  1.4 *
                  dt,
          20,
          View.width - 20,
        );
      } else {
        e.x = clamp(
          e.x +
              math.sin(elapsed * eSpec.swayFreq + e.phase) *
                  eSpec.swayAmp *
                  dt,
          20,
          View.width - 20,
        );
      }
      if (e.y > View.height + 30) {
        removeEnemyAt(i);
      } else {
        e.visual.moveTo(e.x, e.y);
      }
    }

    // 6. 碰撞：子弹 × 敌人（按弹种伤害扣血，按敌人配置计分）
    int gained = 0;
    for (int i = bullets.length - 1; i >= 0; i--) {
      final b = bullets[i];
      final bSpec = GameConfig.bulletSpecOf(b.kind);
      for (int j = enemies.length - 1; j >= 0; j--) {
        final e = enemies[j];
        final eSpec = GameConfig.enemySpecOf(e.kind);
        final dx = b.x - e.x;
        final dy = b.y - e.y;
        final hit = bSpec.radius + eSpec.radius;
        if (dx * dx + dy * dy < hit * hit) {
          e.hp -= bSpec.damage;
          removeBulletAt(i);
          if (e.hp <= 0) {
            gained += eSpec.score;
            removeEnemyAt(j);
          }
          break;
        }
      }
    }
    if (gained > 0) {
      score += gained;
      Hud.setScore(score);
    }

    // 7. 碰撞：敌人 × 玩家 → 游戏结束
    for (int j = enemies.length - 1; j >= 0; j--) {
      final e = enemies[j];
      final eSpec = GameConfig.enemySpecOf(e.kind);
      final dx = e.x - playerX;
      final dy = e.y - playerY;
      final hit = pSpec.radius + eSpec.radius;
      if (dx * dx + dy * dy < hit * hit) {
        gameOver = true;
        p.setAngle(math.pi / 2);
        Hud.setGameOver(true);
        Hud.setMessage('游戏结束：得分 $score，按 空格 / 点击 重新开始');
        break;
      }
    }
  }
}
