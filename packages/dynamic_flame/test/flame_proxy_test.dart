import 'dart:convert';

import 'package:dynamic_flame/dynamic_flame.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart';
import 'package:dynamic_flame_script/flame.dart' as df;
import 'package:flame/components.dart';
import 'package:flame/game.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

const _theme = {'player': SpriteStyle.circle(size: 20, color: Color(0xFFFFFFFF))};

const _entry = ScriptEntry(
  id: 'scene',
  entry: 'Scene',
  file: 'scene.js',
  sha256: 'unused',
  size: 0,
);

/// 与生成器产物同构的能力模块（只含本次用到的代理类）。
const String _flameApiJs = r'''
export class GameScene {
  constructor() {
    this.restored = false;
    Object.defineProperty(this, "__host", {
      value: null,
      writable: true,
      enumerable: false,
    });
  }
  bindHost(host) {
    this.__host = host;
  }
  _requireHost() {
    if (!this.__host) {
      throw new Error("GameScene 宿主对象尚未注入");
    }
    return this.__host;
  }
  get world() {
    return this._requireHost().world;
  }
  get camera() {
    return this._requireHost().camera;
  }
  get size() {
    return this._requireHost().size;
  }
  get children() {
    return this._requireHost().children;
  }
  add(component) {
    this._requireHost().add(component);
  }
  addAll(components) {
    this._requireHost().addAll(components);
  }
  remove(component) {
    this._requireHost().remove(component);
  }
  removeAll(components) {
    this._requireHost().removeAll(components);
  }
  onLoad() {}
  onMount() {}
  update(dt) {}
  onRemove() {}
  onDispose() {}
}

export class Vector2 extends __df.FlameProxy {
  constructor(__o) {
    if (__df.FlameProxy.__isInit(arguments[0])) {
      super(arguments[0]);
    } else {
      let x = (__o && __o.x !== undefined) ? __o.x : 0;
      let y = (__o && __o.y !== undefined) ? __o.y : 0;
      super(__df.FlameProxy.__init("Vector2", { "x": x, "y": y }));
    }
  }
  get x() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "x" }));
  }
  set x(v) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "x", "v": v });
  }
  get y() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "y" }));
  }
  set y(v) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "y", "v": v });
  }
  setValues(x, y) {
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "setValues", "a": [x, y] }));
  }
  clone() {
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "clone", "a": [] }));
  }
}
__df.flame.register("Vector2", Vector2);

export class Viewfinder extends __df.FlameProxy {
  constructor(__init) {
    super(__init);
  }
  get zoom() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "zoom" }));
  }
  set zoom(v) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "zoom", "v": v });
  }
  get position() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "position" }));
  }
  set position(v) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "position", "v": v });
  }
}
__df.flame.register("Viewfinder", Viewfinder);

export class CameraComponent extends __df.FlameProxy {
  constructor(__init) {
    super(__init);
  }
  get viewfinder() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "viewfinder" }));
  }
}
__df.flame.register("CameraComponent", CameraComponent);

export class Component extends __df.FlameProxy {
  constructor(__init) {
    if (__df.FlameProxy.__isInit(__init)) {
      super(__init);
    } else {
      super(__df.FlameProxy.__init("Component", {}));
    }
  }
  get priority() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "priority" }));
  }
  set priority(v) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "priority", "v": v });
  }
  removeFromParent() {
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "removeFromParent", "a": [] }));
  }
}
__df.flame.register("Component", Component);

export class PositionComponent extends Component {
  constructor(__o) {
    if (__df.FlameProxy.__isInit(arguments[0])) {
      super(arguments[0]);
    } else {
      let x = (__o && __o.x !== undefined) ? __o.x : 0;
      let y = (__o && __o.y !== undefined) ? __o.y : 0;
      let width = (__o && __o.width !== undefined) ? __o.width : 0;
      let height = (__o && __o.height !== undefined) ? __o.height : 0;
      let angle = (__o && __o.angle !== undefined) ? __o.angle : 0;
      let priority = (__o && __o.priority !== undefined) ? __o.priority : 0;
      super(__df.FlameProxy.__init("PositionComponent", { "x": x, "y": y, "width": width, "height": height, "angle": angle, "priority": priority }));
    }
  }
  get x() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "x" }));
  }
  set x(v) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "x", "v": v });
  }
  get y() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "y" }));
  }
  set y(v) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "y", "v": v });
  }
  get width() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "width" }));
  }
  set width(v) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "width", "v": v });
  }
  get height() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "height" }));
  }
  set height(v) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "height", "v": v });
  }
  get angle() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "angle" }));
  }
  set angle(v) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "angle", "v": v });
  }
  moveTo(x, y) {
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "moveTo", "a": [x, y] }));
  }
  resize(width, height) {
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "resize", "a": [width, height] }));
  }
  setAngle(angle) {
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "setAngle", "a": [angle] }));
  }
}
__df.flame.register("PositionComponent", PositionComponent);

export class SvgComponent extends PositionComponent {
  constructor(__o) {
    if (__df.FlameProxy.__isInit(arguments[0])) {
      super(arguments[0]);
    } else {
      let filename = (__o && __o.filename !== undefined) ? __o.filename : null;
      let x = (__o && __o.x !== undefined) ? __o.x : 0;
      let y = (__o && __o.y !== undefined) ? __o.y : 0;
      let width = (__o && __o.width !== undefined) ? __o.width : 0;
      let height = (__o && __o.height !== undefined) ? __o.height : 0;
      super(__df.FlameProxy.__init("SvgComponent", { "filename": filename, "x": x, "y": y, "width": width, "height": height }));
    }
  }
}
__df.flame.register("SvgComponent", SvgComponent);

export class World extends Component {
  constructor(__init) {
    super(__init);
  }
  add(component) {
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "add", "a": [component] }));
  }
  remove(component) {
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "remove", "a": [component] }));
  }
  get children() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "children" }));
  }
}
__df.flame.register("World", World);
''';

