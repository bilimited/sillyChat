import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:markdown/markdown.dart' as md;

import '../../models/file_reference.dart';
import '../../models/workspace_file.dart';
import '../../notifiers/workspace_notifier.dart';
import '../../storage/json_file_store.dart';
import '../../storage/workspace_file_transfer.dart';
import '../../widgets/file_reference/file_reference_view.dart';
import '../../widgets/file_reference/html_file_view.dart';
import '../../widgets/file_reference/open_file_reference.dart';
import '../../widgets/workspace_image.dart';

class WorkspaceEditorPage extends ConsumerStatefulWidget {
  const WorkspaceEditorPage({
    super.key,
    required this.path,
    this.initialPreview = false,
  });
  final String path;
  final bool initialPreview;

  @override
  ConsumerState<WorkspaceEditorPage> createState() =>
      _WorkspaceEditorPageState();
}

class _WorkspaceEditorPageState extends ConsumerState<WorkspaceEditorPage>
    with WidgetsBindingObserver {
  final _controller = TextEditingController();
  WorkspaceDocument? _document;
  String? _error;
  String? _externalNotice;
  bool _busy = false;
  bool _checking = false;
  bool _preview = false;
  bool _allowPop = false;
  late final Timer _timer;
  bool get _dirty => _document != null && _controller.text != _document!.text;
  bool get _image => isWorkspaceImagePath(widget.path);
  bool get _markdown =>
      RegExp(r'\.(md|markdown)$', caseSensitive: false).hasMatch(widget.path);
  bool get _html => ReferenceFile.isHtml(widget.path);

  @override
  void initState() {
    super.initState();
    _preview = widget.initialPreview && (_markdown || _html);
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_changed);
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _checkChanges());
    if (!_image) Future.microtask(_load);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkChanges();
  }

  @override
  void dispose() {
    _timer.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy || !mounted) return;
    setState(() => _busy = true);
    try {
      final document = await ref
          .read(workspaceProvider.notifier)
          .readText(widget.path);
      if (!mounted) return;
      setState(() {
        _document = document;
        _controller.text = document.text;
        _error = null;
        _externalNotice = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkChanges() async {
    if (!mounted ||
        _busy ||
        _checking ||
        _document == null ||
        ModalRoute.of(context)?.isCurrent != true ||
        (WidgetsBinding.instance.lifecycleState != null &&
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed))
      return;
    _checking = true;
    final revision = _document!.revision;
    try {
      final current = await ref
          .read(workspaceProvider.notifier)
          .readText(widget.path);
      if (!mounted || _busy || _document?.revision != revision) return;
      setState(
        () =>
            _externalNotice =
                current.revision != revision
                    ? '文件已在其他位置修改。当前编辑内容已保留，请重新读取后再编辑。'
                    : null,
      );
    } catch (_) {
      if (mounted && !_busy && _document?.revision == revision)
        setState(() {
          _externalNotice = '文件已移动、删除或无法读取。当前编辑内容已保留，可复制后另存。';
        });
    } finally {
      _checking = false;
    }
  }

  Future<void> _save() async {
    if (_busy || _document == null || !_dirty) return;
    setState(() => _busy = true);
    try {
      final saved = await ref
          .read(workspaceProvider.notifier)
          .saveText(
            widget.path,
            _controller.text,
            expectedRevision: _document!.revision,
          );
      if (!mounted) return;
      setState(() {
        _document = saved;
        _error = null;
        _externalNotice = null;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已保存')));
    } catch (error) {
      if (mounted) setState(() => _error = '保存失败，编辑内容已保留：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirmDiscard() async {
    if (!_dirty) return true;
    return await showDialog<bool>(
          context: context,
          builder:
              (context) => AlertDialog(
                title: const Text('放弃未保存的修改？'),
                content: const Text('当前编辑内容尚未保存。'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('继续编辑'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('放弃修改'),
                  ),
                ],
              ),
        ) ??
        false;
  }

  Future<void> _leave() async {
    if (_busy || !await _confirmDiscard() || !mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  Future<void> _reload() async {
    if (_image) {
      ref.invalidate(workspaceFileProvider(widget.path));
      return;
    }
    if (await _confirmDiscard() && mounted) await _load();
  }

  Future<void> _download() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final file = await ref
          .read(workspaceProvider.notifier)
          .readFile(widget.path);
      final transfer = ref.read(workspaceFileTransferProvider);
      final directory = await ref.read(dataDirectoryProvider.future);
      if (!mounted) return;
      if (await transfer.save(
            widget.path.split('/').last,
            file.bytes,
            dataDirectory: directory,
          ) &&
          mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已下载保存到磁盘的版本')));
      }
    } catch (error) {
      if (mounted) setState(() => _error = '下载失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(workspaceProvider, (_, __) => _checkChanges());
    return PopScope(
      canPop: _allowPop || (!_dirty && !_busy),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
          const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _save,
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text('${widget.path.split('/').last}${_dirty ? ' *' : ''}'),
            actions: [
              if (_markdown || _html)
                IconButton(
                  tooltip:
                      _preview
                          ? '编辑'
                          : _html
                          ? '预览 HTML'
                          : '预览 Markdown',
                  onPressed:
                      _document == null
                          ? null
                          : () => setState(() => _preview = !_preview),
                  icon: Icon(
                    _preview ? Icons.edit_outlined : Icons.visibility_outlined,
                  ),
                ),
              IconButton(
                tooltip: '重新读取',
                onPressed: _busy ? null : _reload,
                icon: const Icon(Icons.refresh),
              ),
              IconButton(
                tooltip: '下载已保存的文件',
                onPressed: _busy ? null : _download,
                icon: const Icon(Icons.download_outlined),
              ),
              if (!_image)
                IconButton(
                  tooltip: '保存',
                  onPressed: _busy || !_dirty ? null : _save,
                  icon: const Icon(Icons.save_outlined),
                ),
            ],
          ),
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Text(widget.path),
                ),
                if (_busy) const LinearProgressIndicator(),
                if (_externalNotice != null || _error != null)
                  Material(
                    color: Theme.of(context).colorScheme.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        [
                          _externalNotice,
                          _error,
                        ].whereType<String>().join('\n'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child:
                      _image
                          ? Center(
                            child: InteractiveViewer(
                              minScale: .5,
                              maxScale: 5,
                              child: WorkspaceImage(
                                key: const ValueKey('workspace-image-preview'),
                                path: widget.path,
                              ),
                            ),
                          )
                          : _document == null
                          ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                _busy
                                    ? '正在读取文件…'
                                    : '此文件暂时无法编辑。可重新读取，或下载后使用其他应用打开。',
                              ),
                            ),
                          )
                          : _preview && _html
                          ? HtmlFileView(
                            html: _controller.text,
                            workspacePath: widget.path,
                          )
                          : Align(
                            alignment: Alignment.topCenter,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 1000),
                              child:
                                  _preview
                                      ? Markdown(
                                        data: _controller.text,
                                        selectable: true,
                                        padding: const EdgeInsets.all(20),
                                        extensionSet:
                                            md.ExtensionSet.gitHubFlavored,
                                        inlineSyntaxes: [FileReferenceSyntax()],
                                        builders: {
                                          'file-preview': FilePreviewBuilder(),
                                        },
                                        imageBuilder: buildMarkdownFileImage,
                                        onTapLink: (_, href, _) {
                                          if (href == null) return;
                                          final target = FileReference.tryParse(
                                            href,
                                            uriEncoded: true,
                                          );
                                          if (target != null) {
                                            openFileReference(
                                              context,
                                              target.value,
                                            );
                                          }
                                        },
                                      )
                                      : TextField(
                                        key: const ValueKey(
                                          'workspace-text-editor',
                                        ),
                                        controller: _controller,
                                        readOnly: _busy,
                                        expands: true,
                                        minLines: null,
                                        maxLines: null,
                                        textAlignVertical:
                                            TextAlignVertical.top,
                                        keyboardType: TextInputType.multiline,
                                        decoration: const InputDecoration(
                                          border: InputBorder.none,
                                          enabledBorder: InputBorder.none,
                                          focusedBorder: InputBorder.none,
                                          contentPadding: EdgeInsets.all(20),
                                          hintText: '开始创作…',
                                        ),
                                      ),
                            ),
                          ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
