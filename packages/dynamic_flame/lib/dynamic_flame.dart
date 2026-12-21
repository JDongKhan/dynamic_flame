/// 基于 Flame 的游戏逻辑热更新框架（宿主运行时）。
///
/// 分层：
/// - [PatchSource] / [PatchManager]：补丁清单与校验（协议版本、模块大小、sha256）；
/// - [HostBridge] / [ScriptEngine] / [ScriptSession]：JS 引擎（flutter_js）+
///   唯一宿主调用出口 `_app_host_.invoke(channel, payload)`；
/// - [registerFlameCapabilityChannels] / [FlameNativeHost]：把 dynamic_flame_script
///   的宿主注入能力（Stage / Input / Hud / View）注册到桥并落到宿主状态；
/// - [DynamicFlameGame] / [DynamicFlameView]：Flame 宿主外壳与 Flutter 视图；
/// - [DynamicFlameRuntime]：抽象运行时生命周期，`ScriptPatchRuntime`（JS 热更）/
///   `NativeSceneRuntime`（Dart 原生）分别实现；
/// - [NativeSceneRunner]：在 Dart VM 里直接运行同一份场景脚本（原生模式）。
library;

export 'src/capabilities/entity/entity_component.dart';
export 'src/capabilities/entity/entity_record.dart';
export 'src/capabilities/entity/entity_store.dart';
export 'src/capabilities/entity/sprite_style.dart';
export 'src/capabilities/hud/hud_state.dart';
export 'src/capabilities/input/input_state.dart';
export 'src/flame/flame_proxy_registry.dart';
export 'src/handle/handle_registry.dart';
export 'src/game/dynamic_flame_game.dart';
export 'src/game/dynamic_flame_runtime.dart';
export 'src/patch/patch_cache.dart';
export 'src/patch/patch_manager.dart';
export 'src/patch/patch_source.dart';
export 'src/patch/patch_zip.dart';
export 'src/protocol/patch_manifest.dart';
export 'src/runtime/native_scene_runtime.dart';
export 'src/runtime/script_patch_runtime.dart';
export 'src/script/flame_capability_channels.dart';
export 'src/script/host_bridge.dart';
export 'src/script/module_loader.dart';
export 'src/script/native_scene_runner.dart';
export 'src/script/script_bootstrap_js.dart';
export 'src/script/script_engine.dart';
export 'src/script/script_session.dart';
export 'src/widget/dynamic_flame_view.dart';
