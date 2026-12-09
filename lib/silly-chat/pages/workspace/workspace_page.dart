import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/workspace_file.dart';
import '../../models/file_reference.dart';
import '../../notifiers/workspace_notifier.dart';
import '../../storage/json_file_store.dart';
import '../../storage/workspace_file_store.dart';
import '../../storage/workspace_file_transfer.dart';
import '../../widgets/workspace_image.dart';
import '../../widgets/file_reference/open_file_reference.dart';

class WorkspacePage extends ConsumerStatefulWidget {
  const WorkspacePage({
    super.key,
    this.selectFile = false,
    this.selectDirectory = false,
    this.embedded = false,
    this.onExpand,
  });

  final bool selectFile;
  final bool selectDirectory;

  /// 嵌入侧边栏等容器时省略页面骨架，只保留浏览与操作区域。
  final bool embedded;

  /// 嵌入式模式下进入完整页面的入口；为空时不显示。
  final VoidCallback? onExpand;

  @override
  ConsumerState<WorkspacePage> createState() => _WorkspacePageState();
}

class _WorkspacePageState extends ConsumerState<WorkspacePage> {
  bool get _choosing => widget.selectFile || widget.selectDirectory;
  String _path = '.';
  bool _busy = false;
  late bool _grid;
  bool _selecting = false;
  final Set<String> _selected = {};

  @override
  void initState() {
    super.initState();
    // 侧边栏较窄，列表比网格更易读。
    _grid = !widget.embedded;
  }

  void _toggleSelection(WorkspaceEntry entry) {
    if (_busy || _choosing) return;
    setState(() {
      _selecting = true;
      if (!_selected.add(entry.path)) _selected.remove(entry.path);
    });
  }

  void _exitSelection() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  void _copy({required bool cut}) {
    ref.read(workspaceProvider.notifier).copy(_selected, cut: cut);
    _message('已${cut ? '剪切' : '复制'} ${_selected.length} 项，请到目标文件夹粘贴');
    _exitSelection();
  }

