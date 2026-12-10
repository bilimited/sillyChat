import 'package:material_ui/material_ui.dart';

import '../models/character.dart';
import '../models/message.dart';
import 'character_avatar.dart';
import 'app_theme.dart';
import 'message_collapse.dart';
import 'message_content.dart';
import 'message_markdown.dart';
import 'message_presentation.dart';
import 'message_thinking.dart';
import 'message_toolbar_anchor.dart';

/// 消息外壳共用选择与浮层行为。特殊消息可用 child 替换普通消息布局，
/// 继续组合 MessageMarkdown，不必引入尚未实现的消息类型或持久化字段。
class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.onSelect,
    this.character,
    this.presentation,
    this.selected = false,
    this.generating = false,
    this.toolbar,
    this.onTapLink,
    this.onAddShortcut,
    this.child,
    this.conversationId,
    this.onReferenceImage,
    this.onEditCharacter,
  });

  final Message message;
  final Character? character;
  final MessagePresentation? presentation;
  final bool selected;

  /// 该消息正在生成；角色聊天气泡在正文到达前显示思考提示。
  final bool generating;

  final VoidCallback onSelect;
  final Widget? toolbar;
  final ValueChanged<String>? onTapLink;
  final ValueChanged<String>? onAddShortcut;
  final Widget? child;
  final String? conversationId;
  final ValueChanged<String>? onReferenceImage;
  final ValueChanged<Character>? onEditCharacter;

  @override
  Widget build(BuildContext context) {
    if (message.hidden) return const SizedBox.shrink();
    final display =
        presentation ??
        MessagePresentation.resolve(
          sender: message.sender,
          character: character,
        );
    return Padding(
      padding: EdgeInsets.symmetric(vertical: display.grouped ? 3 : 6),
      child: Semantics(
        selected: selected,
        hint: '点击显示消息工具栏，长按选择文字',
        onTap: onSelect,
        child: GestureDetector(
          onTap: onSelect,
          behavior: HitTestBehavior.opaque,
          child:
              child != null
                  ? _withToolbar(display, child!)
                  : _normalMessage(context, display),
        ),
      ),
    );
  }

  Widget _withToolbar(MessagePresentation display, Widget content) {
    return MessageToolbarAnchor(
      visible: selected && toolbar != null,
      side: display.side,
      toolbar: toolbar ?? const SizedBox.shrink(),
      child: content,
    );
  }

  Widget _normalMessage(BuildContext context, MessagePresentation display) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final appearance = ChatAppearance.of(context);
    final outgoing = display.side == MessageSide.outgoing;
    final plain = display.bodyStyle == MessageBodyStyle.plain;
    final alignment = outgoing ? Alignment.centerRight : Alignment.centerLeft;
    final contentStyle = TextStyle(
      color: !plain && outgoing ? colors.onPrimaryContainer : colors.onSurface,
    );

    Widget content() => MessageContent(
      message: message,
      conversationId: conversationId,
      onReferenceImage: onReferenceImage,
      showDetails: display.character is AssistantCharacter,
      generating: generating,
      onTap: onSelect,
      style: contentStyle,
      onTapLink: onTapLink,
      onAddShortcut: onAddShortcut,
    );

    // 只有用户自己的长消息收纳成 5 行；AI 回复保持完整。
    final collapseText = message.parts
        .whereType<MessageTextPart>()
        .map((part) => part.text)
        .join('\n');
    final body =
        outgoing
            ? MessageCollapse(
              text: collapseText,
              style: MessageMarkdown.bodyStyle(context, contentStyle),
              child: content(),
            )
            : content();
    final avatar = SizedBox(
      width: appearance.avatarSize + 10,
      child:
          display.grouped
              ? null
              : Align(
                alignment:
                    outgoing ? Alignment.centerRight : Alignment.centerLeft,
                child: Tooltip(
                  message:
                      display.character != null && onEditCharacter != null
                          ? '编辑${display.name}'
                          : '',
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap:
                        display.character == null || onEditCharacter == null
                            ? null
                            : () => onEditCharacter!(display.character!),
                    child: CharacterAvatar(
                      character: display.character,
                      radius: appearance.avatarSize / 2,
                    ),
                  ),
                ),
              ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!outgoing && display.showAvatar) avatar,
        Expanded(
          child: Column(
            crossAxisAlignment:
                outgoing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              if (display.showName && !display.grouped)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                  child: Text(
                    display.name,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              // 锚定正文列，头像、名称不参与工具栏的定位与吸附范围。
              _withToolbar(
                display,
                Column(
                  crossAxisAlignment:
                      outgoing
                          ? CrossAxisAlignment.end
                          : CrossAxisAlignment.start,
                  children: [
                    LayoutBuilder(
                      builder:
                          (context, constraints) => Align(
                            alignment: alignment,
                            child: Container(
                              key: ValueKey('message-content-${message.id}'),
                              width: plain ? constraints.maxWidth : null,
                              constraints: BoxConstraints(
                                maxWidth:
                                    constraints.maxWidth * (plain ? 1 : .9),
                              ),
                              padding: EdgeInsets.symmetric(
                                horizontal: plain ? 4 : 14,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color:
                                    plain
                                        ? null
                                        : outgoing
                                        ? colors.primaryContainer
                                        : colors.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(
                                  appearance.bubbleRadius,
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (message.parts.isNotEmpty)
                                    body
                                  // 正文与思考都还没到：仍在等待首个输出。
                                  else if (generating)
                                    const MessageThinking()
                                  else if (message.state ==
                                      MessageState.incomplete)
                                    Text(
                                      '未收到回复正文',
                                      style: theme.textTheme.bodySmall,
                                    ),
                                ],
                              ),
                            ),
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (outgoing && display.showAvatar) avatar,
      ],
    );
  }
}
