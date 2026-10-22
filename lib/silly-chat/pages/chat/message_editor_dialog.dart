import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/attachment.dart';
import '../../widgets/image_attachment_picker.dart';
import '../../widgets/image_attachments.dart';

class MessageEditorDialog extends ConsumerStatefulWidget {
  const MessageEditorDialog({
    super.key,
    required this.content,
    required this.onSave,
    this.hasFollowingMessages = false,
    this.attachmentIds = const [],
    this.allowImages = true,
  });

  final String content;
  final Future<void> Function(String, List<String>, List<ImageDraft>) onSave;
  final List<String> attachmentIds;
  final bool allowImages;
  final bool hasFollowingMessages;

  @override
  ConsumerState<MessageEditorDialog> createState() =>
      _MessageEditorDialogState();
}

class _MessageEditorDialogState extends ConsumerState<MessageEditorDialog> {
  late final _controller = TextEditingController(text: widget.content);
  late final _ids = List<String>.of(widget.attachmentIds);
  final _drafts = <ImageDraft>[];
  bool _picking = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || _picking) return;
    if (_controller.text.trim().isEmpty && _ids.isEmpty && _drafts.isEmpty) {
      setState(() => _error = '请输入消息内容');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(_controller.text, [
        ..._ids,
        ..._drafts.map((d) => d.attachment.id),
      ], List.of(_drafts));
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = '保存失败，修改已保留，请重试';
        });
    }
  }

  Future<void> _pick() async {
    setState(() => _picking = true);
    try {
      final drafts = await ref
          .read(imageAttachmentPickerProvider)
          .pick(AttachmentPurpose.messages, multiple: true);
      if (!mounted) return;
      if (_ids.length + _drafts.length + drafts.length > 8) {
        throw const FormatException('每条消息最多选择 8 张图片');
      }
      setState(() {
        _drafts.addAll(drafts);
        _error = null;
      });
    } catch (error) {
      if (mounted)
        setState(
          () =>
              _error =
                  error is FormatException ? error.message : '无法读取图片，请重新选择',
        );
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving && !_picking,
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
              ImageAttachments(
                ids: _ids,
                drafts: _drafts,
                onRemove:
                    _saving || _picking
                        ? null
                        : (index) => setState(() {
                          if (index < _ids.length) {
                            _ids.removeAt(index);
                          } else {
                            _drafts.removeAt(index - _ids.length);
                          }
                        }),
              ),
              if (widget.allowImages)
                TextButton.icon(
                  onPressed: _saving || _picking ? null : _pick,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: Text(_picking ? '正在读取…' : '添加图片'),
                ),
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
          onPressed:
              _saving || _picking ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('save-message-edit'),
          onPressed: _saving || _picking ? null : _save,
          child: Text(_saving ? '保存中…' : '保存'),
        ),
      ],
    ),
  );
}
