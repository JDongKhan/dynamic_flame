/// 翻译期错误：任何不支持的语法/导入都直接失败并带源码位置，绝不静默降级。
class TranslationException implements Exception {
  final String message;
  final String? file;
  final int? line;
  final int? column;

  TranslationException(this.message, {this.file, this.line, this.column});

  @override
  String toString() {
    final loc = file == null
        ? ''
        : ' (${file!.replaceAll('\\', '/')}:${line ?? 0}:${column ?? 0})';
    return 'TranslationException$loc: $message';
  }
}