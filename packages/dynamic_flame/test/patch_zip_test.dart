import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:dynamic_flame/dynamic_flame.dart';
import 'package:flutter_test/flutter_test.dart';

String _sha(String s) => sha256.convert(utf8.encode(s)).toString();

Map<String, dynamic> _manifest({required String buildId, required String js}) {
  final sha = _sha(js);
  final size = utf8.encode(js).length;
  return {
    'protocol': '1.1',
    'buildId': buildId,
    'generator': 'test 0.1.0',
    'scripts': [
      {
        'id': 'scene',
        'entry': 'Scene',
        'file': 'scene.js',
        'sha256': sha,
        'size': size,
      },
    ],
    'modules': [
      {'path': 'scene.js', 'sha256': sha, 'size': size},
    ],
  };
}

List<int> _zip(Map<String, String> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  return ZipEncoder().encode(archive)!;
}

List<int> _patchZip({String buildId = 'build_1', String js = 'export class Scene {}'}) {
  return _zip({
    'manifest.json': jsonEncode(_manifest(buildId: buildId, js: js)),
    'scene.js': js,
  });
}

void main() {
  test('ZipPatchSource 解包 zip 后经 PatchManager 校验并加载模块', () async {
    const js = 'export class Scene { run() { return 1; } }';
    final source = ZipPatchSource.bytes(_patchZip(js: js));
    final patch = await PatchManager(source).fetchCurrent();
    expect(patch, isNotNull);
    expect(patch!.buildId, 'build_1');
    expect(patch.manifest.scriptById('scene')!.entry, 'Scene');
    expect(patch.moduleSources['scene.js'], js);
  });

  test('decodePatchZip 拒绝非法路径与缺少 manifest', () {
    expect(
      () => decodePatchZip(_zip({'../evil.js': 'x', 'manifest.json': '{}'})),
      throwsA(isA<PatchFormatException>().having((e) => e.message, 'message', contains('非法路径'))),
    );
    expect(
      () => decodePatchZip(_zip({'/abs.js': 'x', 'manifest.json': '{}'})),
      throwsA(isA<PatchFormatException>().having((e) => e.message, 'message', contains('非法路径'))),
    );
    expect(
      () => decodePatchZip(_zip({'scene.js': 'export class Scene {}'})),
      throwsA(isA<PatchFormatException>().having((e) => e.message, 'message', contains('manifest.json'))),
    );
    expect(
      () => decodePatchZip(utf8.encode('not a zip')),
      throwsA(isA<PatchFormatException>()),
    );
  });

  test('HttpZipPatchSource 从 HTTP 接口拉取 zip，模板更新后再次拉取得到新 buildId', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var payload = _patchZip(buildId: 'build_1', js: 'export class Scene { a() { return 1; } }');
    server.listen((request) async {
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType = ContentType('application', 'zip');
      request.response.add(payload);
      await request.response.close();
    });

    final source = HttpZipPatchSource(
      Uri.parse('http://127.0.0.1:${server.port}/patch/dynamic_flame_example.zip'),
    );
    final first = await PatchManager(source).fetchCurrent();
    expect(first, isNotNull);
    expect(first!.buildId, 'build_1');
    expect(first.moduleSources['scene.js'], contains('return 1'));

    payload = _patchZip(buildId: 'build_2', js: 'export class Scene { a() { return 2; } }');
    final second = await PatchManager(source).fetchCurrent();
    expect(second, isNotNull);
    expect(second!.buildId, 'build_2');
    expect(second.moduleSources['scene.js'], contains('return 2'));
  });

  test('HttpZipPatchSource 对 HTTP 错误返回 PatchFormatException', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    });
    final source = HttpZipPatchSource(
      Uri.parse('http://127.0.0.1:${server.port}/missing.zip'),
    );
    await expectLater(
      PatchManager(source).fetchCurrent(),
      throwsA(isA<PatchFormatException>().having((e) => e.message, 'message', contains('HTTP 404'))),
    );
  });

  test('HttpZipPatchSource: 轻量检查只读同目录 manifest.json，不下载 zip；fetchCurrent 才拉整包',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    const js = 'export class Scene { run() { return 1; } }';
    final zipBytes = _patchZip(buildId: 'build_1', js: js);
    final manifestText = jsonEncode(_manifest(buildId: 'build_1', js: js));
    var manifestRequests = 0;
    var zipRequests = 0;
    server.listen((request) async {
      if (request.uri.path.endsWith('/manifest.json')) {
        manifestRequests++;
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(manifestText);
      } else if (request.uri.path.endsWith('.zip')) {
        zipRequests++;
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType('application', 'zip');
        request.response.add(zipBytes);
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });

    final manager = PatchManager(HttpZipPatchSource(
      Uri.parse('http://127.0.0.1:${server.port}/patch/dynamic_flame_example.zip'),
    ));
    final manifest = await manager.fetchManifest();
    expect(manifest!.buildId, 'build_1');
    expect(manifestRequests, 1);
    expect(zipRequests, 0, reason: '检查更新不应下载整包 zip');

    final patch = await manager.fetchCurrent();
    expect(patch!.buildId, 'build_1');
    expect(patch.moduleSources['scene.js'], js);
    expect(zipRequests, 1);
  });

  test('HttpZipPatchSource: 服务端无同目录 manifest 时回退下载 zip 检查更新', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final zipBytes = _patchZip(
      buildId: 'build_1',
      js: 'export class Scene { a() { return 1; } }',
    );
    var zipRequests = 0;
    server.listen((request) async {
      if (request.uri.path.endsWith('.zip')) {
        zipRequests++;
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType('application', 'zip');
        request.response.add(zipBytes);
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });

    final manager = PatchManager(HttpZipPatchSource(
      Uri.parse('http://127.0.0.1:${server.port}/patch/dynamic_flame_example.zip'),
    ));
    final manifest = await manager.fetchManifest();
    expect(manifest!.buildId, 'build_1');
    expect(zipRequests, 1);
  });
}
