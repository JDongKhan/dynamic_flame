import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:dynamic_flame/dynamic_flame.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart';
import 'package:flame/components.dart';
import 'package:flutter/painting.dart';

/// 测试用原生能力宿主：把 [FlameNativeHost] 落到 EntityStore / HudState / InputState。
///
/// 与 `DynamicFlameGame` 里的 `_GameNativeHost` 同构，供不依赖 Flame 游戏循环的
/// 桥接 / 会话测试使用。
class TestNativeHost implements FlameNativeHost {
  TestNativeHost({
    required this.store,
    required this.hud,
    required this.input,
    required this.registry,
    this.viewWidth = 480,
    this.viewHeight = 800,
  });

  final EntityStore store;
  final HudState hud;
  final InputState input;
  final FlameProxyRegistry registry;
  final double viewWidth;
  final double viewHeight;

  @override
  int spawn({
    required String sprite,
    num x = 0,
    num y = 0,
    num rotation = 0,
    num scale = 1,
    num alpha = 1,
    int layer = 0,
  }) =>
      store.spawn(
        sprite: sprite,
        x: x.toDouble(),
        y: y.toDouble(),
        rotation: rotation.toDouble(),
        scale: scale.toDouble(),
        alpha: alpha.toDouble(),
        layer: layer,
      );

  @override
  void destroy(int id) => store.destroy(id);

  @override
  void moveTo(int id, num x, num y) => store.moveTo(id, x.toDouble(), y.toDouble());

  @override
  void setRotation(int id, num rotation) => store.setRotation(id, rotation.toDouble());

  @override
  void setScale(int id, num scale) => store.setScale(id, scale.toDouble());

  @override
  void setAlpha(int id, num alpha) => store.setAlpha(id, alpha.toDouble());

  @override
  void setSprite(int id, String sprite) => store.setSprite(id, sprite);

  @override
  double get axisX => input.axisX;

  @override
  double get axisY => input.axisY;

  @override
  double get pointerX => input.pointerLocalX * 2;

  @override
  double get pointerY => input.pointerLocalY * 2;

  @override
  bool get pointerDown => input.pointerDown;

  @override
  bool isKeyDown(String key) => input.isKeyDown(key);

  @override
  bool isKeyTapped(String key) => input.isKeyTapped(key);

  @override
  void setScore(int score) => hud.setScore(score);

  @override
  void setGameOver(bool over) => hud.setGameOver(over);

  @override
  void setMessage(String text) => hud.setMessage(text);

  // ---- Flame 对象代理 ----
  @override
  int get flameWorldHandle => registry.worldHandle;

  @override
  int get flameGameHandle => registry.gameHandle;

  @override
  int get flameCameraHandle => registry.cameraHandle;

  @override
  int get flameSizeHandle => registry.sizeHandle;

  @override
  int handleCreate(String kind, String type, Object? args) =>
      registry.createHandle(kind, type, args) as int;

  @override
  Object? handleCall(int handle, String member, Object? args) =>
      registry.callHandle(handle, member, args);

  @override
  Object? handleGet(int handle, String property) =>
      registry.getHandle(handle, property);

  @override
  void handleSet(int handle, String property, Object? value) =>
      registry.setHandle(handle, property, value);

  @override
  int flameCreate(String type, Object? args) => registry.create(type, args);

  @override
  Object? flameCall(int handle, String member, Object? args) =>
      registry.call(handle, member, args);

  @override
  Object? flameGet(int handle, String property) => registry.get(handle, property);

  @override
  void flameSet(int handle, String property, Object? value) =>
      registry.set(handle, property, value);
}

/// 测试用主题：一个 player 圆形精灵。
const Map<String, SpriteStyle> kTestTheme = {
  'player': SpriteStyle.circle(size: 20, color: Color(0xFFFFFFFF)),
};

