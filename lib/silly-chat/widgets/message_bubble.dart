import 'package:flutter/material.dart';

import '../models/character.dart';
import '../models/message.dart';
import 'character_avatar.dart';
import 'message_markdown.dart';
import 'image_attachments.dart';
import 'message_presentation.dart';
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
    this.toolbar,
    this.onTapLink,
    this.child,
  });

  final Message message;
  final Character? character;
  final MessagePresentation? presentation;
  final bool selected;
  final VoidCallback onSelect;
  final Widget? toolbar;
  final ValueChanged<String>? onTapLink;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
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
    final outgoing = display.side == MessageSide.outgoing;
    final plain = display.bodyStyle == MessageBodyStyle.plain;
    final alignment = outgoing ? Alignment.centerRight : Alignment.centerLeft;
    final avatar = SizedBox(
      width: 42,
      child:
          display.grouped
              ? null
              : Align(
                alignment:
                    outgoing ? Alignment.centerRight : Alignment.centerLeft,
                child: CharacterAvatar(
                  character: display.character,
                  radius: 16,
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
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (message.attachmentIds.isNotEmpty)
                                    Padding(
                                      padding: EdgeInsets.only(
                                        bottom: message.content.isEmpty ? 0 : 8,
                                      ),
                                      child: ImageAttachments(
                                        ids: message.attachmentIds,
                                      ),
                                    ),
                                  if (message.content.isNotEmpty)
                                    MessageMarkdown(
                                      content: message.content,
                                      onTap: onSelect,
                                      style: TextStyle(
                                        color:
                                            !plain && outgoing
                                                ? colors.onPrimaryContainer
                                                : colors.onSurface,
                                      ),
                                      onTapLink: onTapLink,
                                    ),
                                  if (message.content.isEmpty &&
                                      message.attachmentIds.isEmpty &&
                                      message.state == MessageState.incomplete)
                                    Text(
                                      '未收到回复正文',
                                      style: theme.textTheme.bodySmall,
                                    ),
                                ],
                              ),
                            ),
                          ),
                    ),
                    if (message.state == MessageState.incomplete)
                      Text('未完成的回复', style: theme.textTheme.labelSmall),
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
