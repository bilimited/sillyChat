import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../api/chat_message.dart' show freezeJson;
import '../api/chat_request.dart';
import '../models/character.dart';
import '../models/chat_group.dart';
import '../models/lorebook.dart';
import '../models/preset.dart' show PromptRole;
import '../models/tool_category.dart';
import '../models/tool_permissions.dart';
import '../notifiers/character_notifier.dart';
import '../notifiers/chat_group_notifier.dart';
import '../notifiers/lorebook_notifier.dart';
import '../repositories/entity_repository.dart';
import '../storage/entity_revision.dart';
import '../storage/mutation_log_store.dart';
import 'data_tool_definitions.dart';
import 'tool_args.dart';
import 'tool_context.dart';
import 'tool_text.dart';
import 'tool_error.dart';

final dataToolsProvider = Provider<DataTools>(DataTools.new);

/// 角色、群聊、世界书的增删改查。
///
/// 所有修改都要求先读取并回传 revision；比对与写入在模块队列内完成，
/// 因此用户同时修改时不会静默覆盖。助手不能修改自身工具授权，也不能
/// 触碰内置助手、用户角色和当前发送者。
class DataTools {
  DataTools(this._ref);
  final Ref _ref;

  static const category = ToolCategory.data;

  ToolPermissions _permissions(String characterId) {
    if (!_ref.mounted) throw const ToolDenied('工具已不可用');
    final collection = _ref.read(charactersProvider).asData?.value;
    Character? character;
    for (final item in collection?.items ?? const <Character>[]) {
      if (item.id == characterId) {
        character = item;
        break;
      }
    }
    if (character is! AssistantCharacter) {
      throw const ToolDenied('仅助手可以使用工具');
    }
    return character.toolPermissions;
  }

  Future<List<ToolDefinition>> definitions(String characterId) async {
    await _ref.read(charactersProvider.future);
    try {
      if (!_permissions(characterId).permits(category)) return const [];
      return DataToolDefinitions.all;
    } on ToolDenied {
      return const [];
    }
  }

  Future<Map<String, dynamic>> execute(
    String characterId,
    String name,
    Map<String, dynamic> arguments, {
    required ToolCallContext context,
  }) async {
    try {
      final args = ToolArgs(freezeJson(arguments) as Map<String, dynamic>);
      await _ref.read(charactersProvider.future);
      if (!DataToolDefinitions.ids.contains(name)) {
        return toolError('unknown_tool', '未知数据工具');
      }
      if (!_permissions(characterId).permits(category)) {
        throw const ToolDenied();
      }
      if (context.isCancelled?.call() == true) throw const ToolCancelled();
      return switch (name) {
        'character_list' => await _characterList(args),
        'character_read' => await _characterRead(args),
        'character_write' => await _characterWrite(characterId, args, context),
        'character_delete' => await _characterDelete(
          characterId,
          args,
          context,
        ),
        'group_list' => await _groupList(args),
        'group_read' => await _groupRead(args),
        'group_write' => await _groupWrite(characterId, args, context),
        'group_delete' => await _groupDelete(characterId, args, context),
        'lorebook_list' => await _lorebookList(args),
        'lorebook_read' => await _lorebookRead(args),
        'lorebook_write' => await _lorebookWrite(characterId, args, context),
        'lorebook_delete' => await _lorebookDelete(characterId, args, context),
        'lorebook_entry_read' => await _entryRead(args),
        'lorebook_entry_write' => await _entryWrite(characterId, args, context),
        'lorebook_entry_delete' => await _entryDelete(
          characterId,
          args,
          context,
        ),
        'lorebook_search' => await _search(args),
        _ => toolError('unknown_tool', '未知数据工具'),
      };
    } on ToolDenied catch (error) {
      return toolError('permission_denied', error.message);
    } on ToolCancelled {
      return toolError('cancelled', '工具调用已停止');
    } on ToolNotFound catch (error) {
      return toolError('not_found', error.message);
    } on ToolFailure catch (error) {
      return toolError(error.code, error.message);
    } on EntityConflict catch (error) {
      return toolError('conflict', '内容已被修改，请重新读取后再试', {
        'currentRevision': error.currentRevision,
      });
    } on EntityMissing {
      return toolError('not_found', '目标已不存在，请重新读取');
    } on FormatException catch (error) {
      return toolError('invalid_arguments', error.message);
    } on ArgumentError catch (error) {
      return toolError('invalid_arguments', error.message.toString());
    } on StateError catch (error) {
      return toolError('failed', error.message);
    } catch (_) {
      return toolError('unavailable', '无法完成数据操作，请稍后重试');
    }
  }

