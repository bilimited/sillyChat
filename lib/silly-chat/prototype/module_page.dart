import 'package:material_ui/material_ui.dart';

import 'preview_data.dart';

/// 模块只展示路由与内容布局，不接入旧版业务、存储或 API。
class PreviewModulePage extends StatelessWidget {
  const PreviewModulePage({
    super.key,
    required this.module,
    required this.messages,
    required this.onSelected,
    required this.onThemeChanged,
  });

  final PreviewModule module;
  final Map<String, List<PreviewMessage>> messages;
  final ValueChanged<PreviewConversation> onSelected;
  final ValueChanged<bool> onThemeChanged;

  Widget _conversation(BuildContext context, PreviewConversation chat) => Card(
    elevation: 0,
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      leading: PreviewAvatar(chat),
      title: Text(chat.title),
      subtitle: Text(
        messages[chat.id]!.last.text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => onSelected(chat),
    ),
  );

  Widget _heading(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
    child: Text(title, style: Theme.of(context).textTheme.titleSmall),
  );

  List<Widget> _content(BuildContext context) {
    switch (module) {
      case PreviewModule.chats:
        final assistants = previewConversations.where(
          (chat) => chat.kind == ConversationKind.assistant,
        );
        return [
          _heading(context, '角色聊天'),
          for (final chat in previewConversations.where(
            (chat) => chat.kind == ConversationKind.character,
          ))
            _conversation(context, chat),
          for (final name in assistants.map((chat) => chat.name).toSet()) ...[
            _heading(context, name),
            for (final chat in assistants.where((chat) => chat.name == name))
              _conversation(context, chat),
          ],
        ];
      case PreviewModule.groups:
        return [
          _heading(context, '一起聊聊'),
          for (final chat in previewConversations.where(
            (chat) => chat.kind == ConversationKind.group,
          ))
            _conversation(context, chat),
        ];
      case PreviewModule.characters:
        return [
          _heading(context, '我的角色'),
          for (final chat in previewConversations.where(
            (chat) => chat.kind == ConversationKind.character,
          ))
            Card(
              elevation: 0,
              child: ListTile(
                contentPadding: const EdgeInsets.all(16),
                leading: PreviewAvatar(chat, radius: 26),
                title: Text(chat.name),
                subtitle: const Text('示例角色 · 点击开始聊天'),
                trailing: const Icon(Icons.chat_bubble_outline_rounded),
                onTap: () => onSelected(chat),
              ),
            ),
        ];
      case PreviewModule.worldBooks:
        return [
          _heading(context, '我的世界书'),
          for (final (title, description) in [
            ('雾林小镇', '地点、人物与日常故事的背景设定'),
            ('旅途手记', '沿途风景与世界观片段'),
          ])
            Card(
              elevation: 0,
              child: ExpansionTile(
                leading: const Icon(Icons.auto_stories_outlined),
                title: Text(title),
                subtitle: const Text('示例世界书'),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                    child: Text(description),
                  ),
                ],
              ),
            ),
        ];
      case PreviewModule.settings:
        return [
          _heading(context, '外观'),
          Card(
            elevation: 0,
            child: SwitchListTile(
              secondary: const Icon(Icons.dark_mode_outlined),
              title: const Text('深色模式'),
              value: Theme.of(context).brightness == Brightness.dark,
              onChanged: onThemeChanged,
            ),
          ),
          _heading(context, '关于预览'),
          const Card(
            elevation: 0,
            child: ListTile(
              leading: Icon(Icons.info_outline_rounded),
              title: Text('SillyChat 界面原型'),
              subtitle: Text(
                '用于预览导航和布局，样式并非最终设计。\n'
                '会话、角色和世界书均为示例数据，不会读取或修改现有资料。',
              ),
            ),
          ),
        ];
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(module.label)),
    body: SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              Text(
                '原型预览 · 示例数据',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              ..._content(context),
            ],
          ),
        ),
      ),
    ),
  );
}
