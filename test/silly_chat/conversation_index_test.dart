import 'dart:io';

import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _time = DateTime.utc(2026, 10, 22);

DirectConversation _conversation(String id, {String name = '聊天'}) =>
    DirectConversation(
      id: id,
      name: name,
      characterId: 'assistant',
      createdAt: _time,
      updatedAt: _time,
      messages: [
        Message(
          id: '$id-message',
          sender: const UserSender(),
          createdAt: _time,
          content: '😀' * 200,
        ),
      ],
    );

class _CountingRepository extends ConversationRepository {
  _CountingRepository(super.store, {required super.cacheStore});
  final reads = <String>[];

  @override
  Future<Conversation?> get(String id) {
    reads.add(id);
    return super.get(id);
  }
}

class _FailingCache extends JsonFileStore {
  _FailingCache(super.directory);
  bool failCommit = false;
  bool failAllWrites = false;

  @override
  Future<void> write(
    String collection,
    String id,
    Map<String, dynamic> data, {
    int schemaVersion = 1,
  }) async {
    if (failAllWrites || (failCommit && data['dirty'] == false)) {
      throw const FileSystemException('test index commit failure');
    }
    await super.write(collection, id, data, schemaVersion: schemaVersion);
  }
}

void main() {
  late Directory root;
  late JsonFileStore store;
  late _FailingCache cache;

  _CountingRepository repository() =>
      _CountingRepository(store, cacheStore: cache);

  setUp(() async {
    root = await Directory.systemTemp.createTemp('silly-chat-index-');
    store = JsonFileStore(Directory('${root.path}/data'));
    cache = _FailingCache(Directory('${root.path}/cache'));
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'warm list reads only index and metadata; mutations do not reload history',
    () async {
      // 模拟已有新版文件，首次读取自动建立派生索引。
      await store.write(
        'conversations',
        'a',
        _conversation('a').toJson(),
        schemaVersion: 8,
      );
      final first = repository();
      final original = await first.listSummaries();
      expect(first.reads, ['a']);
      final summary = original.items.single;
      expect(summary.lastMessage, '😀' * 160);
      expect(
        ConversationSummary.fromJson(summary.toJson()).toJson(),
        summary.toJson(),
      );

      final restarted = repository();
      expect(
        (await restarted.listSummaries()).items.single.toJson(),
        summary.toJson(),
      );
      expect(restarted.reads, isEmpty);
      expect((await restarted.get('a'))!.messages.single.content, '😀' * 200);
      restarted.reads.clear();
      await restarted.save(_conversation('a', name: '新标题'));
      expect((await restarted.listSummaries()).items.single.name, '新标题');
      expect(restarted.reads, isEmpty);
      final index = (await cache.read('indexes', 'conversations'))!;
      expect(index['schemaVersion'], 1);
      expect(index['dirty'], false);
      expect((index['items'] as List).single.containsKey('messages'), false);
    },
  );

  test(
    'an index from before tree-only support cannot expose obsolete chats as valid',
    () async {
      final conversation = _conversation('old');
      await store.write(
        'conversations',
        'old',
        conversation.toJson(),
        schemaVersion: 5,
      );
      final source = File('${store.directory.path}/conversations/old.json');
      final original = await source.readAsString();
      await cache.write('indexes', 'conversations', {
        'dirty': false,
        'fingerprints': {
          'old': await store.fingerprint('conversations', 'old'),
        },
        'items': [ConversationSummary.fromConversation(conversation).toJson()],
        'issues': <dynamic>[],
      });
      final restarted = repository();
      final result = await restarted.listSummaries();
      expect(result.items, isEmpty);
      expect(result.issues.single.id, 'old');
      expect(result.indexError, isNull);
      expect(restarted.reads, ['old']);
      expect(await source.readAsString(), original);
    },
  );

  test(
    'concurrent sessions, rebuild and deletion preserve every changed entry',
    () async {
      final repo = repository();
      await repo.listSummaries();
      await Future.wait([
        for (final id in ['a', 'b', 'c']) repo.save(_conversation(id)),
        repo.listSummaries(rebuild: true),
      ]);
      await Future.wait([
        repo.save(_conversation('b', name: '修改 B')),
        repo.delete('a'),
        repo.save(_conversation('d')),
      ]);
      final restarted = repository();
      final result = await restarted.listSummaries();
      expect(result.items.map((item) => item.id), ['b', 'c', 'd']);
      expect(result.items.first.name, '修改 B');
      expect(restarted.reads, isEmpty);
    },
  );

  test(
    'restart detects added, deleted and externally changed source files',
    () async {
      final repo = repository();
      await repo.save(_conversation('a'));
      await repo.save(_conversation('b'));
      await store.delete('conversations', 'a');
      await store.write(
        'conversations',
        'b',
        _conversation('b', name: '外部修改的长标题').toJson(),
        schemaVersion: 8,
      );
      await store.write(
        'conversations',
        'c',
        _conversation('c').toJson(),
        schemaVersion: 8,
      );
      final restarted = repository();
      final result = await restarted.listSummaries();
      expect(result.items.map((item) => item.id), ['b', 'c']);
      expect(result.items.first.name, '外部修改的长标题');
      expect(restarted.reads, ['b', 'c']);
    },
  );

  test(
    'missing, interrupted, corrupt and unknown-version indexes rebuild without changing sources',
    () async {
      await repository().save(_conversation('a'));
      final source = File('${store.directory.path}/conversations/a.json');
      final original = await source.readAsString();
      final index = (await cache.read('indexes', 'conversations'))!;
      for (final scenario in ['missing', 'dirty', 'corrupt', 'future']) {
        if (scenario == 'missing') {
          await cache.delete('indexes', 'conversations');
        } else if (scenario == 'dirty') {
          await cache.write('indexes', 'conversations', {
            ...index,
            'dirty': true,
          });
        } else if (scenario == 'corrupt') {
          await File(
            '${cache.directory.path}/indexes/conversations.json',
          ).writeAsString('{');
        } else {
          await cache.write(
            'indexes',
            'conversations',
            index,
            schemaVersion: 99,
          );
        }
        final repo = repository();
        final result = await repo.listSummaries();
        expect(result.items.single.id, 'a', reason: scenario);
        expect(repo.reads, ['a'], reason: scenario);
        if (scenario == 'corrupt' || scenario == 'future') {
          expect(result.indexError, isNotNull);
          expect((await repo.listSummaries(rebuild: true)).indexError, isNull);
        }
        expect(await source.readAsString(), original);
      }
    },
  );

  test(
    'broken source is isolated, retained and reported from the warm index',
    () async {
      await repository().save(_conversation('good'));
      final broken = File('${store.directory.path}/conversations/broken.json');
      await broken.writeAsString('{');
      final result = await repository().listSummaries();
      expect(result.items.single.id, 'good');
      expect(result.issues.single.id, 'broken');
      final restarted = repository();
      expect((await restarted.listSummaries()).issues.single.id, 'broken');
      expect(restarted.reads, isEmpty);
      expect(await broken.readAsString(), '{');
      await broken.writeAsString('still broken');
      expect(
        (await restarted.listSummaries(rebuild: true)).issues.single.id,
        'broken',
      );
    },
  );

  test(
    'index failure after source commit is explicit and a restart repairs dirty snapshot',
    () async {
      final repo = repository();
      await repo.save(_conversation('a'));
      cache.failCommit = true;
      await expectLater(
        repo.save(_conversation('a', name: '已保存')),
        throwsA(isA<ConversationIndexException>()),
      );
      expect((await repo.get('a'))!.name, '已保存');
      final result = await repo.listSummaries();
      expect(result.items.single.name, '已保存');
      expect(result.indexError, isNotNull);
      expect((await cache.read('indexes', 'conversations'))!['dirty'], true);
      cache.failCommit = false;
      final restarted = repository();
      expect((await restarted.listSummaries()).items.single.name, '已保存');
      expect(restarted.reads, ['a']);
      expect((await restarted.listSummaries()).indexError, isNull);
    },
  );

  test(
    'unwritable cache invalidates old index and still reports committed source',
    () async {
      final repo = repository();
      await repo.save(_conversation('a'));
      cache.failAllWrites = true;
      await expectLater(
        repo.save(_conversation('a', name: '缓存不可写')),
        throwsA(isA<ConversationIndexException>()),
      );
      expect(await cache.read('indexes', 'conversations'), isNull);
      expect((await repo.get('a'))!.name, '缓存不可写');
      cache.failAllWrites = false;
      expect((await repository().listSummaries()).items.single.name, '缓存不可写');
    },
  );

  test(
    'notifier publishes saved messages and warning without a send failure or duplicate',
    () async {
      final repo = repository();
      await CharacterRepository(
        store,
      ).save(AssistantCharacter(id: 'assistant', name: '助手'));
      final container = ProviderContainer(
        overrides: [
          conversationRepositoryProvider.overrideWith((ref) async => repo),
          jsonFileStoreProvider.overrideWith((ref) async => store),
        ],
        retry: (_, __) => null,
      );
      addTearDown(container.dispose);
      final catalog = container.read(conversationsProvider.notifier);
      final created = await catalog.createDirect(
        '聊天',
        characterId: 'assistant',
      );
      final sub = container.listen(chatProvider(created.id), (_, __) {});
      addTearDown(sub.close);
      cache.failCommit = true;
      await container.read(chatProvider(created.id).notifier).send('只发一次');
      expect(
        (await container.read(
          chatProvider(created.id).future,
        ))!.messages.single.content,
        '只发一次',
      );
      final summary = await container.read(conversationsProvider.future);
      expect(summary.items.single.messageCount, 1);
      expect(summary.indexError, isNotNull);
      cache.failCommit = false;
      await catalog.reload();
      expect(
        (await container.read(conversationsProvider.future)).indexError,
        isNull,
      );
      expect((await repo.get(created.id))!.messages, hasLength(1));
      cache.failCommit = true;
      await catalog.delete(created.id);
      expect(await repo.get(created.id), isNull);
      final deleted = await container.read(conversationsProvider.future);
      expect(deleted.items, isEmpty);
      expect(deleted.indexError, isNotNull);
      cache.failCommit = false;
      await catalog.reload();
      expect(
        (await container.read(conversationsProvider.future)).indexError,
        isNull,
      );
    },
  );
}
