import 'dart:convert';
import 'dart:io';

import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message_history.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_test/flutter_test.dart';

final _time = DateTime.utc(2026, 10, 23);
Message _node(String id, String? parent) => Message(
  id: id,
  parentId: parent,
  sender: const UserSender(),
  content: id,
  createdAt: _time,
);

void main() {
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
          nodes: [_node('a', null), _node('b', 'a'), _node('c', 'a')],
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
      expect(saved['schemaVersion'], 6);
      expect(saved['cursorNodeId'], 'c');
      expect(saved.containsKey('messages'), isFalse);
      expect(saved.containsKey('branches'), isFalse);
      for (final node in (saved['nodes'] as Map).values) {
        expect((node as Map).containsKey('versions'), isFalse);
        expect(node.containsKey('activeVersionId'), isFalse);
      }
      final restored = (await repository.get('chat'))!;
      expect(restored.toJson(), conversation.toJson());
      expect(restored.messages.map((m) => m.id), ['a', 'c']);
      expect(restored.history.moveTo('b').messages.map((m) => m.id), [
        'a',
        'b',
      ]);
    },
  );
}