  Future<void> _showBatchResult(
    String action,
    WorkspaceBatchResult result,
  ) async {
    if (!mounted) return;
    if (result.failures.isEmpty) {
      _message('$action完成，共 ${result.completed.length} 项');
      return;
    }
    await showDialog<void>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: Text(
              '$action：成功 ${result.completed.length} 项，失败 ${result.failures.length} 项',
            ),
            content: SingleChildScrollView(
              child: Text(
                result.failures.entries
                    .map((entry) => '${entry.key}：${entry.value}')
                    .join('\n\n'),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('确定'),
              ),
            ],
          ),
    );
  }

  Future<void> _paste() => _run(() async {
    final result = await ref.read(workspaceProvider.notifier).paste(_path);
    if (!mounted) return;
    _exitSelection();
    await _showBatchResult('粘贴', result);
  });

  Future<void> _deleteSelected() async {
    final paths = _selected.toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: Text('删除选中的 ${paths.length} 项？'),
            content: const Text('选中的文件、文件夹及其全部内容将被删除，无法撤销。'),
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
    if (confirmed != true || !mounted) return;
    await _run(() async {
      final result = await ref
          .read(workspaceProvider.notifier)
          .deleteMany(paths);
      if (!mounted) return;
      setState(() => _selected.removeAll(result.completed));
      if (_selected.isEmpty) _exitSelection();
      await _showBatchResult('删除', result);
    });
  }

  Widget _selectionToolbar(
    WorkspaceClipboard? clipboard,
    WorkspaceListing? listing,
  ) {
    final hasSelection = !_busy && _selected.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (_selecting) ...[
            TextButton.icon(
              onPressed: hasSelection ? () => _copy(cut: false) : null,
              icon: const Icon(Icons.copy_outlined),
              label: const Text('复制'),
            ),
            TextButton.icon(
              onPressed: hasSelection ? () => _copy(cut: true) : null,
              icon: const Icon(Icons.cut_outlined),
              label: const Text('剪切'),
            ),
          ],
          TextButton.icon(
            onPressed: !_busy && clipboard != null ? _paste : null,
            icon: const Icon(Icons.paste_outlined),
            label: const Text('粘贴'),
          ),
          if (_selecting) ...[
            TextButton.icon(
              onPressed: hasSelection ? _deleteSelected : null,
              icon: const Icon(Icons.delete_outline),
              label: const Text('删除'),
            ),
            TextButton(
              onPressed:
                  _busy || listing == null
                      ? null
                      : () => setState(() {
                        final paths =
                            listing.entries.map((entry) => entry.path).toSet();
                        final all =
                            paths.isNotEmpty && _selected.containsAll(paths);
                        _selected.clear();
                        if (!all) _selected.addAll(paths);
                      }),
              child: const Text('全选/取消全选'),
            ),
          ],
          if (clipboard != null)
            Text(
              '${clipboard.cut ? '待剪切' : '已复制'} ${clipboard.paths.length} 项',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }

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
    openFileReference(context, FileReference.workspace(path));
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

  void _navigate(String path) => setState(() {
    _path = path;
    _selected.clear();
  });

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

  void _selectEntry(WorkspaceEntry entry) {
    if (_selecting) {
      _toggleSelection(entry);
    } else if (entry.isDirectory) {
      _navigate(entry.path);
    } else if (widget.selectFile) {
      Navigator.of(context).pop(entry.path);
    } else if (!widget.selectDirectory) {
      _open(entry.path);
    }
  }

  Widget _entryMenu(WorkspaceEntry entry) => PopupMenuButton<String>(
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
          const PopupMenuItem(value: 'rename', child: Text('重命名')),
          const PopupMenuItem(value: 'move', child: Text('移动')),
          if (!entry.isDirectory)
            const PopupMenuItem(value: 'download', child: Text('下载')),
          const PopupMenuItem(value: 'delete', child: Text('删除')),
        ],
  );

  IconData _entryIcon(WorkspaceEntry entry) =>
      entry.isDirectory
          ? Icons.folder_outlined
          : isWorkspaceImagePath(entry.path)
          ? Icons.image_outlined
          : Icons.description_outlined;

  Widget _entryTile(WorkspaceEntry entry) {
    final selected = _selected.contains(entry.path);
    if (!_grid) {
      return ListTile(
        key: ValueKey(entry.path),
        enabled: !_busy,
        selected: selected,
        leading:
            _selecting
                ? Checkbox(
                  value: selected,
                  onChanged: _busy ? null : (_) => _toggleSelection(entry),
                )
                : Icon(_entryIcon(entry)),
        title: Text(entry.name),
        subtitle: Text(
          '${entry.isDirectory ? '文件夹' : formatWorkspaceSize(entry.size)} · ${entry.modified.toLocal().toString().split('.').first}',
        ),
        onTap: () => _selectEntry(entry),
        onLongPress: _busy || _choosing ? null : () => _toggleSelection(entry),
        trailing: _choosing || _selecting ? null : _entryMenu(entry),
      );
    }
    return Card(
      key: ValueKey(entry.path),
      color: selected ? Theme.of(context).colorScheme.secondaryContainer : null,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _busy ? null : () => _selectEntry(entry),
        onLongPress: _busy || _choosing ? null : () => _toggleSelection(entry),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (!entry.isDirectory && isWorkspaceImagePath(entry.path))
                    WorkspaceImage(path: entry.path, thumbnail: true)
                  else
                    Center(child: Icon(_entryIcon(entry), size: 56)),
                  if (_selecting)
                    Positioned(
                      top: 0,
                      right: 0,
                      child: Checkbox(
                        value: selected,
                        onChanged:
                            _busy ? null : (_) => _toggleSelection(entry),
                      ),
                    )
                  else if (!_choosing)
                    Positioned(top: 0, right: 0, child: _entryMenu(entry)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                entry.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _listing(WorkspaceListing listing) => CustomScrollView(
    slivers: [
      if (listing.issues.isNotEmpty)
        SliverList.builder(
          itemCount: listing.issues.length,
          itemBuilder:
              (_, index) => ListTile(
                leading: const Icon(Icons.warning_amber_rounded),
                title: Text(listing.issues[index]),
              ),
        ),
      SliverPadding(
        padding: const EdgeInsets.all(12),
        sliver:
            _grid
                ? SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 180,
                    mainAxisExtent: 172,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                  ),
                  itemCount: listing.entries.length,
                  itemBuilder: (_, index) => _entryTile(listing.entries[index]),
                )
                : SliverList.builder(
                  itemCount: listing.entries.length,
                  itemBuilder: (_, index) => _entryTile(listing.entries[index]),
                ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    ref.watch(workspaceProvider);
    final clipboard = ref.read(workspaceProvider.notifier).clipboard;
    final listing = ref.watch(workspaceDirectoryProvider(_path));
    if (widget.embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _embeddedHeader(),
          Expanded(child: _content(clipboard, listing)),
        ],
      );
    }
    return PopScope(
      canPop: _path == '.' && !_busy && !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy && _selecting) {
          _exitSelection();
        } else if (!didPop && !_busy && _path != '.') {
          final parts = _path.split('/')..removeLast();
          _navigate(parts.isEmpty ? '.' : parts.join('/'));
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading:
              _selecting
                  ? IconButton(
                    tooltip: '退出多选',
                    onPressed: _busy ? null : _exitSelection,
                    icon: const Icon(Icons.close),
                  )
                  : null,
          title: Text(
            _selecting
                ? '已选择 ${_selected.length} 项'
                : _choosing
                ? (widget.selectDirectory ? '选择目标文件夹' : '从创作空间选择文件')
                : '创作空间',
          ),
          actions: _actions(listing.asData?.value),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1000),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _breadcrumbs(),
                  Expanded(child: _content(clipboard, listing)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 页面 AppBar 与侧边栏紧凑头部共用的操作集合。
  List<Widget> _actions(WorkspaceListing? listing, {bool compact = false}) {
    Widget icon(String tooltip, IconData data, VoidCallback? onPressed) =>
        IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          visualDensity: compact ? VisualDensity.compact : null,
          icon: Icon(data, size: compact ? 20 : null),
        );
    return [
      if (widget.selectDirectory)
        TextButton(
          onPressed:
              _busy || listing == null
                  ? null
                  : () => Navigator.pop(context, _path),
          child: const Text('选择此文件夹'),
        ),
      icon(
        _grid ? '列表显示' : '网格显示',
        _grid ? Icons.view_list_outlined : Icons.grid_view_outlined,
        () => setState(() => _grid = !_grid),
      ),
      icon(
        '刷新',
        Icons.refresh,
        _busy ? null : () => ref.read(workspaceProvider.notifier).refresh(),
      ),
      if (compact && widget.onExpand != null)
        icon('打开完整创作空间', Icons.open_in_full, _busy ? null : widget.onExpand),
      if (!_choosing && !_selecting)
        PopupMenuButton<String>(
          tooltip: '新建或上传',
          enabled: !_busy,
          icon: Icon(Icons.add, size: compact ? 20 : null),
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
    ];
  }

  /// 侧边栏内的紧凑头部：面包屑与常用操作共用一行。
  Widget _embeddedHeader() {
    if (_selecting) {
      return Row(
        children: [
          IconButton(
            tooltip: '退出多选',
            onPressed: _busy ? null : _exitSelection,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close, size: 20),
          ),
          Expanded(child: Text('已选择 ${_selected.length} 项')),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: _breadcrumbs()),
        ..._actions(null, compact: true),
      ],
    );
  }

  /// 目录内容区域；页面与嵌入式两种骨架共用。
  Widget _content(
    WorkspaceClipboard? clipboard,
    AsyncValue<WorkspaceListing> listing,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!_choosing && (_selecting || clipboard != null))
        _selectionToolbar(clipboard, listing.asData?.value),
      if (_busy) const LinearProgressIndicator(),
      const Divider(height: 1),
      Expanded(
        child: listing.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error:
              (error, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.folder_off_outlined, size: 48),
                      const SizedBox(height: 12),
                      Text('无法读取此目录：$error', textAlign: TextAlign.center),
                      TextButton(
                        onPressed:
                            () =>
                                ref.read(workspaceProvider.notifier).refresh(),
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
                            Text(_choosing ? '此文件夹为空' : '在这里开始创作'),
                            const SizedBox(height: 8),
                            if (!_choosing) const Text('新建文本或上传文件，整理小说与设定草稿。'),
                            const SizedBox(height: 16),
                            if (!_choosing)
                              FilledButton.tonal(
                                onPressed: _busy ? null : () => _create(false),
                                child: const Text('新建文件'),
                              ),
                          ],
                        ),
                      )
                      : _listing(value),
        ),
      ),
    ],
  );
}

String formatWorkspaceSize(int bytes) =>
    bytes < 1024
        ? '$bytes B'
        : bytes < 1024 * 1024
        ? '${(bytes / 1024).toStringAsFixed(1)} KB'
        : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
