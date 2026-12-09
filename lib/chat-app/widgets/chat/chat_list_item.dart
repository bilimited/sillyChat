import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_example/chat-app/models/chat_metadata_model.dart';
import 'package:flutter_example/chat-app/pages/chat/chat_page.dart';
import 'package:flutter_example/chat-app/providers/chat_controller.dart';
import 'package:flutter_example/chat-app/utils/image_utils.dart';
import 'package:flutter_example/chat-app/utils/tool_call_tag.dart';
import 'package:flutter_example/chat-app/widgets/common/avatar_image.dart';
import 'package:flutter_example/chat-app/widgets/stack_avatar.dart';
import 'package:get/get.dart';

import 'package:path/path.dart' as p;

// ignore: must_be_immutable
class ChatListItem extends StatelessWidget {
  String path;

  bool isSelected;
  VoidCallback onTap;
  VoidCallback onLongPress;
  bool compact;

  Widget? avatar; // 替换头像

  ChatListItem({
    Key? key,
    required this.path,
    required this.isSelected,
    required this.onTap,
    required this.onLongPress,
    this.compact = true,
  }) : super(key: key);

  String _formatTime(String time) {
    final dateTime = DateTime.parse(time);
    final now = DateTime.now();
    final difference = now.difference(dateTime);

    if (difference.inDays > 0) {
      return '${difference.inDays}天前';
    } else if (difference.inHours > 0) {
      return '${difference.inHours}小时前';
    } else if (difference.inMinutes > 0) {
      return '${difference.inMinutes}分钟前';
    } else {
      return '刚刚';
    }
  }

  ChatMetaModel? get chat => ChatController.of.getIndex(path);

  bool get isQuickChat => chat?.assistant.isDefaultAssistant ?? true;

  bool get selected => ChatController.of.currentChat.value?.chatPath == path;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gradColor =
        theme.colorScheme.primaryContainer.blend(theme.colorScheme.surface, 70);

    if (chat == null) {
      ChatController.of.buildIndex(path);
    } else {
      print('缓存命中');
    }
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Obx(() => Container(
            decoration: selected
                ? BoxDecoration(
                    gradient: LinearGradient(
                        stops: [0.4, 1.0],
                        colors: [gradColor, theme.colorScheme.surface]),
                  )
                : null,
            padding: EdgeInsets.symmetric(
                horizontal: 16, vertical: compact ? 8 : 12),
            child: Row(
              children: [
                if (chat != null)
                  chat!.mode == ChatMode.group
                      ? StackAvatar(
                          avatarUrls: chat!.getAllAvatars(),
                          avatarSize: compact ? 36 : 45,
                          spacing: compact ? 13 : 17,
                        )
                      : isQuickChat
                          ? CircleAvatar(
                              backgroundColor:
                                  theme.colorScheme.surfaceContainerHighest,
                              radius: compact ? 12 : 24,
                              child: Icon(
                                Icons.chat_bubble_outline_rounded,
                                color: theme.colorScheme.onSurface,
                                size: compact ? 16 : 20,
                              )
                              //Text(chat!.name[0],style: TextStyle(color: theme.colorScheme.onPrimary),),
                              )
                          : AvatarImage.round(
                              chat!.assistant.avatar, compact ? 18 : 24),
                SizedBox(width: compact ? 12 : 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Text(
                          chat?.name ?? p.basenameWithoutExtension(path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      // 紧凑模式不显示最近消息预览
                      if (!compact) ...[
                        const SizedBox(height: 4),
                        if (chat != null)
                          Text(
                            ToolCallTag.stripTags(
                              chat!.lastMessage
                                  .replaceAll(
                                      RegExp(r'<think>.*?</think>',
                                          dotAll: true),
                                      '')
                                  .replaceAll('\n', ''),
                            ),
                            style: TextStyle(
                              color: theme.colorScheme.outline,
                              fontSize: 14,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ],
                  ),
                ),
                if (isSelected)
                  Icon(Icons.check_circle, color: theme.colorScheme.secondary)
                else if (chat != null)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        _formatTime(chat!.time),
                        style: TextStyle(
                          color: theme.colorScheme.outline,
                          fontSize: 12,
                        ),
                      ),
                      // 紧凑模式不显示消息计数
                      if (!compact) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              padding: EdgeInsets.symmetric(
                                  horizontal: 4, vertical: 2),
                              decoration: BoxDecoration(
                                color:
                                    theme.colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                '${chat!.messageCount}条',
                                style: TextStyle(
                                  color: theme.colorScheme.outline,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
              ],
            ),
          )),
    );
  }
}