  Future<EntityCollection<Character>> _characters() =>
      _ref.read(charactersProvider.future);

  Future<Character> _findCharacter(String id) async {
    for (final character in (await _characters()).items) {
      if (character.id == id) return character;
    }
    throw const ToolNotFound('角色不存在');
  }

  Future<Lorebook> _findLorebook(String id) async {
    for (final book in (await _ref.read(lorebooksProvider.future)).items) {
      if (book.id == id) return book;
    }
    throw const ToolNotFound('世界书不存在');
  }

  Map<String, dynamic> _characterSummary(Character character) => {
    'id': character.id,
    'name': character.name,
    'kind': character.kind.name,
    if (character.isBuiltIn) 'builtIn': true,
    if (character.isUser) 'isUser': true,
    'lorebookCount': character.lorebookIds.length,
    if (character is RoleplayCharacter)
      'relationCount': character.relations.length,
  };

  Map<String, dynamic> _characterDetail(Character character) => {
    ..._characterSummary(character),
    'prompt': character.prompt,
    'lorebookIds': character.lorebookIds,
    if (character is RoleplayCharacter) ...{
      'brief': character.brief,
      'usage': character.usage.name,
      'relations': [for (final r in character.relations) r.toJson()],
    },
  };

  Future<Map<String, dynamic>> _characterList(ToolArgs args) async {
    args.allow({'kind', 'query', 'offset', 'limit'});
    final kind = args.string('kind');
    if (kind != null && kind != 'assistant' && kind != 'roleplay') {
      throw const FormatException('kind 必须是 assistant 或 roleplay');
    }
    final query = args.string('query')?.trim().toLowerCase();
    final offset = args.integer('offset', 0, 0, 2147483647);
    final limit = args.integer('limit', 50, 1, 200);
    final items =
        (await _characters()).items
            .where((character) => kind == null || character.kind.name == kind)
            .where(
              (character) =>
                  query == null ||
                  query.isEmpty ||
                  character.name.toLowerCase().contains(query),
            )
            .toList();
    final page = items.skip(offset).take(limit).toList();
    final end = offset + page.length;
    return {
      'ok': true,
      'characters': [
        for (final character in page) _characterSummary(character),
      ],
      'total': items.length,
      'nextOffset': end < items.length ? end : null,
    };
  }

  Future<Map<String, dynamic>> _characterRead(ToolArgs args) async {
    args.allow({'id'});
    final character = await _findCharacter(args.required('id'));
    return {
      'ok': true,
      'character': _characterDetail(character),
      'revision': entityRevision(character.toJson()),
    };
  }

