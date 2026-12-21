# 架构设计

## 1. 目标与边界

- **基座长期不变**：Flutter App（Runner）内嵌 Flame 引擎、精灵主题、渲染管线、输入采集与游戏循环，连同 `dynamic_flame` 运行时一起随 App 发版而极少变化；宿主通道与补丁协议只做向后兼容的新增。
- **逻辑与资源可热更**：玩法逻辑用普通 Dart 写，构建期**一比一**翻译为同名 JS 类，发布为可下载的补丁包；运行期换逻辑不重启、不清空当前进度。
- **同一个类，两种运行方式**：翻译口径来自 dynamic_flutter——Dart 类怎么调用，JS 里就怎么调用。通用能力（`Input/Hud/View`）、Flame 对象代理类（`World/Component/PositionComponent/ShapeComponent/SvgComponent` + `GameScene.world / camera / size / add / children`）与 `@PatchEntry` 脚本类既能在 Dart 原生侧直接执行（方法体是原生实现），也能翻译成 JS 类由动态加载执行；`@HostInjected` 成员在 JS 里只把**方法体**换成 `_app_host_.invoke(...)`，代理类的成员访问映射为宿主同名操作，调用形态完全不变。`DynamicFlameGame` 只接受一个 `DynamicFlameRuntime` 注入（`ScriptPatchRuntime` 负责 JS 热更 / `NativeSceneRuntime` 负责 Dart 原生），自身只做宿主外壳与生命周期转发。
- **可验证、可回滚**：每份补丁有内容指纹（buildId）与逐文件 sha256；任何一步失败都保留旧版本继续跑。
- **为多后端预留**：协议（manifest + 宿主通道）与语言无关；v1 后端是 JS，未来切换 Lua 只需新增「Dart→Lua 生成器 + 引擎适配 + bootstrap」，宿主与通道清单不变。

## 2. 总体架构

```
┌────────────────────────── 构建期（CI / 本地工具） ──────────────────────────┐
│  example/lib/**/*.dart  (普通 Dart + @PatchEntry；一个 lib 对应一个 patch/)  │
│        │ analyzer 解析 + 按包源码一比一发射                                 │
│        ▼                                                                    │
│  dynamic_flame_generator:  Dart → ES module（一源文件一模块）+ manifest 1.1  │
└─────────────────────────────────────────────────────────────────────────────┘
                                   │ 产物目录（静态资源 / 热更目录 / 网络包）
                                   ▼
┌──────────────────────────── 运行期（Flutter App = 宿主） ──────────────────┐
│ DynamicFlameView (Widget)                                                   │
│   ├─ Focus(键盘) + Listener(指针) ──► InputState ──┐                         │
│   ├─ GameWidget ──► DynamicFlameGame (FlameGame)  │                         │
│   └─ IgnorePointer(HUD overlay) ◄── HudState ◄────┤                         │
│                                                   ▼                         │
│ PatchManager ◄─ PatchSource(Asset/Directory/…)  Stage / Hud / Input / View  │
│   │ 拉 manifest + 校验 protocol/sha256           ▲  双用能力类（Dart 原生 /  │
│   ▼                                              │  JS 里同名 class）         │
│ HandleRegistry：句柄 ↔ (kind, type, 真实对象) 双向映射                      │
│   └─ flame kind：FlameProxyRegistry（World / Component / Svg…）             │
│   ▲   │ Handle.create/call/get/set 通用通道（JS 与 Dart 代理共用）            │
│   │   ▼                                                                    │
│ ScriptEngine（全生命周期唯一，flutter_js） ── ScriptSession                 │
│   ▲   │ _app_host_.invoke(channel, args) 同步调用（唯一出口）               │
│   │   ▼ HostBridge.dispatch → Function.apply(impl, 位置, 具名) → 原生实现   │
│   │   JSON 回传（宿主返回普通 Dart 值，JS 侧 JSON.parse）                   │
│   └── ScriptModuleLoader：按 manifest.modules 加载 + 递归 import 依赖加载    │
│        → 模块命名空间 __df._module('buildId/path')（独立于旧版本模块）       │
│        → __df._activateScene(入口模块, 入口类, snapshot)：实例化 + 原子切换  │
│        JS 侧：GameScene 子类（onLoad / onMount / update / onRemove / onDispose）                 │
└─────────────────────────────────────────────────────────────────────────────┘
```

## 3. 分层与依赖

| 包 | 依赖 | 职责 |
| --- | --- | --- |
| `dynamic_flame_annotations` | 无 | 注解元数据：`@PatchEntry([name])` / `@PatchIgnore()` / `@HostInjected([name])` |
| `dynamic_flame_script` | annotations | 双用脚本 API：`GameScene`、`Input`、`Hud`、`View`、通用跨端基类 `HandleObject`（`registerHandleType / decodeHandleValue`）、`FlameNative`/`FlameNativeHost`（含通用 `handleCreate/handleCall/handleGet/handleSet`）；`flame.dart` 提供 Flame 命令式对象代理 `world` / `World` / `Component` / `PositionComponent` / `ShapeComponent` / `SvgComponent`（原生直接可执行，也可被翻译）；旧 `Stage` 仅保留兼容 |
| `dynamic_flame_generator` | analyzer, crypto, annotations, script | 构建期工具：入口发现、1:1 翻译（含 `@HostInjected` 代理类与 `GameScene.world / camera / size / add / children`）、补丁打包（纯 Dart CLI/库） |
| `dynamic_flame` | flame, flutter_js, crypto, annotations, script | 运行时：清单协议、补丁源与管理器、JS 引擎/会话、`HostBridge`、能力通道注册、通用 `HandleRegistry / HandleKind / HandleEntry`、`FlameProxyRegistry extends HandleRegistry`、Flame 集成、Dart 场景/原生场景驱动、视图 |

脚本源码只 import `dynamic_flame_script`（以及按需 `package:dynamic_flame_script/flame.dart`）与 `dart:math`、脚本目录内的本地 `.dart` 文件，**不 import Flutter/Flame**；Flame 对象经 `flame.dart` 的同名代理访问。本地文件按「一源文件 = 一个同名 ES 模块（镜像目录）」逐个翻译，模块间用相对 `import` 关联，能力类按归属由补丁根 `flame.js`（Flame 框架对象代理）与 `runtime.js`（可热更运行时支撑 + 自定义框架类）导出。

## 4. 核心设计原则（与 dynamic_flutter 一致）

1. **一比一翻译**
   Dart 类 → 同名 JS 类；字段、构造函数（含 `this.x` 形参、initializer list）、方法、语句、表达式都按 Dart 语义原样翻译。JS 里不存在「另一种脚本 DSL」，同一份源码在 Dart VM 与 JS 引擎里跑出同一结果。
2. **被翻译的类原生可用**
   - `@PatchEntry` 脚本类就是普通 Dart 类：`new ShooterScene()` 可以直接被 `NativeSceneRunner(game, scene)` 驱动，不需要翻译；
   - 能力类（`Stage/Hud/View/Input`）与跨端对象代理（`World` / `PositionComponent` 等）在 Dart 侧是真实实现：Dart 调用直接执行方法体，方法体内部调用 `FlameNative.host.*`（由 `DynamicFlameGame` 绑定到宿主实现）；翻译到 JS 后，`@HostInjected` 能力类只保留被标注成员并桥回宿主，对象代理类继承 `__df.HandleObject`（Flame 对象经 `__df.FlameProxy`）并通过基类分派到通用的 `Handle.*` 协议。两边看到的是同一个类名与同一套调用写法。
