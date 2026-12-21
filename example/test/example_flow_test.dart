import 'dart:convert';
import 'dart:io';

import 'package:dynamic_flame/dynamic_flame.dart';
import 'package:dynamic_flame_example/flame_svg_adapter.dart';
import 'package:dynamic_flame_example/main.dart';
import 'package:dynamic_flame_example/scripts/shooter_scene.dart';
import 'package:flame_svg/flame_svg.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// 找到 example 根目录（兼容从 workspace 根或 example 目录运行 flutter test）。
Directory _exampleRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    for (final candidate in [
      dir,
      Directory('${dir.path}/example'),
    ]) {
      if (File('${candidate.path}/patch/manifest.json').existsSync() &&
          File('${candidate.path}/lib/scripts/shooter_scene.dart').existsSync() &&
          File('${candidate.path}/patch.zip').existsSync()) {
        return candidate;
      }
    }
    dir = dir.parent;
  }
  throw StateError('找不到 example 目录（从 ${Directory.current.path} 起）');
}

const _step = 1 / 60;

/// 等待 App 完成 SVG 预加载并挂载出 DynamicFlameView。
Future<void> _waitForGameView(WidgetTester tester) async {
  for (var i = 0;
      i < 200 && find.byType(DynamicFlameView).evaluate().isEmpty;
      i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await tester.pump();
  }
  expect(find.byType(DynamicFlameView), findsOneWidget);
}

/// 读取示例真实 SVG 资源，构造成宿主预加载表并注册到游戏。
Future<Map<String, Svg>> _loadDemoSvg(Directory root) async {
  final svg = await Svg.loadFromString(
    File('${root.path}/assets/svg/player.svg').readAsStringSync(),
  );
  return {'player.svg': svg};
}

Future<void> _registerDemoSvg(DynamicFlameGame game, Directory root) async {
  registerFlameSvgTypes(game.flameRegistry, await _loadDemoSvg(root));
}

void _copyDirectory(Directory src, Directory dst) {
  dst.createSync(recursive: true);
  for (final entity in src.listSync(recursive: true)) {
    if (entity is! File) continue;
    final rel = entity.path.substring(src.path.length + 1);
    final target = File('${dst.path}/$rel');
    target.parent.createSync(recursive: true);
    entity.copySync(target.path);
  }
}

/// 测试专用热更版本：复制 example/lib/scripts 到临时目录并改出 v2 玩法配置
/// （双发新增 plasma、HUD 文案带 v2），再用真实构建 CLI 打成临时补丁；
/// 不依赖 fixtures，也不污染 example/lib → example/patch 唯一正式产物。
Future<String> _buildV2Patch(Directory root) async {
  // 临时源码必须放在 workspace 内的 example 目录下，analyzer 才能沿目录树找到
  // package_config 解析 dynamic_flame_script / annotations（系统临时目录不行）。
  final tmp = Directory(
    '${root.path}/.tmp_v2_${DateTime.now().microsecondsSinceEpoch}',
  )..createSync(recursive: true);
  final src = Directory('${tmp.path}/src');
  final out = Directory('${tmp.path}/out');
  final zip = File('${tmp.path}/out.zip');
  addTearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });
  _copyDirectory(Directory('${root.path}/lib/scripts'), src);

  final cfg = File('${src.path}/model/config.dart');
  var cfgText = cfg.readAsStringSync();
  cfgText = cfgText.replaceFirst(
    "static final List<String> firePattern = ['normal'];",
    "static final List<String> firePattern = ['normal', 'plasma'];",
  );
  cfgText = cfgText.replaceFirst(
    "BulletSpec('normal', 10, 560, 7, VisualSpec('rect', 0xFFFFE066, 8, 18)),",
    "BulletSpec('normal', 10, 560, 7, VisualSpec('rect', 0xFFFFE066, 8, 18)),\n"
        "    BulletSpec('plasma', 20, 700, 8, VisualSpec('rect', 0xFFFF9F43, 10, 26)),",
  );
  cfg.writeAsStringSync(cfgText);

  final scene = File('${src.path}/shooter_scene.dart');
  scene.writeAsStringSync(
    scene.readAsStringSync().replaceFirst(
      '''  void onLoad() {
    if (restored) {
      return;
    }
    startFresh();
  }''',
      '''  void onLoad() {
    if (restored) {
      Hud.setMessage('v2 热更成功：双发速射（进度已保留）');
      return;
    }
    startFresh();
  }''',
    ),
  );

  // 生成器依赖 analyzer 的 Dart SDK 布局，不能和 flutter_tester 共用进程，
  // 因此测试里通过真实 CLI 构建临时补丁目录 + zip。
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '';
  final candidate = '$flutterRoot/bin/dart';
  final dart = File(candidate).existsSync() ? candidate : 'dart';
  final result = await Process.run(
    dart,
    [
      'run',
      'packages/dynamic_flame_generator/bin/build_patch.dart',
      '--src',
      src.path,
      '--out',
      out.path,
      '--zip',
      zip.path,
      '--js',
      '${root.path}/js',
    ],
    workingDirectory: root.parent.path,
  );
  if (result.exitCode != 0) {
    throw StateError('构建 v2 测试补丁失败:\n${result.stdout}\n${result.stderr}');
  }
  return out.path;
}

