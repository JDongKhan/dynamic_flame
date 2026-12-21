# Dart → JS 翻译规则手册（v1）

本文是 `dynamic_flame_generator` 的**唯一语法真相**：翻译器只接受这里列出的 Dart 子集，遇到其余语法/引用一律抛 `TranslationException(message, file, line, column)`（CLI 以 `文件:行:列: 错误信息` 输出到 stderr 并退出码 1），绝不静默降级。

翻译遵循 **1:1 原则**：Dart 类 → 同名 JS class，字段、方法、语句、表达式原样对应；不引入脚本 DSL，不按类名/方法名做白名单特判。脚本作者写的就是普通 Dart，同一份代码既能在 Dart 原生侧跑，也能翻译成 JS 动态加载。

## 1. 入口与模块约定

**一个 Dart 源文件 = 一个同名 JS 模块（ES module，镜像目录）**，与 dynamic_flutter 的模块组织方式一致：

- 模块路径 = 源文件相对脚本源目录（`--src`）的 posix 路径，后缀 `.dart` → `.js`（保留子目录）：`scenes/main_scene.dart` → `scenes/main_scene.js`，`model/entities.dart` → `model/entities.js`。补丁包含从入口沿 `import` / `export` 可达的全部源文件对应的模块、补丁根 `runtime.js`（可热更运行时支撑 + 自定义框架类）+ `flame.js`（Flame 对象代理），以及宿主 `js/**.js` 原样拷贝的 `packages/**.js`；`GameScene` 的 `world`/`camera`/`size`/`children` getter 与 `add`/`addAll`/`remove`/`removeAll` 方法由 `runtime.js` 里手写的 JS 基类提供，`Vector2`/`CameraComponent`/`Viewfinder`/`Viewport` 代理类在 `flame.js` 中按需生成；
- 顶层**公开**声明（类、函数、顶层 `final`/`var`/`const` 变量，名字不以 `_` 开头）以 `export` 输出；私有（`_` 开头）声明不导出（其他文件也 import 不到，与 Dart 语义一致）；`@HostInjected` 顶层函数没有 JS 载体，不产出声明；
- 每个模块头部固定两行注释：
  ```js
  // dynamic_flame generated module — DO NOT EDIT.
  // module: <模块路径> | source: <源码相对路径>
  ```
- 跨文件依赖通过 `import` 相对说明符关联（自动按模块目录计算 `./` 或 `../` 前缀）；
- 能力类不发射到各脚本模块，按归属从补丁根两个模块导入：
  - `runtime.js`（顶部为 `dynamic_flame_script` 的 `runtimeSupportJs` 可热更运行时支撑，其后是 `dynamic_flame_script` 除 `flame.dart` 外的自定义框架类：`GameScene`、`Input`、`Hud`、`View`、`Stage`）：`import { GameScene, Hud } from './runtime.js';`；
  - `flame.js`（`dynamic_flame_script/flame.dart` 的 Flame 对象代理：`World`、`Component`、`PositionComponent`、`ShapeComponent`，未由宿主 `js/` 覆盖时的 `SvgComponent` 等）：`import { World, PositionComponent } from './flame.js';`；
  - 两个模块各自只从归属自己的引用类计算父类/成员签名闭包（`runtime.js` 顶部先放可热更运行时支撑，随后 `GameScene` 手写基线类排最前、其余父类先于子类按名字排序；`flame.js` 只含 Flame 代理类），互不 import，避免循环依赖；`runtime.js` 先于入口与 `flame.js` 加载，同一 buildId 由模块注册表保证只执行一次；`SvgComponent` 等由宿主 `js/*.js` 导出的类改为从 `packages/*.js` 导入；
- 入口类用 `@PatchEntry([name])` 标注，必须**直接继承** `GameScene`；每个文件**有且仅有一个**入口类。
- script id = `@PatchEntry` 的 `name`；省略时取类名的 snake_case（`ShooterScene` → `shooter_scene`）。它对应 `manifest.json` 的 `scripts[].id` 与宿主 `ScriptPatchRuntime.scriptId`；`scripts[].file` = 入口模块路径。JS 类名始终等于 Dart 类名，不随 `name` 改变。
- 翻译是**源码级静态翻译**，不执行业务代码。

### 允许的 import / export