const String _gameApiSceneJs = r'''
import { GameScene, PositionComponent, Vector2 } from './flame_api.js';

export class ApiScene extends GameScene {
  constructor() {
    super();
    this.sizeX = 0;
    this.sizeY = 0;
    this.zoom = 0;
    this.vx = 0;
    this.vy = 0;
    this.countAdd = 0;
    this.countAddAll = 0;
    this.countRemove = 0;
    this.countRemoveAll = 0;
  }
  onLoad() {
    if (this.restored) {
      return;
    }
    this.sizeX = this.size.x;
    this.sizeY = this.size.y;
    this.camera.viewfinder.zoom = 1.5;
    this.zoom = this.camera.viewfinder.zoom;
    const v = new Vector2(5, 6);
    v.setValues(7, 8);
    this.vx = v.x;
    this.vy = v.y;
    const p1 = new PositionComponent({ x: 1, y: 2, width: 3, height: 4 });
    const p2 = new PositionComponent({ x: 5, y: 6, width: 7, height: 8 });
    this.add(p1);
    this.countAdd = this.children.length;
    this.addAll([p2]);
    this.countAddAll = this.children.length;
    this.remove(p1);
    this.countRemove = this.children.length;
    this.removeAll([p2]);
    this.countRemoveAll = this.children.length;
  }
}
''';

const String _sceneJs = r'''
import { PositionComponent, GameScene, SvgComponent, World } from './flame_api.js';

export class Scene extends GameScene {
  constructor() {
    super();
    this.marker = null;
    this.frames = 0;
    this.childCount = 0;
  }

  onLoad() {
    if (this.restored) {
      this.marker.moveTo(77, 88);
      return;
    }
    const p = new PositionComponent({ x: 10, y: 20, width: 30, height: 40 });
    this.marker = p;
    this.world.add(p);
    const svg = new SvgComponent({ filename: "hero.svg", x: 1, y: 2, width: 3, height: 4 });
    this.world.add(svg);
    this.childCount = this.world.children.length;
  }

  update(dt) {
    this.frames += 1;
    this.marker.moveTo(10 + this.frames, 20);
    this.marker.angle = this.frames * 0.5;
    this.marker.priority = 5;
  }

  onRemove() {}
}
''';

class _DartProxyScene extends GameScene {
  df.PositionComponent? marker;
  int frames = 0;
  int childrenAfterAdd = -1;
  double createdX = -1;
  double createdY = -1;
  double createdWidth = -1;
  double createdHeight = -1;
  int createdPriority = -1;
  bool started = false;
  bool stopped = false;

  @override
  void onLoad() {
    started = true;
    if (restored) return;
    final p = df.PositionComponent(x: 10, y: 20, width: 30, height: 40);
    createdX = p.x;
    createdY = p.y;
    createdWidth = p.width;
    createdHeight = p.height;
    world.add(p);
    marker = p;
    p.priority = 7;
    createdPriority = p.priority;
    childrenAfterAdd = world.children.length;
  }

