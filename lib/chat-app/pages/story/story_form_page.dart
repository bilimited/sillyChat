import 'package:material_ui/material_ui.dart';
import 'package:flutter_example/chat-app/models/character_model.dart';
import 'package:flutter_example/chat-app/models/lorebook_model.dart';
import 'package:flutter_example/chat-app/models/memory_model.dart';
import 'package:flutter_example/chat-app/models/story_model.dart';
import 'package:flutter_example/chat-app/widgets/common/memory_editor_widget.dart';
import 'package:flutter_example/chat-app/pages/common/category_manage_page.dart';
import 'package:flutter_example/chat-app/pages/character/edit_character_page.dart';
import 'package:flutter_example/chat-app/pages/chat_options/chat_options_manager.dart';
import 'package:flutter_example/chat-app/pages/lorebooks/lorebook_editor.dart';
import 'package:flutter_example/chat-app/providers/character_controller.dart';
import 'package:flutter_example/chat-app/providers/chat_option_controller.dart';
import 'package:flutter_example/chat-app/providers/lorebook_controller.dart';
import 'package:flutter_example/chat-app/providers/story_controller.dart';
import 'package:flutter_example/chat-app/utils/customNav.dart';
import 'package:flutter_example/chat-app/widgets/common/avatar_image.dart';
import 'package:flutter_example/chat-app/widgets/chat/member_selector.dart';
import 'package:get/get.dart';
import 'package:uuid/uuid.dart';

class StoryFormPage extends StatefulWidget {
  StoryFormPage({super.key, this.initialStory});

  final StoryModel? initialStory;

  @override
  State<StoryFormPage> createState() => _StoryFormPageState();
}

