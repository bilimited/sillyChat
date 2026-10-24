import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/entity_repository.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/widgets/app_sidebar.dart';
import 'package:flutter_example/silly-chat/widgets/character_avatar.dart';
import 'package:flutter_example/silly-chat/widgets/conversation_history.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _time = DateTime.utc(2026, 10, 22);

Message _message(String id, MessageSender sender, String content) =>
    Message(id: id, sender: sender, createdAt: _time, content: content);

ConversationSummary _summary(String id, String characterId, {String? title}) =>
    ConversationSummary.fromConversation(
      DirectConversation(
        id: id,
        name: '未命名会话',
        characterId: characterId,
        createdAt: _time,
        updatedAt: _time,
        messages: [
          _message('opening', CharacterSender(characterId), '开场白'),
          if (title != null) _message('user', const UserSender(), title),
          _message('reply', CharacterSender(characterId), '最新回复'),
        ],
      ),
    );

class _Characters extends CharacterNotifier {
  _Characters(this.items);
  final List<Character> items;
  @override
  Future<EntityCollection<Character>> build() async => EntityCollection(items);
}

class _Conversations extends ConversationNotifier {
  _Conversations(this.items);
  final List<ConversationSummary> items;
  @override
  Future<ConversationCatalog> build() async => ConversationCatalog(items);
}

