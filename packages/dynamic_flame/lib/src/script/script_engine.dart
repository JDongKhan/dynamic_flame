import 'dart:convert';

import 'package:flutter_js/flutter_js.dart';

import 'host_bridge.dart';
import 'script_bootstrap_js.dart';

/// JS 求值/编译错误（语法错误、未捕获异常等）。
class ScriptEvalException implements Exception {
  final String message;
  const ScriptEvalException(this.message);

  @override
  String toString() => 'ScriptEvalException: $message';
}

/// 共享 JS 引擎（macOS/iOS: JavaScriptCore，Android/Windows/Linux: QuickJS）。
///
/// 引擎启动时注入 [scriptBootstrapJs]，并注册唯一宿主通道 `df_host`：
/// JS 侧 `_app_host_.invoke(channel, payload)` → `sendMessage('df_host', JSON)`
/// → [HostBridge.dispatch]。返回值统一编码成 JSON 字符串回传，JS 侧
/// `JSON.parse` 还原（两个引擎一致，Map/List/数字/字符串/bool/null 都可传）。
class ScriptEngine {
  late final JavascriptRuntime _runtime;
  final HostBridge bridge;
  final ErrorSink onError;

  ScriptEngine({required this.bridge, required this.onError}) {
    _runtime = getJavascriptRuntime(xhr: false);
    _runtime.onMessage('df_host', (dynamic payload) => _onHostMessage(payload));
    evaluate(scriptBootstrapJs, source: 'df_bootstrap.js');
  }

  Object? _onHostMessage(dynamic payload) {
    try {
      if (payload is! Map) {
        throw FormatException('df_host 消息必须是 JSON 对象，实际: ${payload.runtimeType}');
      }
      final channel = payload['channel'];
      if (channel is! String) {
        throw const FormatException('df_host 消息缺少 channel 字符串');
      }
      final result = bridge.dispatch(channel, payload['args']);
      return jsonEncode(result);
    } catch (e) {
      onError('处理 JS 宿主消息失败: $e');
      return 'null';
    }
  }

  /// 同步求值；JS 抛异常时抛 [ScriptEvalException]。
  String evaluate(String code, {String? source}) {
    final JsEvalResult result = _runtime.evaluate(code, sourceUrl: source);
    if (result.isError) {
      throw ScriptEvalException(result.stringResult);
    }
    return result.stringResult;
  }

  void dispose() {
    _runtime.dispose();
  }
}