class _StoryFormPageState extends State<StoryFormPage>
    with SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final StoryController _storyController = Get.find<StoryController>();
  final CharacterController _characterController =
      Get.find<CharacterController>();
  final LoreBookController _lorebookController = Get.find<LoreBookController>();
  final ChatOptionController _chatOptionController =
      Get.find<ChatOptionController>();

  late TabController _tabController;
  late TextEditingController _nameController;
  late TextEditingController _remarkController;
  late TextEditingController _promptController;
  late TextEditingController _categoryController;

  late String _storyId;
  late List<int> _characterIds;
  late List<int> _lorebookIds;
  int? _chatOptionId;
  late MemoryModel _memory;

  bool get _isEditing => widget.initialStory != null;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);

    final story = widget.initialStory;
    _storyId = story?.id ?? const Uuid().v4();
    _nameController = TextEditingController(text: story?.name ?? '');
    _remarkController = TextEditingController(text: story?.remark ?? '');
    _promptController = TextEditingController(text: story?.story_prompt ?? '');
    _categoryController = TextEditingController(text: story?.category ?? '');
    _characterIds = List<int>.from(story?.characterIds ?? []);
    _lorebookIds = List<int>.from(story?.lorebookIds ?? []);
    _chatOptionId = story?.chatOptionId;
    _memory = story?.memory ?? MemoryModel();

    if (_chatOptionId != null &&
        !_chatOptionController.chatOptions.any((o) => o.id == _chatOptionId)) {
      _chatOptionId = null;
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _nameController.dispose();
    _remarkController.dispose();
    _promptController.dispose();
    _categoryController.dispose();
    super.dispose();
  }

  // --- Save ---

  Future<void> _save() async {
    final name = _nameController.text.trim();
    final remark = _remarkController.text.trim();
    final prompt = _promptController.text.trim();
    final category = _categoryController.text.trim();

    if (_isEditing && widget.initialStory != null) {
      final updated = widget.initialStory!.copyWith(
        name: name,
        remark: remark,
        story_prompt: prompt,
        category: category,
        characterIds: _characterIds,
        lorebookIds: _lorebookIds,
        chatOptionId: _chatOptionId,
        memory: _memory,
      );
      await _storyController.updateStory(updated);
    } else {
      final newStory = StoryModel(
        id: _storyId,
        name: name,
        remark: remark,
        story_prompt: prompt,
        category: category,
        characterIds: _characterIds,
        lorebookIds: _lorebookIds,
        chatOptionId: _chatOptionId,
      )..memory = _memory;
      await _storyController.addStory(newStory);
    }
  }

  void _toggleMember(int characterId) {
    setState(() {
      if (_characterIds.contains(characterId)) {
        _characterIds.remove(characterId);
      } else {
        _characterIds.add(characterId);
      }
    });
  }

  void _showCreateTempCharacterDialog() {
    final nameCtrl = TextEditingController();
    final briefCtrl = TextEditingController();

    Get.dialog(AlertDialog(
      title: const Text('创建临时角色'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: nameCtrl,
            decoration: const InputDecoration(labelText: '角色名称'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: briefCtrl,
            decoration: const InputDecoration(labelText: '简介'),
            maxLines: 3,
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Get.back(), child: const Text('取消')),
        TextButton(
          onPressed: () {
            final name = nameCtrl.text.trim();
            if (name.isEmpty) return;
            final char = CharacterModel(
              id: DateTime.now().millisecondsSinceEpoch,
              remark: name,
              roleName: name,
              avatar: '',
              category: '临时角色',
              bindStoryId: _storyId,
              brief: briefCtrl.text.trim(),
            );
            _characterController.addCharacter(char);
            Get.back();
          },
          child: const Text('确认'),
        ),
      ],
    ));
  }

  void _deleteTempCharacter(int id) async {
    await _characterController.deleteCharacter(id);
    setState(() {});
  }

  // --- Lorebook binding ---

  void _onBindLorebook() {
    final availableBooks = _lorebookController.lorebooks
        .where((lb) => !_lorebookIds.contains(lb.id))
        .toList();

    Get.dialog(AlertDialog(
      title: const Text('绑定世界书'),
      content: SizedBox(
        width: double.maxFinite,
        child: availableBooks.isEmpty
            ? const Text("暂无可用世界书")
            : ListView.builder(
                shrinkWrap: true,
                itemCount: availableBooks.length,
                itemBuilder: (_, i) => ListTile(
                  title: Text(availableBooks[i].name),
                  subtitle: Text("共 ${availableBooks[i].items.length} 条条目"),
                  onTap: () {
                    setState(() => _lorebookIds.add(availableBooks[i].id));
                    Get.back();
                  },
                ),
              ),
      ),
    ));
  }

  void _onCreateAndBindLorebook() async {
    final lb = LorebookModel.emptyWorldBook();
    _lorebookController.addLorebook(lb);
    setState(() => _lorebookIds.add(lb.id));
    await customNavigate(LoreBookEditorPage(lorebook: lb), context: context);
        setState(() {
      
    });
  }

  // --- Tab views ---

  Widget _buildBasicInfoTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextFormField(
          controller: _nameController,
          decoration: InputDecoration(
            labelText: '名称',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          validator: (v) => (v == null || v.trim().isEmpty) ? '请输入故事名称' : null,
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _remarkController,
          decoration: InputDecoration(
            labelText: '备注',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          maxLines: 2,
        ),
        const SizedBox(height: 16),
        _buildCategoryField(),
        const SizedBox(height: 16),
        TextFormField(
          controller: _promptController,
          decoration: InputDecoration(
            labelText: '提示词',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            alignLabelWithHint: true,
          ),
          maxLines: 8,
          minLines: 4,
          validator: (v) => (v == null || v.trim().isEmpty) ? '请输入故事提示词' : null,
        ),
        const SizedBox(height: 24),
        _buildSectionTitle('参与角色'),
        const SizedBox(height: 8),
        Builder(builder: (context) {
          final selectedChars = _characterIds
              .map((id) => Get.find<CharacterController>().getCharacterById(id))
              .toList();

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (selectedChars.isNotEmpty)
                ...selectedChars.map((char) => ListTile(
                      leading: AvatarImage.round(char.avatar, 18),
                      title: Text(char.roleName),
                      trailing: IconButton(
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed: () => _toggleMember(char.id),
                      ),
                    )),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => _showMemberSelector(context),
                icon: const Icon(Icons.person_add),
                label: const Text('添加角色'),
              ),
            ],
          );
        }),
        const SizedBox(height: 24),
        _buildSectionTitle('临时角色'),
        const SizedBox(height: 8),
        Obx(() {
          final tempChars =
              _characterController.getCharactersByStoryId(_storyId);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (tempChars.isNotEmpty)
                ...tempChars.map((char) => ListTile(
                      leading: AvatarImage.round(char.avatar, 18),
                      title: Text(char.roleName),
                      subtitle: char.brief?.isNotEmpty == true
                          ? Text(char.brief!,maxLines: 1,)
                          : null,
                      trailing: IconButton(
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed: () => _deleteTempCharacter(char.id),
                      ),
                      onTap: () => customNavigate(
                        EditCharacterPage(characterId: char.id),
                        context: context,
                      ),
                    )),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _showCreateTempCharacterDialog,
                icon: const Icon(Icons.person_add_alt_1),
                label: const Text('添加临时角色'),
              ),
            ],
          );
        }),
      ],
    );
  }

  Widget _buildAdvancedTab() {
    final theme = Theme.of(context);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // --- 世界书绑定 ---
        _buildSectionTitle('世界书绑定'),
        const SizedBox(height: 8),
        if (_lorebookIds.isEmpty)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text('未绑定任何世界书',
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
          )
        else
          ..._lorebookIds.map((id) {
            final lb = _lorebookController.getLorebookById(id);
            return ListTile(
              title: Text(lb?.name ?? '未知世界书'),
              subtitle: Text("共 ${lb?.items.length ?? 0} 条条目"),
              trailing: IconButton(
                icon: const Icon(Icons.link_off),
                onPressed: () => setState(() => _lorebookIds.remove(id)),
              ),
              onTap: () => lb != null
                  ? customNavigate(LoreBookEditorPage(lorebook: lb),
                      context: context)
                  : null,
            );
          }),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            TextButton.icon(
              onPressed: _onBindLorebook,
              icon: const Icon(Icons.link),
              label: const Text('选择已有'),
            ),
            TextButton.icon(
              onPressed: _onCreateAndBindLorebook,
              icon: const Icon(Icons.add),
              label: const Text('新建绑定'),
            ),
          ],
        ),
        const SizedBox(height: 24),

        // --- 聊天预设 ---
        _buildSectionTitle('聊天预设'),
        const SizedBox(height: 8),
        Obx(() {
          return Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int?>(
                  value: _chatOptionId,
                  decoration: const InputDecoration(
                    labelText: '绑定预设',
                    border: OutlineInputBorder(),
                  ),
                  hint: const Text('无 (使用默认)'),
                  items: [
                    const DropdownMenuItem<int?>(
                        value: null, child: Text('无 (使用默认)')),
                    ..._chatOptionController.chatOptions
                        .map((opt) => DropdownMenuItem<int?>(
                              value: opt.id,
                              child: Text(opt.name,
                                  overflow: TextOverflow.ellipsis),
                            )),
                  ],
                  onChanged: (v) => setState(() => _chatOptionId = v),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.settings_suggest),
                onPressed: () =>
                    customNavigate(ChatOptionsManagerPage(), context: context),
              ),
            ],
          );
        }),
      ],
    );
  }

  Widget _buildMemoryTab() {
    return MemoryEditorWidget(
      memory: _memory,
      onChanged: (updated) => setState(() => _memory = updated),
    );
  }

  void _showMemberSelector(BuildContext context) {
    Get.dialog(StatefulBuilder(
      builder: (dialogContext, dialogSetState) {
        return AlertDialog(
          title: const Text('选择角色'),
          content: SizedBox(
            width: double.maxFinite,
            height: MediaQuery.of(context).size.height * 0.6,
            child: MemberSelector(
              selectedMembers: _characterIds,
              onToggleMember: (id) {
                _toggleMember(id);
                dialogSetState(() {});
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Get.back(),
              child: const Text('完成'),
            ),
          ],
        );
      },
    ));
  }

  Widget _buildSectionTitle(String title) {
    return Text(title,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold));
  } 

  Widget _buildCategoryField() {
    return Obx(() {
      final configs = _storyController.categoryConfigs.toList()
        ..sort((a, b) => a.order.compareTo(b.order));
      final currentValue = _categoryController.text.trim();
      final isInConfig = configs.any((c) => c.name == currentValue);

      return Row(
        children: [
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue:
                  currentValue.isNotEmpty && isInConfig ? currentValue : null,
              decoration: const InputDecoration(
                labelText: '分类',
                hintText: '未分类',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(12)),
                ),
              ),
              items: [
                const DropdownMenuItem<String>(
                  value: null,
                  child: Text('未分类'),
                ),
                ...configs.map(
                  (c) => DropdownMenuItem<String>(
                    value: c.name,
                    child: Text(c.name),
                  ),
                ),
              ],
              onChanged: (v) => _categoryController.text = v ?? '',
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.label_outline, size: 20),
            onPressed: () => customNavigate(
              CategoryManagePage(
                title: '故事分组',
                categories: _storyController.categoryConfigs,
                entityCount: (name) => _storyController.stories
                    .where((s) => s.category == name)
                    .length,
                onAdd: (name) => _storyController.addCategory(name),
                onRename: (oldName, newName) =>
                    _storyController.renameCategory(oldName, newName),
                onDelete: (name) => _storyController.deleteCategory(name),
                onReorder: (oldIndex, newIndex) =>
                    _storyController.reorderCategories(oldIndex, newIndex),
              ),
              context: context,
            ),
            tooltip: '管理分组',
          ),
        ],
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return PopScope(
      onPopInvokedWithResult: (didPop, result) => _save(),
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isEditing ? '编辑故事' : '添加故事'),
          backgroundColor: colorScheme.primaryContainer,
          foregroundColor: colorScheme.onPrimaryContainer,
          bottom: TabBar(
            controller: _tabController,
            tabs: const [
              Tab(text: '基本信息'),
              Tab(text: '高级设置'),
              Tab(text: '记忆'),
            ],
          ),
        ),
        body: SafeArea(
          child: Form(
            key: _formKey,
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildBasicInfoTab(),
                _buildAdvancedTab(),
                _buildMemoryTab(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
