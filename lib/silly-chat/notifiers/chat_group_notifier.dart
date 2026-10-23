import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../models/chat_group.dart';
import '../repositories/chat_group_repository.dart';
import '../repositories/character_repository.dart';
import '../repositories/entity_repository.dart';
import 'entity_notifier.dart';

final chatGroupsProvider =
    AsyncNotifierProvider<ChatGroupNotifier, EntityCollection<ChatGroup>>(
      ChatGroupNotifier.new,
      retry: (_, __) => null,
    );

class ChatGroupNotifier extends EntityNotifier<ChatGroup> {
  @override
  Future<ChatGroupRepository> get repository =>
      ref.watch(chatGroupRepositoryProvider.future);

  Future<ChatGroup> create(
    String name, {
    Iterable<String> memberCharacterIds = const [],
    String prompt = '',
  }) async {
    final group = ChatGroup(
      id: const Uuid().v4(),
      name: name,
      memberCharacterIds: memberCharacterIds,
      prompt: prompt,
    );
    await save(group);
    return group;
  }

  /// 已缺失的成员引用允许原样保留；新增引用必须指向可读取的角色。
  @override
  Future<void> validateEntity(ChatGroup entity) async {
    final previous = await (await ref.read(
      chatGroupRepositoryProvider.future,
    )).get(entity.id);
    final characters = await ref.read(characterRepositoryProvider.future);
    for (final id in entity.memberCharacterIds) {
      final character = await characters.get(id);
      if (character?.isUser == true) throw StateError('用户角色不能作为群聊回复成员');
      if (!(previous?.memberCharacterIds.contains(id) ?? false) &&
          character == null) {
        throw StateError('角色不存在: $id');
      }
    }
  }
}
