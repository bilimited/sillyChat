import 'package:material_ui/material_ui.dart';

enum PreviewModule {
  chats('聊天', Icons.chat_bubble_outline_rounded),
  groups('群聊', Icons.forum_outlined),
  characters('角色', Icons.people_outline_rounded),
  worldBooks('世界书', Icons.auto_stories_outlined),
  settings('设置', Icons.settings_outlined);

  const PreviewModule(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum ConversationKind { character, assistant, group }

class PreviewMessage {
  const PreviewMessage(this.text, {this.fromUser = false});
  final String text;
  final bool fromUser;
}

class PreviewConversation {
  const PreviewConversation({
    required this.id,
    required this.title,
    required this.name,
    required this.avatar,
    required this.color,
    required this.messages,
    this.kind = ConversationKind.character,
  });

  final String id;
  final String title;
  // 角色名或助手名；同一助手的多个会话共享此名称。
  final String name;
  final IconData avatar;
  final Color color;
  final ConversationKind kind;
  final List<PreviewMessage> messages;
}

final previewConversations = <PreviewConversation>[
  const PreviewConversation(
    id: 'lin',
    title: '林间',
    name: '林间',
    avatar: Icons.forest_outlined,
    color: Color(0xFF527D69),
    messages: [
      PreviewMessage('今天想去一个安静的地方。', fromUser: true),
      PreviewMessage('那就沿着林间的小路走走吧。\n\n雨刚停，树叶上还挂着水珠。前面有一家小小的书店，我们可以在那里坐一会儿。'),
      PreviewMessage('好啊，你最近在读什么？', fromUser: true),
      PreviewMessage('一本关于旅行的书。比起远方，我更喜欢那些在路上偶然遇到的小事。你呢，最近有什么想分享的吗？'),
    ],
  ),
  const PreviewConversation(
    id: 'moon',
    title: '月白',
    name: '月白',
    avatar: Icons.nightlight_outlined,
    color: Color(0xFF8576A5),
    messages: [PreviewMessage('今晚的月色很好，要一起散步吗？')],
  ),
  const PreviewConversation(
    id: 'summer',
    title: '小夏',
    name: '小夏',
    avatar: Icons.wb_sunny_outlined,
    color: Color(0xFFB98148),
    messages: [PreviewMessage('等天气放晴，我们就出发吧。')],
  ),
  for (final (index, title)
      in [
        '一个新的想法',
        '周末旅行计划',
        '读书笔记整理',
        '今天吃点什么',
        '学习计划',
        '关于时间管理',
        '待办清单',
      ].indexed)
    PreviewConversation(
      id: 'assistant-$index',
      title: title,
      name: '通用助手',
      avatar: Icons.auto_awesome_outlined,
      color: const Color(0xFF537EAF),
      kind: ConversationKind.assistant,
      messages: [PreviewMessage('我们可以一起聊聊「$title」。你想从哪里开始？')],
    ),
  for (final (index, title) in ['故事的开头', '角色对白练习'].indexed)
    PreviewConversation(
      id: 'writing-$index',
      title: title,
      name: '写作助手',
      avatar: Icons.edit_note_rounded,
      color: const Color(0xFF967057),
      kind: ConversationKind.assistant,
      messages: [PreviewMessage('关于「$title」，你希望营造什么样的氛围？')],
    ),
  const PreviewConversation(
    id: 'group-forest',
    title: '林间茶话会',
    name: '林间 · 月白 · 小夏',
    avatar: Icons.local_cafe_outlined,
    color: Color(0xFF527D69),
    kind: ConversationKind.group,
    messages: [PreviewMessage('小夏：大家都到了，今天聊点什么？')],
  ),
];

class PreviewAvatar extends StatelessWidget {
  const PreviewAvatar(this.conversation, {super.key, this.radius = 20});
  final PreviewConversation conversation;
  final double radius;

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: radius,
    backgroundColor: conversation.color.withValues(alpha: .14),
    child: Icon(conversation.avatar, color: conversation.color, size: radius),
  );
}
