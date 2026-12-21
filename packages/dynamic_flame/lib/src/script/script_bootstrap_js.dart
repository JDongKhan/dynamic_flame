/// JS 运行时 shim：每个脚本会话启动时首先注入。
///
/// 约定（与生成器产物一一对应，沿用 dynamic_flutter）：
/// - `globalThis._app_host_.invoke(channel, payload)`：唯一的宿主调用出口，
///   `sendMessage('df_host', JSON)` 同步调用宿主注册的 Dart 方法并取回返回值。
///   被 `@HostInjected` 标注的类方法/顶层函数翻译后都落到这里；宿主注入类
///   （GameScene / Stage / Input / Hud / View 等）由补丁根目录的 `runtime.js`（GameScene / Stage / Input / Hud / View）与 `flame.js`（Flame 对象代理）
///   模块导出同名 JS 类，运行时不再提供基线类。
/// - **ES module 运行时**（模块文本由宿主 `module_loader.dart` 改写为脚本模式）：
///   - `__df._module(key)`：取（或创建）模块导出对象；模块加载完成时把 `export`
///     的绑定 `Object.assign` 进去；
///   - `__df._onImportReady(key, fn)` / `__df._flushImportFixups(key)`：被依赖模块
///     就绪后回调 `fn` 重绑导入绑定，用于处理循环 import；
///   - `__df._isModuleReady(key)`：模块是否已完整执行（同一 buildId 热切不重复执行）。
///   模块 key = `<buildId>/<模块相对路径>`，不同版本互不污染。
/// - `__df._activateScene(moduleKey, entryName, snapshotJson)`：从已加载模块的导出里
///   取入口类，实例化 + 注入宿主对象集合（`inst.bindHost(gameHost)`，各宿主对象是
///   经唯一宿主出口的 HostInjected getter）+ 回填快照 + `restored = true` +
///   `onLoad()` + `onMount()`，成功后原子切换场景并回调旧场景 `onRemove()` / `onDispose()`
///   （装载/启动失败时旧场景保持不变）；
/// - `__df.tick / snapshot / stop`：会话驱动（由宿主 Dart 侧调用）；
/// - `__df.*` 集合/数值原语：承载 Dart 语义与 JS 的差异（removeAt / fold / ~/ 等）。
const String scriptBootstrapJs = r'''
(function () {
  "use strict";
  var scene = null;

  var df = {};

  // 唯一宿主调用出口：通道名 + 载荷（数组=位置实参 / 对象=具名实参 /
  // 对象含 "@args"=混合），同步返回宿主方法的返回值（JSON 往返还原）。
  globalThis._app_host_ = {
    invoke: function (channel, args) {
      var raw = sendMessage(
        'df_host',
        JSON.stringify({ channel: channel, args: args === undefined ? null : args })
      );
      if (raw === undefined || raw === null || raw === '') return null;
      return JSON.parse(raw);
    }
  };

  // ---- ES module 注册表与 import 就绪回调 ----
  var modules = {};
  var moduleReady = {};
  var importFixups = {};

  df._module = function (key) {
    var m = modules[key];
    if (!m) {
      m = modules[key] = {};
    }
    return m;
  };

  df._isModuleReady = function (key) {
    return moduleReady[key] === true;
  };

  df._onImportReady = function (key, fn) {
    if (moduleReady[key] === true) {
      fn();
      return;
    }
    var list = importFixups[key];
    if (!list) {
      list = importFixups[key] = [];
    }
    list.push(fn);
  };

  df._flushImportFixups = function (key) {
    moduleReady[key] = true;
    var list = importFixups[key];
    if (list) {
      delete importFixups[key];
      for (var i = 0; i < list.length; i++) list[i]();
    }
  };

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
  // 3) 全部成功后才替换 scene，并回调旧场景 onRemove() / onDispose()。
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
    var oldScene = scene;
    scene = inst;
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
    if (!scene) return JSON.stringify({ ok: true });
    var inst = scene;
    scene = null;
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

  globalThis.__df = df;
})();
''';