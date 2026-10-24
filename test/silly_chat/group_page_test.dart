import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/chat_group.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_group_notifier.dart';
import 'package:flutter_example/silly-chat/pages/group/group_list_page.dart';
import 'package:flutter_example/silly-chat/repositories/entity_repository.dart';
import 'package:flutter_example/silly-chat/widgets/character_avatar.dart';
import 'package:flutter_example/silly-chat/widgets/app_sidebar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Characters extends CharacterNotifier {
  @override
  Future<EntityCollection<Character>> build() async => EntityCollection([
    RoleplayCharacter(id: 'role', name: '普通角色'),
    AssistantCharacter(id: 'assistant', name: '测试助手'),
    RoleplayCharacter(id: 'user', name: '用户身份', usage: CharacterUsage.user),
  ]);
}

class _Groups extends ChatGroupNotifier {
  @override
  Future<EntityCollection<ChatGroup>> build() async => EntityCollection([]);
}

class _PopulatedGroups extends ChatGroupNotifier {
  @override
  Future<EntityCollection<ChatGroup>> build() async => EntityCollection([
    ChatGroup(
      id: 'small',
      name: '小群',
      memberCharacterIds: ['role', 'assistant'],
    ),
    ChatGroup(
      id: 'large',
      name: '大群',
      memberCharacterIds: [
        'role',
        'assistant',
        'missing',
        'four',
        'five',
        'six',
      ],
    ),
    ChatGroup(id: 'empty', name: '空群'),
  ]);
}

void main() {
  testWidgets(
    'new group renders typed members and supports adding and removing',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            charactersProvider.overrideWith(_Characters.new),
            chatGroupsProvider.overrideWith(_Groups.new),
          ],
          child: const MaterialApp(home: GroupListPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('新建群聊'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('普通角色'), findsOneWidget);
      expect(find.text('测试助手'), findsOneWidget);
      expect(find.text('用户身份'), findsNothing);
      expect(find.text('角色'), findsOneWidget);
      expect(find.text('助手'), findsOneWidget);
      expect(find.byType(CharacterAvatar), findsNWidgets(2));
      await tester.ensureVisible(find.byTooltip('添加成员').first);
      await tester.tap(find.byTooltip('添加成员').first);
      await tester.pumpAndSettle();
      expect(find.text('群成员（1）'), findsOneWidget);
      expect(find.byTooltip('移除成员'), findsOneWidget);
      expect(find.byType(CharacterAvatar), findsNWidgets(2));
      await tester.tap(find.byTooltip('移除成员'));
      await tester.pumpAndSettle();
      expect(find.text('群成员（0）'), findsOneWidget);
      expect(find.byTooltip('添加成员'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('group list shows member avatars and counts hidden members', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          charactersProvider.overrideWith(_Characters.new),
          chatGroupsProvider.overrideWith(_PopulatedGroups.new),
        ],
        child: const MaterialApp(home: GroupListPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CharacterAvatar), findsNWidgets(5));
    final smallAvatars =
        find
            .byType(CharacterAvatar)
            .evaluate()
            .take(2)
            .map((element) => tester.getRect(find.byWidget(element.widget)))
            .toList();
    expect(smallAvatars[0].top, smallAvatars[1].top);
    expect(smallAvatars[1].left, greaterThan(smallAvatars[0].left));
    expect(smallAvatars[1].left, lessThan(smallAvatars[0].right));
    expect(find.text('...+3'), findsOneWidget);
    expect(find.byTooltip('成员已删除或无法读取'), findsOneWidget);
    expect(find.byIcon(Icons.groups_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('drawer group entry has a navigation arrow', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppSidebar(
            onNewChat: () {},
            onOpenCharacters: () {},
            onOpenGroups: () {},
          ),
        ),
      ),
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('open-groups')),
        matching: find.byIcon(Icons.chevron_right_rounded),
      ),
      findsOneWidget,
    );
  });
}