  @override
  void update(double dt) {
    frames += 1;
    final p = marker;
    if (p != null) {
      p.moveTo(10 + frames, 20);
      p.angle = frames * 0.5;
      p.resize(30 + frames, 40);
    }
  }

  @override
  void onRemove() {
    stopped = true;
  }
}

class _FakeSvgComponent extends PositionComponent {
  _FakeSvgComponent({
    required this.filename,
    super.position,
    super.size,
  });

  final String filename;
}


class _ShapeScene extends GameScene {
  df.ShapeComponent? actor;
  String createdShape = '';
  int createdColor = 0;
  double createdAlpha = 0;
  String afterShape = '';
  int afterColor = 0;
  double afterAlpha = 0;

  @override
  void onLoad() {
    if (restored) return;
    final c = df.ShapeComponent(
      shape: 'diamond',
      color: 0xFFC77DFF,
      x: 15,
      y: 25,
      width: 26,
      height: 30,
      alpha: 0.75,
      priority: 2,
    );
    createdShape = c.shape;
    createdColor = c.color;
    createdAlpha = c.alpha;
    world.add(c);
    actor = c;
    c.shape = 'circle';
    c.color = 0xFF00FF00;
    c.alpha = 0.5;
    afterShape = c.shape;
    afterColor = c.color;
    afterAlpha = c.alpha;
  }

  @override
  void update(double dt) {}

  @override
  void onRemove() {}
}

const _scopeEntry = ScriptEntry(
  id: 'scope_scene',
  entry: 'ScopeScene',
  file: 'scope_scene.js',
  sha256: 'unused',
  size: 0,
);

const String _scopeSceneJs = r'''
import { PositionComponent, GameScene } from './flame_api.js';

export class ScopeScene extends GameScene {
  constructor() {
    super();
    this.ready = false;
  }

  onLoad() {
    if (this.restored) return;
    this.world.add(new PositionComponent({ x: 3, y: 4, width: 5, height: 6 }));
    this.ready = true;
  }
}
''';

class _RootChildrenScene extends GameScene {
  int rootCount = 0;
  bool hasWorld = false;
  bool hasCamera = false;

  @override
  void onLoad() {
    final list = children;
    rootCount = list.length;
    hasWorld = list.any((c) => c is df.World);
    hasCamera = list.any((c) => c is df.CameraComponent);
  }
}

class _GameApiDartScene extends GameScene {
  double sizeX = 0;
  double sizeY = 0;
  double zoom = 0;
  double vx = 0;
  double vy = 0;
  int countAdd = 0;
  int countAddAll = 0;
  int countRemove = 0;
  int countRemoveAll = 0;

  @override
  void onLoad() {
    sizeX = size.x;
    sizeY = size.y;
    camera.viewfinder.zoom = 1.5;
    zoom = camera.viewfinder.zoom;
    final v = df.Vector2(5, 6);
    v.setValues(7, 8);
    vx = v.x;
    vy = v.y;
    final p1 = df.PositionComponent(x: 1, y: 2, width: 3, height: 4);
    final p2 = df.PositionComponent(x: 5, y: 6, width: 7, height: 8);
    add(p1);
    countAdd = children.length;
    addAll([p2]);
    countAddAll = children.length;
    remove(p1);
    countRemove = children.length;
    removeAll([p2]);
    countRemoveAll = children.length;
  }
}

