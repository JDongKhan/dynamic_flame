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
}
