import 'package:dynamic_flame/dynamic_flame.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

class _Counter {
  _Counter(this.value);
  int value;
}

class _CounterView implements HandleObject {
  const _CounterView(this.handle);

  @override
  final int handle;
}

const _entry = ScriptEntry(
  id: 'scene',
  entry: 'Scene',
  file: 'scene.js',
  sha256: 'unused',
  size: 0,
);

const String _counterSceneJs = r'''
export class CounterHandle extends __df.HandleObject {
  constructor(start) {
    super("counter", "CounterHandle", { "start": start });
  }
  get count() {
    return this.__memberGet("count");
  }
  set count(v) {
    this.__memberSet("count", v);
  }
  get doubled() {
    return this.__memberGet("doubled");
  }
  inc(n) {
    return this.__memberCall("inc", [n]);
  }
}
__df.handles.register("CounterHandle", CounterHandle);

export class Scene {
  onLoad() {
    this.counter = new CounterHandle(5);
    this.counter.inc(3);
    this.counter.count = 10;
    // 把 JS 侧 HandleObject 作为参数传回宿主：toJSON 成 {$ref, h}，宿主观联回真实 _Counter。
    this.echo = _app_host_.invoke("Echo.counter", [this.counter]);
  }
}
''';

void main() {
  test('通用 HandleKind：非 Flame 对象也能通过 HandleObject 两端关联并分派同名操作', () {
    late final TestRig rig;
    _Counter? created;
    rig = TestRig(hostMethods: {
      'Echo.counter': (Object? ref) {
        final target = rig.flameRegistry.decodeValue(ref) as _Counter;
        return target.value;
      },
    });
    addTearDown(rig.dispose);

    rig.flameRegistry.registerKind(HandleKind(
      kind: 'counter',
      create: (type, payload) {
        final start = payload is Map ? (payload['start'] as num?)?.toInt() : null;
        return created = _Counter(start ?? 0);
      },
      call: (entry, member, args) {
        final counter = entry.target as _Counter;
        if (member != 'inc') throw StateError('未知方法 $member');
        final delta = ((args as List).first as num).toInt();
        counter.value += delta;
        return counter.value;
      },
      get: (entry, property) {
        final counter = entry.target as _Counter;
        switch (property) {
          case 'count':
            return counter.value;
          case 'doubled':
            return counter.value * 2;
        }
        throw StateError('未知属性 $property');
      },
      set: (entry, property, value) {
        final counter = entry.target as _Counter;
        if (property != 'count') throw StateError('未知属性 $property');
        counter.value = (value as num).toInt();
      },
    ));

    final session = ScriptSession.load(
      buildId: 'b1',
      entry: _entry,
      moduleSources: withRuntimeSupport(const {'scene.js': _counterSceneJs}),
      engine: rig.engine,
      onError: rig.errors.add,
      hostJson: rig.sceneHostJson,
    );
    addTearDown(session.dispose);

    expect(rig.errors, isEmpty);
    expect(created, isNotNull);
    expect(created!.value, 10);
    expect(rig.flameRegistry.entryOfTarget(created!)?.kind, 'counter');
    expect(rig.flameRegistry.entryOfTarget(created!)?.type, 'CounterHandle');
    expect(rig.engine.evaluate('String(__df._state.scene.counter.count)'), '10');
    expect(rig.engine.evaluate('String(__df._state.scene.counter.doubled)'), '20');
    expect(rig.engine.evaluate('String(__df._state.scene.echo)'), '10');
  });

  test('Dart 侧可注册新的 HandleObject 解码器并还原宿主返回的句柄引用', () {
    registerHandleType('CounterView', (h) => _CounterView(h));
    final decoded = decodeHandleValue({
      r'$ref': 'CounterView',
      'h': 42,
    });
    expect(decoded, isA<_CounterView>());
    expect((decoded as _CounterView).handle, 42);
  });
}