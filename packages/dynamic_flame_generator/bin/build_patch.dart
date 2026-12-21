import 'dart:io';

import 'package:dynamic_flame_generator/dynamic_flame_generator.dart';
import 'package:path/path.dart' as p;

const _usage = '''
用法: dart run dynamic_flame_generator:build_patch --src <lib目录> --out <patch目录> [--zip <zip路径>] [--js <js目录>]

说明:
  --out 生成补丁目录（manifest.json + 模块）；--zip 默认 <out>.zip。
  --js  宿主维护的三方库 JS 目录（默认 <src 的父目录>/js，存在时自动使用），
        原样拷贝到 <out>/packages/ 并随补丁打包。

示例:
  dart run dynamic_flame_generator:build_patch --src example/lib --out example/patch
''';

Future<void> main(List<String> args) async {
  String? src;
  String? out;
  String? zip;
  String? js;
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '--src' && i + 1 < args.length) {
      src = args[++i];
    } else if (a == '--out' && i + 1 < args.length) {
      out = args[++i];
    } else if (a == '--zip' && i + 1 < args.length) {
      zip = args[++i];
    } else if (a == '--js' && i + 1 < args.length) {
      js = args[++i];
    } else if (a == '-h' || a == '--help') {
      stdout.writeln(_usage);
      return;
    } else {
      stderr.writeln('未知参数: $a\n$_usage');
      exitCode = 64;
      return;
    }
  }
  if (src == null || out == null) {
    stderr.writeln('缺少 --src / --out 参数\n$_usage');
    exitCode = 64;
    return;
  }
  try {
    final result = await PatchBuilder.build(
      srcDir: src,
      outDir: out,
      zipPath: zip,
      jsDir: js,
    );
    stdout.writeln('[dynamic_flame] 构建完成 buildId=${result.buildId}');
    for (final s in result.scripts) {
      stdout.writeln(
        '  - ${s.id} (${s.entry}) -> ${p.join(result.outDir, p.joinAll(p.url.split(s.file)))} '
        'source=${s.source}',
      );
    }
    for (final m in result.modules) {
      stdout.writeln(
        '  module ${m.path} ${m.size} bytes sha256=${m.sha256.substring(0, 12)}…',
      );
    }
    stdout.writeln('  manifest: ${result.manifestPath}');
    stdout.writeln(
      '  zip: ${result.zipPath} (${result.zipSize} bytes sha256=${result.zipSha256.substring(0, 12)}…)'
    );
  } on TranslationException catch (e) {
    stderr.writeln('[dynamic_flame] 翻译失败: $e');
    exitCode = 1;
  }
}