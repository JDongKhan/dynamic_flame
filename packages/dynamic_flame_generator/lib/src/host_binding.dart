import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

/// 注解的唯一识别口径（与 dynamic_flutter 同名同义，不按类名/方法名特判）：
///
/// - `@PatchEntry([name])`：脚本入口类；[name] 缺省为类名 snake_case；
/// - `@HostInjected([name])`：
///   - static 方法 / static getter / 顶层函数：宿主注入通道，通道名缺省为声明名；
///   - 类：Flame 宿主对象代理类（例如 `@HostInjected('World') class World`），
///     同名 JS 类继承 `__df.FlameProxy`，成员访问映射成宿主同名操作；
///   - `GameScript.world` 不由源码翻译：`runtime.js` 里的 JS 版 `GameScript`
///     是手写基类，world getter 走 `__df.flame.getter("Flame.world")` 宿主通道；
///   - 顶层 getter：翻译为缓存的 `__df.flame.getter(通道)`；
/// - `@PatchIgnore()`：不参与翻译的类。
///
/// 注解只是构建期元数据，在 Dart 侧不影响任何行为。

/// AST 注解是否为 dynamic_flame_annotations 的指定注解。
///
/// [AnnotatedNode.metadata] 里的注解在已解析单元上带 `element`，可校验包来源；
/// 对以纯语法方式解析的外部包文件（脚本 API 源码）`element` 为空，按名字判定。
bool isAnnotation(Annotation a, String name) {
  if (a.name.name != name) return false;
  final el = a.element;
  if (el != null && !isAnnotationsElement(el)) return false;
  return true;
}

/// 节点上是否有名为 [name] 的注解。
bool hasAnnotation(AnnotatedNode node, String name) =>
    node.metadata.any((a) => isAnnotation(a, name));

/// 注解的第 [index] 个位置参数（字符串字面量）的值；没有则返回 null。
String? positionalString(Annotation a, [int index = 0]) {
  final args = a.arguments?.arguments;
  if (args == null || index >= args.length) return null;
  final e = args[index];
  return e is StringLiteral ? e.stringValue : null;
}

/// `@HostInjected` 的通道名（位置参数缺省为 [fallback]）；未标注返回 null。
String? hostInjectedChannelOf(Annotation a, String fallback) {
  if (!isAnnotation(a, 'HostInjected')) return null;
  return positionalString(a) ?? fallback;
}

/// 声明（方法 / 顶层函数）上的 `@HostInjected` 通道名；未标注返回 null。
String? hostChannelOf(AnnotatedNode node, String name) {
  for (final a in node.metadata) {
    final ch = hostInjectedChannelOf(a, name);
    if (ch != null) return ch;
  }
  return null;
}

/// 元素（顶层函数 / 方法）上的 `@HostInjected` 通道名；未标注返回 null。
///
/// 与 [hostChannelOf] 同一口径，但走已解析元素的注解常量值，因此跨文件引用
/// （`import 'util.dart'; nowMs()` 或带前缀 `util.nowMs()`）也能识别。
String? hostChannelOfElement(Element? element) {
  if (element == null) return null;
  final annotations = <ElementAnnotation>[
    ...element.metadata.annotations,
  ];
  // 顶层 getter 的注解可能只挂在对应的 variable 元素上（analyzer 合成 accessor 时）。
  if (element is PropertyAccessorElement) {
    annotations.addAll(element.variable.metadata.annotations);
  }
  for (final ann in annotations) {
    final value = ann.computeConstantValue();
    if (value != null) {
      final type = value.type;
      if (type is InterfaceType &&
          type.element.name == 'HostInjected' &&
          isAnnotationsElement(type.element)) {
        final raw = value.getField('name')?.toStringValue();
        return raw ?? element.name;
      }
    }
  }
  return null;
}

/// 类元素是否被 `@PatchIgnore` 标注（已解析元素的元数据口径）。
bool hasElementAnnotation(Element? element, String name) {
  if (element == null) return false;
  for (final ann in element.metadata.annotations) {
    final value = ann.computeConstantValue();
    final type = value?.type;
    if (type is InterfaceType &&
        type.element.name == name &&
        isAnnotationsElement(type.element)) {
      return true;
    }
  }
  return false;
}

/// 元素是否属于 dynamic_flame_script（脚本 API 包）。
bool isScriptApiElement(Element? element) {
  final uri = element?.library?.uri.toString() ?? '';
  return uri.startsWith('package:dynamic_flame_script/');
}

/// 元素是否属于 dynamic_flame_annotations（注解包）。
bool isAnnotationsElement(Element? element) {
  final uri = element?.library?.uri.toString() ?? '';
  return uri.startsWith('package:dynamic_flame_annotations/');
}

/// DartType 是否为 dart:core 中指定名字的接口类型（List / String / num 等）。
bool isCoreType(DartType? type, String name) {
  if (type is! InterfaceType) return false;
  return type.element.name == name &&
      type.element.library.uri.toString() == 'dart:core';
}