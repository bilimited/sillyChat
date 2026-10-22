import 'package:flutter/material.dart';

class MessageEditorDialog extends StatefulWidget {
  const MessageEditorDialog({
    super.key,
    required this.content,
    required this.onSave,
    this.hasFollowingMessages = false,
  });

  final String content;
  final Future<void> Function(String) onSave;
  final bool hasFollowingMessages;

  @override
  State<MessageEditorDialog> createState() => _MessageEditorDialogState();
}

class _MessageEditorDialogState extends State<MessageEditorDialog> {
  late final _controller = TextEditingController(text: widget.content);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_controller.text.trim().isEmpty) {
      setState(() => _error = '请输入消息内容');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(_controller.text);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = '保存失败，修改已保留，请重试';
        });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: const Text('编辑消息'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const ValueKey('edit-message-input'),
                controller: _controller,
                autofocus: true,
                enabled: !_saving,
                minLines: 3,
                maxLines: 10,
                decoration: InputDecoration(
                  labelText: '消息内容',
                  errorText: _error,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                widget.hasFollowingMessages
                    ? '保存为新版本，原文保留。后续回复不会自动重新生成。'
                    : '保存为新版本，原文保留。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('save-message-edit'),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? '保存中…' : '保存'),
        ),
      ],
    ),
  );
}
