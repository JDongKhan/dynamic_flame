import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dynamic_flame/dynamic_flame.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

String _sha(String s) => sha256.convert(utf8.encode(s)).toString();

Map<String, dynamic> _manifest({
  String protocol = '1.1',
  String buildId = 'build_1',
  String js = 'console.log(1);',
  bool withModules = true,
}) {
  final sha = _sha(js);
  final size = utf8.encode(js).length;
  return <String, dynamic>{
    'protocol': protocol,
    'buildId': buildId,
    'generator': 'test 0.1.0',
    'scripts': <Map<String, dynamic>>[
      {
        'id': 'scene',
        'entry': 'Scene',
        'file': 'scene.js',
        'sha256': sha,
        'size': size,
      },
    ],
    if (withModules)
      'modules': <Map<String, dynamic>>[
        <String, dynamic>{'path': 'scene.js', 'sha256': sha, 'size': size},
      ],
  };
}

void main() {
  group('PatchManifest', () {
    test('parse valid 1.1 manifest with modules table', () {
      final m = PatchManifest.parse(jsonEncode(_manifest()));
      expect(m.protocol, '1.1');
      expect(m.buildId, 'build_1');
      expect(m.scripts.single.id, 'scene');
      expect(m.scriptById('scene')!.entry, 'Scene');
      expect(m.scriptById('nope'), isNull);
      expect(m.modules.single.path, 'scene.js');
      expect(m.moduleByPath('scene.js')!.size, utf8.encode('console.log(1);').length);
    });

    test('legacy 1.0 manifest without modules falls back to scripts files', () {
      final m = PatchManifest.parse(
        jsonEncode(_manifest(protocol: '1.0', withModules: false)),
      );
      expect(m.isProtocolCompatible, isTrue);
      expect(m.modules.single.path, 'scene.js');
      expect(m.moduleByPath('scene.js')!.sha256, _sha('console.log(1);'));
    });

    test('invalid json / missing fields throw PatchFormatException', () {
      expect(() => PatchManifest.parse('not json'), throwsA(isA<PatchFormatException>()));
      expect(() => PatchManifest.parse('{}'), throwsA(isA<PatchFormatException>()));
      final bad = _manifest();
      (bad['scripts'] as List).clear();
      expect(() => PatchManifest.parse(jsonEncode(bad)), throwsA(isA<PatchFormatException>()));
    });

    test('modules validation: duplicate / missing entry / hash mismatch / bad path', () {
      // modules 重复
      final dup = _manifest();
      (dup['modules'] as List).add(<String, dynamic>{...(((dup['modules'] as List).single) as Map).cast<String, dynamic>()});
      expect(() => PatchManifest.parse(jsonEncode(dup)),
          throwsA(isA<PatchFormatException>().having((e) => e.message, 'message', contains('重复'))));

      // scripts[].file 不在 modules 中
      final missing = _manifest();
      (missing['modules'] as List).clear();
      (missing['modules'] as List).add(<String, dynamic>{'path': 'other.js', 'sha256': _sha('x'), 'size': 1});
      expect(() => PatchManifest.parse(jsonEncode(missing)),
          throwsA(isA<PatchFormatException>().having((e) => e.message, 'message', contains('不在 manifest.modules'))));

      // scripts[].sha256 与模块表不一致
      final mismatch = _manifest();
      ((mismatch['modules'] as List).single as Map)['sha256'] = _sha('tampered');
      expect(() => PatchManifest.parse(jsonEncode(mismatch)),
          throwsA(isA<PatchFormatException>().having((e) => e.message, 'message', contains('不一致'))));

      // 模块路径不能越界 / 不能是绝对路径 / 必须以 .js 结尾
      for (final badPath in ['../evil.js', '/abs.js', 'a/../b.js', 'dir\\x.js', 'noext', 'a//b.js']) {
        final bad = _manifest();
        ((bad['modules'] as List).single as Map)['path'] = badPath;
        ((bad['scripts'] as List).single as Map)['file'] = badPath;
        expect(() => PatchManifest.parse(jsonEncode(bad)),
            throwsA(isA<PatchFormatException>()), reason: badPath);
      }

      // modules 为空
      final empty = _manifest();
      (empty['modules'] as List).clear();
      expect(() => PatchManifest.parse(jsonEncode(empty)),
          throwsA(isA<PatchFormatException>().having((e) => e.message, 'message', contains('不能为空'))));
    });

    test('protocol compatibility compares major version', () {
      expect(PatchManifest.parse(jsonEncode(_manifest(protocol: '1.0', withModules: false))).isProtocolCompatible, isTrue);
      expect(PatchManifest.parse(jsonEncode(_manifest(protocol: '1.9'))).isProtocolCompatible, isTrue);
      expect(PatchManifest.parse(jsonEncode(_manifest(protocol: '2.0'))).isProtocolCompatible, isFalse);
      expect(PatchManifest.parse(jsonEncode(_manifest(protocol: kRuntimeProtocolVersion))).isProtocolCompatible, isTrue);
      expect(PatchManifest.parse(jsonEncode(_manifest(protocol: 'garbage'))).isProtocolCompatible, isFalse);
    });
  });

  group('PatchManager + MemoryPatchSource', () {
    test('fetches and verifies all modules', () async {
      const apiJs = 'export class GameScript {}';
      const js = 'import { GameScript } from "./flame_api.js";\nexport class Scene extends GameScript {}';
      final manifest = _manifest(js: js);
      (manifest['modules'] as List).add(<String, dynamic>{
        'path': 'flame_api.js',
        'sha256': _sha(apiJs),
        'size': utf8.encode(apiJs).length,
      });
      final source = MemoryPatchSource({
        'manifest.json': jsonEncode(manifest),
        'scene.js': js,
        'flame_api.js': apiJs,
      });
      final resolved = await PatchManager(source).fetchCurrent();
      expect(resolved, isNotNull);
      expect(resolved!.buildId, 'build_1');
      expect(resolved.moduleSources['scene.js'], js);
      expect(resolved.moduleSources['flame_api.js'], apiJs);
    });

    test('missing manifest returns null', () async {
      final resolved = await PatchManager(MemoryPatchSource({})).fetchCurrent();
      expect(resolved, isNull);
    });

    test('tampered module fails sha256 check', () async {
      final source = MemoryPatchSource({
        'manifest.json': jsonEncode(_manifest(js: 'var a = 1;')),
        'scene.js': 'var a = 2; // tampered',
      });
      await expectLater(
        PatchManager(source).fetchCurrent(),
        throwsA(isA<PatchFormatException>().having((e) => e.message, 'message', contains('大小'))),
      );
    });

    test('same-size tampered module fails sha256 check', () async {
      final source = MemoryPatchSource({
        'manifest.json': jsonEncode(_manifest(js: 'var a = 1;')),
        'scene.js': 'var a = 2;',
      });
      await expectLater(
        PatchManager(source).fetchCurrent(),
        throwsA(isA<PatchFormatException>().having((e) => e.message, 'message', contains('sha256'))),
      );
    });

    test('tampered dependency module fails sha256 check', () async {
      const dep = 'export const k = 1;';
      const js = 'import { k } from "./dep.js";\nexport class Scene {}';
      final manifest = _manifest(js: js);
      (manifest['modules'] as List).add(<String, dynamic>{'path': 'dep.js', 'sha256': _sha(dep), 'size': utf8.encode(dep).length});
      final source = MemoryPatchSource({
        'manifest.json': jsonEncode(manifest),
        'scene.js': js,
        'dep.js': 'export const k = 2;',
      });
      await expectLater(
        PatchManager(source).fetchCurrent(),
        throwsA(isA<PatchFormatException>()
            .having((e) => e.message, 'message', contains('dep.js'))),
      );
    });

    test('missing script module throws PatchFormatException', () async {
      final source = MemoryPatchSource({
        'manifest.json': jsonEncode(_manifest()),
      });
      await expectLater(
        PatchManager(source).fetchCurrent(),
        throwsA(isA<PatchFormatException>()),
      );
    });

    test('incompatible protocol rejected', () async {
      final source = MemoryPatchSource({
        'manifest.json': jsonEncode(_manifest(protocol: '2.0')),
        'scene.js': 'console.log(1);',
      });
      await expectLater(
        PatchManager(source).fetchCurrent(),
        throwsA(isA<PatchFormatException>().having((e) => e.message, 'message', contains('协议'))),
      );
    });
  });

  group('DirectoryPatchSource', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('df_patch_test_');
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('reads manifest, entry module and nested dependency modules from directory', () async {
      const dep = 'export class Bullet { constructor(id) { this.id = id; } }';
      const js = 'import { Bullet } from "./model/bullet.js";\nexport class Scene { constructor() { this.b = new Bullet(1); } }';
      final manifest = _manifest(js: js);
      (manifest['modules'] as List).add(<String, dynamic>{'path': 'model/bullet.js', 'sha256': _sha(dep), 'size': utf8.encode(dep).length});
      File(p.join(tmp.path, 'manifest.json')).writeAsStringSync(jsonEncode(manifest));
      File(p.join(tmp.path, 'scene.js')).writeAsStringSync(js);
      Directory(p.join(tmp.path, 'model')).createSync();
      File(p.join(tmp.path, 'model', 'bullet.js')).writeAsStringSync(dep);
      final resolved = await PatchManager(DirectoryPatchSource(tmp.path)).fetchCurrent();
      expect(resolved!.moduleSources['scene.js'], js);
      expect(resolved.moduleSources['model/bullet.js'], dep);
    });

    test('missing dependency module throws PatchFormatException', () async {
      const js = 'import { x } from "./dep.js";\nexport class Scene {}';
      final manifest = _manifest(js: js);
      (manifest['modules'] as List).add(<String, dynamic>{'path': 'dep.js', 'sha256': _sha('x'), 'size': 1});
      File(p.join(tmp.path, 'manifest.json')).writeAsStringSync(jsonEncode(manifest));
      File(p.join(tmp.path, 'scene.js')).writeAsStringSync(js);
      await expectLater(
        PatchManager(DirectoryPatchSource(tmp.path)).fetchCurrent(),
        throwsA(isA<PatchFormatException>()),
      );
    });

    test('missing manifest returns null', () async {
      final resolved = await PatchManager(DirectoryPatchSource(tmp.path)).fetchCurrent();
      expect(resolved, isNull);
    });
  });
}