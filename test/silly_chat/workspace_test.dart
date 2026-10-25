import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_example/silly-chat/models/workspace_file.dart';
import 'package:flutter_example/silly-chat/notifiers/workspace_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/workspace_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_example/silly-chat/storage/workspace_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory directory;
  late WorkspaceRepository repository;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-workspace-');
    repository = WorkspaceRepository(WorkspaceFileStore(directory));
  });
  tearDown(() async => directory.delete(recursive: true));

  Future<void> createDirectoryLink(Link link, Directory target) async {
    if (Platform.isWindows) {
      final result = await Process.run('cmd.exe', [
        '/c',
        'mklink',
        '/J',
        link.path,
        target.path,
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    } else {
      await link.create(target.path);
    }
  }

  test(
    'paste copies trees and bytes without replacing existing names',
    () async {
      await repository.createDirectory('资料');
      await repository.createDirectory('资料/子目录');
      await repository.saveText('资料/子目录/正文.md', '正文');
      await repository.upload('图片.bin', Uint8List.fromList([0, 255, 31]));
      final result = await repository.paste(['资料', '图片.bin'], '.', cut: false);
      expect(result.failures, isEmpty);
      expect(result.completed, ['资料', '图片.bin']);
      expect((await repository.readText('资料 (副本)/子目录/正文.md')).text, '正文');
      expect((await repository.readFile('图片 (副本).bin')).bytes, [0, 255, 31]);
      await repository.paste(['图片.bin'], '.', cut: false);
      expect((await repository.readFile('图片 (副本 2).bin')).bytes, [0, 255, 31]);
      expect((await repository.readText('资料/子目录/正文.md')).text, '正文');
    },
  );

  test(
    'cut retains failed sources and batch deletion reports partial results',
    () async {
      await repository.createDirectory('源');
      await repository.createDirectory('目标');
      await repository.saveText('源/正文.md', '原文');
      await repository.saveText('目标/正文.md', '已有内容');
      final result = await repository.paste(
        ['源/正文.md', '不存在.md'],
        '目标',
        cut: true,
      );
      expect(result.completed, ['源/正文.md']);
      expect(result.failures.keys, ['不存在.md']);
      expect((await repository.readText('目标/正文.md')).text, '已有内容');
      expect((await repository.readText('目标/正文 (副本).md')).text, '原文');
      expect((await repository.list('源')).entries, isEmpty);
      final deleted = await repository.deleteMany(['目标', '不存在.md']);
      expect(deleted.completed, ['目标']);
      expect(deleted.failures.keys, ['不存在.md']);
      expect((await repository.list('.')).entries.single.name, '源');
    },
  );

  test(
    'failed tree copies clean partial destinations and continue other items',
    () async {
      await repository.createDirectory('资料');
      await repository.saveText('资料/正文.md', '原文');
      await repository.saveText('其他.md', '其他');
      await repository.createDirectory('目标');
      final large = File(p.join(directory.path, 'workspace', '资料', '过大.bin'));
      final handle = await large.open(mode: FileMode.write);
      try {
        await handle.truncate(WorkspaceFileStore.maxFileBytes + 1);
      } finally {
        await handle.close();
      }
      final result = await repository.paste(['资料', '其他.md'], '目标', cut: false);
      expect(result.failures.keys, ['资料']);
      expect(result.completed, ['其他.md']);
      expect((await repository.list('目标')).entries.single.name, '其他.md');
      expect((await repository.readText('资料/正文.md')).text, '原文');
      expect(await large.length(), WorkspaceFileStore.maxFileBytes + 1);
      expect((await repository.readText('目标/其他.md')).text, '其他');
    },
  );

  test(
    'self/descendant pastes and root deletion leave sources intact',
    () async {
      await repository.createDirectory('资料');
      await repository.createDirectory('资料/子目录');
      await repository.saveText('资料/正文.md', '保留');
      for (final cut in [false, true]) {
        for (final target in ['资料', '资料/子目录']) {
          final result = await repository.paste(['资料'], target, cut: cut);
          expect(result.completed, isEmpty);
          expect(result.failures.keys, ['资料']);
        }
      }
      final result = await repository.deleteMany(['.']);
      expect(result.failures.keys, ['.']);
      expect((await repository.readText('资料/正文.md')).text, '保留');
      final noOp = await repository.paste(['资料'], '.', cut: true);
      expect(noOp.completed, ['资料']);
      expect((await repository.readText('资料/正文.md')).text, '保留');
    },
  );

  test(
    'clipboard replacement, repeat copy, and partial cut keep correct state',
    () async {
      final container = ProviderContainer(
        overrides: [
          workspaceRepositoryProvider.overrideWith((ref) async => repository),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(workspaceProvider.notifier);
      await notifier.saveText('旧.md', '旧');
      await notifier.saveText('新.md', '新');
      await notifier.createDirectory('目标');
      notifier.copy(['旧.md'], cut: true);
      expect((await repository.readText('旧.md')).text, '旧');
      notifier.copy(['新.md']);
      await notifier.paste('目标');
      await notifier.paste('目标');
      expect(notifier.clipboard!.paths, ['新.md']);
      expect((await repository.readText('目标/新 (副本).md')).text, '新');
      notifier.copy(['旧.md', '缺失.md'], cut: true);
      final result = await notifier.paste('目标');
      expect(result.completed, ['旧.md']);
      expect(notifier.clipboard!.paths, ['缺失.md']);
      expect(notifier.clipboard!.cut, isTrue);
      notifier.copy(['新.md'], cut: true);
      await notifier.paste('目标');
      expect(notifier.clipboard, isNull);
    },
  );

  test(
    'batch tree operations reject internal links before mutating the tree',
    () async {
      await repository.createDirectory('资料');
      await repository.saveText('资料/正文.md', '保留');
      final outside =
          await Directory(p.join(directory.path, 'outside')).create();
      final secret = File(p.join(outside.path, 'secret.txt'));
      await secret.writeAsString('保密');
      final link = Link(p.join(directory.path, 'workspace', '资料', '链接'));
      await createDirectoryLink(link, outside);
      try {
        for (final cut in [false, true]) {
          final result = await repository.paste(['资料'], '.', cut: cut);
          expect(result.failures.keys, ['资料']);
        }
        final deleted = await repository.deleteMany(['资料']);
        expect(deleted.failures.keys, ['资料']);
        expect((await repository.readText('资料/正文.md')).text, '保留');
        expect(await secret.readAsString(), '保密');
        expect((await repository.list('.')).entries.map((e) => e.name), ['资料']);
      } finally {
        await link.delete();
      }
    },
  );

  test('data directory ancestors may use system path aliases', () async {
    final actual = await Directory(p.join(directory.path, 'actual')).create();
    final alias = Link(p.join(directory.path, 'alias'));
    await createDirectoryLink(alias, actual);
    try {
      final data = Directory(p.join(alias.path, 'SillyChatNext', 'data'));
      repository = WorkspaceRepository(WorkspaceFileStore(data));
      expect((await repository.list('.')).entries, isEmpty);
      await repository.createDirectory('小说');
      final draft = await repository.saveText('小说/初稿.md', '初稿');
      await repository.saveText(
        '小说/初稿.md',
        '正文',
        expectedRevision: draft.revision,
      );
      await repository.move('小说/初稿.md', '小说/章节.md');
      repository = WorkspaceRepository(WorkspaceFileStore(data));
      expect((await repository.readText('小说/章节.md')).text, '正文');
      expect((await repository.list('小说')).entries.single.name, '章节.md');
      expect(
        await File(
          p.join(
            actual.path,
            'SillyChatNext',
            'data',
            'workspace',
            '小说',
            '章节.md',
          ),
        ).readAsString(),
        '正文',
      );
      await repository.delete('小说/章节.md');
      await repository.delete('小说');
      expect((await repository.list('.')).entries, isEmpty);
    } finally {
      await alias.delete();
    }
  });

  for (final name in ['workspace', '.workspace-recovery']) {
    test('$name itself must not be a link or Windows junction', () async {
      final outside =
          await Directory(p.join(directory.path, 'outside')).create();
      final sentinel = File(p.join(outside.path, 'content.tmp'));
      await sentinel.writeAsString('保留原文');
      final link = Link(p.join(directory.path, name));
      await createDirectoryLink(link, outside);
      try {
        await expectLater(
          repository.list('.'),
          throwsA(
            isA<FileSystemException>().having(
              (error) => error.path,
              'path',
              p.join(await directory.resolveSymbolicLinks(), name),
            ),
          ),
        );
        expect(await sentinel.readAsString(), '保留原文');
      } finally {
        await link.delete();
      }
    });
  }

  test(
    'plain files round-trip, including Unicode folders and user backup names',
    () async {
      expect((await repository.list('.')).entries, isEmpty);
      await repository.createDirectory('小说');
      final document = await repository.saveText('小说/章节.md', '# 第一章\n正文');
      expect((await repository.readText('小说/章节.md')).text, '# 第一章\n正文');
      expect(
        await File(
          p.join(directory.path, 'workspace', '小说', '章节.md'),
        ).readAsString(),
        '# 第一章\n正文',
      );
      await repository.saveText('notes.bak', '用户自己的文件');
      await repository.saveText('notes.tmp', '不应隐藏或清理');
      final entries = (await repository.list('.')).entries;
      expect(entries.first.path, '小说');
      expect(
        entries.map((entry) => entry.name),
        containsAll(['notes.bak', 'notes.tmp']),
      );
      final next = await repository.saveText(
        '小说/章节.md',
        '修订',
        expectedRevision: document.revision,
      );
      expect(next.revision, isNot(document.revision));
      expect(
        (await repository.list('小说')).entries.single.size,
        utf8.encode('修订').length,
      );
    },
  );

  test(
    'binary uploads preserve bytes and duplicate names never overwrite',
    () async {
      final bytes = Uint8List.fromList([0, 255, 1, 2, 3]);
      await repository.upload('图片.bin', bytes);
      expect((await repository.readFile('图片.bin')).bytes, bytes);
      await expectLater(
        repository.upload('图片.bin', Uint8List(0)),
        throwsA(isA<WorkspaceConflict>()),
      );
      await expectLater(repository.readText('图片.bin'), throwsFormatException);
      expect((await repository.readFile('图片.bin')).bytes, bytes);
      await repository.upload('zero.bin', Uint8List.fromList([0, 1]));
      await expectLater(repository.readText('zero.bin'), throwsFormatException);
    },
  );

  test(
    'stale, concurrent and deleted-file saves preserve the committed version',
    () async {
      final original = await repository.saveText('story.md', '旧版');
      final first = repository.saveText(
        'story.md',
        '新版',
        expectedRevision: original.revision,
      );
      final rejected = expectLater(
        repository.saveText(
          'story.md',
          '过时草稿',
          expectedRevision: original.revision,
        ),
        throwsA(isA<WorkspaceConflict>()),
      );
      await first;
      await rejected;
      expect((await repository.readText('story.md')).text, '新版');
      await File(
        p.join(directory.path, 'workspace', 'story.md'),
      ).writeAsString('外部修改');
      await expectLater(
        repository.saveText(
          'story.md',
          '旧版',
          expectedRevision: original.revision,
        ),
        throwsA(isA<WorkspaceConflict>()),
      );
      await repository.delete('story.md');
      await expectLater(
        repository.saveText(
          'story.md',
          '不要恢复已删文件',
          expectedRevision: original.revision,
        ),
        throwsA(isA<WorkspaceConflict>()),
      );
      expect((await repository.list('.')).entries, isEmpty);
    },
  );

  test(
    'moves preserve contents, reject collisions and only empty folders can be deleted',
    () async {
      await repository.createDirectory('drafts');
      await repository.createDirectory('books');
      await repository.saveText('drafts/one.txt', '正文');
      await expectLater(
        repository.delete('drafts'),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        repository.move('drafts', 'drafts/subfolder'),
        throwsFormatException,
      );
      await expectLater(
        repository.move('drafts', 'books'),
        throwsA(isA<WorkspaceConflict>()),
      );
      await repository.move('drafts', 'books/novel');
      await repository.move('books/novel/one.txt', 'renamed.md');
      expect((await repository.readText('renamed.md')).text, '正文');
      await repository.move('renamed.md', 'RENAMED.md');
      await repository.delete('books/novel');
      await repository.delete('books');
      expect((await repository.list('.')).entries.single.path, 'RENAMED.md');
    },
  );

  test(
    'paths cannot escape, alias Windows names, or mutate the workspace root',
    () async {
      for (final path in [
        '',
        '..',
        '../settings/app.json',
        '/outside',
        'C:/outside',
        'a/../b',
        'a//b',
        'a/./b',
        r'a\b',
        'NUL.txt',
        'COM1',
        'file.',
        'file ',
        'a:b',
        'bad\u0000',
      ]) {
        await expectLater(
          repository.saveText(path, 'x'),
          throwsFormatException,
          reason: path,
        );
      }
      await expectLater(repository.delete('.'), throwsFormatException);
      await expectLater(repository.move('.', 'other'), throwsFormatException);
      await expectLater(repository.saveText('.', 'x'), throwsFormatException);
      await expectLater(
        repository.saveText('missing/file.txt', 'x'),
        throwsA(isA<FileSystemException>()),
      );
      expect((await repository.list('.')).entries, isEmpty);
    },
  );

  test(
    'text and binary size limits fail before replacing existing files',
    () async {
      final doc = await repository.saveText('short.txt', '原文');
      await expectLater(
        repository.saveText(
          'short.txt',
          'a' * (WorkspaceRepository.maxTextBytes + 1),
          expectedRevision: doc.revision,
        ),
        throwsFormatException,
      );
      await expectLater(
        repository.upload(
          'large.bin',
          Uint8List(WorkspaceRepository.maxFileBytes + 1),
        ),
        throwsFormatException,
      );
      expect((await repository.readText('short.txt')).text, '原文');
    },
  );

  Future<void> interruptedWrite({required bool committed}) async {
    await repository.saveText('story.md', '旧版');
    final root = p.join(directory.path, 'workspace');
    final recovery = p.join(directory.path, '.workspace-recovery');
    await File(p.join(recovery, 'operation.json')).writeAsString(
      jsonEncode({'schemaVersion': 1, 'path': 'story.md'}),
      flush: true,
    );
    await File(
      p.join(root, 'story.md'),
    ).rename(p.join(recovery, 'content.bak'));
    await File(
      p.join(recovery, 'content.tmp'),
    ).writeAsString('新版', flush: true);
    if (committed)
      await File(
        p.join(recovery, 'content.tmp'),
      ).rename(p.join(root, 'story.md'));
    // 新实例模拟重启后第一次列目录，必须先完成恢复。
    repository = WorkspaceRepository(WorkspaceFileStore(directory));
    expect((await repository.list('.')).entries.single.name, 'story.md');
    expect(
      (await repository.readText('story.md')).text,
      committed ? '新版' : '旧版',
    );
    expect(await Directory(recovery).list().isEmpty, isTrue);
  }

  test(
    'interrupted replacement restores original before directory discovery',
    () => interruptedWrite(committed: false),
  );
  test(
    'committed replacement survives restart and clears private recovery files',
    () => interruptedWrite(committed: true),
  );

  test('unknown recovery schema is reported and retained', () async {
    await repository.saveText('story.md', '保留原文');
    final marker = File(
      p.join(directory.path, '.workspace-recovery', 'operation.json'),
    );
    await marker.writeAsString('{"schemaVersion":99,"path":"story.md"}');
    await expectLater(repository.list('.'), throwsFormatException);
    expect(await marker.exists(), isTrue);
    expect(
      await File(
        p.join(directory.path, 'workspace', 'story.md'),
      ).readAsString(),
      '保留原文',
    );
  });

  test(
    'links and Windows junctions cannot access outside files; other entries remain visible',
    () async {
      await repository.saveText('visible.txt', '可读');
      final outside =
          await Directory(p.join(directory.path, 'outside')).create();
      await File(p.join(outside.path, 'secret.txt')).writeAsString('禁止读取');
      final link = Link(p.join(directory.path, 'workspace', 'linked'));
      if (Platform.isWindows) {
        final result = await Process.run('cmd.exe', [
          '/c',
          'mklink',
          '/J',
          link.path,
          outside.path,
        ]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
      } else {
        await link.create(outside.path);
      }
      try {
        final listing = await repository.list('.');
        expect(listing.entries.single.name, 'visible.txt');
        expect(listing.issues.single, contains('linked'));
        await expectLater(
          repository.readText('linked/secret.txt'),
          throwsA(isA<FileSystemException>()),
        );
        await expectLater(
          repository.saveText('linked/new.txt', 'x'),
          throwsA(isA<FileSystemException>()),
        );
        await expectLater(
          repository.delete('linked'),
          throwsA(isA<FileSystemException>()),
        );
        expect(
          await File(p.join(outside.path, 'secret.txt')).readAsString(),
          '禁止读取',
        );
      } finally {
        await link.delete();
      }
    },
  );

  test(
    'one notifier publishes successful mutations and failed operations do not publish',
    () async {
      final container = ProviderContainer(
        overrides: [
          dataDirectoryProvider.overrideWith((ref) async => directory),
        ],
      );
      addTearDown(container.dispose);
      final subscription = container.listen(
        workspaceDirectoryProvider('.'),
        (_, __) {},
      );
      addTearDown(subscription.close);
      await container.read(workspaceDirectoryProvider('.').future);
      final notifier = container.read(workspaceProvider.notifier);
      await notifier.saveText('one.md', '正文');
      expect(container.read(workspaceProvider), 1);
      expect(
        (await container.read(
          workspaceDirectoryProvider('.').future,
        )).entries.single.name,
        'one.md',
      );
      await expectLater(
        notifier.saveText('one.md', '冲突'),
        throwsA(isA<WorkspaceConflict>()),
      );
      expect(container.read(workspaceProvider), 1);
      await notifier.delete('one.md');
      expect(
        (await container.read(workspaceDirectoryProvider('.').future)).entries,
        isEmpty,
      );
    },
  );
}
