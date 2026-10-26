import 'dart:convert';
import 'dart:io';

import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('both character types round-trip through the common base', () {
    final characters = <Character>[
      AssistantCharacter(
        id: 'assistant',
        name: '助手',
        avatarId: 'avatar',
        prompt: '帮助用户',
      ),
      RoleplayCharacter(
        id: 'roleplay',
        name: '角色',
        prompt: '人物设定',
        brief: '简短介绍',
        relations: const [
          CharacterRelation(targetCharacterId: 'assistant', description: '朋友'),
        ],
      ),
    ];
    for (final character in characters) {
      final restored = Character.fromJson(
        jsonDecode(jsonEncode(character.toJson())) as Map<String, dynamic>,
      );
      expect(restored.runtimeType, character.runtimeType);
      expect(restored.kind, character.kind);
      expect(restored.toJson(), character.toJson());
      expect(restored.toJson().containsKey('presetId'), isFalse);
    }
  });

  test(
    'copyWith preserves identity and type and can clear editable fields',
    () {
      Character original = AssistantCharacter(
        id: 'assistant',
        name: '助手',
        avatarId: 'avatar',
        prompt: '提示词',
      );
      final renamed = original.copyWith(name: '改名');
      expect(renamed, isA<AssistantCharacter>());
      expect(renamed.id, original.id);
      expect(renamed.avatarId, 'avatar');
      expect(renamed.prompt, '提示词');
      expect(renamed.copyWith(clearAvatar: true, prompt: '').avatarId, isNull);
      expect(renamed.copyWith(prompt: '').prompt, isEmpty);
      expect(original.name, '助手');

      final roleplay = RoleplayCharacter(
        id: 'roleplay',
        name: '人物',
        avatarId: 'avatar',
        brief: '介绍',
        relations: const [
          CharacterRelation(targetCharacterId: 'other', description: '朋友'),
        ],
      );
      final updated = roleplay.copyWith(name: '新名');
      expect(updated.kind, CharacterKind.roleplay);
      expect(updated.id, roleplay.id);
      expect(updated.brief, '介绍');
      expect(updated.relations.single.targetCharacterId, 'other');
      final cleared = updated.copyWith(
        clearAvatar: true,
        brief: '',
        relations: [],
      );
      expect(cleared.avatarId, isNull);
      expect(cleared.brief, isEmpty);
      expect(cleared.relations, isEmpty);
      expect(roleplay.relations, hasLength(1));
    },
  );

  test(
    'relationship lists cannot be changed through source lists or copies',
    () {
      final relations = <CharacterRelation>[
        const CharacterRelation(
          targetCharacterId: 'missing',
          description: '旧友',
        ),
      ];
      final character = RoleplayCharacter(
        id: 'one',
        name: '人物',
        relations: relations,
      );
      relations.clear();
      expect(character.relations.single.targetCharacterId, 'missing');
      expect(() => character.relations.clear(), throwsUnsupportedError);
      expect(
        () => character.copyWith().relations.clear(),
        throwsUnsupportedError,
      );
    },
  );

  test('missing or unknown kinds are not guessed as assistants', () {
    for (final kind in [null, 'unknown']) {
      expect(
        () => Character.fromJson({
          'id': 'one',
          'name': '未知',
          if (kind != null) 'kind': kind,
        }),
        throwsFormatException,
      );
    }
  });

  group('role repository and state', () {
    late Directory directory;
    late JsonFileStore store;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp(
        'silly-chat-characters-',
      );
      store = JsonFileStore(directory);
    });

    tearDown(() async => directory.delete(recursive: true));

    test(
      'v1 migration is explicit, preserves IDs and only upgrades on save',
      () async {
        await store.write('characters', 'legacy', {
          'id': 'legacy',
          'name': '原角色',
        });
        final file = File(p.join(directory.path, 'characters', 'legacy.json'));
        final before = await file.readAsString();
        final repository = CharacterRepository(store);
        final character = (await repository.get('legacy'))!;
        expect(character, isA<AssistantCharacter>());
        expect(character.id, 'legacy');
        expect(character.avatarId, isNull);
        expect(character.prompt, isEmpty);
        expect(await file.readAsString(), before);

        await repository.save(character.copyWith(prompt: '新提示词'));
        final saved =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        expect(saved['schemaVersion'], 5);
        expect(saved['kind'], 'assistant');
        expect(await File('${file.path}.bak').readAsString(), before);
        expect(
          (await CharacterRepository(
            JsonFileStore(directory),
          ).get('legacy'))!.prompt,
          '新提示词',
        );

        await store.write('characters', 'invalid-v1', {
          'id': 'invalid-v1',
          'name': '不猜测',
          'prompt': '未知旧格式',
        });
        await expectLater(repository.get('invalid-v1'), throwsFormatException);
      },
    );

    test(
      'typed lists stay derived from persisted shared state and retain issues',
      () async {
        final container = ProviderContainer(
          overrides: [
            dataDirectoryProvider.overrideWith((ref) async => directory),
          ],
          retry: (_, __) => null,
        );
        addTearDown(container.dispose);
        final notifier = container.read(charactersProvider.notifier);
        final assistant = await notifier.createAssistant('助手', prompt: '帮助用户');
        final roleplay = await notifier.createRoleplay(
          '人物',
          avatarId: 'avatar',
          prompt: '设定',
          brief: '介绍',
          relations: [
            CharacterRelation(
              targetCharacterId: assistant.id,
              description: '朋友',
            ),
          ],
        );
        expect(assistant.id, isNot(roleplay.id));
        expect(
          container
              .read(assistantCharactersProvider)
              .requireValue
              .items
              .map((character) => character.id),
          [builtInAssistant.id, assistant.id],
        );
        expect(
          container
              .read(roleplayCharactersProvider)
              .requireValue
              .items
              .single
              .id,
          roleplay.id,
        );
        await notifier.save(roleplay.copyWith(name: '改名', brief: '新介绍'));
        expect(
          container
              .read(roleplayCharactersProvider)
              .requireValue
              .items
              .single
              .brief,
          '新介绍',
        );
        final loaded =
            (await CharacterRepository(
                  JsonFileStore(directory),
                ).get(roleplay.id))!
                as RoleplayCharacter;
        expect(loaded.name, '改名');
        expect(loaded.relations.single.targetCharacterId, assistant.id);

        await store.write('characters', 'bad-kind', {
          'id': 'bad-kind',
          'name': '未知',
          'kind': 'unknown',
        }, schemaVersion: 2);
        await store.write('characters', 'future', {
          'id': 'future',
          'name': '未来',
          'kind': 'assistant',
        }, schemaVersion: 99);
        await notifier.reload();
        for (final snapshot in [
          container.read(charactersProvider).requireValue,
          container.read(assistantCharactersProvider).requireValue,
          container.read(roleplayCharactersProvider).requireValue,
        ]) {
          expect(
            snapshot.issues.map((issue) => issue.id),
            unorderedEquals(['bad-kind', 'future']),
          );
        }

        await notifier.delete(assistant.id);
        expect(container.read(assistantCharactersProvider).requireValue.items, [
          builtInAssistant,
        ]);
        expect(
          container
              .read(roleplayCharactersProvider)
              .requireValue
              .items
              .single
              .relations
              .single
              .targetCharacterId,
          assistant.id,
        );
      },
    );
  });
}
