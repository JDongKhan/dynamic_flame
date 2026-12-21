typedef ErrorSink = void Function(String message);

/// 混合载荷里装位置实参的键（Dart 标识符不允许 `@`，具名形参不可能叫它，零歧义）。
///
/// JS 侧实参载荷按调用点形态给（与 dynamic_flutter 同一约定）：
/// - 纯位置 → 位置实参数组 `[...]`；
/// - 纯具名 → 具名对象 `{k: v}`；
/// - 混合 → 具名对象 + `"@args"` 键装位置实参 `{"@args": [...], k: v}`。
const String kHostPositionalArgsKey = '@args';

/// 宿主桥：JS → 宿主的**唯一出口** `_app_host_.invoke(channel, payload)` 的落点。
///
/// 注册口径是「通道 → Dart 方法」：用 [registerHostMethod] 注册的实现就是
/// `dynamic_flame_script` 里被 `@HostInjected('通道')` 标注的同一个 Dart 方法 /
/// 取值器（或业务注入的任意 Dart 函数）。分发时按载荷解出位置/具名实参，用
/// `Function.apply` 还原 Dart 调用语义（参数个数不限、未传参数走 Dart 默认值），
/// 返回值同步回传 JS。核心不认识任何具体能力名。
///
/// 未注册通道与执行异常一律上报（不静默）。
class HostBridge {
  final Map<String, Function> _handlers = {};
  final List<ErrorSink> _errorSinks = [];

  void registerHostMethod(String channel, Function impl) {
    if (_handlers.containsKey(channel)) {
      throw StateError('宿主通道重复注册: $channel');
    }
    _handlers[channel] = impl;
  }

  bool hasHostMethod(String channel) => _handlers.containsKey(channel);

  List<String> get registeredChannels => List.unmodifiable(_handlers.keys);

  void addErrorSink(ErrorSink sink) {
    _errorSinks.add(sink);
  }

  void reportError(String message) {
    for (final sink in List.of(_errorSinks)) {
      sink(message);
    }
  }

  /// 同步分发一次宿主方法调用，返回值会经 JSON 回传给 JS。
  Object? dispatch(String channel, dynamic payload) {
    final impl = _handlers[channel];
    if (impl == null) {
      reportError('未知宿主通道: $channel（JS 调用了未注册的 @HostInjected 通道）');
      return null;
    }
    try {
      final args = _unpackArgs(payload);
      return Function.apply(impl, args.positional, args.named);
    } catch (e, st) {
      reportError('宿主方法 $channel 执行失败: $e\n$st');
      return null;
    }
  }

  /// 载荷 → `Function.apply` 的位置/具名实参。
  static ({List<dynamic> positional, Map<Symbol, dynamic> named}) _unpackArgs(
    dynamic payload,
  ) {
    if (payload == null) return (positional: <dynamic>[], named: <Symbol, dynamic>{});
    if (payload is List) {
      return (positional: List<dynamic>.of(payload), named: <Symbol, dynamic>{});
    }
    if (payload is Map) {
      final positional = <dynamic>[];
      final named = <Symbol, dynamic>{};
      payload.forEach((key, value) {
        if (key == kHostPositionalArgsKey) {
          if (value is! List) {
            throw FormatException('"$kHostPositionalArgsKey" 必须是位置实参数组，实际: $value');
          }
          positional.addAll(value);
        } else if (key is String) {
          named[Symbol(key)] = value;
        } else {
          throw FormatException('具名实参键必须是字符串，实际: $key');
        }
      });
      return (positional: positional, named: named);
    }
    throw FormatException('宿主调用的载荷只能是数组或对象，实际: ${payload.runtimeType}');
  }
}