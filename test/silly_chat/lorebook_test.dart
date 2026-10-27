import 'package:flutter_example/silly-chat/models/chat_group.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter_example/silly-chat/api/chat_message.dart' as api;
import 'package:flutter_example/silly-chat/models/app_settings.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/lorebook.dart';
import 'package:flutter_example/silly-chat/models/lorebook_evaluation.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/models/preset.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/lorebook_context.dart';
import 'package:flutter_example/silly-chat/notifiers/lorebook_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/settings_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/repositories/entity_repository.dart';
import 'package:flutter_example/silly-chat/repositories/lorebook_repository.dart';
import 'package:flutter_example/silly-chat/repositories/preset_repository.dart';
import 'package:flutter_example/silly-chat/repositories/settings_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final time = DateTime.utc(2026, 10, 22);
final referenceRules =
    (Preset.builtIn(PresetKind.assistant).entries.first as TextPromptEntry)
        .content;
LorebookEntry entry(
  String id, {
  LorebookPosition? position,
  bool enabled = true,
  PromptRole role = PromptRole.system,
  String? content,
}) => LorebookEntry(
  id: id,
  name: id,
  content: content ?? id,
  position: position ?? SlotPosition('before_character'),
  enabled: enabled,
  role: role,
);
Message message(String id, {bool reply = false, bool complete = true}) =>
    Message(
      id: id,
      sender: reply ? const CharacterSender('a') : const UserSender(),
      createdAt: time,
      content: id,
      state: complete ? MessageState.complete : MessageState.incomplete,
    );
DirectConversation conversation({
  List<Message> messages = const [],
  List<String> ids = const [],
}) => DirectConversation(
  id: 'chat',
  name: '聊天',
  characterId: 'a',
  createdAt: time,
  updatedAt: time,
  messages: messages,
  lorebookIds: ids,
);

