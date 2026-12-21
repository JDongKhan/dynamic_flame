// dynamic_flame generated module — DO NOT EDIT.
// module: scripts/shooter_scene.js | source: scripts/shooter_scene.dart
import { ShapeComponent, Vector2, World } from '../flame.js';
import { SvgComponent } from '../packages/flame_svg.js';
import { GameScene, Hud, Input } from '../runtime.js';
import { GameConfig } from './model/config.js';
import { Bullet, Enemy, clamp } from './model/entities.js';
export class ShooterScene extends GameScene {
  constructor() {
    super();
    this.bullets = [];
    this.enemies = [];
    this.player = null;
    this.playerX = 240;
    this.playerY = 690;
    this.score = 0;
    this.gameOver = false;
    this.elapsed = 0;
    this.spawnTimer = 0;
    this.fireCooldown = 0;
    this.rngState = 20261219;
  }
  nextRand() {
    (this.rngState = ((((this.rngState * 1103515245) + 12345)) % 2147483648));
    return (this.rngState / 2147483648);
  }
  onLoad() {
    if (this.restored) {
          return;
        }
    this.startFresh();
  }
  startFresh() {
    let spec = GameConfig.player;
    (this.playerX = (this.size.x / 2));
    (this.playerY = (this.size.y - 110));
    let visual = new SvgComponent({"filename": spec.svg, "x": this.playerX, "y": this.playerY, "width": (spec.visual).width, "height": (spec.visual).height, "priority": 3});
    (this.player = visual);
    this.world.add(visual);
    ((this.bullets).length = 0);
    ((this.enemies).length = 0);
    (this.score = 0);
    (this.gameOver = false);
    (this.elapsed = 0);
    (this.spawnTimer = 0);
    (this.fireCooldown = 0);
    (this.rngState = 20261219);
    Hud.setScore(0);
    Hud.setGameOver(false);
    Hud.setMessage("方向键/WASD 移动，自动射击");
  }
  spawnEnemy() {
    let spec = GameConfig.nextEnemySpec(this.nextRand());
    let x = (30 + (this.nextRand() * ((this.size.x - 60))));
    let speed = ((spec.speedBase + (this.elapsed * spec.speedGrowth)) + (this.nextRand() * spec.speedJitter));
    let phase = ((this.nextRand() * Math.PI) * 2);
    let visual = new ShapeComponent({"shape": (spec.visual).shape, "color": (spec.visual).color, "x": x, "y": (-24), "width": (spec.visual).width, "height": (spec.visual).height, "priority": 1});
    this.world.add(visual);
    (this.enemies).push(new Enemy(spec.kind, x, (-24), spec.hp, speed, phase, visual));
  }
  fire() {
    for (let i = 0; (i < (GameConfig.firePattern).length); (i++)) {
          let kind = (GameConfig.firePattern)[i];
          let spec = GameConfig.bulletSpecOf(kind);
          let offset = (((i - ((((GameConfig.firePattern).length - 1)) / 2))) * 18);
          let bx = (this.playerX + offset);
          let by = (this.playerY - 28);
          let visual = new ShapeComponent({"shape": (spec.visual).shape, "color": (spec.visual).color, "x": bx, "y": by, "width": (spec.visual).width, "height": (spec.visual).height, "priority": 2});
          this.world.add(visual);
          (this.bullets).push(new Bullet(kind, bx, by, visual));
        }
  }
  removeBulletAt(index) {
    (((this.bullets)[index]).visual).removeFromParent();
    __df.listRemoveAt((this.bullets), index);
  }
  removeEnemyAt(index) {
    (((this.enemies)[index]).visual).removeFromParent();
    __df.listRemoveAt((this.enemies), index);
  }
  restart() {
    for (let i = (this.enemies.length - 1); (i >= 0); (i--)) {
          (((this.enemies)[i]).visual).removeFromParent();
        }
    for (let i = (this.bullets.length - 1); (i >= 0); (i--)) {
          (((this.bullets)[i]).visual).removeFromParent();
        }
    let current = this.player;
    if ((current != null)) {
          (current).removeFromParent();
        }
    (this.player = null);
    this.startFresh();
  }
  update(dt) {
    let p = this.player;
    if ((p == null)) {
          return;
        }
    if (this.gameOver) {
          if ((Input.isKeyTapped("Space") || Input.pointerDown)) {
                  this.restart();
                }
          return;
        }
    (this.elapsed += dt);
    let pSpec = GameConfig.player;
    (this.playerX = clamp((this.playerX + ((Input.axisX * pSpec.speed) * dt)), 24, (this.size.x - 24)));
    (this.playerY = clamp((this.playerY + ((Input.axisY * pSpec.speed) * dt)), 40, (this.size.y - 30)));
    (p).moveTo(this.playerX, this.playerY);
    (this.fireCooldown -= dt);
    if ((this.fireCooldown <= 0)) {
          this.fire();
          (this.fireCooldown = pSpec.fireInterval);
        }
    (this.spawnTimer -= dt);
    if ((this.spawnTimer <= 0)) {
          this.spawnEnemy();
          (this.spawnTimer = Math.max(0.28, (0.85 - (this.elapsed * 0.012))));
        }
    for (let i = (this.bullets.length - 1); (i >= 0); (i--)) {
          let b = (this.bullets)[i];
          let bSpec = GameConfig.bulletSpecOf(b.kind);
          (b.y -= (bSpec.speed * dt));
          if ((b.y < (-40))) {
                  this.removeBulletAt(i);
                } else {
                  (b.visual).moveTo(b.x, b.y);
                }
        }
    for (let i = (this.enemies.length - 1); (i >= 0); (i--)) {
          let e = (this.enemies)[i];
          let eSpec = GameConfig.enemySpecOf(e.kind);
          (e.y += (e.speed * dt));
          if ((eSpec.trajectory == "zigzag")) {
                  (e.x = clamp((e.x + (((Math.cos((((this.elapsed * eSpec.swayFreq) * 1.8) + e.phase)) * eSpec.swayAmp) * 1.4) * dt)), 20, (this.size.x - 20)));
                } else {
                  (e.x = clamp((e.x + ((Math.sin(((this.elapsed * eSpec.swayFreq) + e.phase)) * eSpec.swayAmp) * dt)), 20, (this.size.x - 20)));
                }
          if ((e.y > (this.size.y + 30))) {
                  this.removeEnemyAt(i);
                } else {
                  (e.visual).moveTo(e.x, e.y);
                }
        }
    let gained = 0;
    for (let i = (this.bullets.length - 1); (i >= 0); (i--)) {
          let b = (this.bullets)[i];
          let bSpec = GameConfig.bulletSpecOf(b.kind);
          for (let j = (this.enemies.length - 1); (j >= 0); (j--)) {
                  let e = (this.enemies)[j];
                  let eSpec = GameConfig.enemySpecOf(e.kind);
                  let dx = (b.x - e.x);
                  let dy = (b.y - e.y);
                  let hit = (bSpec.radius + eSpec.radius);
                  if ((((dx * dx) + (dy * dy)) < (hit * hit))) {
                            (e.hp -= bSpec.damage);
                            this.removeBulletAt(i);
                            if ((e.hp <= 0)) {
                                        (gained += eSpec.score);
                                        this.removeEnemyAt(j);
                                      }
                            break;
                          }
                }
        }
    if ((gained > 0)) {
          (this.score += gained);
          Hud.setScore(this.score);
        }
    for (let j = (this.enemies.length - 1); (j >= 0); (j--)) {
          let e = (this.enemies)[j];
          let eSpec = GameConfig.enemySpecOf(e.kind);
          let dx = (e.x - this.playerX);
          let dy = (e.y - this.playerY);
          let hit = (pSpec.radius + eSpec.radius);
          if ((((dx * dx) + (dy * dy)) < (hit * hit))) {
                  (this.gameOver = true);
                  (p).setAngle((Math.PI / 2));
                  Hud.setGameOver(true);
                  Hud.setMessage(("游戏结束：得分 " + (this.score) + "，按 空格 / 点击 重新开始"));
                  break;
                }
        }
  }
}
