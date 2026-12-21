// dynamic_flame generated module — DO NOT EDIT.
// module: runtime.js | source: package:dynamic_flame_script (runtime.js)
(function () {
  "use strict";
  var df = globalThis.__df;
  if (!df || !df._state || !globalThis._app_host_) {
    throw new Error('dynamic_flame runtime 缺少稳定 bootstrap（__df / _state / _app_host_）');
  }
  var shared = df._state;

  // ---- 通用跨端 HandleObject（对应 dynamic_flutter 的 JsHandleObject） ----
  // 任何需要两端关联的对象都继承 __df.HandleObject：实例只持宿主句柄 __h，
  // 构造时把 (kind, type, args) 交给宿主 Handle.create 换回句柄；成员访问统一
  // 走 Handle.call/get/set，宿主 HandleRegistry 按 kind 分派到真实对象执行同名
  // 操作。Flame 对象是内置的 kind='flame' 子类（__df.FlameProxy）。
  df.HandleObject = class HandleObject {
    constructor(kind, type, payload) {
      this.__k = kind;
      this.__t = type;
      this.__h = _app_host_.invoke("Handle.create", {
        "kind": kind,
        "type": type,
        "args": payload === undefined ? {} : payload
      });
    }

    __memberCall(method, args) {
      return df.handles.decode(_app_host_.invoke("Handle.call", {
        "h": this.__h, "m": method, "a": args || []
      }));
    }

    __memberGet(name) {
      return df.handles.decode(_app_host_.invoke("Handle.get", {
        "h": this.__h, "p": name
      }));
    }

    __memberSet(name, value) {
      _app_host_.invoke("Handle.set", {
        "h": this.__h, "p": name, "v": value
      });
    }

    toJSON() {
      return { "$ref": this.__t, "h": this.__h };
    }

    toString() {
      return this.__t + "#" + this.__h;
    }
  };

  // Flame 命令式对象代理基类：继承通用 HandleObject，构造时以 kind='flame'
  // 向宿主换回真实 Flame 对象的句柄。
  df.FlameProxy = class FlameProxy extends df.HandleObject {
    constructor(typeOrInit, payload) {
      var type;
      var args;
      if (typeOrInit && typeOrInit.__flameInit === true) {
        type = typeOrInit.type;
        args = typeOrInit.payload;
      } else {
        type = typeOrInit;
        args = payload === undefined ? {} : payload;
      }
      super("flame", type, args);
    }
  };

  df.FlameProxy.__init = function (type, payload) {
    return { __flameInit: true, type: type, payload: payload };
  };

  df.FlameProxy.__isInit = function (value) {
    return !!(value && value.__flameInit === true);
  };

  // 代理类注册表跨热更版本共享：新版本 runtime.js 加载后、但新版本脚本尚未
  // 成功激活（例如模块 import 失败）时，旧场景仍可按原类表解码返回值继续运行；
  // 新版本类模块随后按同名覆盖注册即可升级类实现。所有 HandleObject 子类统一
  // 注册到这里（Flame 对象也通过 __df.flame.register 委托进来）。
  var handleClasses = shared.handleClasses || shared.flameClasses;
  if (!handleClasses) {
    handleClasses = {};
  }
  shared.handleClasses = handleClasses;
  shared.flameClasses = handleClasses;
  var flameGetterCache = {};

  var handles = {
    register: function (type, cls) {
      handleClasses[type] = cls;
    },

    wrap: function (type, handle) {
      var cls = handleClasses[type];
      if (!cls) {
        throw new Error('未加载代理类: ' + type + '（脚本未引用该类型）');
      }
      var obj = Object.create(cls.prototype);
      obj.__t = type;
      obj.__h = handle;
      return obj;
    },

    decode: function decode(value) {
      if (value === null || value === undefined) return value;
      if (Array.isArray(value)) {
        var list = new Array(value.length);
        for (var i = 0; i < value.length; i++) list[i] = decode(value[i]);
        return list;
      }
      if (typeof value === 'object') {
        if (typeof value.$ref === 'string' && typeof value.h === 'number') {
          return handles.wrap(value.$ref, value.h);
        }
        var out = {};
        var keys = Object.keys(value);
        for (var j = 0; j < keys.length; j++) {
          out[keys[j]] = decode(value[keys[j]]);
        }
        return out;
      }
      return value;
    }
  };
  df.handles = handles;

  var flame = {
    register: function (type, cls) {
      handles.register(type, cls);
      flameGetterCache = {};
    },

    wrap: function (type, handle) {
      return handles.wrap(type, handle);
    },

    decode: function decode(value) {
      return handles.decode(value);
    },

    getter: function (channel) {
      if (!Object.prototype.hasOwnProperty.call(flameGetterCache, channel)) {
        flameGetterCache[channel] = handles.decode(_app_host_.invoke(channel, []));
      }
      return flameGetterCache[channel];
    }
  };
  df.flame = flame;

  // GameScene 的 world / camera / size 不再经宿主 getter 临时拉取：
  // `_activateScene` 在实例化入口类时，把宿主传入的上下文（指向真实 Flame 对象的
  // 实时代理句柄）解码后通过 `bindHost(host)` 注入实例；后续属性读写仍走
  // Handle.get/set 落到活的 Flame 对象，因此数据始终实时。
  // `children / add / addAll / remove / removeAll` 属于动态操作，直接由 JS 版
  // GameScene 的方法/取值器经唯一宿主出口 `_app_host_.invoke("Game.*")` 调用。

  // ---- 集合 / 数值原语（Dart 语义 → JS） ----
  df.addAll = function (list, items) {
    for (var i = 0; i < items.length; i++) list.push(items[i]);
  };
  df.listRemove = function (list, item) {
    var i = list.indexOf(item);
    if (i >= 0) {
      list.splice(i, 1);
      return true;
    }
    return false;
  };
  df.listRemoveAt = function (list, i) {
    return list.splice(i, 1)[0];
  };
  df.listRemoveWhere = function (list, fn) {
    for (var i = list.length - 1; i >= 0; i--) {
      if (fn(list[i])) list.splice(i, 1);
    }
  };
  df.fold = function (list, init, fn) {
    var acc = init;
    for (var i = 0; i < list.length; i++) acc = fn(acc, list[i]);
    return acc;
  };
  df.reduce = function (list, fn) {
    if (list.length === 0) throw new Error('空集合不能 reduce');
    var acc = list[0];
    for (var i = 1; i < list.length; i++) acc = fn(acc, list[i]);
    return acc;
  };
  df.flatMap = function (list, fn) {
    var out = [];
    for (var i = 0; i < list.length; i++) {
      var part = fn(list[i]);
      for (var j = 0; j < part.length; j++) out.push(part[j]);
    }
    return out;
  };
  df.listSort = function (list) {
    list.sort(function (a, b) {
      return a < b ? -1 : a > b ? 1 : 0;
    });
  };
  df.listFilled = function (n, v) {
    var out = new Array(n);
    for (var i = 0; i < n; i++) out[i] = v;
    return out;
  };
  df.listGenerate = function (n, fn) {
    var out = new Array(n);
    for (var i = 0; i < n; i++) out[i] = fn(i);
    return out;
  };
  df.clamp = function (v, lo, hi) {
    return Math.min(Math.max(v, lo), hi);
  };
  df.containsKey = function (m, k) {
    return Object.prototype.hasOwnProperty.call(m, k);
  };
  df.mapRemove = function (m, k) {
    var v = m[k];
    delete m[k];
    return v;
  };
  df.mapClear = function (m) {
    for (var k in m) {
      if (Object.prototype.hasOwnProperty.call(m, k)) delete m[k];
    }
  };
  df.mapForEach = function (m, fn) {
    var ks = Object.keys(m);
    for (var i = 0; i < ks.length; i++) fn(ks[i], m[ks[i]]);
  };

  function errText(e) {
    if (!e) return '未知错误';
    var head = String(e);
    if (e && e.stack) {
      var stack = String(e.stack);
      return stack.indexOf(head) >= 0 ? stack : head + '\n' + stack;
    }
    return head;
  }

  // 从已加载模块取入口类并切换到新场景（热切换核心）：
  // 1) 入口模块与依赖模块已由宿主 module_loader 递归执行并写入 __modules；
  //    入口类缺失 / 未导出直接返回失败，旧场景完全不受影响；
  // 2) 实例化入口类、回填快照（restored 由运行时维护，不进入快照）、设置
  //    inst.restored、调用 onLoad() + onMount()；失败同样保持旧场景不变；
  // 3) 全部成功后才替换 shared.scene，并回调旧场景 onRemove() / onDispose()。
  df._activateScene = function (moduleKey, entryName, snapshotJson, hostJson) {
    var exports = df._module(moduleKey);
    var Cls = exports ? exports[entryName] : null;
    if (typeof Cls !== 'function') {
      return JSON.stringify({ ok: false, error: '入口类未导出: ' + entryName });
    }
    // 宿主上下文：Dart 侧在激活场景时一次性传入 world / camera / size 的引用
    // （`{$ref, h}` 指向真实 Flame 对象）。这里按属性惰性解码为实时代理并缓存：
    // 脚本 import 了对应 Flame 类时首次访问即得到代理对象，之后读写继续经
    // Handle.get/set（kind='flame'）落到活对象（实时）；脚本未引用该类且未访问时也不会阻塞启动。
    var host = {};
    if (hostJson != null && hostJson !== '') {
      try {
        var hostRaw = JSON.parse(hostJson) || {};
        ['world', 'camera', 'size'].forEach(function (key) {
          if (hostRaw[key] === undefined) return;
          var decoded = false;
          var cached;
          Object.defineProperty(host, key, {
            enumerable: true,
            get: function () {
              if (!decoded) {
                cached = df.handles.decode(hostRaw[key]);
                decoded = true;
              }
              return cached;
            }
          });
        });
      } catch (e4) {
        return JSON.stringify({ ok: false, error: '宿主上下文解析失败: ' + errText(e4) });
      }
    }
    var inst;
    var restored = false;
    try {
      inst = new Cls();
      // 在 onLoad 前绑定宿主上下文，不进入状态快照。
      if (typeof inst.bindHost === "function") {
        inst.bindHost(host);
      }
      if (snapshotJson != null && snapshotJson !== '' && snapshotJson !== '{}') {
        var state = JSON.parse(snapshotJson);
        if (df.handles && typeof df.handles.decode === 'function') {
          state = df.handles.decode(state);
        }
        var keys = Object.keys(state);
        for (var i = 0; i < keys.length; i++) {
          if (keys[i] !== 'restored') {
            inst[keys[i]] = state[keys[i]];
          }
        }
        restored = true;
      }
      inst.restored = restored;
      if (typeof inst.onLoad === 'function') {
        inst.onLoad();
      }
      if (typeof inst.onMount === 'function') {
        inst.onMount();
      }
    } catch (e) {
      return JSON.stringify({ ok: false, error: errText(e) });
    }
    var oldScene = shared.scene;
    shared.scene = inst;
    var warnings = [];
    if (oldScene) {
      try {
        if (typeof oldScene.onRemove === 'function') {
          oldScene.onRemove();
        }
      } catch (e2) {
        warnings.push(errText(e2));
      }
      try {
        if (typeof oldScene.onDispose === 'function') {
          oldScene.onDispose();
        }
      } catch (e3) {
        warnings.push(errText(e3));
      }
    }
    return JSON.stringify({
      ok: true,
      restored: restored,
      warning: warnings.length ? warnings.join('\n') : null
    });
  };

  df.tick = function (dt) {
    var scene = shared.scene;
    if (!scene) {
      return JSON.stringify({ ok: false, error: '场景脚本未启动' });
    }
    try {
      if (typeof scene.update === 'function') {
        scene.update(dt);
      }
      return JSON.stringify({ ok: true });
    } catch (e) {
      return JSON.stringify({ ok: false, error: errText(e) });
    }
  };

  df.snapshot = function () {
    var scene = shared.scene;
    if (!scene) {
      return JSON.stringify({ ok: false, error: '场景脚本未启动' });
    }
    try {
      // restored 是运行时维护的瞬态标记，不进入热切换快照。
      var state = {};
      var keys = Object.keys(scene);
      for (var i = 0; i < keys.length; i++) {
        if (keys[i] !== 'restored') state[keys[i]] = scene[keys[i]];
      }
      return JSON.stringify({ ok: true, state: JSON.stringify(state) });
    } catch (e) {
      return JSON.stringify({ ok: false, error: errText(e) });
    }
  };

  df.stop = function () {
    var inst = shared.scene;
    if (!inst) return JSON.stringify({ ok: true });
    shared.scene = null;
    var errors = [];
    try {
      if (typeof inst.onRemove === 'function') {
        inst.onRemove();
      }
    } catch (e) {
      errors.push(errText(e));
    }
    try {
      if (typeof inst.onDispose === 'function') {
        inst.onDispose();
      }
    } catch (e2) {
      errors.push(errText(e2));
    }
    if (errors.length) {
      return JSON.stringify({ ok: false, error: errors.join('\n') });
    }
    return JSON.stringify({ ok: true });
  };
})();

export class GameScene {
  constructor() {
    this.restored = false;
    // 宿主上下文（world / camera / size 的实时代理），由 JS runtime 在实例激活时
    // 通过 bindHost 注入，不进入状态快照。
    Object.defineProperty(this, "__host", {
      value: null,
      writable: true,
      enumerable: false
    });
  }
  bindHost(host) {
    this.__host = host || {};
  }
  _requireHost() {
    if (!this.__host) {
      throw new Error("GameScene 宿主上下文尚未注入：请通过 DynamicFlameGame / JS runtime 启动脚本");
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
    return __df.flame.decode(_app_host_.invoke("Game.children", []));
  }
  add(component) {
    return __df.flame.decode(_app_host_.invoke("Game.add", [component]));
  }
  addAll(components) {
    return __df.flame.decode(_app_host_.invoke("Game.addAll", [components]));
  }
  remove(component) {
    return __df.flame.decode(_app_host_.invoke("Game.remove", [component]));
  }
  removeAll(components) {
    return __df.flame.decode(_app_host_.invoke("Game.removeAll", [components]));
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
