// 本地补丁服务（纯 Dart，dart:io）：把构建脚本生成的 example/patch.zip 暴露为
// HTTP 接口，供 demo App 通过本地地址拉取 zip 并触发热更新。
//
// 启动（在仓库根目录）：
//   dart run example/tool/patch_server.dart
//
// 路由：
//   GET /patch/dynamic_flame_example.zip  → example/patch.zip（App 默认拉取地址）
//   GET /patch.zip                        → 同上（简写别名）
//   GET /patch/<相对路径>                  → example/patch/ 下的松散文件（manifest.json / *.js，调试用）
//   GET /                                 → 调试首页（链接 + buildId 摘要）
//
// 端口默认 8765，可用 --port <port> 覆盖；zip 路径可用 --zip <path> 覆盖。

import 'dart:async';
import 'dart:io';

const int _defaultPort = 8765;
const String _defaultZipName = 'dynamic_flame_example.zip';

Future<void> main(List<String> args) async {
  var port = _defaultPort;
  String? zipOverride;
  Directory? rootOverride;
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '--port' && i + 1 < args.length) {
      port = int.tryParse(args[++i]) ?? _defaultPort;
    } else if (a == '--zip' && i + 1 < args.length) {
      zipOverride = args[++i];
    } else if (a == '--root' && i + 1 < args.length) {
      rootOverride = Directory(args[++i]);
    } else if (a == '-h' || a == '--help') {
      stdout.writeln(
        '用法: dart run example/tool/patch_server.dart [--port 8765] '
        '[--zip example/patch.zip] [--root <仓库根目录>]',
      );
      return;
    }
  }

  final repoRoot = rootOverride ?? _findRepoRoot();
  final zipFile = zipOverride != null
      ? File(zipOverride)
      : File('${repoRoot.path}/example/patch.zip');
  final patchDir = Directory('${repoRoot.path}/example/patch');

  final HttpServer server;
  try {
    server = await HttpServer.bind(InternetAddress.anyIPv4, port);
  } on SocketException catch (e) {
    stderr.writeln('[dynamic_flame] 端口 $port 启动失败: ${e.message}');
    stderr.writeln('可用 --port <其它端口> 指定端口（同时用 --dart-define=DF_PATCH_URL=... 指向新地址）。');
    exit(1);
  }

  stdout.writeln('[dynamic_flame] 补丁服务已启动（监听 0.0.0.0:$port）');
  stdout.writeln('[dynamic_flame] App 拉取地址: http://127.0.0.1:$port/patch/$_defaultZipName');
  stdout.writeln('[dynamic_flame] zip 产物: ${zipFile.path}');
  stdout.writeln('[dynamic_flame] 静态目录: ${patchDir.path}');
  if (!zipFile.existsSync()) {
    stdout.writeln(
      '[dynamic_flame] 提示: zip 尚不存在，请先运行 ./example/tool/build_patches.sh',
    );
  }

  await for (final request in server) {
    unawaited(_handle(request, zipFile: zipFile, patchDir: patchDir));
  }
}

