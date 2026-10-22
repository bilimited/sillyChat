import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/character.dart';
import '../../widgets/character_avatar.dart';
import '../../notifiers/character_notifier.dart';

class CharacterEditorPage extends ConsumerStatefulWidget {
  CharacterEditorPage({super.key, required this.kind, this.character})
    : assert(character == null || character.kind == kind);

  final CharacterKind kind;
  final Character? character;

  @override
  ConsumerState<CharacterEditorPage> createState() =>
      _CharacterEditorPageState();
}

class _CharacterEditorPageState extends ConsumerState<CharacterEditorPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _prompt;
  late final TextEditingController _brief;
  late final List<CharacterRelation> _relations;
  bool _saving = false;
  bool _allowPop = false;

  bool get _isRoleplay => widget.kind == CharacterKind.roleplay;
  String get _label => _isRoleplay ? '角色' : '助手';

  @override
  void initState() {
    super.initState();
    final original = widget.character;
    _name = TextEditingController(text: original?.name ?? '');
    _prompt = TextEditingController(text: original?.prompt ?? '');
    _brief = TextEditingController(
      text: original is RoleplayCharacter ? original.brief : '',
    );
    _relations =
        original is RoleplayCharacter ? List.of(original.relations) : [];
    for (final controller in [_name, _prompt, _brief]) {
      controller.addListener(_changed);
    }
  }

  void _changed() => setState(() {});

  bool get _dirty {
    final original = widget.character;
    final originalRelations =
        original is RoleplayCharacter
            ? original.relations
            : <CharacterRelation>[];
    return _name.text != (original?.name ?? '') ||
        _prompt.text != (original?.prompt ?? '') ||
        _brief.text != (original is RoleplayCharacter ? original.brief : '') ||
        _relations.length != originalRelations.length ||
        _relations.indexed.any((entry) {
          final previous = originalRelations[entry.$1];
          return entry.$2.targetCharacterId != previous.targetCharacterId ||
              entry.$2.description != previous.description;
        });
  }

  @override
  void dispose() {
    for (final controller in [_name, _prompt, _brief]) {
      controller.removeListener(_changed);
      controller.dispose();
    }
    super.dispose();
  }

  void _finish([Character? saved]) {
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(saved);
    });
  }

  Future<void> _requestClose() async {
    if (_saving) return;
    if (_dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder:
            (context) => AlertDialog(
              title: const Text('放弃未保存的修改？'),
              content: const Text('返回后，本次修改将不会保存。'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('继续编辑'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('放弃修改'),
                ),
              ],
            ),
      );
      if (discard != true || !mounted) return;
    }
    if (mounted) _finish();
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      final notifier = ref.read(charactersProvider.notifier);
      final original = widget.character;
      final name = _name.text.trim();
      late final Character saved;
      if (original != null) {
        saved =
            original is RoleplayCharacter
                ? original.copyWith(
                  name: name,
                  prompt: _prompt.text,
                  brief: _brief.text,
                  relations: _relations,
                )
                : original.copyWith(name: name, prompt: _prompt.text);
        await notifier.save(saved);
      } else if (_isRoleplay) {
        saved = await notifier.createRoleplay(
          name,
          prompt: _prompt.text,
          brief: _brief.text,
          relations: _relations,
        );
      } else {
        saved = await notifier.createAssistant(name, prompt: _prompt.text);
      }
      if (mounted) _finish(saved);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('保存失败，修改已保留，请重试')));
    }
  }

  Future<void> _editRelation(List<Character> characters, [int? index]) async {
    final relation = await showDialog<CharacterRelation>(
      context: context,
      builder:
          (_) => _RelationDialog(
            candidates:
                characters
                    .where((character) => character.id != widget.character?.id)
                    .toList(),
            relation: index == null ? null : _relations[index],
          ),
    );
    if (!mounted || relation == null) return;
    setState(() {
      if (index == null) {
        _relations.add(relation);
      } else {
        _relations[index] = relation;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final characters = ref.watch(charactersProvider).asData?.value.items;
    final candidates = characters ?? <Character>[];
    return PopScope(
      canPop: _allowPop || (!_dirty && !_saving),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _requestClose();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _saving ? null : _requestClose),
          title: Text('${widget.character == null ? '新建' : '编辑'}$_label'),
          actions: [
            TextButton.icon(
              key: const ValueKey('save-character'),
              onPressed: _saving ? null : _save,
              icon:
                  _saving
                      ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                      : const Icon(Icons.check_rounded),
              label: const Text('保存'),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Form(
                key: _formKey,
                child: ListView(
                  key: const ValueKey('character-editor-form'),
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
                  children: [
                    Row(
                      children: [
                        CharacterAvatar(
                          character: widget.character,
                          kind: widget.kind,
                          radius: 36,
                        ),
                        const SizedBox(width: 20),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _label,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _isRoleplay
                                    ? '记录人物设定，让角色更鲜明。'
                                    : '用提示词定义助手的工作方式。',
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 28),
                    TextFormField(
                      key: const ValueKey('character-name'),
                      controller: _name,
                      enabled: !_saving,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: '名称',
                        hintText: '给$_label起一个名字',
                      ),
                      validator:
                          (value) =>
                              value == null || value.trim().isEmpty
                                  ? '请输入名称'
                                  : null,
                    ),
                    const SizedBox(height: 20),
                    if (_isRoleplay) ...[
                      TextFormField(
                        key: const ValueKey('character-brief'),
                        controller: _brief,
                        enabled: !_saving,
                        minLines: 2,
                        maxLines: 4,
                        decoration: const InputDecoration(
                          labelText: '简短介绍',
                          hintText: '用几句话介绍这个人物',
                        ),
                      ),
                      const SizedBox(height: 20),
                    ],
                    TextFormField(
                      key: const ValueKey('character-prompt'),
                      controller: _prompt,
                      enabled: !_saving,
                      minLines: 6,
                      maxLines: 16,
                      decoration: InputDecoration(
                        labelText: '提示词',
                        hintText:
                            _isRoleplay
                                ? '描述人物的身份、性格与说话方式…'
                                : '描述助手的职责、风格与回答要求…',
                      ),
                    ),
                    if (_isRoleplay) ...[
                      const SizedBox(height: 24),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '人物关系',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          TextButton.icon(
                            key: const ValueKey('add-relation'),
                            onPressed:
                                _saving ||
                                        !candidates.any(
                                          (character) =>
                                              character.id !=
                                              widget.character?.id,
                                        )
                                    ? null
                                    : () => _editRelation(candidates),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('添加关系'),
                          ),
                        ],
                      ),
                      if (_relations.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            candidates.any(
                                  (character) =>
                                      character.id != widget.character?.id,
                                )
                                ? '还没有人物关系'
                                : '创建其他角色或助手后，可以在这里添加关系。',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                      for (final (index, relation) in _relations.indexed)
                        Card(
                          elevation: 0,
                          child: ListTile(
                            key: ValueKey('relation-$index'),
                            title: Text(
                              candidates
                                      .where(
                                        (character) =>
                                            character.id ==
                                            relation.targetCharacterId,
                                      )
                                      .firstOrNull
                                      ?.name ??
                                  '未找到关联角色',
                            ),
                            subtitle: Text(relation.description),
                            onTap:
                                _saving
                                    ? null
                                    : () => _editRelation(candidates, index),
                            trailing: IconButton(
                              tooltip: '移除关系',
                              onPressed:
                                  _saving
                                      ? null
                                      : () => setState(
                                        () => _relations.removeAt(index),
                                      ),
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RelationDialog extends StatefulWidget {
  const _RelationDialog({required this.candidates, this.relation});

  final List<Character> candidates;
  final CharacterRelation? relation;

  @override
  State<_RelationDialog> createState() => _RelationDialogState();
}

class _RelationDialogState extends State<_RelationDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _description;
  String? _targetId;

  @override
  void initState() {
    super.initState();
    _targetId = widget.relation?.targetCharacterId;
    _description = TextEditingController(
      text: widget.relation?.description ?? '',
    );
  }

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.relation == null ? '添加人物关系' : '编辑人物关系'),
    content: SizedBox(
      width: 360,
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                key: const ValueKey('relation-target'),
                initialValue: _targetId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '关联角色'),
                items: [
                  for (final character in widget.candidates)
                    DropdownMenuItem(
                      value: character.id,
                      child: Text(
                        character.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  if (_targetId != null &&
                      !widget.candidates.any(
                        (character) => character.id == _targetId,
                      ))
                    DropdownMenuItem(
                      value: _targetId,
                      child: const Text('未找到关联角色'),
                    ),
                ],
                onChanged: (id) => setState(() => _targetId = id),
                validator: (value) => value == null ? '请选择关联角色' : null,
              ),
              const SizedBox(height: 20),
              TextFormField(
                key: const ValueKey('relation-description'),
                controller: _description,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: '关系描述',
                  hintText: '例如：一起长大的朋友',
                ),
                validator:
                    (value) =>
                        value == null || value.trim().isEmpty
                            ? '请输入关系描述'
                            : null,
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          if (_formKey.currentState!.validate())
            Navigator.pop(
              context,
              CharacterRelation(
                targetCharacterId: _targetId!,
                description: _description.text.trim(),
              ),
            );
        },
        child: const Text('确定'),
      ),
    ],
  );
}