void main() {
  Future<void> launch(
    WidgetTester tester, {
    required List<Character> characters,
    required List<ConversationSummary> conversations,
    ValueChanged<String>? onSelected,
    String? selectedId,
  }) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          charactersProvider.overrideWith(() => _Characters(characters)),
          conversationsProvider.overrideWith(
            () => _Conversations(conversations),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            body: AppSidebar(
              onNewChat: () {},
              onOpenCharacters: () {},
              history: ConversationHistory(
                selectedId: selectedId,
                onSelected: onSelected ?? (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder tile(String id) => find.byKey(ValueKey('open-conversation-$id'));

  Future<void> showAssistantItem(
    WidgetTester tester,
    Finder target, {
    double delta = 100,
  }) async {
    await tester.scrollUntilVisible(
      target,
      delta,
      scrollable: find.descendant(
        of: find.byKey(const PageStorageKey('assistant-history')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('role groups open exclusively and keep header navigation', (
    tester,
  ) async {
    String? selected;
    await launch(
      tester,
      characters: [
        RoleplayCharacter(id: 'r1', name: '同名角色'),
        RoleplayCharacter(id: 'r2', name: '同名角色'),
      ],
      // 摘要状态的顺序契约为更新时间倒序。
      conversations: [
        _summary('latest', 'r1'),
        _summary('other', 'r2'),
        _summary('older', 'r1'),
      ],
      selectedId: 'latest',
      onSelected: (id) => selected = id,
    );
    tester.view.physicalSize = const Size(320, 1000);
    await tester.pumpAndSettle();
    expect(find.text('最近会话'), findsNothing);
    expect(tile('latest'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('toggle-roleplay-r1')));
    await tester.pumpAndSettle();
    expect(tile('latest'), findsOneWidget);
    expect(tile('other'), findsNothing);
    expect(tile('older'), findsOneWidget);
    final header = find.byKey(const ValueKey('roleplay-group-r1'));
    final headerTitle = tester.widget<ListTile>(header).title!;
    final itemTitle = tester.widget<ListTile>(tile('latest')).title!;
    expect(
      tester.getTopLeft(find.byWidget(itemTitle)).dx,
      tester.getTopLeft(find.byWidget(headerTitle)).dx,
    );
    await tester.tap(find.byWidget(headerTitle));
    expect(selected, 'latest');
    selected = null;
    await tester.tap(find.byKey(const ValueKey('toggle-roleplay-r1')));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(tile('latest'), findsNothing);
    expect(tile('older'), findsNothing);
    expect(tile('other'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('toggle-roleplay-r1')));
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(tile('latest')).selected, isTrue);
    await tester.tap(tile('latest'));
    expect(selected, 'latest');
    await tester.tap(find.byKey(const ValueKey('toggle-roleplay-r2')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
    expect(tile('latest'), findsNothing);
    expect(tile('other'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'assistant groups limit to five, expand independently and keep titles',
    (tester) async {
      String? selected;
      await launch(
        tester,
        characters: [
          AssistantCharacter(id: 'a', name: '同名助手'),
          AssistantCharacter(id: 'b', name: '同名助手'),
        ],
        conversations: [
          for (var i = 0; i < 7; i++)
            _summary('a$i', 'a', title: '  问题 $i\n第二行  '),
          for (var i = 0; i < 6; i++) _summary('b$i', 'b'),
        ],
        selectedId: 'a6',
        onSelected: (id) => selected = id,
      );
      await tester.tap(find.widgetWithText(Tab, '助手'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('toggle-assistant-a')));
      await tester.pumpAndSettle();
      expect(find.text('问题 0 第二行'), findsOneWidget);
      final first = tester.widget<ListTile>(tile('a0'));
      expect(first.leading, isNull);
      expect(first.subtitle, isNull);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('assistant-group-a')),
          matching: find.byType(CharacterAvatar),
        ),
        findsOneWidget,
      );
      expect(tile('a5'), findsNothing);
      expect(tile('b5'), findsNothing);
      final expand = find.byKey(const ValueKey('expand-assistant-a'));
      await showAssistantItem(tester, expand);
      expect(
        find.descendant(of: expand, matching: find.text('展开显示')),
        findsOneWidget,
      );
      await tester.tap(expand);
      await tester.pumpAndSettle();
      await showAssistantItem(tester, tile('a6'));
      expect(tester.widget<ListTile>(tile('a6')).selected, isTrue);
      await tester.tap(tile('a6'));
      expect(selected, 'a6');
      await tester.drag(find.byType(TabBarView), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(find.text('还没有角色会话'), findsOneWidget);
      await tester.drag(find.byType(TabBarView), const Offset(-300, 0));
      await tester.pumpAndSettle();
      await showAssistantItem(tester, expand);
      expect(
        find.descendant(of: expand, matching: find.text('收起')),
        findsOneWidget,
      );
      await tester.tap(expand);
      await tester.pumpAndSettle();
      expect(tile('a5'), findsNothing);
      await showAssistantItem(
        tester,
        find.byKey(const ValueKey('toggle-assistant-b')),
      );
      await tester.tap(find.byKey(const ValueKey('toggle-assistant-b')));
      await tester.pumpAndSettle();
      expect(tile('a0'), findsNothing);
      await showAssistantItem(tester, tile('b0'));
      expect(
        (tester.widget<ListTile>(tile('b0')).title! as Text).data,
        '未命名会话',
      );
      expect(tile('b5'), findsNothing);
      await showAssistantItem(
        tester,
        find.byKey(const ValueKey('assistant-group-b')),
        delta: -100,
      );
      expect(find.byKey(const ValueKey('assistant-group-b')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test('first user title follows the current path and stays bounded', () {
    final user = _message('user', const UserSender(), '旧标题');
    final conversation = DirectConversation(
      id: 'c',
      name: '会话',
      characterId: 'a',
      createdAt: _time,
      updatedAt: _time,
      messages: [
        _message('opening', const CharacterSender('a'), '开场白'),
        user.copyWith(content: '😀' * 200),
        _message('later', const UserSender(), '后续消息'),
      ],
    );
    expect(
      ConversationSummary.fromConversation(conversation).firstUserMessage,
      '😀' * 160,
    );
    expect(
      ConversationSummary.fromConversation(
        conversation.copyWith(history: conversation.history.moveTo(null)),
      ).firstUserMessage,
      isNull,
    );
  });
}