| Dart 写法 | 生成的 JS 模块行为 |
| --- | --- |
| `dart:math`（可带 `as` 前缀） | 不需要 import；成员映射见 §6 |
| `package:dynamic_flame_annotations/dynamic_flame_annotations.dart` | 注解，编译期剥离，不产生 import |
| `package:dynamic_flame_script/dynamic_flame_script.dart`（可带 `as p` 前缀） | 框架能力类从补丁根 `runtime.js` 导入：`import { Stage } from './runtime.js';`；带前缀时生成 `import * as p from './runtime.js';` 且只允许通过 `p.能力类` 引用 |
| `package:dynamic_flame_script/flame.dart`（可带 `as p` 前缀） | Flame 对象代理 API：`World`（继承 `Component`）/ `Component` / `PositionComponent` / `ShapeComponent` / `Vector2` / `CameraComponent` / `Viewfinder` / `Viewport`（及未被宿主 `js/` 接入时的 `SvgComponent`）从 `flame.js` 导入并允许 `new`；带前缀时生成 `import * as p from './flame.js';`。`GameScene` 的 `world` / `camera` / `size` / `children` 与 `add` / `addAll` / `remove` / `removeAll` 由 JS 版 `GameScene` 手写基线类提供：`ScriptPatchRuntime` 激活场景时把 world/camera/size 的实时代理引用随宿主上下文传入，`_activateScene` 调 `bindHost(host)` 注入实例；`children` / `add` / `addAll` / `remove` / `removeAll` 直接经唯一宿主出口调 `Game.*` 通道；脚本里的 `camera.viewfinder.zoom`、`size.x`、`add(p)` 分别翻译为 `this.camera.viewfinder.zoom`、`this.size.x`、`this.add(p)` |
| 脚本源目录内的相对文件（可带 `as p` 前缀） | 独立模块 + 相对 import：`import { A, B } from './rel.js';`（只导入本模块实际引用到的公开符号，按名字排序）；带前缀时 `import * as p from './rel.js';`（引用处写作 `p.A`、`new p.Foo()`、`p.fn()`） |
| `export 'rel.dart';`（可带 `show` / `hide`） | 桶文件：`export { A, B } from './rel.js';`（递归展开被转发文件公开导出的符号，按 combinator 裁剪） |
| 其他 `dart:*`、第三方包（如 `flutter`、`flame`、`dart:async`、`dart:convert` 等）、`package:` 下非上述两个本地包 | **报错**（`不支持的 import`） |
| `part` / `part of` | **报错** |

模块说明符规则（生成器与运行时一致）：

- 只允许相对路径（`./`、`../`），且必须落在脚本源目录内；越界或 `package:` 本地包一律报错（v1 不跨包拆分模块）；
- 同一文件里同一个前缀 `as p` 只能指向一个目标，冲突报错；
- `export ... from` 目标必须在源目录内；被转发的符号必须是被转发文件的公开顶层声明；
- 运行时侧额外支持副作用导入 `import './side_effect.js';`（加载器会先执行依赖模块并移除该行）；其余 import/export 写法（`export default`、`export * from`、无 `from` 的本地 `export { A, B }`、多行列表、动态 `import()`、`import.meta`）运行时报错（`ScriptSessionException`），生成器也不会产生它们。

顶层声明只允许：类、函数、`final`/`var`/`const` 变量（带初始化）、`import`、`export '...'`。

## 2. 注解

只有 3 个，命名与 dynamic_flutter 一致：

| 注解 | 标在 | 效果 |
| --- | --- | --- |
| `@PatchEntry([name])` | 脚本入口类 | 该类是热更入口；缺省 `name` = 类名 snake_case |
| `@PatchIgnore()` | 类 | 不翻译该类（不产出 JS 类）；被脚本引用时构建期报错，不能继承它 |
| `@HostInjected([name])` | **static 方法 / static getter / 顶层函数** | 方法体由宿主实现：JS 里只把方法体换成 `_app_host_.invoke(...)`，调用形态不变（见 §5） |
| `@HostInjected([name])` | **类** | 命令式对象代理类：同名 JS 类继承 `__df.FlameProxy`（再继承通用 `__df.HandleObject`），构造换回宿主句柄，方法/属性读写经基类 `__memberCall/__memberGet/__memberSet` 映射到通用宿主协议 `Handle.call/get/set`（Flame 对象 `kind='flame'`），类后 `__df.flame.register(type, Class)`；父类也必须先被同名代理类支持（生成 `extends 父类`）。类的 `implements` 仅用于 Dart 侧接口，不产出 JS。 |
| `@HostInjected([name])` | **`GameScene` 手写封装** | JS 版 `GameScene` 不翻译 Dart 源码：激活时宿主一次性传入 world/camera/size 的实时代理上下文并调 `bindHost(host)`，`GameScene` 对应 getter 返回 `this.__host.*`；`add/addAll/remove/removeAll/children` 直接经桥调 `Game.*` 通道；其它 `@HostInjected` 顶层 getter 引用处翻译成 `__df.flame.getter(通道名)` |

`@override` 照常忽略。`@HostInjected` 标在普通实例方法、setter、抽象方法、顶层变量上 → 报错。代理类不支持 public 命名构造（私有命名构造如 `._fromHandle` 忽略）、static 成员、抽象方法、泛型、`with`；字段在 JS 侧不产出（代理对象状态在宿主）。

## 3. 类

支持：

