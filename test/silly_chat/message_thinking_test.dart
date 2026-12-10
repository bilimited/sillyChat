import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_example/silly-chat/api/chat_message.dart' as api;
import 'package:flutter_example/silly-chat/models/appearance_settings.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/widgets/app_theme.dart';
import 'package:flutter_example/silly-chat/widgets/message_bubble.dart';

void main() {
  final roleplay = RoleplayCharacter(id: 'c1', name: '角色');
  final assistant = AssistantCharacter(id: 'a1', name: '助手');

  Widget host(Widget child) => MaterialApp(
    theme: buildAppTheme(Brightness.light, const AppearanceSettings()),
    home: Scaffold(body: Center(child: SizedBox(width: 480, child: child))),
  );

  Message message(
    String id,
    MessageSender sender,
    List<MessagePart> parts, {
    MessageState state = MessageState.incomplete,
  }) => Message(
    id: id,
    sender: sender,
    parts: parts,
    createdAt: DateTime(2026),
    state: state,
  );

  // 加载动画一直在跑，pumpAndSettle 会等不到静止。
  testWidgets('角色聊天思考时气泡显示提示，且不露出思考内容', (tester) async {
    await tester.binding.setSurfaceSize(const Size(600, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      host(
        MessageBubble(
          message: message('m1', const CharacterSender('c1'), [
            MessageReasoningPart(api.ReasoningPart('先确认她的心情。')),
          ]),
          character: roleplay,
          generating: true,
          onSelect: () {},
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('正在思考', findRichText: true), findsOneWidget);
    expect(find.textContaining('先确认她的心情', findRichText: true), findsNothing);
  });

  testWidgets('正文到达后不再显示思考提示', (tester) async {
    await tester.binding.setSurfaceSize(const Size(600, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      host(
        MessageBubble(
          message: message('m2', const CharacterSender('c1'), [
            MessageReasoningPart(api.ReasoningPart('先确认她的心情。')),
            const MessageTextPart('你好，今天也请多关照。'),
          ]),
          character: roleplay,
          generating: true,
          onSelect: () {},
        ),
      ),
    );
    await tester.pump();
    // 正文按字符浮现，给流式揭示留出时间。
    await tester.pump(const Duration(seconds: 1));

    expect(find.textContaining('正在思考', findRichText: true), findsNothing);
    expect(find.textContaining('今天也请多关照', findRichText: true), findsOneWidget);
  });

  testWidgets('还没有任何输出时显示正在等待回复', (tester) async {
    await tester.binding.setSurfaceSize(const Size(600, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      host(
        MessageBubble(
          message: message('m3', const CharacterSender('c1'), const []),
          character: roleplay,
          generating: true,
          onSelect: () {},
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('正在等待回复', findRichText: true), findsOneWidget);
  });

  testWidgets('助手气泡保持原有的思考过程展示', (tester) async {
    await tester.binding.setSurfaceSize(const Size(600, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      host(
        MessageBubble(
          message: message('m4', const CharacterSender('a1'), [
            MessageReasoningPart(api.ReasoningPart('先确认她的心情。')),
          ]),
          character: assistant,
          generating: true,
          onSelect: () {},
        ),
      ),
    );
    await tester.pump();

    expect(find.text('思考过程'), findsOneWidget);
    expect(find.textContaining('正在思考', findRichText: true), findsNothing);
  });

  testWidgets('生成结束的旧消息不残留思考提示', (tester) async {
    await tester.binding.setSurfaceSize(const Size(600, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      host(
        MessageBubble(
          message: message('m5', const CharacterSender('c1'), [
            MessageReasoningPart(api.ReasoningPart('先确认她的心情。')),
          ], state: MessageState.complete),
          character: roleplay,
          onSelect: () {},
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('正在思考', findRichText: true), findsNothing);
  });
}
