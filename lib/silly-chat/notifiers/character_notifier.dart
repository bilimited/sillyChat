import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'entity_notifier.dart';
import '../repositories/entity_repository.dart';
import '../models/character.dart';
import '../models/tool_permissions.dart';
import '../repositories/character_repository.dart';

final charactersProvider =
    AsyncNotifierProvider<CharacterNotifier, EntityCollection<Character>>(
      CharacterNotifier.new,
      retry: (_, __) => null,
    );

/// 反向查询从唯一角色状态派生，不在世界书中重复持久化绑定。
final characterBoundLorebookIdsProvider = Provider<Set<String>>((ref) {
  final characters = ref.watch(charactersProvider).asData?.value;
  return Set.unmodifiable({
    for (final character in characters?.items ?? <Character>[])
      ...character.lorebookIds,
  });
});

/// 类型列表从同一份角色状态派生，同时保留逐文件加载错误。
final assistantCharactersProvider =
    Provider<AsyncValue<EntityCollection<AssistantCharacter>>>((ref) {
      return ref
          .watch(charactersProvider)
          .whenData(
            (collection) => EntityCollection(
              collection.items.whereType<AssistantCharacter>(),
              collection.issues,
            ),
          );
    });

final roleplayCharactersProvider =
    Provider<AsyncValue<EntityCollection<RoleplayCharacter>>>((ref) {
      return ref
          .watch(charactersProvider)
          .whenData(
            (collection) => EntityCollection(
              collection.items.whereType<RoleplayCharacter>(),
              collection.issues,
            ),
          );
    });

class CharacterNotifier extends EntityNotifier<Character> {
  Future<void> setToolPermissions(String id, ToolPermissions permissions) =>
      changeEntity(id, (character) {
        if (character is! AssistantCharacter) {
          throw StateError('角色不能配置工具授权');
        }
        return character.copyWith(toolPermissions: permissions);
      });

  Future<void> setLorebookIds(String id, Iterable<String> ids) {
    final snapshot = List<String>.of(ids);
    return changeEntity(
      id,
      (character) => character.copyWith(lorebookIds: snapshot),
    );
  }

  @override
  Future<CharacterRepository> get repository =>
      ref.watch(characterRepositoryProvider.future);

  Future<AssistantCharacter> createAssistant(
    String name, {
    String? avatarId,
    String prompt = '',
    Iterable<String> lorebookIds = const [],
    ToolPermissions toolPermissions = const ToolPermissions.all(),
  }) async {
    final character = AssistantCharacter(
      id: const Uuid().v4(),
      name: name,
      avatarId: avatarId,
      prompt: prompt,
      lorebookIds: lorebookIds,
      toolPermissions: toolPermissions,
    );
    await save(character);
    return character;
  }

  Future<RoleplayCharacter> createRoleplay(
    String name, {
    String? avatarId,
    String prompt = '',
    String brief = '',
    Iterable<CharacterRelation> relations = const [],
    Iterable<String> lorebookIds = const [],
  }) async {
    final character = RoleplayCharacter(
      id: const Uuid().v4(),
      name: name,
      avatarId: avatarId,
      prompt: prompt,
      brief: brief,
      relations: relations,
      lorebookIds: lorebookIds,
    );
    await save(character);
    return character;
  }
}