3. **注解只有 3 个，命名与 dynamic_flutter 一致**
   - `@PatchEntry([name])`：标记脚本入口类（必须直接继承 `GameScene`，每个文件一个）。`name` 是脚本 id，缺省取类名的 snake_case；JS 类名始终等于 Dart 类名。
   - `@PatchIgnore()`：该类不翻译（不产出 JS 类）；脚本若引用它，构建期直接报错。
   - `@HostInjected([name])`：复用同一个注解，按标注位置分三种语义：
     1. **static 方法 / static getter / 顶层函数**：宿主注入通道，`name` 缺省用声明名（方法用 `ClassName.method`，顶层函数用函数名；getter 通道名为 `ClassName.prop`）；
     2. **类**（`@HostInjected('World') class World`）：命令式对象代理类，同名 JS 类继承 `__df.FlameProxy`（它再继承通用 `__df.HandleObject`，对象只持句柄 `__h`，与 dynamic_flutter 的 `JsHandleObject` 同层）；构造换回句柄，方法 / 属性读写经基类 `__memberCall/__memberGet/__memberSet` 分派到 `Handle.call/get/set`（Flame 对象使用 `kind='flame'`），类定义后注册到 `__df.flame`（委托通用 `__df.handles`）；
     3. **JS 版 `GameScene` 是手写基线类**（不翻译 Dart `GameScene` 源码）：`runtime.js` 顶部带可热更运行时支撑，后面固定发射 `restored`、非枚举 `__host`、`bindHost(host)`、`_requireHost()`、`get world/camera/size/children`、`add/addAll/remove/removeAll` 与生命周期空实现。`ScriptPatchRuntime` 在激活场景时把宿主上下文一次性传给 JS：`world` / `camera` / `size` 分别是指向真实 `World` / `CameraComponent` / `Vector2` 的 `{$ref, h}` 引用；`_activateScene` 解析出这些引用，构造 `host` 对象（按属性惰性解码为实时代理并缓存）并在 `onLoad` 前调 `inst.bindHost(host)`。代理属性读写仍走 `Handle.get/set` 落到活对象，数据实时；脚本没引用对应 Flame 类且不访问时也不会阻塞启动。`children` / `add` / `addAll` / `remove` / `removeAll` 由 JS 版 `GameScene` 方法/取值器直接经唯一宿主出口调用 `Game.*` 通道。Dart 原生侧由 `NativeSceneRuntime` / `NativeSceneRunner` 在 `onLoad` 前调用 `GameScene.bindGame(world:, camera:, size:)`，直接注入 `DynamicFlameGame` 的代理对象。
   - 收集口径是「整个类」或「整个方法」，没有字段级/语句级注解，也没有 op/get/helper 这种第二套 API。
4. **单出口同步桥**
   脚本到宿主只有一个出口：`_app_host_.invoke(channel, payload)`（JS 里所有 `@HostInjected` 成员的方法体都是它）。宿主 `HostBridge.registerHostMethod(channel, impl)` 注册实现，`dispatch` 把载荷解包后 `Function.apply(impl, positional, named)` 调过去，返回值原样 JSON 回传。没有回调注入、没有 Promise、没有第二套通道。
5. **参数约定与 dynamic_flutter 相同**
   - 调用点：位置实参在前；具名实参合并为最后一个「尾参对象」。纯位置 → 数组 `[a, b]`；纯具名 → 对象 `{k: v}`；混合 → `Object.assign({"@args": [位置…]}, 具名对象)`。
   - 声明侧（翻译出的 JS 方法/函数）：位置形参按原名；具名形参走尾参对象 `__o` 并在函数体开头解构出局部变量并补默认值（`let t = (__o && __o.t !== undefined) ? __o.t : 0.5;`）；构造函数解构写在 `super()` 之前。
   - 宿主实现：`HostBridge` 见到 `List` 按位置、`Map` 按具名、带 `"@args"` 的 `Map` 按混合，交给 `Function.apply` 还原 Dart 语义（参数个数不限，未传走默认值）。
6. **协议冻结、只增不改**
   `manifest.protocol = "1.1"`（1.0 清单可由运行时按 `scripts[].file` 推导单模块）。宿主接收时只比较主版本（`1`）；宿主通道名与参数形态、`Stage/Hud/Input/View` 语义一旦发布即冻结；破坏性变更只能升主版本。
7. **模块组织与 dynamic_flutter 一致（一源文件 = 一 JS 模块）**
   - 模块路径 = Dart 源文件相对脚本源目录的 posix 路径（`.dart` → `.js`，保留子目录，如 `scenes/main_scene.dart` → `scenes/main_scene.js`）；
   - 顶层公开声明（非 `_` 开头）以 `export` 输出；私有声明不导出；`@HostInjected` 顶层函数没有 JS 载体，不产出声明；
   - 跨文件依赖写成相对说明符：`import { Foo } from './model/entities.js'`；Dart 侧 `import '...' as p;` 翻译为 `import * as p from '...'`（命名空间）；Dart 侧 `export 'model/entities.dart';` 翻译为 `export { Foo, ... } from './entities.js'`（桶文件，转发该文件被 `export` 的公开符号，按 show/hide 裁剪）；
   - 引用的能力类按归属从补丁根两个模块导入，**不重复发射到每个脚本模块**：
     - `runtime.js`：顶部是可随补丁热更新的运行时支撑代码（`runtimeSupportJs`：`HandleObject / FlameProxy / df.handles / df.flame / 宿主上下文注入 / 集合原语 / _activateScene / tick / snapshot / stop`），后面是 `GameScene / Input / Hud / View / Stage` 等 `dynamic_flame_script` 自定义框架类；`GameScene` 是手写基线类；
     - `flame.js`：`flame.dart` 的 Flame 框架对象代理（`World / Component / PositionComponent / ShapeComponent` 等；`SvgComponent` 若未被宿主 `js/` 覆盖时也在其中）；
     - 两个模块各自只对归属自己的引用类做父类/成员签名闭包，父类先于子类发射，互不 import；保留模块名只有 `flame.js` 与 `runtime.js`；
   - `world` / `camera` / `size` 由 `ScriptPatchRuntime` 在激活场景时随宿主上下文一次性注入（指向真实 Flame 对象的实时代理引用），`_activateScene` 在 `onLoad` 前调 `bindHost(host)`；`children` / `add` / `addAll` / `remove` / `removeAll` 由 JS 版 `GameScene` 手写成员直接经唯一宿主出口调 `Game.*` 通道落到真实 `DynamicFlameGame`；脚本内写 `world.add(...)` / `camera.viewfinder.zoom = ...` / `size.x` / `add(p)`，分别翻译为 `this.world.add(...)` / `this.camera.viewfinder.zoom = ...` / `this.size.x` / `this.add(p)`；脚本模块按需分别 `import { GameScene } from '../runtime.js'` / `import { World, PositionComponent } from '../flame.js'`；
   - 运行时按「模块清单 + 相对 import」递归加载（依赖先于使用者），模块命名空间为 `buildId/模块路径`：新版本与旧版本的同名模块互不冲突，旧版本未清理前仍可继续运行。
8. **构建期严格、运行期宽容**
   生成器对不支持的 Dart 语法/导入/结构直接报错（带 `文件:行:列`），绝不静默降级；运行期对脚本异常（update 抛错、宿主通道参数错误、onLoad/onMount 失败）只记录到 `RuntimeStatus.lastError` 并继续运行当前版本，不崩溃。
9. **补丁不可变、内容寻址**
   buildId 由全部入口条目 `id:入口模块 sha256` 排序后再 sha256 得到（12 位十六进制），任何入口或依赖模块内容变化都会换 buildId；`PatchManager` 只在 buildId 变化时才加载。幂等发布：同内容重复发布不触发切换。