- `class Foo`、`class Foo extends GameScene`（入口类）、`extends <本地类>`（同文件内的父类需在声明前可解析；跨文件父类需通过 `import` 引入，生成 `import { Base } from './base.js';` 并 `class Foo extends Base`，带前缀时写作 `extends p.Base`）；
- **实例字段**：`final`/`var`/带类型字段，可带初始化表达式；编译到构造函数内（先赋初值）；实例字段访问自动加 `this.`；
- **静态字段**：`static const`/`static final`/`static` 字段，初始化表达式编译为模块级常量/赋值；
- **实例方法 / 静态方法 / getter / setter**（`T get x { … }`、`set x(v) { … }`，可为 static）；支持位置形参、可选位置形参、具名形参（见 §4）；
- 带 `@HostInjected` 成员的外部类（如 `Stage`）：JS 侧只保留「一个类 + 被标注的成员」，字段 / 其它方法 / 其它 import 不产出。

不支持（报错）：`abstract class`、`mixin`、`with`、`implements`、泛型类 `class Box<T>`、多个构造或命名构造（`Foo.named`）、`factory`、`const` 构造函数、`operator` 重载、抽象方法、泛型方法、async/生成器方法、静态 setter（`@HostInjected` 不允许）。

## 4. 函数、方法与构造函数（含具名参数）

参数规则与 dynamic_flutter 相同：

- **位置形参**按原名成为 JS 形参（可选位置形参在函数体开头补 `b = (b === undefined) ? 2 : b;` 之类的默认值）；
- **具名形参**打包为一个尾参对象，JS 形参名固定为 `__o`，函数体开头解构并补默认值：

```dart
double lerp(double a, double b, {double t = 0.5}) => a + (b - a) * t;
```

```js
function lerp(a, b, __o) {
  let t = (__o && __o.t !== undefined) ? __o.t : 0.5;
  return a + (b - a) * t;
}
```

- **调用点**自动把具名实参合并为尾参对象：`lerp(1, 3, t: 0.25)` → `lerp(1, 3, {"t": 0.25})`；构造函数同样（`new Vec(x: 2, y: 3)` → `new Vec({"x": 2, "y": 3})`）；
- 构造函数里的具名形参解构写在 `super()` 之后、赋值之前（不违背 JS `super` 必须在 `this` 之前的约束）；
- 闭包：`(a, b) => expr` 或 `(a, b) { … }`，同样支持位置/可选位置/具名形参；无 async/生成器；
- 不支持函数类型形参（`void Function(int)`）、不支持 `super.x` 形参、带参数列表的字段形参 `this.fn()`。

构造函数支持：

```dart
class Bullet {
  final int id;
  double x;
  double y;
  Bullet(this.id, this.x, this.y);          // 字段形参 this.x
}

class Enemy extends Base {
  final double speed;
  Enemy(int id, double x, double y, this.speed)
      : super(id, x, y);                    // initializer list + 父类构造调用
}
```

- 位置/可选/具名形参、默认值、`this.x` 字段形参、initializer list（仅支持 `field = expr` 与 `super(实参…)`）、构造函数体；
- 生成代码执行顺序：`super(...)` → 实例字段初始化（有初始化表达式用表达式，否则先置 `null`，如数据类 `Bullet`）→ `this.x = x` 字段形参赋值 → initializer list 逐项赋值 → 构造函数体。因此每个实例的 `final List<X> xs = []` 都会拿到独立的列表；
- 不支持：命名构造、`super.x` 形参、`super.named()`、`factory`、`const` 构造、`async` 构造。

## 5. 表达式映射

| Dart | JS |
| --- | --- |
| `+ - * / %`、比较、逻辑、位运算、`~`、`!`、`++`/`--`、复合赋值 | 同形（整数除法 `a ~/ b` → `Math.trunc(a / b)`） |
| `??` / `?.` | 同形 |
| `cond ? a : b` | 同形 |
| `"x=$a y=${a + 1}"` | `"x=" + a + " y=" + (a + 1)` |
| `x is T` / `x is! T` | `x instanceof <T>`（仅支持 `int/num/double/bool/String/List/Map/Object` 与自定义类；`is!` 取反） |
| `x as T` | `(x)` |
| `[a, b, ...rest]` | 数组字面量；`...` 展开 → `.push(...)`/concat 形式 |
| `{'k': v}` | Map 对象字面量；不支持集合 `if`/`for` 元素；Set 字面量报错 |
| 闭包 `(x) => expr` / `(x) { … }` | `function (x) { return expr; }` / `function (x) { … }` |
| `new Foo(...)` / `Foo(...)` | `new Foo(...)`（具名实参按 §4 合并为尾参对象） |
| `math.max(a, b) / min / abs / sqrt / sin / cos / atan2 / pow / pi / …` | `Math.max(…) …` / `Math.PI`；未映射成员报错 |
| `print(x)` | `console.log(x)` |

