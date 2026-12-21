import 'dart:async';

import '../game/dynamic_flame_runtime.dart';
import '../patch/patch_cache.dart';
import '../patch/patch_manager.dart';
import '../protocol/patch_manifest.dart';
import '../script/script_engine.dart';
import '../script/script_session.dart';

/// JS 补丁热更运行时。
///
/// 封装补丁拉取/校验、单个 JS 引擎、脚本会话、场景级热切换（保状态快照）与
/// 自动轮询；宿主 [DynamicFlameGame] 只按抽象生命周期调用它，不感知 JS/补丁细节。
class ScriptPatchRuntime extends DynamicFlameRuntime {
  ScriptPatchRuntime({
    required this.patchManager,
    this.scriptId = 'scene',
    this.cache,
  });

  final PatchManager patchManager;

  final String scriptId;

  /// 可选本地补丁缓存：在线拉取成功后写入，远程不可用时回退加载。
  final PatchCache? cache;

  ScriptEngine? _engine;
  ScriptSession? _session;
  ResolvedPatch? _activePatch;
  double? _autoReloadSeconds;
  double _pollAccumulator = 0;
  bool _polling = false;
  bool _initialLoadAttempted = false;
  int _hotSwapCount = 0;
  bool _disposed = false;
  bool _usingCache = false;

  ScriptSession? get session => _session;
  ResolvedPatch? get activePatch => _activePatch;

  String? get buildId => _activePatch?.buildId;

  int get hotSwapCount => _hotSwapCount;

  bool get isRunning => _session != null;

  /// 当前运行中的补丁是否来自本地缓存（远程不可用时的回退）。
  bool get usingCache => _usingCache;

  @override
  void onAttach() {
    _engine = ScriptEngine(bridge: host.bridge, onError: host.reportError);
    _publishStatus();
  }

  void _publishStatus() {
    final cachedTag = _usingCache ? ' · 本地缓存' : '';
    host.updateStatus(
      '补丁 ${buildId ?? '—'}$cachedTag · 热更 $_hotSwapCount 次 · '
      '脚本 ${_session != null ? '运行中' : '未启动'}',
    );
  }

  @override
  Future<void> onLoad() => ensureInitialPatchLoaded();

  /// 首次加载：拉取并应用首个补丁；远程失败时回退本地缓存补丁。
  /// 全部失败只上报错误，不抛异常阻塞引擎。
  Future<bool> ensureInitialPatchLoaded() async {
    if (_disposed) return false;
    if (_initialLoadAttempted && _session != null) return true;
    _initialLoadAttempted = true;
    String failure;
    try {
      final patch = await patchManager.fetchCurrent();
      if (patch != null) {
        _usingCache = false;
        final ok = applyPatch(patch, hot: false);
        if (ok) await _saveCache(patch);
        return ok;
      }
      failure = '未找到补丁：请先用 dynamic_flame_generator 构建 manifest.json 与脚本';
    } on PatchFormatException catch (e) {
      failure = '补丁加载失败: ${e.message}';
    } catch (e) {
      failure = '补丁加载异常: $e';
    }
    if (await _loadCachedPatch()) return true;
    host.reportError(failure);
    return false;
  }

  /// 尝试从本地缓存启动（只有缓存补丁校验通过并成功激活才算成功）。
  Future<bool> _loadCachedPatch() async {
    final cache = this.cache;
    if (cache == null) return false;
    try {
      final cached = await cache.load();
      if (cached == null) return false;
      final previous = _usingCache;
      _usingCache = true;
      final ok = applyPatch(cached, hot: false);
      if (!ok) {
        _usingCache = previous;
        _publishStatus();
      }
      return ok;
    } catch (_) {
      return false;
    }
  }

  Future<void> _saveCache(ResolvedPatch patch) async {
    final cache = this.cache;
    if (cache == null) return;
    try {
      await cache.save(patch);
    } catch (_) {
      // 缓存写入失败不影响当前补丁运行。
    }
  }