  Future<Map<String, dynamic>> _characterWrite(
    String actorId,
    ToolArgs args,
    ToolCallContext context,
  ) async {
    args.allow({
      'id',
      'expectedRevision',
      'kind',
      'name',
      'prompt',
      'brief',
      'lorebookIds',
      'relations',
    });
    final id = args.string('id');
    final expected = args.revision('expectedRevision');
    final kind = args.string('kind');
    final name = args.string('name');
    final prompt = args.string('prompt');
    final brief = args.string('brief');
    final lorebookIds = args.strings('lorebookIds');
    final relations = _relations(args.objects('relations'));
    final notifier = _ref.read(charactersProvider.notifier);
    await _validateLorebooks(lorebookIds);

    if (id == null) {
      if (expected != null) {
        throw const FormatException('新建角色时不要填写 expectedRevision');
      }
      if (kind != null && kind != 'assistant' && kind != 'roleplay') {
        throw const FormatException('kind 必须是 assistant 或 roleplay');
      }
      final characterName = (name ?? '').trim();
      if (characterName.isEmpty) {
        throw const FormatException('新建角色需要非空 name');
      }
      if (kind == 'assistant' && (brief != null || relations != null)) {
        throw const FormatException('助手不支持 brief 或 relations');
      }
      final relationList = await _validateRelations(relations);
      return _mutate(
        actorId: actorId,
        context: context,
        tool: 'character_write',
        action: 'create',
        targetKind: 'character',
        targetId: (result) => result!['id'] as String,
        body: () async {
          final Character created;
          if (kind == 'assistant') {
            created = await notifier.createAssistant(
              characterName,
              prompt: prompt ?? '',
              lorebookIds: lorebookIds ?? const [],
              // 工具新建的助手默认不获得任何授权，避免自行扩权。
              toolPermissions: const ToolPermissions.none(),
            );
          } else {
            created = await notifier.createRoleplay(
              characterName,
              prompt: prompt ?? '',
              brief: brief ?? '',
              relations: relationList ?? const [],
              lorebookIds: lorebookIds ?? const [],
            );
          }
          return {
            'ok': true,
            'id': created.id,
            'revision': entityRevision(created.toJson()),
          };
        },
      );
    }

    if (kind != null) throw const FormatException('不能修改角色类别');
    final revision = args.revision('expectedRevision', required: true)!;
    final current = await _findCharacter(id);
    if (current.isBuiltIn) throw const ToolDenied('内置助手不能修改');
    if (current.isUser) throw const ToolDenied('用户角色不能由工具修改');
    if (id == actorId) throw const ToolDenied('不能修改当前发送者自身');
    if (current is AssistantCharacter && (brief != null || relations != null)) {
      throw const FormatException('助手不支持 brief 或 relations');
    }
    final relationList = await _validateRelations(relations, selfId: id);
    return _mutate(
      actorId: actorId,
      context: context,
      tool: 'character_write',
      action: 'update',
      targetKind: 'character',
      targetId: (_) => id,
      before: revision,
      body: () async {
        await notifier.updateIfRevision(id, revision, (character) {
          if (character is AssistantCharacter) {
            return character.copyWith(
              name: name,
              prompt: prompt,
              lorebookIds: lorebookIds,
            );
          }
          return (character as RoleplayCharacter).copyWith(
            name: name,
            prompt: prompt,
            brief: brief,
            lorebookIds: lorebookIds,
            relations: relationList,
          );
        });
        final updated = await _findCharacter(id);
        return {
          'ok': true,
          'id': id,
          'revision': entityRevision(updated.toJson()),
        };
      },
    );
  }

  Future<Map<String, dynamic>> _characterDelete(
    String actorId,
    ToolArgs args,
    ToolCallContext context,
  ) async {
    args.allow({'id', 'expectedRevision'});
    final id = args.required('id');
    final revision = args.revision('expectedRevision', required: true)!;
    final current = await _findCharacter(id);
    if (current.isBuiltIn) throw const ToolDenied('内置助手不能删除');
    if (current.isUser) throw const ToolDenied('用户角色不能由工具删除');
    if (id == actorId) throw const ToolDenied('不能删除当前发送者自身');
    return _mutate(
      actorId: actorId,
      context: context,
      tool: 'character_delete',
      action: 'delete',
      targetKind: 'character',
      targetId: (_) => id,
      before: revision,
      body: () async {
        await _ref
            .read(charactersProvider.notifier)
            .deleteIfRevision(id, revision);
        return {'ok': true};
      },
    );
  }

