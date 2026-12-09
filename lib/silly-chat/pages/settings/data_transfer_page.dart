import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/data_transfer.dart';
import '../../notifiers/data_transfer_notifier.dart';
import '../../repositories/data_transfer_repository.dart';
import '../../storage/json_file_store.dart';
import '../../storage/workspace_file_transfer.dart';

class DataTransferPage extends ConsumerStatefulWidget {
  const DataTransferPage({super.key});
  @override
  ConsumerState<DataTransferPage> createState() => _DataTransferPageState();
}

class _DataTransferPageState extends ConsumerState<DataTransferPage> {
  final _export = DataCategory.values.toSet();
  final _import = DataCategory.values.toSet();
  bool _deleteOriginal = false;
  bool _busy = false;
  String? _message;

  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
        context: context,
        builder:
            (context) => AlertDialog(
              title: Text(title),
              content: SingleChildScrollView(child: SelectableText(message)),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('继续导入'),
                ),
              ],
            ),
      ) ??
      false;

  Future<void> _run(Future<String?> Function() action) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final message = await action();
      if (mounted) setState(() => _message = message);
    } catch (error) {
      if (mounted) setState(() => _message = '操作失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() => _run(() async {
    final bytes = await ref
        .read(dataTransferProvider.notifier)
        .export(Set.of(_export));
    final directory = await ref.read(dataDirectoryProvider.future);
    final saved = await ref
        .read(workspaceFileTransferProvider)
        .save(
          'sillychat-${DateTime.now().millisecondsSinceEpoch}.zip',
          bytes,
          dataDirectory: directory,
        );
    return saved ? '导出完成' : null;
  });

  Future<void> _load() => _run(() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    if (result == null) return null;
    final file = result.files.single;
    if (file.size > DataTransferRepository.maxBytes)
      throw const FormatException('压缩包最多 512 MB');
    final Uint8List bytes;
    if (file.bytes != null) {
      bytes = file.bytes!;
    } else if (file.path != null) {
      bytes = await File(file.path!).readAsBytes();
    } else {
      throw const FileSystemException('无法读取所选文件');
    }
    final selected = Set.of(_import);
    // 先解析清单，格式错误时不会进入删除确认。
    DataTransferRepository(
      await ref.read(dataDirectoryProvider.future),
    ).parse(bytes, selected);
    if (!mounted) return null;
    if (_deleteOriginal &&
        !await _confirm(
          '删除原始数据并导入？',
          '将清空以下分类的原始数据后导入（即使压缩包中没有该分类的文件）：\n${selected.map((category) => category.label).join('\n')}\n\n其他分类保留。此操作无法从界面撤销。',
        ))
      return null;
    if (!mounted) return null;
    final notifier = ref.read(dataTransferProvider.notifier);
    final warnings = await notifier.import(
      bytes,
      selected,
      deleteOriginal: _deleteOriginal,
    );
    if (warnings.isNotEmpty) {
      if (!mounted ||
          !await _confirm(
            '部分引用的数据缺失',
            '当前尚未导入。可补选相关分类或确认保留缺失引用：\n${warnings.join('\n')}',
          ))
        return null;
      await notifier.import(
        bytes,
        selected,
        deleteOriginal: _deleteOriginal,
        acceptMissingReferences: true,
      );
    }
    return '导入完成';
  });

  List<Widget> _options(Set<DataCategory> selected) => [
    for (final category in DataCategory.values)
      CheckboxListTile(
        title: Text(category.label),
        value: selected.contains(category),
        onChanged:
            _busy
                ? null
                : (checked) => setState(() {
                  checked! ? selected.add(category) : selected.remove(category);
                }),
      ),
  ];

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('导入/导出数据')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('新版数据以 ZIP 压缩包交换。设置不包含 API 密钥，导入后需在本机配置。'),
          const SizedBox(height: 16),
          Text('导出', style: Theme.of(context).textTheme.titleLarge),
          ..._options(_export),
          FilledButton.icon(
            onPressed: _busy || _export.isEmpty ? null : _save,
            icon: const Icon(Icons.upload_file),
            label: const Text('导出压缩包'),
          ),
          const Divider(height: 32),
          Text('导入', style: Theme.of(context).textTheme.titleLarge),
          const Text('保留实体 ID 合并/恢复。保留原数据时，同名文件会列出冲突并停止导入。'),
          ..._options(_import),
          CheckboxListTile(
            title: const Text('删除原始数据'),
            subtitle: const Text('仅清空选中的分类，再导入压缩包内容'),
            value: _deleteOriginal,
            onChanged:
                _busy
                    ? null
                    : (value) => setState(() => _deleteOriginal = value!),
          ),
          FilledButton.icon(
            onPressed: _busy || _import.isEmpty ? null : _load,
            icon: const Icon(Icons.download),
            label: const Text('选择压缩包并导入'),
          ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.all(16),
              child: LinearProgressIndicator(),
            ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: SelectableText(_message!),
            ),
        ],
      ),
    ),
  );
}
