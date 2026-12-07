import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/chat_message.dart' show freezeJson;
import '../api/chat_request.dart';
import '../models/character.dart';
import '../models/conversation.dart';
import '../models/message.dart';
import '../models/tool_category.dart';
import '../models/tool_permissions.dart';
import '../notifiers/character_notifier.dart';
import '../repositories/conversation_repository.dart';
import 'tool_args.dart';
import 'tool_context.dart';
import 'tool_error.dart';
import 'tool_text.dart';

final chatHistoryToolsProvider = Provider(ChatHistoryTools.new);

/// 只读的聊天访问：列表、按会话读取、跨会话检索。
///
/// 范围固定为当前用户身份名下的会话，排除侧边聊天和隐藏消息，
/// 不修改任何会话状态，也不写入生成中的草稿。
class ChatHistoryTools {
  ChatHistoryTools(this._ref);
  final Ref _ref;

  static const category = ToolCategory.chat;
  static const ids = ['chat_list', 'chat_read', 'chat_search'];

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
      return _definitions;
    } on ToolDenied {
      return const [];
    }
  }

  static Map<String, dynamic> _string(String description) => {
    'type': 'string',
    'description': description,
  };
  static Map<String, dynamic> _integer(int minimum, int maximum) => {
    'type': 'integer',
    'minimum': minimum,
    'maximum': maximum,
  };
  static ToolDefinition _tool(
    String id,
    String description,
    Map<String, dynamic> properties, [
    List<String> required = const [],
  ]) => ToolDefinition(
    name: id,
    description: description,
    parameters: {
      'type': 'object',
      'properties': properties,
      'required': required,
      'additionalProperties': false,
    },
  );

  static final List<ToolDefinition> _definitions = List.unmodifiable([
    _tool('chat_list', '列出当前用户身份下的会话摘要，可按名称、角色和时间过滤。', {
      'query': _string('匹配会话名称、首条用户消息或最后一条消息。'),
      'characterId': _string('只保留与该角色的一对一会话。'),
      'updatedAfter': _string('ISO 8601 时间，只保留之后有更新的会话。'),
      'updatedBefore': _string('ISO 8601 时间，只保留之前有更新的会话。'),
      'offset': _integer(0, 2147483647),
      'limit': _integer(1, 100),
    }),
    _tool(
      'chat_read',
      '按顺序读取会话消息。省略 conversationId 时读取当前会话。'
          '隐藏消息（内部上下文）不会返回；单条正文过长会被截断。',
      {
        'conversationId': _string('会话 ID，省略表示当前会话。'),
        'offset': _integer(0, 2147483647),
        'limit': _integer(1, 100),
        'aroundMessageId': _string('以该消息为中心读取一段，忽略 offset。'),
      },
    ),
    _tool(
      'chat_search',
      '在当前用户身份下的会话中按关键词检索消息，返回命中片段与位置。'
          '可限定会话、发送角色和时间范围。',
      {
        'query': _string('关键词，忽略大小写，最多 200 字。'),
        'conversationId': _string('只搜索指定会话。'),
        'characterId': _string('只匹配该角色发送的消息。'),
        'after': _string('ISO 8601 时间，只匹配之后的消息。'),
        'before': _string('ISO 8601 时间，只匹配之前的消息。'),
        'limit': _integer(1, 50),
        'contextChars': _integer(0, 200),
      },
      ['query'],
    ),
  ]);

  Future<Map<String, dynamic>> execute(
    String characterId,
    String name,
    Map<String, dynamic> arguments, {
    required ToolCallContext context,
  }) async {
    try {
      final args = ToolArgs(freezeJson(arguments) as Map<String, dynamic>);
      await _ref.read(charactersProvider.future);
      if (!ids.contains(name)) return toolError('unknown_tool', '未知聊天工具');
      if (!_permissions(characterId).permits(category)) {
        throw const ToolDenied();
      }
      if (context.isCancelled?.call() == true) throw const ToolCancelled();
      final userId = _activeUserId();
      return switch (name) {
        'chat_list' => await _list(args, userId),
        'chat_read' => await _read(args, userId, context),
        'chat_search' => await _search(args, userId),
        _ => toolError('unknown_tool', '未知聊天工具'),
      };
    } on ToolDenied catch (error) {
      return toolError('permission_denied', error.message);
    } on ToolCancelled {
      return toolError('cancelled', '工具调用已停止');
    } on ToolNotFound catch (error) {
      return toolError('not_found', error.message);
    } on ToolFailure catch (error) {
      return toolError(error.code, error.message);
    } on FormatException catch (error) {
      return toolError('invalid_arguments', error.message);
    } catch (_) {
      return toolError('unavailable', '无法读取聊天记录，请稍后重试');
    }
  }

  String _activeUserId() {
    final user = _ref.read(activeUserCharacterProvider).asData?.value;
    if (user == null) {
      throw const ToolFailure('identity_unavailable', '当前用户身份不可用');
    }
    return user.id;
  }

  Future<List<ConversationSummary>> _summaries(String userId) async {
    final repository = await _ref.read(conversationRepositoryProvider.future);
    final catalog = await repository.listSummaries();
    return catalog.items
        .where(
          (item) => item.userCharacterId == userId && !isSideChatId(item.id),
        )
        .toList();
  }

  Future<Map<String, String>> _names() async {
    final result = <String, String>{};
    for (final character
        in (await _ref.read(charactersProvider.future)).items) {
      result[character.id] = character.name;
    }
    return result;
  }

  Map<String, dynamic> _senderJson(
    MessageSender sender,
    Map<String, String> names,
  ) => switch (sender) {
    UserSender(:final userId) => {
      'type': 'user',
      'id': userId,
      'name': names[userId] ?? '用户',
    },
    CharacterSender(:final characterId) => {
      'type': 'character',
      'id': characterId,
      'name': names[characterId] ?? '未知角色',
    },
  };

  Future<Map<String, dynamic>> _list(ToolArgs args, String userId) async {
    args.allow({
      'query',
      'characterId',
      'updatedAfter',
      'updatedBefore',
      'offset',
      'limit',
    });
    final query = args.string('query')?.trim().toLowerCase();
    final characterId = args.string('characterId');
    final after = _time(args.string('updatedAfter'), 'updatedAfter');
    final before = _time(args.string('updatedBefore'), 'updatedBefore');
    final offset = args.integer('offset', 0, 0, 2147483647);
    final limit = args.integer('limit', 30, 1, 100);
    final items =
        (await _summaries(userId)).where((item) {
          if (characterId != null &&
              !(item.mode == ConversationMode.direct &&
                  item.characterIds.contains(characterId))) {
            return false;
          }
          if (after != null && !item.updatedAt.isAfter(after)) return false;
          if (before != null && !item.updatedAt.isBefore(before)) return false;
          if (query == null || query.isEmpty) return true;
          return item.name.toLowerCase().contains(query) ||
              (item.firstUserMessage?.toLowerCase().contains(query) ?? false) ||
              (item.lastMessage?.toLowerCase().contains(query) ?? false);
        }).toList();
    final page = items.skip(offset).take(limit).toList();
    final end = offset + page.length;
    return {
      'ok': true,
      'conversations': [
        for (final item in page)
          {
            'id': item.id,
            'name': item.name,
            'mode': item.mode.name,
            'characterIds': item.characterIds,
            if (item.groupId != null) 'groupId': item.groupId,
            'updatedAt': item.updatedAt.toIso8601String(),
            'messageCount': item.messageCount,
            if (item.lastMessage != null) 'lastMessage': item.lastMessage,
          },
      ],
      'total': items.length,
      'nextOffset': end < items.length ? end : null,
    };
  }

  Future<Map<String, dynamic>> _read(
    ToolArgs args,
    String userId,
    ToolCallContext context,
  ) async {
    args.allow({'conversationId', 'offset', 'limit', 'aroundMessageId'});
    final conversationId =
        args.string('conversationId') ?? context.conversationId;
    if (isSideChatId(conversationId)) {
      throw const ToolFailure('unsupported', '侧边聊天不保存，无法读取');
    }
    final offset = args.integer('offset', 0, 0, 2147483647);
    final limit = args.integer('limit', 30, 1, 100);
    final around = args.string('aroundMessageId');
    final repository = await _ref.read(conversationRepositoryProvider.future);
    final conversation = await repository.get(conversationId);
    // 不属于当前身份的会话按不存在处理，不泄露是否存在。
    if (conversation == null || conversation.userCharacterId != userId) {
      throw const ToolNotFound('会话不存在');
    }
    final messages = conversation.visibleMessages;
    var start = offset;
    if (around != null) {
      final index = messages.indexWhere((message) => message.id == around);
      if (index < 0) throw const ToolNotFound('消息不存在');
      start = index - limit ~/ 2;
      if (start < 0) start = 0;
      if (start + limit > messages.length) {
        start = messages.length - limit;
        if (start < 0) start = 0;
      }
    }
    final page = messages.skip(start).take(limit).toList();
    final names = await _names();
    return {
      'ok': true,
      'conversation': {
        'id': conversation.id,
        'name': conversation.name,
        'mode': conversation.mode.name,
        'updatedAt': conversation.updatedAt.toIso8601String(),
      },
      'messages': [for (final message in page) _messageJson(message, names)],
      'total': messages.length,
      'offset': start,
      'nextOffset':
          start + page.length < messages.length ? start + page.length : null,
      'prevOffset':
          start > 0 ? (start - limit).clamp(0, messages.length) : null,
    };
  }

  Future<Map<String, dynamic>> _search(ToolArgs args, String userId) async {
    args.allow({
      'query',
      'conversationId',
      'characterId',
      'after',
      'before',
      'limit',
      'contextChars',
    });
    final query = args.required('query').trim();
    if (query.length > 200) throw const FormatException('query 过长');
    final conversationId = args.string('conversationId');
    final characterId = args.string('characterId');
    final after = _time(args.string('after'), 'after');
    final before = _time(args.string('before'), 'before');
    final limit = args.integer('limit', 20, 1, 50);
    final contextChars = args.integer('contextChars', 40, 0, 200);
    final needle = query.toLowerCase();
    final names = await _names();
    final repository = await _ref.read(conversationRepositoryProvider.future);
    var candidates =
        (await _summaries(userId)).where((item) {
          if (conversationId != null && item.id != conversationId) return false;
          if (characterId != null &&
              !(item.mode == ConversationMode.direct &&
                  item.characterIds.contains(characterId))) {
            return false;
          }
          // 会话最后更新早于起点时不可能包含命中消息，可安全跳过。
          if (after != null && !item.updatedAt.isAfter(after)) return false;
          return true;
        }).toList();
    if (conversationId == null) candidates = candidates.take(50).toList();
    final results = <Map<String, dynamic>>[];
    var scanned = 0;
    var unreadable = 0;
    var truncated = false;
    outer:
    for (final summary in candidates) {
      Conversation? conversation;
      try {
        conversation = await repository.get(summary.id);
      } catch (_) {
        unreadable++;
        continue;
      }
      if (conversation == null || conversation.userCharacterId != userId) {
        continue;
      }
      scanned++;
      for (final message in conversation.visibleMessages) {
        if (characterId != null &&
            (message.sender is! CharacterSender ||
                (message.sender as CharacterSender).characterId !=
                    characterId)) {
          continue;
        }
        if (after != null && message.createdAt.isBefore(after)) continue;
        if (before != null && message.createdAt.isAfter(before)) continue;
        final text = message.content;
        final at = text.toLowerCase().indexOf(needle);
        if (at < 0) continue;
        results.add({
          'conversationId': conversation.id,
          'conversationName': conversation.name,
          'messageId': message.id,
          'sender': _senderJson(message.sender, names),
          'createdAt': message.createdAt.toIso8601String(),
          'offset': at,
          'snippet': textSnippet(text, at, query.length, contextChars),
        });
        if (results.length >= limit) {
          truncated = true;
          break outer;
        }
      }
    }
    return {
      'ok': true,
      'results': results,
      'scanned': scanned,
      'unreadable': unreadable,
      'truncated': truncated,
    };
  }

  Map<String, dynamic> _messageJson(
    Message message,
    Map<String, String> names,
  ) {
    final text = message.content;
    final truncated = text.runes.length > 2000;
    final tools = [
      for (final round in message.parts.whereType<MessageToolRoundPart>())
        for (final call in round.calls) call.name,
    ];
    return {
      'id': message.id,
      'sender': _senderJson(message.sender, names),
      'createdAt': message.createdAt.toIso8601String(),
      'text': truncated ? String.fromCharCodes(text.runes.take(2000)) : text,
      if (truncated) 'truncated': true,
      if (message.attachmentIds.isNotEmpty)
        'imageCount': message.attachmentIds.length,
      if (tools.isNotEmpty) 'tools': tools,
    };
  }

  DateTime? _time(String? value, String key) {
    if (value == null) return null;
    final parsed = DateTime.tryParse(value);
    if (parsed == null) {
      throw FormatException('$key 必须是 ISO 8601 时间');
    }
    return parsed.toUtc();
  }
}
