import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_example/silly-chat/models/appearance_settings.dart';
import 'package:flutter_example/silly-chat/models/file_reference.dart';
import 'package:flutter_example/silly-chat/notifiers/file_reference_notifier.dart';
import 'package:flutter_example/silly-chat/widgets/app_theme.dart';
import 'package:flutter_example/silly-chat/widgets/file_reference/file_reference_view.dart';
import 'package:flutter_example/silly-chat/widgets/markdown_document.dart';
import 'package:flutter_example/silly-chat/widgets/message_markdown.dart';

void main() {
  ThemeData theme() =>
      buildAppTheme(Brightness.light, const AppearanceSettings());

  Widget host(Widget child) => ProviderScope(
    overrides: [
      fileReferenceProvider.overrideWith(
        (ref, value) async => ReferenceFile(
          reference: FileReference.parse(value),
          name: 'x.png',
          bytes: Uint8List(0),
          kind: ReferenceFileKind.image,
        ),
      ),
    ],
    child: MaterialApp(theme: theme(), home: Scaffold(body: child)),
  );

  testWidgets('消息正文渲染标题、强调、列表、引用、表格和代码块', (tester) async {
    await tester.pumpWidget(
      host(
        const MessageMarkdown(
          content:
              '# 标题\n\n**粗体**与 `code`\n\n- 列表项\n\n> 引用\n\n'
              '| a | b |\n| - | - |\n| 1 | 2 |\n\n```dart\nfinal x = 1;\n```',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('标题', findRichText: true), findsOneWidget);
    expect(find.textContaining('粗体', findRichText: true), findsOneWidget);
    expect(find.textContaining('列表项', findRichText: true), findsOneWidget);
    expect(find.textContaining('引用', findRichText: true), findsOneWidget);
    expect(
      find.textContaining('final x = 1', findRichText: true),
      findsWidgets,
    );
  });

  testWidgets('双链变成链接文字，预览行拆成独立预览块', (tester) async {
    await tester.pumpWidget(
      host(
        const MarkdownDocument(
          content:
              '见 [[workspace:文档/说明.md|说明文档]]。\n\n'
              '![[workspace:图片/示例.png]]\n\n'
              '后面还有正文。',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('说明文档', findRichText: true), findsOneWidget);
    expect(find.byType(FileReferencePreview), findsOneWidget);
    expect(find.textContaining('后面还有正文', findRichText: true), findsOneWidget);
  });

  testWidgets('窄气泡里宽表格与长代码行不溢出', (tester) async {
    await tester.pumpWidget(
      host(
        const SizedBox(
          width: 280,
          child: MessageMarkdown(
            content:
                '| 很长的表头一 | 很长的表头二 | 很长的表头三 |\n'
                '| - | - | - |\n'
                '| 内容一 | 内容二 | 内容三 |\n\n'
                '```dart\n'
                'final veryLongLine = someFunction(argumentOne, argumentTwo, argumentThree);\n'
                '```',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('很长的表头一', findRichText: true), findsOneWidget);
  });

  test('行内代码与转义不参与双链解析', () {
    expect(
      linkFileReferences('`[[workspace:a.md]]` 与 \\[[workspace:b.md]]'),
      '`[[workspace:a.md]]` 与 \\[[workspace:b.md]]',
    );
    expect(
      linkFileReferences('[[workspace:文档/说明.md]]'),
      '[说明.md](workspace:%E6%96%87%E6%A1%A3/%E8%AF%B4%E6%98%8E.md)',
    );
    expect(linkFileReferences('[[workspace:a.md|标题]]'), '[标题](workspace:a.md)');
  });
}
