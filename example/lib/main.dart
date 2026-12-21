import 'package:dynamic_flame/dynamic_flame.dart';
import 'package:flame_svg/flame_svg.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'flame_svg_adapter.dart';
import 'scripts/shooter_scene.dart';

/// Demo 默认通过本地 Dart 补丁服务拉取 zip 并轮询热更新：
///   ./example/tool/build_patches.sh            # 生成 example/patch/ + example/patch.zip
///   dart run example/tool/patch_server.dart    # http://127.0.0.1:8765/patch/dynamic_flame_example.zip
///   cd example && flutter run -d macos
/// 编辑 `example/lib/scripts/**` 后重跑 `build_patches.sh`，服务端立即提供新 zip，
/// App 约 1 秒内自动热切换到新 buildId 且保留进度。
///
/// 可通过 --dart-define 覆盖地址 / 轮询间隔：
///   DF_PATCH_URL=http://127.0.0.1:8765/patch/dynamic_flame_example.zip
///   DF_PATCH_DIR=$PWD/patch（可选：直接读本地目录，不经过服务）
///   DF_AUTO_RELOAD_MS=1000
const String _patchUrl = String.fromEnvironment(
  'DF_PATCH_URL',
  defaultValue: 'http://127.0.0.1:8765/patch/dynamic_flame_example.zip',
);
const String _patchDir = String.fromEnvironment('DF_PATCH_DIR');
const int _autoReloadMs =
    int.fromEnvironment('DF_AUTO_RELOAD_MS', defaultValue: 1000);

const double _logicalWidth = 480;
const double _logicalHeight = 800;

/// 示例脚本里 `SvgComponent(filename: 'player.svg')` 对应的预加载资源表。
const Map<String, String> _svgAssets = {
  // Flame AssetsCache 会自动补 `assets/` 前缀，因此写相对 assets 的路径。
  'player.svg': 'svg/player.svg',
};

/// 运行模式：JS 补丁（热更加载翻译产物）或 Dart 原生实现（同一份源码直接运行）。
enum PlayMode { js, native }

void main() {
  runApp(const DynamicFlameDemoApp());
}

class DynamicFlameDemoApp extends StatefulWidget {
  const DynamicFlameDemoApp({super.key, this.patchSource});

  /// 测试可注入内存 / 资源补丁源；正常运行时为 null，走本地补丁服务 URL。
  final PatchSource? patchSource;

  @override
  State<DynamicFlameDemoApp> createState() => _DynamicFlameDemoAppState();
}

