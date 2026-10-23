import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'entity_notifier.dart';
import '../repositories/entity_repository.dart';
import '../models/character.dart';
import '../repositories/character_repository.dart';

final charactersProvider =
    AsyncNotifierProvider<CharacterNotifier, EntityCollection<Character>>(
      CharacterNotifier.new,
      retry: (_, __) => null,
    );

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
  }) async {
    final character = AssistantCharacter(
      id: const Uuid().v4(),
      name: name,
      avatarId: avatarId,
      prompt: prompt,
      lorebookIds: lorebookIds,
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
