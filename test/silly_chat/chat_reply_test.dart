import 'dart:async';
import 'dart:convert';
import 'package:flutter_example/silly-chat/models/tool_permissions.dart';
import 'package:flutter_example/silly-chat/repositories/workspace_repository.dart';
import 'attachment_test_support.dart';
import 'comfy_test_support.dart';
import 'package:flutter_example/silly-chat/tools/comfy_tools.dart';
import 'package:flutter_example/silly-chat/notifiers/comfy_settings_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/comfy_workflow_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/comfy_task_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/comfy_workflow_repository.dart';
import 'package:flutter_example/silly-chat/models/attachment.dart';
import 'package:flutter_example/silly-chat/repositories/attachment_repository.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_images.dart';
import 'dart:io';
import 'package:flutter_example/silly-chat/models/app_settings.dart';
import 'package:flutter_example/silly-chat/notifiers/settings_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/provider_notifier.dart';
import 'package:flutter_example/silly-chat/storage/credential_store.dart';
import 'settings_test_support.dart';
import 'package:flutter_example/silly-chat/models/preset.dart';
import 'package:flutter_example/silly-chat/models/lorebook.dart';
import 'package:flutter_example/silly-chat/models/lorebook_evaluation.dart';
import 'package:flutter_example/silly-chat/notifiers/lorebook_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/preset_notifier.dart';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_example/silly-chat/api/api.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_connection.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_context.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_group_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/side_chat_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_reply_state.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api/api_test_support.dart';

final referenceRules =
    (Preset.builtIn(PresetKind.assistant).entries.first as TextPromptEntry)
        .content;

class _Repository extends ConversationRepository {
  _Repository(super.store, {required super.cacheStore});
  bool failSave = false;
  Future<void> Function(Conversation)? beforeSave;

  @override
  Future<void> save(Conversation entity) async {
    await beforeSave?.call(entity);
    if (failSave) throw const FileSystemException('save failed');
    return super.save(entity);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ProviderContainer container;
  late ConnectionManager connections;
  late FakeAdapter adapter;
  late FakeComfyBackend comfyBackend;
  late _Repository repository;
  late String id;
  late ProviderSubscription<AsyncValue<Conversation?>> chatSubscription;
  final character = AssistantCharacter(
    id: 'assistant',
    name: '助手',
    prompt: '角色提示词',
  );

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 300; i++) {
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('reply did not finish');
  }