## 5. 补丁格式与帧协议

`manifest.json`（协议 1.1）：

```json
{
  "protocol": "1.1",
  "buildId": "87a951670689",
  "generator": "dynamic_flame_generator 0.1.0",
  "scripts": [
    {
      "id": "shooter_scene",
      "entry": "ShooterScene",
      "file": "shooter_scene.js",
      "sha256": "e6bcbf27e615…",
      "size": 5460
    }
  ],
  "modules": [
    { "path": "flame.js", "sha256": "…", "size": 5522 },
    { "path": "runtime.js", "sha256": "…", "size": 1958 },
    { "path": "model/entities.js", "sha256": "513a1ccbfe1e…", "size": 672 },
    { "path": "shooter_scene.js", "sha256": "e6bcbf27e615…", "size": 5460 }
  ]
}
```

- `scripts[]`：入口表。`id` = `@PatchEntry` 的 `name`（缺省 = 类名 snake_case），也是 `ScriptPatchRuntime.scriptId` 的匹配键；`entry` = 入口类名（= Dart 类名）；`file` = 入口模块在 `modules` 中的相对路径；`sha256` / `size` 必须与 `modules` 表中对应项完全一致；
- `modules[]`：补丁包含的**全部** JS 模块（从入口沿 import/export 可达的源文件 + 补丁根 `flame.js` / `runtime.js` + 宿主拷贝的 `packages/*.js`），路径为相对补丁根目录的 posix 路径（`/` 分隔、禁止 `..`/绝对路径，必须以 `.js` 结尾）。`PatchManager` 会下载并校验每一个模块的长度与 sha256；
- 每个模块是 ES module 文本：头部 `// dynamic_flame generated module — DO NOT EDIT.` 与 `// module: <路径> | source: <来源>`，随后是相对路径 / `runtime.js` / `flame.js` 的 `import` 行与 `export` 顶层声明（无 `export default`、无 IIFE、无 `registerEntry`）。桶文件只有 `export { A, B } from './x.js';`；
- 模块路径镜像源码目录：`scenes/main_scene.dart` → `scenes/main_scene.js`，`model/entities.dart` → `model/entities.js`。

运行时模块加载（`ScriptModuleLoader`，见 §7）把每个 ES module 文本改写为脚本模式 IIFE 后求值：

```
import { A, B } from './rel.js';
  → const __impN = __df._module("buildId/rel.js");
    let { A, B } = __impN;
    __df._onImportReady("buildId/rel.js", function () { A = __impN.A; B = __impN.B; });
import * as p from './rel.js';
  → const p = __df._module("buildId/rel.js");
export { A, B } from './rel.js';
  → 同上绑定，并把 A、B 记为本模块导出（桶文件语义）
export class Foo ... / export function f ... / export let v ...
  → 去掉 `export `，把名字记入本模块导出
import './side_effect.js';
  → 依赖由加载器先执行，行本身移除
末尾：Object.assign(__df._module(key), { A: A, ... }); __df._flushImportFixups(key);
```

帧协议（宿主 ↔ JS）。Dart 内嵌的稳定核心 bootstrap 只提供 `_app_host_.invoke`、共享 `__df._state` 与模块注册表；其余 `__df` 运行时原语由每个补丁的 `runtime.js` 顶部随补丁安装（可热更新、同一 buildId 由模块注册表防重）：

```
// 稳定核心（ScriptEngine 创建时注入一次）
_app_host_.invoke(channel, payload)  // 唯一宿主调用出口
__df._state.scene                    // 跨热更版本共享的当前场景槽位
__df._module(key)                    // 取/建模块命名空间对象（未就绪时可先拿到占位对象）
__df._isModuleReady(key)             // 依赖去重：同一 buildId 下已就绪模块不重复求值
__df._onImportReady(key, fn)         // 依赖未就绪时登记 fixup；已就绪立即回填绑定
__df._flushImportFixups(key)         // 模块导出赋值后触发所有等待该模块的 fixup
// runtime.js 顶部随补丁下发的可热更运行时（新 buildId 整体替换）
__df.HandleObject                    // 通用跨端对象基类（任何对象类别都可继承）
__df.FlameProxy / __df.flame         // Flame 代理基类（kind='flame'）与门面；__df.handles 为通用 register/wrap/decode
__df._activateScene(moduleKey, entryName, snapshotJson) → { ok, restored?, warning?, error? }
__df.tick(dt) → { ok, error? }       // dt 为秒（与 FlameGame.update/dt 一致），脚本内时间逻辑只用 dt
__df.snapshot() → JSON 字符串（旧脚本字段，排除运行时字段 restored）
__df.stop() → 触发当前脚本 onRemove() → onDispose()
```

宿主调用协议（JS → 宿主，唯一出口）：

```
_app_host_.invoke(channel, payload) → 宿主返回值（同步）
  → sendMessage('df_host', JSON.stringify({ channel, args: payload })) → 宿主 dispatch
  → JSON.stringify(result) 回传 → JS JSON.parse
```

- `payload`：位置实参数组 / 具名对象 / `{"@args": [...], ...具名}`（见 §4.5）；
- 宿主值以 JSON 形式往返：数字、字符串、bool、null、List/Map 可传；函数/对象句柄不可传；`undefined`/缺省参数由声明侧默认值兜底；
- 跨端对象引用不走普通 JSON 语义：`HandleRegistry` 把真实对象编码成 `{"$ref": "<代理类型>", "h": <句柄>}`，JS 侧 `__df.handles.decode`（`__df.flame.decode` 保留兼容）与 Dart 侧 `decodeHandleValue` / `_decodeFlameValue` 都按类型还原成对应代理类实例（`Object.create(proto)` / 注册解码器），不重复创建宿主对象；Dart 侧新增对象类型用 `registerHandleType(type, decoder)` 注册解码器。

通用对象通道（`registerHandleChannels(bridge)`，与 Stage 等走同一个 `HostBridge` 和 `FlameNativeHost`）：

```
Handle.create {kind, type, args}     → 按 kind 调宿主处理器创建真实对象，登记并返回 handle
Handle.call   {h, m, a}              → 按句柄所属 kind 在真实实例上调用同名方法，返回值 encode
Handle.get    {h, p}                 → 读取真实属性（对象引用 encode 成 $ref）
Handle.set    {h, p, v}              → 写入真实属性（参数中的 $ref 先 decode）
```

Flame 对象是内置的 `kind='flame'`：`FlameProxyRegistry extends HandleRegistry` 内部注册 `HandleKind(kind: 'flame', ...)`，`FlameNativeHost.flameCreate/flameCall/flameGet/flameSet` 作为便捷方法委托给通用的 `handleCreate/handleCall/handleGet/handleSet(kind='flame')`。未来其他需要两端关联的对象只需在宿主 `handleRegistry.registerKind(HandleKind(...))` 注册处理器，JS 侧继承 `__df.HandleObject` 即可，无需改动通道协议。

`world` / `camera` / `size` 不设宿主 getter 通道：`ScriptPatchRuntime` 在激活场景时把三者的 `{$ref, h}` 引用放进宿主上下文一次性传给 `_activateScene`，再经 `bindHost(host)` 注入 `GameScene` 实例（见 §5）。`Game.add/addAll/remove/removeAll/children` 仍走 `Game.*` 通道。

### 5.1 宿主三方库 JS（`example/js/*.js` → `patch/packages/*.js`）

`flame.js`（Flame 对象代理）与 `runtime.js`（可热更运行时支撑 + 自定义框架类）只由生成器翻译 `dynamic_flame_script` 的内容；`flame_svg` 等三方能力由宿主在工程的 `js/` 目录维护 JS 类，与 dynamic_flutter 的 `js/<lib>.js` 约定一致：

