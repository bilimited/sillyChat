/// 截取命中位置附近的片段；不拆分代理对，压缩连续空白以便展示。
String textSnippet(String source, int index, int length, int context) {
  var start = index - context;
  var end = index + length + context;
  if (start < 0) start = 0;
  if (end > source.length) end = source.length;
  if (start > 0 && _isLowSurrogate(source.codeUnitAt(start))) start -= 1;
  if (end < source.length && _isLowSurrogate(source.codeUnitAt(end))) end += 1;
  final text = source.substring(start, end).replaceAll(RegExp(r'\s+'), ' ');
  return '${start > 0 ? '…' : ''}$text${end < source.length ? '…' : ''}';
}

bool _isLowSurrogate(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;
