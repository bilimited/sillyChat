import 'package:flutter_example/silly-chat/models/chat_group.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_example/silly-chat/api/chat_message.dart' as api;
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/models/preset.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_context.dart';
import 'package:flutter_example/silly-chat/notifiers/preset_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/preset_repository.dart';
import 'package:flutter_example/silly-chat/repositories/settings_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final time = DateTime(2026, 10, 22, 12, 34, 56);
final assistant = AssistantCharacter(
  id: 'a',
  name: '助手',
  prompt: '保持 {{char}} 原文',
);
Message message(String id, MessageSender sender, {bool complete = true}) =>
    Message(
      id: id,
      sender: sender,
      createdAt: time,
      content: id,
      state: complete ? MessageState.complete : MessageState.incomplete,
    );
DirectConversation direct(List<Message> messages) => DirectConversation(
  id: 'chat',
  name: '会话',
  characterId: 'a',
  createdAt: time,
  updatedAt: time,
  messages: messages,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'replacement is single pass, preserves unknowns and supports literal escaping',
    () {
      final result = renderPromptText(
        r'{{char}}/{{prompt}}/{{brief}}/{{missing}}/\{{char}}',
        {'char': 'A', 'prompt': '{{char}}', 'brief': ''},
      );
      expect(result.text, 'A/{{char}}//{{missing}}/{{char}}');
      expect(result.unknownVariables, {'missing'});
    },
  );

  test(
    'ordered entries preserve boundaries, disabled entries and blank results disappear',
    () {
      final preset = Preset(
        id: 'p',
        name: '编排',
        entries: const [
          TextPromptEntry(id: 's1', name: '一', content: '{{prompt}}'),
          TextPromptEntry(
            id: 's2',
            name: '二',
            content: '{{char}} {{user}} {{time}}',
          ),
          TextPromptEntry(
            id: 'off',
            name: '关',
            enabled: false,
            content: '不要发送',
          ),
          TextPromptEntry(id: 'empty', name: '空', content: '{{brief}}'),
          HistoryPromptEntry(id: 'h', name: '历史'),
          TextPromptEntry(
            id: 'tail',
            name: '尾',
            role: PromptRole.assistant,
            content: '后置',
          ),
        ],
      );
      final context = buildChatContext(
        group: ChatGroup(
          id: 'group-definition',
          name: '群',
          memberCharacterIds: ['a', 'b', 'gone'],
        ),
        conversation: direct([
          message('{{char}}', const UserSender()),
          message('历史回复', const CharacterSender('a')),
          message('半截回复', const CharacterSender('a'), complete: false),
        ]),
        characters: {'a': assistant},
        preset: preset,
        now: time,
      );
      expect(context.map((m) => m.text), [
        '保持 {{char}} 原文',
        '助手 我 2026-10-22 12:34:56',
        '{{char}}',
        '历史回复',
        '后置',
      ]);
      expect(context.map((m) => m.role), [
        api.ChatRole.system,
        api.ChatRole.system,
        api.ChatRole.user,
        api.ChatRole.assistant,
        api.ChatRole.assistant,
      ]);
      expect(() => context.clear(), throwsUnsupportedError);
      final disabled = preset.copyWith(
        entries: preset.entries.map(
          (e) => e is HistoryPromptEntry ? e.copyWith(enabled: false) : e,
        ),
      );
      expect(
        buildChatContext(
          group: ChatGroup(
            id: 'group-definition',
            name: '群',
            memberCharacterIds: ['a', 'b', 'gone'],
          ),
          conversation: direct([message('隐藏', const UserSender())]),
          characters: {'a': assistant},
          preset: disabled,
        ).map((m) => m.text),
        isNot(contains('隐藏')),
      );
    },
  );

  test(
    'roleplay variables use directional relations to current members only',
    () {
      final character = RoleplayCharacter(
        id: 'a',
        name: '甲',
        brief: '简介',
        prompt: '设定',
        relations: const [
          CharacterRelation(targetCharacterId: 'b', description: '朋友'),
          CharacterRelation(targetCharacterId: 'c', description: '不在会话'),
          CharacterRelation(targetCharacterId: 'gone', description: '已删除'),
        ],
      );
      final group = GroupConversation(
        id: 'g',
        name: '群聊',
        createdAt: time,
        updatedAt: time,
        groupId: 'group-definition',
        messages: [message('问题', const UserSender())],
      );
      final context = buildChatContext(
        group: ChatGroup(
          id: 'group-definition',
          name: '群',
          memberCharacterIds: ['a', 'b', 'gone'],
        ),
        conversation: group,
        characters: {
          'a': character,
          'b': AssistantCharacter(id: 'b', name: '乙'),
          'c': AssistantCharacter(id: 'c', name: '丙'),
        },
        replyCharacterId: 'a',
        now: time,
      );
      expect(context.last.text, contains('只以 甲'));
      expect(context[1].text, contains('简介'));
      expect(context[2].text, '乙：朋友');
      expect(context.map((m) => m.text), contains(contains('[我]')));
    },
  );

  test(
    'models reject duplicate histories, ids and unknown entry kinds and freeze lists',
    () {
      final entries = <PromptEntry>[
        const HistoryPromptEntry(id: 'h', name: '历史'),
      ];
      final preset = Preset(id: 'p', name: '预设', entries: entries);
      entries.clear();
      expect(preset.entries, hasLength(1));
      expect(Preset.fromJson(preset.toJson()).toJson(), preset.toJson());
      expect(
        () => Preset(
          id: 'p',
          name: '预设',
          entries: [
            ...preset.entries,
            const HistoryPromptEntry(id: 'h2', name: '重复历史', enabled: false),
          ],
        ),
        throwsFormatException,
      );
      expect(
        () => Preset(
          id: 'p',
          name: '预设',
          entries: const [
            TextPromptEntry(id: 'same', name: '一'),
            TextPromptEntry(id: 'same', name: '二'),
          ],
        ),
        throwsFormatException,
      );
      expect(
        () => PromptEntry.fromJson({'type': 'script'}),
        throwsFormatException,
      );
    },
  );

  group('three writable builtins', () {
    late Directory directory;
    late JsonFileStore store;
    late ProviderContainer container;
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('silly-chat-preset-');
      store = JsonFileStore(directory);
      container = ProviderContainer(
        overrides: [
          dataDirectoryProvider.overrideWith((ref) async => directory),
        ],
        retry: (_, __) => null,
      );
    });
    tearDown(() async {
      container.dispose();
      await directory.delete(recursive: true);
    });

    test(
      'only the three fixed presets are exposed and other files are retained',
      () async {
        await store.write('presets', 'old_custom', {
          'id': 'old_custom',
          'name': '旧预设',
        });
        final repository = PresetRepository(store);
        final snapshot = await repository.list();
        expect(snapshot.items.map((p) => p.id), [
          'builtin_assistant',
          'builtin_roleplay',
          'builtin_group',
        ]);
        expect(snapshot.issues, isEmpty);
        expect(await store.ids('presets'), ['old_custom']);
        expect(
          () => repository.save(Preset(id: 'custom', name: '不能新建')),
          throwsFormatException,
        );
        expect(
          await File('${directory.path}/presets/old_custom.json').exists(),
          isTrue,
        );
      },
    );

    test(
      'save and reset affect only their fixed preset and persist across reloads',
      () async {
        final notifier = container.read(presetsProvider.notifier);
        final assistantDefault = Preset.builtIn(PresetKind.assistant);
        final roleplayDefault = Preset.builtIn(PresetKind.roleplay);
        final editedAssistant = assistantDefault.copyWith(
          entries: const [
            TextPromptEntry(id: 'a', name: '助手修改', content: '修改助手'),
          ],
        );
        final editedRoleplay = roleplayDefault.copyWith(
          entries: const [
            TextPromptEntry(id: 'r', name: '角色修改', content: '修改角色'),
          ],
        );
        await Future.wait([
          notifier.save(editedAssistant),
          notifier.save(editedRoleplay),
        ]);
        expect(
          (await notifier.resolve(PresetKind.assistant)).toJson(),
          editedAssistant.toJson(),
        );
        expect(
          (await notifier.resolve(PresetKind.roleplay)).toJson(),
          editedRoleplay.toJson(),
        );
        await notifier.reset(PresetKind.assistant);
        final restarted = PresetRepository(JsonFileStore(directory));
        expect(
          (await restarted.get(PresetKind.assistant)).toJson(),
          assistantDefault.toJson(),
        );
        expect(
          (await restarted.get(PresetKind.roleplay)).toJson(),
          editedRoleplay.toJson(),
        );
        expect(
          (await store.read(
            'presets',
            assistantDefault.id,
            supportedVersions: {3},
          ))!['schemaVersion'],
          3,
        );
        expect(
          await store.ids('presets'),
          unorderedEquals(['builtin_assistant', 'builtin_roleplay']),
        );
      },
    );

    test(
      'a corrupt builtin is reported alone and can be explicitly reset',
      () async {
        final file = File('${directory.path}/presets/builtin_assistant.json');
        await store.write('presets', 'builtin_assistant', {
          'id': 'builtin_assistant',
          'name': '坏',
        }, schemaVersion: 99);
        final original = await file.readAsString();
        final notifier = container.read(presetsProvider.notifier);
        final snapshot = await container.read(presetsProvider.future);
        expect(
          snapshot.items.map((p) => p.id),
          unorderedEquals(['builtin_roleplay', 'builtin_group']),
        );
        expect(snapshot.issues.single.id, 'builtin_assistant');
        await expectLater(
          notifier.resolve(PresetKind.assistant),
          throwsStateError,
        );
        expect(
          (await notifier.resolve(PresetKind.roleplay)).id,
          'builtin_roleplay',
        );
        expect(await file.readAsString(), original);
        await notifier.reset(PresetKind.assistant);
        expect(
          (await notifier.resolve(PresetKind.assistant)).toJson(),
          Preset.builtIn(PresetKind.assistant).toJson(),
        );
        expect(jsonDecode(await file.readAsString())['schemaVersion'], 3);
      },
    );

    test(
      'group preset edits and reset persist independently of character presets',
      () async {
        final notifier = container.read(presetsProvider.notifier);
        final defaults = Preset.builtIn(PresetKind.group);
        final edited = defaults.copyWith(
          entries: const [
            TextPromptEntry(
              id: 'group-only',
              name: '群规则',
              content: '{{group_prompt}} / {{char_id}}',
            ),
            HistoryPromptEntry(id: 'history', name: '历史'),
          ],
        );
        await notifier.save(edited);
        final repository = PresetRepository(store);
        expect(
          (await repository.get(PresetKind.group)).toJson(),
          edited.toJson(),
        );
        expect(
          (await repository.get(PresetKind.roleplay)).toJson(),
          Preset.builtIn(PresetKind.roleplay).toJson(),
        );
        await notifier.reset(PresetKind.group);
        expect(
          (await repository.get(PresetKind.group)).toJson(),
          defaults.toJson(),
        );
      },
    );

    test(
      'known v1 builtin migrates only on save and rejects unknown legacy fields',
      () async {
        final defaults = Preset.builtIn(PresetKind.assistant);
        await store.write('presets', defaults.id, {
          'id': defaults.id,
          'name': defaults.name,
        });
        final repository = PresetRepository(store);
        final migrated = await repository.get(PresetKind.assistant);
        expect(migrated.entries, hasLength(4));
        expect((await store.read('presets', defaults.id))!['schemaVersion'], 1);
        await repository.save(migrated);
        expect(
          (await store.read(
            'presets',
            defaults.id,
            supportedVersions: {3},
          ))!['schemaVersion'],
          3,
        );
        expect(
          () => Preset.fromLegacyJson({'id': 'x', 'name': '旧', 'prompts': []}),
          throwsFormatException,
        );
      },
    );

    test(
      'v3 settings discard obsolete selections and retain other configuration',
      () async {
        await store.write('settings', 'app', {
          'themeMode': 'dark',
          'defaultModel': {'providerId': 'provider', 'modelId': 'model'},
          'assistantPresetId': 'old_custom',
          'roleplayPresetId': 'other',
        }, schemaVersion: 3);
        final repository = SettingsRepository(store);
        final settings = await repository.load();
        expect(settings.themeMode.name, 'dark');
        expect(settings.defaultModel!.modelId, 'model');
        expect(settings.toJson().containsKey('assistantPresetId'), isFalse);
        expect(settings.toJson().containsKey('roleplayPresetId'), isFalse);
        await repository.save(settings);
        expect(
          (await store.read(
            'settings',
            'app',
            supportedVersions: {6},
          ))!['schemaVersion'],
          6,
        );
      },
    );
  });
}
