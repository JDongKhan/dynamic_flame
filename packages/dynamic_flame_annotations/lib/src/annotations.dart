/// 标记一个类为可动态下发的脚本入口（普通 Dart 类，正常可执行）。
///
/// 生成器（dynamic_flame_generator）据此把该类及其引用的类型按 Dart 源码一比一
/// 翻译为同名的 JS 类（类名、字段名、方法名、方法体保持一致），脚本加载执行。
/// 注解只是构建期元数据，不影响类在 Dart 侧的正常运行——同一个类既可以作为
/// 原生能力在 Dart 里直接实例化运行，也可以翻译成 JS 被热更新动态加载。
///
/// 与 dynamic_flutter 的 `@PatchEntry` 同名同义：
///   - [name]：脚本 id（清单里的 `id`、`DynamicFlameGame.scriptId` 的匹配键），
///     **可省略**；不传时取类名的 snake_case（`ShooterScene` → `shooter_scene`）。
///     JS 类名始终与 Dart 类名一致，不随 [name] 改变。
///
/// 收集口径是**整个类**，不做字段/方法级标注：字段、构造函数、方法全部翻译。
/// 被标注的类必须直接继承 `GameScene`，且每个脚本文件有且仅有一个入口类。
class PatchEntry {
  /// 脚本 id；null 表示取类名的 snake_case。
  final String? name;

  const PatchEntry([this.name]);
}

/// 标记一个类「不参与翻译」：生成器跳过该类（不产出 JS 类）。
///
/// 与 dynamic_flutter 的 `@PatchIgnore` 同名。适用于逻辑复杂或含原生依赖、
/// 不适合翻译成 JS 的类；脚本里若引用它会在构建期直接报错（绝不静默降级）。
/// 需要让脚本调用原生能力时，请改用 `@HostInjected`：
/// 类照常产出同名 JS 类，只有被标注方法的方法体桥回宿主。
class PatchIgnore {
  const PatchIgnore();
}

/// 标记「宿主注入」能力（通道或 Flame 对象代理）。
///
/// 与 dynamic_flutter 的 `@HostInjected` 同名同义，只复用这一个注解，不新增注解名：
///
/// - **类上的 static 方法 / getter**：类照常翻译成同名 JS 类，被标注的成员也
///   照常出现在类里；只有**方法体**整体换成 `_app_host_.invoke(通道名, 实参载荷)`。
///   调用点与 Dart **一比一**：`Stage.spawn(sprite: 'player', x: 10)` 在 JS 侧
///   就是 `Stage.spawn({sprite: 'player', x: 10})`，由方法体同步桥回宿主。
///   宿主注入类在 JS 里只保留「类 + 被标注的成员」，字段 / 其它方法 / import 不产出。
/// - **顶层函数**：没有可承载的 JS 类，调用点改写为 `_app_host_.invoke(通道名, 载荷)`。
/// - **类**（`@HostInjected('World') class World`）：命令式对象代理类。
///   同名 JS 类继承 `__df.FlameProxy`（再继承通用 `__df.HandleObject`），对象只持
///   宿主句柄；构造发 `Handle.create`（`kind='flame'`）换回句柄，getter / setter /
///   方法经基类 `__memberGet/__memberSet/__memberCall`（与 dynamic_flutter
///   `JsHandleObject` 同约定）分派到通用 `Handle.get/set/call`，宿主 `HandleRegistry`
///   按 kind 在真实实例（`World` / `PositionComponent` / 宿主注册的 `SvgComponent`
///   等，或未来其他对象类别）上执行同名操作。
/// - **实例 getter**（`GameScene.world` 等）：Dart 原生由宿主通过 `bindGame` 注入
///   `DynamicFlameGame` 的代理对象；JS 侧 `GameScene` 是手写基类，world / camera /
///   size 由激活时宿主上下文注入实例（实时代理）；脚本内 `world` 保持原名并
///   翻译为 `this.world`。
///
/// 实参载荷按调用点形态给（与 dynamic_flutter 同一约定）：纯位置 → 位置实参数组、
/// 纯具名 → 具名对象、混合 → 具名对象 + `"@args"` 键装位置实参。宿主用
/// `HostBridge.registerHostMethod(通道名, Dart 实现)` 接回调，桥按
/// `Function.apply(impl, 位置实参, 具名实参)` 还原 Dart 调用语义（个数不限、
/// 未传参数走默认值），返回值原样同步回传 JS。
///
/// 注解只是构建期元数据，不影响方法在 Dart 侧的正常调用（Dart 侧直接跑方法体，
/// 就是原生实现）。
class HostInjected {
  /// 消息通道名；缺省（null）时用成员名。
  final String? name;

  const HostInjected([this.name]);
}