  /// 激活一份已校验的补丁。
  ///
  /// [hot] 为 true 且已有运行中的会话时执行“保状态热切换”：
  /// 1. 旧脚本取字段快照（失败则中止，不碰旧会话）；
  /// 2. 在同一 JS 引擎里加载新版本的模块图（入口模块 + 相对 import 的依赖 +
  ///    `flame.js` / `runtime.js`，按 buildId 命名空间隔离），再实例化入口类 + 回填快照 +
  ///    `onLoad()` / `onMount()`；任一步失败都整体丢弃，旧场景继续原样运行；
  /// 3. 成功后切换活动场景并回调旧场景 `onRemove()` / `onDispose()`。宿主实体保持不变。
  bool applyPatch(ResolvedPatch patch, {bool hot = true}) {
    if (_disposed) {
      host.reportError('运行时已释放');
      return false;
    }
    final engine = _engine;
    if (engine == null) {
      host.reportError('JS 引擎未初始化');
      return false;
    }
    final entry = patch.manifest.scriptById(scriptId);
    if (entry == null) {
      final available = patch.manifest.scripts.map((s) => s.id).join(', ');
      host.reportError('补丁 ${patch.buildId} 不含脚本 "$scriptId"（可用: $available）');
      return false;
    }
    final old = _session;
    final isHotSwap = hot && old != null;

    String? snapshot;
    if (isHotSwap) {
      snapshot = old.snapshotJson();
      if (snapshot == null) {
        host.reportError('热更新中止：旧脚本状态快照失败，保持旧版本继续运行');
        return false;
      }
    }

    final ScriptSession fresh;
    try {
      fresh = ScriptSession.load(
        engine: engine,
        buildId: patch.buildId,
        entry: entry,
        moduleSources: patch.moduleSources,
        onError: host.reportError,
        snapshotJson: snapshot,
      );
    } catch (e) {
      host.reportError('${isHotSwap ? '热更新失败，保持旧版本运行' : '脚本启动失败'}: $e');
      return false;
    }

    _session = fresh;
    _activePatch = patch;
    // 热切换成功时旧场景的 onRemove/onDispose 已在 JS 侧回调过，这里只标记旧会话失效。
    old?.dispose();
    if (isHotSwap) _hotSwapCount++;
    _publishStatus();
    return true;
  }

  /// 检查补丁源是否有新版本；有则热切换。返回是否发生了切换。
  Future<bool> checkForPatch() async {
    if (_disposed || _polling) return false;
    _polling = true;
    try {
      final patch = await patchManager.fetchCurrent();
      if (patch == null) {
        // 正在使用本地缓存时，远程清单消失静默保持离线可玩状态。
        if (!_usingCache) {
          host.reportError('补丁清单消失（manifest.json 不存在）');
        }
        return false;
      }
      if (patch.buildId == _activePatch?.buildId) {
        if (_usingCache) {
          // 远程已恢复且与缓存一致：切回在线状态，不清空已有会话。
          _usingCache = false;
          _publishStatus();
        }
        return false;
      }
      final swapped = applyPatch(patch, hot: true);
      if (swapped) {
        _usingCache = false;
        _publishStatus();
        await _saveCache(patch);
      }
      return swapped;
    } on PatchFormatException catch (e) {
      // 离线缓存运行时，远程不可用/异常不覆盖掉当前可玩的缓存版本。
      if (!_usingCache) {
        host.reportError('补丁校验失败（保持当前版本）: ${e.message}');
      }
      return false;
    } catch (e) {
      if (!_usingCache) {
        host.reportError('补丁检查异常（保持当前版本）: $e');
      }
      return false;
    } finally {
      _polling = false;
    }
  }

  /// 开启自动轮询热更新（开发模式：监听目录 / 线上：定时拉清单）。
  void enableAutoReload({Duration interval = const Duration(seconds: 1)}) {
    _autoReloadSeconds = interval.inMicroseconds / 1000000.0;
    _pollAccumulator = 0;
  }

  void disableAutoReload() {
    _autoReloadSeconds = null;
  }

  @override
  void update(double dt) {
    if (_disposed) return;
    final session = _session;
    if (session != null) {
      session.tick(dt);
      // 脚本 tick 结束后消费本帧 tapped（边沿触发只在本帧有效）。
      host.input.endFrame();
    }
    final interval = _autoReloadSeconds;
    if (interval != null && !_polling) {
      _pollAccumulator += dt;
      if (_pollAccumulator >= interval) {
        _pollAccumulator = 0;
        unawaited(checkForPatch());
      }
    }
  }

  @override
  void onRemove() => _teardown();

  @override
  void onDispose() => _teardown();

  void _teardown() {
    if (_disposed) return;
    _disposed = true;
    _autoReloadSeconds = null;
    final session = _session;
    _session = null;
    session?.stop();
    session?.dispose();
    _engine?.dispose();
    _engine = null;
  }
}
