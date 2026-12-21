/// dynamic_flame_annotations —— 场景脚本热更的声明式注解包（与 dynamic_flutter 同名同义）。
///
/// 只有 3 个注解，全部是构建期元数据，不影响 Dart 原生运行：
/// - [PatchEntry]：标记脚本入口类，由 dynamic_flame_generator 一比一翻译为同名 JS 类；
/// - [PatchIgnore]：该类不参与翻译，脚本引用它会在构建期报错；
/// - [HostInjected]：标记 static 方法 / static getter / 顶层函数由宿主实现——
///   Dart 侧直接执行方法体（原生能力），JS 侧只把方法体换成 `_app_host_.invoke(...)`。
///   唯一出口 `sendMessage('df_host', ...)` 同步调用宿主并 JSON 回传返回值。
library;

export 'src/annotations.dart';