- 文件布局：`<project>/js/**.js` 原样拷贝为 `<out>/packages/**.js`（如 `example/js/flame_svg.js` → `example/patch/packages/flame_svg.js`）。`PatchBuilder.build(..., jsDir:)` / CLI `--js <dir>` 指定目录；未指定时若 `<src 的父目录>/js` 存在则自动采用；
- 类归属：构建前静态扫描宿主 JS 的 `export class <Name>`，登记为三方类。翻译脚本引用同名脚本 API 类（如 `SvgComponent`）时，产出 `import { SvgComponent } from '<相对路径>/packages/flame_svg.js'`，不把该类写入 `flame.js`；与此同时翻译器仍把该 Dart 类的父类/成员签名闭包登记进 `apiClasses`，`renderCoreModule` 跳过三方类本身、发射其依赖的 `PositionComponent`/`Component` 等 Flame 代理，供三方 JS `import { PositionComponent } from '../flame.js'` 使用；支持命名与带前缀 import（三方类引用时去掉前缀）；
- 模块清单：三方 JS 与生成模块一起写入目录、进入 `manifest.modules`、打入 zip，`buildId` 覆盖它们，修改三方 JS 同样触发热更；脚本模块若与 `packages/` 冲突、宿主 JS 导出类重名或 `jsDir` 不存在均构建期报错；
- 注册约定：三方 JS 模块自身负责 `__df.flame.register('<type>', ClassName)`（例如 `SvgComponent`），模块加载器会在场景激活前求值依赖模块；
- 宿主工厂：Dart 原生与 JS 共用 `game.flameRegistry.registerType('SvgComponent', ...)`（示例见 `example/lib/flame_svg_adapter.dart`）；Dart 代理类 `SvgComponent` 留在 `dynamic_flame_script/flame.dart` 供原生模式与类型检查使用，JS 侧不再生成；
- 资源模式：`AssetPatchSource` 依赖 Flutter assets 清单，新增 `patch/packages/` 等目录需在 `example/pubspec.yaml` 声明。

## 6. 补丁源、校验与拉取

- `PatchSource`：返回补丁的 `manifest.json` 文本与各模块文本。接口：`loadManifest()`、`loadModule(String path)`（按 manifest 里的相对模块路径）。内置实现：
  - `AssetPatchSource`：从 Flutter 资源包读取（默认 `patch/manifest.json`，模块路径拼在 `patch/` 下；子目录模块需在 `pubspec.yaml` 一并声明，如 `patch/scripts/`、`patch/scripts/model/`），一个 lib 只生成一个 `patch/` 目录（与 dynamic_flutter 的 `lib → patch` 布局一致），作为随包兜底/冷启动；
  - `DirectoryPatchSource(dir)`：从本地目录读取（开发热更、桌面端演示、或下载到本地的网络补丁）；manifest 不存在视为「暂无补丁」返回 `null`，模块文件缺失则报加载错误；
  - `ZipPatchSource(bytes)`：内存 zip 补丁源，由 `decodePatchZip` 解包并校验（拒绝绝对路径、`..`、反斜杠、重复条目，必须有 `manifest.json`，默认上限 zip 50MB / 解压 100MB）；
  - `HttpZipPatchSource(uri, {clientFactory, timeout})`：`loadManifest()` 从 HTTP 拉取最新 zip 并解包，缓存本次文件供 `loadModule()` 读取；非 200 / 超时 / 网络错误 / 超限统一抛 `PatchFormatException`；同时实现 `PatchUpdateChecker.loadManifestForCheck()`：优先 GET 与 zip 同目录的 `manifest.json`（如 `/patch/xxx.zip` → `/patch/manifest.json`）用于轻量检查更新，不下载整包；同目录清单 404/非清单响应时回退整包 zip 检查，网络错误直接抛 `PatchFormatException`；
  - `MemoryPatchSource(map)`：内存补丁（测试用；键为 `manifest.json` 与模块相对路径，如 `model/entities.js`）。
- `PatchUpdateChecker`（可选接口）：`loadManifestForCheck()` 只读清单用于检查更新；未实现的源（Asset/Directory/Zip/Memory）由 `PatchManager.fetchManifest()` 回退调用 `loadManifest()`。
- `PatchCache` / `LocalPatchCache(dir, {fileName = 'latest_patch.zip'})`：本地补丁缓存。`save(ResolvedPatch)` 把 `manifest.json` 与全部模块重新打成 zip，先写临时文件再 rename 原子替换；`load()` 文件不存在返回 `null`，否则经 `decodePatchZip` + `PatchManager` 重新校验 sha256/大小后返回 `ResolvedPatch`，损坏缓存抛 `PatchFormatException`。
- 补丁打包：`PatchBuilder.build`（CLI `--zip`）在写完目录后把 `manifest.json` 与全部模块用 `archive` 打成 `<out>.zip`（默认 `example/patch.zip`），只包含清单与模块，不含临时/旧文件；`example/tool/patch_server.dart` 直接下发该 zip（`GET/HEAD /patch/dynamic_flame_example.zip`、`/patch.zip`），并可选提供 `/patch/<path>` 松散文件。
- `PatchManager.fetchManifest()`：轻量检查更新，经 `PatchUpdateChecker.loadManifestForCheck()`（或回退 `loadManifest()`）读清单并检查协议兼容，不下载模块资源。
- `PatchManager.fetchCurrent()`：
  1. 取 manifest 并 `PatchManifest.fromJson`（`scripts` 不能为空；`modules` 存在时必须非空、路径合法且不重复、入口 `scripts[].file` 必须在 `modules` 中且 sha256/size 一致；协议 1.0 清单无 `modules` 时按 `scripts[].file` 推导单模块表）；
  2. 检查 `isProtocolCompatible`（主版本必须等于 `1`）；
  3. 遍历 `manifest.modules` 调 `loadModule(path)`，逐模块校验字节长度与 `sha256`；
  4. 返回 `ResolvedPatch(manifest, moduleSources)` 或 `null`。
- 启动检查更新：`ScriptPatchRuntime.onLoad` → `ensureInitialPatchLoaded()`（同一时刻重复调用共享同一 Future，且启动检查进行中 `checkForPatch()` 直接跳过，防重）。先读本地缓存（损坏则忽略），再 `fetchManifest()` 轻量比较 `buildId`：无更新直接用缓存启动（不下载模块资源，`usingCache=false`）；有更新/首次启动才 `fetchCurrent()` 下载整包、校验、应用并 `cache.save`；检查更新异常（网络/协议/清单缺失）跳过更新，状态摘要追加「检查更新异常（已跳过更新）」，有缓存则 `usingCache=true` + 「本地缓存」并用缓存启动（不设置 `lastError`），无缓存才上报错误；下载/校验失败但已有缓存时同样跳过更新并用缓存启动并提示。
- 轮询：`ScriptPatchRuntime.enableAutoReload({interval = 1s})` 在运行时 `update(dt)` 中累加周期，到点调用 `checkForPatch()`（正在加载/切换时跳过，避免重入）。`checkForPatch()` 先 `fetchManifest()` 轻量比较 `buildId`，相同直接跳过（不下载资源），不同才 `fetchCurrent()` 校验并热切换；成功热切换后清除 `usingCache`/异常提示并覆盖缓存。

## 7. 热切换算法（单引擎、暂存加载、原子替换）

