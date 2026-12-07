import 'package:flutter/services.dart';

/// 输入框里一段以 `/` 开头、以光标结尾的候选片段。
class ShortcutToken {
  const ShortcutToken({
    required this.start,
    required this.end,
    required this.query,
  });

  /// 斜杠的位置，替换时从这里开始。
  final int start;

  /// 光标位置，替换时到这里结束。
  final int end;

  /// 斜杠与光标之间的查询文本，已转为小写。
  final String query;

  int get length => end - start;
}

/// 光标前最近的 `/` 到光标之间没有空白、没有第二个 `/` 时才算触发；
/// 连续斜杠（`http://`）不触发，避免输入网址时反复弹出菜单。
ShortcutToken? shortcutToken(TextEditingValue value) {
  if (!value.composing.isCollapsed) return null;
  final selection = value.selection;
  if (!selection.isCollapsed) return null;
  final cursor = selection.extentOffset;
  final text = value.text;
  // 光标在开头（例如把唯一的 `/` 删掉）时没有可查的片段；
  // 也不能把 cursor - 1 传给 lastIndexOf，负数会抛 RangeError。
  if (cursor <= 0 || cursor > text.length) return null;
  final slash = text.lastIndexOf('/', cursor - 1);
  if (slash < 0) return null;
  if (slash > 0 && text[slash - 1] == '/') return null;
  final query = text.substring(slash + 1, cursor);
  if (query.contains(RegExp(r'[\s/]'))) return null;
  return ShortcutToken(
    start: slash,
    end: cursor,
    query: query.trim().toLowerCase(),
  );
}

String? shortcutQuery(TextEditingValue value) => shortcutToken(value)?.query;
