/// 补丁运行时 JS 支撑代码（`runtime.js` 顶部基线，随补丁产物下发、可热更新）。
///
/// 依赖 `dynamic_flame` 注入的稳定核心：
/// - `globalThis._app_host_.invoke(channel, args)`：唯一宿主调用出口；
/// - `__df._module / _isModuleReady / _onImportReady / _flushImportFixups`：模块注册表；
/// - `__df._state.scene`：跨热更版本共享的当前场景槽位。
///
/// 这里放所有“可随玩法一起升级”的运行时能力：Flame 对象代理、`df.flame`、
/// `gameHost`、集合/数值原语、`_activateScene / tick / snapshot / stop`。
/// 生成器会把它拼到每个补丁的 `runtime.js` 顶部（在框架类定义之前），
/// 因此同一 buildId 只执行一次（模块注册表防重），新 buildId 会整体替换这层
/// 运行时实现，而 `_state.scene` 仍与原版本共享，保证旧场景可正常清理。
const String runtimeSupportJs = r'''
(function () {
  "use strict";
  var df = globalThis.__df;
  if (!df || !df._state || !globalThis._app_host_) {
    throw new Error('dynamic_flame runtime 缺少稳定 bootstrap（__df / _state / _app_host_）');
  }
  var shared = df._state;

  // ---- Flame 命令式对象代理（世界 / 组件 ↔ 宿主真实实例） ----
  // 生成的代理类（class World extends __df.FlameProxy）构造时把类型与参数发给
  // 宿主 Flame.create 换回句柄；成员访问走 Flame.call/get/set，宿主在真实 Flame
  // 对象上执行同名操作。返回的对象引用 `{ $ref: type, h: handle }` 由 decode 还原
  // 成对应的代理类实例（Object.create(proto) 包装已有句柄，不重复创建）。
  df.FlameProxy = class FlameProxy {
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
      this.__t = type;
      this.__h = _app_host_.invoke("Flame.create", { "type": type, "args": args });
    }

    toJSON() {
      return { "$ref": this.__t, "h": this.__h };
    }

    toString() {
      return this.__t + "#" + this.__h;
    }
  };

  df.FlameProxy.__init = function (type, payload) {
    return { __flameInit: true, type: type, payload: payload };
  };

  df.FlameProxy.__isInit = function (value) {
    return !!(value && value.__flameInit === true);
  };

  var flameClasses = {};
  var flameGetterCache = {};

  df.flame = {
    register: function (type, cls) {
      flameClasses[type] = cls;
      flameGetterCache = {};
    },

    wrap: function (type, handle) {
      var cls = flameClasses[type];
      if (!cls) {
        throw new Error('未加载 Flame 代理类: ' + type + '（脚本未引用该类型）');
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
          return df.flame.wrap(value.$ref, value.h);
        }
        var out = {};
        var keys = Object.keys(value);
        for (var j = 0; j < keys.length; j++) {
          out[keys[j]] = decode(value[keys[j]]);
        }
        return out;
      }
      return value;
    },

    getter: function (channel) {
      if (!Object.prototype.hasOwnProperty.call(flameGetterCache, channel)) {
        flameGetterCache[channel] = df.flame.decode(_app_host_.invoke(channel, []));
      }
      return flameGetterCache[channel];
    }
  };

  // JS runtime 注入给 GameScene 的宿主对象集合（对应 DynamicFlameGame 的对象）。
  // 每个属性都是 HostInjected getter：访问时经唯一宿主出口发给当前游戏宿主；
  // 后续宿主对象（camera / input 等）在这里补充 getter 即可。
  var gameHost = {
    get world() {
      return df.flame.getter("Flame.world");
    },
    get camera() {
      return df.flame.getter("Flame.camera");
    },
    get size() {
      return df.flame.getter("Flame.size");
    },
    get children() {
      return df.flame.decode(_app_host_.invoke("Game.children", []));
    },
    add: function (component) {
      _app_host_.invoke("Game.add", [component]);
    },
    addAll: function (components) {
      _app_host_.invoke("Game.addAll", [components]);
    },
    remove: function (component) {
      _app_host_.invoke("Game.remove", [component]);
    },
    removeAll: function (components) {
      _app_host_.invoke("Game.removeAll", [components]);
    }
  };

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
  df._activateScene = function (moduleKey, entryName, snapshotJson) {
    var exports = df._module(moduleKey);
    var Cls = exports ? exports[entryName] : null;
    if (typeof Cls !== 'function') {
      return JSON.stringify({ ok: false, error: '入口类未导出: ' + entryName });
    }
    var inst;
    var restored = false;
    try {
      inst = new Cls();
      if (snapshotJson != null && snapshotJson !== '' && snapshotJson !== '{}') {
        var state = JSON.parse(snapshotJson);
        if (df.flame && typeof df.flame.decode === 'function') {
          state = df.flame.decode(state);
        }
        var keys = Object.keys(state);
        for (var i = 0; i < keys.length; i++) {
          if (keys[i] !== 'restored') {
            inst[keys[i]] = state[keys[i]];
          }
        }
        restored = true;
      }
      if (typeof inst.bindHost === "function") {
        inst.bindHost(gameHost);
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
''';