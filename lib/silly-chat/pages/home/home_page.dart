import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/conversation.dart';
import '../../notifiers/chat_notifier.dart';
import '../../notifiers/character_notifier.dart';
import '../../notifiers/side_chat_notifier.dart';
import '../../widgets/character_avatar.dart';
import '../../widgets/chat_side_drawer.dart';
import '../../widgets/side_drawer_layout.dart';
import '../../widgets/app_sidebar.dart';
import '../../widgets/conversation_history.dart';
import '../character/character_list_page.dart';
import '../group/group_list_page.dart';
import '../chat/chat_page.dart';
import '../settings/settings_page.dart';
import '../lorebook/lorebook_list_page.dart';
import '../workspace/workspace_page.dart';

/// 应用导航外壳。聊天窗口只通过回调请求导航，不创建或控制侧边栏。
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  String? _characterId;
  String? _groupId;
  String? _conversationId;
  int _window = 0;
  bool _sidePanelOpen = false;
  bool _sideChatBusy = false;
  Future<String> Function()? _ensureSideSource;

  void _select({String? characterId, String? conversationId, String? groupId}) {
    _scaffoldKey.currentState?.closeDrawer();
    setState(() {
      _characterId = characterId;
      _groupId = groupId;
      _conversationId = conversationId;
      _sidePanelOpen = false;
      _ensureSideSource = null;
      _window++;
    });
  }

  /// 新聊天沿用当前打开聊天的角色或群聊；没有来源时保持空白新聊天。
  void _startNewChat() {
    final id = _conversationId;
    final conversation =
        id == null ? null : ref.read(chatProvider(id)).asData?.value;
    switch (conversation) {
      case DirectConversation(:final characterId):
        _select(characterId: characterId);
      case GroupConversation(:final groupId):
        _select(groupId: groupId);
      default:
        // 会话尚未创建时沿用当前草稿选的来源。
        _select(characterId: _characterId, groupId: _groupId);
    }
  }

  Future<void> _openGroups() async {
    _scaffoldKey.currentState?.closeDrawer();
    final selected = await Navigator.of(context).push<GroupChatSelection>(
      MaterialPageRoute(builder: (_) => const GroupListPage()),
    );
    if (mounted && selected != null) {
      _select(
        groupId: selected.groupId,
        conversationId: selected.conversationId,
      );
    }
  }

  Future<void> _openCharacters() async {
    _scaffoldKey.currentState?.closeDrawer();
    final selected = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const CharacterListPage()),
    );
    if (mounted && selected != null) _select(characterId: selected);
  }

  void _openSettings() {
    _scaffoldKey.currentState?.closeDrawer();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder:
            (_) => SettingsPage(
              characterId: _characterId,
              conversationId: _conversationId,
            ),
      ),
    );
  }

  void _openSidePanel(Future<String> Function() ensureSource) {
    setState(() {
      _ensureSideSource = ensureSource;
      _sidePanelOpen = true;
    });
  }

  void _hideSidePanel() {
    setState(() => _sidePanelOpen = false);
  }

  Future<void> _createSideChat() async {
    final ensureSource = _ensureSideSource;
    if (ensureSource == null || _sideChatBusy) return;
    final sessions = ref.read(sideChatsProvider.notifier);
    setState(() => _sideChatBusy = true);
    try {
      final sourceId = await ensureSource();
      await sessions.open(sourceId);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('创建侧边聊天失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _sideChatBusy = false);
    }
  }

  Future<void> _destroySideChat(String sourceId) async {
    if (_sideChatBusy) return;
    setState(() => _sideChatBusy = true);
    try {
      await ref.read(sideChatsProvider.notifier).close(sourceId);
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('销毁侧边聊天失败：$error')));
    } finally {
      if (mounted) setState(() => _sideChatBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(activeUserCharacterProvider, (previous, next) {
      final before = previous?.asData?.value.id;
      final after = next.asData?.value.id;
      if (before != null && after != null && before != after) _select();
    });
    final sideId = ref.watch(sideChatsProvider)[_conversationId];
    final mainChat = ChatPage(
      key: ValueKey(_window),
      characterId: _characterId,
      groupId: _groupId,
      conversationId: _conversationId,
      onOpenNavigation: () => _scaffoldKey.currentState?.openDrawer(),
      onChooseCharacter: _openCharacters,
      onConversationCreated: (id) => setState(() => _conversationId = id),
      onOpenSidePanel: _openSidePanel,
    );
    final sourceId = _conversationId;
    final sideChat =
        sideId == null || sourceId == null
            ? null
            : ChatPage(
              key: ValueKey('side-chat-$sideId'),
              conversationId: sideId,
            );
    return Scaffold(
      key: _scaffoldKey,
      // 键盘避让由内部聊天 Scaffold 完成，避免嵌套时重复减去键盘高度。
      resizeToAvoidBottomInset: false,
      drawer: AppSidebar(
        onNewChat: _startNewChat,
        onOpenCharacters: _openCharacters,
        onOpenGroups: _openGroups,
        accountButton: Consumer(
          builder: (context, ref, _) {
            final user = ref.watch(activeUserCharacterProvider).asData?.value;
            return IconButton(
              key: const ValueKey('open-settings'),
              tooltip: user == null ? '设置' : '设置（${user.name}）',
              onPressed: _openSettings,
              icon: CharacterAvatar(character: user, radius: 18),
            );
          },
        ),
        onOpenWorkspace: () {
          _scaffoldKey.currentState?.closeDrawer();
          Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const WorkspacePage()));
        },
        onOpenLorebooks: () {
          _scaffoldKey.currentState?.closeDrawer();
          Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const LorebookListPage()));
        },
        history: ConversationHistory(
          key: ValueKey(
            ref.watch(activeUserCharacterProvider).asData?.value.id,
          ),
          selectedId: _conversationId,
          onSelected: (id) => _select(conversationId: id),
          onNewCharacterChat: (id) => _select(characterId: id),
          onNewGroupChat: (id) => _select(groupId: id),
        ),
      ),
      body: SideDrawerLayout(
        open: _sidePanelOpen,
        onClose: _hideSidePanel,
        body: mainChat,
        drawer: ChatSideDrawer(
          onClose: _hideSidePanel,
          onCreateChat: _ensureSideSource == null ? null : _createSideChat,
          onDestroyChat: () {
            if (sourceId != null) _destroySideChat(sourceId);
          },
          sideChatId: sideId,
          sideChat: sideChat,
          busy: _sideChatBusy,
        ),
      ),
    );
  }
}
