import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/comfyui/workflow_binding.dart';
import '../../models/comfy_settings.dart';
import '../../models/comfy_workflow.dart';
import '../../notifiers/comfy_settings_notifier.dart';
import '../../notifiers/comfy_workflow_notifier.dart';
import 'comfy_workflow_editor_page.dart';

class ComfySettingsPage extends ConsumerStatefulWidget {
  const ComfySettingsPage({super.key});

  @override
  ConsumerState<ComfySettingsPage> createState() => _ComfySettingsPageState();
}

class _ComfySettingsPageState extends ConsumerState<ComfySettingsPage> {
  final _form = GlobalKey<FormState>();
  TextEditingController? _url;
  String? _savedUrl;
  int _maxPixels = ComfySettings.defaultMaxImagePixels;
  int _savedPixels = ComfySettings.defaultMaxImagePixels;
  String _textWorkflowId = ComfyWorkflow.defaultTextToImageId;
  String _imageWorkflowId = ComfyWorkflow.defaultImageToImageId;
  String _savedTextWorkflowId = ComfyWorkflow.defaultTextToImageId;
  String _savedImageWorkflowId = ComfyWorkflow.defaultImageToImageId;
  bool _busy = false;
  bool _leaving = false;
  String? _error;
  bool get _dirty =>
      _url != null &&
      (_url!.text != _savedUrl ||
          _maxPixels != _savedPixels ||
          _textWorkflowId != _savedTextWorkflowId ||
          _imageWorkflowId != _savedImageWorkflowId);