### 脚本 API 类（`dynamic_flame_script`）的映射

`Stage` / `Input` / `Hud` / `View` / `GameScene` 本身就是被 `@HostInjected` 标注的普通 Dart 类。翻译器按包源码把它们**原样发射成同名 JS 类**，只把被标注成员的方法体换成 `_app_host_.invoke(通道名, 载荷)`：

```dart
// packages/dynamic_flame_script/lib/src/stage.dart（真实源码）
class Stage {
  @HostInjected('Stage.spawn')
  static int spawn({required String sprite, num x = 0, num y = 0,
      num rotation = 0, num scale = 1, num alpha = 1, int layer = 0}) =>
      FlameNative.host.spawn(sprite: sprite, x: x, y: y, ...);
  ...
}
```

```js
// 生成的 JS（节选）
class Stage {
  static spawn(__o) {
    return _app_host_.invoke("Stage.spawn", arguments.length ? arguments[0] : {});
  }
  static moveTo(id, x, y) {
    return _app_host_.invoke("Stage.moveTo", Array.prototype.slice.call(arguments));
  }
}
```

- 同一份 `Stage` 在 Dart 原生侧直接调用时执行方法体（`FlameNative.host.spawn(...)`，宿主由 `DynamicFlameGame` 绑定）；在 JS 侧调用时走 `_app_host_.invoke` 回到宿主注册的同一实现。
- 脚本里调用写法完全一致：`Stage.spawn(sprite: 'player', x: 10)` → JS `Stage.spawn({"sprite": "player", "x": 10})`；`Input.axisX` → `Input.axisX`（JS getter 内部 `_app_host_.invoke("Input.axisX", [])`）。
- 宿主通道负载规则（声明侧与调用点一致）：纯位置实参 → 数组；纯具名 → 对象（**只含调用点实际写出的键**，缺省值由宿主函数默认值补齐）；混合 → 具名对象加 `"@args"` 键装位置实参：`Object.assign({ "@args": __positional }, __named)`。
- `@HostInjected` 顶层函数没有 JS 载体，调用点直接改写：`nowMs()` → `_app_host_.invoke("util.now", [])`；不能把宿主函数当值引用（报错）。
- 被 `@PatchIgnore` 标注的类若被引用 → 报错。
- `Stage/Hud/View/Input` 不能被实例化（报错）；`GameScene` 只作为入口类父类。

### Flame 命令式对象代理的翻译

`package:dynamic_flame_script/flame.dart` 里的 `@HostInjected` **类**按代理规则发射；脚本对 `world` 的引用与对代理类的 `new` 写法保持 Dart 原样：

```dart
import 'package:dynamic_flame_script/flame.dart';

final p = ShapeComponent(
  shape: 'circle', color: 0xFFFF5A6E,
  x: 10, y: 20, width: 30, height: 40, alpha: 1,
);
world.add(p);
p.moveTo(100, 120);
p.alpha = 0.5;
```

`flame.js`（节选，父类先于子类发射）：

```js
export class GameScene {
  constructor() {
    this.restored = false;
    Object.defineProperty(this, "__host", { value: null, writable: true, enumerable: false });
  }
  bindHost(host) { this.__host = host; }
  get world() {
    return this.__host.world; // 激活时宿主上下文注入的实时代理
  }
  add(component) {
    return __df.flame.decode(_app_host_.invoke("Game.add", [component]));
  }
  // onLoad / onMount / update / onRemove / onDispose ...
}

export class World extends __df.FlameProxy {
  constructor(__init) {
    if (__df.FlameProxy.__isInit(__init)) {
      super(__init);
    } else {
      super(__df.FlameProxy.__init("World", {}));
    }
  }
  add(component) {
    return this.__memberCall("add", [component]);
  }
  get children() {
    return this.__memberGet("children");
  }
}
__df.flame.register("World", World);

export class Component extends __df.FlameProxy { ... }
export class PositionComponent extends Component {
  constructor(__o) {
    if (__df.FlameProxy.__isInit(arguments[0])) {
      super(arguments[0]);
    } else {
      let x = (__o && __o.x !== undefined) ? __o.x : 0;
      // ... 其余具名参数解构
      super(__df.FlameProxy.__init("PositionComponent", { "x": x, "y": y, "width": width, "height": height, "angle": angle, "priority": priority }));
    }
  }
  get x() { return this.__memberGet("x"); }
  set x(v) { this.__memberSet("x", v); }
  moveTo(x, y) {
    return this.__memberCall("moveTo", [x, y]);
  }
}
__df.flame.register("PositionComponent", PositionComponent);
```

脚本模块（节选）：

```js
import { PositionComponent, World } from './flame.js';
import { GameScene } from './runtime.js';
export class MainScene extends GameScene {
  onLoad() {
    let p = new PositionComponent({"x": 10, "y": 20, "width": 30, "height": 40});
    this.world.add(p);
    p.moveTo(100, 120);
    p.angle = 0.5;
  }
}
```