**为什么不换引擎**：`flutter_js` 的 JavaScriptCore 实现把 Dart 侧 `sendMessage` 回调存在**进程级静态字段**上，每个 `JavascriptCoreRuntime` 构造时都会覆盖它。热更时新建引擎再释放旧引擎，旧引擎下一次 `sendMessage` 会访问已释放的 JS context 导致崩溃。因此 `ScriptPatchRuntime` 全生命周期持有一个 `ScriptEngine`；`ScriptSession` 只是引擎上的场景实例，`dispose()` 仅标记自身失效。

**模块加载（`ScriptModuleLoader.ensureLoaded`，宿主侧编排、JS 侧 `__df` 注册表）**：

1. 模块键为 `'<buildId>/<模块路径>'`。`ensureLoaded(entryPath)` 递归解析模块源码里的相对 `import` / `export ... from`（跳过空行与 `//` 注释；`./`、`../` 之外或越出补丁根的说明符直接报错）；
2. 已就绪（`__df._isModuleReady(key) == 'true'`）的模块直接跳过——同一 buildId 的共享依赖只求值一次；新 buildId 的同路径模块键不同，互不干扰；
3. 依赖先于使用者求值；若依赖不在补丁 `modules` 清单里 → 抛 `ScriptSessionException`（不会用空模块糊弄）；
4. 检测到循环 import 时发出警告（默认 `debugPrint('[dynamic_flame] …')`，测试可传 `onWarning`），并先求值 `__df._module(key)` 建立占位对象；依赖模块求值完成并导出后，`__df._flushImportFixups` 会对等待方执行 `A = mod.A` 回填绑定。因此「循环依赖的导出只能在方法/函数调用期使用」；
5. `preprocessModule` 按 §5 的规则把 ES module 文本改写为 IIFE 后 `engine.evaluate`（`sourceURL` 带模块键，便于定位）；任何语法错误/执行异常包装成 `ScriptSessionException('模块 <路径> 执行失败: …')`；
6. 全部依赖就绪后调 `__df._activateScene(entryKey, entryName, snapshotJson)`。

**JS 侧暂存 + 原子切换**（`__df._activateScene`）：

1. 若传入 `snapshotJson`，解析为 `snapshot` 对象并调用 `__df.flame.decode(snapshot)`：普通字段原样保留，代理对象的 `$ref` 字段还原成新 buildId 的代理类实例（仍指向宿主同一个真实组件）；
2. `var Cls = __df._module(moduleKey)[entryName]`；非 function → 返回 `{ok:false, error:'入口类未导出: <name>'}`，旧场景毫发无损；
3. `new Cls()` 构造实例（入口类未实现 `onLoad/onMount/update/onRemove/onDispose` 时对应生命周期调用会被跳过；正常脚本继承 `GameScene`）；
4. 若 `snapshot` 非空：把快照里每个键（跳过运行时字段 `restored`）**直接回填**到新实例；
5. 设置 `inst.restored = (snapshot != null)`（`GameScene` 基类字段，不进快照）；
6. 调 `inst.onLoad()`，再调 `inst.onMount()`；抛异常 → 返回 `{ok:false, error}`，**旧场景继续运行**（失败前已发出的 `Stage.*` 等宿主调用不回滚，见 §11）；
7. 成功：`oldScene = scene; scene = inst`，再依次调 `oldScene.onRemove()`、`oldScene.onDispose()`（异常只作 `warning` 上报）；
8. 返回 `{ok:true, restored, warning?}`。

**JS 运行时 `ScriptPatchRuntime.applyPatch(resolved, {hot = true})` 顺序**：

1. 找到 `scriptId` 对应条目（缺失报错返回 false）；
2. 调 `ScriptSession.load(...)`（传 `moduleSources` 与旧会话 `snapshotJson`）；
3. 失败：记录 `status.lastError`，返回 false，旧会话保持不动；
4. 成功：旧会话标记失效（不调 JS `stop()`，`_activateScene` 内部已处理）、建立新会话、更新 `activePatch / buildId`、递增 `hotSwapCount`（仅 hot 时）、调用 `host.updateStatus` 刷新 `RuntimeStatus.summary`。

**快照契约**（规则见 `docs/dart2js-rules.md` §8）：宿主在 `snapshot()` 里序列化旧实例的全部自有字段（排除运行时维护的 `restored`）；新版本构造后先 `__df.flame.decode`（把代理对象的 `$ref` 还原成新版本代理类实例）再逐一回填，设置 `restored = true`，依次调用 `onLoad()` / `onMount()`。实体 id 与 Flame 代理句柄均不需要重映射。

## 8. 运行时宿主

### 8.1 旧 `Stage` 兼容层（`capabilities/entity/entity_store.dart`，新玩法不再使用）

- 旧声明式实体层：`SpriteStyle(shape, color, width, height)` + `spriteTheme`（`DynamicFlameGame` 已改为可选参数，新示例不传主题）。新玩法直接由脚本创建 Flame 组件并加入 `world`：示例玩家使用 `SvgComponent`（`assets/svg/player.svg`，宿主启动前 `loadFlameSvgAssets` 预加载并 `registerFlameSvgTypes` 注册工厂），子弹/敌人使用通用 `ShapeComponent`；外观、伤害、血量、轨迹配置全部在补丁脚本里（示例 `example/lib/scripts/model/config.dart` 的 `GameConfig`），宿主不认识任何精灵键。
- `EntityStore({world, theme, onError})`：
  - `spawn`：id 从 1 开始**单调递增、不复用**；未知 sprite 键 → 通过 `onError` 上报并返回 `0`（不抛、不崩溃）；`alpha` 截断到 `[0,1]`，`layer` 映射为 Flame 组件 `priority`；
  - `destroy(id)`：未知 id 抛 `StateError`（由 `HostBridge.dispatch` 捕获转 `onError`）；已销毁 id 的后续属性操作忽略；
  - `moveTo / setRotation / setScale / setAlpha / setSprite` 同步更新 `EntityRecord` 与 `EntityComponent`；
  - `disposeAll()` 在游戏销毁时调用。
- 世界坐标：`CameraComponent.withFixedResolution(logicalWidth, logicalHeight)`，脚本坐标系 = 逻辑视口（原点左上），`View.width/height` 即逻辑尺寸；指针坐标经 `screenToWorld` 换算到同一坐标系。

### 8.2 输入（`capabilities/input/input_state.dart`）

- 键盘：`kLogicalKeyNames` 映射 Flutter `LogicalKeyboardKey` → 稳定键名：`Space / Enter / Escape / ArrowLeft / ArrowRight / ArrowUp / ArrowDown / KeyW / KeyA / KeyS / KeyD / KeyR`。`handleKeyEvent` 维护按下集合与「本帧刚按下」集合（边沿）。
- 指针：`Listener` 上报 down / move / up，保存屏幕坐标，`pointerLocalX/Y` 转逻辑/世界坐标。
- `axisX / axisY`：方向键与 WASD 合成的轴值：该方向任一键按住记 1，对向同时按住相减抵消为 0，取值 `-1 / 0 / 1`。
- `isKeyTapped(key)`：本帧刚按下的键，`endFrame()` 时清空，保证每个按键边沿恰好被消费一次；`isKeyDown(key)` 查当前按住；`reset()` 清空全部状态（失焦/隐藏时调用，避免卡键）。

### 8.3 HUD 与视图（`capabilities/hud/hud_state.dart`、`widget/dynamic_flame_view.dart`）