  @override
  void dispose() {
    _url?.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    if (_busy || _leaving) return;
    if (_dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder:
            (context) => AlertDialog(
              title: const Text('放弃未保存的 ComfyUI 设置？'),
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
      );
      if (discard != true || !mounted) return;
    }
    setState(() => _leaving = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context);
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _error = '操作失败，请重试。当前输入已保留。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveSettings() async {
    if (_busy || !_form.currentState!.validate()) return;
    final url = ComfySettings.normalizeBaseUrl(_url!.text);
    await _run(() async {
      final pixels = _maxPixels;
      final textId = _textWorkflowId, imageId = _imageWorkflowId;
      await ref
          .read(comfySettingsProvider.notifier)
          .save(
            ComfySettings(
              baseUrl: url,
              maxImagePixels: pixels,
              textToImageWorkflowId: textId,
              imageToImageWorkflowId: imageId,
            ),
          );
      if (!mounted) return;
      _savedUrl = url;
      _savedPixels = pixels;
      _savedTextWorkflowId = textId;
      _savedImageWorkflowId = imageId;
      _url!.text = url;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('ComfyUI 设置已保存')));
    });
  }

  void _edit([ComfyWorkflow? workflow]) => Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => ComfyWorkflowEditorPage(workflow: workflow),
    ),
  );

  Future<void> _delete(ComfyWorkflow workflow) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('删除工作流？'),
            content: Text('删除“${workflow.name}”及其 JSON 配置。'),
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
      await _run(
        () => ref.read(comfyWorkflowsProvider.notifier).delete(workflow.id),
      );
  }

  Widget _workflowSlot(ComfyWorkflowType type, List<ComfyWorkflow> workflows) {
    final selected =
        type == ComfyWorkflowType.textToImage
            ? _textWorkflowId
            : _imageWorkflowId;
    final choices =
        workflows.where((workflow) {
          if (workflow.type != type) return false;
          try {
            WorkflowBinding.validate(workflow);
            return true;
          } on FormatException {
            return false;
          }
        }).toList();
    final available = choices.any((workflow) => workflow.id == selected);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: DropdownButtonFormField<String>(
        key: ValueKey('comfy-default-${type.name}'),
        initialValue: selected,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: '默认${type.label}工作流',
          helperText: available ? null : '当前预设不可用，请重新选择。',
        ),
        items: [
          if (!available)
            DropdownMenuItem(
              value: selected,
              enabled: false,
              child: const Text('当前预设不可用'),
            ),
          for (final workflow in choices)
            DropdownMenuItem(
              value: workflow.id,
              child: Text(
                '${workflow.name}${workflow.isBuiltin ? ' · 内置' : ''}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged:
            _busy
                ? null
                : (value) {
                  if (value == null) return;
                  setState(() {
                    if (type == ComfyWorkflowType.textToImage)
                      _textWorkflowId = value;
                    else
                      _imageWorkflowId = value;
                  });
                },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(comfySettingsProvider);
    final workflows = ref.watch(comfyWorkflowsProvider);
    // 只在首次成功读取时建立本地草稿，重建不覆盖尚未保存的输入。
    if (_url == null && settings.asData != null) {
      _savedUrl = settings.asData!.value.baseUrl;
      _maxPixels = _savedPixels = settings.asData!.value.maxImagePixels;
      _textWorkflowId =
          _savedTextWorkflowId = settings.asData!.value.textToImageWorkflowId;
      _imageWorkflowId =
          _savedImageWorkflowId = settings.asData!.value.imageToImageWorkflowId;
      _url = TextEditingController(text: _savedUrl)
        ..addListener(() => setState(() {}));
    }
    return PopScope(
      canPop: _leaving || (!_busy && !_dirty),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('ComfyUI'),
          leading: BackButton(onPressed: _busy ? null : _close),
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
                children: [
                  Text('服务配置', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 12),
                  settings.when(
                    loading: () => const LinearProgressIndicator(),
                    error:
                        (_, __) => ListTile(
                          title: const Text('服务配置读取失败，原文件已保留'),
                          trailing: TextButton(
                            onPressed:
                                () => ref.invalidate(comfySettingsProvider),
                            child: const Text('重试'),
                          ),
                        ),
                    data:
                        (_) => Form(
                          key: _form,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              TextFormField(
                                key: const ValueKey('comfy-base-url'),
                                controller: _url,
                                enabled: !_busy,
                                keyboardType: TextInputType.url,
                                autocorrect: false,
                                decoration: const InputDecoration(
                                  labelText: '服务地址',
                                  hintText: 'http://127.0.0.1:8188',
                                ),
                                validator: (value) {
                                  try {
                                    ComfySettings.normalizeBaseUrl(value ?? '');
                                    return null;
                                  } on FormatException catch (error) {
                                    return error.message;
                                  }
                                },
                              ),
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 12),
                                child: Text(
                                  '填写运行 ComfyUI 的设备地址，可包含代理路径前缀；留空表示未配置。手机连接电脑时需填写手机可访问的电脑地址。',
                                ),
                              ),
                              Text(
                                '单图最大像素数：${(_maxPixels / 1000000).toStringAsFixed(2)} 百万像素',
                                key: const ValueKey('comfy-pixel-label'),
                              ),
                              Text(
                                '相当于约 ${math.sqrt(_maxPixels).round()} × ${math.sqrt(_maxPixels).round()}；超限时等比缩小，包含补白区域。',
                              ),
                              Slider(
                                key: const ValueKey('comfy-max-pixels'),
                                min: 18,
                                max: 24,
                                divisions: 24,
                                value: math.log(_maxPixels) / math.ln2,
                                label:
                                    '${(_maxPixels / 1000000).toStringAsFixed(2)} MP',
                                onChanged:
                                    _busy
                                        ? null
                                        : (value) => setState(() {
                                          _maxPixels =
                                              math.pow(2, value).round();
                                        }),
                              ),
                              const Text('每张参考图与生成画布分别遵守上限。此上限不代表多图任务的总像素预算。'),
                              const SizedBox(height: 20),
                              Text(
                                '默认工作流',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const Text('工具未指定预设时使用以下选择。自定义预设需完成参数绑定后才可选择。'),
                              for (final type in ComfyWorkflowType.values)
                                _workflowSlot(
                                  type,
                                  workflows.asData?.value.items ?? const [],
                                ),
                              const SizedBox(height: 12),
                              FilledButton(
                                key: const ValueKey('save-comfy-settings'),
                                onPressed:
                                    _busy || !_dirty ? null : _saveSettings,
                                child: const Text('保存设置'),
                              ),
                            ],
                          ),
                        ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  const Divider(height: 40),
                  Text('工作流预设', style: Theme.of(context).textTheme.titleLarge),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      '内置预设只读，随应用更新。自定义预设可自由创建和编辑。任务在切换页面后继续执行；停止回复只停止本地等待。',
                    ),
                  ),
                  workflows.when(
                    loading: () => const LinearProgressIndicator(),
                    error:
                        (_, __) => ListTile(
                          title: const Text('工作流读取失败'),
                          trailing: TextButton(
                            onPressed:
                                _busy
                                    ? null
                                    : () =>
                                        ref.invalidate(comfyWorkflowsProvider),
                            child: const Text('重试'),
                          ),
                        ),
                    data:
                        (collection) => Column(
                          children: [
                            for (final issue in collection.issues)
                              ListTile(
                                leading: const Icon(
                                  Icons.warning_amber_rounded,
                                ),
                                title: Text('无法读取工作流：${issue.id}'),
                                subtitle: Text('${issue.error}\n原文件已保留'),
                              ),
                            if (collection.issues.isNotEmpty)
                              TextButton(
                                onPressed:
                                    _busy
                                        ? null
                                        : () => _run(
                                          () =>
                                              ref
                                                  .read(
                                                    comfyWorkflowsProvider
                                                        .notifier,
                                                  )
                                                  .reload(),
                                        ),
                                child: const Text('重新读取工作流'),
                              ),
                            if (collection.items.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(24),
                                child: Text('还没有工作流预设'),
                              ),
                            for (final builtin in [true, false]) ...[
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                  child: Text(
                                    builtin ? '内置预设 · 只读' : '自定义预设',
                                    style:
                                        Theme.of(context).textTheme.titleMedium,
                                  ),
                                ),
                              ),
                              for (final workflow in collection.items.where(
                                (p) => p.isBuiltin == builtin,
                              ))
                                ListTile(
                                  key: ValueKey(
                                    'comfy-workflow-${workflow.id}',
                                  ),
                                  leading: const Icon(
                                    Icons.account_tree_outlined,
                                  ),
                                  title: Text(workflow.name),
                                  subtitle: Text(workflow.type.label),
                                  onTap: _busy ? null : () => _edit(workflow),
                                  trailing:
                                      workflow.isBuiltin
                                          ? const Icon(
                                            Icons.lock_outline,
                                            size: 20,
                                          )
                                          : IconButton(
                                            tooltip: '删除工作流',
                                            onPressed:
                                                _busy
                                                    ? null
                                                    : () => _delete(workflow),
                                            icon: const Icon(
                                              Icons.delete_outline,
                                            ),
                                          ),
                                ),
                            ],
                          ],
                        ),
                  ),
                ],
              ),
            ),
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          key: const ValueKey('create-comfy-workflow'),
          onPressed: _busy || !workflows.hasValue ? null : () => _edit(),
          icon: const Icon(Icons.add),
          label: const Text('新建自定义预设'),
        ),
      ),
    );
  }
}