规则：

- 代理类构造函数支持 Dart 原本的位置/具名参数写法：普通调用把载荷发 `Handle.create {kind:'flame', type, args}`（由 `__df.HandleObject` 基类完成）；子类构造通过 `__df.FlameProxy.__init(...)` 隐藏令牌沿继承链传递，宿主只创建一次对象；
- 代理类实例只持宿主句柄（`__t` / `__h`），与 dynamic_flutter 的 `JsHandleObject` 同层：getter / setter / 方法分别通过基类 `this.__memberGet` / `__memberSet` / `__memberCall` 统一分派到 `Handle.get` / `Handle.set` / `Handle.call`，宿主通用 `HandleRegistry` 按句柄所属 `kind` 分派到真实对象处理器执行同名操作，返回值统一经 `__df.handles.decode`（`__df.flame.decode` 保留兼容）把 `{ "$ref": type, "h": handle }` 还原为对应代理类实例（`world.children` 返回代理数组）；
- `ShapeComponent` 的绘制图元与参数全部来自构造/属性赋值（引擎只认识 `circle / rect / triangle / diamond` 等通用图元），脚本把角色/子弹/敌人的外观配置放在自己的配置模块（如 `GameConfig` 静态字段，不进入实例快照）里即可随补丁热更；
- 宿主注册的工厂类型（如宿主注册的 `SvgComponent`）需要在脚本侧通过 `SvgComponent` 代理类创建/引用，这样 `flame.js` 才会发射并注册同名类；脚本未引用的类型在宿主返回时无法 wrap（报错）；
- 代理对象作为参数传给宿主时会经 `toJSON()` 序列化成 `{ "$ref": type, "h": handle }`，宿主 `HandleRegistry.decodeValue`（Flame 的 `FlameProxyRegistry extends HandleRegistry`）还原成真实宿主对象；Dart 侧返回值用 `decodeHandleValue` / `registerHandleType` 按类型还原；
- 非 Flame 对象同样可关联：JS 侧直接继承 `__df.HandleObject(kind, type, payload)` 并 `__df.handles.register(type, Class)`，宿主侧用 `HandleRegistry.registerKind(HandleKind(kind: ..., create/call/get/set: ...))` 注册处理器，通道协议保持不变（示例见 `test/handle_object_test.dart`）；
- JS 版 `GameScene` 是手写基线类：`runtime.js` 里固定生成非枚举 `__host`、`bindHost(host)`、`_requireHost()`、`world`/`camera`/`size`/`children` getter、`add`/`addAll`/`remove`/`removeAll` 方法与生命周期空实现，不翻译 Dart `GameScene` 源码。`ScriptPatchRuntime` 激活场景时把宿主上下文（world/camera/size 的 `{$ref, h}` 引用，指向真实 Flame 对象）一次性传给 `_activateScene`，后者构造 `host`（按属性惰性解码并缓存实时代理）并在 `onLoad` 前调 `inst.bindHost(host)`；`this.world/camera/size` 首次访问得到代理对象，之后属性读写继续经 `Handle.get/set` 落到活对象（数据实时）；`children`/`add`/`addAll`/`remove`/`removeAll` 直接由 JS 版 `GameScene` 经唯一宿主出口调 `Game.*` 通道。其中 `World` 代理也继承 `Component`（与 Flame 一致），保证 `children` 返回的根子节点（World / CameraComponent / 常规组件）都能解码。Dart 原生版由 `NativeSceneRuntime` / `NativeSceneRunner` 调用 `GameScene.bindGame(world:, camera:, size:)` 直接把 `DynamicFlameGame` 的代理对象传给脚本，不经过宿主通道。

### v1 可用宿主接口速查（`dynamic_flame_script`）

```dart
// Stage（实体，实体数据归宿主）
static int  Stage.spawn({required String sprite, num x = 0, num y = 0,
                         num rotation = 0, num scale = 1, num alpha = 1, int layer = 0});
static void Stage.destroy(int id);
static void Stage.moveTo(int id, num x, num y);
static void Stage.setRotation(int id, num rotation);
static void Stage.setScale(int id, num scale);
static void Stage.setAlpha(int id, num alpha);   // 0..1
static void Stage.setSprite(int id, String sprite);

// Input（宿主状态，只读）
static double get Input.axisX;      // -1 / 0 / 1：方向键 + WASD
static double get Input.axisY;
static double get Input.pointerX;   // 逻辑视口坐标
static double get Input.pointerY;
static bool   get Input.pointerDown;
static bool   Input.isKeyDown(String key);   // Space/Enter/Escape/Arrow*/KeyW/A/S/D/R
static bool   Input.isKeyTapped(String key); // 本帧刚按下（边沿）

// HUD（屏幕空间）
static void Hud.setScore(int score);
static void Hud.setGameOver(bool over);
static void Hud.setMessage(String message); // 空串隐藏

// View（逻辑视口）
static double get View.width;
static double get View.height;
```

