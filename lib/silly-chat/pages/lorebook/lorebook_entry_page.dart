import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../models/lorebook.dart';
import '../../models/preset.dart';

String lorebookPositionLabel(LorebookPosition position) => switch (position) {
  SlotPosition(:final slotKey) => switch (slotKey) {
    'before_character' => '角色定义之前',
    'after_character' => '角色定义之后',
    _ => '插槽：$slotKey',
  },
  HistoryDepthPosition(:final depth) => '历史深度 $depth',
};

class LorebookEntryPage extends StatefulWidget {
  const LorebookEntryPage({super.key, this.entry});
  final LorebookEntry? entry;

  @override
  State<LorebookEntryPage> createState() => _LorebookEntryPageState();
}

class _LorebookEntryPageState extends State<LorebookEntryPage> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _content;
  late final TextEditingController _slot;
  late final TextEditingController _depth;
  late String _position;
  late PromptRole _role;
  late bool _enabled;

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    final position = entry?.position;
    final slot =
        position is SlotPosition ? position.slotKey : 'before_character';
    _name = TextEditingController(text: entry?.name ?? '');
    _content = TextEditingController(text: entry?.content ?? '');
    _slot = TextEditingController(text: slot);
    _depth = TextEditingController(
      text: '${position is HistoryDepthPosition ? position.depth : 0}',
    );
    _position =
        position is HistoryDepthPosition
            ? 'history'
            : {'before_character', 'after_character'}.contains(slot)
            ? slot
            : 'custom';
    _role = entry?.role ?? PromptRole.system;
    _enabled = entry?.enabled ?? true;
  }

  @override
  void dispose() {
    for (final controller in [_name, _content, _slot, _depth]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _apply() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(
      context,
      LorebookEntry(
        id: widget.entry?.id ?? const Uuid().v4(),
        name: _name.text.trim(),
        content: _content.text,
        enabled: _enabled,
        role: _role,
        position:
            _position == 'history'
                ? HistoryDepthPosition(int.parse(_depth.text.trim()))
                : SlotPosition(
                  _position == 'custom' ? _slot.text.trim() : _position,
                ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.entry == null ? '添加条目' : '编辑条目'),
      leading: IconButton(
        tooltip: '取消',
        onPressed: () => Navigator.pop(context),
        icon: const Icon(Icons.close),
      ),
      actions: [
        TextButton(
          key: const ValueKey('apply-lore-entry'),
          onPressed: _apply,
          child: const Text('完成'),
        ),
      ],
    ),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                key: const ValueKey('lore-entry-name'),
                controller: _name,
                decoration: const InputDecoration(labelText: '条目名称'),
                validator:
                    (value) =>
                        value == null || value.trim().isEmpty
                            ? '请输入条目名称'
                            : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: const ValueKey('lore-entry-content'),
                controller: _content,
                minLines: 12,
                maxLines: null,
                decoration: const InputDecoration(
                  labelText: '正文',
                  helperText: '正文为空时不插入上下文。',
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<PromptRole>(
                key: const ValueKey('lore-entry-role'),
                initialValue: _role,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '消息角色'),
                items: [
                  for (final role in PromptRole.values)
                    DropdownMenuItem(
                      value: role,
                      child: Text(switch (role) {
                        PromptRole.system => '系统（system）',
                        PromptRole.user => '用户（user）',
                        PromptRole.assistant => '助手（assistant）',
                      }),
                    ),
                ],
                onChanged: (role) => setState(() => _role = role!),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                key: const ValueKey('lore-entry-position'),
                initialValue: _position,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '插入位置'),
                items: const [
                  DropdownMenuItem(
                    value: 'before_character',
                    child: Text('角色定义之前'),
                  ),
                  DropdownMenuItem(
                    value: 'after_character',
                    child: Text('角色定义之后'),
                  ),
                  DropdownMenuItem(value: 'custom', child: Text('自定义预设插槽')),
                  DropdownMenuItem(value: 'history', child: Text('按历史深度插入')),
                ],
                onChanged: (position) => setState(() => _position = position!),
              ),
              const SizedBox(height: 16),
              if (_position == 'custom')
                TextFormField(
                  key: const ValueKey('lore-entry-slot'),
                  controller: _slot,
                  decoration: const InputDecoration(
                    labelText: '插槽键',
                    helperText: '须与预设中启用的世界书插槽键一致，否则跳过。',
                    helperMaxLines: 3,
                  ),
                  validator:
                      (value) =>
                          value == null || value.trim().isEmpty
                              ? '请输入插槽键'
                              : null,
                )
              else if (_position == 'history')
                TextFormField(
                  key: const ValueKey('lore-entry-depth'),
                  controller: _depth,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '历史深度',
                    helperText: '0 为历史末尾，1 为最后一条消息前；超出历史长度时插入开头。',
                    helperMaxLines: 3,
                  ),
                  validator: (value) {
                    final depth = int.tryParse(value?.trim() ?? '');
                    return depth == null || depth < 0 ? '请输入非负整数' : null;
                  },
                )
              else
                const Text('通过预设中的对应世界书插槽插入；插槽缺失或停用时跳过。'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('启用条目'),
                subtitle: const Text('世界书激活时，所有启用的非空条目都会参与插入。'),
                value: _enabled,
                onChanged: (value) => setState(() => _enabled = value),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
