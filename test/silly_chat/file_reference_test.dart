import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/models/attachment.dart';
import 'package:flutter_example/silly-chat/models/data_transfer.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/models/file_reference.dart';
import 'package:flutter_example/silly-chat/models/preset.dart';
import 'package:flutter_example/silly-chat/models/workspace_file.dart';
import 'package:flutter_example/silly-chat/notifiers/workspace_notifier.dart';
import 'package:flutter_example/silly-chat/pages/workspace/workspace_editor_page.dart';
import 'package:flutter_example/silly-chat/repositories/attachment_repository.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/repositories/data_transfer_repository.dart';
import 'package:flutter_example/silly-chat/repositories/file_reference_repository.dart';
import 'package:flutter_example/silly-chat/repositories/workspace_repository.dart';
import 'package:flutter_example/silly-chat/storage/html_preview_server.dart';
import 'package:flutter_example/silly-chat/storage/attachment_file_store.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_example/silly-chat/storage/workspace_file_store.dart';
import 'package:flutter_example/silly-chat/widgets/file_reference/file_reference_view.dart';
import 'package:flutter_example/silly-chat/widgets/file_reference/html_file_view.dart';
import 'package:flutter_example/silly-chat/widgets/message_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'attachment_test_support.dart';

class _References extends FileReferenceRepository {
  _References(super.ref);
  final reads = <String>[];
  Future<ReferenceFile> Function(String)? load;

  @override
  Future<ReferenceFile> read(String value) {
    reads.add(value);
    return load?.call(value) ?? Future.value(_text(value));
  }
}

ReferenceFile _text(String value, {String text = '第一行\n第二行'}) => ReferenceFile(
  reference: FileReference.parse(value),
  name: '说明.md',
  bytes: Uint8List.fromList(utf8.encode(text)),
  kind: ReferenceFileKind.text,
  text: text,
);

class _Workspace extends WorkspaceRepository {
  _Workspace() : super(WorkspaceFileStore(Directory.systemTemp));
  final reads = <String>[];
  final documents = <String, String>{};
  @override
  Future<WorkspaceDocument> readText(
    String path, {
    void Function()? authorize,
  }) async {
    reads.add(path);
    return WorkspaceDocument(documents[path] ?? '工作空间正文', 'r1');
  }
}

