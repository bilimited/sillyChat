import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_example/silly-chat/widgets/conversation_history.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Repository extends ConversationRepository {
  _Repository(super.store, {required super.cacheStore});
  bool failDelete = false;

  @override
  Future<void> delete(String id) async {
    if (failDelete) throw const FileSystemException('无法删除文件');
    await super.delete(id);
  }
}

void main() {
  late Directory root;
  late JsonFileStore store;
  late _Repository repository;
  late ProviderContainer container;
  late File broken;
  final conversation = DirectConversation(
    id: 'future',
    name: '保留的会话',
    characterId: 'role',
    createdAt: DateTime(2026, 10, 21, 9, 12, 34),
    updatedAt: DateTime(2026, 10, 22, 10, 23, 45),
  );
  setUp(() async {
    root = await Directory.systemTemp.createTemp('silly-chat-issues-');
    store = JsonFileStore(Directory('${root.path}/data'));
    repository = _Repository(
      store,
      cacheStore: JsonFileStore(Directory('${root.path}/cache')),
    );
    broken = File('${store.directory.path}/conversations/broken.json');
    container = ProviderContainer(
      overrides: [
        jsonFileStoreProvider.overrideWith((_) async => store),
        conversationRepositoryProvider.overrideWith((_) async => repository),
      ],
      retry: (_, __) => null,
    );
    await store.write(
      'conversations',
      'future',
      conversation.toJson(),
      schemaVersion: 999,
    );
    await broken.writeAsString('{');
    await container.read(conversationsProvider.future);
  });
  tearDown(() async {
    container.dispose();
    await root.delete(recursive: true);
  });
  testWidgets(
    'inspect broken conversations, retry without data loss, and explicitly delete',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Future<void> waitFor(bool Function() ready) async {
        for (var i = 0; i < 100 && !ready(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(ready(), isTrue);
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(body: ConversationHistory(onSelected: (_) {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('2 个会话无法读取，点击查看详情'));
      await waitFor(
        () => find.text('创建时间：2026-10-21 09:12:34').evaluate().isNotEmpty,
      );
      expect(find.text('ID：future'), findsOneWidget);
      expect(find.text('修改时间：2026-10-22 10:23:45'), findsOneWidget);
      expect(find.text('创建时间：无法读取'), findsOneWidget);
      expect(find.textContaining('文件修改时间：'), findsOneWidget);
      expect(await tester.runAsync(broken.readAsString), '{');

      final reload = find.byKey(const ValueKey('reload-issue-future'));
      await tester.ensureVisible(reload);
      await tester.tap(reload);
      await waitFor(
        () => find.textContaining('重新加载失败，原文件已保留').evaluate().isNotEmpty,
      );
      expect(
        container.read(conversationsProvider).requireValue.issues,
        hasLength(2),
      );
      await tester.runAsync(
        () => store.write(
          'conversations',
          'future',
          conversation.toJson(),
          schemaVersion: 9,
        ),
      );
      await tester.ensureVisible(reload);
      await tester.tap(reload);
      await waitFor(
        () =>
            container.read(conversationsProvider).requireValue.issues.length ==
            1,
      );
      expect(
        (await tester.runAsync(
          () => container.read(chatProvider('future').future),
        ))!.name,
        '保留的会话',
      );
      expect(find.text('ID：future'), findsNothing);

      final delete = find.byKey(const ValueKey('delete-issue-broken'));
      repository.failDelete = true;
      await tester.ensureVisible(delete);
      await tester.tap(delete);
      await waitFor(() => find.textContaining('删除失败').evaluate().isNotEmpty);
      expect(await tester.runAsync(broken.readAsString), '{');
      repository.failDelete = false;
      await tester.ensureVisible(delete);
      await tester.tap(delete);
      await waitFor(
        () => container.read(conversationsProvider).requireValue.issues.isEmpty,
      );
      expect(await tester.runAsync(broken.exists), isFalse);
      expect(
        container.read(conversationsProvider).requireValue.items.single.id,
        'future',
      );
      expect(find.text('没有无法读取的会话。'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.textContaining('点击查看详情'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
