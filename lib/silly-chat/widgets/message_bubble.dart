import 'package:flutter/material.dart';

import '../models/character.dart';
import '../models/message.dart';
import 'character_avatar.dart';
import 'message_presentation.dart';

/// 气泡只负责呈现消息；工具栏通过插槽传入，不依赖 Notifier 或导航。
class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.onSelect,
    this.character,
    this.selected = false,
    this.toolbar,
  });

  final Message message;
  final Character? character;
  final bool selected;
  final VoidCallback onSelect;
  final Widget? toolbar;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final local = isLocalMessage(message.sender);
    final layout = messageLayout(message.sender, character);
    final alignment = local ? Alignment.centerRight : Alignment.centerLeft;
    final name = switch (message.sender) {
      UserSender(:final userId) => userId == UserSender.selfId ? '我' : '用户',
      CharacterSender() => character?.name ?? '角色已删除',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!local) ...[
            CharacterAvatar(character: character, radius: 16),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment:
                  local ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                  child: Text(
                    name,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                Align(
                  alignment: alignment,
                  child: FractionallySizedBox(
                    widthFactor: layout == MessageLayout.document ? 1 : .9,
                    alignment: alignment,
                    child: Align(
                      alignment: alignment,
                      child: Semantics(
                        button: true,
                        hint: '点击显示消息工具栏',
                        child: GestureDetector(
                          onTap: onSelect,
                          onLongPress: onSelect,
                          behavior: HitTestBehavior.opaque,
                          child: Container(
                            key: ValueKey('message-content-${message.id}'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  layout == MessageLayout.document
                                      ? null
                                      : local
                                      ? colors.primaryContainer
                                      : colors.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(18),
                              border:
                                  selected
                                      ? Border.all(
                                        color: colors.primary.withValues(
                                          alpha: .5,
                                        ),
                                      )
                                      : null,
                            ),
                            child: Text(
                              message.content,
                              style: Theme.of(
                                context,
                              ).textTheme.bodyLarge?.copyWith(
                                height: 1.5,
                                color:
                                    local
                                        ? colors.onPrimaryContainer
                                        : colors.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // 预留工具区，窄屏允许操作栏换行；没有气泡/工具栏动画。
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Align(
                    alignment: alignment,
                    child: selected ? toolbar : null,
                  ),
                ),
                if (message.activeVersion.state ==
                    MessageVersionState.incomplete)
                  Text('未完成的回复', style: Theme.of(context).textTheme.labelSmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
