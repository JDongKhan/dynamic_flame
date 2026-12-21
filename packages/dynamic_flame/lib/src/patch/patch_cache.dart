import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../protocol/patch_manifest.dart';
import 'patch_manager.dart';
import 'patch_source.dart';
import 'patch_zip.dart';

/// 本地补丁缓存：缓存最近一次「校验通过且成功启动」的补丁。
///
/// 宿主只需给出一个可持久化的目录（例如 `path_provider` 的
/// ApplicationSupport 目录），运行时会：
/// - 在线拉取并应用成功后，把清单 + 全部模块原子写入
///   `<directory>/latest_patch.zip`；
/// - 启动检查更新时若远程 `buildId` 一致（无更新），直接加载该缓存补丁启动，
///   不下载整包资源；
/// - 若检查更新异常（断网 / 服务未启动 / HTTP 错误 / 协议或校验失败），
///   跳过更新并提示，自动回退加载该缓存补丁，保证离线也能启动游戏；
/// - 远程恢复后轮询会继续检查新版本，有新版本则热切换并覆盖缓存。
abstract interface class PatchCache {
  Future<ResolvedPatch?> load();

  Future<void> save(ResolvedPatch patch);
}

/// 文件系统补丁缓存（单文件 zip，写入时先写临时文件再原子替换）。
class LocalPatchCache implements PatchCache {
  final String directory;
  final String fileName;

  LocalPatchCache(this.directory, {this.fileName = 'latest_patch.zip'});

  String get cacheFilePath => p.join(directory, fileName);

  File get _file => File(cacheFilePath);

  @override
  Future<ResolvedPatch?> load() async {
    final file = _file;
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    final files = decodePatchZip(bytes);
    return PatchManager(MemoryPatchSource(files)).fetchCurrent();
  }

  @override
  Future<void> save(ResolvedPatch patch) async {
    final archive = Archive();
    void addText(String path, String text) {
      final bytes = utf8.encode(text);
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
    }

    addText('manifest.json', jsonEncode(patch.manifest.toJson()));
    final paths = patch.moduleSources.keys.toList()..sort();
    for (final path in paths) {
      addText(path, patch.moduleSources[path]!);
    }
    final zip = ZipEncoder().encode(archive);
    if (zip == null) {
      throw const PatchFormatException('本地缓存打包失败：无法编码 zip');
    }

    final dir = Directory(directory);
    await dir.create(recursive: true);
    final tmp = File(
      '${cacheFilePath}.tmp.${DateTime.now().microsecondsSinceEpoch}',
    );
    await tmp.writeAsBytes(zip, flush: true);
    final target = _file;
    try {
      await tmp.rename(target.path);
    } on FileSystemException {
      // Windows 不允许 rename 覆盖已有文件：删除旧缓存后再改名。
      if (await target.exists()) await target.delete();
      await tmp.rename(target.path);
    }
  }
}
