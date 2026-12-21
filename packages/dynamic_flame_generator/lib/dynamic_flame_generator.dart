/// dynamic_flame_generator —— 构建期：把 `@PatchEntry` 标注的 Dart 场景脚本
/// 按一比一原则（Dart 类 → 同名 JS class）静态翻译为 JS 模块 + 补丁清单（manifest.json）。
library;

export 'src/errors.dart';
export 'src/host_binding.dart';
export 'src/patch_builder.dart';
export 'src/script_project.dart';
export 'src/translator.dart';