import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'entity_notifier.dart';
import 'settings_notifier.dart';
import 'chat_notifier.dart';
import '../repositories/conversation_repository.dart';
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
              collection.items.whereType<RoleplayCharacter>().where(
                (c) => !c.isUser,
              ),
              collection.issues,
            ),
          );
    });

final userCharactersProvider =
    Provider<AsyncValue<EntityCollection<RoleplayCharacter>>>((ref) {
      return ref
          .watch(charactersProvider)
          .whenData(
            (collection) => EntityCollection(
              collection.items.whereType<RoleplayCharacter>().where(
                (c) => c.isUser,
              ),
              collection.issues,
            ),
          );
    });

/// 当前身份从角色与设置状态派生，不维护第二份角色状态。
final activeUserCharacterProvider = Provider<AsyncValue<RoleplayCharacter>>((
  ref,
) {
  final characters = ref.watch(charactersProvider);
  final settings = ref.watch(settingsProvider);
  if (settings.hasError)
    return AsyncError(settings.error!, settings.stackTrace!);
  if (!settings.hasValue) return const AsyncLoading();
  return characters.whenData((collection) {
    final id = settings.requireValue.activeUserCharacterId;
    final character =
        collection.items
            .whereType<RoleplayCharacter>()
            .where((c) => c.isUser && c.id == id)
            .firstOrNull;
    if (character == null) throw StateError('用户角色不可用');
    return character;
  });
});

class CharacterNotifier extends EntityNotifier<Character> {
  final _deletingUsers = <String>{};

  /// 会话创建与身份删除共用角色队列，防止删除后留下刚创建的孤立会话。
  Future<void> createUserConversation(
    String id,
    Future<void> Function() create,
  ) => mutateEntities((_) async {
    await requireUser(id);
    await create();
  });

  Future<RoleplayCharacter> requireUser(String id) async {
    final collection = await future;
    final user =
        collection.items
            .whereType<RoleplayCharacter>()
            .where((c) => c.isUser && c.id == id)
            .firstOrNull;
    if (user == null || _deletingUsers.contains(id)) {
      throw StateError('用户身份不存在或正在删除');
    }
    return user;
  }

  Future<void> selectUser(String id) => mutateEntities((repo) async {
    await requireUser(id);
    // 先固定旧会话的归属，再改变全局当前身份。
    await (await ref.read(
      conversationRepositoryProvider.future,
    )).listSummaries();
    await ref.read(settingsProvider.notifier).setActiveUserCharacter(id);
  });

  @override
  Future<EntityCollection<Character>> build() async => _ensureUser(
    await super.build(),
    await ref.read(characterRepositoryProvider.future),
  );

  Future<EntityCollection<Character>> _ensureUser(
    EntityCollection<Character> collection,
    EntityRepository<Character> repo,
  ) async {
    var users =
        collection.items
            .whereType<RoleplayCharacter>()
            .where((c) => c.isUser)
            .toList();
    final settings = await ref.read(settingsProvider.future);
    if (users.isEmpty) {
      final user = RoleplayCharacter(
        id: const Uuid().v4(),
        name: '我',
        usage: CharacterUsage.user,
      );
      // 不覆盖损坏实体；新的默认身份使用独立 ID，读取问题继续保留在列表中。
      await repo.save(user);
      collection = await repo.list();
      users = [user];
    }
    if (!users.any((c) => c.id == settings.activeUserCharacterId)) {
      await ref
          .read(settingsProvider.notifier)
          .setActiveUserCharacter(users.first.id);
    }
    return collection;
  }

  @override
  Future<void> reload() => mutateEntities((repo) async {
    await _ensureUser(await repo.list(), repo);
  }, recover: true);

  @override
  Future<void> validateEntity(Character entity) async {
    if (entity.name.trim().isEmpty) throw ArgumentError('角色名称不能为空');
    final previous = await (await ref.read(
      characterRepositoryProvider.future,
    )).get(entity.id);
    if (previous != null &&
        (previous.kind != entity.kind || previous.isUser != entity.isUser)) {
      throw StateError('不能修改角色类型或用途');
    }
  }

  /// 删除身份前清理所属会话；最后一个身份不可删除。
  @override
  Future<void> delete(String id) => mutateEntities((repo) async {
    if ((await repo.get(id))?.isUser == true) {
      final users =
          (await repo.list()).items
              .whereType<RoleplayCharacter>()
              .where((c) => c.isUser && c.id != id)
              .toList();
      if (users.isEmpty) throw StateError('至少需要保留一个用户身份');
      _deletingUsers.add(id);
      try {
        final conversations = await ref.read(
          conversationRepositoryProvider.future,
        );
        final catalog = await conversations.listSummaries();
        final ids =
            catalog.items
                .where((c) => c.userCharacterId == id)
                .map((c) => c.id)
                .toSet();
        for (final issue in catalog.issues) {
          if ((await conversations.inspectIssue(issue.id)).userCharacterId ==
              id) {
            ids.add(issue.id);
          }
        }
        for (final conversationId in ids) {
          await ref
              .read(chatProvider(conversationId).notifier)
              .delete(stopGeneration: true);
        }
        final settings = await ref.read(settingsProvider.future);
        if (settings.activeUserCharacterId == id) {
          await ref
              .read(settingsProvider.notifier)
              .setActiveUserCharacter(users.first.id);
        }
        await repo.delete(id);
      } finally {
        _deletingUsers.remove(id);
      }
      return;
    }
    await repo.delete(id);
  });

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
    CharacterUsage usage = CharacterUsage.regular,
  }) async {
    final character = RoleplayCharacter(
      id: const Uuid().v4(),
      name: name,
      avatarId: avatarId,
      prompt: prompt,
      brief: brief,
      usage: usage,
      relations: relations,
      lorebookIds: lorebookIds,
    );
    await save(character);
    return character;
  }
}