  Future<Map<String, dynamic>> _groupList(ToolArgs args) async {
    args.allow({'query', 'offset', 'limit'});
    final query = args.string('query')?.trim().toLowerCase();
    final offset = args.integer('offset', 0, 0, 2147483647);
    final limit = args.integer('limit', 50, 1, 200);
    final items =
        (await _ref.read(chatGroupsProvider.future)).items
            .where(
              (group) =>
                  query == null ||
                  query.isEmpty ||
                  group.name.toLowerCase().contains(query),
            )
            .toList();
    final page = items.skip(offset).take(limit).toList();
    final end = offset + page.length;
    return {
      'ok': true,
      'groups': [
        for (final group in page)
          {
            'id': group.id,
            'name': group.name,
            'memberCount': group.memberCharacterIds.length,
          },
      ],
      'total': items.length,
      'nextOffset': end < items.length ? end : null,
    };
  }

  Future<ChatGroup> _findGroup(String id) async {
    for (final group in (await _ref.read(chatGroupsProvider.future)).items) {
      if (group.id == id) return group;
    }
    throw const ToolNotFound('群聊不存在');
  }

  Future<Map<String, dynamic>> _groupRead(ToolArgs args) async {
    args.allow({'id'});
    final group = await _findGroup(args.required('id'));
    return {
      'ok': true,
      'group': {
        'id': group.id,
        'name': group.name,
        'memberCharacterIds': group.memberCharacterIds,
        'prompt': group.prompt,
      },
      'revision': entityRevision(group.toJson()),
    };
  }

  Future<Map<String, dynamic>> _groupWrite(
    String actorId,
    ToolArgs args,
    ToolCallContext context,
  ) async {
    args.allow({
      'id',
      'expectedRevision',
      'name',
      'memberCharacterIds',
      'prompt',
    });
    final id = args.string('id');
    final expected = args.revision('expectedRevision');
    final name = args.string('name');
    final members = args.strings('memberCharacterIds');
    final prompt = args.string('prompt');
    final notifier = _ref.read(chatGroupsProvider.notifier);

    if (id == null) {
      if (expected != null) {
        throw const FormatException('新建群聊时不要填写 expectedRevision');
      }
      final groupName = (name ?? '').trim();
      if (groupName.isEmpty) {
        throw const FormatException('新建群聊需要非空 name');
      }
      return _mutate(
        actorId: actorId,
        context: context,
        tool: 'group_write',
        action: 'create',
        targetKind: 'group',
        targetId: (result) => result!['id'] as String,
        body: () async {
          final group = await notifier.create(
            groupName,
            memberCharacterIds: members ?? const [],
            prompt: prompt ?? '',
          );
          return {
            'ok': true,
            'id': group.id,
            'revision': entityRevision(group.toJson()),
          };
        },
      );
    }

    final revision = args.revision('expectedRevision', required: true)!;
    await _findGroup(id);
    return _mutate(
      actorId: actorId,
      context: context,
      tool: 'group_write',
      action: 'update',
      targetKind: 'group',
      targetId: (_) => id,
      before: revision,
      body: () async {
        await notifier.updateIfRevision(
          id,
          revision,
          (group) => group.copyWith(
            name: name,
            memberCharacterIds: members,
            prompt: prompt,
          ),
        );
        final updated = await _findGroup(id);
        return {
          'ok': true,
          'id': id,
          'revision': entityRevision(updated.toJson()),
        };
      },
    );
  }

  Future<Map<String, dynamic>> _groupDelete(
    String actorId,
    ToolArgs args,
    ToolCallContext context,
  ) async {
    args.allow({'id', 'expectedRevision'});
    final id = args.required('id');
    final revision = args.revision('expectedRevision', required: true)!;
    await _findGroup(id);
    return _mutate(
      actorId: actorId,
      context: context,
      tool: 'group_delete',
      action: 'delete',
      targetKind: 'group',
      targetId: (_) => id,
      before: revision,
      body: () async {
        await _ref
            .read(chatGroupsProvider.notifier)
            .deleteIfRevision(id, revision);
        return {'ok': true};
      },
    );
  }