/// 搭一套与生成器产物同构的测试环境（宿主桥 + 原生能力宿主 + 引擎）。
class TestRig {
  TestRig({Map<String, Function> hostMethods = const {}}) {
    bridge = HostBridge();
    bridge.addErrorSink(errors.add);
    world = World();
    camera = CameraComponent.withFixedResolution(width: 480, height: 800);
    gameRoot = Component();
    gameSize = Vector2(480, 800);
    store = EntityStore(world: world, theme: kTestTheme, onError: errors.add);
    hud = HudState();
    input = InputState();
    flameRegistry = FlameProxyRegistry(
      world: world,
      camera: camera,
      game: gameRoot,
      size: gameSize,
      onError: errors.add,
    );
    nativeHost = TestNativeHost(
      store: store,
      hud: hud,
      input: input,
      registry: flameRegistry,
    );
    FlameNative.bind(nativeHost);
    registerFlameCapabilityChannels(bridge, nativeHost: nativeHost);
    registerHandleChannels(bridge, nativeHost: nativeHost);
    hostMethods.forEach(bridge.registerHostMethod);
    engine = ScriptEngine(bridge: bridge, onError: errors.add);
  }

  late final HostBridge bridge;
  late final World world;
  late final CameraComponent camera;
  late final Component gameRoot;
  late final Vector2 gameSize;
  late final FlameProxyRegistry flameRegistry;
  late final EntityStore store;
  late final HudState hud;
  late final InputState input;
  late final TestNativeHost nativeHost;
  late final ScriptEngine engine;
  final List<String> errors = [];

  /// 激活 JS 场景时传给 GameScene 的宿主上下文（与 ScriptPatchRuntime 一致）。
  String get sceneHostJson => jsonEncode(<String, Object?>{
        'world': <String, Object?>{
          r'$ref': 'World',
          'h': flameRegistry.worldHandle,
        },
        'camera': <String, Object?>{
          r'$ref': 'CameraComponent',
          'h': flameRegistry.cameraHandle,
        },
        'size': <String, Object?>{
          r'$ref': 'Vector2',
          'h': flameRegistry.sizeHandle,
        },
      });

  void dispose() {
    engine.dispose();
    hud.dispose();
    FlameNative.unbind(nativeHost);
  }
}

/// 给测试模块表补上补丁运行时基线 `runtime.js`（与生成器产物一致）。
Map<String, String> withRuntimeSupport(Map<String, String> modules) {
  if (modules.containsKey('runtime.js')) return modules;
  return <String, String>{'runtime.js': runtimeSupportJs, ...modules};
}

/// 组一份协议 1.1 的补丁文件表（manifest.json + 全部模块文件），用于
/// MemoryPatchSource 或测试用可变补丁源。[modules] 是 模块相对路径 → ES module 文本。
/// 自动补上 `runtime.js` 运行时基线（可用 [withRuntimeSupport] 自定义）。
Map<String, String> buildPatchFiles({
  required String buildId,
  required String id,
  required String entry,
  required String file,
  required Map<String, String> modules,
  String protocol = '1.1',
  String? overrideEntrySha,
}) {
  String shaOf(String js) => sha256.convert(utf8.encode(js)).toString();
  final allModules = withRuntimeSupport(modules);
  final manifestModules = <Map<String, dynamic>>[];
  final paths = allModules.keys.toList()..sort();
  for (final path in paths) {
    final js = allModules[path]!;
    manifestModules.add({
      'path': path,
      'sha256': shaOf(js),
      'size': utf8.encode(js).length,
    });
  }
  final entryJs = allModules[file] ?? '';
  return {
    'manifest.json': jsonEncode({
      'protocol': protocol,
      'buildId': buildId,
      'generator': 'test 0.1.0',
      'scripts': [
        {
          'id': id,
          'entry': entry,
          'file': file,
          'sha256': overrideEntrySha ?? shaOf(entryJs),
          'size': utf8.encode(entryJs).length,
        },
      ],
      'modules': manifestModules,
    }),
    ...allModules,
  };
}

