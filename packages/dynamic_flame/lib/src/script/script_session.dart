import 'dart:convert';

import '../protocol/patch_manifest.dart';
import 'host_bridge.dart';
import 'module_loader.dart';
import 'script_engine.dart';

export 'module_loader.dart' show ScriptSessionException;

/// 场景脚本会话：共享 [ScriptEngine] 上当前活跃的一份场景脚本实例。
///
/// 加载流程（[ScriptSession.load]）：
/// 1. [ScriptModuleLoader] 按 ES module 的相对 import 关系递归加载入口模块与
///    其全部依赖（含 `flame.js` / `runtime.js` 与宿主三方 `packages/*.js` 模块），每个模块改写为脚本模式执行；
/// 2. 入口模块与依赖就绪后，JS 侧 `__df._activateScene` 从入口模块的导出里取
///    入口类，实例化、回填快照、`restored`、`onLoad()`、`onMount()`；全部成功才替换场景，并
///    回调旧场景 `onRemove()` / `onDispose()`。任一步失败旧场景保持运行不变。
///
/// 因此**不要**在热切换成功后调用旧会话的 [stop]（那会停掉新场景）；
/// 成功切换后只需 [dispose] 把旧会话标记失效。引擎本身由宿主（DynamicFlameGame）持有。
class ScriptSession {
  final String buildId;
  final String entry;
  final ScriptEngine _engine;
  final ErrorSink onError;
  bool _disposed = false;

  ScriptSession._({
    required this.buildId,
    required this.entry,
    required ScriptEngine engine,
    required this.onError,
  }) : _engine = engine;

  /// 加载补丁中的脚本（入口模块 + 依赖模块）并切换到新场景。
  ///
  /// [moduleSources] 是补丁全量模块表（模块相对路径 → ES module 源码），
  /// 由 `ResolvedPatch.moduleSources` 提供；[entry.file] 是入口模块路径。
  /// [snapshotJson] 为空表示全新启动（restored = false）；非空表示从旧版本
  /// 恢复状态（先回填字段，再置 restored = true 并调用 onLoad()/onMount()）。
  /// [hostJson] 是激活时注入 `GameScene.bindHost(host)` 的宿主上下文 JSON，
  /// 包含 world / camera / size 的实时代理引用（`{"$ref": type, "h": handle}`）。
  /// 失败抛 [ScriptSessionException]，且当前活跃场景保持不变。
  factory ScriptSession.load({
    required ScriptEngine engine,
    required String buildId,
    required ScriptEntry entry,
    required Map<String, String> moduleSources,
    required ErrorSink onError,
    String? snapshotJson,
    String? hostJson,
  }) {
    final loader = ScriptModuleLoader(
      engine: engine,
      buildId: buildId,
      moduleSources: moduleSources,
    );
    try {
      loader.ensureLoaded(entry.file);
    } on ScriptSessionException catch (e) {
      throw ScriptSessionException('加载脚本 ${entry.id} 失败: ${e.message}');
    }
    final moduleKey = loader.moduleKeyOf(entry.file);
    final raw = engine.evaluate(
      '__df._activateScene(${jsonEncode(moduleKey)}, ${jsonEncode(entry.entry)}, '
      '${jsonEncode(snapshotJson ?? '')}, ${jsonEncode(hostJson ?? '')})',
      source: 'df_activate',
    );
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['ok'] != true) {
      final err = decoded is Map ? decoded['error'] : raw;
      throw ScriptSessionException('加载脚本 ${entry.id} 失败: $err');
    }
    final warning = decoded['warning'];
    if (warning != null) {
      onError('旧场景 onRemove/onDispose 异常: $warning');
    }
    return ScriptSession._(
      buildId: buildId,
      entry: entry.entry,
      engine: engine,
      onError: onError,
    );
  }

  /// 驱动一帧。返回是否正常执行；脚本异常通过 [onError] 上报，不中断宿主。
  ///
  /// [dt] 为距上一帧的**秒数**（与 Flame `update(double dt)` / `FlameGame.update` 一致）。
  /// 脚本读取输入 / 视口时直接经宿主通道同步查询宿主当前状态，不再注入快照。
  bool tick(double dt) {
    if (_disposed) return false;
    try {
      final raw = _engine.evaluate(
        '__df.tick(${jsonEncode(dt)})',
        source: 'df_tick',
      );
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['ok'] == true) return true;
      onError('脚本 update 异常: ${decoded is Map ? decoded['error'] : raw}');
      return false;
    } catch (e) {
      onError('脚本 update 失败: $e');
      return false;
    }
  }

  /// 取出当前脚本实例的可序列化字段快照（JSON 字符串）；失败返回 null 并上报。
  String? snapshotJson() {
    if (_disposed) return null;
    try {
      final raw = _engine.evaluate('__df.snapshot()', source: 'df_snapshot');
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['ok'] == true) {
        return decoded['state'] as String;
      }
      onError('脚本状态快照失败: ${decoded is Map ? decoded['error'] : raw}');
      return null;
    } catch (e) {
      onError('脚本状态快照失败: $e');
      return null;
    }
  }

  /// 停止当前场景脚本（场景移除 / 宿主销毁时调用）：依次回调 `onRemove()` / `onDispose()`。
  ///
  /// 热切换时旧场景的 onRemove/onDispose 由 JS 侧自动回调，不要调用本方法。
  void stop() {
    if (_disposed) return;
    try {
      final raw = _engine.evaluate('__df.stop()', source: 'df_stop');
      final decoded = jsonDecode(raw);
      if (decoded is! Map || decoded['ok'] != true) {
        onError('脚本 onRemove/onDispose 异常: ${decoded['error']}');
      }
    } catch (e) {
      onError('脚本 onRemove/onDispose 失败: $e');
    }
  }

  /// 把本会话标记失效（不销毁共享引擎）。
  void dispose() {
    _disposed = true;
  }
}