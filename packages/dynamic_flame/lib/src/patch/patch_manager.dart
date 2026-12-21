import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../protocol/patch_manifest.dart';
import 'patch_source.dart';

/// 补丁管理器：从补丁源拉取清单、按 `modules[]` 拉取并校验全部模块
/// （协议版本、大小、sha256），产出可激活的补丁。
class PatchManager {
  final PatchSource source;

  PatchManager(this.source);

  /// 轻量检查当前补丁清单（不拉取全量模块资源）；没有补丁时返回 null。
  ///
  /// 协议不兼容时抛 [PatchFormatException]；用于启动 / 轮询先比较 buildId，
  /// 只有确实有新版本时才调用 [fetchCurrent] 下载并校验全部模块。
  Future<PatchManifest?> fetchManifest() async {
    final source = this.source;
    final manifest = source is PatchUpdateChecker
        ? await (source as PatchUpdateChecker).loadManifestForCheck()
        : await source.loadManifest();
    if (manifest == null) return null;
    _ensureProtocolCompatible(manifest);
    return manifest;
  }

  /// 读取并校验当前补丁；没有任何补丁时返回 null。
  ///
  /// 任何校验失败都抛 [PatchFormatException]，不做降级加载。
  Future<ResolvedPatch?> fetchCurrent() async {
    final manifest = await source.loadManifest();
    if (manifest == null) return null;
    _ensureProtocolCompatible(manifest);
    final sources = <String, String>{};
    for (final module in manifest.modules) {
      final js = await source.loadModule(module.path);
      final bytes = utf8.encode(js);
      if (bytes.length != module.size) {
        throw PatchFormatException(
          '模块 ${module.path} 校验失败：大小不匹配'
          '（期望 ${module.size}，实际 ${bytes.length}）',
        );
      }
      final actual = sha256.convert(bytes).toString();
      if (actual != module.sha256) {
        throw PatchFormatException(
          '模块 ${module.path} 校验失败：sha256 不匹配'
          '（期望 ${module.sha256}，实际 $actual）',
        );
      }
      sources[module.path] = js;
    }
    return ResolvedPatch(manifest: manifest, moduleSources: sources);
  }

  void _ensureProtocolCompatible(PatchManifest manifest) {
    if (!manifest.isProtocolCompatible) {
      throw PatchFormatException(
        '补丁协议不兼容：补丁 protocol=${manifest.protocol}，'
        '运行时 protocol=$kRuntimeProtocolVersion',
      );
    }
  }
}
