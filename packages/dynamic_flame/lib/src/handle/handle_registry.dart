import 'dart:collection';

import 'package:dynamic_flame_script/dynamic_flame_script.dart';

/// 宿主侧一个跨端对象的关联记录：句柄 ↔ (kind, type, 真实对象)。
class HandleEntry {
  const HandleEntry({
    required this.handle,
    required this.kind,
    required this.type,
    required this.target,
  });

  final int handle;

  /// 对象类别（内置 Flame 对象为 `flame`；未来业务对象可注册自己的 kind）。
  final String kind;

  /// JS 侧代理类名 / Dart 侧代理类型名（如 `World`、`PositionComponent`）。
  final String type;

  /// 宿主真实对象。
  final Object target;
}

/// 一种跨端对象类别的宿主处理器。
///
/// `create` 返回真实对象（由 [HandleRegistry] 分配句柄并登记）；
/// `call/get/set` 在该类别的真实对象上执行同名操作。未来新增对象类别时，
/// 只需注册一个 [HandleKind]，无需改动句柄传输协议。
class HandleKind {
  const HandleKind({
    required this.kind,
    required this.create,
    required this.call,
    required this.get,
    required this.set,
  });

  final String kind;
  final Object Function(String type, Object? payload) create;
  final Object? Function(HandleEntry entry, String member, Object? args) call;
  final Object? Function(HandleEntry entry, String property) get;
  final void Function(HandleEntry entry, String property, Object? value) set;
}

/// 通用跨端对象注册表（对应 dynamic_flutter 的 HandleRegistry）。
///
/// 负责：
/// - 按 `(kind, type, target)` 分配稳定句柄，`handle → entry` 与 `target → entry`
///   双向关联；
/// - `Handle.create / call / get / set` 四类通用协议按 kind 分派到真实对象；
/// - 代理引用 `{"$ref": type, "h": handle}` 的编码与入参/返回值解码。
///
/// Flame 对象是注册在其中的 `flame` kind（见 `FlameProxyRegistry`），但注册表本身
/// 不依赖 Flame，未来其他对象可以直接注册新的 [HandleKind] 接入。
class HandleRegistry {
  final Map<int, HandleEntry> _entries = {};
  final HashMap<Object, HandleEntry> _byTarget = HashMap.identity();
  final Map<String, HandleKind> _kinds = {};
  int _nextHandle = 1;

  void registerKind(HandleKind handler) {
    if (_kinds.containsKey(handler.kind)) {
      throw StateError('重复注册 HandleKind: ${handler.kind}');
    }
    _kinds[handler.kind] = handler;
  }

  bool hasKind(String kind) => _kinds.containsKey(kind);

  /// 为宿主真实对象分配/复用句柄（同 kind + type 的同一真实对象复用同一句柄）。
  HandleEntry registerHandle({
    required String kind,
    required String type,
    required Object target,
  }) {
    final existing = _byTarget[target];
    if (existing != null && existing.kind == kind && existing.type == type) {
      return existing;
    }
    final entry = HandleEntry(
      handle: _nextHandle++,
      kind: kind,
      type: type,
      target: target,
    );
    _entries[entry.handle] = entry;
    _byTarget[target] = entry;
    return entry;
  }

  HandleEntry requireHandle(int handle, String op) {
    final entry = _entries[handle];
    if (entry == null) {
      throw StateError('未知对象句柄: $handle（操作 $op）');
    }
    return entry;
  }

  HandleEntry? entryOf(int handle) => _entries[handle];
  HandleEntry? entryOfTarget(Object target) => _byTarget[target];

  /// 对象引用编码：`{"$ref": type, "h": handle}`。
  Map<String, Object?> refMap(HandleEntry entry) => {
        r'$ref': entry.type,
        'h': entry.handle,
      };

  Object? createHandle(String kind, String type, Object? payload) {
    final handler = _requireKind(kind, 'create $type');
    final target = handler.create(type, decodeValue(payload));
    return registerHandle(kind: kind, type: type, target: target).handle;
  }

  Object? callHandle(int handle, String member, Object? payload) {
    final entry = requireHandle(handle, member);
    return _requireKind(entry.kind, member)
        .call(entry, member, decodeValue(payload));
  }

  Object? getHandle(int handle, String property) {
    final entry = requireHandle(handle, property);
    return _requireKind(entry.kind, property).get(entry, property);
  }

  void setHandle(int handle, String property, Object? value) {
    final entry = requireHandle(handle, property);
    _requireKind(entry.kind, property).set(entry, property, decodeValue(value));
  }

  /// Dart 代理对象 / `$ref` Map / 嵌套集合 → 宿主真实对象 / 普通数据。
  Object? decodeValue(Object? value) {
    if (value is HandleObject) {
      return requireHandle(value.handle, 'decode').target;
    }
    if (value is List) return value.map(decodeValue).toList();
    if (value is Map) {
      final ref = value[r'$ref'];
      final handle = value['h'];
      if (ref is String && handle is num) {
        return requireHandle(handle.toInt(), 'decode').target;
      }
      return value.map((key, item) => MapEntry(key, decodeValue(item)));
    }
    return value;
  }

  HandleKind _requireKind(String kind, String op) {
    final handler = _kinds[kind];
    if (handler == null) {
      throw StateError('未注册的对象类别: $kind（操作 $op）');
    }
    return handler;
  }
}