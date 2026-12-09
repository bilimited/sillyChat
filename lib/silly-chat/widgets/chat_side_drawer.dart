import 'package:material_ui/material_ui.dart';

/// 侧栏容器。项目使用独立页签，添加入口不创建任何会话。
class ChatSideDrawer extends StatelessWidget {
  const ChatSideDrawer({
    super.key,
    required this.onClose,
    required this.onCreateChat,
    required this.onDestroyChat,
    this.sideChatId,
    this.sideChat,
    this.busy = false,
  });

  final VoidCallback onClose;
  final VoidCallback? onCreateChat;
  final VoidCallback onDestroyChat;
  final String? sideChatId;
  final Widget? sideChat;
  final bool busy;

  @override
  Widget build(BuildContext context) => Drawer(
    width: double.infinity,
    // 自定义抽屉容器不提供 DrawerController，显式指定右侧抽屉的外缘圆角。
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.horizontal(left: Radius.circular(16)),
    ),
    child: SafeArea(
      bottom: false,
      child: DefaultTabController(
        key: ValueKey(sideChatId),
        length: sideChatId == null ? 1 : 2,
        initialIndex: sideChatId == null ? 0 : 1,
        child: Builder(
          builder: (context) {
            final tabs = DefaultTabController.of(context);
            return Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TabBar(
                        labelPadding: const EdgeInsets.symmetric(horizontal: 8),
                        onTap:
                            (_) => FocusScope.of(context).requestScopeFocus(),
                        tabs: [
                          const Tab(text: '添加项目'),
                          if (sideChatId != null)
                            Tab(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Flexible(
                                    child: Text(
                                      '侧边聊天',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  IconButton(
                                    key: const ValueKey('destroy-side-chat'),
                                    tooltip: '销毁侧边聊天',
                                    onPressed: busy ? null : onDestroyChat,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 28,
                                      height: 32,
                                    ),
                                    iconSize: 18,
                                    icon: const Icon(Icons.close_rounded),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('close-side-panel'),
                      tooltip: '收起侧边栏',
                      onPressed: onClose,
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                  ],
                ),
                Expanded(
                  child: ListenableBuilder(
                    listenable: tabs,
                    builder:
                        (context, _) => IndexedStack(
                          index: tabs.index,
                          children: [
                            Center(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      '添加到侧边栏',
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 16),
                                    FilledButton.icon(
                                      key: const ValueKey('create-side-chat'),
                                      onPressed:
                                          busy || sideChatId != null
                                              ? null
                                              : onCreateChat,
                                      icon: const Icon(
                                        Icons.add_comment_outlined,
                                      ),
                                      label: Text(busy ? '正在处理…' : '创建侧边聊天'),
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      sideChatId == null
                                          ? '使用内置助手，继承当前聊天的上下文。'
                                          : '已创建侧边聊天，可在页签中继续。',
                                      textAlign: TextAlign.center,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (sideChat != null)
                              ExcludeFocus(
                                excluding: tabs.index != 1,
                                child: sideChat!,
                              ),
                          ],
                        ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