  Future<Map<String, dynamic>> _lorebookList(ToolArgs args) async {
    args.allow({'query', 'offset', 'limit'});
    final query = args.string('query')?.trim().toLowerCase();
    final offset = args.integer('offset', 0, 0, 2147483647);
    final limit = args.integer('limit', 50, 1, 200);
    final items =
        (await _ref.read(lorebooksProvider.future)).items
            .where(
              (book) =>
                  query == null ||
                  query.isEmpty ||
                  book.name.toLowerCase().contains(query),
            )
            .toList();
    final page = items.skip(offset).take(limit).toList();
    final end = offset + page.length;
    return {
      'ok': true,
      'lorebooks': [
        for (final book in page)
          {
            'id': book.id,
            'name': book.name,
            'entryCount': book.entries.length,
            'enabledCount': book.entries.where((e) => e.enabled).length,
          },
      ],
      'total': items.length,
      'nextOffset': end < items.length ? end : null,
    };
  }

  Future<Map<String, dynamic>> _lorebookRead(ToolArgs args) async {
    args.allow({'id'});
    final book = await _findLorebook(args.required('id'));
    return {
      'ok': true,
      'lorebook': {
        'id': book.id,
        'name': book.name,
        'entries': [
          for (final (index, entry) in book.entries.indexed)
            {
              'id': entry.id,
              'name': entry.name,
              'index': index,
              'enabled': entry.enabled,
              'role': entry.role.name,
              'position': entry.position.toJson(),
              'contentLength': entry.content.length,
            },
        ],
      },
      'revision': entityRevision(book.toJson()),
    };
  }

  Future<Map<String, dynamic>> _lorebookWrite(
    String actorId,
    ToolArgs args,
    ToolCallContext context,
  ) async {
    args.allow({'id', 'expectedRevision', 'name'});
    final id = args.string('id');
    final expected = args.revision('expectedRevision');
    final name = (args.string('name') ?? '').trim();
    if (name.isEmpty) throw const FormatException('需要非空 name');
    final notifier = _ref.read(lorebooksProvider.notifier);

    if (id == null) {
      if (expected != null) {
        throw const FormatException('新建世界书时不要填写 expectedRevision');
      }
      return _mutate(
        actorId: actorId,
        context: context,
        tool: 'lorebook_write',
        action: 'create',
        targetKind: 'lorebook',
        targetId: (result) => result!['id'] as String,
        body: () async {
          final book = await notifier.create(name);
          return {
            'ok': true,
            'id': book.id,
            'revision': entityRevision(book.toJson()),
          };
        },
      );
    }

    final revision = args.revision('expectedRevision', required: true)!;
    await _findLorebook(id);
    return _mutate(
      actorId: actorId,
      context: context,
      tool: 'lorebook_write',
      action: 'update',
      targetKind: 'lorebook',
      targetId: (_) => id,
      before: revision,
      body: () async {
        await notifier.updateIfRevision(
          id,
          revision,
          (book) => book.copyWith(name: name),
        );
        final updated = await _findLorebook(id);
        return {
          'ok': true,
          'id': id,
          'revision': entityRevision(updated.toJson()),
        };
      },
    );
  }

  Future<Map<String, dynamic>> _lorebookDelete(
    String actorId,
    ToolArgs args,
    ToolCallContext context,
  ) async {
    args.allow({'id', 'expectedRevision'});
    final id = args.required('id');
    final revision = args.revision('expectedRevision', required: true)!;
    await _findLorebook(id);
    for (final character in (await _characters()).items) {
      if (character.lorebookIds.contains(id)) {
        throw const ToolFailure('in_use', '世界书仍被角色引用，请先解除角色绑定');
      }
    }
    return _mutate(
      actorId: actorId,
      context: context,
      tool: 'lorebook_delete',
      action: 'delete',
      targetKind: 'lorebook',
      targetId: (_) => id,
      before: revision,
      body: () async {
        await _ref
            .read(lorebooksProvider.notifier)
            .deleteIfRevision(id, revision);
        return {'ok': true};
      },
    );
  }

