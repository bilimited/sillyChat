import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/models/message_history.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/pages/chat/chat_history_page.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_example/silly-chat/widgets/character_avatar.dart';
import 'package:flutter_example/silly-chat/widgets/history_graph_tile.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'fullscreen graph previews branches without moving the cursor and fits narrow layouts',
    (tester) async {
      final fixture =
          (await tester.runAsync(() async {
            final directory = await Directory.systemTemp.createTemp(
              'history-page-',
            );
            final store = JsonFileStore(directory);
            final repository = ConversationRepository(
              store,
              cacheStore: JsonFileStore(Directory('${directory.path}/cache')),
            );
            final time = DateTime.utc(2026);
            Message node(
              String id,
              String? parent,
              MessageSender sender,
              String content,
            ) => Message(
              id: id,
              parentId: parent,
              sender: sender,
              content: content,
              createdAt: time,
            );
            final nodes = [
              node('question', null, const UserSender(), '我们要去哪里旅行？'),
              node(
                'answer',
                'question',
                const CharacterSender('role'),
                '可以去海边。\n沿着海岸慢慢走，\n等一场日落。\n也可以去山中。\n那里很安静。\n这里是预览截断之后的内容。',
              ),
              node('followup', 'answer', const UserSender(), '那就去看日落吧。'),
              node(
                'reply',
                'followup',
                const CharacterSender('role'),
                '好，我们下午出发。',
              ),
              for (var i = 0; i < 7; i++)
                node(
                  'alternative-$i',
                  'question',
                  CharacterSender(i == 6 ? 'deleted' : 'role'),
                  '另一条旅行建议 $i',
                ),
            ];
            await repository.save(
              DirectConversation(
                id: 'chat',
                name: '旅行',
                characterId: 'role',
                createdAt: time,
                updatedAt: time,
                history: MessageHistory(nodes: nodes, cursorNodeId: 'reply'),
              ),
            );
            await CharacterRepository(
              store,
            ).save(RoleplayCharacter(id: 'role', name: '月白'));
            final container = ProviderContainer(
              overrides: [
                dataDirectoryProvider.overrideWith((ref) async => directory),
                cacheDirectoryProvider.overrideWith(
                  (ref) async => Directory('${directory.path}/cache'),
                ),
                conversationRepositoryProvider.overrideWith(
                  (ref) async => repository,
                ),
              ],
              retry: (_, __) => null,
            );
            container.listen(chatProvider('chat'), (_, __) {});
            await container.read(chatProvider('chat').future);
            await container.read(charactersProvider.future);
            return (directory: directory, container: container, nodes: nodes);
          }))!;
      final directory = fixture.directory;
      final container = fixture.container;
      final nodes = fixture.nodes;
      addTearDown(() async {
        container.dispose();
        await directory.delete(recursive: true);
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 760);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() => container.read(chatProvider('chat').future));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData.light(),
            home: const ChatHistoryPage(conversationId: 'chat'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // 默认选中当前位置；图形显示在普通页面，而非弹窗。
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byKey(const ValueKey('history-graph')), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('history-rewind')))
            .onPressed,
        isNull,
      );
      final target = find.byKey(const ValueKey('history-node-answer'));
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
      final preview = tester.widget<Text>(
        find.byKey(const ValueKey('history-preview-content')),
      );
      expect(preview.data, nodes[1].content);
      expect(preview.maxLines, 5);
      expect(
        container
            .read(chatProvider('chat'))
            .asData!
            .value!
            .history
            .cursorNodeId,
        'reply',
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('history-rewind')))
            .onPressed,
        isNotNull,
      );
      expect(find.byType(CharacterAvatar), findsWidgets);
      // 角色颜色在不同节点间一致，与用户颜色不同。
      final tiles =
          tester
              .widgetList<HistoryGraphTile>(find.byType(HistoryGraphTile))
              .toList();
      final colors = tiles.first.colorsByNode;
      expect(colors['answer'], colors['reply']);
      expect(colors['answer'], isNot(colors['question']));
      expect(tester.takeException(), isNull);

      // 多分支可横向浏览，缺失的角色仍能选择、预览，且不改变当前位置。
      await tester.drag(
        find.byKey(const ValueKey('history-graph')),
        const Offset(0, -700),
      );
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const ValueKey('history-graph')),
        const Offset(-500, 0),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('history-node-alternative-6')),
      );
      await tester.pumpAndSettle();
      expect(find.text('#2 · 角色已删除'), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('history-preview-content')))
            .data,
        '另一条旅行建议 6',
      );
      expect(
        container
            .read(chatProvider('chat'))
            .asData!
            .value!
            .history
            .cursorNodeId,
        'reply',
      );

      // 横屏和深色主题：底部预览可滚动，保留确认按钮，不溢出。
      tester.view.physicalSize = const Size(760, 320);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: const ChatHistoryPage(conversationId: 'chat'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('history-rewind')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