void _key(InputState input, LogicalKeyboardKey key, {required bool down}) {
  final physical = key == LogicalKeyboardKey.arrowRight
      ? PhysicalKeyboardKey.arrowRight
      : PhysicalKeyboardKey.space;
  input.handleKeyEvent(down
      ? KeyDownEvent(physicalKey: physical, logicalKey: key, timeStamp: Duration.zero)
      : KeyUpEvent(physicalKey: physical, logicalKey: key, timeStamp: Duration.zero));
}

({DynamicFlameGame game, ScriptPatchRuntime runtime}) _jsGame() {
  final runtime = ScriptPatchRuntime(
    scriptId: 'shooter_scene',
    patchManager: PatchManager(MemoryPatchSource({})),
  );
  return (game: DynamicFlameGame(runtime: runtime), runtime: runtime);
}

/// 60 帧：前 10 帧按住 ArrowRight，之后松开。
void _driveJs(DynamicFlameGame game, ScriptPatchRuntime runtime) {
  _key(game.input, LogicalKeyboardKey.arrowRight, down: true);
  for (var i = 0; i < 60; i++) {
    if (i == 10) _key(game.input, LogicalKeyboardKey.arrowRight, down: false);
    expect(runtime.session!.tick(_step), isTrue,
        reason: game.status.value.lastError);
    game.input.endFrame();
  }
}

Map<String, dynamic> _snapshotOfNative(ShooterScene s) => {
      'score': s.score,
      'elapsed': s.elapsed,
      'playerX': s.playerX,
      'playerY': s.playerY,
      'bullets': [
        for (final b in s.bullets) {'kind': b.kind, 'x': b.x, 'y': b.y}
      ],
      'enemies': [
        for (final e in s.enemies)
          {
            'kind': e.kind,
            'x': e.x,
            'y': e.y,
            'hp': e.hp,
            'speed': e.speed,
            'phase': e.phase,
          }
      ],
    };

Map<String, dynamic> _jsViewOf(Map<String, dynamic> snap) => {
      'score': snap['score'],
      'elapsed': snap['elapsed'],
      'playerX': snap['playerX'],
      'playerY': snap['playerY'],
      'bullets': [
        for (final b in (snap['bullets'] as List))
          {'kind': b['kind'], 'x': b['x'], 'y': b['y']}
      ],
      'enemies': [
        for (final e in (snap['enemies'] as List))
          {
            'kind': e['kind'],
            'x': e['x'],
            'y': e['y'],
            'hp': e['hp'],
            'speed': e['speed'],
            'phase': e['phase'],
          }
      ],
    };

