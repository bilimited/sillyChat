import 'package:material_ui/material_ui.dart';

import '../models/shortcut.dart';

/// 只编辑内容：名称由内容派生，不单独维护。
/// 保存时返回去掉首尾空白的内容，取消返回 null。
class ShortcutEditorDialog extends StatefulWidget {
  const ShortcutEditorDialog({super.key, this.shortcut});

  final Shortcut? shortcut;

  @override
  State<ShortcutEditorDialog> createState() => _ShortcutEditorDialogState();
}

class _ShortcutEditorDialogState extends State<ShortcutEditorDialog> {
  late final _controller = TextEditingController(
    text: widget.shortcut?.content ?? '',
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final content = _controller.text.trim();
    if (content.isEmpty) {
      setState(() => _error = '内容不能为空');
      return;
    }
    Navigator.of(context).pop(content);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.shortcut == null ? '新建快捷指令' : '编辑快捷指令'),
    content: SizedBox(
      width: 420,
      child: TextField(
        key: const ValueKey('shortcut-content'),
        controller: _controller,
        autofocus: true,
        minLines: 4,
        maxLines: 10,
        keyboardType: TextInputType.multiline,
        decoration: InputDecoration(
          labelText: '内容',
          hintText: '输入 / 后选中时插入输入框的纯文本',
          errorText: _error,
          border: const OutlineInputBorder(),
        ),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const ValueKey('save-shortcut'),
        onPressed: _save,
        child: const Text('保存'),
      ),
    ],
  );
}