- `HudState`：`ValueNotifier<HudData>`，字段 `score / gameOver / message`；由 `Hud.setScore / setGameOver / setMessage` 更新。
- `DynamicFlameView({game, autofocus = true, showStatusBar = true})`：
  - `GameWidget(game: game, autofocus: false)` 负责画布与游戏生命周期；
  - 外层 `Focus(focusNode, autofocus, onKeyEvent, onFocusChange)` 独占键盘焦点并喂给 `game.input.handleKeyEvent`（返回 `handled`）；失焦时 `game.input.reset()` 清空按键，避免 KeyUp 丢失导致卡键；`Listener`（opaque）在 `pointerDown` 时请求焦点并喂指针事件；
  - **注意**：`GameWidget` 必须传 `autofocus: false` —— Flame 的 `GameWidget` 默认 `autofocus: true`，会在 `initState` 抢走 primary focus，且当游戏不是 `KeyboardEvents` 时把按键标记为 handled，导致外层永远收不到键盘事件（见 `test/dynamic_flame_view_test.dart` 回归测试）；
  - `IgnorePointer(Stack)` 叠加 HUD：左上分数、居中提示、`GAME OVER` 遮罩、底部状态条（运行时摘要 `status.summary` 与最近错误 `status.lastError`；JS 补丁运行时摘要是 buildId / 热更次数 / 脚本运行状态）。

### 8.4 宿主能力通道（`script/flame_capability_channels.dart`）

`registerFlameCapabilityChannels(bridge)` 把双用能力类的 Dart 实现按通道名注册进 `HostBridge`：

| 通道名 | 宿主实现 |
| --- | --- |
| `Stage.spawn` | `EntityStore.spawn(...)`（具名参数） |
| `Stage.destroy` / `moveTo` / `setRotation` / `setScale` / `setAlpha` / `setSprite` | 对应的 `EntityStore` 方法（位置参数） |
| `Input.axisX` / `axisY` / `pointerX` / `pointerY` / `pointerDown` | `InputState` 的 getter（无参） |
| `Input.isKeyDown` / `Input.isKeyTapped` | `InputState.isKeyDown(key)` / `isKeyTapped(key)` |
| `Hud.setScore` / `setGameOver` / `setMessage` | `HudState` 对应方法 |
| `View.width` / `height` | 逻辑视口尺寸 getter |
| `Handle.create` / `call` / `get` / `set` | 通用 `HandleRegistry` 按 `kind` 分派；内置 `flame` 由 `FlameProxyRegistry` 处理（见 §8.5） |

额外能力：`DynamicFlameGame(hostMethods: {...})` 直接传入「通道名 → Dart 函数（含命名参数）」，等价于在宿主侧实现一个 `@HostInjected`。

### 8.5 通用跨端对象关联 `HandleObject` 与 Flame 对象代理（`handle/handle_registry.dart`、`flame/flame_proxy_registry.dart`）

- **通用机制（对应 dynamic_flutter 的 `HandleObject / HandleRegistry`）**：
  - JS 侧 `__df.HandleObject(kind, type, payload)` 实例只持 `__h`，构造发 `Handle.create {kind, type, args}` 换回句柄；`__memberCall/__memberGet/__memberSet` 分别发 `Handle.call/get/set`；`toJSON()` 产出 `{"$ref": type, h: handle}`。
  - 通用类型表 `__df.handles {register, wrap, decode}` 跨热更版本共享（`_state.handleClasses`，兼容旧 `flameClasses`）；`__df.flame {register, wrap, decode, getter}` 是 `kind='flame'` 的门面。
  - Dart 侧 `HandleObject` 只声明 `int get handle`；`registerHandleType(type, decoder)` 注册某类型的代理构造器，`decodeHandleValue(value)` 把返回值里的 `$ref` 还原成代理对象；`HandleRegistry` 维护 `handle ↔ HandleEntry {handle, kind, type, target}` 与真实对象 `target → entry`（identity map），`registerKind(HandleKind(...))` 注册某类对象的 `create/call/get/set` 处理器，`decodeValue` 把参数里的代理对象 / `$ref` Map / 嵌套集合还原成真实宿主对象。
  - 新增一种跨端对象：Dart 代理类实现 `HandleObject` + `registerHandleType`，宿主 `handleRegistry.registerKind`，JS 代理类继承 `__df.HandleObject` 并 `__df.handles.register(type, cls)`，通道与句柄协议零改动（见 `test/handle_object_test.dart` 的非 Flame `counter` kind 示例）。
- **Flame 内置 `flame` kind**：

- **Dart 侧代理 API**（`dynamic_flame_script/flame.dart` + `GameScene`）：`GameScene` 的 `world/camera/size/add/addAll/remove/removeAll/children`（原生侧由 runtime 调 `bindGame(world:, camera:, size:)` 注入 `DynamicFlameGame` 的代理对象；JS 侧激活时传入 world/camera/size 实时代理引用并调 `bindHost(host)`，`add/addAll/remove/removeAll/children` 经 `Game.*` 通道调用宿主）、`World`（继承 `Component`）、`Component`、`PositionComponent`、`ShapeComponent`、`Vector2`、`CameraComponent`、`Viewfinder`、`Viewport`、`SvgComponent`。Dart 原生调用时，类方法直接经 `FlameNative.host.flameCreate/flameCall/flameGet/flameSet`（默认委托到 `handleCreate/handleCall/handleGet/handleSet(kind='flame')`）落到 `FlameProxyRegistry`；同时这些类带 `@HostInjected` 类注解，生成器把同一份源码发射成同名 JS 代理类（`extends __df.FlameProxy`，最终继承 `__df.HandleObject`），构造经 `Handle.create` 换回句柄，方法/getter/setter 经基类 `__memberCall/__memberGet/__memberSet` 分派到 `Handle.call/get/set`，并执行 `__df.flame.register(type, Class)`。
- **`FlameProxyRegistry extends HandleRegistry`**：以 `HandleKind(kind: 'flame', ...)` 注册 Flame 对象的创建/调用/读写处理器，`worldHandle` 指向本游戏真实 `World`；句柄映射由基类统一维护。`DynamicFlameGame` 注册的宿主通道闭包绑定自身 `nativeHost`（而非全局 `FlameNative`），因此每个游戏实例的 JS 引擎通过激活时的宿主上下文拿到各自的 world / camera / size，多个游戏实例互不串绑。内置 `PositionComponent`（`_ProxyRectComponent`）、`ShapeComponent`（`_ProxyShapeComponent`，按脚本传入的 `shape/color/alpha/width/height` 绘制通用图元，锚点居中）工厂；`registerType(type, factory)` 允许业务注册外部组件包（例如示例 `example/lib/flame_svg_adapter.dart` 的 `loadFlameSvgAssets` + `registerFlameSvgTypes`：预加载 `Svg` 后注册 `SvgComponent` 工厂，每个组件克隆独立 `Svg` 实例并居中锚点），核心不依赖 `flame_svg`；示例 `ShooterScene` 的玩家就是 `SvgComponent(filename: GameConfig.player.svg)`，原生与 JS 两条路径共用。
- **支持的操作**：`World.add / addAll / remove / children`；`Component.priority / setPriority / removeFromParent`；`PositionComponent.x/y/width/height/angle` 与 `moveTo / resize / setAngle`；`ShapeComponent.shape/color/alpha` 读写（`shape` 仅允许 `circle / rect / triangle / diamond`）。其他方法/属性报 `StateError` 并走 `ErrorSink`，不静默。
- **示例的玩法/角色/轨迹热更**：`example/lib/scripts/model/config.dart` 的 `GameConfig` 是静态配置类（静态字段，不进入实例快照），包含玩家/子弹/敌人 `VisualSpec`、`damage`、`hp`、`firePattern`、`trajectory` 与摆动参数；`ShooterScene` 每帧按 `b.kind` / `e.kind` 查当前补丁的 `GameConfig` 结算伤害、血量与轨迹。v2 新增 `plasma` 弹种（伤害 20）、`fast` 菱形敌人与 `zigzag` 轨迹，已有敌人/子弹组件句柄保留。
- **参数与返回值**：请求参数里的代理对象（Dart 实现 `FlameObject`，或 JS 传回的 `{"$ref": type, "h": handle}`）先由通用 `HandleRegistry.decodeValue` 还原成真实宿主对象；返回值由 `get`/`call` 编码成基本值或 `$ref`（`children` 返回 `$ref` 数组），JS `__df.handles.decode` / Dart `decodeHandleValue`（Flame 兼容入口 `_decodeFlameValue`）还原成代理对象。
- **热切换**：`World`/组件句柄与真实实例在游戏生命周期内保持不变；`__df.snapshot()` 对代理字段调用 `toJSON()` 产出 `$ref`，新版本 `_activateScene` 回填前用 `__df.handles.decode` 还原成新 buildId 注册的代理类实例，继续操作同一个真实组件。

