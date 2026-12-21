import 'package:dynamic_flame/dynamic_flame.dart';
import 'package:flame/components.dart';
import 'package:flame_svg/flame_svg.dart';

/// 预加载一组 SVG 资源：键 = 脚本里 `SvgComponent(filename: ...)` 使用的名字，
/// 值 = 相对 Flutter `assets/` 根目录的路径（如 `svg/player.svg`；Flame
/// AssetsCache 会自动补 `assets/` 前缀）。
///
/// `Svg.load` 是异步的，必须在场景启动前（`DynamicFlameGame` 挂载前）完成；
/// 之后脚本里的代理调用只同步创建/操作真实组件。
Future<Map<String, Svg>> loadFlameSvgAssets(Map<String, String> assets) async {
  final svgs = <String, Svg>{};
  for (final entry in assets.entries) {
    svgs[entry.key] = await Svg.load(entry.value);
  }
  return svgs;
}

/// 把预加载的 [Svg] 注册成脚本侧 `SvgComponent(filename: ...)` 的宿主工厂。
///
/// 核心 `dynamic_flame` 不依赖 `flame_svg`：由宿主在启动场景前准备并按文件名注册；
/// 每个组件使用一个独立的 [Svg] 实例（共享预加载的 pictureInfo），避免多个组件
/// 销毁时互相清理缓存。
void registerFlameSvgTypes(
  FlameProxyRegistry registry,
  Map<String, Svg> svgs,
) {
  registry.registerType('SvgComponent', (args) {
    final filename = args.text('filename', required: true);
    final template = svgs[filename];
    if (template == null) {
      throw StateError('SVG 资源未预加载: $filename');
    }
    return SvgComponent(
      svg: Svg(
        template.pictureInfo,
        pixelRatio: template.pixelRatio,
        fixedRatio: template.fixedRatio,
      ),
      position: Vector2(args.number('x'), args.number('y')),
      size: Vector2(args.number('width'), args.number('height')),
      angle: args.number('angle'),
      priority: args.integer('priority'),
      anchor: Anchor.center,
    );
  });
}
