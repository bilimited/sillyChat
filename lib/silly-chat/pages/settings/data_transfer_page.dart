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
  bool _providerKeys = false;
  bool _busy = false;
  String? _message;

  Future<bool> _confirm(
    String title,
    String message, {
    String confirmLabel = '继续导入',
  }) async =>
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
                  child: Text(confirmLabel),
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
    if (_providerKeys &&
        !await _confirm(
          '确认导出服务商密钥？',
          '压缩包将包含本机所有已配置服务商的 API Key，以明文保存。'
              '拿到压缩包的人可以直接读取并使用这些密钥。\n\n'
              '请确认保存位置可信，不要上传网盘、发到聊天软件或公开分享。',
          confirmLabel: '继续导出',
        ))
      return null;
    if (!mounted) return null;
    final result = await ref
        .read(dataTransferProvider.notifier)
        .export(Set.of(_export), includeProviderKeys: _providerKeys);
    final directory = await ref.read(dataDirectoryProvider.future);
    final saved = await ref
        .read(workspaceFileTransferProvider)
        .save(
          'sillychat-${DateTime.now().millisecondsSinceEpoch}.zip',
          result.bytes,
          dataDirectory: directory,
        );
    if (!saved) return null;
    if (!_providerKeys) return '导出完成';
    return result.providerKeyCount == 0
        ? '导出完成（本机没有已配置的服务商密钥）'
        : '导出完成，含 ${result.providerKeyCount} 个服务商密钥';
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
    final package = DataTransferRepository(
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
    final keyCount = package.providerKeys?.length ?? 0;
    if (_providerKeys &&
        keyCount > 0 &&
        !await _confirm(
          '导入服务商密钥？',
          '压缩包包含 $keyCount 个服务商的密钥，导入后将覆盖本机同名服务商的密钥。\n\n'
              '这些密钥来自明文文件，只应在你自己导出的备份上使用。',
        ))
      return null;
    if (!mounted) return null;
    final notifier = ref.read(dataTransferProvider.notifier);
    var outcome = await notifier.import(
      bytes,
      selected,
      deleteOriginal: _deleteOriginal,
      includeProviderKeys: _providerKeys,
    );
    if (outcome.warnings.isNotEmpty) {
      if (!mounted ||
          !await _confirm(
            '部分引用的数据缺失',
            '当前尚未导入。可补选相关分类或确认保留缺失引用：\n${outcome.warnings.join('\n')}',
          ))
        return null;
      outcome = await notifier.import(
        bytes,
        selected,
        deleteOriginal: _deleteOriginal,
        includeProviderKeys: _providerKeys,
        acceptMissingReferences: true,
      );
    }
    final notes = [
      if (package.providerKeys != null && !_providerKeys)
        '数据包中的服务商密钥未导入（未勾选迁移密钥）',
      if (outcome.keyErrors.isNotEmpty) ...{
        '以下服务商密钥未写入：',
        ...outcome.keyErrors,
      },
    ];
    return notes.isEmpty ? '导入完成' : '导入完成\n\n${notes.join('\n')}';
  });

  Future<void> _toggleProviderKeys(bool? value) async {
    if (value != true) {
      setState(() => _providerKeys = false);
      return;
    }
    if (!await _confirm(
      '迁移服务商密钥？',
      '勾选后，所有服务商的 API Key 会以明文随压缩包导出和导入，'
          '任何拿到压缩包的人都能读取并使用它们。\n\n'
          '导入时本机同名服务商的密钥会被覆盖。仅限在自己完全信任的设备之间迁移，'
          '不要把压缩包上传网盘、发到聊天软件或公开分享。',
      confirmLabel: '我明白风险',
    ))
      return;
    if (mounted) setState(() => _providerKeys = true);
  }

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
          const Text('新版数据以 ZIP 压缩包交换。服务商密钥默认不在包内，可在下方显式勾选一并迁移。'),
          const SizedBox(height: 8),
          CheckboxListTile(
            title: const Text('同时导入/导出服务商密钥'),
            subtitle: const Text('默认关闭。开启后密钥以明文随压缩包迁移，导入会覆盖本机同名密钥'),
            value: _providerKeys,
            onChanged: _busy ? null : _toggleProviderKeys,
          ),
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
