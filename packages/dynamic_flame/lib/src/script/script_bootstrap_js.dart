/// JS 稳定核心 bootstrap：每个 [ScriptEngine] 创建时首先注入一次。
///
/// 这里只保留**长期稳定、不随玩法升级**的最小内核（对应 dynamic_flutter 的
/// `_module` / `_app_host_` 约定）：
/// - `globalThis._app_host_.invoke(channel, args)`：唯一的宿主调用出口，
///   `sendMessage('df_host', JSON)` 同步调用宿主注册的 Dart 方法并取回返回值；
/// - `__df._state`：跨热更版本共享的状态槽（`scene` 指向当前活跃场景）；
/// - `__df._module / _isModuleReady / _onImportReady / _flushImportFixups`：
///   ES module 注册表与循环 import 回填（模块 key = `<buildId>/<模块路径>`）；
/// - `__df._isModuleReady` 同时承担运行时基线防重：同一 buildId 的
///   `runtime.js` 只执行一次，重复 apply 同版本不会重装运行时。
///
/// 其余运行时可热更能力（`FlameProxy / df.flame / gameHost / 集合原语 /
/// _activateScene / tick / snapshot / stop`）全部放在补丁产物 `runtime.js`
/// 顶部（见 `dynamic_flame_script` 的 `runtimeSupportJs`），由生成器随补丁下发，
/// 新 buildId 可整体升级运行时实现。
const String scriptBootstrapJs = r'''
(function () {
  "use strict";

  var df = {};
  df._state = { scene: null };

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

  globalThis.__df = df;
})();
''';