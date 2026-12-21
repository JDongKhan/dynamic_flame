// dynamic_flame generated module — DO NOT EDIT.
// module: runtime.js | source: package:dynamic_flame_script (runtime.js)
export class GameScene {
  constructor() {
    this.restored = false;
    // 宿主对象集合（JS runtime 在启动脚本前通过 bindHost 注入），不进入快照。
    Object.defineProperty(this, "__host", {
      value: null,
      writable: true,
      enumerable: false
    });
  }
  bindHost(host) {
    this.__host = host;
  }
  _requireHost() {
    if (!this.__host) {
      throw new Error("GameScene 宿主对象尚未注入：请通过 DynamicFlameGame / JS runtime 启动脚本");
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
  static get axisY() {
    return _app_host_.invoke("Input.axisY", []);
  }
  static get pointerX() {
    return _app_host_.invoke("Input.pointerX", []);
  }
  static get pointerY() {
    return _app_host_.invoke("Input.pointerY", []);
  }
  static get pointerDown() {
    return _app_host_.invoke("Input.pointerDown", []);
  }
  static isKeyDown(key) {
    return _app_host_.invoke("Input.isKeyDown", Array.prototype.slice.call(arguments));
  }
  static isKeyTapped(key) {
    return _app_host_.invoke("Input.isKeyTapped", Array.prototype.slice.call(arguments));
  }
}
