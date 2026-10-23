import 'dart:async';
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
import 'package:flutter_example/silly-chat/notifiers/chat_connection.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_reply_state.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/pages/chat/chat_page.dart';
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
        if (settle) await tester.pumpAndSettle();
        return;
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
                  home: ChatPage(conversationId: id, characterId: characterId),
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

  testWidgets('lorebook tags stay local until the first message is sent', (
    tester,
  ) async {
    final book =
        (await tester.runAsync(
          () => container.read(lorebooksProvider.notifier).create('世界设定'),
        ))!;
    await launch(tester);
    await tester.enterText(input(), '#');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('suggest-lorebook-${book.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('pending-lorebook-${book.id}')), findsOneWidget);
    expect(tester.widget<IconButton>(send()).onPressed, isNull);
    expect(container.read(conversationsProvider).requireValue.items, isEmpty);
    await tester.tap(find.byKey(const ValueKey('toggle-chat-info')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('active-lorebook-${book.id}')), findsNothing);
    await tester.enterText(input(), '你好');
    await tester.pump();
    await tester.tap(send());
    await waitFor(
      tester,
      () => find.byType(MessageBubble).evaluate().isNotEmpty,
    );
    expect(find.byKey(ValueKey('pending-lorebook-${book.id}')), findsNothing);
    expect(find.byKey(ValueKey('active-lorebook-${book.id}')), findsOneWidget);
    final id =
        container.read(conversationsProvider).requireValue.items.single.id;
    final saved = (await tester.runAsync(() => repository.get(id)))!;
    expect(saved.lorebookIds, [book.id]);
    expect(saved.messages.single.content, '你好');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'failed send retains tags and chat-only deactivation waits for disk',
    (tester) async {
      final conversation = await seed(tester);
      final book =
          (await tester.runAsync(
            () => container.read(lorebooksProvider.notifier).create('设定'),
          ))!;
      await launch(tester, id: conversation.id);
      await tester.enterText(input(), '#');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('suggest-lorebook-${book.id}')));
      await tester.pumpAndSettle();
      await tester.enterText(input(), '草稿');
      await tester.pump();
      repository.failSave = true;
      await tester.tap(send());
      await waitFor(
        tester,
        () => find.text('发送失败，输入已保留，请重试').evaluate().isNotEmpty,
      );
      expect(
        find.byKey(ValueKey('pending-lorebook-${book.id}')),
        findsOneWidget,
      );
      expect(
        container.read(chatProvider(conversation.id)).requireValue!.lorebookIds,
        isEmpty,
      );
      repository.failSave = false;
      await tester.tap(send());
      await waitFor(
        tester,
        () => find.byType(MessageBubble).evaluate().isNotEmpty,
      );
      await tester.tap(find.byKey(const ValueKey('toggle-chat-info')));
      await tester.pumpAndSettle();
      repository.failSave = true;
      await tester.tap(find.byKey(ValueKey('deactivate-lorebook-${book.id}')));
      await waitFor(tester, () => find.text('操作失败，请重试').evaluate().isNotEmpty);
      expect(
        find.byKey(ValueKey('active-lorebook-${book.id}')),
        findsOneWidget,
      );
      repository.failSave = false;
      await tester.tap(find.byKey(ValueKey('deactivate-lorebook-${book.id}')));
      await waitFor(
        tester,
        () =>
            find
                .byKey(ValueKey('active-lorebook-${book.id}'))
                .evaluate()
                .isEmpty,
      );
      expect(
        (await tester.runAsync(
          () => repository.get(conversation.id),
        ))!.lorebookIds,
        isEmpty,
      );
      await tester.enterText(input(), '#');
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('suggest-lorebook-${book.id}')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('inherited books cannot be deactivated or selected again', (
    tester,
  ) async {
    final conversation = await seed(tester);
    await tester.runAsync(() async {
      final books = container.read(lorebooksProvider.notifier);
      for (final id in ['global', 'bound', 'local', 'available']) {
        await books.save(Lorebook(id: id, name: id));
      }
      await container.read(settingsProvider.notifier).setGlobalLorebookIds([
        'global',
      ]);
      await container.read(charactersProvider.notifier).setLorebookIds('role', [
        'bound',
      ]);
      await container
          .read(chatProvider(conversation.id).notifier)
          .setLorebookIds(['global', 'bound', 'local', 'missing']);
    });
    await launch(tester, id: conversation.id);
    await tester.tap(find.byKey(const ValueKey('toggle-chat-info')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('deactivate-lorebook-global')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('deactivate-lorebook-bound')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('deactivate-lorebook-local')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('deactivate-lorebook-missing')),
      findsOneWidget,
    );
    expect(find.textContaining('已删除或不存在'), findsOneWidget);
    await tester.enterText(input(), '#');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('suggest-lorebook-global')), findsNothing);
    expect(find.byKey(const ValueKey('suggest-lorebook-bound')), findsNothing);
    expect(find.byKey(const ValueKey('suggest-lorebook-local')), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('suggest-lorebook-available')),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    await tester.enterText(input(), '#');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('suggest-lorebook-available')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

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
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pending-lorebook-b')), findsOneWidget);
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
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pending-lorebook-a')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'info panel and completion fit above a phone keyboard with tags',
    (tester) async {
      await tester.runAsync(() async {
        final books = container.read(lorebooksProvider.notifier);
        for (final id in ['a', 'b', 'c']) {
          await books.save(Lorebook(id: id, name: '较长的世界设定名称 $id'));
        }
      });
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await launch(tester);
      await tester.tap(find.byKey(const ValueKey('toggle-chat-info')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'expanded without tags');
      await tester.enterText(input(), '#');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('suggest-lorebook-a')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'one tag');
      await tester.enterText(input(), '#');
      await tester.pumpAndSettle();
      final popup = find.byKey(const ValueKey('input-autocomplete'));
      expect(tester.getTopLeft(popup).dy, greaterThanOrEqualTo(0));
      expect(
        tester.getBottomRight(popup).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.byType(ChatComposer)).dy),
      );
      expect(tester.getBottomRight(send()).dy, lessThanOrEqualTo(288));
      await tester.tap(find.byKey(const ValueKey('suggest-lorebook-b')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pending-lorebook-a')), findsOneWidget);
      expect(find.byKey(const ValueKey('pending-lorebook-b')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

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
      expect(saved!.messages.first.activeVersion.attachmentIds, [
        imagePicker.images.single.attachment.id,
      ]);
      expect(find.byTooltip('移除图片 1'), findsNothing);
      expect(find.byType(ImageAttachments), findsWidgets);
      expect(tester.widget<IconButton>(send()).onPressed, isNull);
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
      expect(find.text('未完成的回复'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('retry-reply')));
      await waitFor(tester, () => find.text('完成的回复').evaluate().isNotEmpty);
      final saved =
          (await tester.runAsync(() => repository.get(conversation.id)))!;
      expect(saved.messages, hasLength(2));
      expect(saved.messages.last.versions, hasLength(3));
      expect(
        saved.messages.last.activeVersion.state,
        MessageVersionState.complete,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'standalone chat lazily creates one conversation and sends multiline content',
    (tester) async {
      await launch(tester);
      expect(find.byTooltip('打开侧边栏'), findsNothing);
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
    'floating toolbar copies, edits into versions, switches and confirms deletion',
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
      expect(find.text('2/2'), findsOneWidget);
      await tester.tap(find.byTooltip('上一个版本').hitTestable());
      await waitFor(tester, () => find.text('1/2').evaluate().isNotEmpty);
      expect(find.text('原始消息'), findsOneWidget);
      final saved =
          (await tester.runAsync(() => repository.get(conversation.id)))!;
      expect(saved.messages.single.versions, hasLength(2));
      expect(saved.messages.single.id, message.id);
      await tester.tap(find.byTooltip('删除消息').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('原始消息'), findsOneWidget);
      await tester.tap(find.byTooltip('删除消息').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await waitFor(
        tester,
        () => find.byType(MessageBubble).evaluate().isEmpty,
      );
      expect(
        (await tester.runAsync(
          () => repository.get(conversation.id),
        ))!.messages,
        isEmpty,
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
      await tester.tap(find.byTooltip('打开侧边栏'));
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
      await tester.tap(find.byTooltip('打开侧边栏'));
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
        await container
            .read(chatProvider(conversation.id).notifier)
            .editMessage(reply.id, '第二个版本的助手回复');
      });
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await launch(tester, id: conversation.id);
      await tester.tap(find.text('第二个版本的助手回复'));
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