  Future<Map<String, dynamic>> _entryRead(ToolArgs args) async {
    args.allow({'lorebookId', 'entryId'});
    final book = await _findLorebook(args.required('lorebookId'));
    final entryId = args.required('entryId');
    final index = book.entries.indexWhere((entry) => entry.id == entryId);
    if (index < 0) throw const ToolNotFound('世界书条目不存在');
    final entry = book.entries[index];
    return {
      'ok': true,
      'lorebookId': book.id,
      'entry': {...entry.toJson(), 'index': index},
      'entryRevision': entityRevision(entry.toJson()),
    };
  }

  Future<Map<String, dynamic>> _entryWrite(
    String actorId,
    ToolArgs args,
    ToolCallContext context,
  ) async {
    args.allow({
      'lorebookId',
      'entryId',
      'expectedEntryRevision',
      'name',
      'content',
      'appendContent',
      'enabled',
      'role',
      'position',
      'index',
    });
    final bookId = args.required('lorebookId');
    final entryId = args.string('entryId');
    final expected = args.revision('expectedEntryRevision');
    final name = args.string('name');
    final content = args.string('content');
    final append = args.string('appendContent');
    final enabled = args.boolean('enabled');
    final role = _role(args.string('role'));
    final position = _position(args.object('position'));
    final index = args.integer('index', -1, -1, 2147483647);
    if (content != null && append != null) {
      throw const FormatException('content 与 appendContent 不能同时提供');
    }
    if (name != null && name.trim().isEmpty) {
      throw const FormatException('条目名称不能为空');
    }
    final book = await _findLorebook(bookId);
    final notifier = _ref.read(lorebooksProvider.notifier);

    if (entryId == null) {
      if (expected != null) {
        throw const FormatException('新建条目时不要填写 expectedEntryRevision');
      }
      final entryName = (name ?? '').trim();
      if (entryName.isEmpty) {
        throw const FormatException('新建条目需要非空 name');
      }
      return _mutate(
        actorId: actorId,
        context: context,
        tool: 'lorebook_entry_write',
        action: 'create',
        targetKind: 'lorebook_entry',
        targetId: (result) => result!['entryId'] as String,
        body: () async {
          final entry = LorebookEntry(
            id: const Uuid().v4(),
            name: entryName,
            content: content ?? '',
            enabled: enabled ?? true,
            role: role ?? PromptRole.system,
            position: position ?? SlotPosition('before_character'),
          );
          await notifier.changeEntity(bookId, (current) {
            final entries = current.entries.toList();
            final at =
                index < 0 || index > entries.length ? entries.length : index;
            entries.insert(at, entry);
            return current.copyWith(entries: entries);
          });
          return {
            'ok': true,
            'lorebookId': bookId,
            'entryId': entry.id,
            'entryRevision': entityRevision(entry.toJson()),
          };
        },
      );
    }

    final revision = args.revision('expectedEntryRevision', required: true)!;
    if (!book.entries.any((entry) => entry.id == entryId)) {
      throw const ToolNotFound('世界书条目不存在');
    }
    return _mutate(
      actorId: actorId,
      context: context,
      tool: 'lorebook_entry_write',
      action: 'update',
      targetKind: 'lorebook_entry',
      targetId: (_) => entryId,
      before: revision,
      body: () async {
        await notifier.changeEntity(bookId, (current) {
          final entries = current.entries.toList();
          final at = entries.indexWhere((entry) => entry.id == entryId);
          if (at < 0) throw const ToolNotFound('世界书条目不存在');
          final existing = entries[at];
          final currentRevision = entityRevision(existing.toJson());
          if (currentRevision != revision) {
            throw EntityConflict(entryId, currentRevision);
          }
          final next = existing.copyWith(
            name: name,
            content:
                content ??
                (append == null ? null : '${existing.content}$append'),
            enabled: enabled,
            role: role,
            position: position,
          );
          entries[at] = next;
          if (index >= 0 && index < entries.length && index != at) {
            entries.removeAt(at);
            entries.insert(index, next);
          }
          return current.copyWith(entries: entries);
        });
        final updated = await _findLorebook(bookId);
        final entry = updated.entries.firstWhere(
          (item) => item.id == entryId,
          orElse: () => throw const ToolNotFound('世界书条目不存在'),
        );
        return {
          'ok': true,
          'lorebookId': bookId,
          'entryId': entryId,
          'entryRevision': entityRevision(entry.toJson()),
        };
      },
    );
  }

