import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'module_page.dart';
import 'preview_data.dart';

class SillyChatPrototypeApp extends StatefulWidget {
  const SillyChatPrototypeApp({super.key});

  @override
  State<SillyChatPrototypeApp> createState() => _SillyChatPrototypeAppState();
}

class _SillyChatPrototypeAppState extends State<SillyChatPrototypeApp> {
  ThemeMode _themeMode = ThemeMode.system;

  ThemeData _theme(Brightness brightness) => ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF587B9B),
      brightness: brightness,
    ),
    fontFamily: 'MiSans',
    appBarTheme: const AppBarTheme(centerTitle: false),
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SillyChat · 界面原型',
    debugShowCheckedModeBanner: false,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    themeMode: _themeMode,
    home: _PreviewHome(
      onThemeChanged:
          (dark) => setState(() {
            _themeMode = dark ? ThemeMode.dark : ThemeMode.light;
          }),
    ),
  );
}

class _PreviewHome extends StatefulWidget {
  const _PreviewHome({required this.onThemeChanged});
  final ValueChanged<bool> onThemeChanged;

  @override
  State<_PreviewHome> createState() => _PreviewHomeState();
}

class _PreviewHomeState extends State<_PreviewHome>
    with SingleTickerProviderStateMixin {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _expandedAssistants = <String>{};
  late final _historyTabs = TabController(length: 2, vsync: this);
  final _messages = {
    for (final chat in previewConversations)
      chat.id: List<PreviewMessage>.of(chat.messages),
  };
  final _drafts = <String, String>{};
  late PreviewConversation _selected = previewConversations.first;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    _historyTabs.dispose();
    super.dispose();
  }

  void _select(PreviewConversation chat) {
    _drafts[_selected.id] = _input.text;
    setState(() {
      _selected = chat;
      _input.text = _drafts[chat.id] ?? '';
    });
    _scrollToEnd();
  }

  void _scrollToEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && _scroll.hasClients) {
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    }
  });

  void _send() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _messages[_selected.id]!.addAll([
        PreviewMessage(text, fromUser: true),
        const PreviewMessage('这是一条原型演示回复。你可以切换会话，继续体验聊天界面。'),
      ]);
      _input.clear();
    });
    _scrollToEnd();
  }

  void _openModule(PreviewModule module) {
    _scaffoldKey.currentState!.closeDrawer();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: '/preview/${module.name}'),
        builder:
            (context) => PreviewModulePage(
              module: module,
              messages: _messages,
              onThemeChanged: widget.onThemeChanged,
              onSelected: (chat) {
                Navigator.of(context).pop();
                _select(chat);
              },
            ),
      ),
    );
  }

  Widget _conversationTile(PreviewConversation chat, {bool assistant = false}) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: ListTile(
        key: ValueKey('recent-${chat.id}'),
        dense: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        selected: _selected.id == chat.id,
        selectedTileColor: colors.secondaryContainer,
        leading:
            assistant
                ? const Icon(Icons.chat_bubble_outline_rounded, size: 18)
                : PreviewAvatar(chat),
        title: Text(chat.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle:
            assistant
                ? null
                : Text(
                  _messages[chat.id]!.last.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
        onTap: () {
          _scaffoldKey.currentState!.closeDrawer();
          _select(chat);
        },
      ),
    );
  }

  Widget _drawer() {
    final assistants = previewConversations.where(
      (chat) => chat.kind == ConversationKind.assistant,
    );
    final names = assistants.map((chat) => chat.name).toSet();
    return Drawer(
      width: math.min(MediaQuery.sizeOf(context).width * .9, 380),
      child: SafeArea(
        child: Column(
          key: const ValueKey('sidebar-scroll'),
          children: [
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 20, 12, 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'SillyChat',
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '原型预览',
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭侧边栏',
                        onPressed:
                            () => _scaffoldKey.currentState!.closeDrawer(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                for (final module in PreviewModule.values)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: ListTile(
                      key: ValueKey('module-${module.name}'),
                      leading: Icon(module.icon),
                      title: Text(module.label),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                      ),
                      onTap: () => _openModule(module),
                    ),
                  ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(24, 12, 24, 0),
                  child: Divider(),
                ),
                TabBar(
                  key: const ValueKey('history-tabs'),
                  controller: _historyTabs,
                  tabs: const [Tab(text: '角色'), Tab(text: '助手')],
                ),
              ],
            ),
            Expanded(
              child: TabBarView(
                key: const ValueKey('history-pages'),
                controller: _historyTabs,
                children: [
                  ListView(
                    key: const PageStorageKey('character-history-scroll'),
                    primary: false,
                    padding: const EdgeInsets.only(top: 8, bottom: 24),
                    children: [
                      // 示例数据每个角色只提供一个最近会话。
                      for (final chat in previewConversations.where(
                        (chat) => chat.kind == ConversationKind.character,
                      ))
                        _conversationTile(chat),
                    ],
                  ),
                  ListView(
                    key: const PageStorageKey('assistant-history-scroll'),
                    primary: false,
                    padding: const EdgeInsets.only(top: 8, bottom: 24),
                    children: [
                      for (final name in names) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
                          child: Row(
                            children: [
                              PreviewAvatar(
                                assistants.firstWhere(
                                  (chat) => chat.name == name,
                                ),
                                radius: 14,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  name,
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                              ),
                              Text(
                                '${assistants.where((chat) => chat.name == name).length}',
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            ],
                          ),
                        ),
                        for (final chat in assistants
                            .where((chat) => chat.name == name)
                            .take(
                              _expandedAssistants.contains(name)
                                  ? assistants.length
                                  : 5,
                            ))
                          _conversationTile(chat, assistant: true),
                        if (assistants
                                .where((chat) => chat.name == name)
                                .length >
                            5)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: TextButton.icon(
                              key: ValueKey('expand-$name'),
                              onPressed:
                                  () => setState(() {
                                    if (!_expandedAssistants.add(name)) {
                                      _expandedAssistants.remove(name);
                                    }
                                  }),
                              icon: Icon(
                                _expandedAssistants.contains(name)
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                              ),
                              label: Text(
                                _expandedAssistants.contains(name)
                                    ? '收起'
                                    : '展开更多',
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _message(PreviewMessage message) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment:
            message.fromUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          if (!message.fromUser) ...[
            PreviewAvatar(_selected, radius: 16),
            const SizedBox(width: 10),
          ],
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color:
                    message.fromUser
                        ? colors.primaryContainer
                        : colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Text(
                message.text,
                style: TextStyle(
                  height: 1.65,
                  color:
                      message.fromUser
                          ? colors.onPrimaryContainer
                          : colors.onSurface,
                ),
              ),
            ),
          ),
          if (message.fromUser) const SizedBox(width: 8),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    key: _scaffoldKey,
    drawer: _drawer(),
    appBar: AppBar(
      leading: IconButton(
        tooltip: '打开侧边栏',
        icon: const Icon(Icons.menu_rounded),
        onPressed: () => _scaffoldKey.currentState!.openDrawer(),
      ),
      title: Row(
        children: [
          PreviewAvatar(_selected, radius: 18),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _selected.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  _selected.kind == ConversationKind.assistant
                      ? _selected.name
                      : '原型预览 · 示例会话',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    body: SafeArea(
      top: false,
      child: Column(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: ListView(
                  key: const ValueKey('message-list'),
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
                  children: [
                    Center(
                      child: Text(
                        '示例内容 · 仅用于界面预览',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ),
                    const SizedBox(height: 24),
                    for (final message in _messages[_selected.id]!)
                      _message(message),
                  ],
                ),
              ),
            ),
          ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: _input,
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.newline,
                      decoration: InputDecoration(
                        hintText: '发送消息…',
                        filled: true,
                        fillColor:
                            Theme.of(context).colorScheme.surfaceContainerLow,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                        suffixIcon: Padding(
                          padding: const EdgeInsets.all(4),
                          child: IconButton.filled(
                            tooltip: '发送消息',
                            onPressed: _send,
                            icon: const Icon(Icons.arrow_upward_rounded),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '本地演示回复 · 不连接 AI · 重启后重置',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