`GameScene` 生命周期与 Flame 的 `FlameGame` 对齐（命名与参数一致）：

- `FutureOr<void> onLoad()`：加载/初始化；对应 `FlameGame.onLoad`（v1 的 JS 翻译子集不支持 async/await，脚本请同步覆盖；Dart 原生可返回 `Future`）。
- `void onMount()`：`onLoad` 完成后调用；对应 `FlameGame.onMount`。
- `void update(double dt)`：每帧调用，`dt` 为**秒**；对应 `FlameGame.update`。
- `void onRemove()`：热切换成功 / 场景移除前调用；对应 `FlameGame.onRemove`。
- `void onDispose()`：场景最终释放时调用（紧跟在 `onRemove` 之后）；对应 `FlameGame.onDispose`。

首次启动时 `restored == false`；热更切换成功时新实例先回填快照并设 `restored = true`，再依次调用 `onLoad()`、`onMount()`，然后旧实例依次调用 `onRemove()`、`onDispose()`；宿主销毁时当前实例依次调用 `onRemove()`、`onDispose()`。`restored` 是 `GameScene` 基类字段，由运行时维护，**不进入快照**。

### 集合与字符串方法

**List**：`add`→`push`、`addAll`、`remove`、`removeAt`、`removeWhere`、`clear`、`contains`→`includes`、`indexOf`、`isEmpty`/`isNotEmpty`、`first`/`last`、`length`、`join([sep])`、`forEach`、`map`（返回 JS 数组）、`where`→`filter`、`any`→`some`、`every`、`fold(init, fn)`、`reduce`、`expand`→`flatMap`、`sort([cmp])`、`toList`→`Array.from`、`sublist(start[, end])`→`slice`、`toString`。

**String**：`length`、`contains`、`isEmpty`/`isNotEmpty`、`substring(start[, end])`、`split`、`startsWith`、`endsWith`、`indexOf`、`lastIndexOf`、`toUpperCase`、`toLowerCase`、`trim`、`replaceAll`、`replaceFirst`、`toString`。

**num**：`round`、`floor`、`ceil`、`abs`、`clamp(lo, hi)`、`toInt`、`toDouble`、`toString`、`toStringAsFixed(n)`、`isNaN`。

**Map**：`containsKey`、`remove`、`clear`、`forEach`、`length`、下标读写 `m['k']`。

**Iterable 方法**（对 `map`/`where`/`expand` 的返回值等 JS 数组同样适用）：`toList`、`forEach`、`map`、`where`、`any`、`every`、`fold`。

**静态构造**：`List.filled(n, value)`、`List.generate(n, (i) => …)`、`List.empty()`、`List.of(iterable)`。

其他方法/构造（如 `List.insert`、`String.padLeft`、`DateTime`、`RegExp`）报对应错误。

## 6. 语句

| Dart | JS |
| --- | --- |
| `var x = e;` / `final x = e;` / `T x = e;` / 无初始化 `T x;` | `let x = e;`（无初始化 → `null`） |
| `if / else`、`while`、`do … while` | 同形 |
| `for (var i = 0; i < n; i++)` | 同形 |
| `for (final x in list)` / `for (x in list)` | `for (const x of list)` |
| `switch (e) { case …: … default: … }` | 同形（不自动 fallthrough；不带标签） |
| `try { } catch (e) { } finally { }` | 同形；只支持单个 `catch (e)` |
| `return` / `break` / `continue` / `{}` / `;` | 同形；不支持带标签 |
| `throw expr`、表达式语句 | 同形 |

不支持（报错）：带标签的 `break/continue`、多个 `catch`、`on 类型 catch`、catch 堆栈参数、集合字面量中的 `if`/`for` 元素、Set 字面量 `{1, 2}`、模式匹配/解构、`assert`、局部函数声明（用闭包变量）、`await for`/`yield`。

## 7. 生成代码示例

`example/lib/scripts/shooter_scene.dart`（节选）：

```dart
@PatchEntry()
class ShooterScene extends GameScene {
  @override
  void onLoad() {
    if (restored) { // restored 是 GameScene 基类字段，由运行时在恢复快照后置为 true
      return;
    }
    playerX = View.width / 2;
    playerY = View.height - 110;
    playerId = Stage.spawn(sprite: 'player', x: playerX, y: playerY);
    Hud.setScore(0);
    Hud.setGameOver(false);
  }

  @override
  void update(double dt) { // dt 单位：秒
    final ax = Input.axisX;
    final ay = Input.axisY;
    if (Input.isKeyTapped('Space')) { ... }
  }
}
```

翻译产物（节选，分两个/三个模块）：

