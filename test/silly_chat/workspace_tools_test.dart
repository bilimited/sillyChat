import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_example/silly-chat/api/chat_message.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/tool_permissions.dart';
import 'package:flutter_example/silly-chat/models/workspace_file.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/workspace_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/repositories/workspace_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_example/silly-chat/storage/workspace_file_store.dart';
import 'package:flutter_example/silly-chat/tools/workspace_tools.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _PausedRepository extends WorkspaceRepository {
  _PausedRepository(super.store);
  final entered = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<WorkspaceDocument> saveText(
    String path,
    String text, {
    String? expectedRevision,
    void Function()? authorize,
  }) async {
    if (authorize != null) {
      entered.complete();
      await resume.future;
    }
    return super.saveText(
      path,
      text,
      expectedRevision: expectedRevision,
      authorize: authorize,
    );
  }
}

void main() {
  late Directory directory;
  late ProviderContainer container;
  late WorkspaceRepository repository;
  late CharacterNotifier characters;
  late WorkspaceTools tools;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-tools-');
    repository = WorkspaceRepository(WorkspaceFileStore(directory));
    container = ProviderContainer(
      overrides: [
        dataDirectoryProvider.overrideWith((ref) async => directory),
        workspaceRepositoryProvider.overrideWith((ref) async => repository),
      ],
      retry: (_, __) => null,
    );
    characters = container.read(charactersProvider.notifier);
    await characters.save(AssistantCharacter(id: 'assistant', name: '助手'));
    await characters.save(RoleplayCharacter(id: 'role', name: '角色'));
    tools = container.read(workspaceToolsProvider);
  });
  tearDown(() async {
    container.dispose();
    await directory.delete(recursive: true);
  });

  Future<void> grant(ToolPermissions permissions) =>
      characters.setToolPermissions('assistant', permissions);
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> args, {
    String id = 'assistant',
  }) => tools.execute(id, 'workspace_$name', args);
  String? code(Map<String, dynamic> result) =>
      (result['error'] as Map?)?['code'] as String?;

  test(
    'immutable permissions use segment boundaries and deny overrides; Windows aliases match',
    () {
      final ids = ['workspace_read'];
      final permissions = ToolPermissions(
        allTools: false,
        toolIds: ids,
        allowedDirectories: ['小说'],
        deniedDirectories: ['小说/私密'],
      );
      ids.clear();
      expect(permissions.permitsTool('workspace_read'), isTrue);
      expect(permissions.permitsTool('workspace_write'), isFalse);
      expect(() => permissions.toolIds.clear(), throwsUnsupportedError);
      expect(permissions.permitsPath('小说/章节.md'), isTrue);
      expect(permissions.permitsPath('小说2/章节.md'), isFalse);
      expect(permissions.permitsPath('小说/私密/草稿'), isFalse);
      expect(permissions.permitsSubtree('小说'), isFalse);
      expect(permissions.canList('.'), isTrue);
      expect(
        ToolPermissions(
          allTools: true,
          deniedDirectories: ['Private'],
        ).permitsPath('private/a', caseSensitive: false),
        isFalse,
      );
      expect(
        () =>
            ToolPermissions(allTools: true, allowedDirectories: ['../outside']),
        throwsFormatException,
      );
      final restored = ToolPermissions.fromJson(
        jsonDecode(jsonEncode(permissions.toJson())),
      );
      expect(restored.toJson(), permissions.toJson());
    },
  );

  test(
    'v3 reads get explicit defaults, v4 persists grants and rejects corrupt authorizations',
    () async {
      final store = JsonFileStore(directory);
      final repo = CharacterRepository(store);
      await store.write('characters', 'legacy', {
        'id': 'legacy',
        'name': '旧助手',
        'kind': 'assistant',
        'lorebookIds': [],
      }, schemaVersion: 3);
      final file = File(p.join(directory.path, 'characters', 'legacy.json'));
      final original = await file.readAsString();
      final legacy = (await repo.get('legacy')) as AssistantCharacter;
      expect(legacy.toolPermissions.allTools, isTrue);
      expect(await file.readAsString(), original);
      await repo.save(
        legacy.copyWith(toolPermissions: const ToolPermissions.none()),
      );
      expect(jsonDecode(await file.readAsString())['schemaVersion'], 5);
      expect((await repo.get('legacy'))!.toolPermissions.toolIds, isEmpty);
      expect((await repo.get('legacy'))!.toolPermissions.allTools, isFalse);
      for (final fields in [
        {'kind': 'assistant'},
        {
          'kind': 'assistant',
          'toolPermissions': {'allTools': true},
        },
        {
          'kind': 'roleplay',
          'toolPermissions': const ToolPermissions.all().toJson(),
        },
      ]) {
        await store.write('characters', 'invalid', {
          'id': 'invalid',
          'name': '无效',
          'lorebookIds': [],
          ...fields,
        }, schemaVersion: 4);
        await expectLater(repo.get('invalid'), throwsFormatException);
      }
    },
  );

  test(
    'default assistant has all definitions; roles and missing/deleted identities cannot execute',
    () async {
      expect(await tools.definitions('assistant'), hasLength(6));
      expect(await tools.definitions('role'), isEmpty);
      await expectLater(
        characters.setToolPermissions('role', const ToolPermissions.all()),
        throwsStateError,
      );
      expect(await tools.definitions('missing'), isEmpty);
      for (final id in ['role', 'missing']) {
        expect(
          code(await call('list', {'path': '.'}, id: id)),
          'permission_denied',
        );
      }
      await characters.delete('assistant');
      expect(
        code(await call('write', {'path': 'no.txt', 'text': 'no'})),
        'permission_denied',
      );
      expect(
        await File(p.join(directory.path, 'workspace', 'no.txt')).exists(),
        isFalse,
      );
    },
  );

  test(
    'short API names keep existing grants and legacy call names working',
    () async {
      expect((await tools.definitions('assistant')).map((d) => d.name), [
        'list_files',
        'read_file',
        'write_file',
        'create_directory',
        'move',
        'delete',
      ]);
      await grant(
        ToolPermissions(allTools: false, toolIds: ['workspace_read']),
      );
      await repository.saveText('test.md', '正文');
      expect(
        (await tools.execute('assistant', 'read_file', {
          'path': 'test.md',
        }))['text'],
        '正文',
      );
      expect((await call('read', {'path': 'test.md'}))['text'], '正文');
      expect(
        code(
          await tools.execute('assistant', 'write_file', {
            'path': 'test.md',
            'text': '拒绝',
          }),
        ),
        'permission_denied',
      );
    },
  );

  test(
    'six tools mutate shared files and publish changes; writes need current revision',
    () async {
      final before = container.read(workspaceProvider);
      expect((await call('mkdir', {'path': '小说'}))['ok'], isTrue);
      final created = await call('write', {
        'path': '小说/章节.md',
        'text': '# 第一章',
      });
      expect(created['ok'], isTrue);
      final read = await call('read', {'path': '小说/章节.md'});
      expect(read['text'], '# 第一章');
      expect(read['revision'], created['revision']);
      expect(
        code(await call('write', {'path': '小说/章节.md', 'text': '覆盖'})),
        'conflict',
      );
      expect(
        (await call('write', {
          'path': '小说/章节.md',
          'text': '修订',
          'expectedRevision': read['revision'],
        }))['ok'],
        isTrue,
      );
      expect(
        code(
          await call('write', {
            'path': '小说/章节.md',
            'text': '过时',
            'expectedRevision': read['revision'],
          }),
        ),
        'conflict',
      );
      expect(
        (await call('move', {
          'source': '小说/章节.md',
          'destination': '小说/第二章.md',
        }))['ok'],
        isTrue,
      );
      expect(code(await call('delete', {'path': '小说'})), 'file_error');
      expect((await call('delete', {'path': '小说/第二章.md'}))['ok'], isTrue);
      expect((await call('delete', {'path': '小说'}))['ok'], isTrue);
      expect(container.read(workspaceProvider), before + 6);
      expect((await repository.list('.')).entries, isEmpty);
    },
  );

  test(
    'selected tools and directory rules filter navigation without exposing denied names',
    () async {
      await repository.createDirectory('小说');
      await repository.createDirectory('小说/设定');
      await repository.createDirectory('小说/设定/私密');
      await repository.saveText('小说/设定/人物.md', '可读');
      await repository.saveText('小说/设定/私密/秘密.md', '不能读');
      await repository.saveText('小说/大纲.md', '不能读');
      await repository.saveText('外部.txt', '不能读');
      await grant(
        ToolPermissions(
          allTools: false,
          toolIds: ['workspace_list', 'workspace_read'],
          allowedDirectories: ['小说/设定'],
          deniedDirectories: ['小说/设定/私密'],
        ),
      );
      expect((await tools.definitions('assistant')).map((d) => d.name), [
        'list_files',
        'read_file',
      ]);
      final root = await call('list', {'path': '.'});
      expect(root['entries'], [
        {'path': '小说', 'isDirectory': true},
      ]);
      expect(jsonEncode(root), isNot(contains('外部')));
      final nested = await call('list', {'path': '小说'});
      expect((nested['entries'] as List).single['path'], '小说/设定');
      final listing = await call('list', {'path': '小说/设定'});
      expect((listing['entries'] as List).single['path'], '小说/设定/人物.md');
      expect(jsonEncode(listing), isNot(contains('私密')));
      expect(
        code(await call('read', {'path': '小说/大纲.md'})),
        'permission_denied',
      );
      expect(
        code(await call('read', {'path': '小说/设定/私密/秘密.md'})),
        'permission_denied',
      );
      expect(
        code(await call('write', {'path': '小说/设定/new.txt', 'text': 'x'})),
        'permission_denied',
      );
      expect((await call('read', {'path': '小说/设定/人物.md'}))['text'], '可读');
      await grant(ToolPermissions(allTools: true, allowedDirectories: []));
      expect(code(await call('list', {'path': '.'})), 'permission_denied');
      // 用户的文件管理入口不受助手的规则影响。
      expect((await repository.readText('外部.txt')).text, '不能读');
    },
  );

  test(
    'move validates both subtrees and cannot launder denied descendants',
    () async {
      await repository.createDirectory('小说');
      await repository.createDirectory('小说/私密');
      await repository.createDirectory('公开');
      await repository.saveText('公开/草稿.md', '原文');
      await grant(
        ToolPermissions(allTools: true, deniedDirectories: ['小说/私密']),
      );
      for (final paths in [
        {'source': '小说', 'destination': '公开/小说'},
        {'source': '公开', 'destination': '小说'},
        {'source': '公开/草稿.md', 'destination': '小说/私密/草稿.md'},
      ]) {
        expect(code(await call('move', paths)), 'permission_denied');
      }
      expect(code(await call('delete', {'path': '小说'})), 'permission_denied');
      expect((await repository.readText('公开/草稿.md')).text, '原文');
    },
  );

  test(
    'queued operation rechecks revoked authorization and leaves no file',
    () async {
      final paused = _PausedRepository(WorkspaceFileStore(directory));
      repository = paused;
      final operation = call('write', {'path': 'queued.md', 'text': '不能保存'});
      await paused.entered.future;
      await grant(const ToolPermissions.none());
      paused.resume.complete();
      expect(code(await operation), 'permission_denied');
      expect((await repository.list('.')).entries, isEmpty);
    },
  );

  test('queued tool cancellation preserves the original file', () async {
    final original = await repository.saveText('queued.md', '原文');
    final paused = _PausedRepository(WorkspaceFileStore(directory));
    repository = paused;
    var cancelled = false;
    final operation = tools.executeCall(
      'assistant',
      ToolCallPart(
        id: 'queued',
        name: 'workspace_write',
        arguments: jsonEncode({
          'path': 'queued.md',
          'text': '不能写入',
          'expectedRevision': original.revision,
        }),
      ),
      isCancelled: () => cancelled,
    );
    await paused.entered.future;
    cancelled = true;
    paused.resume.complete();
    expect(code(await operation), 'cancelled');
    expect((await repository.readText('queued.md')).text, '原文');
  });

  test(
    'revocation just before replacement preserves the original and clears staging',
    () async {
      final store = WorkspaceFileStore(directory);
      final original = await repository.saveText('draft.md', '原文');
      var checks = 0;
      await expectLater(
        store.write(
          'draft.md',
          utf8.encode('禁止提交'),
          expectedRevision: original.revision,
          authorize: () {
            if (++checks == 3) throw StateError('权限撤销');
          },
        ),
        throwsStateError,
      );
      expect((await repository.readText('draft.md')).text, '原文');
      expect(
        await Directory(
          p.join(directory.path, '.workspace-recovery'),
        ).list().isEmpty,
        isTrue,
      );
    },
  );

  test(
    'pagination bounds output and uses Unicode code points; strict arguments reject identity injection',
    () async {
      await repository.saveText('a.md', '甲😀乙🚀丙');
      await repository.saveText('b.md', '另一个文件');
      final read = await call('read', {
        'path': 'a.md',
        'offset': 1,
        'limit': 2,
      });
      expect(read['text'], '😀乙');
      expect(read['total'], 5);
      expect(read['nextOffset'], 3);
      final listing = await call('list', {'path': '.', 'limit': 1});
      expect(listing['total'], 2);
      expect(listing['nextOffset'], 1);
      for (final args in [
        {'path': '.', 'limit': 501},
        {'path': '.', 'offset': -1},
        {'path': '.', 'offset': 1.2},
        {'path': '.', 'characterId': 'assistant'},
        {'path': '../outside'},
        {'path': 'C:/outside'},
        {'path': 'a\\b'},
      ]) {
        expect(code(await call('list', args)), 'invalid_arguments');
      }
      expect(code(await call('unknown', {})), 'unknown_tool');
      expect(
        code(
          await tools.executeCall(
            'assistant',
            const ToolCallPart(
              id: 'call',
              name: 'workspace_list',
              arguments: '{',
            ),
          ),
        ),
        'invalid_arguments',
      );
      expect(
        code(
          await tools.executeCall(
            'assistant',
            const ToolCallPart(
              id: 'call',
              name: 'workspace_list',
              arguments: '{}',
              isComplete: false,
            ),
          ),
        ),
        'invalid_arguments',
      );
    },
  );

  test(
    'junction access and listing issues cannot expose data outside the workspace',
    () async {
      await repository.list('.');
      final outside =
          await Directory(p.join(directory.path, 'outside')).create();
      await File(p.join(outside.path, 'secret.txt')).writeAsString('外部秘密');
      final link = Link(p.join(directory.path, 'workspace', 'linked'));
      if (Platform.isWindows) {
        final result = await Process.run('cmd.exe', [
          '/c',
          'mklink',
          '/J',
          link.path,
          outside.path,
        ]);
        expect(result.exitCode, 0);
      } else {
        await link.create(outside.path);
      }
      try {
        final listing = await call('list', {'path': '.'});
        expect(listing['entries'], isEmpty);
        expect(jsonEncode(listing), isNot(contains('linked')));
        final read = await call('read', {'path': 'linked/secret.txt'});
        expect(code(read), 'file_error');
        expect(jsonEncode(read), isNot(contains(directory.path)));
        expect(
          code(await call('write', {'path': 'linked/new.md', 'text': 'x'})),
          'file_error',
        );
        expect(await File(p.join(outside.path, 'new.md')).exists(), isFalse);
      } finally {
        await link.delete();
      }
    },
  );
}
