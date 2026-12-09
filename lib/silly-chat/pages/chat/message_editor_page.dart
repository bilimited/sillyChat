import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/attachment.dart';
import '../../widgets/image_attachment_picker.dart';
import '../../widgets/image_attachments.dart';

class MessageEditorPage extends ConsumerStatefulWidget {
  const MessageEditorPage({
    super.key,
    required this.content,
    required this.onSave,
    this.attachmentIds = const [],
    this.allowImages = true,
  });

  final String content;
  final Future<void> Function(String, List<String>, List<ImageDraft>) onSave;
  final List<String> attachmentIds;
  final bool allowImages;

  @override
  ConsumerState<MessageEditorPage> createState() => _MessageEditorPageState();
}

class _MessageEditorPageState extends ConsumerState<MessageEditorPage> {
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
    } catch (error) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = error is FormatException ? error.message : '保存失败，修改已保留，请重试';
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
    child: Scaffold(
      appBar: AppBar(
        title: const Text('编辑消息'),
        leading: IconButton(
          tooltip: '取消',
          onPressed:
              _saving || _picking ? null : () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
        actions: [
          TextButton(
            key: const ValueKey('save-message-edit'),
            onPressed: _saving || _picking ? null : _save,
            child: Text(_saving ? '保存中…' : '保存'),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('edit-message-input'),
                  controller: _controller,
                  autofocus: true,
                  enabled: !_saving,
                  expands: true,
                  minLines: null,
                  maxLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  decoration: InputDecoration(
                    labelText: '消息内容',
                    errorText: _error,
                  ),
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
                '保存后自动重新回复，原消息和原回复保留在聊天历史中。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
