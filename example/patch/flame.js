// dynamic_flame generated module — DO NOT EDIT.
// module: flame.js | source: package:dynamic_flame_script/flame.dart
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
  set priority(value) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "priority", "v": value });
  }
  setPriority(value) {
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "setPriority", "a": [value] }));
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
      super(__df.FlameProxy.__init("PositionComponent", {"x": x, "y": y, "width": width, "height": height, "angle": angle, "priority": priority}));
    }
  }
  get x() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "x" }));
  }
  set x(value) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "x", "v": value });
  }
  get y() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "y" }));
  }
  set y(value) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "y", "v": value });
  }
  get width() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "width" }));
  }
  set width(value) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "width", "v": value });
  }
  get height() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "height" }));
  }
  set height(value) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "height", "v": value });
  }
  get angle() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "angle" }));
  }
  set angle(value) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "angle", "v": value });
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
export class ShapeComponent extends PositionComponent {
  constructor(__o) {
    if (__df.FlameProxy.__isInit(arguments[0])) {
      super(arguments[0]);
    } else {
      let shape = (__o && __o.shape !== undefined) ? __o.shape : null;
      let color = (__o && __o.color !== undefined) ? __o.color : 4294967295;
      let x = (__o && __o.x !== undefined) ? __o.x : 0;
      let y = (__o && __o.y !== undefined) ? __o.y : 0;
      let width = (__o && __o.width !== undefined) ? __o.width : 20;
      let height = (__o && __o.height !== undefined) ? __o.height : 20;
      let angle = (__o && __o.angle !== undefined) ? __o.angle : 0;
      let alpha = (__o && __o.alpha !== undefined) ? __o.alpha : 1;
      let priority = (__o && __o.priority !== undefined) ? __o.priority : 0;
      super(__df.FlameProxy.__init("ShapeComponent", {"shape": shape, "color": color, "x": x, "y": y, "width": width, "height": height, "angle": angle, "alpha": alpha, "priority": priority}));
    }
  }
  get shape() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "shape" }));
  }
  set shape(value) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "shape", "v": value });
  }
  get color() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "color" }));
  }
  set color(value) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "color", "v": value });
  }
  get alpha() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "alpha" }));
  }
  set alpha(value) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "alpha", "v": value });
  }
}
__df.flame.register("ShapeComponent", ShapeComponent);
export class Vector2 extends __df.FlameProxy {
  constructor(x, y) {
    if (__df.FlameProxy.__isInit(arguments[0])) {
      super(arguments[0]);
    } else {
      y = (y === undefined) ? 0 : y;
      super(__df.FlameProxy.__init("Vector2", [x, y]));
    }
  }
  get x() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "x" }));
  }
  set x(value) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "x", "v": value });
  }
  get y() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "y" }));
  }
  set y(value) {
    _app_host_.invoke("Flame.set", { "h": this.__h, "p": "y", "v": value });
  }
  get length() {
    return __df.flame.decode(_app_host_.invoke("Flame.get", { "h": this.__h, "p": "length" }));
  }
  setValues(x, y) {
    y = (y === undefined) ? null : y;
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "setValues", "a": [x, y] }));
  }
  setFrom(other) {
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "setFrom", "a": [other] }));
  }
  setZero() {
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "setZero", "a": [] }));
  }
  clone() {
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "clone", "a": [] }));
  }
  add(other) {
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "add", "a": [other] }));
  }
  subtract(other) {
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "subtract", "a": [other] }));
  }
  scaled(factor) {
    return __df.flame.decode(_app_host_.invoke("Flame.call", { "h": this.__h, "m": "scaled", "a": [factor] }));
  }
}
__df.flame.register("Vector2", Vector2);
export class World extends Component {
  constructor(__init) {
    if (__df.FlameProxy.__isInit(__init)) {
      super(__init);
    } else {
      super(__df.FlameProxy.__init("World", {}));
    }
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