`runtime.js` / `flame.js`（补丁根目录；前者顶部为可热更运行时支撑、后面放自定义框架类；后者只放 Flame 对象代理类）：

```js
// dynamic_flame generated module — DO NOT EDIT.
// module: runtime.js | source: package:dynamic_flame_script (runtime.js)
export class GameScene {
  constructor() {
    this.restored = false;
  }
  onLoad() {
  }
  onMount() {
  }
  update(dt) {
  }
  onRemove() {
  }
  onDispose() {
  }
}
export class Hud {
  static setScore(score) {
    return _app_host_.invoke("Hud.setScore", Array.prototype.slice.call(arguments));
  }
  ...
}
export class Input {
  static get axisX() {
    return _app_host_.invoke("Input.axisX", []);
  }
  static isKeyTapped(key) {
    return _app_host_.invoke("Input.isKeyTapped", Array.prototype.slice.call(arguments));
  }
  ...
}
export class Stage {
  static spawn(__o) {
    return _app_host_.invoke("Stage.spawn", arguments.length ? arguments[0] : {});
  }
  ...
}
export class View {
  static get width() {
    return _app_host_.invoke("View.width", []);
  }
  ...
}
```

`model/entities.dart`（同目录示例脚本的数据模型文件：`Bullet` / `Enemy` / `clamp`）→ `model/entities.js`：

```js
// dynamic_flame generated module — DO NOT EDIT.
// module: model/entities.js | source: model/entities.dart
export class Bullet {
  constructor(id, x, y) {
    this.id = id;
    this.x = x;
    this.y = y;
  }
}
export class Enemy { ... }
export function clamp(v, lo, hi) {
  if ((v < lo)) {
    return lo;
  }
  if ((v > hi)) {
    return hi;
  }
  return v;
}
```

`shooter_scene.dart`（`import 'model/entities.dart';`）→ `shooter_scene.js`：

```js
// dynamic_flame generated module — DO NOT EDIT.
// module: shooter_scene.js | source: shooter_scene.dart
import { GameScene, Hud, Input, Stage, View } from './runtime.js';
import { Bullet, Enemy, clamp } from './model/entities.js';
export class ShooterScene extends GameScene {
  constructor() {
    super();
    this.bullets = [];
    this.enemies = [];
    ...
  }
  onLoad() {
    if (this.restored) {
      return;
    }
    this.playerX = (View.width / 2);
    this.playerY = (View.height - 110);
    this.playerId = Stage.spawn({"sprite": "player", "x": this.playerX, "y": this.playerY});
    Hud.setScore(0);
    Hud.setGameOver(false);
  }
  update(dt) {
    let ax = Input.axisX;
    let ay = Input.axisY;
    if (Input.isKeyTapped("Space")) { ... }
  }
}
```

Dart 里 `import 'model/barrel.dart' as m;` + `export 'entities.dart';` 的写法对应：

```js
// model/barrel.js
export { Bullet, Enemy, clamp } from './entities.js';
// scenes/main_scene.js
import * as m from '../model/barrel.js';
export class MainScene extends GameScene {
  ...
  update(dt) {
    this.v = m.clamp(this.v + 0.5, 0, 1);
  }
}
```

## 8. 状态快照契约（热更新兼容规则）

热更新切换时宿主会序列化旧脚本实例的**全部自有字段**（排除运行时字段 `restored`），新版本构造后把同名键逐一回填，设置 `restored = true`，再依次调用 `onLoad()` / `onMount()`。

因此：

1. **字段必须可 JSON 序列化**：基本类型、只含可序列化字段的对象（如 `Bullet`/`Enemy` 数据类）、由它们组成的 List/Map。不要放函数、非代理宿主对象。Flame 代理对象（`world` / `PositionComponent` / `SvgComponent` 等）可以放进字段：`toJSON()` 会输出 `{ "$ref": type, "h": handle }`，热切换回填前 `__df.flame.decode` 按类型还原成新版本代理类实例，仍指向宿主同一个真实组件（`world` 也可直接通过 `this.world` / 场景实例的 `world` getter 重新获取）。
2. **跨版本字段同名同类型**：`playerX` 是 `double`，v2 也要是 `double`；`bullets` 元素增删字段时，新增字段回填后为 `undefined`/`null`，需在 `onLoad()`（`restored == true`）里兼容（推荐只增不改、并给默认值）。
3. **实体 id 无需迁移**：宿主实体不随热更换销毁，旧快照里的 `playerId`、`enemy.id`、`bullet.id` 在新版本里继续指向同一实体。
4. **`onLoad()` 且 `restored == true` 是「恢复模式」**：不要重复创建玩家组件、不要清空分数或重设 `Hud`；只做版本差异修复。角色配置（伤害/血量/轨迹）请放在静态字段/模块常量或按 `kind` 查表，不要放进会被旧快照覆盖的实例字段。
5. **被移除的字段**会被忽略；**新增的字段**保持类字段初始化值（若 `null` 且业务需要默认值，在 `onLoad()` 的恢复分支里补齐）。
6. **不要依赖 `onRemove`/`onDispose` 做跨版本清理**：切换成功后旧实例的 `onRemove()` / `onDispose()` 才被调用，此时新实例已接管；HUD/实体属于宿主，跨版本保留。
7. **`onLoad` / `onMount` 里尽早完成校验**：若抛异常会被视为本次热更失败并放弃新版本；但失败前已发出的 `Stage.*` / `Hud.*` 调用不会回滚（见 `docs/architecture.md` §11）。
8. 时间逻辑只用 `update(dt)` 的 `dt`（秒）累加，不调用真实时钟（JS 侧也没有），保证状态可快照、行为可复现。

