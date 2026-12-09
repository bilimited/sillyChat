import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'generated_ui/generated_ui_block.dart';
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
    this.onUiAction,
    this.isStreaming = false,
  });

  final String content;
  final TextStyle? style;
  final ValueChanged<String>? onTapLink;
  final VoidCallback? onTap;

  /// 选中正文后可从菜单把这段文字存为快捷指令。
  final ValueChanged<String>? onAddShortcut;

  /// 正文里的动态界面抛出的业务动作，由会话层决定怎么处理。
  final ValueChanged<GeneratedUiAction>? onUiAction;

  /// 正文还在增长时打开流式揭示，让末段逐字浮现。
  final bool isStreaming;

  /// 正文实际使用的样式：主题 `bodyLarge` 叠加外观设置与调用方覆盖。
  ///
  /// 折叠判断也取这一份，估算行数才和真正排出来的正文一致。
  static TextStyle bodyStyle(BuildContext context, TextStyle? style) {
    final appearance = ChatAppearance.of(context);
    return (Theme.of(context).textTheme.bodyLarge ??
            const TextStyle(fontSize: 16))
        .copyWith(
          fontSize: appearance.messageFontSize,
          height: appearance.messageLineHeight,
        )
        .merge(style);
  }

  @override
  Widget build(BuildContext context) {
    final text = bodyStyle(context, style);
    return ShortcutSelectionArea(
      onAddShortcut: onAddShortcut,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.translucent,
        child: MarkdownDocument(
          content: content,
          style: text,
          onTapLink: onTapLink,
          onUiAction: onUiAction,
          isStreaming: isStreaming,
        ),
      ),
    );
  }
}
