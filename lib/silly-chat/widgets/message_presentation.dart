import '../models/character.dart';
import '../models/message.dart';

enum MessageLayout { bubble, document, unavailable }

/// 只派生布局，不持久化样式；角色解析失败不冒充默认助手。
MessageLayout messageLayout(MessageSender sender, Character? character) =>
    switch (sender) {
      UserSender() => MessageLayout.bubble,
      CharacterSender(:final characterId) =>
        character?.id != characterId
            ? MessageLayout.unavailable
            : switch (character) {
              AssistantCharacter() => MessageLayout.document,
              RoleplayCharacter() => MessageLayout.bubble,
              null => MessageLayout.unavailable,
            },
    };

bool isLocalMessage(MessageSender sender) =>
    sender is UserSender && sender.userId == UserSender.selfId;
