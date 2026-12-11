import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/file_reference.dart';
import '../../models/workspace_file.dart';
import '../../notifiers/workspace_notifier.dart';
import '../../storage/json_file_store.dart';
import '../../storage/workspace_file_store.dart';
import '../../storage/workspace_file_transfer.dart';
import '../../widgets/file_reference/open_file_reference.dart';

/// 侧边栏专用的创作空间：树状紧凑布局，不复用完整页面。
/// 页面不记录“当前文件夹”：新建、粘贴、复制都在具体文件夹行的下拉菜单里指定位置。
class SidebarWorkspacePage extends ConsumerStatefulWidget {
  const SidebarWorkspacePage({super.key, this.onOpenWorkspace});

  /// “更多”里打开完整创作空间的入口；为空时不显示。
  final VoidCallback? onOpenWorkspace;

  @override
  ConsumerState<SidebarWorkspacePage> createState() =>
      _SidebarWorkspacePageState();
}

class _SidebarWorkspacePageState extends ConsumerState<SidebarWorkspacePage> {
  static const _root = '.';

  /// 已展开的文件夹，根目录常开。
  final Set<String> _expanded = {_root};

  bool _busy = false;
  bool _selecting = false;
  final Set<String> _selected = {};

  WorkspaceClipboard? get _clipboard =>
      ref.read(workspaceProvider.notifier).clipboard;

  static String _nameOf(String path) =>
      path == _root ? '根目录' : path.split('/').last;

  // ---------------------------------------------------------------- 选择与操作

  void _toggleSelection(WorkspaceEntry entry) {
    if (_busy) return;
    setState(() {
      _selecting = true;
      if (!_selected.add(entry.path)) _selected.remove(entry.path);
      if (_selected.isEmpty) _selecting = false;
    });
  }

  void _exitSelection() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  void _copy(Iterable<String> paths, {bool cut = false}) {
    ref.read(workspaceProvider.notifier).copy(paths, cut: cut);
    _message('已${cut ? '剪切' : '复制'}，请到目标文件夹的下拉菜单中粘贴');
  }