### 8.6 运行时抽象与实现（`game/dynamic_flame_runtime.dart`、`runtime/`）

`DynamicFlameGame` 是纯 Flame 宿主外壳：只持有 World / 相机 / 输入 / HUD / 实体兼容层 / 宿主通道 / `FlameProxyRegistry` / `status`，不再包含 `patchManager`、`dartScene`、`scriptId`、JS 引擎、会话或轮询字段。构造参数只有一个运行时：`DynamicFlameGame(runtime: DynamicFlameRuntime, spriteTheme:, logicalWidth:, logicalHeight:, hostMethods:)`。

- **`DynamicFlameRuntime`（抽象类）**：只声明生命周期，`attach(host)` 后向子类暴露 `DynamicFlameGameHost`（`world / camera / logicalWidth / logicalHeight / hasLayout / bridge / handleRegistry / flameRegistry / input / hud / entities / nativeHost / screenToWorld / reportError / updateStatus`）。
  - 生命周期：`onAttach()`（宿主共享状态就绪，运行时创建自己的引擎等资源）、`Future<void> onLoad()`、`update(double dt)`、`onRemove()`、`onDispose()`；
  - 不包含 `scriptId / buildId / hotSwapCount / isRunning` 等任何后端特有字段；需要展示状态时，由具体运行时自拟文案调用 `host.updateStatus(summary)`，宿主写入通用 `RuntimeStatus { summary, lastError }`；
  - 未来 Lua 等后端只需新增子类，宿主与视图不用改动。
- **`ScriptPatchRuntime`（JS 热更实现）**：封装 `PatchManager`、单个 `ScriptEngine`、`ScriptSession`、`ensureInitialPatchLoaded / applyPatch / checkForPatch / enableAutoReload / disableAutoReload / session / activePatch`，并自行维护补丁特有的 `scriptId / buildId / hotSwapCount / isRunning`；状态变化时拼装「补丁 … · [本地缓存] · [检查更新异常…] · 热更 … 次 · 脚本 …」文案调用 `host.updateStatus`。`onAttach` 创建 JS 引擎（只注入稳定核心 bootstrap），`onLoad` 执行启动检查更新并加载首个补丁，`update` tick 会话并清 tapped、检查轮询，`onRemove/onDispose` 停止会话并释放引擎。
- **`NativeSceneRuntime`（Dart 原生实现）**：直接驱动 `GameScene`：自身 `onLoad` 设 `scene.restored = false` 后 `await scene.onLoad()` → `scene.onMount()`；`update(dt)` 调 `scene.update(dt)` 并清 tapped；`onRemove/onDispose` 依次调 `scene.onRemove()` → `scene.onDispose()`；不创建 JS 引擎，状态摘要为「Dart 原生脚本 · 运行中/未启动」。
- `NativeSceneRunner(game, scene)` 仍可用于不经过 `DynamicFlameGame` 的独立驱动：`Future<void> start({restored})` / `tick(dtSeconds)` / `stop()` 语义与 `NativeSceneRuntime` 一致。
- 所有运行时都共用同一个 `FlameNative.bind(_nativeHost)` 与 `FlameProxyRegistry`，因此同一个 `GameScene` 子类不修改代码即可在 Dart 原生与 JS 翻译两种方式下使用 `Input/Hud/View`、`world/PositionComponent/ShapeComponent/SvgComponent`（旧脚本的 `Stage` 仍兼容）。未绑定宿主时调用脚本 API 会抛 `StateError`。

### 8.7 生命周期与资源释放

- 构造：`DynamicFlameGame` 创建共享状态与宿主通道 → `runtime.attach(this)`（触发 `onAttach`）。
- `FlameGame.onLoad` → `await super.onLoad()` → `await runtime.onLoad()`（`ScriptPatchRuntime` 启动检查更新并加载首个补丁；`NativeSceneRuntime` 启动 `GameScene`；失败上报 `status.lastError`，不抛异常阻塞引擎）。
- `update(dt)` → 先 `runtime.update(dt)`（JS tick 会话 / Dart tick 场景，帧末 `input.endFrame()`；JS 运行时同时处理补丁轮询）→ `super.update(dt)`。
- `onRemove()` → `super.onRemove()` → `runtime.onRemove()` → `_releaseResources()`；`onDispose()` → `_releaseResources()` → `super.onDispose()`。`_releaseResources()` 幂等：委托 `runtime.onDispose()` 释放运行时资源，再解绑 `FlameNative`、重置输入、清空实体、释放 HUD 与状态 notifier。卸载期间运行时不再主动推送 `status`（避免 Widget 树锁定时触发 `setState`）。`GameWidget` 从组件树卸载时走 `onDispose`，因此同一个 App 内切换/重建游戏不会残留旧 JS 引擎。
- 测试用 `@visibleForTesting disposeForTest()`；`status / nativeHost / flameRegistry / runtime` 在 `DynamicFlameGame`，`session / activePatch / buildId / checkForPatch / applyPatch` 在 `ScriptPatchRuntime`。

## 9. 错误策略

- 宿主通道错误（未知通道、参数类型错误、未知 sprite、销毁不存在实体、实现抛异常）由 `HostBridge.dispatch` 捕获 → `ErrorSink` → `DynamicFlameGame.reportError` 写入 `RuntimeStatus.lastError` 并 `debugPrint`，JS 侧得到 `null`；
- 脚本 `tick` 抛异常时 `__df.tick` 捕获返回 `{ok:false,error}`，宿主上报并继续下一帧；
- 加载/切换失败保留旧版本；错误永不抛出到 Flutter 框架层。

## 10. 测试策略

