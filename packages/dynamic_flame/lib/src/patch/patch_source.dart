import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../protocol/patch_manifest.dart';

/// 补丁来源：只负责“读字节/读文本”，不做校验与缓存。
abstract class PatchSource {
  Future<PatchManifest?> loadManifest();

  /// 读取一个模块的源码。[path] 为清单 `modules[].path`（posix 相对路径）。
  Future<String> loadModule(String path);
}

/// 可选的轻量更新检查能力：只读清单、不下载全量模块资源。
/// 未实现该接口的补丁源（内存 / 本地目录 / 资源源）直接复用 [PatchSource.loadManifest]。
abstract interface class PatchUpdateChecker {
  Future<PatchManifest?> loadManifestForCheck();
}

/// 本地目录补丁源（开发热更模式）：读取 `<dir>/manifest.json` 与模块文件
/// （模块按清单里的相对路径落在子目录中，如 `<dir>/model/entities.js`）。
class DirectoryPatchSource implements PatchSource {
  final String directory;

  DirectoryPatchSource(this.directory);

  File _file(String rel) => File(p.joinAll([directory, ...p.posix.split(rel)]));

  @override
  Future<PatchManifest?> loadManifest() async {
    final f = _file('manifest.json');
    if (!await f.exists()) return null;
    return PatchManifest.parse(await f.readAsString());
  }

  @override
  Future<String> loadModule(String path) async {
    final f = _file(path);
    if (!await f.exists()) {
      throw PatchFormatException('补丁模块文件不存在: ${f.path}');
    }
    return f.readAsString();
  }
}

/// 打包资源补丁源（线上默认）：读取 AssetBundle 里的补丁清单与模块。
class AssetPatchSource implements PatchSource {
  final AssetBundle bundle;
  final String manifestAsset;

  AssetPatchSource({
    AssetBundle? bundle,
    this.manifestAsset = 'patch/manifest.json',
  }) : bundle = bundle ?? rootBundle;

  String get _baseDir {
    final idx = manifestAsset.lastIndexOf('/');
    return idx < 0 ? '' : manifestAsset.substring(0, idx + 1);
  }

  @override
  Future<PatchManifest?> loadManifest() async {
    String source;
    try {
      source = await bundle.loadString(manifestAsset);
    } on FlutterError {
      return null;
    } on Exception {
      return null;
    }
    return PatchManifest.parse(source);
  }

  @override
  Future<String> loadModule(String path) async {
    try {
      return await bundle.loadString('$_baseDir$path');
    } on Exception catch (e) {
      throw PatchFormatException('读取资源补丁模块失败（$path）: $e');
    }
  }
}

/// 内存补丁源（测试 / 远程下发结果缓存后使用）。[files] 的键是相对路径：
/// `manifest.json` 与各模块路径（如 `model/entities.js`）。
class MemoryPatchSource implements PatchSource {
  final Map<String, String> files;

  MemoryPatchSource(this.files);

  @override
  Future<PatchManifest?> loadManifest() async {
    final m = files['manifest.json'];
    if (m == null) return null;
    return PatchManifest.parse(m);
  }

  @override
  Future<String> loadModule(String path) async {
    final src = files[path];
    if (src == null) {
      throw PatchFormatException('内存补丁源缺少模块文件: $path');
    }
    return src;
  }
}
