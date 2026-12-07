import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/models/tool_category.dart';
import 'package:flutter_example/silly-chat/models/tool_permissions.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_example/silly-chat/tools/chat_history_tools.dart';
import 'package:flutter_example/silly-chat/tools/data_tools.dart';
import 'package:flutter_example/silly-chat/tools/tool_context.dart';
import 'package:uuid/uuid.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ProviderContainer container;
  late AssistantCharacter assistant;
  var calls = 0;

  ToolCallContext context() => ToolCallContext(
    conversationId: 'conversation',
    toolCallId: 'call-${calls++}',
  );

  Future<Map<String, dynamic>> data(String tool, Map<String, dynamic> args) =>
      container
          .read(dataToolsProvider)
          .execute(assistant.id, tool, args, context: context());

  Future<Map<String, dynamic>> history(
    String tool,
    Map<String, dynamic> args,
  ) => container
      .read(chatHistoryToolsProvider)
      .execute(assistant.id, tool, args, context: context());

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-tools-');
    container = ProviderContainer(
      overrides: [
        dataDirectoryProvider.overrideWith((ref) async => directory),
        cacheDirectoryProvider.overrideWith(
          (ref) async => Directory('${directory.path}/cache'),
        ),
      ],
      retry: (_, __) => null,
    );
    await container.read(charactersProvider.future);
    assistant = await container
        .read(charactersProvider.notifier)
        .createAssistant('记录员', toolPermissions: const ToolPermissions.all());
  });
  tearDown(() async {
    container.dispose();
    await directory.delete(recursive: true);
  });

  group('数据工具', () {
    test('写入必须回传最新 revision，过期版本返回 conflict', () async {
      final created = await data('character_write', {
        'kind': 'roleplay',
        'name': '艾琳',
        'prompt': '最初的设定',
      });
      expect(created['ok'], isTrue);
      final id = created['id'] as String;

      final read = await data('character_read', {'id': id});
      final revision = read['revision'] as String;
      expect(revision, hasLength(64));
      expect((read['character'] as Map)['prompt'], '最初的设定');

      final updated = await data('character_write', {
        'id': id,
        'expectedRevision': revision,
        'prompt': '修改后的设定',
      });
      expect(updated['ok'], isTrue);
      expect(updated['revision'], isNot(revision));

      final stale = await data('character_write', {
        'id': id,
        'expectedRevision': revision,
        'prompt': '基于旧内容的覆盖',
      });
      expect(stale['ok'], isFalse);
      expect((stale['error'] as Map)['code'], 'conflict');
      expect(stale['currentRevision'], hasLength(64));

      final reread = await data('character_read', {'id': id});
      expect((reread['character'] as Map)['prompt'], '修改后的设定');
    });

    test('条目支持局部修改、追加正文与搜索', () async {
      final book = await data('lorebook_write', {'name': '北境设定'});
      final bookId = book['id'] as String;
      final entry = await data('lorebook_entry_write', {
        'lorebookId': bookId,
        'name': '龙族',
        'content': '龙族居住在北方山脉',
      });
      final entryId = entry['entryId'] as String;

      final read = await data('lorebook_entry_read', {
        'lorebookId': bookId,
        'entryId': entryId,
      });
      final entryRevision = read['entryRevision'] as String;
      expect((read['entry'] as Map)['content'], '龙族居住在北方山脉');

      final appended = await data('lorebook_entry_write', {
        'lorebookId': bookId,
        'entryId': entryId,
        'expectedEntryRevision': entryRevision,
        'appendContent': '，冬季向南迁徙。',
      });
      expect(appended['ok'], isTrue);
      expect(appended['entryRevision'], isNot(entryRevision));

      final stale = await data('lorebook_entry_write', {
        'lorebookId': bookId,
        'entryId': entryId,
        'expectedEntryRevision': entryRevision,
        'content': '整段替换',
      });
      expect((stale['error'] as Map)['code'], 'conflict');

      final current = await data('lorebook_entry_read', {
        'lorebookId': bookId,
        'entryId': entryId,
      });
      expect((current['entry'] as Map)['content'], '龙族居住在北方山脉，冬季向南迁徙。');
      expect((current['entry'] as Map)['name'], '龙族');

      final found = await data('lorebook_search', {'query': '迁徙'});
      final results = found['results'] as List;
      expect(results, hasLength(1));
      expect((results.single as Map)['entryId'], entryId);
      expect((results.single as Map)['matches'], isNotEmpty);
    });

    test('未授权的类别既不下发也不能执行', () async {
      final limited = await container
          .read(charactersProvider.notifier)
          .createAssistant(
            '只读聊天',
            toolPermissions: ToolPermissions(
              allTools: false,
              categories: const [ToolCategory.chat],
            ),
          );
      expect(
        await container.read(dataToolsProvider).definitions(limited.id),
        isEmpty,
      );
      final denied = await container
          .read(dataToolsProvider)
          .execute(limited.id, 'character_list', {}, context: context());
      expect((denied['error'] as Map)['code'], 'permission_denied');
    });

    test('修改后写入变更日志', () async {
      await data('character_write', {'kind': 'assistant', 'name': '临时助手'});
      final folder = Directory('${directory.path}/logs/mutations');
      expect(await folder.exists(), isTrue);
      final files = await folder.list().toList();
      expect(files, isNotEmpty);
      final text = await File(files.single.path).readAsString();
      expect(text, contains('character_write'));
      expect(text, contains('"result":"ok"'));
    });
  });

  group('权限迁移', () {
    test('旧版逐工具授权折算为类别，未知类别被忽略', () {
      final legacy = ToolPermissions.fromJson({
        'allTools': false,
        'toolIds': ['workspace_list', 'comfy_text_to_image'],
        'allowedDirectories': ['.'],
        'deniedDirectories': <String>[],
      });
      expect(legacy.permits(ToolCategory.workspace), isTrue);
      expect(legacy.permits(ToolCategory.comfy), isTrue);
      expect(legacy.permits(ToolCategory.data), isFalse);
      expect(legacy.toJson()['categories'], ['workspace', 'comfy']);

      final future = ToolPermissions.fromJson({
        'allTools': false,
        'categories': ['future_category'],
        'allowedDirectories': ['.'],
        'deniedDirectories': <String>[],
      });
      expect(future.categories, isEmpty);
    });

    test('v5 角色文件升级后保留授权类别', () async {
      final store = JsonFileStore(directory);
      await store.write('characters', 'legacy', {
        'id': 'legacy',
        'name': '旧助手',
        'kind': 'assistant',
        'avatarId': null,
        'prompt': '',
        'lorebookIds': <String>[],
        'toolPermissions': {
          'allTools': false,
          'toolIds': ['workspace_read'],
          'allowedDirectories': ['.'],
          'deniedDirectories': <String>[],
        },
      }, schemaVersion: 5);
      final character =
          await CharacterRepository(store).get('legacy') as AssistantCharacter;
      expect(character.toolPermissions.permits(ToolCategory.workspace), isTrue);
      expect(character.toolPermissions.permits(ToolCategory.chat), isFalse);
    });
  });

  group('聊天工具', () {
    Future<DirectConversation> conversation(
      String name,
      String userId,
      List<Message> messages,
    ) async {
      final now = DateTime.now().toUtc();
      final value = DirectConversation(
        id: const Uuid().v4(),
        name: name,
        userCharacterId: userId,
        characterId: assistant.id,
        createdAt: now,
        updatedAt: now,
        messages: messages,
      );
      await container.read(chatProvider(value.id).notifier).create(value);
      return value;
    }

    test('检索只覆盖当前身份，跳过隐藏消息', () async {
      final userId =
          container.read(activeUserCharacterProvider).requireValue.id;
      final other = await container
          .read(charactersProvider.notifier)
          .createRoleplay('另一个我', usage: CharacterUsage.user);
      final mine = await conversation('我的会话', userId, [
        Message(
          id: 'm1',
          sender: UserSender(userId),
          content: '仓库的钥匙藏在钟楼',
          createdAt: DateTime.now().toUtc(),
        ),
        Message(
          id: 'm2',
          sender: CharacterSender(assistant.id),
          content: '隐藏的备注：钥匙是铜的',
          createdAt: DateTime.now().toUtc(),
          hidden: true,
        ),
      ]);
      await conversation('别人的会话', other.id, [
        Message(
          id: 'm3',
          sender: UserSender(other.id),
          content: '仓库的钥匙在这里',
          createdAt: DateTime.now().toUtc(),
        ),
      ]);

      final found = await history('chat_search', {'query': '钥匙'});
      final results = (found['results'] as List).cast<Map<String, dynamic>>();
      expect(results, hasLength(1));
      expect(results.single['conversationId'], mine.id);
      expect(results.single['messageId'], 'm1');
      expect(results.single['snippet'], contains('钥匙'));

      final listed = await history('chat_list', {});
      expect(
        (listed['conversations'] as List).map((item) => (item as Map)['id']),
        [mine.id],
      );

      final read = await history('chat_read', {'conversationId': mine.id});
      final messages = (read['messages'] as List).cast<Map<String, dynamic>>();
      expect(messages.map((item) => item['id']), ['m1']);
      expect(read['total'], 1);
    });
  });
}
