# dynamic_flame

基于 [Flame](https://flame-engine.org/) 的 **游戏玩法逻辑热更新框架**（v1：JS 脚本版），设计原则沿用 [dynamic_flutter](https://github.com/JDongKhan/dynamic_flutter)：

- **1:1 翻译**：玩法逻辑用普通 Dart 写，`dynamic_flame_generator` 把它一比一翻译成**同名 JS 类**（类名、字段、方法、语句原样），发布为可下载的补丁包；渲染管线、游戏循环、通用 Flame 对象访问（world / 组件 / 输入 / HUD）留在 Flutter + Flame 宿主，玩法、角色配置、外观参数与轨迹逻辑全部随补丁热更，宿主基座长期不变。
- **模块组织与 dynamic_flutter 一致**：一个 Dart 源文件 = 一个同名 ES module（镜像目录），跨文件用 Dart 原生 `import` / `import ... as p` / `export '...';` 关联，翻译后分别对应相对路径 `import { A } from './rel.js'`、`import * as p`、`export { A } from` 桶文件；能力类按归属由补丁根 `flame.js`（Flame 对象代理）与 `runtime.js`（可热更运行时支撑代码 + `GameScene` 等自定义框架类）导出。
- **同一个类，两种运行方式**：通用能力（`Input` / `Hud` / `View`）、Flame 命令式对象代理（`World` / `Component` / `PositionComponent` / `ShapeComponent` / `Vector2` / `CameraComponent` / `Viewfinder` / `Viewport`）以及 `@PatchEntry` 脚本类都是普通 Dart 类——既可以在 Dart 原生侧直接运行（`DynamicFlameGame(runtime: NativeSceneRuntime(...))`，走同一套宿主能力），也可以翻译成 JS 被热更新动态加载。两者行为一致（`example/test/example_flow_test.dart` 有原生 vs JS 60 帧一致性回归）。
- **命令式 Flame 对象映射（引擎只暴露通用对象访问）**：玩法直接操作 `world` 与组件，宿主不再内置 `kSpriteTheme` / 精灵键表。角色外观由热更脚本里的配置驱动：玩家在示例中直接使用 `SvgComponent(filename: 'player.svg', ...)`（资源由宿主启动前预加载并注册工厂），敌/弹使用 `ShapeComponent(shape: ..., color: ..., width: ..., height: ...)`（圆/圆角矩形/三角/菱形等通用绘制图元）；新增敌人/子弹类型、不同伤害、不同轨迹只需要改补丁里的配置和逻辑。通用跨端对象关联沿用在 dynamic_flutter 的 `HandleObject / HandleRegistry / HandleKind` 设计上：任何需要两端关联的对象（内置的 Flame 对象为 `kind='flame'`，未来业务对象可注册自己的 kind）在 JS 侧继承 `__df.HandleObject`（Flame 代理为 `__df.FlameProxy` 子类），实例只持宿主句柄 `__h`，统一用 `__memberCall/__memberGet/__memberSet` 分派；Dart 侧通用 `HandleRegistry` 维护 `(kind, type, target)` ↔ 句柄双向映射，通道统一为 `Handle.create/call/get/set`，`FlameProxyRegistry extends HandleRegistry` 作为 `flame` kind 的宿主处理器（`flameCreate/flameCall/flameGet/flameSet` 保留兼容），返回值按类型还原成代理类；非 Flame 对象只需 Dart 侧 `registerHandleType(decoder)` + `HandleRegistry.registerKind(HandleKind(...))`、JS 侧继承 `__df.HandleObject` 并 `__df.handles.register(type, cls)` 即可接入。`flame_svg` 等外部组件包通过 `game.flameRegistry.registerType(...)` 注册工厂即可接入（核心不硬依赖）；其 JS 代理（如 `SvgComponent`）由宿主工程放在 `example/js/flame_svg.js`，构建时原样拷贝到补丁 `packages/flame_svg.js`。
- **只有 3 个注解**，命名与 dynamic_flutter 完全一致：`@PatchEntry([name])`、`@PatchIgnore()`、`@HostInjected([name])`（类 = 对象代理类，实例 getter = `GameScene.world`，方法/函数 = 宿主通道）。
- **热更新**：拉取并校验新补丁（协议版本 + sha256）→ 取旧脚本字段快照 → 新脚本回填快照、`restored = true` 并调用 `onLoad()` / `onMount()` → 成功才切换（失败保持旧版本继续运行）→ 脚本创建的 Flame 组件以 `$ref` 句柄保留，已有敌人的血量/位置和角色进度全部保留，伤害/轨迹/配置从新补丁配置读取。

> 状态：v1（JS 后端）已完整跑通：注解 / 双用脚本 API / 模块化翻译器 + CLI / 多模块运行时（协议 1.1）/ Flame 宿主与视图 / 示例游戏（v1→v2 热切换演示，模型拆分到 `model/entities.dart` 演示跨文件 import）/ 测试 / 文档。Lua 后端暂缓，协议与能力模块设计已为其预留。

## 目录结构

| 路径 | 作用 |
| --- | --- |
| `packages/dynamic_flame_annotations` | 3 个注解：`@PatchEntry([name])`、`@PatchIgnore()`、`@HostInjected([name])` |
| `packages/dynamic_flame_script` | 双用脚本 API（原生可执行 + 可翻译）：`GameScene`、`Input`、`Hud`、`View`，以及通用跨端对象基类 `HandleObject`（类型解码 `registerHandleType/decodeHandleValue`）、宿主能力绑定 `FlameNative` / `FlameNativeHost`（含通用 `handleCreate/handleCall/handleGet/handleSet`）；`flame.dart` 提供 Flame 命令式对象代理（`World` / `Component` / `PositionComponent` / `ShapeComponent` / `Vector2` / `CameraComponent` / `Viewfinder` / `Viewport`，三方的 `SvgComponent` 由 `example/js/flame_svg.js` 提供）；`GameScene` 同时暴露 `FlameGame` 常用能力（`world` / `camera` / `size` / `add` / `addAll` / `remove` / `removeAll` / `children`）；旧 `Stage` 仅保留兼容 |
| `packages/dynamic_flame_generator` | 构建期：Dart→JS 模块化翻译器（一源文件一 ES module）+ 补丁构建 CLI（`bin/build_patch.dart`）；产物目录与 zip 打包，`--js` 把宿主 `js/**.js` 原样拷贝为 `packages/**.js` |
| `packages/dynamic_flame` | 运行时：`DynamicFlameGame` Flame 宿主外壳 + 抽象运行时生命周期 `DynamicFlameRuntime`（`ScriptPatchRuntime` JS 热更 / `NativeSceneRuntime` Dart 原生）；补丁清单（协议 1.1，`modules[]`）/校验、ES module 加载器 `ScriptModuleLoader`、JS 稳定核心 bootstrap（只保留 `_app_host_` / `_module` 注册表与共享 `_state`）、JS 引擎与会话、宿主方法桥 `HostBridge`、通用对象注册表 `HandleRegistry / HandleKind / HandleEntry` 与能力通道 `registerHandleChannels`（`Handle.*` + `Game.*`）、Flame 对象代理注册表 `FlameProxyRegistry extends HandleRegistry`、`NativeSceneRunner`、`DynamicFlameView`；`ScriptPatchRuntime` 启动先轻量检查更新（无更新直接用本地缓存启动、有更新才下载整包、检查异常跳过并提示）、运行期轮询与本地缓存回退 |
| `example` | 示例游戏：Flame 射击游戏（480×800 逻辑视口，形状组件 + `SvgComponent` 玩家）；外观/伤害/血量/轨迹全部在 `lib/scripts/model/config.dart` 配置并随补丁热更；`example/js/flame_svg.js` 为宿主维护的三方库 JS；`example/lib` 对应唯一的 `example/patch/` 目录并打成 `example/patch.zip`；本地 Dart 补丁服务 `example/tool/patch_server.dart`（默认 8765 端口）下发 zip，App 默认轮询拉取热更并带本地缓存离线回退；仓库根 `run_demo.sh` 一键跑完整流程 |
| `docs/architecture.md` | 架构设计、补丁格式、热切换算法、宿主通道与能力清单、已知限制 |
| `docs/dart2js-rules.md` | Dart 子集 → JS 翻译规则手册（唯一语法真相）+ 状态快照契约 |

## 快速开始（示例游戏）

环境：Flutter 3.41+ / Dart 3.11+（macOS 桌面运行；`example/macos` 部署目标 12.0）。

```bash
# 1) 在仓库根解析依赖（Dart pub workspace）
flutter pub get

# 一键流程（构建补丁 + 检查/清理 8765 端口占用 + 启动补丁服务 + 启动 demo）
./run_demo.sh

# 或分步执行：
# 2) 生成示例补丁：example/lib/ → example/patch/ + example/patch.zip
./example/tool/build_patches.sh

# 3) 启动本地补丁服务（默认 8765 端口，下发 example/patch.zip）
dart run example/tool/patch_server.dart

# 4) 运行 demo（默认从 http://127.0.0.1:8765/patch/dynamic_flame_example.zip 拉取并每秒轮询）
cd example && flutter run -d macos
#    可用 --dart-define=DF_PATCH_URL=<url> 覆盖接口，或 DF_PATCH_DIR=<dir> 改为轮询本地目录
#    可用 DF_PORT=8766 ./run_demo.sh 换端口（脚本会先结束该端口占用进程再启动服务）
```

启动流程是「启动检查更新」：App 先把当前有效补丁原子写入 ApplicationSupport 下的 `dynamic_flame_patch_cache/latest_patch.zip`；下次启动时先读本地缓存并只轻量请求与 zip 同目录的 `manifest.json`（不下载整包资源）：
- `buildId` 一致（无更新）：跳过资源下载，直接用本地缓存启动；
- 有新版本或首次启动：才下载 `patch.zip`、校验并切换到新版本，成功后覆盖缓存；
- 检查更新异常（断网/服务未启动/HTTP 错误等）：跳过更新并提示「检查更新异常（已跳过更新）」，有本地缓存则继续用缓存启动，不显示红色错误；服务恢复后热切换并刷新缓存。

热更新演示（通过接口下发 zip）：

```bash
# 应用运行中，修改 example/lib/scripts 下任意脚本（如 model/config.dart 里的弹种/伤害，
# 或 shooter_scene.dart 的 HUD 文案），然后重新构建；
# 服务端每次请求直接读磁盘上的最新 example/patch.zip，无需重启：
./example/tool/build_patches.sh
```

约 1 秒后画面上会自动热切换到新补丁：底部状态条显示新的 buildId 与「热更 1 次」，**当前分数、子弹、敌人、玩家位置全部保留**。`example/test` 里的 v2 热更用例会在测试时从 `lib/scripts` 临时派生脚本并真实构建 zip，不再保留 `fixtures` 目录。

操作：方向键 / WASD 移动，自动射击；被敌人撞到后按 空格或点击屏幕 重新开始。

## 写一个脚本（1:1 的 Dart）

```dart
import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart';
import 'package:dynamic_flame_script/flame.dart';
import 'model/config.dart';

@PatchEntry() // 脚本 id 缺省 = 类名 snake_case：ShooterScene → shooter_scene
class ShooterScene extends GameScene {
  ShapeComponent? player;
  int score = 0;

  @override
  void onLoad() {
    if (restored) return; // 运行时在恢复快照后置 restored = true
    final spec = GameConfig.player; // 外观/速度都来自可热更配置
    final p = ShapeComponent(
      shape: spec.visual.shape,
      color: spec.visual.color,
      x: View.width / 2,
      y: View.height - 110,
      width: spec.visual.width,
      height: spec.visual.height,
    );
    world.add(p);
    player = p;
    Hud.setMessage('方向键/WASD 移动');
  }

  @override
  void update(double dt) { // dt 单位为秒，与 FlameGame.update 一致
    final p = player;
    if (p == null) return;
    p.moveTo(p.x + Input.axisX * 340 * dt, p.y);
    score += Input.isKeyTapped('Space') ? 1 : 0;
    Hud.setScore(score);
  }
}
```

`GameScene` 生命周期与 Flame 的 `FlameGame` 对齐：`onLoad()` → `onMount()` → `update(double dt)`（dt 为秒）→ `onRemove()` → `onDispose()`；热更恢复时宿主在 `onLoad()` 前把 `restored` 设为 `true`（该字段不进入快照）。

`GameScene` 同时把 `FlameGame` 的常用对外能力转交给脚本，原有 FlameGame 写法基本只需改继承：

- `world`：当前游戏世界（`World` 代理）。
- `camera`：当前游戏主相机（`CameraComponent` 代理），支持 `camera.follow(target, maxSpeed: ...)`、`camera.stop()`、`camera.moveTo(point, speed: ...)`、`camera.moveBy(offset, speed: ...)`。
- `camera.viewfinder`（`Viewfinder` 代理）：`position` / `zoom` / `angle` / `visibleGameSize` 读写，以及 `globalToLocal` / `localToGlobal`。
- `camera.viewport`（`Viewport` 代理）：`size` / `virtualSize` / `position` 与坐标转换。
- `size`：游戏逻辑视口尺寸（`Vector2` 代理），可读写 `x` / `y`，支持 `setValues` / `setFrom` / `setZero` / `clone` / `add` / `subtract` / `scaled`。
- `add(component)` / `addAll(components)` / `remove(component)` / `removeAll(components)` / `children`：与 `FlameGame` 一样作用于游戏根节点；只想加入世界时继续用 `world.add(...)`。

示例 `ShooterScene` 已改用 `size.x` / `size.y` 计算边界（不再依赖 `View.width/height`），原生 Dart 与 JS 热更两条路径共用同一份代码。

这段代码**就是普通 Dart**：原生侧可以把 `ShooterScene()` 包进 `NativeSceneRuntime` 交给 `DynamicFlameGame(runtime: ...)`（或 `NativeSceneRunner`）驱动；同时它会被翻译成同名 JS 类 `ShooterScene extends GameScene`，在 JS 里执行同样的语句。

### Flame 对象代理（命令式逻辑 / flame_svg）

直接操作 Flame `World` / 组件时使用 `import 'package:dynamic_flame_script/flame.dart';`。通用形状组件 `ShapeComponent` 的绘制图元与参数全部来自脚本配置：

```dart
import 'package:dynamic_flame_script/flame.dart';

// Dart 原生与 JS 翻译共用同一份写法：
final p = PositionComponent(x: 40, y: 60, width: 32, height: 32);
world.add(p);
p.moveTo(100, 120);
p.angle = 0.5;

final hero = ShapeComponent(
  shape: 'diamond', color: 0xFFC77DFF, x: 40, y: 60,
  width: 26, height: 26, alpha: 1,
);
world.add(hero);
hero.alpha = 0.5;

// 示例玩家就使用 SvgComponent：资源名与尺寸来自热更配置，宿主启动前预加载
final svg = SvgComponent(filename: 'player.svg', x: 10, y: 10, width: 44, height: 46);
world.add(svg);
svg.moveTo(100, 120);
svg.setAngle(0.2);
```

**热更外观、伤害与轨迹**：配置和逻辑都写在补丁脚本里（示例 `example/lib/scripts/model/config.dart` 的 `GameConfig` + `shooter_scene.dart`）：

```dart
class GameConfig {
  static final List<BulletSpec> bulletSpecs = [
    BulletSpec('normal', 10, 560, 7, VisualSpec('rect', 0xFFFFE066, 8, 18)),
    BulletSpec('plasma', 20, 700, 8, VisualSpec('rect', 0xFFFF9F43, 10, 26)),
  ];
  // EnemySpec 里包含 hp / trajectory / swayAmp / swayFreq / 外观等
  // 场景碰撞时按 bulletSpecOf(b.kind).damage 扣 e.hp；敌人移动每帧按 enemySpecOf(e.kind) 的轨迹参数计算
}
```

热切换后已有敌人/子弹保留同一真实 Flame 组件句柄，但伤害、血量规则与轨迹参数从新补丁的 `GameConfig` 读取（示例 v2 新增 `plasma` 弹种、`fast` 菱形敌人与 `zigzag` 轨迹，`kSpriteTheme` 已移除）。

- **JS 侧**：生成器把 `@HostInjected` 代理类翻译成 `class PositionComponent extends Component`（继承链末端是 `__df.HandleObject`（Flame 对象经 `kind='flame'` 的 `__df.FlameProxy` 接入，`World` 也继承 `Component` 对齐 Flame）；JS 版 `GameScene` 是手写基线类（不翻译 Dart `GameScene` 源码）。`ScriptPatchRuntime` 激活场景时把宿主上下文一次性传给 JS runtime（`world` / `camera` / `size` 是指向真实 Flame 对象的 `{"$ref": type, "h": handle}` 引用），`_activateScene` 调 `inst.bindHost(host)` 注入实例；`host.world/camera/size` 按需解码为实时代理并缓存，后续属性读写仍经 `Handle.get/set` 落到活对象（不是数值快照，数据始终实时）；`children` / `add` / `addAll` / `remove` / `removeAll` 由 JS 版 `GameScene` 直接经唯一宿主出口 `_app_host_.invoke("Game.*")` 调用宿主，落到真实 `DynamicFlameGame`。脚本里仍是 `world.add(...)` / `camera.viewfinder.zoom = ...` / `size.x` / `add(p)`，翻译成 `this.world.add(...)` / `this.camera.viewfinder.zoom = ...` / `this.size.x` / `this.add(p)`。Dart 原生侧由 `NativeSceneRuntime` / `NativeSceneRunner` 在启动前调用 `GameScene.bindGame(world: ..., camera: ..., size: ...)`，把 `DynamicFlameGame` 的对象代理直接注入原生脚本，无需走宿主通道。代理对象的所有成员访问经基类 `__memberCall/__memberGet/__memberSet`（与 dynamic_flutter `JsHandleObject` 同约定）通过唯一宿主出口发 `Handle.create/call/get/set`，宿主 `HandleRegistry` 按 kind 分派并在真实 `World` / `PositionComponent` 上执行同名操作。对象引用以 `{"$ref": type, "h": handle}` 往返，`wrap` 用 `Object.create(proto)` 包装已有句柄，快照热切时 `decode` 自动还原成新版本的代理类。
- **宿主接入 `flame_svg`**（核心不依赖 `flame_svg`，异步资源先预加载）：

```dart
import 'package:flame_svg/flame_svg.dart';
import 'package:dynamic_flame_example/flame_svg_adapter.dart'; // 示例适配器

// 示例见 example/lib/main.dart：启动前 loadFlameSvgAssets，再注册到当前 game。
final svgs = await loadFlameSvgAssets({'player.svg': 'svg/player.svg'});
registerFlameSvgTypes(game.flameRegistry, svgs); // 脚本里 filename: 'player.svg'
// 等价于：
// game.flameRegistry.registerType('SvgComponent', (args) {
//   final template = svgs[args.text('filename', required: true)]!;
//   return SvgComponent(
//     svg: Svg(template.pictureInfo, pixelRatio: template.pixelRatio), // 每个组件独立 Svg 实例
//     position: Vector2(args.number('x'), args.number('y')),
//     size: Vector2(args.number('width'), args.number('height')),
//     angle: args.number('angle'),
//     priority: args.integer('priority'),
//     anchor: Anchor.center,
//   );
// });
```

内置代理：`world`（`add/remove/children`）、`Component`（`priority / setPriority / removeFromParent`）、`PositionComponent`（`x/y/width/height/angle` 与 `moveTo/resize/setAngle`）、`ShapeComponent`（数据驱动形状 `shape/color/alpha` + 几何参数）。`SvgComponent` 属于三方能力：Dart 代理类保留在 `dynamic_flame_script/flame.dart` 供原生模式与类型检查使用，JS 类在 `example/js/flame_svg.js` 中手写（继承 `PositionComponent`，构造参数 `filename` + 几何参数）。其它组件包同样在宿主侧 `flameRegistry.registerType` 注册工厂，并在 `example/js/` 放同名 JS 类。

多文件组织也完全按 Dart 来（示例里 `example/lib/scripts/model/entities.dart` 就是独立模型文件）：

```dart
// model/entities.dart → 独立模块 model/entities.js（export class Bullet / export function clamp ...）
// shooter_scene.dart
import 'model/entities.dart';
// 生成：import { Bullet, Enemy, clamp } from './model/entities.js';

// 带前缀的 import 生成命名空间导入：
import 'model/entities.dart' as ent;
// 生成：import * as ent from './model/entities.js';  调用处 ent.clamp(...)

// 桶文件：
// model/barrel.dart → export { Bullet, clamp } from './entities.js';
export 'entities.dart';
```

私有（`_` 开头）顶层声明不导出；`@HostInjected` 顶层函数没有 JS 载体，跨文件调用点直接走 `_app_host_.invoke(...)`。模块只支持一行一条的相对 `import` / `export`（`import { A } from`、`import * as p from`、`import './x.js'` 副作用导入、`export { A } from`、`export class/function/let/const/var`），不支持的写法构建期/加载期直接报错。

## 构建补丁

```bash
dart run packages/dynamic_flame_generator/bin/build_patch.dart \
  --src <脚本 Dart 源码目录> --out <补丁产物目录> [--zip <zip 路径>] [--js <三方库 JS 目录>]
```

产物：

```
<out>/
  manifest.json          # protocol 1.1：scripts[] 入口表 + modules[] 全量模块表（path / sha256 / size）
  flame.js               # Flame 框架对象代理（World / Component / PositionComponent / ShapeComponent 等）
  runtime.js             # 可热更运行时支撑（HandleObject / FlameProxy / df.handles / df.flame / 宿主上下文注入 / _activateScene 等）+ 自定义框架类（GameScene / Input / Hud / View / Stage）
  <入口>.js              # 源文件相对路径镜像（.dart → .js），如 shooter_scene.js、scenes/main_scene.js
  <依赖>/<文件>.js       # 入口 import/export 可达的其它源文件，如 model/entities.js
  packages/flame_svg.js  # 宿主 example/js/*.js 原样拷贝（三方库 JS，见下节）
<out>.zip                # 默认产物压缩包（--zip 可改路径），内含 manifest.json + 全部模块
```

`--js <目录>` 指定宿主维护的三方库 JS 目录；不传时若 `<src 的父目录>/js` 存在则自动使用（`example/lib` → `example/js`）。

`PatchBuilder` 默认把 `<out>` 打成同级的 `<out>.zip`（`example/patch` → `example/patch.zip`），`PatchBuildResult` 同时返回 `zipPath / zipSize / zipSha256`。

每个模块是 ES module 文本：公开顶层声明带 `export`，跨文件依赖是相对 `import`，能力类按归属从 `./runtime.js`（`GameScene / Input / Hud / View / Stage`）或 `./flame.js`（`World / Component / PositionComponent / ShapeComponent / Vector2 / CameraComponent / Viewfinder / Viewport`）导入（子目录里的模块自动写成 `../` 路径）；`GameScene.world` 由手写的 JS 版 `GameScene` 实例 getter 提供。运行时把模块改写为脚本模式 IIFE 后按依赖顺序加载，模块命名空间按 `buildId/模块路径` 区分——新版本不会覆盖旧版本的同名模块，热切换失败时旧版本仍可继续运行。`buildId` 是全部入口条目 + 模块内容指纹，变化才触发切换。

### 三方库 JS（宿主维护，如 `flame_svg`）

生成器把补丁根拆成两个模块：`runtime.js` 顶部是可随补丁热更新的运行时支撑代码（`HandleObject` / `FlameProxy` / `df.handles` / `df.flame` / 宿主上下文注入 / 集合原语 / `_activateScene` / `tick` / `snapshot` / `stop`，来自 `dynamic_flame_script` 的 `runtimeSupportJs`），后面是自定义框架类（`GameScene / Input / Hud / View / Stage`，其中 `GameScene` 是手写基线类）；`flame.js` 只放 Flame 框架相关的对象代理类（`World / Component / PositionComponent / ShapeComponent / Vector2 / CameraComponent / Viewfinder / Viewport` 等），两者互不 import。Dart 侧内嵌 JS 只保留稳定核心（`_app_host_`、`_module/_isModuleReady/_onImportReady/_flushImportFixups`、共享 `_state.scene`）；`runtime.js` 先于入口与 `flame.js` 加载，同一 `buildId` 由模块注册表保证只执行一次（防重），新 `buildId` 可整体升级运行时实现，且共享 `_state.scene` 与代理类表保证加载失败时旧版本继续运行。像 `SvgComponent` 这种三方能力，JS 类由宿主工程放在 `example/js/` 下维护，和 dynamic_flutter 的约定一致：

```text
example/js/flame_svg.js
  export class SvgComponent extends PositionComponent { ... }
  __df.flame.register("SvgComponent", SvgComponent);
  （import { PositionComponent } from '../flame.js';）
        │ 构建时原样拷贝
        ▼
example/patch/packages/flame_svg.js
        ▲
scripts/shooter_scene.js: import { SvgComponent } from '../packages/flame_svg.js';
```

- 文件名即模块名：`js/flame_svg.js` → `patch/packages/flame_svg.js`（支持子目录 `js/foo/bar.js` → `patch/packages/foo/bar.js`），内容逐字节原样拷贝，不经过翻译器；
- 构建器扫描 `js/` 下所有 `export class <Name>`，只要脚本引用了同名 Dart 代理类（如 `dynamic_flame_script/flame.dart` 的 `SvgComponent`），翻译产物就改为 `import { <Name> } from '<相对路径>/packages/<file>.js'`，不再把该类发射进 `flame.js`；`flame.js` 仍沿父类链提供它依赖的 `PositionComponent` 等 Flame 代理；
- 三方 JS 是普通 ES module，自身按相对路径 `import { PositionComponent } from '../flame.js'`，并负责 `__df.flame.register('SvgComponent', ...)`（宿主返回对象还原代理实例时按类型查表）；
- 三方 JS 也会进入 `manifest.modules` 与 zip，内容变化会改变 `buildId`，可随补丁一起热更；Dart 侧代理类（`SvgComponent`）仍保留给原生模式和脚本类型检查，JS 侧则由宿主手写实现；
- `AssetPatchSource` 模式下新增 `patch/packages/` 等目录时，记得同步在 `example/pubspec.yaml` 的 `flutter.assets` 里声明（示例已声明 `patch/packages/`）。
- 其它三方组件同理：在 `example/js/` 放 `<lib>.js` 导出同名类，并在宿主侧 `game.flameRegistry.registerType(...)` 注册工厂即可。

## 在宿主里接入

```dart
// JS 热更运行时：所有补丁 / JS 引擎 / 热切换逻辑封装在 ScriptPatchRuntime 内
final runtime = ScriptPatchRuntime(
  scriptId: 'shooter_scene',            // 与补丁 manifest 里的 script id 对应
  patchManager: PatchManager(
    HttpZipPatchSource(                 // 默认 demo：HTTP 拉取 zip；也可用
      Uri.parse('http://127.0.0.1:8765/patch/dynamic_flame_example.zip'),
    ),                                  // AssetPatchSource() / DirectoryPatchSource(dir) / MemoryPatchSource(...)
  ),
  cache: LocalPatchCache('/path/to/app_support/dynamic_flame_patch_cache'),
);
runtime.enableAutoReload();             // 可选：开启定时检查新补丁（默认 1s）

// DynamicFlameGame 只做 Flame 宿主外壳，生命周期全部委托给 runtime
final game = DynamicFlameGame(
  runtime: runtime,
  logicalWidth: 480,
  logicalHeight: 800,
  // 可选：额外的宿主能力（等价于 @HostInjected 的宿主侧实现），键=通道名
  hostMethods: {
    'MyNative.log': (String msg) => debugPrint(msg),
  },
);
DynamicFlameView(game: game)            // GameWidget + HUD + 键盘/指针输入采集
```

`HttpZipPatchSource` 的 `loadManifest()` 会下载并解包整包 zip（带大小上限、路径穿越校验、10s 超时，失败统一抛 `PatchFormatException`），解出的模块供本次 `loadModule()` 读取；同时实现 `PatchUpdateChecker`：启动/轮询的轻量检查优先 `GET` 与 zip 同目录的 `manifest.json`（如 `/patch/dynamic_flame_example.zip` → `/patch/manifest.json`），只比较 `buildId`，不下载整包资源；服务端只提供 zip 时会自动回退下载整包检查。本地调试服务 `example/tool/patch_server.dart` 提供 `GET/HEAD /patch/dynamic_flame_example.zip`（及 `/patch.zip` 别名）、`/patch/<相对路径>` 松散文件与 `/` 调试首页。

**启动检查更新与本地缓存**：传入 `cache: LocalPatchCache(dir)` 后，每次生效的补丁（`manifest.json` + 全部模块）都会原子写入 `<dir>/latest_patch.zip`。启动时 `ensureInitialPatchLoaded()`（同一时刻重复调用共享同一 Future，防重）：
1. 读取本地缓存并轻量检查远程清单（`PatchManager.fetchManifest()`，只读 manifest）；
2. 远程 `buildId` 与缓存一致：跳过资源下载，直接用缓存启动（`usingCache=false`，状态不标异常）；
3. 有新版本或首次启动：`fetchCurrent()` 下载整包并校验、应用、写入缓存（下载/校验失败但已有缓存时也会跳过更新并用缓存启动并提示检查更新异常）；
4. 检查更新异常（网络错误/协议不兼容/清单缺失等）：跳过更新，状态栏提示「检查更新异常（已跳过更新）」，有缓存则置 `usingCache=true`、显示「本地缓存」且不设置 `lastError`，游戏正常启动；没有缓存才上报错误。

运行期轮询 `checkForPatch()` 同样先轻量读清单：`buildId` 相同直接跳过（不下载资源），不同才拉取整包并热切换；缓存运行期间离线失败保持静默，服务恢复且 `buildId` 相同则清除缓存标记，发布新版本则热切换并覆盖缓存。示例 App 已默认接入 `path_provider` 的 ApplicationSupport 目录（`dynamic_flame_patch_cache`）；测试注入补丁源时不启用缓存。

也可以手动触发：`await runtime.checkForPatch()`（轻量检查清单、有变化才下载校验并热切换）；或 `runtime.applyPatch(resolvedPatch)`。

**Dart 场景入口**：切换成 `NativeSceneRuntime` 即可直接运行同一个 `GameScene` 实现（它同样可以使用 `world` / `PositionComponent` 等代理对象，且与 JS 翻译版共用宿主映射）。示例 `example/lib/main.dart` 右上角提供「JS 热更 / 原生 Dart」切换入口，切换时先卸载旧 `GameWidget` 释放旧运行时，再创建新游戏。

```dart
final game = DynamicFlameGame(
  runtime: NativeSceneRuntime(ShooterScene()),   // 无需主题表
);
```

**自定义运行时**：接入 Lua 等新后端只需继承 `DynamicFlameRuntime` 实现 `onAttach / onLoad / update / onRemove / onDispose`，从 `host` 访问 `world / camera / input / hud / bridge / flameRegistry / entities`，`DynamicFlameGame` 无需修改。

## 测试

```bash
# 运行时（61 项：清单 1.1 校验 / ES module 加载器与 runtime.js 先加载/防重 / HostBridge / 双用能力类 / JS 会话 / Flame 对象代理与 Dart 场景入口 / 热切换（含新版 runtime.js 加载失败旧版继续运行）/ 启动检查更新（无更新跳过下载 / 有更新覆盖 / 检查异常提示 / 并发防重）/ 轻量 manifest 检查与回退 / 本地缓存离线回退 / 输入 / 焦点 / GameScene 的 camera、size、add/remove/children 通道与代理)
flutter test packages/dynamic_flame/test

# 生成器（21 项：1:1 翻译、模块拆分与 import/export、@HostInjected 改写、代理类生成、具名参数、补丁产物、错误定位）
cd packages/dynamic_flame_generator && dart test

# 示例（5 项：真实生成的 v1/v2 补丁端到端执行 + 热切换保进度 + 原生/JS 一致性 + 示例 App 启动 + 模式切换 + flame_svg 组件代理）
cd example && flutter test
```

## 已知限制

- **单 JS 引擎**：`flutter_js` 的 JavaScriptCore 实现把 `sendMessage` 回调指针存在**静态字段**上，多个 runtime 并存时后创建的会覆盖前一个。因此 `DynamicFlameGame` 全生命周期只持有一个 `ScriptEngine`，热切换在同一引擎内以「暂存注册 → 原子替换场景」完成；同一进程不要同时运行多个 `DynamicFlameGame` 实例（测试/多场景需串行创建与释放）。
- **v1 翻译子集**：只支持 `docs/dart2js-rules.md` 列出的 Dart 子集，遇到不支持的语法/导入会带源码位置报错，绝不静默降级。
- **模块语义取舍**：跨模块顶层变量按值导入（非 live binding，需共享可变状态请用类静态字段）；循环 import 靠占位 + 成功后回填支持，但模块顶层初始化期不能使用循环依赖导出（方法调用期可用，加载时会打印警告）；`export * from`、`export default`、多行 import/export、动态 `import()` 不支持（报错）。模块命名空间按 `buildId` 常驻 JS 引擎，旧版本模块在引擎生命周期内不主动回收。
- **渲染 / 代理范围**：新玩法通过 `ShapeComponent` 使用通用绘制图元（`circle / rect / triangle / diamond`，`shape/color/alpha/width/height` 均由热更配置传入），不再需要宿主 `kSpriteTheme`；Flame 对象代理内置 `World` / `Component` / `PositionComponent` / `ShapeComponent`（`SvgComponent` 等三方组件由宿主 `js/*.js` 提供），覆盖 `world.add/remove/children`、几何属性、`moveTo/resize/setAngle`、优先级与 `removeFromParent`。旧 `Stage / EntityStore / SpriteStyle` 仅保留兼容入口。未来其他需要 JS↔Dart 双向关联的业务对象可直接复用通用 `__df.HandleObject` + `HandleRegistry.registerKind`（无需侵入句柄协议）。图片 / SVG 等外部组件包由宿主通过 `FlameProxyRegistry.registerType` 注册工厂；工厂是同步的，异步资源（如 `Svg.load`）需在启动场景前预加载并传入工厂闭包。
- **大整数**：JS number 是 IEEE-754 double，超过 2^53 的整数字面量/运算会丢精度（详见 `docs/dart2js-rules.md`）。