  Future<Map<String, dynamic>> _entryDelete(
    String actorId,
    ToolArgs args,
    ToolCallContext context,
  ) async {
    args.allow({'lorebookId', 'entryId', 'expectedEntryRevision'});
    final bookId = args.required('lorebookId');
    final entryId = args.required('entryId');
    final revision = args.revision('expectedEntryRevision', required: true)!;
    final book = await _findLorebook(bookId);
    final existing = book.entries.where((entry) => entry.id == entryId);
    if (existing.isEmpty) throw const ToolNotFound('世界书条目不存在');
    if (entityRevision(existing.first.toJson()) != revision) {
      throw EntityConflict(entryId, entityRevision(existing.first.toJson()));
    }
    return _mutate(
      actorId: actorId,
      context: context,
      tool: 'lorebook_entry_delete',
      action: 'delete',
      targetKind: 'lorebook_entry',
      targetId: (_) => entryId,
      before: revision,
      body: () async {
        await _ref.read(lorebooksProvider.notifier).changeEntity(bookId, (
          current,
        ) {
          final entries = current.entries.toList();
          final at = entries.indexWhere((entry) => entry.id == entryId);
          if (at < 0) throw const ToolNotFound('世界书条目不存在');
          final currentRevision = entityRevision(entries[at].toJson());
          if (currentRevision != revision) {
            throw EntityConflict(entryId, currentRevision);
          }
          entries.removeAt(at);
          return current.copyWith(entries: entries);
        });
        return {'ok': true};
      },
    );
  }

  Future<Map<String, dynamic>> _search(ToolArgs args) async {
    args.allow({'query', 'lorebookId', 'limit'});
    final query = args.required('query').trim();
    if (query.isEmpty) throw const FormatException('query 不能为空');
    if (query.length > 200) throw const FormatException('query 过长');
    final bookId = args.string('lorebookId');
    final limit = args.integer('limit', 20, 1, 50);
    final needle = query.toLowerCase();
    final results = <Map<String, dynamic>>[];
    var truncated = false;
    outer:
    for (final book in (await _ref.read(lorebooksProvider.future)).items) {
      if (bookId != null && book.id != bookId) continue;
      for (final entry in book.entries) {
        final matches = <Map<String, dynamic>>[];
        for (final field in const ['name', 'content']) {
          final source = field == 'name' ? entry.name : entry.content;
          final lower = source.toLowerCase();
          var from = 0;
          while (matches.length < 3) {
            final at = lower.indexOf(needle, from);
            if (at < 0) break;
            matches.add({
              'field': field,
              'offset': at,
              'snippet': textSnippet(source, at, query.length, 40),
            });
            from = at + needle.length;
          }
        }
        if (matches.isEmpty) continue;
        results.add({
          'lorebookId': book.id,
          'lorebookName': book.name,
          'entryId': entry.id,
          'entryName': entry.name,
          'enabled': entry.enabled,
          'matches': matches,
        });
        if (results.length >= limit) {
          truncated = true;
          break outer;
        }
      }
    }
    return {'ok': true, 'results': results, 'truncated': truncated};
  }

