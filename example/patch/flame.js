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
    return this.__memberGet("priority");
  }
  set priority(value) {
    this.__memberSet("priority", value);
  }
  setPriority(value) {
    return this.__memberCall("setPriority", [value]);
  }
  removeFromParent() {
    return this.__memberCall("removeFromParent", []);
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
    return this.__memberGet("x");
  }
  set x(value) {
    this.__memberSet("x", value);
  }
  get y() {
    return this.__memberGet("y");
  }
  set y(value) {
    this.__memberSet("y", value);
  }
  get width() {
    return this.__memberGet("width");
  }
  set width(value) {
    this.__memberSet("width", value);
  }
  get height() {
    return this.__memberGet("height");
  }
  set height(value) {
    this.__memberSet("height", value);
  }
  get angle() {
    return this.__memberGet("angle");
  }
  set angle(value) {
    this.__memberSet("angle", value);
  }
  moveTo(x, y) {
    return this.__memberCall("moveTo", [x, y]);
  }
  resize(width, height) {
    return this.__memberCall("resize", [width, height]);
  }
  setAngle(angle) {
    return this.__memberCall("setAngle", [angle]);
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
    return this.__memberGet("shape");
  }
  set shape(value) {
    this.__memberSet("shape", value);
  }
  get color() {
    return this.__memberGet("color");
  }
  set color(value) {
    this.__memberSet("color", value);
  }
  get alpha() {
    return this.__memberGet("alpha");
  }
  set alpha(value) {
    this.__memberSet("alpha", value);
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
    return this.__memberGet("x");
  }
  set x(value) {
    this.__memberSet("x", value);
  }
  get y() {
    return this.__memberGet("y");
  }
  set y(value) {
    this.__memberSet("y", value);
  }
  get length() {
    return this.__memberGet("length");
  }
  setValues(x, y) {
    y = (y === undefined) ? null : y;
    return this.__memberCall("setValues", [x, y]);
  }
  setFrom(other) {
    return this.__memberCall("setFrom", [other]);
  }
  setZero() {
    return this.__memberCall("setZero", []);
  }
  clone() {
    return this.__memberCall("clone", []);
  }
  add(other) {
    return this.__memberCall("add", [other]);
  }
  subtract(other) {
    return this.__memberCall("subtract", [other]);
  }
  scaled(factor) {
    return this.__memberCall("scaled", [factor]);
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
    return this.__memberCall("add", [component]);
  }
  remove(component) {
    return this.__memberCall("remove", [component]);
  }
  get children() {
    return this.__memberGet("children");
  }
}
__df.flame.register("World", World);
