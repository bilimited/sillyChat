import 'named_entity.dart';

/// 快捷指令只保存内容和顺序。名称用于菜单展示，由内容派生，不单独编辑。
class Shortcut extends NamedEntity {
  Shortcut({required String id, required this.content, this.order = 0})
    : super(id: id, name: shortcutLabel(content)) {
    if (content.trim().isEmpty) {
      throw const FormatException('快捷指令内容不能为空');
    }
  }

  final String content;

  /// 菜单与管理页的展示顺序，从小到大。
  final int order;

  factory Shortcut.fromJson(Map<String, dynamic> json) => Shortcut(
    id: json['id'] as String,
    content: json['content'] as String,
    order: json['order'] as int,
  );

  /// 名称是派生数据，不写入文件，避免与内容不一致。
  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'content': content,
    'order': order,
  };

  Shortcut copyWith({String? content, int? order}) => Shortcut(
    id: id,
    content: content ?? this.content,
    order: order ?? this.order,
  );
}

/// 从内容取一段单行标签：首个非空行、去掉 Markdown 装饰、压缩空白并截断。
String shortcutLabel(String content, {int maxLength = 24}) {
  final firstLine = content
      .split(RegExp(r'[\r\n]'))
      .map((line) => line.trim())
      .firstWhere((line) => line.isNotEmpty, orElse: () => '');
  final cleaned =
      firstLine
          .replaceFirst(RegExp(r'^[#>*\-\s`]+'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
  final label =
      cleaned.isEmpty
          ? content.trim().replaceAll(RegExp(r'\s+'), ' ')
          : cleaned;
  if (label.isEmpty) return '未命名指令';
  final runes = label.runes.toList();
  if (runes.length <= maxLength) return label;
  return '${String.fromCharCodes(runes.take(maxLength))}…';
}