  Future<void> _paste(String directory) => _run(() async {
    final result = await ref.read(workspaceProvider.notifier).paste(directory);
    if (!mounted) return;
    setState(() => _expanded.add(directory));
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
      setState(() {
        _selected.removeAll(result.completed);
        _forgetPaths(result.completed);
        if (_selected.isEmpty) _selecting = false;
      });
      await _showBatchResult('删除', result);
    });
  }

  /// 展开与选中状态里指向已失效路径的记录一起清掉。
  void _forgetPaths(Iterable<String> paths) {
    for (final path in paths) {
      _expanded.removeWhere(
        (item) => item == path || item.startsWith('$path/'),
      );
      _selected.removeWhere(
        (item) => item == path || item.startsWith('$path/'),
      );
    }
  }

  /// 折叠状态跟着路径一起搬走，避免移动后缩进错乱。
  void _remapPath(String from, String to) {
    for (final path in _expanded.toList()) {
      if (path == from || path.startsWith('$from/')) {
        _expanded
          ..remove(path)
          ..add('$to${path.substring(from.length)}');
      }
    }
    for (final path in _selected.toList()) {
      if (path == from || path.startsWith('$from/')) {
        _selected
          ..remove(path)
          ..add('$to${path.substring(from.length)}');
      }
    }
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

  // ------------------------------------------------------------------- 基础

  void _message(String message) {
    if (!mounted) return;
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

  /// 名称输入；位置由调用方显式传入，不依赖页面记住的文件夹。
  Future<String?> _input(
    String title,
    String initial,
    String parent, {
    bool fullPath = false,
  }) async {
    var value = initial;
    String? error;
    return showDialog<String>(
      context: context,
      builder:
          (context) => StatefulBuilder(
            builder: (context, setDialogState) {
              void submit() {
                try {
                  if (fullPath) {
                    WorkspaceFileStore.validatePath(value);
                    if (value == _root)
                      throw const FormatException('请输入含文件名的完整相对路径');
                  } else {
                    WorkspaceFileStore.childPath(parent, value);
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
                      helperText:
                          fullPath
                              ? '例如：小说/长夜/第一章.md；目标父目录须已存在'
                              : '位置：${_nameOf(parent)}',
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
  }

  void _open(String path) =>
      openFileReference(context, FileReference.workspace(path));

  Future<void> _create({
    required bool directory,
    required String parent,
  }) async {
    final name = await _input(
      directory ? '新建文件夹' : '新建文件',
      directory ? '' : '未命名.md',
      parent,
    );
    if (name == null || !mounted) return;
    final path = WorkspaceFileStore.childPath(parent, name);
    await _run(() async {
      final notifier = ref.read(workspaceProvider.notifier);
      if (directory) {
        await notifier.createDirectory(path);
        if (mounted)
          setState(() {
            _expanded
              ..add(parent)
              ..add(path);
          });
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
    final name = await _input('上传文件', upload.name, _root);
    if (name == null || !mounted) return;
    await _run(() async {
      await ref
          .read(workspaceProvider.notifier)
          .upload(WorkspaceFileStore.childPath(_root, name), upload.bytes);
      _message('文件已上传到根目录');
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
    final parent =
        entry.path.contains('/')
            ? entry.path.substring(0, entry.path.lastIndexOf('/'))
            : _root;
    final destination = await _input(
      rename ? '重命名' : '移动文件或文件夹',
      rename ? entry.name : entry.path,
      parent,
      fullPath: !rename,
    );
    if (destination == null || !mounted) return;
    // 重命名留在原父目录，不受任何“当前位置”影响。
    final to =
        rename
            ? WorkspaceFileStore.childPath(parent, destination)
            : destination;
    await _run(() async {
      await ref.read(workspaceProvider.notifier).move(entry.path, to);
      if (!mounted) return;
      setState(() => _remapPath(entry.path, to));
    });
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
    if (confirmed != true || !mounted) return;
    await _run(() async {
      await ref.read(workspaceProvider.notifier).delete(entry.path);
      if (mounted) setState(() => _forgetPaths([entry.path]));
    });
  }

  // ------------------------------------------------------------------- 交互

  void _tap(WorkspaceEntry entry) {
    if (_selecting) {
      _toggleSelection(entry);
    } else if (entry.isDirectory) {
      _toggleExpand(entry);
    } else {
      _open(entry.path);
    }
  }

  void _toggleExpand(WorkspaceEntry entry) {
    if (_busy) return;
    setState(() {
      if (!_expanded.remove(entry.path)) _expanded.add(entry.path);
    });
  }

  IconData _entryIcon(WorkspaceEntry entry) =>
      entry.isDirectory
          ? Icons.folder_outlined
          : isWorkspaceImagePath(entry.path)
          ? Icons.image_outlined
          : Icons.description_outlined;

  /// 行尾下拉：复制、粘贴与新建都作用在具体条目上，页面本身不记位置。
  Widget _entryMenu(WorkspaceEntry entry) => PopupMenuButton<String>(
    enabled: !_busy && !_selecting,
    tooltip: '',
    iconSize: 18,
    padding: const EdgeInsets.all(5),
    icon: const Icon(Icons.more_vert),
    onSelected: (value) {
      switch (value) {
        case 'copy':
          _copy([entry.path]);
        case 'cut':
          _copy([entry.path], cut: true);
        case 'paste':
          _paste(entry.path);
        case 'newFile':
          _create(directory: false, parent: entry.path);
        case 'newFolder':
          _create(directory: true, parent: entry.path);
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
    itemBuilder: (_) {
      final clipboard = _clipboard;
      return [
        const PopupMenuItem(value: 'copy', child: Text('复制')),
        const PopupMenuItem(value: 'cut', child: Text('剪切')),
        if (entry.isDirectory)
          PopupMenuItem(
            value: 'paste',
            enabled: clipboard != null,
            child: const Text('粘贴到此文件夹'),
          ),
        const PopupMenuDivider(),
        if (entry.isDirectory) ...[
          const PopupMenuItem(value: 'newFile', child: Text('在此新建文件')),
          const PopupMenuItem(value: 'newFolder', child: Text('在此新建文件夹')),
          const PopupMenuDivider(),
        ],
        const PopupMenuItem(value: 'rename', child: Text('重命名')),
        const PopupMenuItem(value: 'move', child: Text('移动')),
        if (!entry.isDirectory)
          const PopupMenuItem(value: 'download', child: Text('下载')),
        const PopupMenuItem(value: 'delete', child: Text('删除')),
      ];
    },
  );

  /// 一行只保留展开箭头（仅文件夹）、图标、文件名和省略号。
  Widget _row(WorkspaceEntry entry, int depth) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selected = _selected.contains(entry.path);
    final expanded = _expanded.contains(entry.path);
    return Ink(
      key: ValueKey('workspace-tree-${entry.path}'),
      color: selected ? colors.secondaryContainer : Colors.transparent,
      child: InkWell(
        onTap: _busy ? null : () => _tap(entry),
        onLongPress: _busy ? null : () => _toggleSelection(entry),
        child: SizedBox(
          height: 38,
          child: Padding(
            padding: EdgeInsets.only(left: 4 + depth * 16, right: 2),
            child: Row(
              children: [
                SizedBox(
                  width: 28,
                  child:
                      entry.isDirectory
                          ? InkResponse(
                            radius: 14,
                            onTap: _busy ? null : () => _toggleExpand(entry),
                            child: Center(
                              child: AnimatedRotation(
                                turns: expanded ? .25 : 0,
                                duration: const Duration(milliseconds: 150),
                                child: const Icon(
                                  Icons.chevron_right,
                                  size: 20,
                                ),
                              ),
                            ),
                          )
                          : null,
                ),
                Icon(
                  _entryIcon(entry),
                  size: 20,
                  color:
                      selected
                          ? colors.onSecondaryContainer
                          : entry.isDirectory
                          ? colors.primary
                          : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color:
                          selected
                              ? colors.onSecondaryContainer
                              : colors.onSurface,
                    ),
                  ),
                ),
                _entryMenu(entry),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------- 头部

  Widget _iconButton(IconData icon, String tooltip, VoidCallback? onPressed) =>
      IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        visualDensity: VisualDensity.compact,
        icon: Icon(icon, size: 20),
      );

  Widget _moreMenu(WorkspaceClipboard? clipboard) => PopupMenuButton<String>(
    tooltip: '更多',
    enabled: !_busy,
    icon: const Icon(Icons.more_horiz, size: 20),
    padding: const EdgeInsets.all(8),
    onSelected: (value) {
      switch (value) {
        case 'paste':
          _paste(_root);
        case 'newFile':
          _create(directory: false, parent: _root);
        case 'newFolder':
          _create(directory: true, parent: _root);
        case 'upload':
          _upload();
        case 'refresh':
          ref.read(workspaceProvider.notifier).refresh();
        case 'collapse':
          setState(() => _expanded.retainWhere((path) => path == _root));
        case 'none':
          _exitSelection();
        case 'full':
          widget.onOpenWorkspace?.call();
      }
    },
    itemBuilder: (_) {
      if (_selecting)
        return const [
          PopupMenuItem(value: 'none', child: Text('取消选择')),
          PopupMenuItem(value: 'refresh', child: Text('刷新')),
          PopupMenuItem(value: 'collapse', child: Text('全部折叠')),
        ];
      return [
        PopupMenuItem(
          value: 'paste',
          enabled: !_busy && clipboard != null,
          child: const Text('粘贴到根目录'),
        ),
        const PopupMenuItem(value: 'newFile', child: Text('在根目录新建文件')),
        const PopupMenuItem(value: 'newFolder', child: Text('在根目录新建文件夹')),
        const PopupMenuItem(value: 'upload', child: Text('上传文件到根目录')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'refresh', child: Text('刷新')),
        const PopupMenuItem(value: 'collapse', child: Text('全部折叠')),
        if (widget.onOpenWorkspace != null)
          const PopupMenuItem(value: 'full', child: Text('打开完整创作空间')),
      ];
    },
  );

  Widget _header(WorkspaceClipboard? clipboard) {
    final theme = Theme.of(context);
    if (_selecting) {
      final hasSelection = !_busy && _selected.isNotEmpty;
      return Row(
        children: [
          _iconButton(Icons.close, '退出多选', _busy ? null : _exitSelection),
          Expanded(
            child: Text(
              '已选择 ${_selected.length} 项',
              style: theme.textTheme.bodyLarge,
            ),
          ),
          _iconButton(
            Icons.delete_outline,
            '删除选中项',
            hasSelection ? _deleteSelected : null,
          ),
          _moreMenu(clipboard),
        ],
      );
    }
    return Row(
      children: [
        const SizedBox(width: 8),
        Text('创作空间', style: theme.textTheme.titleMedium),
        Expanded(
          child:
              clipboard == null
                  ? const SizedBox.shrink()
                  : Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      '已${clipboard.cut ? '剪切' : '复制'} ${clipboard.paths.length} 项',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
        ),
        _moreMenu(clipboard),
      ],
    );
  }

  // ------------------------------------------------------------------- 树

  Widget _sectionHint(int depth, String message, {bool loading = false}) =>
      Padding(
        padding: EdgeInsets.only(left: 32.0 + depth * 16, top: 6, bottom: 6),
        child: Row(
          children: [
            if (loading)
              const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                Icons.warning_amber_rounded,
                size: 16,
                color: Theme.of(context).colorScheme.error,
              ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                message,
                style: Theme.of(context).textTheme.bodyMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );

  Widget _emptyRoot() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.drive_file_rename_outline, size: 48),
        const SizedBox(height: 12),
        Text('在这里开始创作', style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 4),
        Text(
          '新建文本或上传文件，整理小说与设定草稿。',
          style: Theme.of(context).textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        FilledButton.tonal(
          onPressed:
              _busy ? null : () => _create(directory: false, parent: _root),
          child: const Text('新建文件'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final clipboard = ref.read(workspaceProvider.notifier).clipboardListenable;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
          child: ValueListenableBuilder<WorkspaceClipboard?>(
            valueListenable: clipboard,
            builder: (context, value, _) => _header(value),
          ),
        ),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 12),
            child: _TreeSection(page: this, path: _root, depth: 0),
          ),
        ),
      ],
    );
  }
}

/// 单个目录的一层节点；展开的子目录递归成下一段。
class _TreeSection extends ConsumerWidget {
  const _TreeSection({
    super.key,
    required this.page,
    required this.path,
    required this.depth,
  });

  final _SidebarWorkspacePageState page;
  final String path;
  final int depth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listing = ref.watch(workspaceDirectoryProvider(path));
    return listing.when(
      loading: () => page._sectionHint(depth, '读取中…', loading: true),
      error: (error, _) => page._sectionHint(depth, '无法读取：$error'),
      data: (value) {
        if (value.entries.isEmpty && value.issues.isEmpty) {
          return path == '.'
              ? page._emptyRoot()
              : page._sectionHint(depth, '空文件夹');
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final entry in value.entries) ...[
              page._row(entry, depth),
              if (entry.isDirectory && page._expanded.contains(entry.path))
                _TreeSection(
                  key: ValueKey('workspace-tree-section-${entry.path}'),
                  page: page,
                  path: entry.path,
                  depth: depth + 1,
                ),
            ],
            for (final issue in value.issues) page._sectionHint(depth, issue),
          ],
        );
      },
    );
  }
}