void main() {
  // Widget binding 会替换 HTTP；资源服务器回归使用初始化之前的真实客户端。
  final httpClient = HttpClient();
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDownAll(() => httpClient.close(force: true));

  test(
    'reference syntax shares ComfyUI targets and ignores code, escapes and partial input',
    () {
      const source = '''
[[workspace:文档/说明.md|说明]] ![[image-id]]
[说明](workspace:文档/说明.md) ![](workspace:图/图.png)
`![[workspace:code.md]]`
```text
![[workspace:fenced.md]]
```
\\[[workspace:escaped.md]] \\![[workspace:escaped-preview.md]]
![[workspace:unfinished
[外链](https://example.com)
''';
      expect(markdownFileReferences(source).map((r) => r.value).toList(), [
        'workspace:文档/说明.md',
        'image-id',
        'workspace:文档/说明.md',
        'workspace:图/图.png',
      ]);
      for (final value in [
        'workspace:../a.md',
        'workspace:/a.md',
        'workspace:C:/a',
        'workspace:.',
        'file:///a',
        'workspace:a\\b',
      ]) {
        expect(FileReference.tryParse(value), isNull);
      }
      expect(ImageReference.workspace('a/b.png'), 'workspace:a/b.png');
      expect(
        FileReference.tryParse(
          'workspace:a%20b.md',
          uriEncoded: true,
        )!.workspacePath,
        'a b.md',
      );
      expect(
        markdownFileReferences('[[workspace:中文/100%.md]]').single.workspacePath,
        '中文/100%.md',
      );
      expect(
        markdownFileReferences(
          '[[workspace:中文/a%20b.md]]',
        ).single.workspacePath,
        '中文/a%20b.md',
      );
    },
  );

  test(
    'assistant defaults begin with reference rules; other preset kinds keep their scope',
    () {
      final entry =
          Preset.builtIn(PresetKind.assistant).entries.first as TextPromptEntry;
      expect(entry.id, 'file_references');
      expect(entry.role, PromptRole.system);
      expect(entry.content, contains('![[附件ID]]'));
      expect(entry.content, contains('工作空间 Markdown 文件'));
      for (final kind in [PresetKind.roleplay, PresetKind.group]) {
        expect(
          Preset.builtIn(kind).entries.any((e) => e.id == entry.id),
          false,
        );
      }
    },
  );

  group('file loading and HTML resources', () {
    late Directory directory;
    late ProviderContainer container;
    late WorkspaceRepository workspace;
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('silly-references-');
      container = ProviderContainer(
        overrides: [
          dataDirectoryProvider.overrideWith((ref) async => directory),
        ],
        retry: (_, __) => null,
      );
      workspace = await container.read(workspaceRepositoryProvider.future);
    });
    tearDown(() async {
      container.dispose();
      await directory.delete(recursive: true);
    });

    test(
      'text, image, HTML and generic attachment IDs load without changing image-only callers',
      () async {
        final reader = container.read(fileReferenceRepositoryProvider);
        await workspace.saveText(
          '说明.md',
          List.generate(9, (i) => '第 $i 行').join('\n'),
        );
        final text = await reader.read('workspace:说明.md');
        expect(text.kind, ReferenceFileKind.text);
        expect(text.excerpt.split('\n'), hasLength(5));
        await workspace.upload('图.png', testPng);
        expect(
          (await reader.read('workspace:图.png')).kind,
          ReferenceFileKind.image,
        );
        await workspace.saveText('页面.html', '<h1>你好</h1>');
        expect(
          (await reader.read('workspace:页面.html')).kind,
          ReferenceFileKind.html,
        );
        final attachments = await container.read(
          attachmentRepositoryProvider.future,
        );
        for (final name in ['说明.md', '页面.html', '空.txt']) {
          final draft = AttachmentRepository.prepareTextFile(
            Uint8List.fromList(utf8.encode(name == '空.txt' ? '' : '正文')),
            name: name,
          );
          await attachments.save(draft);
          expect((await reader.read(draft.attachment.id)).name, name);
          await expectLater(
            attachments.read(AttachmentPurpose.messages, draft.attachment.id),
            throwsFormatException,
          );
        }
        await workspace.upload('二进制.txt', Uint8List.fromList([0, 1, 2]));
        await expectLater(
          reader.read('workspace:二进制.txt'),
          throwsFormatException,
        );
        await workspace.upload(
          '大.txt',
          Uint8List(WorkspaceRepository.maxTextBytes + 1),
        );
        await expectLater(
          reader.read('workspace:大.txt'),
          throwsA(isA<Exception>()),
        );
      },
    );

    test(
      'HTML serves relative resources through workspace validation and closes with its owner',
      () async {
        await workspace.createDirectory('作品');
        await workspace.saveText('作品/style.css', 'body { color: red; }');
        await workspace.saveText('共享.txt', '共享');
        final server = await HtmlPreviewServer.start(
          html: '<h1>预览</h1>',
          workspacePath: '作品/index.html',
          repository: workspace,
        );
        addTearDown(server.close);
        Future<(int, String, String?)> get(Uri uri) async {
          final response = await (await httpClient.getUrl(uri)).close();
          return (
            response.statusCode,
            await utf8.decoder.bind(response).join(),
            response.headers.contentType?.mimeType,
          );
        }

        expect(await get(server.uri), (200, '<h1>预览</h1>', 'text/html'));
        expect(await get(server.uri.resolve('style.css')), (
          200,
          'body { color: red; }',
          'text/css',
        ));
        expect((await get(server.uri.resolve('../共享.txt'))).$1, 200);
        expect(
          (await get(server.uri.resolve('../../../settings/app.json'))).$1,
          404,
        );
        expect(
          (await get(server.uri.resolve('%2e%2e%2fsettings/app.json'))).$1,
          404,
        );
        expect(
          (await get(server.uri.replace(path: '/wrong-token/index.html'))).$1,
          404,
        );
        expect(server.contains(Uri.parse('file:///private')), false);
        expect(server.contains(Uri.parse('about:blank')), false);
      },
    );

    test(
      'backup keeps text attachment payloads and validates references in Markdown',
      () async {
        final attachments = await container.read(
          attachmentRepositoryProvider.future,
        );
        final draft = AttachmentRepository.prepareTextFile(
          Uint8List.fromList(utf8.encode('<h1>附件</h1>')),
          name: '页面.html',
        );
        await attachments.save(draft);
        final store = JsonFileStore(directory);
        await CharacterRepository(
          store,
        ).save(AssistantCharacter(id: 'assistant', name: '助手'));
        final now = DateTime.utc(2026);
        await ConversationRepository(store, cacheStore: store).save(
          DirectConversation(
            id: 'chat',
            name: '引用',
            characterId: 'assistant',
            createdAt: now,
            updatedAt: now,
            messages: [
              Message(
                id: 'm',
                sender: const CharacterSender('assistant'),
                createdAt: now,
                content:
                    '![[${draft.attachment.id}]] [[workspace:missing.md]] `[[ignored-id]]`',
              ),
            ],
          ),
        );
        final categories = DataCategory.values.toSet();
        final backup = await DataTransferRepository(
          directory,
        ).export(categories);
        final target = await Directory.systemTemp.createTemp(
          'silly-ref-import-',
        );
        addTearDown(() => target.delete(recursive: true));
        final transfer = DataTransferRepository(target);
        final warnings = await transfer.import(
          backup,
          categories,
          deleteOriginal: false,
        );
        expect(warnings, hasLength(1));
        expect(warnings.single, contains('missing.md'));
        await transfer.import(
          backup,
          categories,
          deleteOriginal: false,
          acceptMissingReferences: true,
        );
        final imported = AttachmentRepository(AttachmentFileStore(target));
        expect(
          (await imported.readFile(draft.attachment.id)).bytes,
          draft.bytes,
        );
      },
    );
  });

  group('Markdown rendering', () {
    late ProviderContainer container;
    late _References reader;
    late _Workspace workspace;
    setUp(() {
      workspace = _Workspace();
      container = ProviderContainer(
        overrides: [
          fileReferenceRepositoryProvider.overrideWith(
            (ref) => reader = _References(ref),
          ),
          workspaceRepositoryProvider.overrideWith((ref) async => workspace),
          htmlWebViewEnvironmentProvider.overrideWith(
            (ref) async => throw const FormatException('测试 WebView 不可用'),
          ),
        ],
        retry: (_, __) => null,
      );
      reader = container.read(fileReferenceRepositoryProvider) as _References;
    });
    tearDown(() => container.dispose());
    Future<void> render(
      WidgetTester tester,
      String text, {
      VoidCallback? onTap,
      double width = 260,
      Brightness brightness = Brightness.light,
    }) => tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(
            body: SizedBox(
              width: width,
              child: MessageMarkdown(content: text, onTap: onTap),
            ),
          ),
        ),
      ),
    );

    Future<void> renderWorkspace(WidgetTester tester, String text) async {
      workspace.documents['文档/引用.md'] = text;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: WorkspaceEditorPage(path: '文档/引用.md')),
        ),
      );
      await tester.pumpAndSettle();
      expect(reader.reads, isEmpty);
      await tester.tap(find.byTooltip('预览 Markdown'));
      await tester.pump();
    }

    testWidgets(
      'workspace Markdown keeps plain references lazy and opens workspace paths and attachment IDs',
      (tester) async {
        await renderWorkspace(tester, '''
[[workspace:文档/缺失.md|双链打开]]

[标准打开](workspace:文档/标准.md)

[[attachment-id|附件打开]]

`![[workspace:行内代码.md]]`

```text
![[workspace:代码块.md]]
```
''');
        await tester.pumpAndSettle();
        expect(reader.reads, isEmpty);
        expect(workspace.reads, ['文档/引用.md']);
        expect(find.byType(FileReferencePreview), findsNothing);
        for (final entry in {'双链打开': '文档/缺失.md', '标准打开': '文档/标准.md'}.entries) {
          await tester.tap(find.text(entry.key, findRichText: true));
          await tester.pumpAndSettle();
          expect(workspace.reads.last, entry.value);
          await tester.pageBack();
          await tester.pumpAndSettle();
        }
        expect(reader.reads, isEmpty);
        await tester.tap(find.text('附件打开', findRichText: true));
        await tester.pumpAndSettle();
        expect(reader.reads, ['attachment-id']);
        expect(find.text('第一行\n第二行'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'workspace Markdown reuses asynchronous standalone text, image and HTML previews',
      (tester) async {
        final pending = Completer<ReferenceFile>();
        reader.load = (value) {
          if (value == 'workspace:文档/说明.md') return pending.future;
          final image = value == 'image-id';
          return Future.value(
            ReferenceFile(
              reference: FileReference.parse(value),
              name: image ? '图.png' : '页面.html',
              bytes:
                  image
                      ? testPng
                      : Uint8List.fromList(utf8.encode('<h1>源码</h1>')),
              kind: image ? ReferenceFileKind.image : ReferenceFileKind.html,
              text: image ? null : '<h1>源码</h1>',
            ),
          );
        };
        const source = '''前文 ![[workspace:文档/说明.md]] 后文

![同一文件](workspace:文档/说明.md)

![](image-id)

![[workspace:页面.html]]''';
        await renderWorkspace(tester, source);
        await tester.pumpAndSettle();
        expect(find.text('正在加载文件预览…'), findsNWidgets(2));
        expect(
          reader.reads.where((v) => v == 'workspace:文档/说明.md'),
          hasLength(1),
        );
        pending.complete(_text('workspace:文档/说明.md'));
        await tester.pumpAndSettle();
        expect(find.text('第一行\n第二行'), findsNWidgets(2));
        expect(find.byType(Image), findsOneWidget);
        expect(find.text('图.png'), findsNothing);
        expect(find.text('<h1>源码</h1>'), findsNothing);
        expect(find.byTooltip('点击渲染 HTML'), findsOneWidget);
        final first = tester.getRect(find.byType(FileReferencePreview).first);
        expect(
          tester.getRect(find.text('前文 ', findRichText: true)).bottom,
          lessThanOrEqualTo(first.top),
        );
        expect(
          tester.getRect(find.textContaining('后文', findRichText: true)).top,
          greaterThanOrEqualTo(first.bottom),
        );
        await tester.ensureVisible(find.text('页面.html'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('页面.html'));
        await tester.pumpAndSettle();
        expect(find.byType(HtmlFileView), findsOneWidget);
        expect(workspace.reads.last, '页面.html');
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('编辑'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          source,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'plain references do no I/O and click the shared workspace editor without selecting the message',
      (tester) async {
        var selections = 0;
        await render(
          tester,
          '[[workspace:missing.md|打开文件]]',
          onTap: () => selections++,
        );
        await tester.pump();
        expect(reader.reads, isEmpty);
        expect(workspace.reads, isEmpty);
        await tester.tap(find.text('打开文件', findRichText: true));
        await tester.pumpAndSettle();
        expect(find.byType(WorkspaceEditorPage), findsOneWidget);
        expect(workspace.reads, ['missing.md']);
        expect(selections, 0);
      },
    );

    testWidgets(
      'previews show a placeholder, share a read, survive streaming and refresh after workspace changes',
      (tester) async {
        final pending = Completer<ReferenceFile>();
        reader.load = (_) => pending.future;
        var selections = 0;
        const content = '![[workspace:a.md|预览]] ![第二个](workspace:a.md)';
        await render(tester, content, onTap: () => selections++);
        await tester.pump();
        expect(find.text('正在加载文件预览…'), findsNWidgets(2));
        expect(reader.reads, ['workspace:a.md']);
        pending.complete(_text('workspace:a.md'));
        await tester.pumpAndSettle();
        expect(find.text('第一行\n第二行'), findsNWidgets(2));
        await render(tester, '$content\n\n正在流式追加');
        await tester.pumpAndSettle();
        expect(reader.reads, hasLength(1));
        reader.load = (value) async => _text(value, text: '修改后');
        container.read(workspaceProvider.notifier).refresh();
        await tester.pumpAndSettle();
        expect(find.text('修改后'), findsNWidgets(2));
        expect(reader.reads, hasLength(2));
        expect(tester.takeException(), isNull);
        expect(selections, 0);
      },
    );

    testWidgets(
      'missing previews can retry and code, escapes and partial tokens never load',
      (tester) async {
        reader.load = (_) => Future.error(const FormatException('文件不存在'));
        await render(
          tester,
          '![[workspace:a.md]]\n\n`![[workspace:code.md]]`\n\n\\![[workspace:escaped.md]]\n\n![[workspace:partial',
        );
        await tester.pumpAndSettle();
        expect(reader.reads, ['workspace:a.md']);
        expect(find.textContaining('文件不存在'), findsOneWidget);
        reader.load = (value) async => _text(value);
        await tester.tap(find.byTooltip('重新加载引用'));
        await tester.pumpAndSettle();
        expect(find.text('第一行\n第二行'), findsOneWidget);
        expect(reader.reads, hasLength(2));
        expect(find.byType(FileReferencePreview), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'preview references occupy separate rows among text and formatting at any width',
      (tester) async {
        for (final width in [260.0, 720.0]) {
          await render(
            tester,
            '前文 **![[workspace:a.md|双链]]** 后文 ![标准引用](workspace:b.md) 末尾',
            width: width,
          );
          await tester.pumpAndSettle();
          final previews = find.byType(FileReferencePreview);
          expect(previews, findsNWidgets(2));
          final first = tester.getRect(previews.first);
          final second = tester.getRect(previews.last);
          expect(first.width, closeTo(width, .1));
          expect(second.width, closeTo(width, .1));
          expect(
            tester.getRect(find.text('前文 ', findRichText: true)).bottom,
            lessThanOrEqualTo(first.top),
          );
          final between = tester.getRect(
            find.textContaining('后文', findRichText: true),
          );
          expect(between.top, greaterThanOrEqualTo(first.bottom));
          expect(between.bottom, lessThanOrEqualTo(second.top));
          expect(
            tester.getRect(find.textContaining('末尾', findRichText: true)).top,
            greaterThanOrEqualTo(second.bottom),
          );
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'image previews open zoomable attachments and HTML enters the shared workspace preview',
      (tester) async {
        reader.load =
            (value) async => ReferenceFile(
              reference: FileReference.parse(value),
              name: value == 'image-id' ? '图.png' : '页面.html',
              bytes:
                  value == 'image-id'
                      ? testPng
                      : Uint8List.fromList(utf8.encode('<h1>页面</h1>')),
              kind:
                  value == 'image-id'
                      ? ReferenceFileKind.image
                      : ReferenceFileKind.html,
              text: value == 'image-id' ? null : '<h1>页面</h1>',
            );
        await render(tester, '![[image-id]]\n\n![[workspace:页面.html]]');
        await tester.pumpAndSettle();
        expect(find.byType(Image), findsOneWidget);
        final imagePreview = find.byType(FileReferencePreview).first;
        expect(
          find.descendant(of: imagePreview, matching: find.byType(Text)),
          findsNothing,
        );
        expect(
          find.descendant(
            of: imagePreview,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is DecoratedBox &&
                  widget.decoration is BoxDecoration &&
                  (widget.decoration as BoxDecoration).border != null,
            ),
          ),
          findsNothing,
        );
        expect(find.text('<h1>页面</h1>'), findsNothing);
        await tester.tap(
          find.ancestor(of: find.byType(Image), matching: find.byType(InkWell)),
        );
        await tester.pumpAndSettle();
        expect(find.byType(InteractiveViewer), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.tap(find.text('页面.html'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<WorkspaceEditorPage>(find.byType(WorkspaceEditorPage))
              .initialPreview,
          true,
        );
        expect(find.byType(HtmlFileView), findsOneWidget);
        expect(find.textContaining('测试 WebView 不可用'), findsOneWidget);
        await tester.tap(find.byTooltip('编辑'));
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'HTML cards show the filename and artwork without document content in both themes',
      (tester) async {
        reader.load =
            (value) async => ReferenceFile(
              reference: FileReference.parse(value),
              name: '一个很长的网页文件名称.html',
              bytes: Uint8List.fromList(utf8.encode('<h1>不应展示的内容</h1>')),
              kind: ReferenceFileKind.html,
              text: '<h1>不应展示的内容</h1>',
            );
        for (final brightness in Brightness.values) {
          await render(
            tester,
            '![[workspace:page.html|别名]]',
            brightness: brightness,
          );
          await tester.pumpAndSettle();
          expect(find.text('一个很长的网页文件名称.html'), findsOneWidget);
          expect(find.textContaining('不应展示的内容'), findsNothing);
          expect(find.text('别名'), findsNothing);
          expect(find.byIcon(Icons.code_rounded), findsOneWidget);
          expect(find.byTooltip('点击渲染 HTML'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'preview rows keep finite intrinsic widths in Markdown tables',
      (tester) async {
        await render(tester, '| 文件 |\n| --- |\n| ![[workspace:a.md]] |');
        await tester.pumpAndSettle();
        expect(find.text('第一行\n第二行'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'standard inline data images retain their renderer without file reads',
      (tester) async {
        await render(
          tester,
          '![内嵌图片](data:image/png;base64,${base64Encode(testPng)})',
        );
        await tester.pumpAndSettle();
        expect(find.byType(Image), findsOneWidget);
        expect(reader.reads, isEmpty);
        expect(workspace.reads, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