class _ScopedDartScene extends GameScene {
  @override
  void onLoad() {
    if (restored) return;
    world.add(df.PositionComponent(x: 8, y: 9, width: 10, height: 11));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('DynamicFlameGame 接受 Dart 实现：同一套 world / PositionComponent 代理走真实 Flame 对象',
      (tester) async {
    final scene = _DartProxyScene();
    final runtime = NativeSceneRuntime(scene);
    final game = DynamicFlameGame(runtime: runtime, spriteTheme: _theme);
    addTearDown(game.disposeForTest);

    await tester.runAsync(() async {
      await tester.pumpWidget(GameWidget(game: game));
      await tester.pump();
      for (var i = 0; i < 100 && !runtime.isRunning; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
      expect(game.status.value.lastError, isNull);
      expect(scene.started, isTrue);
      expect(runtime.isRunning, isTrue);

      await tester.pump();
      final comps = game.world.children.whereType<PositionComponent>().toList();
      expect(comps, hasLength(1));
      final comp = comps.single;
      expect(scene.createdX, 10);
      expect(scene.createdY, 20);
      expect(scene.createdWidth, 30);
      expect(scene.createdHeight, 40);
      expect(scene.createdPriority, 7);
      expect(scene.childrenAfterAdd, greaterThanOrEqualTo(1));

      // 帧驱动：Dart 场景 update 里的代理调用落到真实组件。
      game.update(0.016);
      expect(comp.position.x, 10 + scene.frames);
      expect(comp.position.y, 20);
      expect(comp.angle, scene.frames * 0.5);
      expect(comp.size.x, 30 + scene.frames);
      expect(comp.size.y, 40);
      expect(comp.priority, 7);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
    expect(scene.stopped, isTrue);
  });

  test('JS 代理场景：FlameProxy 调宿主真实对象、外部类型工厂与热切快照还原', () {
    final rig = TestRig();
    addTearDown(rig.dispose);
    rig.flameRegistry.registerType('SvgComponent', (args) {
      return _FakeSvgComponent(
        filename: args.text('filename', required: true),
        position: Vector2(args.number('x'), args.number('y')),
        size: Vector2(args.number('width'), args.number('height')),
      );
    });

    final session = ScriptSession.load(
      buildId: 'b1',
      entry: _entry,
      moduleSources: const {
        'scene.js': _sceneJs,
        'flame_api.js': _flameApiJs,
      },
      engine: rig.engine,
      onError: rig.errors.add,
    );
    addTearDown(session.dispose);

    final posChildren = rig.world.children.whereType<PositionComponent>().toList();
    expect(rig.errors, isEmpty);
    final rect = posChildren.singleWhere((c) => c is! _FakeSvgComponent);
    expect(rect.position.x, 10);
    expect(rect.position.y, 20);
    expect(rect.size.x, 30);
    expect(rect.size.y, 40);
    final svg = posChildren.whereType<_FakeSvgComponent>().single;
    expect(svg.filename, 'hero.svg');
    expect(svg.position.x, 1);
    expect(svg.size.x, 3);

    final startSnapshot =
        jsonDecode(session.snapshotJson()!) as Map<String, dynamic>;
    expect(startSnapshot['childCount'], 2);
    expect(startSnapshot['marker'], isA<Map>());
    expect((startSnapshot['marker'] as Map)['\$ref'], 'PositionComponent');

    expect(session.tick(0.016), isTrue);
    expect(rect.position.x, 11);
    expect(rect.position.y, 20);
    expect(rect.angle, 0.5);
    expect(rect.priority, 5);
    expect(rig.errors, isEmpty);

    // 热切到 v2：快照里的 marker 引用还原成新场景里的代理对象，继续操作同一真实组件。
    final snapshot = session.snapshotJson()!;
    session.dispose();
    final session2 = ScriptSession.load(
      buildId: 'b2',
      entry: _entry,
      moduleSources: const {
        'scene.js': _sceneJs,
        'flame_api.js': _flameApiJs,
      },
      engine: rig.engine,
      onError: rig.errors.add,
      snapshotJson: snapshot,
    );
    addTearDown(session2.dispose);
    expect(rig.errors, isEmpty);
    expect(rect.position.x, 77);
    expect(rect.position.y, 88);
    expect((rig.world.children.whereType<PositionComponent>().length), 2);
  });

  testWidgets('ShapeComponent 代理：数据驱动外观参数落到真实 Flame 组件并支持运行时修改',
      (tester) async {
    final scene = _ShapeScene();
    final runtime = NativeSceneRuntime(scene);
    final game = DynamicFlameGame(runtime: runtime);
    addTearDown(game.disposeForTest);

    await tester.runAsync(() async {
      await tester.pumpWidget(GameWidget(game: game));
      await tester.pump();
      for (var i = 0; i < 100 && !runtime.isRunning; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
      expect(game.status.value.lastError, isNull);
      expect(scene.createdShape, 'diamond');
      expect(scene.createdColor, 0xFFC77DFF);
      expect(scene.createdAlpha, 0.75);
      expect(scene.afterShape, 'circle');
      expect(scene.afterColor, 0xFF00FF00);
      expect(scene.afterAlpha, 0.5);

      await tester.pump();
      final comps = game.world.children
          .whereType<PositionComponent>()
          .where((c) => c.priority == 2)
          .toList();
      expect(comps, hasLength(1));
      final comp = comps.single;
      expect(comp.position.x, 15);
      expect(comp.position.y, 25);
      expect(comp.size.x, 26);
      expect(comp.size.y, 30);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });

  test('GameScene.world 通过 Flame.world 宿主通道取当前游戏的 world（JS）', () {
    final rig = TestRig();
    addTearDown(rig.dispose);

    final session = ScriptSession.load(
      buildId: 'b1',
      entry: _scopeEntry,
      moduleSources: const {
        'scope_scene.js': _scopeSceneJs,
        'flame_api.js': _flameApiJs,
      },
      engine: rig.engine,
      onError: rig.errors.add,
    );
    addTearDown(session.dispose);

    expect(rig.errors, isEmpty);
    final moved = rig.world.children.whereType<PositionComponent>().single;
    expect(moved.position.x, 3);
    expect(moved.position.y, 4);
    expect(moved.size.x, 5);
    expect(moved.size.y, 6);
  });

  test('GameScene.camera / size / add / addAll / remove / removeAll / children（JS 通道）', () {
    final rig = TestRig();
    addTearDown(rig.dispose);

    final session = ScriptSession.load(
      buildId: 'b1',
      entry: const ScriptEntry(
        id: 'api_scene',
        entry: 'ApiScene',
        file: 'api_scene.js',
        sha256: 'unused',
        size: 0,
      ),
      moduleSources: const {
        'api_scene.js': _gameApiSceneJs,
        'flame_api.js': _flameApiJs,
      },
      engine: rig.engine,
      onError: rig.errors.add,
    );
    addTearDown(session.dispose);

    expect(rig.errors, isEmpty);
    final snap = jsonDecode(session.snapshotJson()!) as Map<String, dynamic>;
    expect(snap['sizeX'], 480);
    expect(snap['sizeY'], 800);
    expect(rig.camera.viewfinder.zoom, 1.5);
    expect(snap['zoom'], 1.5);
    expect(snap['vx'], 7);
    expect(snap['vy'], 8);
    expect(snap['countAdd'], 1);
    expect(snap['countAddAll'], 2);
    expect(snap['countRemove'], 1);
    expect(snap['countRemoveAll'], 0);
    expect(rig.gameRoot.children, isEmpty);
  });

  test('GameScene.camera / size / add / remove（Dart 原生代理）', () {
    final rig = TestRig();
    addTearDown(rig.dispose);

    final scene = _GameApiDartScene();
    scene.bindGame(
      world: df.worldFromHandle(rig.flameRegistry.worldHandle),
      camera: df.cameraFromHandle(rig.flameRegistry.cameraHandle),
      size: df.vector2FromHandle(rig.flameRegistry.sizeHandle),
    );
    scene.onLoad();

    expect(rig.errors, isEmpty);
    expect(scene.sizeX, 480);
    expect(scene.sizeY, 800);
    expect(rig.camera.viewfinder.zoom, 1.5);
    expect(scene.zoom, 1.5);
    expect(scene.vx, 7);
    expect(scene.vy, 8);
    expect(scene.countAdd, 1);
    expect(scene.countAddAll, 2);
    expect(scene.countRemove, 1);
    expect(scene.countRemoveAll, 0);
    expect(rig.gameRoot.children, isEmpty);
  });

  testWidgets('GameScene.children 返回真实游戏根子节点（含 World / CameraComponent）',
      (tester) async {
    final scene = _RootChildrenScene();
    final runtime = NativeSceneRuntime(scene);
    final game = DynamicFlameGame(runtime: runtime, spriteTheme: _theme);
    addTearDown(game.disposeForTest);

    await tester.runAsync(() async {
      await tester.pumpWidget(GameWidget(game: game));
      await tester.pump();
      for (var i = 0; i < 100 && !runtime.isRunning; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
      expect(game.status.value.lastError, isNull);
      expect(scene.rootCount, greaterThanOrEqualTo(2));
      expect(scene.hasWorld, isTrue);
      expect(scene.hasCamera, isTrue);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });

  test('GameScene.world 直接使用宿主注入的 DynamicFlameGame world（Dart 原生）', () {
    final rig = TestRig();
    addTearDown(rig.dispose);

    final scene = _ScopedDartScene();
    scene.bindWorld(df.worldFromHandle(rig.flameRegistry.worldHandle));
    scene.onLoad();

    expect(rig.errors, isEmpty);
    final moved = rig.world.children.whereType<PositionComponent>().single;
    expect(moved.position.x, 8);
    expect(moved.position.y, 9);
    expect(moved.size.x, 10);
    expect(moved.size.y, 11);
  });
}