class FailingLorebookRepository extends LorebookRepository {
  FailingLorebookRepository(super.store);
  bool failSave = false;
  @override
  Future<void> save(Lorebook entity) async {
    if (failSave) throw const FileSystemException('保存失败');
    await super.save(entity);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'models round-trip, freeze input and reject invalid positions/references',
    () {
      final entries = [
        entry('s'),
        entry('d', position: HistoryDepthPosition(2)),
      ];
      final book = Lorebook(id: 'book', name: '书', entries: entries);
      entries.clear();
      expect(Lorebook.fromJson(book.toJson()).toJson(), book.toJson());
      expect(book.entries, hasLength(2));
      expect(() => book.entries.clear(), throwsUnsupportedError);
      expect(
        () => Lorebook(id: 'b', name: '书', entries: [entry('x'), entry('x')]),
        throwsFormatException,
      );
      expect(() => SlotPosition(' '), throwsFormatException);
      expect(() => HistoryDepthPosition(-1), throwsFormatException);
      expect(
        () => LorebookPosition.fromJson({'type': 'future'}),
        throwsFormatException,
      );
      final ids = ['book'];
      final character = AssistantCharacter(
        id: 'a',
        name: '甲',
        lorebookIds: ids,
      );
      final settings = AppSettings(globalLorebookIds: ids);
      final chat = conversation(ids: ids);
      ids.clear();
      expect(character.copyWith(name: '改名').lorebookIds, ['book']);
      expect(Character.fromJson(character.toJson()).lorebookIds, ['book']);
      expect(
        AppSettings.fromJson(settings.copyWith().toJson()).globalLorebookIds,
        ['book'],
      );
      expect(Conversation.fromJson(chat.copyWith().toJson()).lorebookIds, [
        'book',
      ]);
      expect(() => character.lorebookIds.clear(), throwsUnsupportedError);
      expect(() => conversation(ids: ['b', 'b']), throwsFormatException);
      expect(() => AppSettings(globalLorebookIds: ['']), throwsFormatException);
      expect(
        () => Preset(
          id: 'p',
          name: '预设',
          entries: const [
            LorebookSlotPromptEntry(id: '1', name: '一', slotKey: 'same'),
            LorebookSlotPromptEntry(
              id: '2',
              name: '二',
              slotKey: 'same',
              enabled: false,
            ),
          ],
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'activation is an ordered union for the reply character with all reasons',
    () async {
      final a = AssistantCharacter(
        id: 'a',
        name: '甲',
        lorebookIds: ['shared', 'a-only'],
      );
      final b = RoleplayCharacter(id: 'b', name: '乙', lorebookIds: ['b-only']);
      final group = GroupConversation(
        id: 'g',
        name: '群',
        createdAt: time,
        updatedAt: time,
        groupId: 'group-definition',
        lorebookIds: ['shared', 'chat'],
      );
      final result = await buildLorebookChatContext(
        group: ChatGroup(
          id: 'group-definition',
          name: '群',
          memberCharacterIds: ['a', 'b', 'gone'],
        ),
        conversation: group,
        characters: {'a': a, 'b': b},
        replyCharacterId: 'a',
        globalLorebookIds: ['global', 'shared'],
        lorebooks: EntityCollection([
          for (final id in ['global', 'shared', 'a-only', 'b-only', 'chat'])
            Lorebook(id: id, name: id, entries: [entry(id)]),
        ]),
      );
      expect(result.lorebookSources.keys, [
        'global',
        'shared',
        'a-only',
        'chat',
      ]);
      expect(
        result.lorebookSources['shared'],
        LorebookActivationSource.values.toSet(),
      );
      expect(result.messages.skip(1).take(4).map((m) => m.text), [
        'global',
        'shared',
        'a-only',
        'chat',
      ]);
      expect(result.messages.map((m) => m.text), isNot(contains('b-only')));
      expect(
        () => result.lorebookSources['shared']!.clear(),
        throwsUnsupportedError,
      );
      final unbound = resolveLorebookSources(
        globalIds: ['shared'],
        character: a,
        conversation: group.copyWith(lorebookIds: []),
      );
      expect(unbound['shared'], {
        LorebookActivationSource.global,
        LorebookActivationSource.character,
      });
    },
  );

  test(
    'slots and depth use original complete history, preserve roles and literal content',
    () async {
      final chat = conversation(
        messages: [
          message('A'),
          message('partial', complete: false),
          message('B', reply: true),
          message('C'),
        ],
      );
      final result = await buildLorebookChatContext(
        group: ChatGroup(
          id: 'group-definition',
          name: '群',
          memberCharacterIds: ['a', 'b', 'gone'],
        ),
        conversation: chat,
        characters: {'a': AssistantCharacter(id: 'a', name: '甲', prompt: '角色')},
        globalLorebookIds: ['book'],
        lorebooks: EntityCollection([
          Lorebook(
            id: 'book',
            name: '书',
            entries: [
              entry('slot', content: '{{char}}', role: PromptRole.user),
              entry('off', enabled: false),
              entry('deep', position: HistoryDepthPosition(99)),
              entry('X', position: HistoryDepthPosition(1)),
              entry(
                'Y',
                position: HistoryDepthPosition(1),
                role: PromptRole.assistant,
              ),
              entry('tail', position: HistoryDepthPosition(0)),
              entry('after', position: SlotPosition('after_character')),
            ],
          ),
        ]),
      );
      expect(result.messages.map((m) => m.text), [
        referenceRules,
        '{{char}}',
        '角色',
        'after',
        '用户名称：我\n用户简介：',
        'deep',
        'A',
        'B',
        'X',
        'Y',
        'C',
        'tail',
      ]);
      expect(result.messages.first.role, api.ChatRole.system);
      expect(result.messages[1].role, api.ChatRole.user);
      expect(result.messages[9].role, api.ChatRole.assistant);
      expect(result.diagnostics, isEmpty);
      expect(chat.messages.map((m) => m.content), ['A', 'partial', 'B', 'C']);
      final empty = await buildLorebookChatContext(
        group: ChatGroup(
          id: 'group-definition',
          name: '群',
          memberCharacterIds: ['a', 'b', 'gone'],
        ),
        conversation: conversation(),
        characters: {'a': AssistantCharacter(id: 'a', name: '甲')},
        globalLorebookIds: ['b'],
        lorebooks: EntityCollection([
          Lorebook(
            id: 'b',
            name: '书',
            entries: [
              entry('0', position: HistoryDepthPosition(0)),
              entry('5', position: HistoryDepthPosition(5)),
            ],
          ),
        ]),
      );
      expect(empty.messages.map((m) => m.text), [
        referenceRules,
        '用户名称：我\n用户简介：',
        '0',
        '5',
      ]);
    },
  );

  test(
    'async evaluator sees truncated history and immutable request snapshots',
    () async {
      final started = Completer<LorebookEvaluationContext>();
      final release = Completer<void>();
      final a = AssistantCharacter(id: 'a', name: '甲', prompt: '原设定');
      final characters = {'a': a};
      final resultFuture = buildLorebookChatContext(
        group: ChatGroup(
          id: 'group-definition',
          name: '群',
          memberCharacterIds: ['a', 'b', 'gone'],
        ),
        conversation: conversation(
          messages: [
            message('A'),
            message('half', complete: false),
            message('old', reply: true),
            message('later'),
          ],
        ),
        characters: characters,
        regenerateMessageId: 'old',
        globalLorebookIds: ['b'],
        lorebooks: EntityCollection([
          Lorebook(
            id: 'b',
            name: '书',
            entries: [entry('tail', position: HistoryDepthPosition(0))],
          ),
        ]),
        evaluate: ({required books, required context}) async {
          started.complete(context);
          expect(() => books.clear(), throwsUnsupportedError);
          await release.future;
          return evaluateLorebookEntries(books: books, context: context);
        },
      );
      final context = await started.future;
      expect(context.history.map((m) => m.id), ['A']);
      expect(context.replyCharacterId, 'a');
      expect(() => context.history.clear(), throwsUnsupportedError);
      characters.clear();
      release.complete();
      expect((await resultFuture).messages.map((m) => m.text), [
        referenceRules,
        '原设定',
        '用户名称：我\n用户简介：',
        'A',
        'tail',
      ]);
    },
  );

  test(
    'missing books, empty entries and unavailable positions produce diagnostics',
    () async {
      final result = await buildLorebookChatContext(
        group: ChatGroup(
          id: 'group-definition',
          name: '群',
          memberCharacterIds: ['a', 'b', 'gone'],
        ),
        conversation: conversation(),
        characters: {'a': AssistantCharacter(id: 'a', name: '甲')},
        globalLorebookIds: ['missing', 'book'],
        preset: Preset(
          id: 'p',
          name: '预设',
          entries: const [
            LorebookSlotPromptEntry(
              id: 'slot',
              name: '槽',
              slotKey: 'disabled',
              enabled: false,
            ),
            HistoryPromptEntry(id: 'history', name: '历史', enabled: false),
          ],
        ),
        lorebooks: EntityCollection([
          Lorebook(
            id: 'book',
            name: '书',
            entries: [
              entry('no-slot'),
              entry('disabled-slot', position: SlotPosition('disabled')),
              entry('no-history', position: HistoryDepthPosition(0)),
              entry('blank', content: ' '),
            ],
          ),
        ]),
      );
      expect(result.messages, isEmpty);
      expect(result.diagnostics, hasLength(5));
      expect(result.diagnostics.first.lorebookId, 'missing');
      expect(
        result.diagnostics.map((d) => d.reason).join(),
        contains('未展开聊天历史'),
      );
    },
  );

  test('only a referenced corrupt book blocks context construction', () async {
    final collection = EntityCollection<Lorebook>([], [
      EntityLoadIssue('bad', const FormatException('损坏'), StackTrace.current),
    ]);
    Future<dynamic> build(List<String> ids) => buildLorebookChatContext(
      group: ChatGroup(
        id: 'group-definition',
        name: '群',
        memberCharacterIds: ['a', 'b', 'gone'],
      ),
      conversation: conversation(),
      characters: {'a': AssistantCharacter(id: 'a', name: '甲')},
      lorebooks: collection,
      globalLorebookIds: ids,
    );
    expect((await build([])).messages.map((m) => m.text), [
      referenceRules,
      '用户名称：我\n用户简介：',
    ]);
    await expectLater(
      build(['bad']),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', contains('bad')),
      ),
    );
  });

  group('persistence and mutations', () {
    late Directory directory;
    late JsonFileStore store;
    late ProviderContainer container;
    late FailingLorebookRepository repository;
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('silly-chat-lorebook-');
      store = JsonFileStore(directory);
      repository = FailingLorebookRepository(store);
      container = ProviderContainer(
        overrides: [
          dataDirectoryProvider.overrideWith((ref) async => directory),
          cacheDirectoryProvider.overrideWith(
            (ref) async => Directory('${directory.path}/cache'),
          ),
          lorebookRepositoryProvider.overrideWith((ref) async => repository),
        ],
        retry: (_, __) => null,
      );
    });
    tearDown(() async {
      container.dispose();
      await directory.delete(recursive: true);
    });

    test(
      'queued entry edits persist order, failures propagate, deletion leaves references',
      () async {
        final books = container.read(lorebooksProvider.notifier);
        final book = await books.create('书');
        final entries = await Future.wait([
          books.createEntry(book.id, '一'),
          books.createEntry(book.id, '二'),
        ]);
        await books.saveEntry(
          book.id,
          entries[0].copyWith(content: '正文', enabled: false),
        );
        await books.moveEntry(book.id, entries[1].id, 0);
        expect((await repository.get(book.id))!.entries.map((e) => e.name), [
          '二',
          '一',
        ]);
        repository.failSave = true;
        await expectLater(
          books.deleteEntry(book.id, entries[0].id),
          throwsA(isA<FileSystemException>()),
        );
        expect(
          container.read(lorebooksProvider).requireValue.items.single.entries,
          hasLength(2),
        );
        repository.failSave = false;
        await books.deleteEntry(book.id, entries[0].id);
        final character = await container
            .read(charactersProvider.notifier)
            .createAssistant('甲');
        await container.read(charactersProvider.notifier).setLorebookIds(
          character.id,
          [book.id],
        );
        await container.read(settingsProvider.notifier).setGlobalLorebookIds([
          book.id,
        ]);
        final chat = await container
            .read(conversationsProvider.notifier)
            .createDirect('会话', characterId: character.id);
        final subscription = container.listen(
          chatProvider(chat.id),
          (_, __) {},
        );
        addTearDown(subscription.close);
        await container.read(chatProvider(chat.id).notifier).setLorebookIds([
          book.id,
        ]);
        await books.delete(book.id);
        expect(
          (await CharacterRepository(store).get(character.id))!.lorebookIds,
          [book.id],
        );
        expect((await SettingsRepository(store).load()).globalLorebookIds, [
          book.id,
        ]);
        final chats = await container.read(
          conversationRepositoryProvider.future,
        );
        expect((await chats.get(chat.id))!.lorebookIds, [book.id]);
        expect(await repository.get(book.id), isNull);
      },
    );

    test(
      'known versions migrate in memory, current versions round-trip and unknown files survive',
      () async {
        await store.write('lorebooks', 'legacy', {
          'id': 'legacy',
          'name': '骨架',
        });
        final legacyFile = File('${directory.path}/lorebooks/legacy.json');
        final original = await legacyFile.readAsString();
        final migrated = (await repository.get('legacy'))!;
        expect(migrated.entries, isEmpty);
        expect(await legacyFile.readAsString(), original);
        await repository.save(migrated.copyWith(entries: [entry('e')]));
        expect(
          (await store.read(
            'lorebooks',
            'legacy',
            supportedVersions: {2},
          ))!['schemaVersion'],
          2,
        );
        await store.write('lorebooks', 'future', {
          'id': 'future',
          'name': '未知',
        }, schemaVersion: 99);
        final unknown = File('${directory.path}/lorebooks/future.json');
        final unknownText = await unknown.readAsString();
        final collection = await repository.list();
        expect(collection.items.single.entries.single.content, 'e');
        expect(collection.issues.single.id, 'future');
        expect(await unknown.readAsString(), unknownText);
        await store.write('characters', 'a', {
          'id': 'a',
          'name': '助手',
          'kind': 'assistant',
        }, schemaVersion: 2);
        final characters = CharacterRepository(store);
        final a = (await characters.get('a'))!;
        expect(a.lorebookIds, isEmpty);
        await characters.save(a.copyWith(lorebookIds: ['legacy']));
        expect((await characters.get('a'))!.lorebookIds, ['legacy']);
        await store.write(
          'conversations',
          'chat',
          conversation().toJson(),
          schemaVersion: 6,
        );
        final chats = await container.read(
          conversationRepositoryProvider.future,
        );
        expect((await chats.get('chat'))!.lorebookIds, isEmpty);
        await store.write('settings', 'app', {
          'themeMode': 'dark',
        }, schemaVersion: 4);
        expect(
          (await SettingsRepository(store).load()).globalLorebookIds,
          isEmpty,
        );
        final oldPreset = Preset(
          id: 'builtin_assistant',
          name: '预设',
          entries: const [
            TextPromptEntry(id: 'custom', name: '自定义', content: '原文'),
            HistoryPromptEntry(id: 'h', name: '历史'),
          ],
        );
        await store.write(
          'presets',
          oldPreset.id,
          oldPreset.toJson(),
          schemaVersion: 2,
        );
        final presets = PresetRepository(store);
        expect(
          (await presets.get(PresetKind.assistant)).entries.map((e) => e.id),
          ['custom', 'h'],
        );
        await presets.save(Preset.builtIn(PresetKind.assistant));
        expect(
          (await presets.get(
            PresetKind.assistant,
          )).entries.whereType<LorebookSlotPromptEntry>(),
          hasLength(2),
        );
      },
    );
  });
}