class _DynamicFlameDemoAppState extends State<DynamicFlameDemoApp> {
  PlayMode _mode = PlayMode.js;
  DynamicFlameGame? _game;
  Map<String, Svg>? _svgs;
  String? _cacheDir;
  Object? _loadError;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _loadSvgs();
  }

  /// SvgComponent 需要的 Svg 资源是异步加载的：先预加载，再创建游戏并注册
  /// 宿主工厂，保证原生 Dart 与 JS 热更两条路径都能同步创建 `SvgComponent`。
  Future<void> _loadSvgs() async {
    try {
      final svgs = await loadFlameSvgAssets(_svgAssets);
      // 正常运行时用 ApplicationSupport 下的持久目录缓存最近一次有效补丁；
      // 测试注入自定义 patchSource 时不依赖平台插件。
      String? cacheDir;
      if (widget.patchSource == null) {
        try {
          final support = await getApplicationSupportDirectory();
          cacheDir = p.join(support.path, 'dynamic_flame_patch_cache');
        } catch (_) {
          cacheDir = null;
        }
      }
      if (!mounted) return;
      setState(() {
        _svgs = svgs;
        _cacheDir = cacheDir;
        _game = _createGame(_mode, svgs);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadError = e);
    }
  }

  DynamicFlameGame _createGame(PlayMode mode, Map<String, Svg> svgs) {
    _generation++;
    final DynamicFlameGame game;
    if (mode == PlayMode.native) {
      game = DynamicFlameGame(
        runtime: NativeSceneRuntime(ShooterScene()),
      );
    } else {
      final PatchSource source;
      var autoReload = false;
      final injected = widget.patchSource;
      if (injected != null) {
        source = injected;
      } else if (_patchDir.isNotEmpty) {
        source = DirectoryPatchSource(_patchDir);
        autoReload = true;
      } else {
        source = HttpZipPatchSource(Uri.parse(_patchUrl));
        autoReload = true;
      }
      final cacheDir = _cacheDir;
      final runtime = ScriptPatchRuntime(
        scriptId: 'shooter_scene',
        patchManager: PatchManager(source),
        cache: injected == null && cacheDir != null
            ? LocalPatchCache(cacheDir)
            : null,
      );
      if (autoReload) {
        runtime.enableAutoReload(interval: Duration(milliseconds: _autoReloadMs));
      }
      game = DynamicFlameGame(runtime: runtime);
    }
    registerFlameSvgTypes(game.flameRegistry, svgs);
    return game;
  }

  /// 切换运行模式。先卸载当前 GameWidget（其 dispose 会释放旧 JS 引擎），
  /// 下一帧再创建新游戏，避免同一进程同时存在两个 ScriptEngine。
  void _switchMode(PlayMode mode) {
    final svgs = _svgs;
    if (mode == _mode || _game == null || svgs == null) return;
    setState(() {
      _mode = mode;
      _game = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _game = _createGame(_mode, svgs);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final game = _game;
    return MaterialApp(
      title: 'dynamic_flame demo',
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFF05070F),
        body: SafeArea(
          child: Stack(
            children: [
              Center(
                child: AspectRatio(
                  aspectRatio: _logicalWidth / _logicalHeight,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: game == null
                        ? _SwitchingPlaceholder(error: _loadError)
                        : DynamicFlameView(
                            key: ValueKey('game-${_mode.name}-$_generation'),
                            game: game,
                          ),
                  ),
                ),
              ),
              Positioned(
                top: 12,
                right: 12,
                child: _ModeSwitcher(
                  mode: _mode,
                  enabled: game != null,
                  onChanged: _switchMode,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SwitchingPlaceholder extends StatelessWidget {
  const _SwitchingPlaceholder({this.error});

  final Object? error;

  @override
  Widget build(BuildContext context) {
    final err = error;
    return ColoredBox(
      color: const Color(0xFF0B1020),
      child: Center(
        child: err == null
            ? const SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: Color(0xFF34E1FF),
                ),
              )
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'SVG 资源加载失败: $err',
                  style: const TextStyle(color: Color(0xFFFF5A6E)),
                  textAlign: TextAlign.center,
                ),
              ),
      ),
    );
  }
}

/// 运行模式切换入口：JS 热更补丁 / Dart 原生实现。
class _ModeSwitcher extends StatelessWidget {
  const _ModeSwitcher({
    required this.mode,
    required this.enabled,
    required this.onChanged,
  });

  final PlayMode mode;
  final bool enabled;
  final ValueChanged<PlayMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xD90B1020),
      elevation: 4,
      shadowColor: Colors.black54,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0x33FFFFFF)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ModeChip(
              key: const ValueKey('mode-switch-js'),
              label: 'JS 热更',
              active: mode == PlayMode.js,
              enabled: enabled,
              onTap: () => onChanged(PlayMode.js),
            ),
            const SizedBox(width: 2),
            _ModeChip(
              key: const ValueKey('mode-switch-native'),
              label: '原生 Dart',
              active: mode == PlayMode.native,
              enabled: enabled,
              onTap: () => onChanged(PlayMode.native),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({
    super.key,
    required this.label,
    required this.active,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool active;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final canTap = enabled && !active;
    return Semantics(
      button: true,
      selected: active,
      enabled: enabled,
      child: InkWell(
        onTap: canTap ? onTap : null,
        borderRadius: BorderRadius.circular(16),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: active ? const Color(0xFF34E1FF) : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: active ? const Color(0xFF04070F) : const Color(0xFFB8C4D9),
              fontSize: 12,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
        ),
      ),
    );
  }
}
