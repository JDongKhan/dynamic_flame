import 'package:dynamic_flame_annotations/dynamic_flame_annotations.dart';

/// 跨端关联对象基类（对应 `dynamic_flutter` 的 `HandleObject` 约定）。
///
/// Dart 侧代理类只持有宿主句柄 [handle]；JS 侧同名代理类继承
/// `__df.HandleObject`，也只持有同一个宿主句柄。双端操作通过句柄统一分派到
/// 宿主真实对象上的同名方法/属性，返回值里的对象引用再按类型还原成代理类。
///
/// 目前内置的 Flame 对象（`World` / `Component` / `Vector2` 等）是它的具体实现；
/// 未来新增其他需要两端关联的对象，只需让脚本 API 类实现本接口，并在宿主
/// `HandleRegistry` 注册对应 kind 处理器、在 JS 侧继承 `__df.HandleObject`。
@PatchIgnore()
abstract class HandleObject {
  int get handle;
}

/// 宿主返回的 `{"$ref": type, "h": handle}` → Dart 侧代理对象构造器。
typedef HandleDecoder = HandleObject Function(int handle);

final Map<String, HandleDecoder> _handleDecoders = {};

/// 注册一个代理类型解码器（例如 Flame 内置类型、未来的业务对象类型）。
void registerHandleType(String type, HandleDecoder decoder) {
  _handleDecoders[type] = decoder;
}

/// 把宿主返回值中的句柄引用还原成 Dart 侧代理对象。
Object? decodeHandleValue(Object? value, {HandleDecoder? fallback}) {
  if (value is List) {
    return value
        .map((item) => decodeHandleValue(item, fallback: fallback))
        .toList();
  }
  if (value is Map) {
    final ref = value[r'$ref'];
    final handle = value['h'];
    if (ref is String && handle is num) {
      final decoder = _handleDecoders[ref] ?? fallback;
      if (decoder == null) {
        throw StateError('未注册的句柄类型: $ref（请先 registerHandleType）');
      }
      return decoder(handle.toInt());
    }
    return value.map(
      (key, item) => MapEntry(key, decodeHandleValue(item, fallback: fallback)),
    );
  }
  return value;
}
