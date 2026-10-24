import 'dart:convert';
import 'dart:io';

import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message_history.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_test/flutter_test.dart';

final _time = DateTime.utc(2026, 10, 23);
Message _node(String id, String? parent, {MessageContextUsage? usage}) =>
    Message(
      id: id,
      parentId: parent,
      sender: const UserSender(),
      content: id,
      createdAt: _time,
      contextUsage: usage,
    );

void main() {
  test(
    'context usage follows only the selected path and preserves unknowns',
    () {
      final first = MessageContextUsage(inputTokens: 100, contextWindow: 1000);
      final second = MessageContextUsage(inputTokens: 200);
      final history = MessageHistory(
        nodes: [
          _node('root', null),
          _node('a', 'root', usage: first),
          _node('b', 'root', usage: second),
          _node('manual', 'a'),
        ],
        cursorNodeId: 'manual',
      );
      expect(history.contextUsage, same(first));
      expect(history.contextUsage!.fraction, .1);
      expect(history.moveTo('b').contextUsage, same(second));
      expect(second.fraction, isNull);
      expect(history.moveTo('root').contextUsage, isNull);
      expect(history.moveTo(null).contextUsage, isNull);
      expect(
        MessageContextUsage(inputTokens: 0, contextWindow: 100).fraction,
        0,
      );
      expect(() => MessageContextUsage(inputTokens: -1), throwsFormatException);
      expect(
        () => MessageContextUsage(inputTokens: 1, contextWindow: 0),
        throwsFormatException,
      );
    },
  );

  test(
    'v6 messages remain unknown and upgrade only on an explicit save',
    () async {
      final root = await Directory.systemTemp.createTemp('silly-chat-context-');
      addTearDown(() => root.delete(recursive: true));
      final store = JsonFileStore(root);
      final repository = ConversationRepository(
        store,
        cacheStore: JsonFileStore(Directory('${root.path}/cache')),
      );
      final conversation = DirectConversation(
        id: 'chat',
        name: '聊天',
        characterId: 'role',
        createdAt: _time,
        updatedAt: _time,
        messages: [_node('old', null)],
      );
      await store.write('conversations', 'chat', {
        ...conversation.toJson(),
        'nodes': {
          'old': {
            ...conversation.messages.single.toJson(),
            'content': 'old',
            'attachmentIds': [],
          }..remove('parts'),
        },
      }, schemaVersion: 6);
      final file = File('${root.path}/conversations/chat.json');
      final original = await file.readAsString();
      final loaded = (await repository.get('chat'))!;
      expect(loaded.history.contextUsage, isNull);
      expect(loaded.messages.single.contextUsage, isNull);
      expect(await file.readAsString(), original);
      await repository.save(loaded);
      expect(jsonDecode(await file.readAsString())['schemaVersion'], 10);
    },
  );

  test('moving anywhere preserves the tree; continuing shares ancestors', () {
    final tree = MessageHistory(
      nodes: [
        _node('a', null),
        _node('b', 'a'),
        _node('c', 'b'),
        _node('d', 'a'),
      ],
      cursorNodeId: 'c',
    );
    final back = tree.moveTo('a');
    expect(back.messages.map((m) => m.id), ['a']);
    expect(back.nodes, tree.nodes);
    final fork = back.append(_node('e', 'a'));
    expect(fork.messages.map((m) => m.id), ['a', 'e']);
    expect(fork.nodes, hasLength(5));
    expect(identical(fork.messages.first, tree.messages.first), isTrue);
    expect(fork.moveTo('c').messages.map((m) => m.id), ['a', 'b', 'c']);
    expect(fork.moveTo('d').messages.map((m) => m.id), ['a', 'd']);
    expect(fork.moveTo(null).messages, isEmpty);
    expect(fork.locations.map((row) => '${row.message.id}:${row.depth}'), [
      'a:0',
      'b:1',
      'c:2',
      'd:1',
      'e:1',
    ]);
    expect(() => fork.nodes.clear(), throwsUnsupportedError);
    expect(() => fork.messages.clear(), throwsUnsupportedError);
  });

  test('invalid off-path ancestry and duplicate nodes are rejected', () {
    expect(
      () => MessageHistory(
        nodes: [_node('a', null), _node('b', 'c'), _node('c', 'b')],
        cursorNodeId: 'a',
      ),
      throwsFormatException,
    );
    expect(
      () => MessageHistory(
        nodes: [_node('a', null), _node('b', 'missing')],
        cursorNodeId: 'a',
      ),
      throwsFormatException,
    );
    expect(
      () => MessageHistory(nodes: [_node('a', null), _node('a', null)]),
      throwsFormatException,
    );
  });

  test(
    'only the tree format is supported; obsolete files are not converted',
    () async {
      final root = await Directory.systemTemp.createTemp('silly-chat-tree-');
      addTearDown(() => root.delete(recursive: true));
      final store = JsonFileStore(root);
      final repository = ConversationRepository(
        store,
        cacheStore: JsonFileStore(Directory('${root.path}/cache')),
      );
      for (final version in [1, 2, 3, 4, 5, 99]) {
        final id = 'old-$version';
        await store.write('conversations', id, {
          'id': id,
        }, schemaVersion: version);
        final file = File('${root.path}/conversations/$id.json');
        final original = await file.readAsString();
        await expectLater(repository.get(id), throwsFormatException);
        expect(await file.readAsString(), original);
      }
      final catalog = await repository.listSummaries(rebuild: true);
      expect(catalog.items, isEmpty);
      expect(catalog.issues, hasLength(6));
    },
  );

  test(
    'persisted tree retains alternative paths without a version mechanism',
    () async {
      final root = await Directory.systemTemp.createTemp('silly-chat-tree-');
      addTearDown(() => root.delete(recursive: true));
      final repository = ConversationRepository(
        JsonFileStore(root),
        cacheStore: JsonFileStore(Directory('${root.path}/cache')),
      );
      final conversation = DirectConversation(
        id: 'chat',
        name: '聊天',
        characterId: 'role',
        createdAt: _time,
        updatedAt: _time,
        history: MessageHistory(
          nodes: [
            _node('a', null),
            _node(
              'b',
              'a',
              usage: MessageContextUsage(inputTokens: 10, contextWindow: 100),
            ),
            _node('c', 'a', usage: MessageContextUsage(inputTokens: 20)),
          ],
          cursorNodeId: 'c',
        ),
      );
      await repository.save(conversation);
      final saved =
          jsonDecode(
                await File(
                  '${root.path}/conversations/chat.json',
                ).readAsString(),
              )
              as Map;
      expect(saved['schemaVersion'], 10);
      expect(saved['cursorNodeId'], 'c');
      expect(saved.containsKey('messages'), isFalse);
      expect(saved.containsKey('branches'), isFalse);
      for (final node in (saved['nodes'] as Map).values) {
        expect((node as Map).containsKey('versions'), isFalse);
        expect(node.containsKey('activeVersionId'), isFalse);
      }
      final restored = (await repository.get('chat'))!;
      expect(restored.toJson(), conversation.toJson());
      expect(restored.history.contextUsage!.inputTokens, 20);
      expect(restored.history.moveTo('b').contextUsage!.fraction, .1);
      expect(restored.messages.map((m) => m.id), ['a', 'c']);
      expect(restored.history.moveTo('b').messages.map((m) => m.id), [
        'a',
        'b',
      ]);
    },
  );
}