  Map<String, dynamic> toolCall(
    String id,
    String name,
    Map<String, dynamic> args, {
    int index = 0,
  }) => {
    'index': index,
    'id': id,
    'type': 'function',
    'function': {'name': name, 'arguments': jsonEncode(args)},
  };
  ResponseBody toolBody(
    List<Map<String, dynamic>> calls, {
    String? reasoning,
  }) => sseBody(
    sse(deepChunk(calls: calls, reasoning: reasoning, finish: 'tool_calls')) +
        'data: [DONE]\n\n',
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-chat-reply-');
    final store = JsonFileStore(directory);
    repository = _Repository(
      store,
      cacheStore: JsonFileStore(Directory('${directory.path}/cache')),
    );
    await CharacterRepository(store).save(character);
    adapter = FakeAdapter(
      (_) => sseBody(
        sse(deepChunk(text: '自动回复', finish: 'stop')) + 'data: [DONE]\n\n',
      ),
    );
    connections = ConnectionManager(
      configs: [config()],
      dioFactory: (_) => Dio()..httpClientAdapter = adapter,
    );
    comfyBackend = FakeComfyBackend();
    container = ProviderContainer(
      overrides: [
        comfyClientFactoryProvider.overrideWithValue(comfyBackend.client),
        builtinComfyWorkflowsProvider.overrideWith((ref) async => const []),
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
    await container
        .read(providersProvider.notifier)
        .setKey('builtin_deepseek', 'test-secret-key');
    await container
        .read(settingsProvider.notifier)
        .setModel(
          ModelPurpose.chat,
          ModelRef(providerId: 'builtin_deepseek', modelId: 'deepseek-flash'),
        );
    id =
        (await container
            .read(conversationsProvider.notifier)
            .createDirect('对话', characterId: character.id)).id;
    chatSubscription = container.listen(chatProvider(id), (_, __) {});
    container.listen(chatReplyProvider(id), (_, __) {});
    await container.read(chatProvider(id).future);
  });

  tearDown(() async {
    await connections.close();
    await until(() => !container.read(chatReplyProvider(id)).running);
    container.dispose();
    await directory.delete(recursive: true);
  });

  Future<ChatNotifier> groupChat() async {
    await container
        .read(charactersProvider.notifier)
        .save(RoleplayCharacter(id: 'group-role', name: '乙', prompt: '乙的设定'));
    final group = await container
        .read(chatGroupsProvider.notifier)
        .create(
          '小组',
          memberCharacterIds: [character.id, 'group-role'],
          prompt: '在山间旅行',
        );
    chatSubscription.close();
    id =
        (await container
            .read(conversationsProvider.notifier)
            .createGroup('旅行', groupId: group.id)).id;
    chatSubscription = container.listen(chatProvider(id), (_, __) {});
    container.listen(chatReplyProvider(id), (_, __) {});
    await container.read(chatProvider(id).future);
    return container.read(chatProvider(id).notifier);
  }

  test(
    'group images and edits save without a model or automatic reply',
    () async {
      final chat = await groupChat();
      await container
          .read(settingsProvider.notifier)
          .setModel(ModelPurpose.chat, null);
      final image = await testImage();
      final sent = await chat.send('合照', images: [image]);
      expect(sent.replyCharacterId, isNull);
      expect(adapter.requests, isEmpty);
      expect(container.read(chatReplyProvider(id)).running, isFalse);
      final edited = await chat.editMessage(sent.message.id, '山间合照');
      final saved = (await repository.get(id))!;
      expect(saved.targetCharacterId, isNull);
      expect(saved.history.nodes, contains(sent.message.id));
      expect(edited.parentId, sent.message.parentId);
      expect(edited.attachmentIds, [image.attachment.id]);
      await (await container.read(
        attachmentRepositoryProvider.future,
      )).file(AttachmentPurpose.messages, image.attachment.id);
      expect(adapter.requests, isEmpty);
      repository.failSave = true;
      await expectLater(chat.send('未保存'), throwsA(isA<FileSystemException>()));
      expect((await repository.get(id))!.messages.single.id, edited.id);
    },
  );

  test(
    'group uses its own preset, explicit speakers and branch-derived inspection target',
    () async {
      final chat = await groupChat();
      final presets = container.read(presetsProvider.notifier);
      await presets.save(
        Preset.builtIn(PresetKind.assistant).copyWith(
          entries: const [
            TextPromptEntry(id: 'single', name: '单聊', content: '仅用于单聊'),
          ],
        ),
      );
      await chat.generateReply(replyCharacterId: character.id);
      expect(container.read(chatReplyProvider(id)).error, isNull);
      final first = (await repository.get(id))!.messages.single;
      expect((first.sender as CharacterSender).characterId, character.id);
      final firstRequest =
          (adapter.requests.single.data as Map)['messages'] as List;
      expect(firstRequest.first['content'], contains('在山间旅行'));
      expect(firstRequest.map((m) => m['content']), isNot(contains('仅用于单聊')));
      await chat.generateReply(replyCharacterId: 'group-role');
      var saved = (await repository.get(id))!;
      expect(saved.targetCharacterId, 'group-role');
      final secondRequest =
          (adapter.requests.last.data as Map)['messages'] as List;
      expect(
        secondRequest.singleWhere(
          (m) => (m['content'] as String).startsWith('[助手]\n'),
        )['role'],
        'user',
      );
      final sent = await chat.send('继续');
      saved = (await repository.get(id))!;
      expect(saved.targetCharacterId, 'group-role');
      final inspectionProvider = chatContextInspectionProvider(saved);
      final inspectionSubscription = container.listen(
        inspectionProvider,
        (_, __) {},
      );
      addTearDown(inspectionSubscription.close);
      final inspection = await container.read(inspectionProvider.future);
      expect(inspection.messages.any((m) => m.text.contains('你是 乙')), isTrue);
      expect(
        inspection.messages
            .singleWhere((m) => m.role == ChatRole.assistant)
            .text,
        '自动回复',
      );
      final count = adapter.requests.length;
      await chat.generateReply(regenerateMessageId: sent.message.id);
      expect(adapter.requests, hasLength(count));
      expect(container.read(chatReplyProvider(id)).error, contains('最新一条角色'));
      await chat.generateReply();
      expect(adapter.requests, hasLength(count));
      expect(container.read(chatReplyProvider(id)).error, contains('指定群成员'));
      await chat.moveTo(first.id);
      expect((await repository.get(id))!.targetCharacterId, character.id);
      final restarted = Conversation.fromJson(
        (await repository.get(id))!.toJson(),
      );
      expect(restarted.targetCharacterId, character.id);
    },
  );

  test(
    'group retry and edit keep same-sender siblings and preserve old branches',
    () async {
      final chat = await groupChat();
      final user = (await chat.send('出发')).message;
      await chat.generateReply(replyCharacterId: 'group-role');
      final original = (await repository.get(id))!.messages.last;
      await chat.generateReply(regenerateMessageId: original.id);
      var saved = (await repository.get(id))!;
      final retry = saved.messages.last;
      expect(retry.id, isNot(original.id));
      expect(retry.parentId, user.id);
      expect((retry.sender as CharacterSender).characterId, 'group-role');
      expect(saved.history.nodes, contains(original.id));
      final requests = adapter.requests.length;
      final edited = await chat.editMessage(retry.id, '手动修改');
      saved = (await repository.get(id))!;
      expect(edited.parentId, user.id);
      expect((edited.sender as CharacterSender).characterId, 'group-role');
      expect(
        saved.history.nodes.keys,
        containsAll([original.id, retry.id, edited.id]),
      );
      expect(adapter.requests, hasLength(requests));
      await chat.generateReply(replyCharacterId: 'outsider');
      expect(adapter.requests, hasLength(requests));
      expect(container.read(chatReplyProvider(id)).error, contains('不是会话成员'));
    },
  );

  test(
    'group worldbooks and usage inspection follow the previous speaker after user input',
    () async {
      final chat = await groupChat();
      final books = container.read(lorebooksProvider.notifier);
      final book = Lorebook(
        id: 'group-book',
        name: '乙的世界书',
        entries: [
          LorebookEntry(
            id: 'entry',
            name: '背景',
            content: '乙的独有背景',
            position: SlotPosition('before_character'),
          ),
        ],
      );
      await books.save(book);
      final characters = container.read(charactersProvider.notifier);
      final role = (await container.read(
        charactersProvider.future,
      )).items.firstWhere((c) => c.id == 'group-role');
      await characters.save(role.copyWith(lorebookIds: [book.id]));
      adapter = FakeAdapter(
        (_) => sseBody(
          sse(
                deepChunk(
                  text: '回复',
                  finish: 'stop',
                  usage: {'prompt_tokens': 123},
                ),
              ) +
              'data: [DONE]\n\n',
        ),
      );
      await chat.generateReply(replyCharacterId: 'group-role');
      await chat.send('下一步');
      final saved = (await repository.get(id))!;
      final inspectionProvider = chatContextInspectionProvider(saved);
      final inspectionSubscription = container.listen(
        inspectionProvider,
        (_, __) {},
      );
      addTearDown(inspectionSubscription.close);
      final inspection = await container.read(inspectionProvider.future);
      expect(
        inspection.lorebookSources[book.id],
        contains(LorebookActivationSource.character),
      );
      expect(inspection.messages.any((m) => m.text == '乙的独有背景'), isTrue);
      expect(saved.history.contextUsage!.inputTokens, 123);
      await expectLater(chat.deactivateLorebook(book.id), throwsStateError);
    },
  );

  test(
    'a reply freezes the sending identity and later inspection and regeneration use the new selection',
    () async {
      await container.read(charactersProvider.future);
      final characters = container.read(charactersProvider.notifier);
      final first = container
          .read(activeUserCharacterProvider)
          .requireValue
          .copyWith(name: '甲', brief: '旅行者');
      await characters.save(first);
      final second = await characters.createRoleplay(
        '乙',
        brief: '摄影师',
        usage: CharacterUsage.user,
      );
      await container
          .read(presetsProvider.notifier)
          .save(
            Preset(
              id: Preset.builtIn(PresetKind.assistant).id,
              name: '助手预设',
              entries: const [
                TextPromptEntry(
                  id: 'identity',
                  name: '用户',
                  content: '{{user}}/{{user_brief}}',
                ),
                HistoryPromptEntry(id: 'history', name: '历史'),
              ],
            ),
          );
      final saving = Completer<void>();
      final release = Completer<void>();
      repository.beforeSave = (conversation) async {
        if (!saving.isCompleted) {
          saving.complete();
          await release.future;
        }
      };
      final chat = container.read(chatProvider(id).notifier);
      final sending = chat.sendAndReply('你好');
      await saving.future;
      await characters.useUserCharacter(second.id);
      release.complete();
      await sending;
      await until(() => !container.read(chatReplyProvider(id)).running);
      expect(container.read(chatReplyProvider(id)).error, isNull);
      expect(
        ((adapter.requests.single.data as Map)['messages'] as List)
            .first['content'],
        '甲/旅行者',
      );
      final conversation = (await repository.get(id))! as DirectConversation;
      expect(
        (conversation.messages.first.sender as UserSender).userId,
        first.id,
      );
      final inspectionProvider = chatContextInspectionProvider(conversation);
      final inspectionSubscription = container.listen(
        inspectionProvider,
        (_, __) {},
      );
      addTearDown(inspectionSubscription.close);
      final inspection = await container.read(inspectionProvider.future);
      expect(inspection.messages.first.text, '乙/摄影师');
      await chat.generateReply(
        regenerateMessageId: conversation.messages.last.id,
      );
      expect(container.read(chatReplyProvider(id)).error, isNull);
      expect(
        ((adapter.requests.last.data as Map)['messages'] as List)
            .first['content'],
        inspection.messages.first.text,
      );
    },
  );

  for (final protocol in ['deepseek', 'responses', 'chatCompletions']) {
    test(
      '$protocol persists only input usage with the request window',
      () async {
        adapter = FakeAdapter(
          (_) => sseBody(
            protocol == 'responses'
                ? sse({
                  'type': 'response.completed',
                  'response': openResponse(),
                })
                : protocol == 'chatCompletions'
                ? sse(deepChunk(text: '回复', finish: 'stop')) +
                    sse({
                      'choices': [],
                      'usage': {
                        'prompt_tokens': 10,
                        'completion_tokens': 2,
                        'total_tokens': 12,
                      },
                    }) +
                    'data: [DONE]\n\n'
                : sse(
                      deepChunk(
                        text: '回复',
                        finish: 'stop',
                        usage: {
                          'prompt_tokens': 10,
                          'completion_tokens': 2,
                          'total_tokens': 12,
                          'prompt_cache_hit_tokens': 4,
                        },
                      ),
                    ) +
                    'data: [DONE]\n\n',
          ),
        );
        var window = 1048576;
        final providers = container.read(providersProvider.notifier);
        if (protocol == 'responses') {
          window = 1047576;
          await providers.setKey('builtin_openai', 'test-key');
          await container
              .read(settingsProvider.notifier)
              .setModel(
                ModelPurpose.chat,
                ModelRef(providerId: 'builtin_openai', modelId: 'gpt-4.1'),
              );
        } else if (protocol == 'chatCompletions') {
          window = 128000;
          final providerId = await providers.saveCustom(
            name: '兼容接口',
            baseUrl: 'https://example.com/v1',
            apiKey: 'test-key',
          );
          await providers.setModelContextWindow(providerId, 'model', window);
          await container
              .read(settingsProvider.notifier)
              .setModel(
                ModelPurpose.chat,
                ModelRef(providerId: providerId, modelId: 'model'),
              );
        }
        final chat = container.read(chatProvider(id).notifier);
        await chat.send('问题');
        await chat.generateReply();
        expect(container.read(chatReplyProvider(id)).error, isNull);
        final saved = (await repository.get(id))!;
        expect(saved.messages.first.contextUsage, isNull);
        expect(saved.messages.last.toJson()['contextUsage'], {
          'inputTokens': 10,
          'contextWindow': window,
        });
        if (protocol == 'chatCompletions') {
          expect(adapter.requests.single.data['stream_options'], {
            'include_usage': true,
          });
        }
      },
    );
  }

  test(
    'regeneration keeps branch usage and request-time windows independent',
    () async {
      var includeUsage = true;
      adapter = FakeAdapter(
        (_) => sseBody(
          sse(
                deepChunk(
                  text: '回复',
                  finish: 'stop',
                  usage:
                      includeUsage
                          ? {'prompt_tokens': adapter.requests.length * 100}
                          : null,
                ),
              ) +
              'data: [DONE]\n\n',
        ),
      );
      final providers = container.read(providersProvider.notifier);
      final providerId = await providers.saveCustom(
        name: '兼容接口',
        baseUrl: 'https://example.com/v1',
        apiKey: 'key',
      );
      await providers.setModelContextWindow(providerId, 'model', 1000);
      await container
          .read(settingsProvider.notifier)
          .setModel(
            ModelPurpose.chat,
            ModelRef(providerId: providerId, modelId: 'model'),
          );
      final chat = container.read(chatProvider(id).notifier);
      final user = (await chat.send('问题')).message;
      await chat.generateReply();
      final first = (await repository.get(id))!.messages.last;
      await providers.setModelContextWindow(providerId, 'model', 2000);
      expect(
        (await repository.get(id))!.history.contextUsage!.contextWindow,
        1000,
      );
      await chat.generateReply(regenerateMessageId: first.id);
      final second = (await repository.get(id))!.messages.last;
      expect(second.contextUsage!.inputTokens, 200);
      expect(second.contextUsage!.contextWindow, 2000);
      await chat.moveTo(first.id);
      expect(
        container
            .read(chatProvider(id))
            .requireValue!
            .history
            .contextUsage!
            .inputTokens,
        100,
      );
      await chat.moveTo(user.id);
      expect(
        container.read(chatProvider(id)).requireValue!.history.contextUsage,
        isNull,
      );
      await chat.moveTo(second.id);
      includeUsage = false;
      await chat.send('未返回统计的问题');
      await chat.generateReply();
      final saved = (await repository.get(id))!;
      expect(saved.messages.last.contextUsage, isNull);
      expect(saved.history.contextUsage!.inputTokens, 200);
    },
  );

  test(
    'usage without body survives cancellation, and save failures remain visible',
    () async {
      final source = StreamController<Uint8List>();
      addTearDown(source.close);
      adapter = FakeAdapter((_) => liveBody(source));
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('问题');
      final generation = chat.generateReply();
      source.add(wire(sse(deepChunk(usage: {'prompt_tokens': 42}))));
      await until(
        () =>
            container
                .read(chatProvider(id))
                .asData
                ?.value
                ?.history
                .contextUsage !=
            null,
      );
      chat.stopReply();
      await generation;
      final saved = (await repository.get(id))!;
      expect(saved.messages.last.content, isEmpty);
      expect(saved.messages.last.state, MessageState.incomplete);
      expect(saved.history.contextUsage!.inputTokens, 42);
      expect(container.read(chatReplyProvider(id)).error, isNotNull);

      adapter = FakeAdapter(
        (_) => sseBody(
          sse(deepChunk(finish: 'stop', usage: {'prompt_tokens': 50})) +
              'data: [DONE]\n\n',
        ),
      );
      await container
          .read(providersProvider.notifier)
          .setKey('builtin_deepseek', 'changed-key');
      repository.failSave = true;
      await chat.generateReply(regenerateMessageId: saved.messages.last.id);
      expect(container.read(chatReplyProvider(id)).error, contains('保存失败'));
      expect((await repository.get(id))!.history.contextUsage!.inputTokens, 42);
      expect(
        container
            .read(chatProvider(id))
            .requireValue!
            .history
            .contextUsage!
            .inputTokens,
        50,
      );
    },
  );

  test(
    'inspection matches the next reply context with presets, lorebooks and active versions',
    () async {
      final books = container.read(lorebooksProvider.notifier);
      final book = await books.create('背景');
      await books.createEntry(book.id, '条目', content: '世界设定');
      await container
          .read(presetsProvider.notifier)
          .save(
            Preset.builtIn(PresetKind.forCharacter(character.kind)).copyWith(
              entries: [
                const TextPromptEntry(
                  id: 'role',
                  name: '角色',
                  content: '{{char}} / {{prompt}}',
                ),
                const LorebookSlotPromptEntry(
                  id: 'lore',
                  name: '世界书',
                  slotKey: 'before_character',
                ),
                const HistoryPromptEntry(id: 'history', name: '历史'),
              ],
            ),
          );
      final chat = container.read(chatProvider(id).notifier);
      await chat.activateLorebook(book.id);
      final sent = await chat.send('旧问题');
      final editedInput = await chat.editMessage(sent.message.id, '修改后的问题');
      await until(() => !container.read(chatReplyProvider(id)).running);
      await chat.moveTo(editedInput.id);
      adapter.requests.clear();
      final snapshot =
          container.read(chatProvider(id)).requireValue! as DirectConversation;
      final provider = chatContextInspectionProvider(snapshot);
      final subscription = container.listen(provider, (_, __) {});
      addTearDown(subscription.close);
      final preview = await container.read(provider.future);
      expect(preview.messages.map((m) => m.text), [
        '助手 / 角色提示词',
        '世界设定',
        '修改后的问题',
      ]);
      expect(adapter.requests, isEmpty);
      expect((await repository.get(id))!.toJson(), snapshot.toJson());
      await chat.generateReply();
      expect(container.read(chatReplyProvider(id)).error, isNull);
      final wire = (adapter.requests.single.data as Map)['messages'] as List;
      expect(
        wire.map((m) => m['content']),
        preview.messages.map((m) => m.text),
      );
      expect(
        wire.map((m) => m['role']),
        preview.messages.map((m) => m.role.name),
      );
    },
  );

  test(
    'inspection resolves image bytes without requiring an API call',
    () async {
      final image = await testImage();
      await (await container.read(
        attachmentRepositoryProvider.future,
      )).save(image);
      await container
          .read(chatProvider(id).notifier)
          .send('图片问题', attachmentIds: [image.attachment.id]);
      final snapshot =
          container.read(chatProvider(id)).requireValue! as DirectConversation;
      final provider = chatContextInspectionProvider(snapshot);
      final subscription = container.listen(provider, (_, __) {});
      addTearDown(subscription.close);
      final result = await container.read(provider.future);
      final part = result.messages.last.parts.whereType<ImagePart>().single;
      expect(Uri.parse(part.url).data!.contentAsBytes(), image.bytes);
      expect(adapter.requests, isEmpty);
      expect((await repository.get(id))!.toJson(), snapshot.toJson());
    },
  );

  test(
    'lorebooks activate independently of messages and affect the next reply',
    () async {
      final books = container.read(lorebooksProvider.notifier);
      final book = await books.create('手动激活');
      await books.createEntry(book.id, '设定', content: '新世界设定');
      final chat = container.read(chatProvider(id).notifier);
      repository.failSave = true;
      await expectLater(
        chat.activateLorebook(book.id),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        container.read(chatProvider(id)).requireValue!.lorebookIds,
        isEmpty,
      );
      expect((await repository.get(id))!.messages, isEmpty);
      expect(adapter.requests, isEmpty);
      repository.failSave = false;
      await chat.activateLorebook(book.id);
      await chat.activateLorebook(book.id);
      expect((await repository.get(id))!.lorebookIds, [book.id]);
      expect((await repository.get(id))!.messages, isEmpty);
      expect(adapter.requests, isEmpty);
      await chat.sendAndReply('问题');
      await until(() => !container.read(chatReplyProvider(id)).running);
      final saved = (await repository.get(id))!;
      expect(saved.lorebookIds, [book.id]);
      expect(saved.messages.map((m) => m.content), ['问题', '自动回复']);
      expect(
        ((adapter.requests.single.data as Map)['messages'] as List).map(
          (m) => m['content'],
        ),
        [referenceRules, '新世界设定', '角色提示词', '用户名称：我\n用户简介：', '问题'],
      );
      await books.delete(book.id);
      await expectLater(chat.activateLorebook(book.id), throwsFormatException);
      expect((await repository.get(id))!.messages, hasLength(2));
      expect(adapter.requests, hasLength(1));
    },
  );

  test(
    'manual activation rejects bindings to any character and failed new-chat saves leave no chat',
    () async {
      final book = await container
          .read(lorebooksProvider.notifier)
          .create('角色书');
      final characters = container.read(charactersProvider.notifier);
      final other = await characters.createRoleplay(
        '其他角色',
        lorebookIds: [book.id],
      );
      final chat = container.read(chatProvider(id).notifier);
      await expectLater(chat.activateLorebook(book.id), throwsFormatException);
      await expectLater(
        container
            .read(conversationsProvider.notifier)
            .createDirect(
              '新聊天',
              characterId: character.id,
              lorebookIds: [book.id],
            ),
        throwsFormatException,
      );
      expect((await repository.listSummaries()).items, hasLength(1));
      await characters.setLorebookIds(other.id, []);
      repository.failSave = true;
      await expectLater(
        container
            .read(conversationsProvider.notifier)
            .createDirect(
              '新聊天',
              characterId: character.id,
              lorebookIds: [book.id],
            ),
        throwsA(isA<FileSystemException>()),
      );
      repository.failSave = false;
      expect((await repository.listSummaries()).items, hasLength(1));
      final created = await container
          .read(conversationsProvider.notifier)
          .createDirect(
            '新聊天',
            characterId: character.id,
            lorebookIds: [book.id],
          );
      expect((await repository.get(created.id))!.lorebookIds, [book.id]);
      expect((await repository.get(created.id))!.messages, isEmpty);
    },
  );

  test(
    'chat deactivation preserves inherited sources and other references',
    () async {
      final chat = container.read(chatProvider(id).notifier);
      await chat.setLorebookIds(['global', 'bound', 'local', 'missing']);
      await container.read(settingsProvider.notifier).setGlobalLorebookIds([
        'global',
      ]);
      await container.read(charactersProvider.notifier).setLorebookIds(
        character.id,
        ['bound'],
      );
      await expectLater(chat.deactivateLorebook('global'), throwsStateError);
      await expectLater(chat.deactivateLorebook('bound'), throwsStateError);
      await Future.wait([
        chat.deactivateLorebook('local'),
        chat.deactivateLorebook('missing'),
      ]);
      expect((await repository.get(id))!.lorebookIds, ['global', 'bound']);
    },
  );

  test(
    'generation and regeneration send the union of lorebooks at the requested positions',
    () async {
      final books = container.read(lorebooksProvider.notifier);
      final shared = await books.create('共享');
      final bound = await books.create('角色绑定');
      final local = await books.create('聊天激活');
      await books.createEntry(shared.id, '共享条目', content: '共享 {{char}}');
      await books.createEntry(
        bound.id,
        '角色条目',
        content: '角色世界',
        position: SlotPosition('after_character'),
      );
      final tail = await books.createEntry(
        local.id,
        '深度条目',
        content: '聊天世界',
        position: HistoryDepthPosition(0),
      );
      await container.read(settingsProvider.notifier).setGlobalLorebookIds([
        shared.id,
      ]);
      await container.read(charactersProvider.notifier).setLorebookIds(
        character.id,
        [shared.id, bound.id],
      );
      final chat = container.read(chatProvider(id).notifier);
      await chat.setLorebookIds([shared.id, local.id]);
      await chat.sendAndReply('问题');
      await until(() => !container.read(chatReplyProvider(id)).running);
      expect(container.read(chatReplyProvider(id)).error, isNull);
      final request = adapter.requests.single.data as Map;
      expect((request['messages'] as List).map((m) => m['content']), [
        referenceRules,
        '共享 {{char}}',
        '角色提示词',
        '角色世界',
        '用户名称：我\n用户简介：',
        '问题',
        '聊天世界',
      ]);
      final saved = (await repository.get(id))!;
      expect(saved.messages.map((m) => m.content), ['问题', '自动回复']);
      await books.saveEntry(local.id, tail.copyWith(content: '更新世界'));
      await chat.send('不应进入重生成上下文');
      await chat.moveTo(saved.messages.last.id);
      await chat.generateReply(regenerateMessageId: saved.messages.last.id);
      expect(container.read(chatReplyProvider(id)).error, isNull);
      expect(
        ((adapter.requests.last.data as Map)['messages'] as List).map(
          (m) => m['content'],
        ),
        [
          referenceRules,
          '共享 {{char}}',
          '角色提示词',
          '角色世界',
          '用户名称：我\n用户简介：',
          '问题',
          '更新世界',
        ],
      );
    },
  );

  test(
    'a referenced corrupt lorebook prevents API calls and preserves the sent message and file',
    () async {
      final store = await container.read(jsonFileStoreProvider.future);
      await store.write('lorebooks', 'bad', {
        'id': 'bad',
        'name': '损坏',
      }, schemaVersion: 99);
      final file = File('${directory.path}/lorebooks/bad.json');
      final original = await file.readAsString();
      await container.read(settingsProvider.notifier).setGlobalLorebookIds([
        'bad',
      ]);
      await container.read(chatProvider(id).notifier).sendAndReply('保留问题');
      await until(() => !container.read(chatReplyProvider(id)).running);
      expect(
        container.read(chatReplyProvider(id)).error,
        contains('激活的世界书无法读取'),
      );
      expect(adapter.requests, isEmpty);
      expect((await repository.get(id))!.messages.single.content, '保留问题');
      expect(await file.readAsString(), original);
    },
  );

  test(
    'image-only send stores references and sends image bytes to the model',
    () async {
      final image = await testImage();
      final chat = container.read(chatProvider(id).notifier);
      await chat.sendAndReply('', images: [image]);
      await until(() => !container.read(chatReplyProvider(id)).running);
      expect(container.read(chatReplyProvider(id)).error, isNull);
      final request = adapter.requests.single.data as Map;
      final parts = (request['messages'] as List).last['content'] as List;
      expect(parts.first, {
        'type': 'text',
        'text': '[图片引用：${image.reference}]',
      });
      expect(parts.last['type'], 'image_url');
      expect(
        parts.last['image_url']['url'],
        startsWith('data:image/png;base64,'),
      );
      final saved = (await repository.get(id))!;
      expect(saved.messages.first.content, '');
      expect(saved.messages.first.attachmentIds, [image.attachment.id]);
      expect(
        saved.messages.first.toJson().toString(),
        isNot(contains('base64')),
      );
      final firstEdit = await chat.editMessage(saved.messages.first.id, '说明');
      await until(() => !container.read(chatReplyProvider(id)).running);
      expect((await repository.get(id))!.messages.first.attachmentIds, [
        image.attachment.id,
      ]);
      await chat.editMessage(firstEdit.id, '仅文字', attachmentIds: []);
      await until(() => !container.read(chatReplyProvider(id)).running);
      final edited = (await repository.get(id))!.messages.first;
      expect(
        (await repository.get(
          id,
        ))!.history.nodes[saved.messages.first.id]!.attachmentIds,
        [image.attachment.id],
      );
      expect(edited.attachmentIds, isEmpty);
    },
  );

  test(
    'workspace images persist relative references, hydrate after reload and never copy attachments',
    () async {
      final workspace = await container.read(
        workspaceRepositoryProvider.future,
      );
      await workspace.createDirectory('插图');
      await workspace.upload('插图/封面.png', testPng);
      final checker = container.read(chatImagesProvider);
      final reference = ImageReference.workspace('插图/封面.png');
      final draft = await checker.read(reference);
      final chat = container.read(chatProvider(id).notifier);
      await chat.sendAndReply('看看封面', images: [draft]);
      await until(() => !container.read(chatReplyProvider(id)).running);
      expect(container.read(chatReplyProvider(id)).error, isNull);
      final saved = (await repository.get(id))!;
      final message = saved.messages.first;
      expect(message.attachmentIds, [reference]);
      expect(
        message.toJson()['parts'],
        contains(equals({'type': 'workspace_image', 'path': '插图/封面.png'})),
      );
      expect(message.toJson().toString(), isNot(contains(directory.path)));
      expect(
        await Directory('${directory.path}/attachments/messages').exists(),
        isFalse,
      );
      final context = [
        ChatMessage(
          role: ChatRole.user,
          parts: [ChatImages.reference(message.attachmentIds.single)],
        ),
      ];
      final hydrated = await checker.hydrate(context);
      expect(
        hydrated.single.parts.whereType<ImagePart>().single.url,
        startsWith('data:image/png;base64,'),
      );
      final edited = await chat.editMessage(message.id, '修改说明');
      await until(() => !container.read(chatReplyProvider(id)).running);
      expect(edited.attachmentIds, [reference]);
      expect(
        await Directory('${directory.path}/attachments/messages').exists(),
        isFalse,
      );
      await workspace.delete('插图/封面.png');
      await expectLater(
        checker.hydrate(context),
        throwsA(isA<FormatException>()),
      );
      final count = adapter.requests.length;
      await expectLater(
        chat.sendAndReply('继续'),
        throwsA(isA<FormatException>()),
      );
      expect(adapter.requests, hasLength(count));
      expect(
        (await repository.get(id))!.messages.last.sender,
        isA<CharacterSender>(),
      );
      expect(
        () => ImageReference.workspace('../outside.png'),
        throwsFormatException,
      );
      expect(
        () => Message.fromJson({
          ...message.toJson(),
          'parts': [
            {'type': 'workspace_image', 'path': 'C:/outside.png'},
          ],
        }),
        throwsFormatException,
      );
    },
  );

  test(
    'unsupported image context is blocked before user save; retry checks only its prefix',
    () async {
      final image = await testImage();
      await (await container.read(
        attachmentRepositoryProvider.future,
      )).save(image);
      final chat = container.read(chatProvider(id).notifier);
      final before = await chat.addCharacterMessage(character.id, '没有图片的前缀');
      await chat.send('图片历史', attachmentIds: [image.attachment.id]);
      await container
          .read(settingsProvider.notifier)
          .setModel(
            ModelPurpose.chat,
            ModelRef(
              providerId: 'builtin_deepseek',
              modelId: 'deepseek-v4-pro',
            ),
          );
      await expectLater(chat.sendAndReply('新文字'), throwsA(isA<ApiException>()));
      expect((await repository.get(id))!.messages, hasLength(2));
      expect(adapter.requests, isEmpty);
      final imageNodeId = (await repository.get(id))!.messages.last.id;
      await chat.moveTo(before.id);
      await chat.generateReply(regenerateMessageId: before.id);
      expect(container.read(chatReplyProvider(id)).error, isNull);
      expect(adapter.requests, hasLength(1));
      await chat.moveTo(imageNodeId);
      await chat.generateReply();
      expect(container.read(chatReplyProvider(id)).error, contains('不支持图像输入'));
      expect(adapter.requests, hasLength(1));
    },
  );

  test(
    'unknown image capability requires approval for this provider and model',
    () async {
      final image = await testImage();
      final chat = container.read(chatProvider(id).notifier);
      await container
          .read(settingsProvider.notifier)
          .setModel(
            ModelPurpose.chat,
            ModelRef(
              providerId: 'builtin_deepseek',
              modelId: 'unknown-image-model',
            ),
          );
      String? key;
      try {
        await chat.sendAndReply('图片', images: [image]);
        fail('Expected unknown capability');
      } on UnknownImageCapability catch (error) {
        key = error.modelKey;
      }
      expect((await repository.get(id))!.messages, isEmpty);
      expect(adapter.requests, isEmpty);
      await chat.sendAndReply(
        '图片',
        images: [image],
        approvedImageModelKey: key,
      );
      await until(() => !container.read(chatReplyProvider(id)).running);
      expect(container.read(chatReplyProvider(id)).error, isNull);
      expect(adapter.requests, hasLength(1));
      await container
          .read(settingsProvider.notifier)
          .setModel(
            ModelPurpose.chat,
            ModelRef(
              providerId: 'builtin_deepseek',
              modelId: 'another-unknown-model',
            ),
          );
      await expectLater(
        chat.sendAndReply('新消息', approvedImageModelKey: key),
        throwsA(isA<UnknownImageCapability>()),
      );
      expect((await repository.get(id))!.messages, hasLength(2));
    },
  );

  test(
    'failed message save can retry the same image without duplicating attachments',
    () async {
      final image = await testImage();
      final chat = container.read(chatProvider(id).notifier);
      repository.failSave = true;
      await expectLater(
        chat.sendAndReply('图片', images: [image]),
        throwsA(isA<FileSystemException>()),
      );
      expect((await repository.get(id))!.messages, isEmpty);
      repository.failSave = false;
      await chat.sendAndReply('图片', images: [image]);
      await until(() => !container.read(chatReplyProvider(id)).running);
      final attachments = await container.read(
        attachmentRepositoryProvider.future,
      );
      expect(
        await (await attachments.file(
          AttachmentPurpose.messages,
          image.attachment.id,
        )).readAsBytes(),
        image.bytes,
      );
      final files =
          await Directory(
            '${directory.path}/attachments/messages',
          ).list().toList();
      expect(
        files.whereType<File>().where((f) => f.path.endsWith('.png')),
        hasLength(1),
      );
      expect((await repository.get(id))!.messages, hasLength(2));
    },
  );

  test(
    'send bridges prompt and selected history to API and persists a complete reply',
    () async {
      final chat = container.read(chatProvider(id).notifier);
      final old = await chat.send('原问题');
      final edited = await chat.editMessage(old.message.id, '选中问题');
      await until(() => !container.read(chatReplyProvider(id)).running);
      await chat.moveTo(edited.id);
      adapter.requests.clear();
      await chat.addCharacterMessage(character.id, '历史回复');
      await chat.sendAndReply('新问题');
      await until(() => !container.read(chatReplyProvider(id)).running);
      expect(container.read(chatReplyProvider(id)).error, isNull);
      final request = adapter.requests.single.data as Map;
      expect((request['messages'] as List).map((m) => m['content']), [
        referenceRules,
        '角色提示词',
        '用户名称：我\n用户简介：',
        '选中问题',
        '历史回复',
        '新问题',
      ]);
      expect((request['messages'] as List).map((m) => m['role']), [
        'system',
        'system',
        'system',
        'user',
        'assistant',
        'user',
      ]);
      final saved = (await repository.get(id))!;
      expect(saved.messages, hasLength(4));
      expect(saved.messages.last.content, '自动回复');
      expect(saved.messages.last.state, MessageState.complete);
      expect(
        (saved.messages.last.sender as CharacterSender).characterId,
        character.id,
      );
    },
  );

  test(
    'regeneration forks from the prefix and preserves the old continuation',
    () async {
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('第一个问题');
      final target = await chat.addCharacterMessage(character.id, '原回答');
      final later = (await chat.send('后续问题')).message;
      await chat.generateReply(regenerateMessageId: target.id);
      expect(container.read(chatReplyProvider(id)).error, contains('最新一条'));
      expect(adapter.requests, isEmpty);
      await chat.moveTo(target.id);
      await chat.generateReply(regenerateMessageId: target.id);
      final saved = (await repository.get(id))!;
      expect(saved.messages, hasLength(2));
      expect(saved.messages.last.id, isNot(target.id));
      expect(saved.messages.last.parentId, target.parentId);
      expect(saved.messages.last.content, '自动回复');
      expect(saved.history.nodes[later.id]!.content, '后续问题');
      expect(saved.history.nodes[target.id]!.content, '原回答');
      expect(saved.history.nodes, hasLength(4));
      expect(
        container.read(chatProvider(id)).requireValue!.toJson(),
        saved.toJson(),
      );
      await chat.moveTo(later.id);
      expect(
        container
            .read(chatProvider(id))
            .requireValue!
            .messages
            .map((m) => m.content),
        ['第一个问题', '原回答', '后续问题'],
      );
      expect(
        ((adapter.requests.single.data as Map)['messages'] as List).map(
          (m) => m['content'],
        ),
        [referenceRules, '角色提示词', '用户名称：我\n用户简介：', '第一个问题'],
      );
    },
  );

  test(
    'editing the latest user forks and automatically replies without changing the old path',
    () async {
      final chat = container.read(chatProvider(id).notifier);
      await chat.sendAndReply('原问题');
      await until(() => !container.read(chatReplyProvider(id)).running);
      final old = (await repository.get(id))!;
      final originalUser = old.messages.first;
      final originalReply = old.messages.last;
      final edited = await chat.editMessage(originalUser.id, '修改后问题');
      await until(() => !container.read(chatReplyProvider(id)).running);
      final next = (await repository.get(id))!;
      expect(next.messages.map((m) => m.content), ['修改后问题', '自动回复']);
      expect(next.messages.first.id, edited.id);
      expect(next.messages.last.parentId, edited.id);
      expect(next.history.nodes, hasLength(4));
      expect(
        next.history.nodes[originalUser.id]!.toJson(),
        originalUser.toJson(),
      );
      expect(
        next.history.nodes[originalReply.id]!.toJson(),
        originalReply.toJson(),
      );
      expect(
        ((adapter.requests.last.data as Map)['messages'] as List).map(
          (m) => m['content'],
        ),
        [referenceRules, '角色提示词', '用户名称：我\n用户简介：', '修改后问题'],
      );
      expect(
        container.read(chatProvider(id)).requireValue!.toJson(),
        next.toJson(),
      );
      await chat.moveTo(originalReply.id);
      await chat.reload();
      expect(
        container
            .read(chatProvider(id))
            .requireValue!
            .messages
            .map((m) => m.content),
        ['原问题', '自动回复'],
      );
    },
  );

  test(
    'send reserves its reply before yielding; cursor and summary agree after completion',
    () async {
      final source = StreamController<Uint8List>();
      addTearDown(source.close);
      adapter = FakeAdapter((_) => liveBody(source));
      final chat = container.read(chatProvider(id).notifier);
      final sending = chat.sendAndReply('问题');
      await expectLater(chat.moveTo(null), throwsStateError);
      await expectLater(chat.sendAndReply('不能插入'), throwsStateError);
      await sending;
      await until(() => adapter.requests.isNotEmpty);
      await chat.generateReply();
      expect(adapter.requests, hasLength(1));
      source.add(
        wire(sse(deepChunk(text: '回答', finish: 'stop')) + 'data: [DONE]\n\n'),
      );
      await until(() => !container.read(chatReplyProvider(id)).running);
      final saved = (await repository.get(id))!;
      expect(saved.messages.map((m) => m.content), ['问题', '回答']);
      expect(saved.history.cursorNodeId, saved.messages.last.id);
      expect(saved.messages.last.parentId, saved.messages.first.id);
      expect(
        container.read(chatProvider(id)).requireValue!.toJson(),
        saved.toJson(),
      );
      final summary =
          (await container.read(conversationsProvider.future)).items.single;
      expect(summary.messageCount, 2);
      expect(summary.lastMessage, '回答');
      await chat.moveTo(null);
      expect((await repository.get(id))!.messages, isEmpty);
    },
  );

  test(
    'failed cursor save leaves disk, shared path and summary unchanged',
    () async {
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('问题');
      final before = (await repository.get(id))!;
      repository.failSave = true;
      await expectLater(chat.moveTo(null), throwsA(isA<FileSystemException>()));
      expect(
        container.read(chatProvider(id)).requireValue!.toJson(),
        before.toJson(),
      );
      expect((await repository.get(id))!.toJson(), before.toJson());
      expect(
        (await container.read(
          conversationsProvider.future,
        )).items.single.messageCount,
        1,
      );
      repository.failSave = false;
      await chat.moveTo(null);
      await chat.reload();
      expect(container.read(chatProvider(id)).requireValue!.messages, isEmpty);
      expect(
        (await container.read(
          conversationsProvider.future,
        )).items.single.messageCount,
        0,
      );
      expect((await repository.get(id))!.history.nodes, hasLength(1));
    },
  );

  test(
    'failed request retries the reply without creating another user message',
    () async {
      adapter = FakeAdapter(
        (_) =>
            adapter.requests.length == 1
                ? jsonBody({
                  'error': {'message': 'temporarily unavailable'},
                }, status: 503)
                : sseBody(
                  sse(deepChunk(text: '重试成功', finish: 'stop')) +
                      'data: [DONE]\n\n',
                ),
      );
      final chat = container.read(chatProvider(id).notifier);
      await chat.sendAndReply('问题只发一次');
      await until(() => !container.read(chatReplyProvider(id)).running);
      expect(container.read(chatReplyProvider(id)).error, isNotNull);
      expect((await repository.get(id))!.messages, hasLength(1));
      await chat.generateReply();
      expect(container.read(chatReplyProvider(id)).error, isNull);
      final messages = (await repository.get(id))!.messages;
      expect(messages.where((m) => m.sender is UserSender), hasLength(1));
      expect(messages.last.content, '重试成功');
    },
  );

  test(
    'stream stays alive without page listeners, checkpoints, rejects mutation and stops independently',
    () async {
      final source = StreamController<Uint8List>();
      addTearDown(source.close);
      adapter = FakeAdapter((_) => liveBody(source));
      await connections.register(
        config(ApiAdapterType.deepseek, const Duration(seconds: 10)),
      );
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('问题');
      final page = container.listen(chatProvider(id), (_, __) {});
      final generation = chat.generateReply();
      await until(() => adapter.requests.isNotEmpty);
      page.close();
      chatSubscription.close();
      await container.pump();
      await Future<void>.delayed(const Duration(milliseconds: 2050));
      source.add(wire(sse(deepChunk(text: '部分正文'))));
      await until(
        () => container.read(chatProvider(id)).value?.messages.length == 2,
      );
      await until(() => !container.read(chatProvider(id)).isLoading);
      await expectLater(
        chat.editMessage(
          container.read(chatProvider(id)).value!.messages.first.id,
          '不应修改',
        ),
        throwsStateError,
      );
      // 同一会话重复生成不会发送第二个请求。
      await chat.generateReply();
      expect(adapter.requests, hasLength(1));
      Conversation? checkpoint;
      for (var i = 0; i < 100; i++) {
        checkpoint = await repository.get(id);
        if (checkpoint!.messages.length == 2) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(checkpoint!.messages.last.content, '部分正文');
      expect(checkpoint.messages.last.state, MessageState.incomplete);
      chat.stopReply();
      await generation;
      expect(container.read(chatReplyProvider(id)).error, isNotNull);
      final saved = (await repository.get(id))!;
      expect(saved.messages.last.content, '部分正文');
      expect(
        buildChatContext(
          conversation: saved,
          characters: {character.id: character},
        ).map((m) => m.text),
        [referenceRules, '角色提示词', '用户名称：我\n用户简介：', '问题'],
      );
      final partialId = saved.messages.last.id;
      adapter = FakeAdapter(
        (_) => sseBody(
          sse(deepChunk(text: '完整重试', finish: 'stop')) + 'data: [DONE]\n\n',
        ),
      );
      // 旧客户端复用其 adapter，显式更新连接，模拟用户换配置后重试。
      await container
          .read(providersProvider.notifier)
          .setKey('builtin_deepseek', 'new-test-key');
      // 终态后无页面订阅即释放，重新进入必须从 provider 取得新的 Notifier。
      await container.pump();
      expect(container.exists(chatProvider(id)), isFalse);
      await container
          .read(chatProvider(id).notifier)
          .generateReply(regenerateMessageId: partialId);
      final retried = (await repository.get(id))!.messages.last;
      expect(retried.id, isNot(partialId));
      expect(
        (await repository.get(id))!.history.nodes[partialId]!.content,
        '部分正文',
      );
      expect(retried.content, '完整重试');
    },
  );

  test(
    'final save failure is visible and retains the draft for retry on a new branch',
    () async {
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('问题');
      repository.failSave = true;
      await chat.generateReply();
      final reply = container.read(chatReplyProvider(id));
      expect(reply.error, contains('保存失败'));
      expect((await repository.get(id))!.messages, hasLength(1));
      final draft = container.read(chatProvider(id)).value!.messages.last;
      expect(draft.content, '自动回复');
      expect(draft.state, MessageState.incomplete);
      repository.failSave = false;
      await chat.generateReply(regenerateMessageId: reply.retryMessageId);
      final saved = (await repository.get(id))!;
      expect(saved.messages, hasLength(2));
      expect(saved.history.nodes[draft.id]!.content, '自动回复');
      expect(saved.messages.last.id, isNot(draft.id));
      expect(saved.messages.last.state, MessageState.complete);
    },
  );

  test(
    'writable builtin is expanded once and stays fixed while a stream is running',
    () async {
      final presets = container.read(presetsProvider.notifier);
      final preset = await presets.resolve(PresetKind.assistant);
      await presets.save(
        preset.copyWith(
          entries: const [
            TextPromptEntry(id: 'first', name: '一', content: '开头 {{char}}'),
            HistoryPromptEntry(id: 'history', name: '历史'),
            TextPromptEntry(
              id: 'last',
              name: '末',
              role: PromptRole.user,
              content: '结尾 {{prompt}}',
            ),
          ],
        ),
      );
      final source = StreamController<Uint8List>();
      addTearDown(source.close);
      adapter = FakeAdapter((_) => liveBody(source));
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('问题 {{char}}');
      final generation = chat.generateReply();
      await until(() => adapter.requests.isNotEmpty);
      await presets.save(
        preset.copyWith(
          entries: const [
            TextPromptEntry(id: 'changed', name: '改', content: '修改后的预设'),
          ],
        ),
      );
      source.add(
        wire(sse(deepChunk(text: '回复', finish: 'stop')) + 'data: [DONE]\n\n'),
      );
      await generation;
      final request = adapter.requests.single.data as Map;
      expect((request['messages'] as List).map((m) => m['content']), [
        '开头 助手',
        '问题 {{char}}',
        '结尾 角色提示词',
      ]);
      expect(container.read(chatReplyProvider(id)).error, isNull);
      expect(
        (await presets.resolve(PresetKind.assistant)).entries.single.id,
        'changed',
      );
    },
  );

  test(
    'corrupt builtin reports a resettable error without making a request',
    () async {
      await (await container.read(jsonFileStoreProvider.future)).write(
        'presets',
        'builtin_assistant',
        {'id': 'builtin_assistant', 'name': '坏'},
        schemaVersion: 99,
      );
      await container.read(presetsProvider.notifier).reload();
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('保留问题');
      await chat.generateReply();
      expect(container.read(chatReplyProvider(id)).error, contains('请在设置中重置'));
      expect(adapter.requests, isEmpty);
      expect((await repository.get(id))!.messages.single.content, '保留问题');
    },
  );

  test(
    'multiple calls and silent rounds form one node and replay without re-execution',
    () async {
      adapter = FakeAdapter(
        (_) => switch (adapter.requests.length) {
          1 => toolBody([
            toolCall('mkdir', 'create_directory', {'path': 'novel'}),
            toolCall('write', 'write_file', {
              'path': 'novel/chapter.md',
              'text': '初稿',
            }, index: 1),
          ], reasoning: '先建立目录'),
          2 => toolBody([
            toolCall('read', 'read_file', {'path': 'novel/chapter.md'}),
          ]),
          _ => sseBody(
            sse(deepChunk(text: '已完成', finish: 'stop')) + 'data: [DONE]\n\n',
          ),
        },
      );
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('写一章');
      await chat.generateReply();
      expect(container.read(chatReplyProvider(id)).error, isNull);
      final saved = (await repository.get(id))!;
      expect(saved.messages, hasLength(2));
      final message = saved.messages.last;
      final rounds = message.parts.whereType<MessageToolRoundPart>().toList();
      expect(rounds, hasLength(2));
      expect(rounds[0].calls, hasLength(2));
      expect(
        rounds
            .expand((r) => r.executions)
            .every((e) => e.state == ToolExecutionState.succeeded),
        isTrue,
      );
      expect(message.state, MessageState.complete);
      expect(message.text, '已完成');
      final workspace = await container.read(
        workspaceRepositoryProvider.future,
      );
      expect((await workspace.readText('novel/chapter.md')).text, '初稿');
      final second = (adapter.requests[1].data as Map)['messages'] as List;
      expect(second.sublist(second.length - 3).map((m) => m['role']), [
        'assistant',
        'tool',
        'tool',
      ]);
      expect(second[second.length - 3]['reasoning_content'], '先建立目录');
      final third = (adapter.requests[2].data as Map)['messages'] as List;
      expect(third.where((m) => m['tool_calls'] != null), hasLength(2));
      await chat.send('接着聊');
      await chat.generateReply();
      expect(container.read(chatReplyProvider(id)).error, isNull);
      expect(adapter.requests, hasLength(4));
      final replay = (adapter.requests.last.data as Map)['messages'] as List;
      expect(replay.where((m) => m['tool_calls'] != null), hasLength(2));
      expect(replay.where((m) => m['role'] == 'tool'), hasLength(3));
      await chat.moveTo(saved.messages.first.id);
      expect((await repository.get(id))!.messages, hasLength(1));
      expect((await workspace.readText('novel/chapter.md')).text, '初稿');
      await chat.moveTo(message.id);
      expect(
        (await repository.get(
          id,
        ))!.messages.last.parts.whereType<MessageToolRoundPart>(),
        hasLength(2),
      );
    },
  );

  test(
    'permissions are checked after the call is saved and refreshed for the next request',
    () async {
      var revoked = false;
      repository.beforeSave = (conversation) async {
        if (revoked || conversation.messages.isEmpty) return;
        final rounds =
            conversation.messages.last.parts.whereType<MessageToolRoundPart>();
        if (rounds.isNotEmpty &&
            rounds.last.executions.single.state == ToolExecutionState.running) {
          revoked = true;
          await container
              .read(charactersProvider.notifier)
              .setToolPermissions(character.id, ToolPermissions.none());
        }
      };
      adapter = FakeAdapter(
        (_) =>
            adapter.requests.length == 1
                ? toolBody([
                  toolCall('write', 'write_file', {
                    'path': 'denied.md',
                    'text': '禁止',
                  }),
                ])
                : sseBody(
                  sse(deepChunk(text: '权限不足', finish: 'stop')) +
                      'data: [DONE]\n\n',
                ),
      );
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('写文件');
      await chat.generateReply();
      expect(container.read(chatReplyProvider(id)).error, isNull);
      final round =
          (await repository.get(
            id,
          ))!.messages.last.parts.whereType<MessageToolRoundPart>().single;
      expect(round.executions.single.state, ToolExecutionState.failed);
      expect(round.executions.single.output, contains('permission_denied'));
      expect((adapter.requests.first.data as Map)['tools'], hasLength(6));
      expect((adapter.requests.last.data as Map).containsKey('tools'), isFalse);
      final workspace = await container.read(
        workspaceRepositoryProvider.future,
      );
      await expectLater(workspace.readText('denied.md'), throwsA(anything));
    },
  );

  test(
    'stopping between calls keeps the committed result and never starts the next call',
    () async {
      final chat = container.read(chatProvider(id).notifier);
      repository.beforeSave = (conversation) async {
        final rounds =
            conversation.messages.last.parts.whereType<MessageToolRoundPart>();
        if (rounds.isNotEmpty && rounds.last.executions.first.finished)
          chat.stopReply();
      };
      adapter = FakeAdapter(
        (_) => toolBody([
          toolCall('one', 'write_file', {'path': 'one.md', 'text': '保留'}),
          toolCall('two', 'write_file', {
            'path': 'two.md',
            'text': '不执行',
          }, index: 1),
        ]),
      );
      await chat.send('写两个文件');
      await chat.generateReply();
      expect(container.read(chatReplyProvider(id)).error, contains('停止'));
      final saved = (await repository.get(id))!;
      expect(saved.messages.last.state, MessageState.incomplete);
      final round =
          saved.messages.last.parts.whereType<MessageToolRoundPart>().single;
      expect(round.executions.map((e) => e.state), [
        ToolExecutionState.succeeded,
        ToolExecutionState.pending,
      ]);
      final workspace = await container.read(
        workspaceRepositoryProvider.future,
      );
      expect((await workspace.readText('one.md')).text, '保留');
      await expectLater(workspace.readText('two.md'), throwsA(anything));
      expect(adapter.requests, hasLength(1));
    },
  );

  test(
    'a complete-looking streaming argument is never executed before the terminal result',
    () async {
      final source = StreamController<Uint8List>();
      addTearDown(source.close);
      adapter = FakeAdapter((_) => liveBody(source));
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('写文件');
      final generation = chat.generateReply();
      await until(() => adapter.requests.isNotEmpty);
      source.add(
        wire(
          sse(
            deepChunk(
              calls: [
                toolCall('partial', 'write_file', {
                  'path': 'partial.md',
                  'text': '不执行',
                }),
              ],
            ),
          ),
        ),
      );
      await until(
        () =>
            container
                .read(chatProvider(id))
                .value!
                .messages
                .last
                .parts
                .whereType<MessageToolRoundPart>()
                .isNotEmpty,
      );
      chat.stopReply();
      await generation;
      final round =
          (await repository.get(
            id,
          ))!.messages.last.parts.whereType<MessageToolRoundPart>().single;
      expect(round.calls.single.isComplete, isFalse);
      expect(round.executions.single.state, ToolExecutionState.pending);
      final workspace = await container.read(
        workspaceRepositoryProvider.future,
      );
      await expectLater(workspace.readText('partial.md'), throwsA(anything));
    },
  );

  test(
    'save failure before execution prevents writes; failure after writes leaves an uncertain disk record',
    () async {
      final chat = container.read(chatProvider(id).notifier);
      var afterExecution = false;
      repository.beforeSave = (conversation) async {
        final rounds =
            conversation.messages.last.parts.whereType<MessageToolRoundPart>();
        if (rounds.isEmpty) return;
        final execution = rounds.last.executions.single;
        if ((!afterExecution &&
                execution.state == ToolExecutionState.running) ||
            (afterExecution && execution.finished))
          repository.failSave = true;
      };
      adapter = FakeAdapter(
        (_) => toolBody([
          toolCall('write-${adapter.requests.length}', 'write_file', {
            'path': 'draft.md',
            'text': '已写入',
          }),
        ]),
      );
      await chat.send('写草稿');
      await chat.generateReply();
      expect(container.read(chatReplyProvider(id)).error, isNotNull);
      final workspace = await container.read(
        workspaceRepositoryProvider.future,
      );
      await expectLater(workspace.readText('draft.md'), throwsA(anything));
      repository.failSave = false;
      afterExecution = true;
      await chat.generateReply(
        regenerateMessageId:
            container.read(chatReplyProvider(id)).retryMessageId,
      );
      expect(container.read(chatReplyProvider(id)).error, isNotNull);
      expect((await workspace.readText('draft.md')).text, '已写入');
      final disk =
          (await repository.get(
            id,
          ))!.messages.last.parts.whereType<MessageToolRoundPart>().single;
      expect(disk.executions.single.state, ToolExecutionState.uncertain);
      final memory =
          container
              .read(chatProvider(id))
              .value!
              .messages
              .last
              .parts
              .whereType<MessageToolRoundPart>()
              .single;
      expect(memory.executions.single.state, ToolExecutionState.succeeded);
      repository.beforeSave = null;
      repository.failSave = false;
      await chat.reload();
      expect(adapter.requests, hasLength(2));
      expect(
        container
            .read(chatProvider(id))
            .value!
            .messages
            .last
            .parts
            .whereType<MessageToolRoundPart>()
            .single
            .executions
            .single
            .state,
        ToolExecutionState.uncertain,
      );
    },
  );

  test('the eleventh calling round is retained but not executed', () async {
    adapter = FakeAdapter(
      (_) => toolBody([
        toolCall('call-${adapter.requests.length}', 'list_files', {
          'path': '.',
        }),
      ]),
    );
    final chat = container.read(chatProvider(id).notifier);
    await chat.send('一直调用');
    await chat.generateReply();
    expect(container.read(chatReplyProvider(id)).error, contains('10 轮'));
    final saved = (await repository.get(id))!;
    expect(saved.messages.last.state, MessageState.incomplete);
    final rounds =
        saved.messages.last.parts.whereType<MessageToolRoundPart>().toList();
    expect(rounds, hasLength(11));
    expect(rounds.take(10).every((r) => r.complete), isTrue);
    expect(rounds.last.executions.single.state, ToolExecutionState.pending);
    expect(adapter.requests, hasLength(11));
  });

  test(
    'roleplay never advertises tools or executes an unsolicited call',
    () async {
      await container
          .read(charactersProvider.notifier)
          .save(RoleplayCharacter(id: 'role', name: '角色'));
      final otherId =
          (await container
              .read(conversationsProvider.notifier)
              .createDirect('角色对话', characterId: 'role')).id;
      final listener = container.listen(chatProvider(otherId), (_, __) {});
      addTearDown(listener.close);
      container.listen(chatReplyProvider(otherId), (_, __) {});
      await container.read(chatProvider(otherId).future);
      adapter = FakeAdapter(
        (_) => toolBody([
          toolCall('forged', 'write_file', {'path': 'role.md', 'text': '禁止'}),
        ]),
      );
      final chat = container.read(chatProvider(otherId).notifier);
      await chat.send('问题');
      await chat.generateReply();
      expect(
        (adapter.requests.single.data as Map).containsKey('tools'),
        isFalse,
      );
      expect(
        container.read(chatReplyProvider(otherId)).error,
        contains('不能调用工具'),
      );
      final workspace = await container.read(
        workspaceRepositoryProvider.future,
      );
      await expectLater(workspace.readText('role.md'), throwsA(anything));
    },
  );

  test(
    'OpenAI Responses keeps reasoning replay and function outputs inside one reply',
    () async {
      await container
          .read(providersProvider.notifier)
          .setKey('builtin_openai', 'test-key');
      await container
          .read(settingsProvider.notifier)
          .setModel(
            ModelPurpose.chat,
            ModelRef(providerId: 'builtin_openai', modelId: 'gpt-4.1'),
          );
      adapter = FakeAdapter(
        (_) => sseBody(
          sse({
            'type': 'response.completed',
            'response': openResponse(
              output:
                  adapter.requests.length == 1
                      ? [
                        {
                          'type': 'reasoning',
                          'id': 'rs',
                          'summary': [],
                          'encrypted_content': 'opaque-replay',
                        },
                        {
                          'type': 'function_call',
                          'id': 'fc',
                          'call_id': 'open-call',
                          'name': 'list_files',
                          'arguments': '{"path":"."}',
                          'status': 'completed',
                        },
                      ]
                      : null,
            ),
          }),
        ),
      );
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('列出文件');
      await chat.generateReply();
      expect(container.read(chatReplyProvider(id)).error, isNull);
      final input = (adapter.requests.last.data as Map)['input'] as List;
      expect(
        input
            .where((p) => p['type'] == 'reasoning')
            .single['encrypted_content'],
        'opaque-replay',
      );
      expect(
        input
            .where((p) => p['type'] == 'function_call_output')
            .single['call_id'],
        'open-call',
      );
      expect((await repository.get(id))!.messages, hasLength(2));
    },
  );

  test(
    'compatible Chat Completions runs tools while retaining reasoning only for display',
    () async {
      final providerId = await container
          .read(providersProvider.notifier)
          .saveCustom(
            name: '兼容接口',
            baseUrl: 'https://example.com/v1',
            apiKey: 'test-key',
          );
      await container
          .read(settingsProvider.notifier)
          .setModel(
            ModelPurpose.chat,
            ModelRef(providerId: providerId, modelId: 'model'),
          );
      adapter = FakeAdapter(
        (_) =>
            adapter.requests.length == 1
                ? toolBody([
                  toolCall('compatible', 'list_files', {'path': '.'}),
                ], reasoning: '兼容接口推理')
                : sseBody(
                  sse(deepChunk(text: '完成', finish: 'stop')) +
                      'data: [DONE]\n\n',
                ),
      );
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('列出文件');
      await chat.generateReply();
      expect(container.read(chatReplyProvider(id)).error, isNull);
      final messages = (adapter.requests.last.data as Map)['messages'] as List;
      expect(
        messages
            .where((m) => m['tool_calls'] != null)
            .single
            .containsKey('reasoning_content'),
        isFalse,
      );
      expect(
        messages.where((m) => m['role'] == 'tool').single['tool_call_id'],
        'compatible',
      );
      final round =
          (await repository.get(
            id,
          ))!.messages.last.parts.whereType<MessageToolRoundPart>().single;
      expect(
        round.response.parts.whereType<ReasoningPart>().single.text,
        '兼容接口推理',
      );
      expect(round.executions.single.state, ToolExecutionState.succeeded);
    },
  );

  test(
    'missing configuration preserves the sent user message and reports a separate reply error',
    () async {
      await container
          .read(providersProvider.notifier)
          .clearKey('builtin_deepseek');
      final chat = container.read(chatProvider(id).notifier);
      await chat.sendAndReply('仍应保存');
      await until(() => !container.read(chatReplyProvider(id)).running);
      expect((await repository.get(id))!.messages.single.content, '仍应保存');
      expect(container.read(chatReplyProvider(id)).error, contains('API Key'));
      expect(adapter.requests, isEmpty);
    },
  );

  test(
    'ComfyUI tool round persists generated images and replays its result without resubmitting',
    () async {
      final backend = comfyBackend;
      await container
          .read(comfySettingsProvider.notifier)
          .setBaseUrl('http://localhost:8188');
      await container
          .read(comfyWorkflowsProvider.notifier)
          .save(testComfyWorkflow());
      adapter = FakeAdapter(
        (_) =>
            adapter.requests.length == 1
                ? toolBody([
                  toolCall('paint', 'comfy_text_to_image', {
                    'workflowId': 'text',
                    'prompt': '山间小屋',
                  }),
                ])
                : sseBody(
                  sse(deepChunk(text: '已生成', finish: 'stop')) +
                      'data: [DONE]\n\n',
                ),
      );
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('画一张图');
      await chat.generateReply();
      expect(container.read(chatReplyProvider(id)).error, isNull);
      final message = (await repository.get(id))!.messages.last;
      expect(message.attachmentIds, isEmpty);
      final round = message.parts.whereType<MessageToolRoundPart>().single;
      expect(round.executions.single.state, ToolExecutionState.succeeded);
      final refs = ComfyTools.resultReferences(
        round.calls.single.name,
        round.executions.single,
      );
      expect(refs, hasLength(1));
      expect(
        (await (await container.read(
          attachmentRepositoryProvider.future,
        )).read(AttachmentPurpose.messages, refs.single)).bytes,
        testPng,
      );
      expect(message.text, '已生成');
      expect(backend.submissions, 1);
      final tools = (adapter.requests.first.data as Map)['tools'] as List;
      expect(
        tools.any((t) => t['function']['name'] == 'comfy_text_to_image'),
        true,
      );
      final replay = buildChatContext(
        conversation: (await repository.get(id))!,
        characters: {'assistant': character},
        preset: Preset.builtIn(PresetKind.assistant),
      );
      expect(replay.any((m) => m.parts.any((p) => p is ToolResultPart)), true);
      expect(backend.submissions, 1);
    },
  );

  test(
    'side ComfyUI results stay in memory and are discarded on close',
    () async {
      await container
          .read(comfySettingsProvider.notifier)
          .setBaseUrl('http://localhost:8188');
      await container
          .read(comfyWorkflowsProvider.notifier)
          .save(testComfyWorkflow());
      adapter = FakeAdapter(
        (_) =>
            adapter.requests.length == 1
                ? toolBody([
                  toolCall('paint', 'comfy_text_to_image', {
                    'workflowId': 'text',
                    'prompt': '山间小屋',
                  }),
                ])
                : sseBody(
                  sse(deepChunk(text: '已生成', finish: 'stop')) +
                      'data: [DONE]\n\n',
                ),
      );
      final side = await container.read(sideChatsProvider.notifier).open(id);
      await container.read(chatProvider(side).notifier).sendAndReply('画一张图');
      await until(() => !container.read(chatReplyProvider(side)).running);
      expect(container.read(chatReplyProvider(side)).error, isNull);
      final message =
          container.read(chatProvider(side)).requireValue!.messages.last;
      final round = message.parts.whereType<MessageToolRoundPart>().single;
      final reference =
          ComfyTools.resultReferences(
            round.calls.single.name,
            round.executions.single,
          ).single;
      expect(
        (await container.read(chatImagesProvider).read(reference)).bytes,
        testPng,
      );
      await expectLater(
        (await container.read(
          attachmentRepositoryProvider.future,
        )).read(AttachmentPurpose.messages, reference),
        throwsA(anything),
      );
      await container.read(sideChatsProvider.notifier).close(id);
      await expectLater(
        container.read(chatImagesProvider).read(reference),
        throwsA(anything),
      );
      expect(await repository.get(side), isNull);
    },
  );
}
