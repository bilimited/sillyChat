import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../notifiers/chat_images.dart';
import '../models/workspace_file.dart';
import '../notifiers/workspace_notifier.dart';
import '../pages/workspace/workspace_page.dart';
import '../storage/json_file_store.dart';
import '../storage/workspace_file_store.dart';
import '../storage/workspace_file_transfer.dart';

/// 由用户点击触发，导出原始附件；不借用助手工具授权。
class ImageActions extends ConsumerStatefulWidget {
  const ImageActions({super.key, required this.reference, this.onReference});
  final String reference;
  final ValueChanged<String>? onReference;
  @override
  ConsumerState<ImageActions> createState() => _ImageActionsState();
}

class _ImageActionsState extends ConsumerState<ImageActions> {
  bool _busy = false;
  void _notice(String text) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _save(bool workspace) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final draft = await ref.read(chatImagesProvider).read(widget.reference);
      if (!mounted) return;
      if (!workspace) {
        final transfer = ref.read(workspaceFileTransferProvider);
        final directory = await ref.read(dataDirectoryProvider.future);
        if (await transfer.save(
          draft.attachment.filename,
          draft.bytes,
          dataDirectory: directory,
        ))
          _notice('图片已保存到本机');
        return;
      }
      final directory = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => const WorkspacePage(selectDirectory: true),
        ),
      );
      if (directory == null || !mounted) return;
      var name = draft.attachment.originalName.split(RegExp(r'[/\\]')).last;
      final extension = p.extension(draft.attachment.filename);
      name = p.setExtension(name, extension);
      while (mounted) {
        var editedName = name;
        final selected = await showDialog<String>(
          context: context,
          builder:
              (context) => AlertDialog(
                title: const Text('保存到工作空间'),
                content: TextFormField(
                  initialValue: name,
                  onChanged: (value) => editedName = value,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: '文件名'),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, editedName.trim()),
                    child: const Text('保存'),
                  ),
                ],
              ),
        );
        if (selected == null || !mounted) return;
        name = p.extension(selected).isEmpty ? '$selected$extension' : selected;
        try {
          if (!name.toLowerCase().endsWith(extension))
            throw FormatException('文件名请使用 $extension 扩展名');
          await ref
              .read(workspaceProvider.notifier)
              .upload(
                WorkspaceFileStore.childPath(directory, name),
                draft.bytes,
              );
          _notice('图片已保存到工作空间');
          return;
        } on WorkspaceConflict {
          _notice('同名文件已存在，请修改文件名');
        } on FormatException catch (error) {
          _notice(error.message.toString());
        }
      }
    } catch (error) {
      _notice(
        error is FormatException ? error.message.toString() : '图片保存失败，请重试',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: '保存到本机',
        onPressed: _busy ? null : () => _save(false),
        icon: const Icon(Icons.download_outlined, size: 18),
        visualDensity: VisualDensity.compact,
      ),
      IconButton(
        tooltip: '保存到工作空间',
        onPressed: _busy ? null : () => _save(true),
        icon: const Icon(Icons.drive_file_move_outlined, size: 18),
        visualDensity: VisualDensity.compact,
      ),
      if (widget.onReference != null)
        IconButton(
          tooltip: '引用到输入框',
          onPressed: _busy ? null : () => widget.onReference!(widget.reference),
          icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
          visualDensity: VisualDensity.compact,
        ),
    ],
  );
}
