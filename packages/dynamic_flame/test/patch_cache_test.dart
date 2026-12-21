import 'dart:async';
import 'dart:io';

import 'package:dynamic_flame/dynamic_flame.dart';
import 'package:flame/game.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

const _theme = {'player': SpriteStyle.circle(size: 20, color: Color(0xFFFFFFFF))};

Map<String, String> _patchFiles({required String buildId, required String js}) {
  return buildPatchFiles(
    buildId: buildId,
    id: 'scene',
    entry: 'Scene',
    file: 'scene.js',
    modules: {'scene.js': js},
  );
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() ready, {
  String? reason,
}) async {
  for (var i = 0; i < 200 && !ready(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await tester.pump();
  }
  expect(ready(), isTrue, reason: reason);
}

/// 可统计调用的补丁源：用于验证“无更新不下载模块”“启动检查防重”等行为。
class _CountingSource implements PatchSource {
  Map<String, String>? files;
  bool failCheck = false;
  Completer<void>? gate;
  int manifestCalls = 0;
  int moduleCalls = 0;

  _CountingSource(this.files);

  @override
  Future<PatchManifest?> loadManifest() async {
    manifestCalls++;
    final g = gate;
    if (g != null) await g.future;
    if (failCheck) {
      throw const PatchFormatException('Connection refused');
    }
    final current = files;
    if (current == null) return null;
    return MemoryPatchSource(current).loadManifest();
  }

  @override
  Future<String> loadModule(String path) async {
    moduleCalls++;
    final current = files;
    if (current == null) {
      throw const PatchFormatException('Connection refused');
    }
    return MemoryPatchSource(current).loadModule(path);
  }
}

class _OfflineCapableSource implements PatchSource {
  Map<String, String>? files;
  bool offline;

  _OfflineCapableSource(this.files, {this.offline = false});

  @override
  Future<PatchManifest?> loadManifest() async {
    if (offline) {
      throw const PatchFormatException(
        '拉取补丁 zip 失败（http://127.0.0.1:8765/patch/dynamic_flame_example.zip）: Connection refused',
      );
    }
    final current = files;
    if (current == null) return null;
    return MemoryPatchSource(current).loadManifest();
  }

  @override
  Future<String> loadModule(String path) async {
    if (offline) {
      throw const PatchFormatException('Connection refused');
    }
    return MemoryPatchSource(files!).loadModule(path);
  }
}

void main() {
  test('LocalPatchCache: 保存并可重新加载校验通过的补丁，损坏缓存抛 PatchFormatException', () async {
    final dir = Directory.systemTemp.createTempSync('df_cache_test_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cache = LocalPatchCache(dir.path);
    final patch = await PatchManager(
      MemoryPatchSource(_patchFiles(buildId: 'b1', js: sceneV1Js)),
    ).fetchCurrent();

    expect(await cache.load(), isNull);
    await cache.save(patch!);
    expect(File(cache.cacheFilePath).existsSync(), isTrue);

    final loaded = await cache.load();
    expect(loaded, isNotNull);
    expect(loaded!.buildId, 'b1');
    expect(loaded.moduleSources, patch.moduleSources);

    // 损坏缓存不能被当作有效补丁加载
    await File(cache.cacheFilePath).writeAsString('broken');
    await expectLater(cache.load(), throwsA(isA<PatchFormatException>()));
  });

  testWidgets('ScriptPatchRuntime: 在线首次加载成功后自动写入本地缓存',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('df_cache_online_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cache = LocalPatchCache(dir.path);
    final runtime = ScriptPatchRuntime(
      scriptId: 'scene',
      patchManager: PatchManager(
        _OfflineCapableSource(_patchFiles(buildId: 'b1', js: sceneV1Js)),
      ),
      cache: cache,
    );
    final game = DynamicFlameGame(runtime: runtime, spriteTheme: _theme);
    await tester.runAsync(() async {
      await tester.pumpWidget(GameWidget(game: game));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => runtime.session != null || game.status.value.lastError != null,
        reason: game.status.value.lastError ?? 'initial load timeout',
      );
      expect(runtime.buildId, 'b1');
      expect(runtime.usingCache, isFalse);
      expect(game.status.value.lastError, isNull);
      await _pumpUntil(
        tester,
        () => File(cache.cacheFilePath).existsSync(),
        reason: 'cache file should be written after online load',
      );
      expect((await cache.load())!.buildId, 'b1');
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });

  testWidgets('ScriptPatchRuntime: 服务不可用时回退本地缓存，恢复后热更并刷新缓存',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('df_cache_offline_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cache = LocalPatchCache(dir.path);
    final source = _OfflineCapableSource(null, offline: true);
    final runtime = ScriptPatchRuntime(
      scriptId: 'scene',
      patchManager: PatchManager(source),
      cache: cache,
    );
    final game = DynamicFlameGame(runtime: runtime, spriteTheme: _theme);
    await tester.runAsync(() async {
      final seed = await PatchManager(
        MemoryPatchSource(_patchFiles(buildId: 'b1', js: sceneV1Js)),
      ).fetchCurrent();
      await cache.save(seed!);
      await tester.pumpWidget(GameWidget(game: game));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => runtime.session != null || game.status.value.lastError != null,
        reason: game.status.value.lastError ?? 'offline load timeout',
      );
      // 远程不可用时使用本地缓存启动，不显示红色错误
      expect(runtime.buildId, 'b1');
      expect(runtime.usingCache, isTrue);
      expect(game.status.value.lastError, isNull);
      expect(game.status.value.summary, contains('本地缓存'));
      // 检查更新异常：跳过更新并提示，但游戏仍用本地缓存正常启动
      expect(game.status.value.summary, contains('检查更新异常'));

      // 离线轮询失败静默，不覆盖缓存版本状态
      expect(await runtime.checkForPatch(), isFalse);
      expect(runtime.buildId, 'b1');
      expect(runtime.usingCache, isTrue);
      expect(game.status.value.lastError, isNull);

      // 服务恢复且有新版本：热切换成功、清除缓存标记并刷新缓存
      source.offline = false;
      source.files = _patchFiles(buildId: 'b2', js: sceneV2Js);
      expect(await runtime.checkForPatch(), isTrue);
      expect(runtime.buildId, 'b2');
      expect(runtime.usingCache, isFalse);
      expect(runtime.hotSwapCount, 1);
      expect(game.status.value.lastError, isNull);
      expect(game.status.value.summary, isNot(contains('本地缓存')));
      await _pumpUntil(
        tester,
        () => cache.cacheFilePath.isNotEmpty,
      );
      expect((await cache.load())!.buildId, 'b2');

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });

  testWidgets('ScriptPatchRuntime: 启动无更新时跳过资源下载，直接用本地缓存启动',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('df_cache_noupdate_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cache = LocalPatchCache(dir.path);
    final source = _CountingSource(_patchFiles(buildId: 'b1', js: sceneV1Js));
    final runtime = ScriptPatchRuntime(
      scriptId: 'scene',
      patchManager: PatchManager(source),
      cache: cache,
    );
    final game = DynamicFlameGame(runtime: runtime, spriteTheme: _theme);
    await tester.runAsync(() async {
      final seed = await PatchManager(
        MemoryPatchSource(_patchFiles(buildId: 'b1', js: sceneV1Js)),
      ).fetchCurrent();
      await cache.save(seed!);
      await tester.pumpWidget(GameWidget(game: game));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => runtime.session != null || game.status.value.lastError != null,
        reason: game.status.value.lastError ?? 'no-update startup timeout',
      );
      expect(runtime.buildId, 'b1');
      expect(runtime.usingCache, isFalse);
      expect(game.status.value.lastError, isNull);
      expect(game.status.value.summary, isNot(contains('检查更新异常')));
      // 只做了一次清单检查，没有下载任何模块资源（scene.js/runtime.js）
      expect(source.manifestCalls, 1);
      expect(source.moduleCalls, 0);
      // 重复调用 ensureInitialPatchLoaded 不再检查/重复切换
      expect(await runtime.ensureInitialPatchLoaded(), isTrue);
      expect(source.manifestCalls, 1);
      expect(runtime.hotSwapCount, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });

  testWidgets('ScriptPatchRuntime: 启动发现新版本时下载更新并覆盖缓存',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('df_cache_update_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cache = LocalPatchCache(dir.path);
    final source = _CountingSource(_patchFiles(buildId: 'b2', js: sceneV2Js));
    final runtime = ScriptPatchRuntime(
      scriptId: 'scene',
      patchManager: PatchManager(source),
      cache: cache,
    );
    final game = DynamicFlameGame(runtime: runtime, spriteTheme: _theme);
    await tester.runAsync(() async {
      final seed = await PatchManager(
        MemoryPatchSource(_patchFiles(buildId: 'b1', js: sceneV1Js)),
      ).fetchCurrent();
      await cache.save(seed!);
      await tester.pumpWidget(GameWidget(game: game));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => runtime.session != null || game.status.value.lastError != null,
        reason: game.status.value.lastError ?? 'update startup timeout',
      );
      expect(runtime.buildId, 'b2');
      expect(runtime.usingCache, isFalse);
      expect(game.status.value.lastError, isNull);
      expect(game.hud.value.value.message, 'v2 running');
      // 检查清单 1 次 + 下载完整补丁时再读清单 1 次；模块已全部拉取
      expect(source.manifestCalls, 2);
      expect(source.moduleCalls, 2);
      // 启动流程在应用成功后异步写缓存：等缓存内容真正切换为 b2
      for (var i = 0; i < 200; i++) {
        final cached = await cache.load();
        if (cached?.buildId == 'b2') break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
      expect((await cache.load())!.buildId, 'b2');
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });

  testWidgets('ScriptPatchRuntime: 启动检查进行中重复调用共享同一次检查（防重）',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('df_cache_dedupe_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cache = LocalPatchCache(dir.path);
    final source = _CountingSource(_patchFiles(buildId: 'b1', js: sceneV1Js));
    final runtime = ScriptPatchRuntime(
      scriptId: 'scene',
      patchManager: PatchManager(source),
      cache: cache,
    );
    final game = DynamicFlameGame(runtime: runtime, spriteTheme: _theme);
    await tester.runAsync(() async {
      final seed = await PatchManager(
        MemoryPatchSource(_patchFiles(buildId: 'b1', js: sceneV1Js)),
      ).fetchCurrent();
      await cache.save(seed!);
      final gate = Completer<void>();
      source.gate = gate;
      await tester.pumpWidget(GameWidget(game: game));
      await tester.pump();
      // 启动清单检查被 gate 卡住时，再并发调用两次 ensureInitialPatchLoaded
      final a = runtime.ensureInitialPatchLoaded();
      final b = runtime.ensureInitialPatchLoaded();
      // 先等缓存读取完成、清单检查真正发起（被 gate 卡住）
      for (var i = 0; i < 100 && source.manifestCalls == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await tester.pump();
      }
      expect(source.manifestCalls, 1);
      gate.complete();
      expect(await a, isTrue);
      expect(await b, isTrue);
      expect(runtime.buildId, 'b1');
      expect(source.manifestCalls, 1);
      expect(source.moduleCalls, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });
}
