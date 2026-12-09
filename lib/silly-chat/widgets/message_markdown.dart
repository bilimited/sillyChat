import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'markdown_document.dart';
import 'shortcut_selection_area.dart';

/// 普通消息与后续特殊消息共用的正文，不读取消息状态或旧版控制器。
class MessageMarkdown extends StatelessWidget {
  const MessageMarkdown({
    super.key,
    required this.content,
    this.style,
    this.onTapLink,
    this.onTap,
    this.onAddShortcut,
    this.isStreaming = false,
  });

  final String content;
  final TextStyle? style;
  final ValueChanged<String>? onTapLink;
  final VoidCallback? onTap;

  /// 选中正文后可从菜单把这段文字存为快捷指令。
  final ValueChanged<String>? onAddShortcut;

  /// 正文还在增长时打开流式揭示，让末段逐字浮现。
  final bool isStreaming;

  @override
  Widget build(BuildContext context) {
    final appearance = ChatAppearance.of(context);
    final text = Theme.of(context).textTheme.bodyLarge!
        .copyWith(
          fontSize: appearance.messageFontSize,
          height: appearance.messageLineHeight,
        )
        .merge(style);
    return ShortcutSelectionArea(
      onAddShortcut: onAddShortcut,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.translucent,
        child: MarkdownDocument(
          content: content,
          style: text,
          onTapLink: onTapLink,
          isStreaming: isStreaming,
        ),
      ),
    );
  }
}
