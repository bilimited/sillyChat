import 'package:flutter/material.dart';

import '../../models/character.dart';
import '../../widgets/app_sidebar.dart';
import '../../widgets/conversation_history.dart';
import '../character/character_editor_page.dart';
import '../character/character_list_page.dart';
import '../chat/chat_page.dart';
import '../settings/settings_page.dart';
import '../lorebook/lorebook_list_page.dart';

/// 应用导航外壳。聊天窗口只通过回调请求导航，不创建或控制侧边栏。
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  String? _characterId;
  String? _conversationId;
  int _window = 0;

  void _select({String? characterId, String? conversationId}) {
    _scaffoldKey.currentState?.closeDrawer();
    setState(() {
      _characterId = characterId;
      _conversationId = conversationId;
      _window++;
    });
  }

  Future<void> _openCharacters() async {
    _scaffoldKey.currentState?.closeDrawer();
    final selected = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const CharacterListPage()),
    );
    if (mounted && selected != null) _select(characterId: selected);
  }

  void _editCharacter(Character character) => Navigator.of(
    context,
  ).push<Character>(
    MaterialPageRoute(
      builder:
          (_) =>
              CharacterEditorPage(kind: character.kind, character: character),
    ),
  );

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

  @override
  Widget build(BuildContext context) => Scaffold(
    key: _scaffoldKey,
    // 键盘避让由内部聊天 Scaffold 完成，避免嵌套时重复减去键盘高度。
    resizeToAvoidBottomInset: false,
    drawer: AppSidebar(
      onNewChat: () => _select(),
      onOpenCharacters: _openCharacters,
      onOpenSettings: _openSettings,
      onOpenLorebooks: () {
        _scaffoldKey.currentState?.closeDrawer();
        Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const LorebookListPage()));
      },
      history: ConversationHistory(
        selectedId: _conversationId,
        onSelected: (id) => _select(conversationId: id),
      ),
    ),
    body: ChatPage(
      key: ValueKey(_window),
      characterId: _characterId,
      conversationId: _conversationId,
      onOpenNavigation: () => _scaffoldKey.currentState?.openDrawer(),
      onChooseCharacter: _openCharacters,
      onEditCharacter: _editCharacter,
      onOpenSettings: _openSettings,
      onConversationCreated: (id) => setState(() => _conversationId = id),
    ),
  );
}
