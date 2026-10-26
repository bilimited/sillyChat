import 'dart:io';
import 'package:flutter_example/silly-chat/api/api_config.dart';

import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/repositories/entity_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_example/silly-chat/models/named_entity.dart';
import 'package:flutter_example/silly-chat/models/lorebook.dart';
import 'package:flutter_example/silly-chat/repositories/lorebook_repository.dart';
import 'package:flutter_example/silly-chat/models/provider_profile.dart';
import 'package:flutter_example/silly-chat/repositories/provider_repository.dart';
import 'package:flutter_example/silly-chat/models/app_settings.dart';
import 'package:flutter_example/silly-chat/notifiers/settings_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/settings_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _FailOnceRepository extends CharacterRepository {
  _FailOnceRepository(super.store);

  bool _fail = true;

  @override
  Future<EntityCollection<Character>> list() async {
    if (_fail) {
      _fail = false;
      throw const FileSystemException('暂时无法读取');
    }
    return super.list();
  }
}

void main() {
  late Directory directory;
  late JsonFileStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-chat-storage-');
    store = JsonFileStore(directory);
  });

  tearDown(() async => directory.delete(recursive: true));

  Future<void> roundTrip<T extends NamedEntity>(
    EntityRepository<T> repository,
    T entity,
  ) async {
    await repository.save(entity);
    expect((await repository.get(entity.id))!.toJson(), entity.toJson());
    expect(
      (await repository.list()).items
          .where((item) => item.id == entity.id)
          .single
          .id,
      entity.id,
    );
    await repository.delete(entity.id);
    expect(await repository.get(entity.id), isNull);
  }

  test('all entity modules persist separately and can be deleted', () async {
    await roundTrip(
      CharacterRepository(store),
      AssistantCharacter(id: 'same-id', name: '角色'),
    );
    await roundTrip(
      LorebookRepository(store),
      Lorebook(id: 'same-id', name: '世界书'),
    );
    await roundTrip(
      ConversationRepository(
        store,
        cacheStore: JsonFileStore(Directory('${directory.path}/cache')),
      ),
      DirectConversation(
        id: 'same-id',
        name: '会话',
        characterId: 'assistant',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    );
    await roundTrip(
      ProviderProfileRepository(store),
      ProviderProfile(
        id: 'same-id',
        name: '服务商',
        adapterType: ApiAdapterType.openaiChatCompletions,
        baseUrl: 'https://example.com/v1',
      ),
    );
  });

  test(
    'queued writes preserve order and recover interrupted replacement',
    () async {
      final repository = CharacterRepository(store);
      await Future.wait([
        repository.save(AssistantCharacter(id: 'one', name: '之前')),
        repository.save(AssistantCharacter(id: 'one', name: '之后')),
      ]);
      expect((await repository.get('one'))!.name, '之后');

      // 模拟正式文件已移到备份，而临时文件尚未提交时进程退出。
      await File(p.join(directory.path, 'characters', 'one.json')).delete();
      final restarted = CharacterRepository(JsonFileStore(directory));
      expect(
        (await restarted.list()).items
            .where((item) => !item.isBuiltIn)
            .single
            .name,
        '之前',
      );
      await restarted.delete('one');
      expect((await restarted.list()).items, [builtInAssistant]);
    },
  );

  test(
    'bad files are reported individually without changing their contents',
    () async {
      final repository = CharacterRepository(store);
      await repository.save(AssistantCharacter(id: 'good', name: '可读取'));
      final folder = Directory(p.join(directory.path, 'characters'));
      final broken = File(p.join(folder.path, 'broken.json'));
      await broken.writeAsString('{');
      await File(
        p.join(folder.path, 'future.json'),
      ).writeAsString('{"schemaVersion":3,"id":"future","name":"新格式"}');
      await store.write('characters', 'mismatch', {
        'id': 'other',
        'name': 'ID错误',
      });
      final result = await repository.list();
      expect(result.items.where((item) => !item.isBuiltIn).single.id, 'good');
      expect(
        result.issues.map((issue) => issue.id),
        unorderedEquals(['broken', 'future', 'mismatch']),
      );
      expect(await broken.readAsString(), '{');
      await expectLater(repository.get('future'), throwsFormatException);
    },
  );

  test('file paths cannot escape the data directory', () async {
    expect(() => store.read('characters', '../outside'), throwsArgumentError);
    expect(() => store.write('../outside', 'id', {}), throwsArgumentError);
    expect(
      () => store.delete('characters', 'C:\\outside'),
      throwsArgumentError,
    );
  });

  test(
    'notifier mutations persist, preserve state on failure and retry',
    () async {
      final container = ProviderContainer(
        overrides: [
          dataDirectoryProvider.overrideWith((ref) async => directory),
          cacheDirectoryProvider.overrideWith(
            (ref) async => Directory('${directory.path}/cache'),
          ),
        ],
        retry: (_, __) => null,
      );
      addTearDown(container.dispose);
      final notifier = container.read(charactersProvider.notifier);
      // 不必由界面先等待初始加载。
      final created = await notifier.createAssistant('原名');
      await notifier.save(created.copyWith(name: '改名'));
      expect(
        container
            .read(charactersProvider)
            .requireValue
            .items
            .where((c) => !c.isUser && !c.isBuiltIn)
            .single
            .name,
        '改名',
      );

      final blocked = Directory(
        p.join(directory.path, 'characters', '${created.id}.json.tmp'),
      );
      await blocked.create();
      await expectLater(
        notifier.save(created.copyWith(name: '失败')),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        container
            .read(charactersProvider)
            .requireValue
            .items
            .where((c) => !c.isUser && !c.isBuiltIn)
            .single
            .name,
        '改名',
      );
      expect((await CharacterRepository(store).get(created.id))!.name, '改名');
      await blocked.delete();
      await notifier.save(created.copyWith(name: '重试'));
      await notifier.reload();
      expect(
        container
            .read(charactersProvider)
            .requireValue
            .items
            .where((c) => !c.isUser && !c.isBuiltIn)
            .single
            .name,
        '重试',
      );
      await notifier.delete(created.id);
      expect(
        container
            .read(charactersProvider)
            .requireValue
            .items
            .where((c) => !c.isUser && !c.isBuiltIn),
        isEmpty,
      );
    },
  );

  test('reload recovers from an initial load error', () async {
    final repository = _FailOnceRepository(store);
    final container = ProviderContainer(
      overrides: [
        characterRepositoryProvider.overrideWith((ref) async => repository),
        dataDirectoryProvider.overrideWith((ref) async => directory),
      ],
      retry: (_, __) => null,
    );
    addTearDown(container.dispose);
    await expectLater(
      container.read(charactersProvider.future),
      throwsA(isA<FileSystemException>()),
    );
    await container.read(charactersProvider.notifier).reload();
    expect(
      container
          .read(charactersProvider)
          .requireValue
          .items
          .where((c) => !c.isUser && !c.isBuiltIn),
      isEmpty,
    );
  });

  test(
    'conversation summary follows its per-id state without storing history',
    () async {
      final container = ProviderContainer(
        overrides: [
          dataDirectoryProvider.overrideWith((ref) async => directory),
          cacheDirectoryProvider.overrideWith(
            (ref) async => Directory('${directory.path}/cache'),
          ),
        ],
        retry: (_, __) => null,
      );
      addTearDown(container.dispose);
      await CharacterRepository(
        store,
      ).save(AssistantCharacter(id: 'assistant', name: '助手'));
      final notifier = container.read(conversationsProvider.notifier);
      final conversation = await notifier.createDirect(
        '会话',
        characterId: 'assistant',
      );
      final provider = chatProvider(conversation.id);
      final subscription = container.listen(provider, (_, __) {});
      addTearDown(subscription.close);
      expect((await container.read(provider.future))!.name, '会话');
      await container.read(provider.notifier).rename('改名');
      expect((await container.read(provider.future))!.name, '改名');
      expect(
        (await container.read(conversationsProvider.future)).items.single.name,
        '改名',
      );
      await notifier.delete(conversation.id);
      expect(await container.read(provider.future), isNull);
    },
  );

  test(
    'settings default only when absent and persist across store instances',
    () async {
      final container = ProviderContainer(
        overrides: [
          dataDirectoryProvider.overrideWith((ref) async => directory),
          cacheDirectoryProvider.overrideWith(
            (ref) async => Directory('${directory.path}/cache'),
          ),
        ],
        retry: (_, __) => null,
      );
      addTearDown(container.dispose);
      expect(
        (await container.read(settingsProvider.future)).themeMode,
        AppThemeMode.system,
      );
      await container
          .read(settingsProvider.notifier)
          .setThemeMode(AppThemeMode.dark);
      final restarted = SettingsRepository(JsonFileStore(directory));
      expect((await restarted.load()).themeMode, AppThemeMode.dark);
      await File(
        p.join(directory.path, 'settings', 'app.json'),
      ).writeAsString('{');
      await expectLater(restarted.load(), throwsFormatException);
    },
  );
}
