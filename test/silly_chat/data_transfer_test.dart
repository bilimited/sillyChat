import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/attachment.dart';
import 'package:flutter_example/silly-chat/models/app_settings.dart';
import 'package:flutter_example/silly-chat/notifiers/data_transfer_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_reply_state.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/settings_repository.dart';
import 'package:flutter_example/silly-chat/storage/attachment_file_store.dart';
import 'package:flutter_example/silly-chat/models/data_transfer.dart';
import 'package:flutter_example/silly-chat/pages/settings/data_transfer_page.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/repositories/data_transfer_repository.dart';
import 'package:flutter_example/silly-chat/storage/data_access.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Uint8List package(Map<String, List<int>> files, {int version = 1}) {
  final archive = Archive();
  final manifest = utf8.encode(
    jsonEncode({
      'format': 'SillyChatNext',
      'schemaVersion': version,
      'categories':
          DataCategory.values.map((category) => category.name).toList(),
      'files': {
        for (final entry in files.entries)
          entry.key: sha256.convert(entry.value).toString(),
      },
    }),
  );
  archive.addFile(ArchiveFile('manifest.json', manifest.length, manifest));
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

void main() {
  late Directory temporary, source, target;
  final all = DataCategory.values.toSet();
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('silly-transfer-');
    source = await Directory(p.join(temporary.path, 'source')).create();
    target = await Directory(p.join(temporary.path, 'target')).create();
  });
  tearDown(() async => temporary.delete(recursive: true));

  Future<void> character(Directory directory, String id, String name) =>
      CharacterRepository(
        JsonFileStore(directory),
      ).save(AssistantCharacter(id: id, name: name));

  test(
    'roundtrip includes nested workspace, empty directories and user characters',
    () async {
      await character(source, 'a', '助手');
      await Directory(p.join(source.path, 'groups')).create();
      await CharacterRepository(JsonFileStore(source)).save(
        RoleplayCharacter(id: 'user', name: '用户', usage: CharacterUsage.user),
      );
      await Directory(
        p.join(source.path, 'workspace', 'empty'),
      ).create(recursive: true);
      final file = File(p.join(source.path, 'workspace', 'nested', '中文.txt'));
      await file.parent.create(recursive: true);
      await file.writeAsString('内容');
      final bytes = await DataTransferRepository(source).export(all);
      expect(
        await DataTransferRepository(
          target,
        ).import(bytes, all, deleteOriginal: false),
        isEmpty,
      );
      expect(
        (await CharacterRepository(JsonFileStore(target)).get('user'))!.isUser,
        isTrue,
      );
      expect(
        await File(
          p.join(target.path, 'workspace', 'nested', '中文.txt'),
        ).readAsString(),
        '内容',
      );
      expect(
        await Directory(p.join(target.path, 'workspace', 'empty')).exists(),
        isTrue,
      );
    },
  );

  test('conflict is explicit and leaves all data untouched', () async {
    await character(source, 'a', '新');
    await character(source, 'b', '新增');
    await character(target, 'a', '原');
    final bytes = await DataTransferRepository(source).export(all);
    await expectLater(
      DataTransferRepository(target).import(bytes, all, deleteOriginal: false),
      throwsA(
        isA<DataConflict>().having(
          (e) => e.paths,
          'paths',
          contains('characters/a.json'),
        ),
      ),
    );
    final repository = CharacterRepository(JsonFileStore(target));
    expect((await repository.get('a'))!.name, '原');
    expect(await repository.get('b'), isNull);
  });

  test(
    'selection filters exports and replacement only deletes selected categories',
    () async {
      await character(source, 'new', '新');
      await character(target, 'old', '旧');
      final workspace = File(p.join(target.path, 'workspace', 'keep.txt'));
      await workspace.parent.create(recursive: true);
      await workspace.writeAsString('保留');
      final bytes = await DataTransferRepository(
        source,
      ).export({DataCategory.characters});
      final repo = DataTransferRepository(target);
      expect(repo.parse(bytes, {DataCategory.workspace}), isEmpty);
      await repo.import(bytes, {DataCategory.characters}, deleteOriginal: true);
      expect(
        await CharacterRepository(JsonFileStore(target)).get('old'),
        isNull,
      );
      expect(
        (await CharacterRepository(JsonFileStore(target)).get('new'))!.name,
        '新',
      );
      expect(await workspace.readAsString(), '保留');
    },
  );

  test(
    'malformed entity and unknown versions do not delete original data',
    () async {
      await character(target, 'old', '保留');
      for (final bytes in [
        package({
          'characters/bad.json': utf8.encode(
            '{"schemaVersion":999,"id":"bad"}',
          ),
        }),
        package({}, version: 99),
      ]) {
        await expectLater(
          DataTransferRepository(
            target,
          ).import(bytes, all, deleteOriginal: true),
          throwsA(isA<FormatException>()),
        );
        expect(
          (await CharacterRepository(JsonFileStore(target)).get('old'))!.name,
          '保留',
        );
      }
    },
  );

  test('rejects traversal, case aliases and tampered bytes', () async {
    final repo = DataTransferRepository(target);
    for (final files in [
      {
        'workspace/../outside': [1],
      },
      {
        'workspace/A': [1],
        'workspace/a': [2],
      },
      {
        'workspace/CON.txt': [1],
      },
    ]) {
      expect(
        () => repo.parse(package(files), all),
        throwsA(isA<FormatException>()),
      );
    }
    final archive = ZipDecoder().decodeBytes(
      package({
        'workspace/a': [1],
      }),
    );
    archive.addFile(ArchiveFile('workspace/a', 1, [2]));
    expect(
      () => repo.parse(Uint8List.fromList(ZipEncoder().encode(archive)!), all),
      throwsA(isA<FormatException>()),
    );
  });

  test('file versus directory conflicts are explicit', () async {
    final repo = DataTransferRepository(target);
    final original = File(p.join(target.path, 'workspace', 'name'));
    await original.parent.create(recursive: true);
    await original.writeAsString('保留');
    final bytes = package({
      'workspace/name/child.txt': [1],
    });
    await expectLater(
      repo.import(bytes, {DataCategory.workspace}, deleteOriginal: false),
      throwsA(isA<DataConflict>()),
    );
    expect(await original.readAsString(), '保留');
  });

  test('missing references require acknowledgment before commit', () async {
    await CharacterRepository(
      JsonFileStore(source),
    ).save(AssistantCharacter(id: 'a', name: '助手', avatarId: 'missing'));
    final bytes = await DataTransferRepository(source).export(all);
    final repo = DataTransferRepository(target);
    expect(await repo.import(bytes, all, deleteOriginal: false), isNotEmpty);
    expect(await CharacterRepository(JsonFileStore(target)).get('a'), isNull);
    expect(
      await repo.import(
        bytes,
        all,
        deleteOriginal: false,
        acceptMissingReferences: true,
      ),
      isEmpty,
    );
    expect(
      await CharacterRepository(JsonFileStore(target)).get('a'),
      isNotNull,
    );
  });

  test(
    'attachments and settings roundtrip, unknown local files are preserved',
    () async {
      final attachment = Attachment(
        id: 'image',
        purpose: AttachmentPurpose.avatars,
        originalName: '头像.png',
        mimeType: 'image/png',
        byteLength: 3,
        createdAt: DateTime.utc(2026),
      );
      await AttachmentFileStore(
        source,
      ).save(ImageDraft(attachment, Uint8List.fromList([1, 2, 3])));
      await CharacterRepository(
        JsonFileStore(source),
      ).save(AssistantCharacter(id: 'a', name: '助手', avatarId: 'image'));
      await SettingsRepository(
        JsonFileStore(source),
      ).save(AppSettings(themeMode: AppThemeMode.dark));
      final unknown = File(p.join(target.path, 'future-data.txt'));
      await unknown.writeAsString('保留');
      final bytes = await DataTransferRepository(source).export(all);
      expect(
        await DataTransferRepository(
          target,
        ).import(bytes, all, deleteOriginal: true),
        isEmpty,
      );
      expect(
        (await AttachmentFileStore(
          target,
        ).read(AttachmentPurpose.avatars, 'image')).bytes,
        [1, 2, 3],
      );
      expect(
        (await SettingsRepository(JsonFileStore(target)).load()).themeMode,
        AppThemeMode.dark,
      );
      expect(await unknown.readAsString(), '保留');
    },
  );

  test('import refreshes shared state and refuses active generation', () async {
    await character(source, 'a', '新');
    final bytes = await DataTransferRepository(source).export(all);
    final container = ProviderContainer(
      overrides: [dataDirectoryProvider.overrideWith((ref) async => target)],
    );
    addTearDown(container.dispose);
    expect(
      (await container.read(
        charactersProvider.future,
      )).items.where((item) => item.id == 'a'),
      isEmpty,
    );
    container.read(activeRepliesProvider.notifier).update('running', true);
    await expectLater(
      container
          .read(dataTransferProvider.notifier)
          .import(bytes, all, deleteOriginal: false),
      throwsStateError,
    );
    expect(await CharacterRepository(JsonFileStore(target)).get('a'), isNull);
    container.read(activeRepliesProvider.notifier).update('running', false);
    await container
        .read(dataTransferProvider.notifier)
        .import(bytes, all, deleteOriginal: false);
    expect(
      (await container.read(
        charactersProvider.future,
      )).items.singleWhere((item) => item.id == 'a').name,
      '新',
    );
  });

  test(
    'directory commit recovery restores old data before commit point',
    () async {
      await character(target, 'a', '原');
      await target.rename(DataAccess.backup(target).path);
      await DataAccess.stage(target).create();
      await DataAccess.recover(target);
      expect(
        (await CharacterRepository(JsonFileStore(target)).get('a'))!.name,
        '原',
      );
      expect(await DataAccess.stage(target).exists(), isFalse);
    },
  );

  testWidgets('all categories selected and deletion disabled by default', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: DataTransferPage())),
    );
    final state = tester.state(find.byType(DataTransferPage));
    expect(state, isNotNull);
    // ListView 按需布局，先验证可见的导出选项，再滚动到导入区。
    expect(
      tester
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .every((tile) => tile.value == true),
      isTrue,
    );
    await tester.scrollUntilVisible(find.text('删除原始数据'), 350);
    expect(
      tester
          .widget<CheckboxListTile>(
            find.widgetWithText(CheckboxListTile, '删除原始数据'),
          )
          .value,
      isFalse,
    );
  });
}
