import 'package:dynamic_flame/dynamic_flame.dart';
import 'package:dynamic_flame_example/flame_svg_adapter.dart';
import 'package:dynamic_flame_script/dynamic_flame_script.dart';
import 'package:dynamic_flame_script/flame.dart' as df;
import 'package:flame/game.dart';
import 'package:flame_svg/flame_svg.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _svg = '''
<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10">
  <rect width="10" height="10" fill="#34e1ff"/>
</svg>
''';

class _SvgScene extends GameScript {
  df.SvgComponent? icon;
  double createdAtX = -1;
  double createdAtWidth = -1;
  int createdAtPriority = -1;

  @override
  void onLoad() {
    if (restored) return;
    final s = df.SvgComponent(
      filename: 'hero.svg',
      x: 5,
      y: 6,
      width: 20,
      height: 30,
      angle: 0.25,
      priority: 3,
    );
    createdAtX = s.x;
    createdAtWidth = s.width;
    createdAtPriority = s.priority;
    world.add(s);
    icon = s;
  }

  @override
  void update(double dt) {
    icon?.moveTo(15, 16);
  }
}

void main() {
  testWidgets('flame_svg：宿主注册 SvgComponent 工厂后，脚本代理操作真实 SvgComponent', (tester) async {
    final svg = await tester.runAsync(() => Svg.loadFromString(_svg));
    expect(svg, isNotNull);

    final scene = _SvgScene();
    final runtime = NativeSceneRuntime(scene);
    final game = DynamicFlameGame(
      runtime: runtime,
      spriteTheme: const {},
    );
    addTearDown(game.disposeForTest);
    registerFlameSvgTypes(game.flameRegistry, {'hero.svg': svg!});

    await tester.runAsync(() async {
      await tester.pumpWidget(GameWidget(game: game));
      await tester.pump();
      for (var i = 0; i < 100 && !runtime.isRunning; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
      expect(game.status.value.lastError, isNull);
      expect(scene.createdAtX, 5);
      expect(scene.createdAtWidth, 20);
      expect(scene.createdAtPriority, 3);

      await tester.pump();
      final svgComponents =
          game.world.children.whereType<SvgComponent>().toList();
      expect(svgComponents, hasLength(1));
      final comp = svgComponents.single;
      expect(comp.size.x, 20);
      expect(comp.size.y, 30);

      game.update(0.016);
      expect(comp.position.x, 15);
      expect(comp.position.y, 16);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });
}