/// 测试用 JS 场景模块 v1（ES module 文本，与生成器产物同构：能力类各自
/// `export class`，入口类 `export class Scene extends GameScene`，宿主注入
/// 成员方法体是唯一的 `_app_host_.invoke(...)` 出口）。
const String sceneV1Js = r"""
export class GameScene {
  constructor() {}
  onLoad() {}
  update(dt) {}
  onRemove() {}
}
export class Hud {
  static setScore(score) {
    return _app_host_.invoke("Hud.setScore", Array.prototype.slice.call(arguments));
  }
  static setGameOver(over) {
    return _app_host_.invoke("Hud.setGameOver", Array.prototype.slice.call(arguments));
  }
  static setMessage(text) {
    return _app_host_.invoke("Hud.setMessage", Array.prototype.slice.call(arguments));
  }
}
export class Input {
  static get axisX() {
    return _app_host_.invoke("Input.axisX", []);
  }
  static isKeyTapped(key) {
    return _app_host_.invoke("Input.isKeyTapped", Array.prototype.slice.call(arguments));
  }
}
export class Stage {
  static spawn(__o) {
    return _app_host_.invoke("Stage.spawn", arguments.length ? arguments[0] : {});
  }
  static destroy(id) {
    return _app_host_.invoke("Stage.destroy", Array.prototype.slice.call(arguments));
  }
  static moveTo(id, x, y) {
    return _app_host_.invoke("Stage.moveTo", Array.prototype.slice.call(arguments));
  }
}
export class Scene extends GameScene {
  constructor() {
    super();
    this.entityId = null;
    this.score = 0;
    this.frames = 0;
    this.done = false;
  }
  onLoad() {
    if (this.restored) {
      return;
    }
    this.score = 0;
    this.frames = 0;
    this.done = false;
    this.entityId = Stage.spawn({ sprite: "player", x: 100, y: 200 });
    Hud.setScore(this.score);
  }
  update(dt) {
    this.frames += 1;
    const ax = Input.axisX;
    Stage.moveTo(this.entityId, 100 + ax * this.frames, 200);
    if (Input.isKeyTapped("Space")) {
      this.score += 10;
      Hud.setScore(this.score);
    }
    if (this.score >= 20) {
      this.done = true;
    }
  }
  onRemove() {}
}
""";

const String sceneV2Js = r"""
export class GameScene {
  constructor() {}
  onLoad() {}
  update(dt) {}
  onRemove() {}
}
export class Hud {
  static setScore(score) {
    return _app_host_.invoke("Hud.setScore", Array.prototype.slice.call(arguments));
  }
  static setMessage(text) {
    return _app_host_.invoke("Hud.setMessage", Array.prototype.slice.call(arguments));
  }
}
export class Input {
  static get axisX() {
    return _app_host_.invoke("Input.axisX", []);
  }
}
export class Stage {
  static spawn(__o) {
    return _app_host_.invoke("Stage.spawn", arguments.length ? arguments[0] : {});
  }
  static moveTo(id, x, y) {
    return _app_host_.invoke("Stage.moveTo", Array.prototype.slice.call(arguments));
  }
}
export class Scene extends GameScene {
  constructor() {
    super();
    this.entityId = null;
    this.score = 0;
    this.frames = 0;
    this.done = false;
  }
  onLoad() {
    Hud.setMessage("v2 running");
    if (this.restored) {
      return;
    }
    this.score = 0;
    this.frames = 0;
    this.done = false;
    this.entityId = Stage.spawn({ sprite: "player", x: 100, y: 200 });
  }
  update(dt) {
    this.frames += 1;
    this.score += 1;
    const ax = Input.axisX;
    Stage.moveTo(this.entityId, 100 + ax * this.frames * 2, 200);
    Hud.setScore(this.score);
  }
  onRemove() {}
}
""";

/// 把 JS 值（经 JSON 往返）格式化，便于断言。
String jsToJson(Object? value) => jsonEncode(value);