/// 递归比较 JSON 值：数值允许极小浮点误差（Dart / JS 的 libm 实现差异），
/// 其余（字符串 / bool / null / 结构 / 集合长度）必须完全一致。
void _expectJsonClose(dynamic actual, dynamic expected, String path) {
  if (expected is num && actual is num) {
    expect((actual - expected).abs(), lessThan(1e-6), reason: '$path: $actual vs $expected');
    return;
  }
  if (expected is Map) {
    expect(actual, isA<Map>(), reason: path);
    expect((actual as Map).keys.toSet(), expected.keys.toSet(), reason: '$path keys');
    for (final k in expected.keys) {
      _expectJsonClose(actual[k], expected[k], '$path.$k');
    }
    return;
  }
  if (expected is List) {
    expect(actual, isA<List>(), reason: path);
    expect((actual as List).length, expected.length, reason: '$path.length');
    for (var i = 0; i < expected.length; i++) {
      _expectJsonClose(actual[i], expected[i], '$path[$i]');
    }
    return;
  }
  expect(actual, expected, reason: path);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('生成的 v1/v2 补丁可加载，并且 v1→v2 热切换保留实体与进度、新弹种与配置生效', () async {
    final root = _exampleRoot();

    final v2Dir = await _buildV2Patch(root);
    final v1 = await PatchManager(
      DirectoryPatchSource('${root.path}/patch'),
    ).fetchCurrent();
    final v2 = await PatchManager(
      DirectoryPatchSource(v2Dir),
    ).fetchCurrent();
    expect(v1, isNotNull);
    expect(v2, isNotNull);
    expect(v1!.buildId, isNot(v2!.buildId));
    expect(v1.manifest.scriptById('shooter_scene')!.entry, 'ShooterScene');
    expect(v2.manifest.scriptById('shooter_scene')!.entry, 'ShooterScene');
    expect(v1.moduleSources, contains('packages/flame_svg.js'));
    expect(v2.moduleSources, contains('packages/flame_svg.js'));
    expect(v1.moduleSources.keys, containsAll(['flame.js', 'runtime.js']));
    expect(v1.moduleSources['flame.js'], isNot(contains('GameScript')));
    expect(v1.moduleSources['runtime.js'], contains('export class GameScript'));
    expect(
      v1.moduleSources['scripts/shooter_scene.js'],
      contains("from '../packages/flame_svg.js'"),
    );

    final fixture = _jsGame();
    final game = fixture.game;
    final runtime = fixture.runtime;
    addTearDown(game.disposeForTest);
    await _registerDemoSvg(game, root);

    // ---- v1 启动并运行 1 秒：脚本自己用 SvgComponent/ShapeComponent 创建玩家/子弹/敌人 ----
    expect(runtime.applyPatch(v1, hot: false), isTrue,
        reason: game.status.value.lastError);
    expect(game.hud.value.value.score, 0);
    expect(game.hud.value.value.message, contains('WASD'));
    expect(game.world.children.whereType<SvgComponent>(), hasLength(1));
    final snapStart =
        jsonDecode(runtime.session!.snapshotJson()!) as Map<String, dynamic>;
    expect(snapStart['player'], isA<Map>());
    expect((snapStart['player'] as Map)['\$ref'], 'SvgComponent');

    _driveJs(game, runtime);
    expect(game.status.value.lastError, isNull);

    final snapV1 =
        jsonDecode(runtime.session!.snapshotJson()!) as Map<String, dynamic>;
    final componentsBeforeSwap = game.world.children.length;
    expect((snapV1['bullets'] as List), isNotEmpty);
    expect((snapV1['enemies'] as List), isNotEmpty);

    // ---- 热切换到 v2（同一引擎、回填快照）----
    expect(runtime.applyPatch(v2, hot: true), isTrue,
        reason: game.status.value.lastError);
    expect(runtime.hotSwapCount, 1);
    expect(game.world.children.length, componentsBeforeSwap,
        reason: '热切换不应清理脚本创建的 Flame 组件');
    expect(game.hud.value.value.message, contains('v2'));
    final snapAfterSwap =
        jsonDecode(runtime.session!.snapshotJson()!) as Map<String, dynamic>;
    expect(snapAfterSwap['score'], snapV1['score']);
    expect(snapAfterSwap['elapsed'], snapV1['elapsed']);
    expect((snapAfterSwap['bullets'] as List).length,
        (snapV1['bullets'] as List).length);
    // 代理字段以 $ref 持久化：新版本还原后仍指向同一个真实 Flame 组件句柄。
    expect((snapAfterSwap['player'] as Map)['h'],
        (snapV1['player'] as Map)['h']);
    expect(
      ((snapAfterSwap['bullets'] as List).first as Map)['visual']['h'],
      ((snapV1['bullets'] as List).first as Map)['visual']['h'],
    );

    // ---- v2 运行 0.3 秒：新配置 firePattern 双发 normal + plasma ----
    for (var i = 0; i < 18; i++) {
      expect(runtime.session!.tick(_step), isTrue, reason: game.status.value.lastError);
      game.input.endFrame();
    }
    expect(game.status.value.lastError, isNull);
    final snapV2 =
        jsonDecode(runtime.session!.snapshotJson()!) as Map<String, dynamic>;
    final kinds = [
      for (final b in (snapV2['bullets'] as List)) b['kind'] as String
    ];
    expect(kinds, contains('plasma'), reason: 'v2 新增的 plasma 弹种应由热更配置生效');
    expect(kinds, contains('normal'));
  });

  test('同一个 ShooterScene 类：Dart 原生运行 vs 翻译成 JS 热加载，60 帧状态一致', () async {
    final root = _exampleRoot();
    final v1 = await PatchManager(
      DirectoryPatchSource('${root.path}/patch'),
    ).fetchCurrent();
    expect(v1, isNotNull);

    // ---- 原生模式：Dart VM 直接运行 ShooterScene（SvgComponent/ShapeComponent/world/Hud 走宿主）----
    final svgs = await _loadDemoSvg(root);
    final nativeScene = ShooterScene();
    final nativeRuntime = NativeSceneRuntime(nativeScene);
    final nativeGame = DynamicFlameGame(runtime: nativeRuntime);
    registerFlameSvgTypes(nativeGame.flameRegistry, svgs);
    final runner = NativeSceneRunner(nativeGame, nativeScene);
    final nativeErrors = <String>[];
    nativeGame.bridge.addErrorSink(nativeErrors.add);
    await runner.start();
    _key(nativeGame.input, LogicalKeyboardKey.arrowRight, down: true);
    for (var i = 0; i < 60; i++) {
      if (i == 10) _key(nativeGame.input, LogicalKeyboardKey.arrowRight, down: false);
      runner.tick(_step);
    }
    final nativeSnap = _snapshotOfNative(nativeScene);
    final nativeWorldCount = nativeGame.world.children.length;
    final nativeScore = nativeGame.hud.value.value.score;
    final nativeMessage = nativeGame.hud.value.value.message;
    expect(nativeErrors, isEmpty);
    expect((nativeSnap['bullets'] as List), isNotEmpty);
    expect((nativeSnap['enemies'] as List), isNotEmpty);
    runner.stop();
    nativeGame.disposeForTest();

    // ---- 脚本模式：同一份源码生成的 v1 JS 模块由 DynamicFlameGame 动态加载 ----
    final jsFixture = _jsGame();
    final jsGame = jsFixture.game;
    final jsRuntime = jsFixture.runtime;
    addTearDown(jsGame.disposeForTest);
    registerFlameSvgTypes(jsGame.flameRegistry, svgs);
    expect(jsRuntime.applyPatch(v1!, hot: false), isTrue,
        reason: jsGame.status.value.lastError);
    _driveJs(jsGame, jsRuntime);
    expect(jsGame.status.value.lastError, isNull);

    final jsSnap =
        jsonDecode(jsRuntime.session!.snapshotJson()!) as Map<String, dynamic>;
    expect(jsGame.world.children.length, nativeWorldCount);
    expect(jsGame.hud.value.value.score, nativeScore);
    expect(jsGame.hud.value.value.message, nativeMessage);
    _expectJsonClose(_jsViewOf(jsSnap), nativeSnap, 'snapshot');
  });

  testWidgets('示例 App 使用资源补丁可启动并运行', (tester) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(DynamicFlameDemoApp(patchSource: AssetPatchSource()));
      await tester.pump();
      await _waitForGameView(tester);
      final view = tester.widget<DynamicFlameView>(find.byType(DynamicFlameView));
      final game = view.game;
      final runtime = game.runtime as ScriptPatchRuntime;
      for (var i = 0;
          i < 200 &&
              runtime.session == null &&
              game.status.value.lastError == null;
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
      expect(game.status.value.lastError, isNull);
      expect(runtime.session, isNotNull);
      expect(runtime.buildId, isNotNull);
      expect(game.world.children.length, greaterThanOrEqualTo(2)); // backdrop + player
      expect(game.world.children.whereType<SvgComponent>(), hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });

  testWidgets('示例 App 支持在 JS 热更与原生 Dart 模式间切换', (tester) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(DynamicFlameDemoApp(patchSource: AssetPatchSource()));
      await tester.pump();
      await _waitForGameView(tester);

      DynamicFlameView view() =>
          tester.widget<DynamicFlameView>(find.byType(DynamicFlameView));

      // 默认 JS 热更模式：等待资源补丁加载完成。
      final jsGame = view().game;
      final jsRuntime = jsGame.runtime as ScriptPatchRuntime;
      for (var i = 0;
          i < 200 &&
              jsRuntime.session == null &&
              jsGame.status.value.lastError == null;
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
      expect(jsGame.status.value.lastError, isNull);
      expect(jsRuntime.session, isNotNull);

      // 切到原生 Dart：旧 JS 游戏被释放，新游戏直接运行 ShooterScene。
      await tester.tap(find.byKey(const ValueKey('mode-switch-native')));
      await tester.pump();
      await tester.pump();
      final nativeGame = view().game;
      expect(nativeGame.runtime, isA<NativeSceneRuntime>());
      expect(jsRuntime.session, isNull, reason: '旧 JS 引擎应随旧 GameWidget 销毁而释放');
      for (var i = 0;
          i < 200 &&
              (!(nativeGame.runtime as NativeSceneRuntime).isRunning ||
                  nativeGame.world.children.length < 2) &&
              nativeGame.status.value.lastError == null;
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
      expect(nativeGame.status.value.lastError, isNull);
      expect(nativeGame.world.children.length, greaterThanOrEqualTo(2));

      // 切回 JS 热更：重新创建引擎并加载资源补丁。
      await tester.tap(find.byKey(const ValueKey('mode-switch-js')));
      await tester.pump();
      await tester.pump();
      final jsGame2 = view().game;
      final jsRuntime2 = jsGame2.runtime as ScriptPatchRuntime;
      for (var i = 0;
          i < 200 &&
              jsRuntime2.session == null &&
              jsGame2.status.value.lastError == null;
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
      expect(jsGame2.status.value.lastError, isNull);
      expect(jsRuntime2.session, isNotNull);
      expect(jsRuntime2.buildId, isNotNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });
}
