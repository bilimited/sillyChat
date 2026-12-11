import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_example/silly-chat/models/data_transfer.dart';
import 'package:flutter_example/silly-chat/repositories/data_transfer_repository.dart';

/// 服务商密钥在包内是独立根文件，只在显式要求时导出和写入。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Directory source;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('sillychat-keys');
    source = Directory('${root.path}/source');
    await Directory('${source.path}/providers').create(recursive: true);
    await File('${source.path}/providers/p1.json').writeAsString(
      jsonEncode({
        'schemaVersion': 2,
        'id': 'p1',
        'name': 'P1',
        'adapterType': 'openaiChatCompletions',
        'baseUrl': 'https://api.example.com/v1',
        'models': <Object>[],
      }),
    );
  });
  tearDown(() => root.delete(recursive: true));

  test('keys stay out of the package unless explicitly exported', () async {
    final repository = DataTransferRepository(source);
    final plain = await repository.parse(
      await repository.export({DataCategory.settings}),
      {DataCategory.settings},
    );
    expect(plain.providerKeys, isNull);

    final bytes = await repository.export(
      {DataCategory.settings},
      providerKeys: {'p1': 'sk-test', 'builtin_deepseek': 'sk-builtin'},
    );
    final parsed = repository.parse(bytes, {DataCategory.settings});
    expect(parsed.providerKeys, {
      'p1': 'sk-test',
      'builtin_deepseek': 'sk-builtin',
    });
    // 密钥文件不进入业务分类，也不会落到数据目录。
    expect(parsed.files.containsKey('provider_keys.json'), isFalse);
    expect(parsed.files.keys, contains('providers/p1.json'));
  });

  test('keys travel with any category selection', () async {
    final repository = DataTransferRepository(source);
    final parsed = repository.parse(
      await repository.export(
        {DataCategory.characters},
        providerKeys: {'p1': 'sk-test'},
      ),
      {DataCategory.characters},
    );
    expect(parsed.providerKeys, {'p1': 'sk-test'});
    expect(parsed.files, isEmpty);
  });

  test(
    'import returns keys for the caller and writes only data files',
    () async {
      final bytes = await DataTransferRepository(
        source,
      ).export({DataCategory.settings}, providerKeys: {'p1': 'sk-test'});
      final target = Directory('${root.path}/target');
      await target.create();
      final result = await DataTransferRepository(
        target,
      ).import(bytes, {DataCategory.settings}, deleteOriginal: false);
      expect(result.warnings, isEmpty);
      expect(result.providerKeys, {'p1': 'sk-test'});
      expect(result.keyErrors, isEmpty);
      expect(await File('${target.path}/provider_keys.json').exists(), isFalse);
      expect(await File('${target.path}/providers/p1.json').exists(), isTrue);
    },
  );

  test('malformed key files are rejected even with a valid hash', () async {
    final keys = utf8.encode(
      jsonEncode({
        'schemaVersion': 1,
        'keys': {'bad id': 'sk-test'},
      }),
    );
    final manifest = utf8.encode(
      jsonEncode({
        'format': 'SillyChatNext',
        'schemaVersion': 1,
        'categories': ['characters'],
        'files': {'provider_keys.json': sha256.convert(keys).toString()},
      }),
    );
    final archive =
        Archive()
          ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
          ..addFile(ArchiveFile('provider_keys.json', keys.length, keys));
    final bytes = Uint8List.fromList(ZipEncoder().encode(archive)!);
    expect(
      () => DataTransferRepository(
        source,
      ).parse(bytes, {DataCategory.characters}),
      throwsFormatException,
    );
  });
}