  Future<void> _validateLorebooks(List<String>? ids) async {
    if (ids == null) return;
    final books =
        (await _ref.read(
          lorebooksProvider.future,
        )).items.map((book) => book.id).toSet();
    for (final id in ids) {
      if (!books.contains(id)) throw FormatException('世界书不存在: $id');
    }
  }

  Future<List<CharacterRelation>?> _validateRelations(
    List<CharacterRelation>? relations, {
    String? selfId,
  }) async {
    if (relations == null) return null;
    final ids = (await _characters()).items.map((c) => c.id).toSet();
    final seen = <String>{};
    for (final relation in relations) {
      if (relation.targetCharacterId == selfId) {
        throw const FormatException('角色不能与自己建立关系');
      }
      if (relation.description.trim().isEmpty) {
        throw const FormatException('关系描述不能为空');
      }
      if (!seen.add(relation.targetCharacterId)) {
        throw const FormatException('关系目标不能重复');
      }
      if (!ids.contains(relation.targetCharacterId)) {
        throw FormatException('关系目标不存在: ${relation.targetCharacterId}');
      }
    }
    return relations;
  }

  List<CharacterRelation>? _relations(List<Map<String, dynamic>>? values) {
    if (values == null) return null;
    try {
      return [for (final value in values) CharacterRelation.fromJson(value)];
    } on TypeError {
      throw const FormatException('relations 字段格式错误');
    }
  }

  PromptRole? _role(String? value) {
    if (value == null) return null;
    for (final role in PromptRole.values) {
      if (role.name == value) return role;
    }
    throw const FormatException('role 必须是 system、user 或 assistant');
  }

  LorebookPosition? _position(Map<String, dynamic>? value) {
    if (value == null) return null;
    final type = value['type'];
    if (type == 'slot') {
      final key = value['slotKey'];
      if (key is! String || key.trim().isEmpty) {
        throw const FormatException('position.slotKey 必须是非空字符串');
      }
      return SlotPosition(key);
    }
    if (type == 'historyDepth') {
      final depth = value['depth'];
      if (depth is! int || depth < 0) {
        throw const FormatException('position.depth 必须是非负整数');
      }
      return HistoryDepthPosition(depth);
    }
    throw const FormatException('position.type 必须是 slot 或 historyDepth');
  }

  /// 执行修改并在结束后写变更日志；日志失败不改变已提交的结果。
  Future<Map<String, dynamic>> _mutate({
    required String? actorId,
    required ToolCallContext context,
    required String tool,
    required String action,
    required String targetKind,
    required String Function(Map<String, dynamic>? result) targetId,
    required Future<Map<String, dynamic>> Function() body,
    String? before,
  }) async {
    Map<String, dynamic>? result;
    Object? failure;
    try {
      result = await body();
      return result;
    } catch (error) {
      failure = error;
      rethrow;
    } finally {
      var logged = true;
      try {
        final log = await _ref.read(mutationLogProvider.future);
        await log.append(
          tool: tool,
          category: category.id,
          action: action,
          targetKind: targetKind,
          targetId: targetId(result),
          result: failure == null ? 'ok' : 'failed',
          actorCharacterId: actorId ?? 'system',
          conversationId: context.conversationId,
          toolCallId: context.toolCallId,
          before: before,
          after:
              result?['revision'] as String? ??
              result?['entryRevision'] as String?,
          errorCode: failure == null ? null : _errorCode(failure),
        );
      } catch (_) {
        logged = false;
      }
      if (!logged && result != null) {
        result['warning'] = 'mutation_log_failed';
      }
    }
  }

  String _errorCode(Object error) => switch (error) {
    ToolDenied() => 'permission_denied',
    ToolNotFound() => 'not_found',
    ToolFailure(:final code) => code,
    EntityConflict() => 'conflict',
    EntityMissing() => 'not_found',
    FormatException() => 'invalid_arguments',
    ArgumentError() => 'invalid_arguments',
    _ => 'failed',
  };
}
