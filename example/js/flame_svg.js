// 三方库 JS（宿主维护）：flame_svg
//
// 生成器不生成该模块 —— flame_svg 是三方包，不是运行时内建能力：
// JS 类由宿主工程维护在 `example/js/flame_svg.js`，构建时原样拷贝到
// `patch/packages/flame_svg.js`。业务脚本里仍按同样写法使用
// `SvgComponent(filename: ...)`，生成器会把对 `SvgComponent` 的引用改为
// `import { SvgComponent } from '../packages/flame_svg.js'`，不再把它发射进
// `flame.js`。
//
// 布局 / 绘制在宿主包 flame_svg 内，宿主桥接见
// `example/lib/flame_svg_adapter.dart`（预加载 SVG 并注册 `SvgComponent` 工厂）。
import { PositionComponent } from '../flame.js';

export class SvgComponent extends PositionComponent {
  constructor(__o) {
    if (__df.FlameProxy.__isInit(arguments[0])) {
      super(arguments[0]);
    } else {
      const filename = (__o && __o.filename !== undefined) ? __o.filename : null;
      const x = (__o && __o.x !== undefined) ? __o.x : 0;
      const y = (__o && __o.y !== undefined) ? __o.y : 0;
      const width = (__o && __o.width !== undefined) ? __o.width : 0;
      const height = (__o && __o.height !== undefined) ? __o.height : 0;
      const angle = (__o && __o.angle !== undefined) ? __o.angle : 0;
      const priority = (__o && __o.priority !== undefined) ? __o.priority : 0;
      super(__df.FlameProxy.__init("SvgComponent", {
        "filename": filename,
        "x": x,
        "y": y,
        "width": width,
        "height": height,
        "angle": angle,
        "priority": priority
      }));
    }
  }
}
__df.flame.register("SvgComponent", SvgComponent);
