import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/workspace_file.dart';
import '../../notifiers/workspace_notifier.dart';
import '../../storage/json_file_store.dart';
import '../../storage/workspace_file_store.dart';
import '../../storage/workspace_file_transfer.dart';
import 'workspace_editor_page.dart';

class WorkspacePage extends ConsumerStatefulWidget {
  const WorkspacePage({super.key});

  @override
  ConsumerState<WorkspacePage> createState() => _WorkspacePageState();
}

class _WorkspacePageState extends ConsumerState<WorkspacePage> {
  String _path = '.';
  bool _busy = false;

  void _message(String message) {
    if (mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      _message('操作失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _input(
    String title,
    String initial, {
    bool fullPath = false,
  }) async {
    var value = initial;
    String? error;
    final result = await showDialog<String>(
      context: context,
      builder:
          (context) => StatefulBuilder(
            builder: (context, setDialogState) {
              void submit() {
                try {
                  if (fullPath) {
                    WorkspaceFileStore.validatePath(value);
                    if (value == '.')
                      throw const FormatException('请输入含文件名的完整相对路径');
                  } else {
                    WorkspaceFileStore.childPath(_path, value);
                  }
                  Navigator.pop(context, value);
                } catch (value) {
                  setDialogState(() => error = '$value');
                }
              }

              return AlertDialog(
                title: Text(title),
                content: SizedBox(
                  width: 420,
                  child: TextFormField(
                    initialValue: initial,
                    onChanged: (text) => value = text,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: fullPath ? '完整相对路径' : '名称',
                      helperText: fullPath ? '例如：小说/长夜/第一章.md；目标父目录须已存在' : null,
                      errorText: error,
                      errorMaxLines: 3,
                    ),
                    onFieldSubmitted: (_) => submit(),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  FilledButton(onPressed: submit, child: const Text('确定')),
                ],
              );
            },
          ),
    );
    return result;
  }

  void _open(String path) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => WorkspaceEditorPage(path: path)));
  }

  Future<void> _create(bool directory) async {
    final name = await _input(
      directory ? '新建文件夹' : '新建文件',
      directory ? '' : '未命名.md',
    );
    if (name == null || !mounted) return;
    final path = WorkspaceFileStore.childPath(_path, name);
    await _run(() async {
      final notifier = ref.read(workspaceProvider.notifier);
      if (directory) {
        await notifier.createDirectory(path);
      } else {
        await notifier.saveText(path, '');
        if (mounted) _open(path);
      }
    });
  }

  Future<void> _upload() async {
    if (_busy) return;
    ({String name, Uint8List bytes})? selected;
    await _run(() async {
      selected = await ref.read(workspaceFileTransferProvider).pick();
    });
    final upload = selected;
    if (upload == null || !mounted) return;
    // 同名冲突允许重命名后继续上传，不静默覆盖。
    final name = await _input('上传文件', upload.name);
    if (name == null || !mounted) return;
    await _run(() async {
      await ref
          .read(workspaceProvider.notifier)
          .upload(WorkspaceFileStore.childPath(_path, name), upload.bytes);
      _message('文件已上传');
    });
  }

  Future<void> _download(WorkspaceEntry entry) => _run(() async {
    final file = await ref
        .read(workspaceProvider.notifier)
        .readFile(entry.path);
    final transfer = ref.read(workspaceFileTransferProvider);
    final dataDirectory = await ref.read(dataDirectoryProvider.future);
    if (!mounted) return;
    if (await transfer.save(
      entry.name,
      file.bytes,
      dataDirectory: dataDirectory,
    ))
      _message('文件已下载');
  });

  Future<void> _move(WorkspaceEntry entry, {required bool rename}) async {
    final destination = await _input(
      rename ? '重命名' : '移动文件或文件夹',
      rename ? entry.name : entry.path,
      fullPath: !rename,
    );
    if (destination == null || !mounted) return;
    await _run(
      () => ref
          .read(workspaceProvider.notifier)
          .move(
            entry.path,
            rename
                ? WorkspaceFileStore.childPath(_path, destination)
                : destination,
          ),
    );
  }

  Future<void> _delete(WorkspaceEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: Text(entry.isDirectory ? '删除空文件夹？' : '删除文件？'),
            content: Text(
              '“${entry.name}”将被删除，无法撤销。${entry.isDirectory ? '仅支持删除空文件夹。' : ''}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('删除'),
              ),
            ],
          ),
    );
    if (confirmed == true && mounted)
      await _run(() => ref.read(workspaceProvider.notifier).delete(entry.path));
  }

  void _navigate(String path) => setState(() => _path = path);

  Widget _breadcrumbs() {
    final parts = _path == '.' ? <String>[] : _path.split('/');
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          TextButton(
            onPressed: _busy ? null : () => _navigate('.'),
            child: const Text('创作空间'),
          ),
          for (var i = 0; i < parts.length; i++) ...[
            const Icon(Icons.chevron_right, size: 18),
            TextButton(
              onPressed:
                  _busy ? null : () => _navigate(parts.take(i + 1).join('/')),
              child: Text(parts[i]),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final listing = ref.watch(workspaceDirectoryProvider(_path));
    return PopScope(
      canPop: _path == '.' && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy && _path != '.') {
          final parts = _path.split('/')..removeLast();
          _navigate(parts.isEmpty ? '.' : parts.join('/'));
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('创作空间'),
          actions: [
            IconButton(
              tooltip: '刷新',
              onPressed:
                  _busy
                      ? null
                      : () => ref.read(workspaceProvider.notifier).refresh(),
              icon: const Icon(Icons.refresh),
            ),
            PopupMenuButton<String>(
              tooltip: '新建或上传',
              enabled: !_busy,
              icon: const Icon(Icons.add),
              onSelected: (value) {
                switch (value) {
                  case 'file':
                    _create(false);
                  case 'folder':
                    _create(true);
                  case 'upload':
                    _upload();
                }
              },
              itemBuilder:
                  (_) => const [
                    PopupMenuItem(value: 'file', child: Text('新建文件')),
                    PopupMenuItem(value: 'folder', child: Text('新建文件夹')),
                    PopupMenuItem(value: 'upload', child: Text('上传文件')),
                  ],
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1000),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _breadcrumbs(),
                  if (_busy) const LinearProgressIndicator(),
                  const Divider(height: 1),
                  Expanded(
                    child: listing.when(
                      loading:
                          () =>
                              const Center(child: CircularProgressIndicator()),
                      error:
                          (error, _) => Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.folder_off_outlined,
                                    size: 48,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    '无法读取此目录：$error',
                                    textAlign: TextAlign.center,
                                  ),
                                  TextButton(
                                    onPressed:
                                        () =>
                                            ref
                                                .read(
                                                  workspaceProvider.notifier,
                                                )
                                                .refresh(),
                                    child: const Text('重试'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      data:
                          (value) =>
                              value.entries.isEmpty && value.issues.isEmpty
                                  ? Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.drive_file_rename_outline,
                                          size: 56,
                                        ),
                                        const SizedBox(height: 16),
                                        const Text('在这里开始创作'),
                                        const SizedBox(height: 8),
                                        const Text('新建文本或上传文件，整理小说与设定草稿。'),
                                        const SizedBox(height: 16),
                                        FilledButton.tonal(
                                          onPressed:
                                              _busy
                                                  ? null
                                                  : () => _create(false),
                                          child: const Text('新建文件'),
                                        ),
                                      ],
                                    ),
                                  )
                                  : ListView.builder(
                                    padding: const EdgeInsets.all(12),
                                    itemCount:
                                        value.issues.length +
                                        value.entries.length,
                                    itemBuilder: (context, index) {
                                      if (index < value.issues.length)
                                        return ListTile(
                                          leading: const Icon(
                                            Icons.warning_amber_rounded,
                                          ),
                                          title: Text(value.issues[index]),
                                        );
                                      final entry =
                                          value.entries[index -
                                              value.issues.length];
                                      return ListTile(
                                        key: ValueKey(entry.path),
                                        enabled: !_busy,
                                        leading: Icon(
                                          entry.isDirectory
                                              ? Icons.folder_outlined
                                              : Icons.description_outlined,
                                        ),
                                        title: Text(entry.name),
                                        subtitle: Text(
                                          '${entry.isDirectory ? '文件夹' : formatWorkspaceSize(entry.size)} · ${entry.modified.toLocal().toString().split('.').first}',
                                        ),
                                        onTap:
                                            () =>
                                                entry.isDirectory
                                                    ? _navigate(entry.path)
                                                    : _open(entry.path),
                                        trailing: PopupMenuButton<String>(
                                          enabled: !_busy,
                                          tooltip: '文件操作',
                                          onSelected: (value) {
                                            switch (value) {
                                              case 'rename':
                                                _move(entry, rename: true);
                                              case 'move':
                                                _move(entry, rename: false);
                                              case 'download':
                                                _download(entry);
                                              case 'delete':
                                                _delete(entry);
                                            }
                                          },
                                          itemBuilder:
                                              (_) => [
                                                const PopupMenuItem(
                                                  value: 'rename',
                                                  child: Text('重命名'),
                                                ),
                                                const PopupMenuItem(
                                                  value: 'move',
                                                  child: Text('移动'),
                                                ),
                                                if (!entry.isDirectory)
                                                  const PopupMenuItem(
                                                    value: 'download',
                                                    child: Text('下载'),
                                                  ),
                                                const PopupMenuItem(
                                                  value: 'delete',
                                                  child: Text('删除'),
                                                ),
                                              ],
                                        ),
                                      );
                                    },
                                  ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String formatWorkspaceSize(int bytes) =>
    bytes < 1024
        ? '$bytes B'
        : bytes < 1024 * 1024
        ? '${(bytes / 1024).toStringAsFixed(1)} KB'
        : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