## 9. 与 Dart 语义的差异（翻译注意点）

- **数字只有一种**：JS number 是 IEEE-754 double。`int` 与 `double` 在 JS 里都是 number；`/` 是浮点除法，`~/` 用 `Math.trunc`；`%` 对负数与 Dart 有细微差异（Dart 结果符号跟被除数一致，JS 同号但浮点余数；注意 `(rngState * 1103515245 + 12345) % 2147483648` 这类超过 2^53 的中间结果会丢精度）。
- **大整数**：超过 2^53（9007199254740991）的整数字面量/运算会丢精度；需要精确 64 位运算的算法不要放进脚本。
- **`List.filled(n, value)`**：只支持两个位置实参 `List.filled(n, value)`，翻译为 `Array(n).fill(value)`（与 Dart 一样填充同一引用；需要独立对象时用 `List.generate`）。
- **`map` 键类型**：Dart Map 键可为任意对象，JS 对象键只剩字符串（数字键会被转成字符串 `"1"` 再读回时是字符串）；需要数字键时改用 List。
- **数值比较与判等**：`1 == 1.0` 在 Dart 与 JS 都为 true；`null == undefined` 为 true（声明侧对缺省参数用 `undefined` 判断兜底）。
- **`Math.sin/cos/...`**：Dart 与 JS 的 libm 实现可能有 1e-15 量级差异，跨端一致性测试对浮点使用 1e-6 容差。
- **跨模块导入不是 live binding**：运行时把 `export let k = 1` 改写为模块命名空间上的属性赋值，导入方持有的是加载期拷贝（依赖就绪时回填一次）；依赖模块后续修改自己的顶层 `let` 不会同步到导入方。需要跨模块共享可变状态时请用类静态字段（如 `Config.mode`）或容器对象字段。
- **循环 import**：允许 `A → B → A`，加载器会先建立占位对象并在依赖导出完成时执行 fixup 回填；但模块**顶层语句执行期间**（字段初始化表达式、顶层变量初始化、立即执行的模块级代码）不能使用来自循环依赖的值（此时仍是 `undefined`），只能在方法/函数调用期使用。运行时检测到循环 import 会输出 `[dynamic_flame] … 循环 import …` 警告。
- **模块顶层加载期只执行一次**：同一 buildId 下共享模块仅求值一次（多入口共享）；新 buildId 的模块路径相同但命名空间不同（键为 `buildId/模块路径`），会重新求值。
- **私有声明**：`_` 开头的顶层类/函数/变量不导出，跨文件不可见（与 Dart 的库私有语义一致）；生成器会报错阻止跨文件引用它。

## 10. 错误定位

- **编译期**：`analyzer` 报 ERROR 级别诊断（语法错误、未定义符号、类型错误）先转成 `TranslationException`，带文件与行号；翻译器不支持的语法同样带 `文件:行:列: 原因`。
- **CLI**：`dart run packages/dynamic_flame_generator/bin/build_patch.dart --src <dir> --out <dir> [--zip <path>] [--js <dir>]`；默认同时在 `<out>.zip` 产出补丁压缩包（manifest.json + 全部模块）；`--js` 指定宿主三方库 JS 目录（默认 `<src 的父目录>/js`，存在时自动使用），`js/**.js` 原样拷贝到 `<out>/packages/**.js`，其中 `export class X` 登记为三方类，脚本引用同名能力类时生成 `import { X } from '<相对路径>/packages/<file>.js'`，不再进入 `flame.js`，成功打印 buildId、文件、sha256、manifest 路径与 zip 路径/大小/sha256 前缀；失败 stderr 输出错误、退出码 1；参数错误退出码 64。
- **运行期**：模块执行异常（带模块路径）、缺失依赖模块、import/export 语法不被支持、入口类未导出、`onLoad` / `onMount` 抛异常 → 热更失败保留旧版本，错误写入 `RuntimeStatus.lastError`（`DynamicFlameView` 底部状态条与 `debugPrint('[dynamic_flame] …')` 可见）；`update` 抛异常 → 本帧 `update` 中止、记录错误，下一帧继续调用 `update`。