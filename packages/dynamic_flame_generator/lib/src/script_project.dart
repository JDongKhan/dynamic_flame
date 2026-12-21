import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';
import 'package:path/path.dart' as p;

import 'errors.dart';
import 'host_binding.dart';

/// 一个被 `@PatchEntry` 标注的入口类。
class EntryClass {
  final String scriptId;
  final String className;
  final String path;

  const EntryClass({
    required this.scriptId,
    required this.className,
    required this.path,
  });
}

/// 脚本工程：对 srcDir 下的 Dart 脚本做解析与符号解析。
class ScriptProject {
  final String srcDir;
  final AnalysisContextCollection _collection;
  final Map<String, ResolvedUnitResult> _cache = {};

  ScriptProject._(this.srcDir, this._collection);

  static Future<ScriptProject> create(String srcDir) async {
    final abs = p.normalize(p.absolute(srcDir));
    if (!Directory(abs).existsSync()) {
      throw TranslationException('脚本目录不存在', file: abs);
    }
    final collection = AnalysisContextCollection(includedPaths: [abs]);
    return ScriptProject._(abs, collection);
  }

  /// 释放分析上下文（CLI / 测试结束前调用，避免残留分析线程导致进程不退出）。
  void dispose() {
    _collection.dispose();
  }

  /// 解析 srcDir 下所有 .dart 脚本文件。
  Future<List<String>> dartFiles() async {
    final out = <String>[];
    await for (final entity in Directory(srcDir).list(recursive: true)) {
      if (entity is File && entity.path.endsWith('.dart')) {
        out.add(p.normalize(entity.path));
      }
    }
    out.sort();
    return out;
  }

  Future<ResolvedUnitResult> resolve(String path) async {
    final abs = p.normalize(p.absolute(path));
    final cached = _cache[abs];
    if (cached != null) return cached;
    final context = _collection.contextFor(abs);
    final result = await context.currentSession.getResolvedUnit(abs);
    if (result is! ResolvedUnitResult) {
      throw TranslationException(
        '无法解析脚本文件（${result.runtimeType}）',
        file: abs,
      );
    }
    final errors = result.diagnostics
        .where((d) => d.severity == DiagnosticSeverity.ERROR)
        .toList();
    if (errors.isNotEmpty) {
      final first = errors.first;
      final loc = result.lineInfo.getLocation(first.offset);
      throw TranslationException(
        '脚本存在编译错误（共 ${errors.length} 处）：${first.message}',
        file: abs,
        line: loc.lineNumber,
        column: loc.columnNumber,
      );
    }
    _cache[abs] = result;
    return result;
  }

  /// 路径是否在脚本源目录内（脚本模块只能引用 srcDir 内的其它脚本文件）。
  bool isInside(String path) {
    final abs = p.normalize(p.absolute(path));
    return p.isWithin(srcDir, abs) || p.equals(srcDir, abs);
  }

  /// 收集目录内所有 `@PatchEntry` 入口类。
  ///
  /// 脚本 id：注解的位置参数优先（`@PatchEntry('my_scene')`），缺省取类名
  /// 的 snake_case（`ShooterScene` → `shooter_scene`）。JS 类名始终是 Dart 类名。
  Future<List<EntryClass>> findEntries() async {
    final entries = <EntryClass>[];
    for (final path in await dartFiles()) {
      final unit = await resolve(path);
      for (final decl in unit.unit.declarations) {
        if (decl is! ClassDeclaration) continue;
        Annotation? entryAnn;
        for (final a in decl.metadata) {
          if (isAnnotation(a, 'PatchEntry')) {
            entryAnn = a;
            break;
          }
        }
        if (entryAnn == null) continue;
        final superEl = decl.extendsClause?.superclass.element;
        if (superEl == null ||
            superEl.name != 'GameScript' ||
            !isScriptApiElement(superEl)) {
          final loc = unit.lineInfo.getLocation(decl.offset);
          throw TranslationException(
            '@PatchEntry 类 ${decl.name.lexeme} 必须直接继承 GameScript',
            file: path,
            line: loc.lineNumber,
            column: loc.columnNumber,
          );
        }
        final className = decl.name.lexeme;
        entries.add(EntryClass(
          scriptId: positionalString(entryAnn) ?? _snakeCase(className),
          className: className,
          path: path,
        ));
      }
    }
    entries.sort((a, b) => a.scriptId.compareTo(b.scriptId));
    return entries;
  }
}

String _snakeCase(String input) {
  final sb = StringBuffer();
  for (var i = 0; i < input.length; i++) {
    final ch = input[i];
    final upper = ch.toUpperCase() == ch && ch.toLowerCase() != ch;
    if (upper && i > 0) {
      final prev = input[i - 1];
      final next = i + 1 < input.length ? input[i + 1] : '';
      final prevUpper = prev.toUpperCase() == prev && prev.toLowerCase() != prev;
      final nextLower = next.isNotEmpty && next.toLowerCase() == next;
      if (!prevUpper || nextLower) sb.write('_');
    }
    sb.write(ch.toLowerCase());
  }
  return sb.toString();
}