| 层 | 位置 | 覆盖 |
| --- | --- | --- |
| 运行时单测 | `packages/dynamic_flame/test`（63） | 清单 1.1 解析（modules 校验：重复/缺入口/哈希不一致/非法路径/空表）、1.0 兼容推导、模块大小与 sha256 校验、Asset/Directory/Memory/Zip/HTTP Zip 补丁源（含嵌套模块、非法 zip/路径/缺 manifest、本地 HTTP 双版本刷新与 404）、`PatchManager`；`HostBridge` 载荷解包/默认值/重复注册/未知通道/类型错/非法载荷；`FlameNative` 原生 `Stage/Input/Hud/View` 可调、未绑定报错、`unbind`；`NativeSceneRunner`；JS 会话加载/tick/快照/错误与 onLoad/onMount 失败暂存回滚/热切换保留字段、GameScene 生命周期顺序与 restored 不入快照；**ES module 加载器：嵌套目录命名 import、命名空间 import、桶文件转发、共享依赖同 buildId 只执行一次、新 buildId 重新执行、循环 import 占位+fixup、缺依赖/非相对说明符/越界/依赖执行失败/入口未导出报错**；`ShapeComponent` 代理参数与运行时属性读写、通用非 Flame `HandleKind` 经 `__df.HandleObject` 完成创建/调用/读写/回传解码与 `registerHandleType + decodeHandleValue` 还原、`GameScene` 的 `world/camera/size/add/addAll/remove/removeAll/children`（Dart 原生 runtime 调 `bindWorld` 直接传 world；JS runtime 激活时传入 world/camera/size 实时代理引用并调 `bindHost(host)`，`add/addAll/remove/removeAll/children` 走 `Game.*` 通道，size 变化后读取实时同步）；`DynamicFlameGame` 生命周期全量委托给自定义 `DynamicFlameRuntime`（attach/load/update/remove/dispose）、`ScriptPatchRuntime` 启动检查更新（无更新跳过资源下载、有更新下载覆盖缓存、检查异常跳过并提示且用缓存启动、并发调用共享同一次检查）、HTTP 轻量 manifest 检查（同目录 `manifest.json` 不下载 zip、404 回退整包）、本地缓存（保存/加载与损坏校验、在线写入、断网回退缓存不报错、离线轮询静默、恢复后热更刷新缓存）、新版 `runtime.js` 已加载但脚本失败时旧场景与代理类表继续可用、热更保实体与进度、失败（语法错误/缺依赖模块）不换版本、热更计数、输入边沿、HUD、旧主题未知键兼容、双版本场景；视图焦点回归 |
| 生成器单测 | `packages/dynamic_flame_generator/test`（21） | zip 产物（路径/大小/条目/与目录文件一致）、宿主 `js/flame_svg.js` 三方库（原样拷贝、脚本改 import `packages/`、`flame.js` 不发射三方类但保留 Flame 父类、`runtime.js` 顶部含可热更运行时支撑（`HandleObject`/`FlameProxy`/`df.handles`/`df.flame`/`_activateScene` 等）后接框架类且不 import `flame.js`、manifest/zip 收入、三方 JS 改动改 buildId）、`@PatchEntry` 1:1 产物（ES module：`export class` + 能力类拆成 `runtime.js`（`GameScene` 等框架类）与 `flame.js`（Flame 对象代理，互不 import）、`world`/`camera`/`size`/`add` 等翻译为 `this.*`、JS 版 `GameScene` 为手写基线类（不翻译 Dart 源码、`bindHost(host)` 注入宿主上下文、`world`/`camera`/`size` 为实时代理、`children` 与 `add/addAll/remove/removeAll` 直接调 `Game.*` 通道）、`Vector2`/`CameraComponent`/`Viewfinder`/`Viewport` 代理类生成与按需 import、能力类方法体 `_app_host_.invoke`、无 `registerEntry`/`__df.op/get/helper`）、`flame.js` 只含被引用能力类、`runtime.js` 始终产出、`@PatchEntry(name)`、stale 文件/嵌套模块与空目录清理、全能力通道、具名参数声明/调用与 `__o` 解构、`@HostInjected` 类只保留标注成员 + 跨文件顶层函数调用点改写（缺省通道名）、`@PatchIgnore`、本地 import 生成独立模块、嵌套目录 + Dart `as` 前缀（`import * as`）+ `export ... from` 桶文件、多入口共享模块（只产出一份）、`manifest.modules`、非法 import、`part` 拒绝、不支持语法/引用的拒绝、编译错误定位、未继承 `GameScene`、空目录 |
| 示例端到端 | `example/test/example_flow_test.dart`（4）+ `flame_svg_proxy_test.dart`（1） | 单一 `example/patch`（由 `example/lib` 构建）与测试时从 `lib/scripts` 临时派生并真实构建 zip 的 v2 补丁跑 60 帧再热切换：实体/分数/玩家 id/子弹数/elapsed 保留，v2 双发 `plasma` 生效；**同一个 `ShooterScene` 类原生 `NativeSceneRunner` vs JS 补丁 60 帧状态一致（实体数/刷出数/分数/HUD/快照逐字段，浮点容差 1e-6）**；注入 `AssetPatchSource` 启动 `DynamicFlameDemoApp` |
| 手工验证 | `example` macOS 桌面 | `dart run example/tool/patch_server.dart` + `cd example && flutter run -d macos`（默认轮询 `http://127.0.0.1:8765/patch/dynamic_flame_example.zip`），修改 `lib/scripts` 后重跑 `tool/build_patches.sh` 实时热切换；也可用 `--dart-define=DF_PATCH_DIR=$PWD/patch` 走目录模式；方向键移动 |

## 11. 已知限制与后续

- **单进程单游戏**：受 `flutter_js` 静态回调指针限制（§7），同一进程不要同时创建多个 `DynamicFlameGame`；测试里需要多个游戏时顺序创建、先 `disposeForTest` 再创建下一个。`FlameNative` 绑定也是全局单例，同一时刻只绑一个宿主。
- **单引擎内存**：热切换在同一 JS 运行时内执行新模块；模块命名空间按 `buildId/路径` 常驻 `__df` 的 `modules` 注册表（同一 buildId 复用、新 buildId 不覆盖旧命名空间），旧版本模块对象在引擎生命周期内不会主动回收，多次热更后内存随版本数线性增长（v1 取舍：保证切换失败时旧版本仍可运行）。需要长期运行时可后续增加「保留最近 N 个 buildId」的清理策略。
- **跨模块顶层变量按值导入**：生成代码遵循 ES module 的 import 绑定语义，但运行时改写用 `let { A } = dep` + 依赖就绪时 fixup 回填；依赖模块在自身求值结束后不再变更导出绑定，因此不含 live binding（`export let` 被依赖方后续重新赋值不会同步到导入方）。需要可变共享状态时用类静态字段（对象引用共享）而非顶层变量。
- **模块语法子集**：一行一条 import/export；不支持 `export default`、`export * from`、无 `from` 的本地 `export { A, B }`、多行 import/export 列表、动态 `import()`、`import.meta`。
- **失败 onLoad/onMount 的宿主副作用不回滚**：`onLoad`/`onMount` 抛错时新脚本已发出的 `Stage.*` 调用无法撤销；建议把可能失败的校验放在 `onLoad` 开头。
- **翻译子集**：见 `docs/dart2js-rules.md`；不支持 async/await、泛型、mixin、模式匹配、Set 字面量等。需要新语法时按「报错拒绝 → 增补翻译器 + 测试」流程演进。
- **Flame 代理范围与同步工厂**：v1 内置 `World / Component / PositionComponent / ShapeComponent / SvgComponent` 的常用子集；其它组件包需要宿主 `flameRegistry.registerType(type, factory)` 注册。工厂是同步的，`Svg.load` 等异步资源需在场景启动前预加载并由闭包捕获；未注册类型创建时报错并记录 `lastError`。代理返回类型未在脚本中引用/未发射进 `flame.js` 时，JS `wrap` 会报「未加载 Flame 代理类」。
- **不支持脚本动态资源加载/网络**：JS 侧无网络、文件、计时器 API，时间逻辑只依赖 `update(dt)`（秒），保证确定性、可快照。
- **Lua 后端**：协议与宿主通道不变；未来接入时新增 Lua 输出目标、Lua 引擎与对应 bootstrap（实现同名 `_app_host_.invoke`），`HostBridge` 与宿主通道注册复用。
- **资源热更**：v1 仅逻辑与由逻辑驱动的配置/组件参数热更（含 SVG 等宿主预加载资源的使用方式）；贴图/音频二进制资源暂不随补丁下发，需宿主预置或后续扩展资源通道。