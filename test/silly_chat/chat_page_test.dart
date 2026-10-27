import 'dart:async';
import 'dart:convert';
import 'package:flutter_example/silly-chat/repositories/workspace_repository.dart';
import 'package:flutter_example/silly-chat/notifiers/workspace_notifier.dart';
import 'attachment_test_support.dart';
import 'package:crop_your_image/crop_your_image.dart';
import 'package:flutter_example/silly-chat/models/attachment.dart';
import 'package:flutter_example/silly-chat/repositories/attachment_repository.dart';
import 'package:flutter_example/silly-chat/widgets/image_attachment_picker.dart';
import 'package:flutter_example/silly-chat/widgets/image_attachments.dart';
import 'package:flutter_example/silly-chat/pages/character/character_editor_page.dart';
import 'dart:io';
import 'package:flutter_example/silly-chat/models/app_settings.dart';
import 'package:flutter_example/silly-chat/notifiers/settings_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/provider_notifier.dart';
import 'package:flutter_example/silly-chat/storage/credential_store.dart';
import 'settings_test_support.dart';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_example/silly-chat/app.dart';
import 'package:flutter_example/silly-chat/api/api.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/models/lorebook.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/lorebook_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/side_chat_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_connection.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_reply_state.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_group_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/pages/chat/chat_page.dart';
import 'package:flutter_example/silly-chat/pages/chat/chat_context_page.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_example/silly-chat/widgets/chat_composer.dart';
import 'package:flutter_example/silly-chat/widgets/message_bubble.dart';
import 'package:flutter_example/silly-chat/widgets/message_toolbar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api/api_test_support.dart';

class _TestConversationRepository extends ConversationRepository {
  _TestConversationRepository(super.store, {required super.cacheStore});
  bool failSave = false;
  Completer<void>? saving;
  Completer<void>? release;

  @override
  Future<void> save(Conversation entity) async {
    if (failSave) throw const FileSystemException('test save failure');
    if (saving != null && !saving!.isCompleted) saving!.complete();
    if (release != null) await release!.future;
    await super.save(entity);
  }
}

class _IndexStore extends JsonFileStore {
  _IndexStore(super.directory);
  bool failCommit = false;

  @override
  Future<void> write(
    String collection,
    String id,
    Map<String, dynamic> data, {
    int schemaVersion = 1,
  }) async {
    if (failCommit && data['dirty'] == false) {
      throw const FileSystemException('index commit failed');
    }
    await super.write(collection, id, data, schemaVersion: schemaVersion);
  }
}

