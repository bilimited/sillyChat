import 'package:flutter/foundation.dart';

/// 一段围栏代码，本身就是复制意图的单位。
@immutable
class MarkdownCodePart {
  const MarkdownCodePart(this.code, {this.language, this.filename});

  /// 源码，逐字保留。
  final String code;

  /// [MarkdownCodeLanguage] 的 id 或别名，通常取围栏的信息串。
  /// 为空或未注册时按纯文本渲染。
  final String? language;

  /// 代码块标题栏显示的名字；为空时退回 [language]。
  final String? filename;

  @override
  bool operator ==(Object other) =>
      other is MarkdownCodePart &&
      other.code == code &&
      other.language == language &&
      other.filename == filename;

  @override
  int get hashCode => Object.hash(code, language, filename);
}
