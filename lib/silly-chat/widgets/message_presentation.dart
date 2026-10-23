import '../models/character.dart';
import '../models/message.dart';

enum MessageSide { incoming, outgoing }

enum MessageBodyStyle { bubble, plain }

/// 展示身份与外观均为派生数据，不写入消息，也不依赖 API 的 ChatRole。
class MessagePresentation {
  const MessagePresentation({
    required this.name,
    required this.side,
    required this.bodyStyle,
    this.character,
    this.showAvatar = true,
    this.showName = true,
    this.grouped = false,
  });

  factory MessagePresentation.resolve({
    required MessageSender sender,
    Character? character,
    MessageSender localSender = const UserSender(),
    MessageBodyStyle? bodyStyle,
    bool showAvatar = true,
    bool showName = true,
    bool grouped = false,
  }) {
    // 缺失或错配的引用不能冒充另一个角色。
    final resolved = switch (sender) {
      CharacterSender(:final characterId) =>
        character?.id == characterId && character?.isUser == false
            ? character
            : null,
      UserSender(:final userId) =>
        character?.id == userId && character?.isUser == true ? character : null,
    };
    return MessagePresentation(
      name: switch (sender) {
        UserSender(:final userId) =>
          resolved?.name ?? (userId == UserSender.selfId ? '我' : '用户角色已删除'),
        CharacterSender() => resolved?.name ?? '角色已删除',
      },
      character: resolved,
      side:
          (sender is UserSender && localSender is UserSender) ||
                  sameMessageSender(sender, localSender)
              ? MessageSide.outgoing
              : MessageSide.incoming,
      bodyStyle:
          bodyStyle ??
          (resolved is AssistantCharacter
              ? MessageBodyStyle.plain
              : MessageBodyStyle.bubble),
      showAvatar: showAvatar,
      showName: showName,
      grouped: grouped,
    );
  }

  final String name;
  final Character? character;
  final MessageSide side;
  final MessageBodyStyle bodyStyle;
  final bool showAvatar;
  final bool showName;

  /// 连续消息省略身份展示，但保留头像列；全局隐藏头像则释放该列。
  final bool grouped;
}

bool sameMessageSender(
  MessageSender first,
  MessageSender second,
) => switch (first) {
  UserSender(:final userId) => second is UserSender && userId == second.userId,
  CharacterSender(:final characterId) =>
    second is CharacterSender && characterId == second.characterId,
};