void main() {
  testWidgets(
    'composer buttons stay centered for single and multiline drafts',
    (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      for (final density in [VisualDensity.standard, VisualDensity.compact]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(visualDensity: density),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 320,
                  child: ChatComposer(
                    controller: controller,
                    onSend: () {},
                    onAddImages: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        for (final text in ['单行', '第一行\n第二行\n第三行']) {
          controller.text = text;
          await tester.pump();
          final input = tester.getCenter(
            find.byKey(const ValueKey('chat-input')),
          );
          final add = tester.getCenter(
            find.byIcon(Icons.add_photo_alternate_outlined),
          );
          final send = tester.getCenter(
            find.byIcon(Icons.arrow_upward_rounded),
          );
          expect(add.dy, closeTo(send.dy, .01));
          expect(add.dy, closeTo(input.dy, .01));
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  late Directory directory;
  late ProviderContainer container;
  late _TestConversationRepository repository;
  late _IndexStore indexStore;
  late ConnectionManager connections;
  late FakeAdapter adapter;
  late TestImagePicker imagePicker;
  final character = RoleplayCharacter(id: 'role', name: '月白', prompt: '温和的旅人');

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-chat-page-');
    imagePicker = TestImagePicker([]);
    final store = JsonFileStore(directory);
    indexStore = _IndexStore(Directory('${directory.path}/cache'));
    repository = _TestConversationRepository(store, cacheStore: indexStore);
    adapter = FakeAdapter(
      (_) => sseBody(
        sse(deepChunk(text: '回复', finish: 'stop')) + 'data: [DONE]\n\n',
      ),
    );
    connections = ConnectionManager(
      dioFactory: (_) => Dio()..httpClientAdapter = adapter,
    );
    await CharacterRepository(store).save(character);
    await CharacterRepository(
      store,
    ).save(AssistantCharacter(id: 'assistant', name: '写作助手'));
    container = ProviderContainer(
      overrides: [
        imageAttachmentPickerProvider.overrideWithValue(imagePicker),
        dataDirectoryProvider.overrideWith((ref) async => directory),
        cacheDirectoryProvider.overrideWith(
          (ref) async => Directory('${directory.path}/cache'),
        ),
        credentialStoreProvider.overrideWithValue(MemoryCredentials()),
        conversationRepositoryProvider.overrideWith((ref) async => repository),
        chatConnectionsProvider.overrideWithValue(connections),
      ],
      retry: (_, __) => null,
    );
    await container.read(charactersProvider.future);
    await container.read(lorebooksProvider.future);
    await container.read(conversationsProvider.future);
    await container.read(settingsProvider.future);
    await container.read(providersProvider.future);
  });

  tearDown(() async {
    await connections.close();
    container.dispose();
    await directory.delete(recursive: true);
  });

  Future<void> waitFor(
    WidgetTester tester,
    bool Function() done, {
    bool settle = true,
  }) async {
    final timeout = Stopwatch()..start();
    while (timeout.elapsed < const Duration(seconds: 10)) {
      await tester.pump(const Duration(milliseconds: 20));
      if (done() &&
          (!settle ||
              find.byKey(const ValueKey('stop-reply')).evaluate().isEmpty)) {
        if (!settle) return;
        // 文件读取与图片解码需要真实异步调度，不能只推进动画的虚拟时钟。
        await tester.pump(const Duration(milliseconds: 100));
        if (done() && !tester.binding.hasScheduledFrame) return;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    fail('聊天操作未完成');
  }

  Future<void> launch(
    WidgetTester tester, {
    String? id,
    String? characterId = 'role',
    String? groupId,
    bool app = false,
  }) async {
    await tester.runAsync(() => container.read(conversationsProvider.future));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child:
            app
                ? const SillyChatApp()
                : MaterialApp(
                  theme: ThemeData.light(),
                  darkTheme: ThemeData.dark(),
                  home: ChatPage(
                    conversationId: id,
                    characterId: characterId,
                    groupId: groupId,
                  ),
                ),
      ),
    );
    if (id != null)
      await waitFor(tester, () => container.read(chatProvider(id)).hasValue);
    await tester.pumpAndSettle();
  }

  Future<DirectConversation> seed(
    WidgetTester tester, {
    String characterId = 'role',
  }) async =>
      (await tester.runAsync(
        () => container
            .read(conversationsProvider.notifier)
            .createDirect(
              characterId == 'role' ? '月白' : '写作助手',
              characterId: characterId,
            ),
      ))!;

  Finder input() => find.byKey(const ValueKey('chat-input'));
  Finder send() => find.byKey(const ValueKey('send-message'));

  Future<void> chooseBook(
    WidgetTester tester,
    String id, {
    PointerDeviceKind kind = PointerDeviceKind.touch,
  }) async {
    await tester.enterText(input(), '#');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('suggest-lorebook-$id')), kind: kind);
    await waitFor(
      tester,
      () => !tester.widget<ChatComposer>(find.byType(ChatComposer)).busy,
    );
  }

  Finder deactivate(String id) => find.descendant(
    of: find.byKey(ValueKey('active-lorebook-$id')),
    matching: find.byTooltip('停用世界书'),
  );

  for (final width in [320.0, 1280.0]) {
    testWidgets(
      'side drawer at width $width creates on demand, switches assistants and preserves hidden tabs',
      (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await launch(tester, app: true);
        await tester.tap(find.byKey(const ValueKey('open-side-panel')));
        await tester.pumpAndSettle();
        expect(find.byType(Drawer), findsOneWidget);
        expect(container.read(sideChatsProvider), isEmpty);
        expect(
          container.read(conversationsProvider).requireValue.items,
          isEmpty,
        );
        expect(find.byKey(const ValueKey('create-side-chat')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(Drawer), findsNothing);
        await tester.tap(find.byKey(const ValueKey('open-side-panel')));
        await tester.pumpAndSettle();
        // 空白主聊天也能按需创建来源与临时会话，创建前不写入任何会话。
        await tester.tap(find.byKey(const ValueKey('create-side-chat')));
        await waitFor(tester, () {
          final side = container.read(sideChatsProvider).values.firstOrNull;
          return side != null &&
              container.read(chatProvider(side)).asData?.value != null;
        });
        final emptySource = container.read(sideChatsProvider).keys.single;
        expect(
          (await tester.runAsync(() => repository.get(emptySource)))!.messages,
          isEmpty,
        );
        await tester.tap(find.byKey(const ValueKey('destroy-side-chat')));
        await waitFor(tester, () => container.read(sideChatsProvider).isEmpty);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(Drawer), findsNothing);
        await tester.enterText(input(), '来源上下文');
        await tester.pump();
        await tester.tap(send());
        await waitFor(
          tester,
          () =>
              container
                  .read(conversationsProvider)
                  .requireValue
                  .items
                  .isNotEmpty &&
              !tester.widget<ChatComposer>(find.byType(ChatComposer)).busy,
        );
        final source =
            container.read(conversationsProvider).requireValue.items.single.id;
        expect(
          (await tester.runAsync(
            () => repository.get(source),
          ))!.targetCharacterId,
          builtInAssistant.id,
        );
        await tester.enterText(input(), '主聊天草稿');
        await tester.tap(find.byKey(const ValueKey('open-side-panel')));
        await tester.pumpAndSettle();
        expect(container.read(sideChatsProvider), isEmpty);
        await tester.tap(find.byKey(const ValueKey('create-side-chat')));
        await waitFor(tester, () {
          final id = container.read(sideChatsProvider)[source];
          return id != null &&
              container.read(chatProvider(id)).asData?.value != null;
        });
        final side = container.read(sideChatsProvider)[source]!;
        final panel = find.byKey(ValueKey('side-chat-$side'));
        expect(
          container.read(chatProvider(side)).requireValue!.targetCharacterId,
          builtInAssistant.id,
        );
        expect(
          find.descendant(of: panel, matching: find.byType(MessageBubble)),
          findsNothing,
        );
        expect(
          find.descendant(of: panel, matching: find.byType(AppBar)),
          findsNothing,
        );
        expect(
          find.descendant(of: panel, matching: find.byTooltip('聊天信息')),
          findsNothing,
        );
        expect(find.text('侧边栏'), findsNothing);
        final closeTab = find.byKey(const ValueKey('destroy-side-chat'));
        expect(
          find.ancestor(of: closeTab, matching: find.byType(Tab)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: closeTab,
            matching: find.byIcon(Icons.close_rounded),
          ),
          findsOneWidget,
        );
        final chooseAssistant = find.byKey(
          const ValueKey('select-side-assistant'),
        );
        expect(tester.getCenter(chooseAssistant).dy, greaterThan(200));
        expect(
          find.descendant(of: panel, matching: find.byTooltip('聊天历史')),
          findsNothing,
        );
        expect(
          find.descendant(
            of: panel,
            matching: find.byKey(const ValueKey('open-side-panel')),
          ),
          findsNothing,
        );
        await tester.tap(find.byKey(const ValueKey('select-side-assistant')));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(SimpleDialogOption, '月白'), findsNothing);
        await tester.tap(find.widgetWithText(SimpleDialogOption, '写作助手'));
        await waitFor(
          tester,
          () =>
              container
                  .read(chatProvider(side))
                  .requireValue!
                  .targetCharacterId ==
              'assistant',
        );
        final sideInput = find.descendant(of: panel, matching: input());
        await tester.enterText(sideInput, '额外问题');
        // 页签切换和收起侧栏都保留临时聊天与未发送草稿。
        await tester.tap(find.text('添加项目'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('create-side-chat')), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('create-side-chat')),
              )
              .onPressed,
          isNull,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(Drawer), findsNothing);
        await tester.tap(find.byKey(const ValueKey('open-side-panel')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('侧边聊天'));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(sideInput).controller!.text, '额外问题');
        if (width < 900) {
          await tester.drag(panel, const Offset(260, 0));
          await tester.pumpAndSettle();
          expect(panel, findsNothing);
          expect(container.read(sideChatsProvider)[source], side);
          await tester.tap(find.byKey(const ValueKey('open-side-panel')));
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(sideInput).controller!.text, '额外问题');
        }
        await tester.tap(find.byKey(const ValueKey('close-side-panel')));
        await tester.pumpAndSettle();
        expect(container.read(sideChatsProvider)[source], side);
        expect(tester.widget<TextField>(input()).controller!.text, '主聊天草稿');
        await tester.tap(find.byKey(const ValueKey('open-side-panel')));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(sideInput).controller!.text, '额外问题');
        await tester.tap(sideInput);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
        expect(container.read(sideChatsProvider)[source], side);
        await tester.tap(find.byKey(const ValueKey('open-side-panel')));
        await tester.pumpAndSettle();
        await tester.pump();
        await tester.tap(find.descendant(of: panel, matching: send()));
        await waitFor(
          tester,
          () =>
              !container.read(chatReplyProvider(side)).running &&
              container
                  .read(chatProvider(side))
                  .requireValue!
                  .visibleMessages
                  .isNotEmpty,
        );
        expect(
          find.byKey(const ValueKey('select-side-assistant')),
          findsNothing,
        );
        expect(
          find.descendant(
            of: panel,
            matching: find.byKey(const ValueKey('retry-reply')),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: panel,
            matching: find.textContaining('<reference_context>'),
          ),
          findsNothing,
        );
        await tester.tap(find.byKey(const ValueKey('destroy-side-chat')));
        await waitFor(
          tester,
          () => !container.read(sideChatsProvider).containsKey(source),
        );
        expect(panel, findsNothing);
        expect(find.byKey(const ValueKey('create-side-chat')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('close-side-panel')));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(input()).controller!.text, '主聊天草稿');
        expect(
          container.read(conversationsProvider).requireValue.items,
          hasLength(1),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'creating a side chat while sending in the main chat shares the pending source',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await launch(tester, app: true);
      repository.saving = Completer<void>();
      final release = repository.release = Completer<void>();
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      await tester.tap(find.byKey(const ValueKey('open-side-panel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('create-side-chat')));
      await waitFor(
        tester,
        () => repository.saving!.isCompleted,
        settle: false,
      );
      await tester.enterText(input(), '并行发送');
      await tester.pump();
      await tester.tap(send());
      await tester.pump();
      release.complete();
      await waitFor(tester, () {
        final catalog = container.read(conversationsProvider).requireValue;
        return catalog.items.singleOrNull?.firstUserMessage == '并行发送' &&
            container.read(sideChatsProvider).isNotEmpty &&
            !tester.widget<ChatComposer>(find.byType(ChatComposer).first).busy;
      });
      final source =
          container.read(conversationsProvider).requireValue.items.single.id;
      expect(container.read(sideChatsProvider).keys.single, source);
      expect(
        (await tester.runAsync(
          () => repository.get(source),
        ))!.visibleMessages.single.content,
        '并行发送',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'chat avatars open the matching character editor and refresh after save',
    (tester) async {
      final user = container.read(activeUserCharacterProvider).requireValue;
      final now = DateTime.now();
      await tester.runAsync(
        () => repository.save(
          DirectConversation(
            id: 'avatar-chat',
            name: '头像跳转',
            characterId: 'role',
            createdAt: now,
            updatedAt: now,
            messages: [
              Message(
                id: 'role-avatar',
                sender: const CharacterSender('role'),
                content: '角色消息',
                createdAt: now,
              ),
              Message(
                id: 'assistant-avatar',
                sender: const CharacterSender('assistant'),
                content: '助手消息',
                createdAt: now,
              ),
              Message(
                id: 'user-avatar',
                sender: UserSender(user.id),
                content: '用户消息',
                createdAt: now,
              ),
              Message(
                id: 'deleted-avatar',
                sender: const CharacterSender('deleted'),
                content: '已删除角色消息',
                createdAt: now,
              ),
            ],
          ),
        ),
      );
      await launch(tester, id: 'avatar-chat');
      for (final entry
          in {
            'role-avatar': character,
            'assistant-avatar': container
                .read(charactersProvider)
                .requireValue
                .items
                .firstWhere((item) => item.id == 'assistant'),
            'user-avatar': user,
          }.entries) {
        final bubble = find.byKey(ValueKey('message-${entry.key}'));
        final avatar = find.descendant(
          of: bubble,
          matching: find.byTooltip('编辑${entry.value.name}'),
        );
        await tester.ensureVisible(avatar);
        await tester.tap(avatar);
        await tester.pumpAndSettle();
        final editor = tester.widget<CharacterEditorPage>(
          find.byType(CharacterEditorPage),
        );
        expect(editor.character!.id, entry.value.id);
        expect(editor.kind, entry.value.kind);
        expect(editor.userRole, entry.value.isUser);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(tester.widget<MessageBubble>(bubble).selected, isFalse);
      }
      final deleted = tester.widget<MessageBubble>(
        find.byKey(const ValueKey('message-deleted-avatar')),
      );
      expect(deleted.presentation!.character, isNull);
      await tester.tap(find.byTooltip('编辑月白').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('character-name')),
        '新的月白',
      );
      await tester.tap(find.byKey(const ValueKey('save-character')));
      await waitFor(
        tester,
        () => find.byType(CharacterEditorPage).evaluate().isEmpty,
      );
      expect(find.byTooltip('编辑新的月白'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'group sends without an API and manually selects a speaker; last user cannot retry',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final group =
          (await tester.runAsync(
            () => container
                .read(chatGroupsProvider.notifier)
                .create(
                  '旅途',
                  memberCharacterIds: ['role', 'assistant'],
                  prompt: '旅行中的群聊',
                ),
          ))!;
      await launch(tester, characterId: null, groupId: group.id);
      final speaker = find.byKey(const ValueKey('choose-group-speaker'));
      expect(
        tester.widget<IconButton>(speaker).style!.shape!.resolve({}),
        isA<CircleBorder>(),
      );
      expect(
        tester.getCenter(speaker).dy,
        closeTo(tester.getCenter(send()).dy, .01),
      );
      expect(
        tester.getCenter(speaker).dx,
        lessThan(tester.getCenter(send()).dx),
      );
      expect(find.widgetWithText(OutlinedButton, '让角色发言'), findsNothing);
      await tester.enterText(input(), '出发');
      await tester.pump();
      await tester.tap(send());
      await waitFor(
        tester,
        () =>
            container
                .read(conversationsProvider)
                .requireValue
                .items
                .isNotEmpty &&
            !tester.widget<ChatComposer>(find.byType(ChatComposer)).busy,
      );
      final id =
          container.read(conversationsProvider).requireValue.items.single.id;
      expect(
        (await tester.runAsync(
          () => repository.get(id),
        ))!.messages.single.content,
        '出发',
      );
      expect(adapter.requests, isEmpty);
      await tester.tap(find.byTooltip('聊天信息'));
      await tester.pumpAndSettle();
      expect(find.textContaining('尚无回复角色'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '检视上下文'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await container
            .read(providersProvider.notifier)
            .setKey('builtin_deepseek', 'test-secret-key');
        await container
            .read(settingsProvider.notifier)
            .setModel(
              ModelPurpose.chat,
              ModelRef(
                providerId: 'builtin_deepseek',
                modelId: 'deepseek-flash',
              ),
            );
      });
      await tester.tap(find.byKey(const ValueKey('choose-group-speaker')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('speak-as-role')));
      await waitFor(
        tester,
        () =>
            container.read(chatProvider(id)).asData?.value?.messages.length ==
            2,
      );
      expect(
        (container.read(chatProvider(id)).requireValue!.messages.last.sender
                as CharacterSender)
            .characterId,
        'role',
      );
      expect(adapter.requests, hasLength(1));
      await tester.enterText(input(), '继续');
      await tester.pump();
      await tester.tap(send());
      await waitFor(
        tester,
        () =>
            container.read(chatProvider(id)).requireValue!.messages.length ==
                3 &&
            !tester.widget<ChatComposer>(find.byType(ChatComposer)).busy,
      );
      final saved = container.read(chatProvider(id)).requireValue!;
      expect(saved.targetCharacterId, 'role');
      expect(adapter.requests, hasLength(1));
      await tester.tap(
        find.byKey(ValueKey('message-${saved.messages.last.id}')),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('重新生成回复'), findsNothing);
      await tester.tap(find.byTooltip('聊天信息'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('检视上下文'));
      await waitFor(
        tester,
        () =>
            find.byType(ChatContextPage).evaluate().isNotEmpty &&
            find.textContaining('旅行中的群聊').evaluate().isNotEmpty,
      );
      expect(adapter.requests, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'group management starts a conversation and sidebar reopens deleted-group history',
    (tester) async {
      final group =
          (await tester.runAsync(
            () => container
                .read(chatGroupsProvider.notifier)
                .create('旅行群', memberCharacterIds: ['role']),
          ))!;
      await launch(tester, app: true);
      await tester.tap(find.byTooltip('打开导航菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open-groups')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('open-group-chat-${group.id}')));
      await waitFor(
        tester,
        () => find.byType(ChatComposer).evaluate().isNotEmpty,
      );
      expect(find.text('旅行群'), findsOneWidget);
      expect(container.read(conversationsProvider).requireValue.items, isEmpty);
      await tester.enterText(input(), '保留的群聊历史');
      await tester.pump();
      await tester.tap(send());
      await waitFor(
        tester,
        () =>
            container
                .read(conversationsProvider)
                .requireValue
                .items
                .isNotEmpty &&
            !tester.widget<ChatComposer>(find.byType(ChatComposer)).busy,
      );
      final id =
          container.read(conversationsProvider).requireValue.items.single.id;
      await tester.tap(find.byTooltip('打开导航菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('toggle-group-${group.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('new-group-${group.id}')));
      await tester.pumpAndSettle();
      expect(find.byType(MessageBubble), findsNothing);
      expect(tester.widget<ChatPage>(find.byType(ChatPage)).groupId, group.id);
      await tester.enterText(input(), '同群的新会话');
      await tester.pump();
      await tester.tap(send());
      await waitFor(
        tester,
        () =>
            container.read(conversationsProvider).requireValue.items.length ==
                2 &&
            !tester.widget<ChatComposer>(find.byType(ChatComposer)).busy,
      );
      final newId =
          container
              .read(conversationsProvider)
              .requireValue
              .items
              .firstWhere((item) => item.id != id)
              .id;
      final created =
          (await tester.runAsync(() => repository.get(newId)))!
              as GroupConversation;
      expect(created.groupId, group.id);
      expect(created.messages.single.content, '同群的新会话');
      await tester.runAsync(
        () => container.read(chatGroupsProvider.notifier).delete(group.id),
      );
      await tester.tap(find.byTooltip('打开导航菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('new-chat')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('打开导航菜单'));
      await tester.pumpAndSettle();
      if (find.byKey(ValueKey('open-conversation-$id')).evaluate().isEmpty) {
        await tester.tap(find.byKey(ValueKey('toggle-group-${group.id}')));
        await tester.pumpAndSettle();
      }
      expect(
        tester
            .widget<IconButton>(find.byKey(ValueKey('new-group-${group.id}')))
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(ValueKey('open-conversation-$id')));
      await waitFor(
        tester,
        () => find.byType(MessageBubble).evaluate().isNotEmpty,
      );
      expect(find.text('保留的群聊历史'), findsOneWidget);
      expect(
        tester.widget<ChatComposer>(find.byType(ChatComposer)).enabled,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'selecting a lorebook immediately creates and persists an empty chat',
    (tester) async {
      final book =
          (await tester.runAsync(
            () => container.read(lorebooksProvider.notifier).create('世界设定'),
          ))!;
      final bookId = book.id;
      await launch(tester);
      expect(find.byKey(const ValueKey('toggle-chat-info')), findsNothing);
      expect(find.byKey(const ValueKey('chat-info-panel')), findsNothing);
      await chooseBook(tester, bookId);
      expect(find.byKey(ValueKey('active-lorebook-$bookId')), findsOneWidget);
      expect(tester.widget<IconButton>(send()).onPressed, isNull);
      final id =
          container.read(conversationsProvider).requireValue.items.single.id;
      final saved = (await tester.runAsync(() => repository.get(id)))!;
      expect(saved.lorebookIds, [bookId]);
      expect(saved.messages, isEmpty);
      expect(adapter.requests, isEmpty);
      expect(tester.widget<TextField>(input()).controller!.text, isEmpty);
      await tester.enterText(input(), '你好');
      await tester.pump();
      await tester.tap(send());
      await waitFor(
        tester,
        () => find.byType(MessageBubble).evaluate().isNotEmpty,
      );
      final sent = (await tester.runAsync(() => repository.get(id)))!;
      expect(sent.lorebookIds, [bookId]);
      expect(sent.messages.single.content, '你好');
      expect(find.byKey(ValueKey('active-lorebook-$bookId')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'activation and deactivation wait for disk; message failure keeps activation',
    (tester) async {
      final conversation = await seed(tester);
      final book =
          (await tester.runAsync(
            () => container.read(lorebooksProvider.notifier).create('设定'),
          ))!;
      final bookId = book.id;
      await launch(tester, id: conversation.id);
      repository.failSave = true;
      await chooseBook(tester, bookId);
      expect(find.text('激活失败，请重试'), findsOneWidget);
      expect(find.byKey(ValueKey('active-lorebook-$bookId')), findsNothing);
      expect(tester.widget<TextField>(input()).controller!.text, '#');
      expect(
        container.read(chatProvider(conversation.id)).requireValue!.lorebookIds,
        isEmpty,
      );
      repository.failSave = false;
      await tester.tap(find.byKey(ValueKey('suggest-lorebook-$bookId')));
      await waitFor(
        tester,
        () =>
            find
                .byKey(ValueKey('active-lorebook-$bookId'))
                .evaluate()
                .isNotEmpty,
      );
      expect(
        (await tester.runAsync(
          () => repository.get(conversation.id),
        ))!.messages,
        isEmpty,
      );
      repository.failSave = true;
      await tester.enterText(input(), '草稿');
      await tester.pump();
      await tester.tap(send());
      await waitFor(
        tester,
        () => find.text('发送失败，输入已保留，请重试').evaluate().isNotEmpty,
      );
      expect(find.byKey(ValueKey('active-lorebook-$bookId')), findsOneWidget);
      expect(
        (await tester.runAsync(
          () => repository.get(conversation.id),
        ))!.lorebookIds,
        [bookId],
      );
      await tester.tap(deactivate(bookId));
      await waitFor(tester, () => find.text('操作失败，请重试').evaluate().isNotEmpty);
      expect(find.byKey(ValueKey('active-lorebook-$bookId')), findsOneWidget);
      repository.failSave = false;
      await tester.tap(deactivate(bookId));
      await waitFor(
        tester,
        () =>
            find.byKey(ValueKey('active-lorebook-$bookId')).evaluate().isEmpty,
      );
      expect(
        (await tester.runAsync(
          () => repository.get(conversation.id),
        ))!.lorebookIds,
        isEmpty,
      );
      await tester.enterText(input(), '#');
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('suggest-lorebook-$bookId')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'inherited capsules merge and completion excludes bindings to any character',
    (tester) async {
      final conversation = await seed(tester);
      await tester.runAsync(() async {
        final books = container.read(lorebooksProvider.notifier);
        for (final id in [
          'global',
          'bound',
          'other',
          'assistant-bound',
          'local',
          'available',
        ]) {
          await books.save(Lorebook(id: id, name: id));
        }
        await container.read(settingsProvider.notifier).setGlobalLorebookIds([
          'global',
        ]);
        await container.read(charactersProvider.notifier).setLorebookIds(
          'role',
          ['bound'],
        );
        await container
            .read(charactersProvider.notifier)
            .createRoleplay('其他角色', lorebookIds: ['other']);
        await container.read(charactersProvider.notifier).setLorebookIds(
          'assistant',
          ['assistant-bound'],
        );
        await container
            .read(chatProvider(conversation.id).notifier)
            .setLorebookIds(['global', 'bound', 'local', 'missing']);
      });
      await launch(tester, id: conversation.id);
      expect(
        find.byKey(const ValueKey('inherited-lorebook-chip')),
        findsOneWidget,
      );
      expect(find.text('+2'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('active-lorebook-global')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('active-lorebook-bound')), findsNothing);
      expect(deactivate('local'), findsOneWidget);
      expect(deactivate('missing'), findsOneWidget);
      await tester.enterText(input(), '#');
      await tester.pumpAndSettle();
      for (final id in [
        'global',
        'bound',
        'other',
        'assistant-bound',
        'local',
      ]) {
        expect(find.byKey(ValueKey('suggest-lorebook-$id')), findsNothing);
      }
      await tester.tap(
        find.byKey(const ValueKey('suggest-lorebook-available')),
        kind: PointerDeviceKind.mouse,
      );
      await waitFor(
        tester,
        () =>
            find
                .byKey(const ValueKey('active-lorebook-available'))
                .evaluate()
                .isNotEmpty,
      );
      await tester.runAsync(
        () =>
            container.read(settingsProvider.notifier).setGlobalLorebookIds([]),
      );
      await tester.pumpAndSettle();
      expect(find.text('+2'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('inherited-lorebook-chip')),
          matching: find.text('bound'),
        ),
        findsOneWidget,
      );
      await tester.runAsync(
        () => container
            .read(charactersProvider.notifier)
            .setLorebookIds('assistant', []),
      );
      await tester.enterText(input(), '#');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('suggest-lorebook-assistant-bound')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'completion filters only at input start and supports keyboard and IME',
    (tester) async {
      await tester.runAsync(() async {
        final books = container.read(lorebooksProvider.notifier);
        await books.save(Lorebook(id: 'a', name: 'Alpha'));
        await books.save(Lorebook(id: 'b', name: 'Beta'));
      });
      await launch(tester);
      await tester.enterText(input(), '正文 #');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('input-autocomplete')), findsNothing);
      await tester.enterText(input(), '#bet');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('suggest-lorebook-a')), findsNothing);
      expect(find.byKey(const ValueKey('suggest-lorebook-b')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('input-autocomplete')), findsNothing);
      await tester.enterText(input(), '#');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await waitFor(
        tester,
        () =>
            find
                .byKey(const ValueKey('active-lorebook-b'))
                .evaluate()
                .isNotEmpty,
      );
      expect(tester.widget<TextField>(input()).controller!.text, isEmpty);
      await tester.enterText(input(), '#');
      final controller = tester.widget<TextField>(input()).controller!;
      controller.value = const TextEditingValue(
        text: '#a',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 1, end: 2),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('input-autocomplete')), findsNothing);
      controller.value = controller.value.copyWith(composing: TextRange.empty);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await waitFor(
        tester,
        () =>
            find
                .byKey(const ValueKey('active-lorebook-a'))
                .evaluate()
                .isNotEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('compact completion and capsules fit above a phone keyboard', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final books = container.read(lorebooksProvider.notifier);
      for (final id in ['a', 'b', 'c', 'global']) {
        await books.save(Lorebook(id: id, name: '较长的世界设定名称 $id'));
      }
      await container.read(settingsProvider.notifier).setGlobalLorebookIds([
        'global',
      ]);
    });
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await launch(tester);
    await chooseBook(tester, 'a');
    await tester.enterText(input(), '#');
    await tester.pumpAndSettle();
    final popup = find.byKey(const ValueKey('input-autocomplete'));
    expect(tester.getTopLeft(popup).dy, greaterThanOrEqualTo(0));
    expect(tester.getSize(popup).height, lessThanOrEqualTo(180));
    expect(tester.getSize(popup).width, lessThanOrEqualTo(320));
    expect(
      tester.getSize(find.byKey(const ValueKey('suggest-lorebook-b'))).height,
      lessThanOrEqualTo(36),
    );
    expect(
      tester.getBottomRight(popup).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.byType(ChatComposer)).dy),
    );
    await tester.tap(find.byKey(const ValueKey('suggest-lorebook-b')));
    await waitFor(
      tester,
      () => !tester.widget<ChatComposer>(find.byType(ChatComposer)).busy,
    );
    expect(find.byKey(const ValueKey('active-lorebook-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('active-lorebook-b')), findsOneWidget);
    expect(tester.getBottomRight(send()).dy, lessThanOrEqualTo(288));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unsupported image model preserves draft without creating a conversation',
    (tester) async {
      imagePicker.images.add((await tester.runAsync(testImage))!);
      await tester.runAsync(() async {
        await container
            .read(providersProvider.notifier)
            .setKey('builtin_deepseek', 'key');
        await container
            .read(settingsProvider.notifier)
            .setModel(
              ModelPurpose.chat,
              ModelRef(
                providerId: 'builtin_deepseek',
                modelId: 'deepseek-v4-pro',
              ),
            );
      });
      await launch(tester);
      await tester.enterText(input(), '请看图片');
      await tester.tap(find.byKey(const ValueKey('add-chat-images')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从相册上传'));
      await tester.pumpAndSettle();
      await tester.tap(send());
      await waitFor(
        tester,
        () => find.textContaining('不支持图像输入').evaluate().isNotEmpty,
      );
      expect(container.read(conversationsProvider).requireValue.items, isEmpty);
      expect(tester.widget<TextField>(input()).controller!.text, '请看图片');
      expect(find.byTooltip('移除图片 1'), findsOneWidget);
      expect(adapter.requests, isEmpty);
    },
  );

  testWidgets(
    'unknown capability cancel keeps pure-image draft; confirmed send persists and clears it',
    (tester) async {
      imagePicker.images.add((await tester.runAsync(testImage))!);
      await tester.runAsync(() async {
        await container
            .read(providersProvider.notifier)
            .setKey('builtin_deepseek', 'key');
        await container
            .read(settingsProvider.notifier)
            .setModel(
              ModelPurpose.chat,
              ModelRef(
                providerId: 'builtin_deepseek',
                modelId: 'unknown-model',
              ),
            );
      });
      await launch(tester);
      await tester.tap(find.byKey(const ValueKey('add-chat-images')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从相册上传'));
      await tester.pumpAndSettle();
      await tester.tap(send());
      await waitFor(
        tester,
        () => find.text('模型图像能力未知').evaluate().isNotEmpty,
        settle: false,
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(container.read(conversationsProvider).requireValue.items, isEmpty);
      expect(find.byTooltip('移除图片 1'), findsOneWidget);
      await tester.tap(send());
      await waitFor(
        tester,
        () => find.text('仍然发送').evaluate().isNotEmpty,
        settle: false,
      );
      await tester.tap(find.text('仍然发送'));
      await waitFor(tester, () => adapter.requests.isNotEmpty, settle: false);
      final id =
          container.read(conversationsProvider).requireValue.items.single.id;
      await waitFor(
        tester,
        () => !container.read(chatReplyProvider(id)).running,
      );
      final saved = await tester.runAsync(() => repository.get(id));
      expect(saved!.messages.first.attachmentIds, [
        imagePicker.images.single.attachment.id,
      ]);
      expect(find.byTooltip('移除图片 1'), findsNothing);
      expect(find.byType(ImageAttachments), findsWidgets);
      expect(tester.widget<IconButton>(send()).onPressed, isNull);
    },
  );

  testWidgets(
    'workspace text expands with its relative path and cancellation keeps the draft',
    (tester) async {
      await tester.runAsync(() async {
        final workspace = await container.read(
          workspaceRepositoryProvider.future,
        );
        await workspace.createDirectory('小说');
        await workspace.saveText('小说/第一章.md', '第一章正文');
      });
      await launch(tester);
      await tester.enterText(input(), '请润色');
      await tester.tap(find.byTooltip('添加附件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从工作空间上传'));
      await waitFor(
        tester,
        () => find.byKey(const ValueKey('小说')).evaluate().isNotEmpty,
      );
      expect(find.byTooltip('新建或上传'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('小说')));
      await waitFor(
        tester,
        () => find.byKey(const ValueKey('小说/第一章.md')).evaluate().isNotEmpty,
      );
      await tester.tap(find.byKey(const ValueKey('小说/第一章.md')));
      await waitFor(
        tester,
        () => tester
            .widget<TextField>(input())
            .controller!
            .text
            .contains('第一章正文'),
      );
      final text = tester.widget<TextField>(input()).controller!.text;
      expect(text, startsWith('请润色'));
      expect(text, contains('小说/第一章.md'));
      expect(
        await tester.runAsync(
          () => Directory('${directory.path}/attachments/messages').exists(),
        ),
        isFalse,
      );
      await tester.tap(find.byTooltip('添加附件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从工作空间上传'));
      await waitFor(
        tester,
        () => container.read(workspaceDirectoryProvider('.')).hasValue,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input()).controller!.text, text);
      expect(container.read(conversationsProvider).requireValue.items, isEmpty);
    },
  );

  testWidgets(
    'generated image reference enters the composer once and never sends automatically',
    (tester) async {
      final conversation = await seed(tester, characterId: 'assistant');
      final image =
          (await tester.runAsync(() async {
            final draft = await testImage();
            await (await container.read(
              attachmentRepositoryProvider.future,
            )).save(draft);
            return draft;
          }))!;
      final message = Message(
        id: 'generated-image',
        sender: const CharacterSender('assistant'),
        createdAt: DateTime.now(),
        parts: [
          MessageToolRoundPart(
            response: ChatMessage(
              role: ChatRole.assistant,
              parts: [
                const ToolCallPart(
                  id: 'generate',
                  name: 'comfy_text_to_image',
                  arguments: '{}',
                ),
              ],
            ),
            executions: [
              ToolExecution(
                callId: 'generate',
                state: ToolExecutionState.succeeded,
                output: jsonEncode({
                  'ok': true,
                  'imageReferences': [image.reference],
                }),
              ),
            ],
          ),
        ],
      );
      await tester.runAsync(
        () => repository.save(
          conversation.copyWith(history: conversation.history.append(message)),
        ),
      );
      await launch(tester, id: conversation.id, characterId: 'assistant');
      await waitFor(
        tester,
        () => find.byTooltip('引用到输入框').evaluate().isNotEmpty,
      );
      await tester.ensureVisible(find.byTooltip('引用到输入框'));
      await tester.tap(find.byTooltip('引用到输入框'));
      await waitFor(
        tester,
        () => find.byTooltip('移除图片 1').evaluate().isNotEmpty,
      );
      final draftStrip = tester
          .widgetList<ImageAttachments>(find.byType(ImageAttachments))
          .singleWhere((strip) => strip.drafts.isNotEmpty);
      expect(draftStrip.drafts.single.reference, image.reference);
      await tester.ensureVisible(find.byTooltip('引用到输入框'));
      await tester.tap(find.byTooltip('引用到输入框'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('移除图片 1'), findsOneWidget);
      expect(find.byTooltip('移除图片 2'), findsNothing);
      expect(adapter.requests, isEmpty);
      expect(
        (await tester.runAsync(
          () => repository.get(conversation.id),
        ))!.messages,
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'workspace image selection sends a pure image without an attachment copy',
    (tester) async {
      await tester.runAsync(() async {
        final workspace = await container.read(
          workspaceRepositoryProvider.future,
        );
        await workspace.upload('封面.png', testPng);
        await container
            .read(providersProvider.notifier)
            .setKey('builtin_deepseek', 'key');
        await container
            .read(settingsProvider.notifier)
            .setModel(
              ModelPurpose.chat,
              ModelRef(
                providerId: 'builtin_deepseek',
                modelId: 'deepseek-flash',
              ),
            );
      });
      await launch(tester);
      await tester.tap(find.byTooltip('添加附件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从工作空间上传'));
      await waitFor(
        tester,
        () => find.byKey(const ValueKey('封面.png')).evaluate().isNotEmpty,
      );
      await tester.tap(find.byKey(const ValueKey('封面.png')));
      await waitFor(
        tester,
        () => find.byTooltip('移除图片 1').evaluate().isNotEmpty,
      );
      expect(tester.widget<TextField>(input()).controller!.text, isEmpty);
      await tester.tap(send());
      await waitFor(tester, () => adapter.requests.isNotEmpty);
      final id =
          container.read(conversationsProvider).requireValue.items.single.id;
      await waitFor(
        tester,
        () => !container.read(chatReplyProvider(id)).running,
      );
      final saved = await tester.runAsync(() => repository.get(id));
      expect(saved!.messages.first.attachmentIds, [
        ImageReference.workspace('封面.png'),
      ]);
      expect(find.byTooltip('移除图片 1'), findsNothing);
      expect(
        await tester.runAsync(
          () => Directory('${directory.path}/attachments/messages').exists(),
        ),
        isFalse,
      );
      expect(find.byType(ImageAttachments), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'avatar selection crops, saves and removes an avatar without deleting the old image',
    (tester) async {
      imagePicker.images.add(
        (await tester.runAsync(() => testImage(AttachmentPurpose.avatars)))!,
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Builder(
              builder:
                  (context) => Scaffold(
                    body: TextButton(
                      onPressed:
                          () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder:
                                  (_) => CharacterEditorPage(
                                    kind: CharacterKind.roleplay,
                                    character: container
                                        .read(charactersProvider)
                                        .requireValue
                                        .items
                                        .firstWhere((c) => c.id == 'role'),
                                  ),
                            ),
                          ),
                      child: const Text('编辑头像'),
                    ),
                  ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('编辑头像'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pick-avatar')));
      await waitFor(tester, () => find.byType(Crop).evaluate().isNotEmpty);
      await waitFor(
        tester,
        () =>
            tester
                .widget<TextButton>(find.widgetWithText(TextButton, '完成'))
                .onPressed !=
            null,
      );
      await tester.tap(find.text('完成'));
      await waitFor(
        tester,
        () => find.byType(Crop).evaluate().isEmpty,
        settle: false,
      );
      await waitFor(tester, () => find.text('移除头像').evaluate().isNotEmpty);
      expect(
        container
            .read(charactersProvider)
            .requireValue
            .items
            .firstWhere((c) => c.id == 'role')
            .avatarId,
        isNull,
      );
      await tester.tap(find.byKey(const ValueKey('save-character')));
      await waitFor(
        tester,
        () => find.byType(CharacterEditorPage).evaluate().isEmpty,
      );
      final saved = container
          .read(charactersProvider)
          .requireValue
          .items
          .firstWhere((c) => c.id == 'role');
      expect(saved.avatarId, isNotNull);
      final file =
          (await tester.runAsync(
            () async => (await container.read(
              attachmentRepositoryProvider.future,
            )).file(AttachmentPurpose.avatars, saved.avatarId!),
          ))!;
      expect(await tester.runAsync(file.exists), isTrue);
      await tester.tap(find.text('编辑头像'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移除头像'));
      await tester.tap(find.byKey(const ValueKey('save-character')));
      await waitFor(
        tester,
        () => find.byType(CharacterEditorPage).evaluate().isEmpty,
      );
      expect(
        container
            .read(charactersProvider)
            .requireValue
            .items
            .firstWhere((c) => c.id == 'role')
            .avatarId,
        isNull,
      );
      expect(await tester.runAsync(file.exists), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'saved settings drive automatic reply, retry, regeneration and stop through the UI',
    (tester) async {
      final conversation = await seed(tester);
      final source = StreamController<Uint8List>();
      addTearDown(source.close);
      adapter = FakeAdapter(
        (_) => switch (adapter.requests.length) {
          1 => jsonBody({
            'error': {'message': '服务暂不可用'},
          }, status: 503),
          3 => liveBody(source),
          _ => sseBody(
            sse(deepChunk(text: '完成的回复', finish: 'stop')) + 'data: [DONE]\n\n',
          ),
        },
      );
      await launch(tester, id: conversation.id);
      await tester.runAsync(() async {
        await container
            .read(providersProvider.notifier)
            .setKey('builtin_deepseek', 'test-secret-key');
        await container
            .read(settingsProvider.notifier)
            .setModel(
              ModelPurpose.chat,
              ModelRef(
                providerId: 'builtin_deepseek',
                modelId: 'deepseek-flash',
              ),
            );
      });
      await tester.pumpAndSettle();
      await tester.enterText(input(), '只发送一次的问题');
      await tester.pump();
      await tester.tap(send());
      await waitFor(
        tester,
        () => container.read(chatReplyProvider(conversation.id)).error != null,
      );
      expect(tester.widget<TextField>(input()).controller!.text, isEmpty);
      expect(find.byType(MessageBubble), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('retry-reply')));
      await waitFor(tester, () => find.text('完成的回复').evaluate().isNotEmpty);
      expect(find.byType(MessageBubble), findsNWidgets(2));
      final reply =
          container.read(chatProvider(conversation.id)).value!.messages.last;
      await tester.tap(find.byKey(ValueKey('message-content-${reply.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('重新生成回复').hitTestable());
      await waitFor(tester, () => adapter.requests.length == 3, settle: false);
      source.add(wire(sse(deepChunk(text: '停止前的部分回复'))));
      await waitFor(
        tester,
        () => find.text('停止前的部分回复').evaluate().isNotEmpty,
        settle: false,
      );
      expect(tester.widget<IconButton>(send()).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('stop-reply')));
      await waitFor(
        tester,
        () => !container.read(chatReplyProvider(conversation.id)).running,
      );
      expect(find.text('未完成的回复'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('retry-reply')));
      await waitFor(tester, () => find.text('完成的回复').evaluate().isNotEmpty);
      final saved =
          (await tester.runAsync(() => repository.get(conversation.id)))!;
      expect(saved.messages, hasLength(2));
      expect(saved.history.nodes, hasLength(4));
      expect(saved.messages.last.state, MessageState.complete);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'chat info opens the complete context without sending or changing the draft',
    (tester) async {
      final conversation = await seed(tester);
      await tester.runAsync(() async {
        final chat = container.read(chatProvider(conversation.id).notifier);
        await chat.send('已保存的问题');
        final books = container.read(lorebooksProvider.notifier);
        final book = await books.create('背景');
        await books.createEntry(book.id, '条目', content: '注入的背景');
        await container
            .read(chatProvider(conversation.id).notifier)
            .activateLorebook(book.id);
      });
      await launch(tester, id: conversation.id);
      expect(find.byTooltip('打开设置'), findsNothing);
      expect(find.byTooltip('编辑当前角色'), findsNothing);
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.view_sidebar_outlined),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(input(), '未发送的草稿');
      await tester.tap(find.byTooltip('聊天信息'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('暂无上下文用量'), findsOneWidget);
      await tester.tap(find.text('检视上下文'));
      await waitFor(
        tester,
        () => find.text('1 · system').evaluate().isNotEmpty,
      );
      expect(find.byType(ChatContextPage), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('注入的背景'), findsOneWidget);
      expect(find.textContaining('温和的旅人'), findsOneWidget);
      expect(find.text('已保存的问题'), findsOneWidget);
      expect(find.text('未发送的草稿'), findsNothing);
      expect(adapter.requests, isEmpty);
      expect(
        (await tester.runAsync(
          () => repository.get(conversation.id),
        ))!.messages,
        hasLength(1),
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input()).controller!.text, '未发送的草稿');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('chat info follows the branch and handles unknown windows', (
    tester,
  ) async {
    final conversation = await seed(tester);
    final history = conversation.history
        .append(
          Message(
            id: 'known',
            sender: CharacterSender(character.id),
            content: '回复',
            createdAt: DateTime.now(),
            contextUsage: MessageContextUsage(
              inputTokens: 250,
              contextWindow: 1000,
            ),
          ),
        )
        .append(
          Message(
            id: 'unknown-window',
            parentId: 'known',
            sender: CharacterSender(character.id),
            content: '新回复',
            createdAt: DateTime.now(),
            contextUsage: MessageContextUsage(inputTokens: 500),
          ),
        );
    await tester.runAsync(
      () => repository.save(conversation.copyWith(history: history)),
    );
    await launch(tester, id: conversation.id);
    await tester.tap(find.byTooltip('聊天信息'));
    await tester.pumpAndSettle();
    expect(find.text('上下文使用：500 Token'), findsOneWidget);
    expect(find.textContaining('模型窗口未知'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    final chat = container.read(chatProvider(conversation.id).notifier);
    var moved = false;
    unawaited(chat.moveTo('known').then((_) => moved = true));
    await waitFor(tester, () => moved);
    expect(find.text('上下文使用：250 / 1000 Token'), findsOneWidget);
    expect(find.text('使用程度：25.0%'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      .25,
    );
    moved = false;
    unawaited(chat.moveTo(null).then((_) => moved = true));
    await waitFor(tester, () => moved);
    expect(find.text('暂无上下文用量'), findsOneWidget);
    expect(adapter.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'context inspection supports an unsaved chat and retrying failures',
    (tester) async {
      await launch(tester);
      final characters = await tester.runAsync(
        () => container.read(characterRepositoryProvider.future),
      );
      await tester.runAsync(() => characters!.delete(character.id));
      await tester.tap(find.byTooltip('聊天信息'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('检视上下文'));
      await waitFor(
        tester,
        () => find.textContaining('上下文构建失败').evaluate().isNotEmpty,
      );
      await tester.runAsync(() => characters!.save(character));
      await tester.tap(find.text('重试'));
      await waitFor(
        tester,
        () => find.text('1 · system').evaluate().isNotEmpty,
      );
      expect(find.textContaining('温和的旅人'), findsOneWidget);
      expect((await tester.runAsync(repository.listSummaries))!.items, isEmpty);
      expect(adapter.requests, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'standalone chat lazily creates one conversation and sends multiline content',
    (tester) async {
      await launch(tester);
      expect(find.byTooltip('打开导航菜单'), findsNothing);
      expect(tester.widget<IconButton>(send()).onPressed, isNull);
      expect((await tester.runAsync(repository.listSummaries))!.items, isEmpty);
      await tester.enterText(input(), '第一行\n第二行');
      await tester.pump();
      await tester.tap(send());
      await waitFor(
        tester,
        () => find.byType(MessageBubble).evaluate().isNotEmpty,
      );
      expect(find.text('第一行\n第二行'), findsOneWidget);
      expect(tester.widget<TextField>(input()).controller!.text, isEmpty);
      final summaries = (await tester.runAsync(repository.listSummaries))!;
      expect(summaries.items, hasLength(1));
      expect(summaries.items.single.messageCount, 1);
      final saved =
          (await tester.runAsync(
            () => repository.get(summaries.items.single.id),
          ))!;
      expect(saved.messages.single.sender, isA<UserSender>());
      expect(saved.messages.single.content, '第一行\n第二行');
      await tester.enterText(input(), '第二条');
      await tester.pump();
      await tester.tap(send());
      await waitFor(
        tester,
        () => find.byType(MessageBubble).evaluate().length == 2,
      );
      expect(
        (await tester.runAsync(
          repository.listSummaries,
        ))!.items.single.messageCount,
        2,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'committed send clears draft and offers index repair without resending',
    (tester) async {
      final conversation = await seed(tester);
      await launch(tester, id: conversation.id);
      indexStore.failCommit = true;
      await tester.enterText(input(), '已保存的消息');
      await tester.pump();
      await tester.tap(send());
      await waitFor(
        tester,
        () =>
            tester.widget<TextField>(input()).controller!.text.isEmpty &&
            find.byType(MessageBubble).evaluate().isNotEmpty,
      );
      expect(find.text('摘要索引异常，会话正文不受影响。'), findsOneWidget);
      expect(find.text('发送失败，输入已保留，请重试'), findsNothing);
      indexStore.failCommit = false;
      await tester.tap(find.text('修复摘要'));
      await waitFor(
        tester,
        () => find.text('摘要索引异常，会话正文不受影响。').evaluate().isEmpty,
      );
      expect(find.text('摘要索引异常，会话正文不受影响。'), findsNothing);
      final saved =
          (await tester.runAsync(() => repository.get(conversation.id)))!;
      expect(saved.messages.single.content, '已保存的消息');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed send keeps draft and retries without duplicating the conversation',
    (tester) async {
      final conversation = await seed(tester);
      await launch(tester, id: conversation.id);
      repository.failSave = true;
      await tester.enterText(input(), '不能丢失的草稿');
      await tester.pump();
      await tester.tap(send());
      await waitFor(
        tester,
        () => find.text('发送失败，输入已保留，请重试').evaluate().isNotEmpty,
      );
      expect(tester.widget<TextField>(input()).controller!.text, '不能丢失的草稿');
      expect(find.byType(MessageBubble), findsNothing);
      repository.failSave = false;
      await tester.tap(send());
      await waitFor(
        tester,
        () => find.byType(MessageBubble).evaluate().isNotEmpty,
      );
      expect(
        (await tester.runAsync(
          repository.listSummaries,
        ))!.items.single.messageCount,
        1,
      );
      expect(find.text('发送失败，输入已保留，请重试'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'toolbar actions follow the latest user boundary and update after rewind',
    (tester) async {
      final conversation = await seed(tester);
      await launch(tester, id: conversation.id);
      final messages = await tester.runAsync(() async {
        final chat = container.read(chatProvider(conversation.id).notifier);
        final first = (await chat.send('第一问')).message;
        final reply = await chat.addCharacterMessage('role', '第一答');
        final latestUser = (await chat.send('第二问')).message;
        final latestReply = await chat.addCharacterMessage('role', '第二答');
        return [first, reply, latestUser, latestReply];
      });
      await tester.pumpAndSettle();
      Future<void> expectActions(
        Message message, {
        bool rewind = false,
        bool edit = false,
        bool retry = false,
      }) async {
        final body = find.byKey(ValueKey('message-content-${message.id}'));
        await tester.ensureVisible(body);
        await tester.tap(body);
        await tester.pumpAndSettle();
        expect(
          find.byTooltip('回溯到这里').hitTestable(),
          rewind ? findsOneWidget : findsNothing,
        );
        expect(
          find.byTooltip('编辑消息').hitTestable(),
          edit ? findsOneWidget : findsNothing,
        );
        expect(
          find.byTooltip('重新生成回复').hitTestable(),
          retry ? findsOneWidget : findsNothing,
        );
      }

      await expectActions(messages![0], rewind: true);
      await expectActions(messages[1], rewind: true);
      await expectActions(messages[2], edit: true);
      await expectActions(messages[3], retry: true);
      await expectActions(messages[1], rewind: true);
      await tester.tap(find.byTooltip('回溯到这里').hitTestable());
      await waitFor(
        tester,
        () => !tester.widget<ChatComposer>(find.byType(ChatComposer)).busy,
      );
      expect(
        container.read(chatProvider(conversation.id)).requireValue!.messages,
        hasLength(2),
      );
      await expectActions(messages[0], edit: true);
      await expectActions(messages[1], retry: true);
      Message? sent;
      unawaited(
        container.read(chatProvider(conversation.id).notifier).send('第三问').then(
          (result) {
            sent = result.message;
          },
        ),
      );
      await waitFor(tester, () => sent != null);
      await expectActions(sent!, edit: true);
      await expectActions(messages[1], rewind: true);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'floating toolbar copies, edits into branches and navigates without deleting',
    (tester) async {
      final conversation = await seed(tester);
      final message =
          (await tester.runAsync(
            () => container
                .read(chatProvider(conversation.id).notifier)
                .send('原始消息'),
          ))!.message;
      await launch(tester, id: conversation.id);
      expect(find.byType(MessageToolbar).hitTestable(), findsNothing);
      await tester.tap(find.byKey(ValueKey('message-content-${message.id}')));
      await tester.pumpAndSettle();
      expect(find.byType(MessageToolbar).hitTestable(), findsOneWidget);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData')
            copied = (call.arguments as Map)['text'] as String;
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.tap(find.byTooltip('复制消息').hitTestable());
      await tester.pump();
      expect(copied, '原始消息');
      await tester.tap(find.byTooltip('编辑消息').hitTestable());
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('edit-message-input')),
        '修改后的消息',
      );
      repository.failSave = true;
      await tester.tap(find.byKey(const ValueKey('save-message-edit')));
      await waitFor(
        tester,
        () => find.text('保存失败，修改已保留，请重试').evaluate().isNotEmpty,
      );
      expect(find.text('修改后的消息'), findsOneWidget);
      repository.failSave = false;
      await tester.tap(find.byKey(const ValueKey('save-message-edit')));
      await waitFor(
        tester,
        () =>
            find.byKey(const ValueKey('edit-message-input')).evaluate().isEmpty,
      );
      await waitFor(
        tester,
        () => !container.read(chatReplyProvider(conversation.id)).running,
      );
      expect(find.byTooltip('删除消息'), findsNothing);
      await tester.tap(find.byTooltip('聊天历史'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('history-node-${message.id}')));
      await tester.pumpAndSettle();
      // 预览不能提前改变会话指针，需显式确认回溯。
      expect(
        find.byKey(const ValueKey('history-preview-content')),
        findsOneWidget,
      );
      expect(
        container
            .read(chatProvider(conversation.id))
            .asData!
            .value!
            .history
            .cursorNodeId,
        isNot(message.id),
      );
      repository.failSave = true;
      await tester.tap(find.byKey(const ValueKey('history-rewind')));
      await waitFor(
        tester,
        () => find.text('回溯失败，仍保留原位置，请重试').evaluate().isNotEmpty,
      );
      expect(
        container
            .read(chatProvider(conversation.id))
            .asData!
            .value!
            .history
            .cursorNodeId,
        isNot(message.id),
      );
      repository.failSave = false;
      await tester.tap(find.byKey(const ValueKey('history-rewind')));
      await waitFor(tester, () => find.text('聊天历史').evaluate().isEmpty);
      expect(find.text('原始消息'), findsOneWidget);
      final saved =
          (await tester.runAsync(() => repository.get(conversation.id)))!;
      expect(saved.messages.single.id, message.id);
      expect(saved.history.nodes, hasLength(2));
      await tester.tap(find.byKey(ValueKey('message-content-${message.id}')));
      await tester.pumpAndSettle();
      expect(find.byTooltip('回溯到这里').hitTestable(), findsNothing);
      expect(find.byTooltip('编辑消息').hitTestable(), findsOneWidget);
      expect(find.byTooltip('重新生成回复').hitTestable(), findsNothing);
      await tester.tap(find.byTooltip('聊天历史'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('history-start')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('history-rewind')));
      await waitFor(
        tester,
        () => find.byType(MessageBubble).evaluate().isEmpty,
      );
      expect(
        (await tester.runAsync(
          () => repository.get(conversation.id),
        ))!.history.nodes,
        hasLength(2),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'navigation outside chat reopens persisted history and isolates new drafts',
    (tester) async {
      final conversation = await seed(tester);
      await tester.runAsync(
        () => container
            .read(chatProvider(conversation.id).notifier)
            .send('已保存的历史消息'),
      );
      await launch(tester, app: true);
      await tester.tap(find.byTooltip('打开导航菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('toggle-roleplay-role')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(ValueKey('open-conversation-${conversation.id}')),
      );
      await tester.tap(
        find.byKey(ValueKey('open-conversation-${conversation.id}')),
      );
      await waitFor(
        tester,
        () => find.byType(MessageBubble).evaluate().isNotEmpty,
      );
      expect(find.text('已保存的历史消息'), findsOneWidget);
      await tester.enterText(input(), '旧会话草稿');
      await tester.tap(find.byTooltip('打开导航菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('new-chat')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input()).controller!.text, isEmpty);
      expect(find.byType(MessageBubble), findsNothing);
      expect(
        (await tester.runAsync(repository.listSummaries))!.items.single.id,
        conversation.id,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'phone keyboard and desktop dark layout support bubbles, document replies and toolbar',
    (tester) async {
      final conversation = await seed(tester, characterId: 'assistant');
      await tester.runAsync(() async {
        final chat = container.read(chatProvider(conversation.id).notifier);
        await chat.send('请整理这段文字');
        final reply = await container
            .read(chatProvider(conversation.id).notifier)
            .addCharacterMessage('assistant', '这是一段较长的助手回复。\n' * 8);
        await chat.moveTo(reply.parentId);
        await chat.addCharacterMessage('assistant', '第二条路径的助手回复');
      });
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await launch(tester, id: conversation.id);
      await tester.tap(find.text('第二条路径的助手回复'));
      await tester.pumpAndSettle();
      expect(find.byType(MessageToolbar).hitTestable(), findsOneWidget);
      await tester.tap(input());
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      expect(find.byTooltip('复制消息').hitTestable(), findsOneWidget);
      expect(
        tester.getBottomRight(find.byType(MessageToolbar).hitTestable()).dy,
        lessThan(tester.getTopLeft(find.byType(ChatComposer)).dy),
      );
      await tester.enterText(input(), '键盘弹出时输入\n第二行');
      expect(tester.getBottomRight(send()).dy, lessThanOrEqualTo(288));
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      tester.view.physicalSize = const Size(1200, 850);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byType(ChatComposer))).brightness,
        Brightness.dark,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pending save is not duplicated and finishes after the chat is removed',
    (tester) async {
      final conversation = await seed(tester);
      await launch(tester, id: conversation.id);
      repository.saving = Completer<void>();
      repository.release = Completer<void>();
      await tester.enterText(input(), '离开后也要保存');
      await tester.pump();
      await tester.tap(send());
      await tester.pump();
      await waitFor(
        tester,
        () => repository.saving!.isCompleted,
        settle: false,
      );
      expect(tester.widget<IconButton>(send()).onPressed, isNull);
      // 离开聊天页面时应用的 ProviderScope 仍存在，保持真实的帧/释放调度。
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SizedBox.shrink()),
        ),
      );
      repository.release!.complete();
      await waitFor(
        tester,
        () => !container.exists(chatProvider(conversation.id)),
      );
      final saved =
          (await tester.runAsync(() => repository.get(conversation.id)))!;
      expect(saved.messages.single.content, '离开后也要保存');
      expect(tester.takeException(), isNull);
    },
  );
}