Directory _findRepoRoot() {
  final script = File.fromUri(Platform.script).absolute;
  if (script.parent.path.endsWith('/example/tool')) {
    return script.parent.parent.parent;
  }
  var dir = Directory.current.absolute;
  while (true) {
    if (Directory('${dir.path}/packages/dynamic_flame').existsSync() &&
        Directory('${dir.path}/example').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return Directory.current.absolute;
}

Future<void> _handle(
  HttpRequest request, {
  required File zipFile,
  required Directory patchDir,
}) async {
  try {
    final method = request.method.toUpperCase();
    if (method != 'GET' && method != 'HEAD') {
      await _text(request, HttpStatus.methodNotAllowed, '仅支持 GET / HEAD');
      return;
    }
    final path = request.uri.path;
    if (path.isEmpty || path == '/') {
      await _index(request, zipFile);
      return;
    }
    if (path == '/patch/$_defaultZipName' ||
        path == '/patch.zip' ||
        path == '/$_defaultZipName') {
      if (!zipFile.existsSync()) {
        await _text(
          request,
          HttpStatus.serviceUnavailable,
          '补丁 zip 不存在：${zipFile.path}\n请先运行 ./example/tool/build_patches.sh，'
          '再重新启动本服务。',
        );
        return;
      }
      await _file(request, zipFile, 'application/zip');
      return;
    }
    if (path.startsWith('/patch/')) {
      final segments = request.uri.pathSegments;
      if (segments.length < 2) {
        await _text(request, HttpStatus.notFound, '缺少文件路径');
        return;
      }
      final rel = segments.sublist(1);
      if (rel.any((s) => s.isEmpty || s == '.' || s == '..')) {
        await _text(request, HttpStatus.badRequest, '非法路径');
        return;
      }
      final base = patchDir.absolute.path;
      final file = File('$base/${rel.join('/')}');
      if (!file.absolute.path.startsWith('$base/') ||
          !file.existsSync() ||
          FileSystemEntity.isDirectorySync(file.path)) {
        await _text(request, HttpStatus.notFound, '未找到: $path');
        return;
      }
      await _file(request, file, _mimeFor(file.path));
      return;
    }
    await _text(request, HttpStatus.notFound, '未找到: $path');
  } catch (e) {
    await _text(request, HttpStatus.internalServerError, '服务端异常: $e');
  }
}

Future<void> _index(HttpRequest request, File zipFile) async {
  var buildId = '（尚未构建）';
  final manifest = File('${zipFile.parent.path}/patch/manifest.json');
  if (manifest.existsSync()) {
    try {
      final m = RegExp(r'"buildId"\s*:\s*"([^"]+)"')
          .firstMatch(manifest.readAsStringSync());
      if (m != null) buildId = m.group(1)!;
    } catch (_) {}
  }
  final zipStatus = zipFile.existsSync()
      ? '${zipFile.lengthSync()} bytes · ${zipFile.lastModifiedSync()}'
      : '不存在（先执行 ./example/tool/build_patches.sh）';
  final html = '''
<!doctype html>
<meta charset="utf-8">
<title>dynamic_flame patch server</title>
<body style="font-family:monospace;padding:24px;line-height:1.7">
<h2>dynamic_flame patch server</h2>
<p>buildId: <b>$buildId</b><br>zip: $zipStatus</p>
<ul>
  <li><a href="/patch/$_defaultZipName">/patch/$_defaultZipName</a>（App 默认拉取 zip）</li>
  <li><a href="/patch.zip">/patch.zip</a>（zip 别名）</li>
  <li><a href="/patch/manifest.json">/patch/manifest.json</a>（松散清单，调试用）</li>
</ul>
</body>
''';
  _commonHeaders(request);
  request.response.statusCode = HttpStatus.ok;
  request.response.headers.contentType = ContentType.html;
  request.response.write(html);
  await request.response.close();
}

Future<void> _file(HttpRequest request, File file, String contentType) async {
  final stat = file.statSync();
  _commonHeaders(request);
  request.response.statusCode = HttpStatus.ok;
  request.response.headers.contentType = ContentType.parse(contentType);
  request.response.headers.contentLength = stat.size;
  request.response.headers.set(
    HttpHeaders.lastModifiedHeader,
    HttpDate.format(stat.modified),
  );
  if (request.method.toUpperCase() == 'HEAD') {
    await request.response.close();
    return;
  }
  await request.response.addStream(file.openRead());
  await request.response.close();
}

Future<void> _text(HttpRequest request, int status, String body) async {
  try {
    _commonHeaders(request);
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType.text;
    request.response.write(body);
    await request.response.close();
  } catch (_) {}
}

void _commonHeaders(HttpRequest request) {
  // 本地开发服务：禁止缓存（重建 zip 后立刻生效），并允许 Web 调试跨域。
  request.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
  request.response.headers.set('Access-Control-Allow-Origin', '*');
}

String _mimeFor(String path) {
  if (path.endsWith('.json')) return 'application/json; charset=utf-8';
  if (path.endsWith('.js')) return 'application/javascript; charset=utf-8';
  if (path.endsWith('.zip')) return 'application/zip';
  if (path.endsWith('.html')) return 'text/html; charset=utf-8';
  return 'application/octet-stream';
}
