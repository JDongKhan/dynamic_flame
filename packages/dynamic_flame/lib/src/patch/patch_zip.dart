import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../protocol/patch_manifest.dart';
import 'patch_source.dart';

/// 解包 zip 补丁（manifest.json + 各 JS 模块文本）为「相对路径 → 文本」表。
///
/// 运行时只接受补丁协议里的文本文件；解包时做路径安全校验（拒绝绝对路径、
/// `..`、反斜杠、重复条目）与体积上限，避免恶意 zip 或解压炸弹。
Map<String, String> decodePatchZip(
  List<int> bytes, {
  int maxZipBytes = 50 * 1024 * 1024,
  int maxUncompressedBytes = 100 * 1024 * 1024,
}) {
  if (bytes.length > maxZipBytes) {
    throw PatchFormatException('补丁 zip 过大（${bytes.length} > $maxZipBytes 字节）');
  }
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes, verify: true);
  } catch (e) {
    throw PatchFormatException('补丁 zip 解析失败: $e');
  }
  final files = <String, String>{};
  var total = 0;
  for (final entry in archive) {
    if (!entry.isFile) continue;
    final name = entry.name;
    if (name.isEmpty ||
        name.contains('\\') ||
        name.startsWith('/') ||
        p.posix.isAbsolute(name)) {
      throw PatchFormatException('补丁 zip 含非法路径: "$name"');
    }
    final segments = name.split('/');
    if (segments.any((s) => s.isEmpty || s == '.' || s == '..')) {
      throw PatchFormatException('补丁 zip 含非法路径: "$name"');
    }
    final normalized = p.posix.normalize(name);
    if (files.containsKey(normalized)) {
      throw PatchFormatException('补丁 zip 路径重复: "$normalized"');
    }
    final content = entry.content;
    if (content is! List<int>) {
      throw PatchFormatException('补丁 zip 条目内容不可读: "$normalized"');
    }
    total += content.length;
    if (total > maxUncompressedBytes) {
      throw PatchFormatException('补丁 zip 解压后过大（超过 $maxUncompressedBytes 字节）');
    }
    try {
      files[normalized] = utf8.decode(content);
    } catch (e) {
      throw PatchFormatException('补丁 zip 条目 "$normalized" 不是 UTF-8 文本: $e');
    }
  }
  if (!files.containsKey('manifest.json')) {
    throw PatchFormatException('补丁 zip 缺少 manifest.json');
  }
  return files;
}

PatchManifest _parseManifest(Map<String, String> files) =>
    PatchManifest.parse(files['manifest.json']!);

String _moduleText(Map<String, String> files, String path) {
  final src = files[path];
  if (src == null) {
    throw PatchFormatException('补丁 zip 缺少模块文件: $path');
  }
  return src;
}

/// 内存 zip 补丁源：把一份 zip 字节解包后按 [PatchSource] 提供（测试 / 缓存复用）。
class ZipPatchSource implements PatchSource {
  ZipPatchSource.bytes(List<int> bytes) : _files = decodePatchZip(bytes);

  final Map<String, String> _files;

  @override
  Future<PatchManifest?> loadManifest() async => _parseManifest(_files);

  @override
  Future<String> loadModule(String path) async => _moduleText(_files, path);
}

/// HTTP zip 补丁源：每次 `loadManifest()` 都从 [zipUrl] 拉取最新 zip 并解包，
/// 供 `PatchManager.fetchCurrent()` 校验大小与 sha256，`loadModule()` 读取本次
/// 拉取快照里的模块文本。配合 `ScriptPatchRuntime.enableAutoReload()` 即可
/// 通过业务服务端接口（zip 静态包 / CDN）实现热更新。
class HttpZipPatchSource implements PatchSource, PatchUpdateChecker {
  HttpZipPatchSource(
    this.zipUrl, {
    HttpClient Function()? clientFactory,
    this.timeout = const Duration(seconds: 10),
    this.maxZipBytes = 50 * 1024 * 1024,
  }) : _clientFactory = clientFactory ?? HttpClient.new;

  final Uri zipUrl;
  final HttpClient Function() _clientFactory;
  final Duration timeout;
  final int maxZipBytes;

  Map<String, String>? _files;

  /// 与 zip 同目录的松散清单地址（如 `/patch/dynamic_flame_example.zip` →
  /// `/patch/manifest.json`），用于启动/轮询时的轻量更新检查。
  Uri get manifestCheckUrl => zipUrl.resolve('manifest.json');

  @override
  Future<PatchManifest?> loadManifestForCheck() async {
    final manifest = await _tryLoadSidecarManifest();
    if (manifest != null) return manifest;
    // 服务端只提供整包 zip（或同目录清单不是合法 manifest）时回退整包拉取。
    return loadManifest();
  }

  Future<PatchManifest?> _tryLoadSidecarManifest() async {
    final url = manifestCheckUrl;
    final client = _clientFactory();
    try {
      final request = await client.getUrl(url).timeout(timeout);
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>().catchError((_) {});
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        builder.add(chunk);
        if (builder.length > 2 * 1024 * 1024) {
          return null;
        }
      }
      String text;
      try {
        text = utf8.decode(builder.takeBytes());
      } on FormatException {
        return null;
      }
      try {
        return PatchManifest.parse(text);
      } on PatchFormatException {
        return null;
      }
    } on TimeoutException {
      throw PatchFormatException('检查补丁更新超时：$url');
    } on SocketException catch (e) {
      throw PatchFormatException('检查补丁更新失败（$url）: ${e.message}');
    } on HttpException catch (e) {
      throw PatchFormatException('检查补丁更新失败（$url）: ${e.message}');
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<PatchManifest?> loadManifest() async {
    final bytes = await _download();
    final files = decodePatchZip(bytes, maxZipBytes: maxZipBytes);
    _files = files;
    return _parseManifest(files);
  }

  @override
  Future<String> loadModule(String path) async {
    final files = _files;
    if (files == null) {
      throw const PatchFormatException('尚未拉取补丁 zip：请先调用 loadManifest()');
    }
    return _moduleText(files, path);
  }

  Future<Uint8List> _download() async {
    final client = _clientFactory();
    try {
      final request = await client.getUrl(zipUrl).timeout(timeout);
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>().catchError((_) {});
        throw PatchFormatException(
          '拉取补丁 zip 失败：HTTP ${response.statusCode}（$zipUrl）',
        );
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        builder.add(chunk);
        if (builder.length > maxZipBytes) {
          throw PatchFormatException('补丁 zip 过大（超过 $maxZipBytes 字节）：$zipUrl');
        }
      }
      return builder.takeBytes();
    } on PatchFormatException {
      rethrow;
    } on TimeoutException {
      throw PatchFormatException('拉取补丁 zip 超时：$zipUrl');
    } on SocketException catch (e) {
      throw PatchFormatException('拉取补丁 zip 失败（$zipUrl）: ${e.message}');
    } on HttpException catch (e) {
      throw PatchFormatException('拉取补丁 zip 失败（$zipUrl）: ${e.message}');
    } catch (e) {
      throw PatchFormatException('拉取补丁 zip 失败（$zipUrl）: $e');
    } finally {
      client.close(force: true);
    }
  }
}
