import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../models/comfy_workflow.dart';
import '../../api/comfyui/workflow_binding.dart';
import '../../notifiers/comfy_workflow_notifier.dart';

class ComfyWorkflowEditorPage extends ConsumerStatefulWidget {
  const ComfyWorkflowEditorPage({super.key, this.workflow});
  final ComfyWorkflow? workflow;

  @override
  ConsumerState<ComfyWorkflowEditorPage> createState() =>
      _ComfyWorkflowEditorPageState();
}

class _ComfyWorkflowEditorPageState
    extends ConsumerState<ComfyWorkflowEditorPage> {
  final _form = GlobalKey<FormState>();
  final _scroll = ScrollController();
  late final String _id = widget.workflow?.id ?? const Uuid().v4();
  late final String _initialJson =
      widget.workflow == null
          ? '{}'
          : const JsonEncoder.withIndent(
            '  ',
          ).convert(widget.workflow!.workflow);
  late final _name = TextEditingController(text: widget.workflow?.name ?? '')
    ..addListener(_changed);
  late final _json = TextEditingController(text: _initialJson)
    ..addListener(_changed);
  late final _initialBindings = const JsonEncoder.withIndent(
    '  ',
  ).convert(widget.workflow?.bindings ?? {});
  late final _bindings = TextEditingController(text: _initialBindings)
    ..addListener(_changed);
  late ComfyWorkflowType _type =
      widget.workflow?.type ?? ComfyWorkflowType.textToImage;
  bool _saving = false;
  bool _leaving = false;
  String? _error;
  bool get _readOnly => widget.workflow?.isBuiltin ?? false;

  void _changed() => setState(() {});
  bool get _dirty =>
      _name.text != (widget.workflow?.name ?? '') ||
      _json.text != _initialJson ||
      _bindings.text != _initialBindings ||
      _type != (widget.workflow?.type ?? ComfyWorkflowType.textToImage);

  @override
  void dispose() {
    _name.dispose();
    _json.dispose();
    _bindings.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _finish() {
    setState(() => _leaving = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context);
    });
  }

  Future<void> _close() async {
    if (_saving || _leaving) return;
    if (_dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder:
            (context) => AlertDialog(
              title: const Text('放弃未保存的修改？'),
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
    _finish();
  }

  Map<String, dynamic> _parseWorkflow() {
    final value = jsonDecode(_json.text);
    if (value is! Map<String, dynamic>)
      throw const FormatException('工作流 JSON 必须是对象');
    ComfyWorkflow.validateWorkflow(value);
    return value;
  }

  Future<void> _save() async {
    if (_readOnly || _saving || !_form.currentState!.validate()) return;
    final workflow = ComfyWorkflow(
      id: _id,
      name: _name.text.trim(),
      type: _type,
      workflow: _parseWorkflow(),
      bindings: _parseBindings(),
    );
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(comfyWorkflowsProvider.notifier).save(workflow);
      if (mounted) _finish();
    } catch (_) {
      if (mounted) setState(() => _error = '保存失败，请重试。当前输入已保留。');
      if (mounted && _scroll.hasClients) {
        _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _leaving || (!_saving && !_dirty),
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _close();
    },
    child: Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: _saving ? null : _close),
        title: Text(
          _readOnly
              ? '内置工作流 · 只读'
              : widget.workflow == null
              ? '新建工作流'
              : '编辑工作流',
        ),
        actions: [
          if (!_readOnly)
            TextButton.icon(
              key: const ValueKey('save-comfy-workflow'),
              onPressed: _saving ? null : _save,
              icon: const Icon(Icons.check),
              label: Text(_saving ? '保存中…' : '保存'),
            ),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: Form(
              key: _form,
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_error != null)
                      Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    TextFormField(
                      key: const ValueKey('comfy-workflow-name'),
                      controller: _name,
                      readOnly: _readOnly,
                      enabled: !_saving,
                      decoration: const InputDecoration(labelText: '工作流名称'),
                      validator:
                          (value) =>
                              value == null || value.trim().isEmpty
                                  ? '请输入名称'
                                  : null,
                    ),
                    const SizedBox(height: 20),
                    DropdownButtonFormField<ComfyWorkflowType>(
                      key: const ValueKey('comfy-workflow-type'),
                      initialValue: _type,
                      decoration: const InputDecoration(labelText: '类型'),
                      items: [
                        for (final type in ComfyWorkflowType.values)
                          DropdownMenuItem(
                            value: type,
                            child: Text(type.label),
                          ),
                      ],
                      onChanged:
                          _saving || _readOnly
                              ? null
                              : (type) {
                                if (type != null) setState(() => _type = type);
                              },
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        _readOnly
                            ? '内置预设随应用更新，可查看和复制配置；需要修改时请创建自定义预设。'
                            : '粘贴 ComfyUI 的 API 导出 JSON，并配置下方参数绑定。执行时只提交结果节点所依赖的分支。',
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      '参数绑定字典。留空对象 {} 可保存为草稿；绑定有效且已配置服务地址后，获授权的助手可调用。\n'
                      '普通输入："prompt": {"nodeId":"514","input":"value"}\n'
                      '结果："result": {"nodeId":"461","field":"images"}\n'
                      '固定图片："images": [{"nodeId":"470","input":"image"}]\n'
                      'Qwen 动态图片组："images": {"nodeId":"459:474","inputPrefix":"images.image_","loaderNodeId":"470","maxCount":16}\n'
                      '首图决定画布的图生图可配置 "imageSize":{"multiple":32}：width/height 在上传前等比适配并补白，不再绑定节点；编码器应保持 resolution=0。\n'
                      '可选绑定：negativePrompt、seed、steps、width、height。提示词可直接绑定编码器的 prompt 输入，以绕过增强分支。',
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('comfy-workflow-bindings'),
                      controller: _bindings,
                      readOnly: _readOnly,
                      enabled: !_saving,
                      minLines: 8,
                      maxLines: null,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 14,
                      ),
                      decoration: const InputDecoration(
                        labelText: '参数绑定 JSON',
                        alignLabelWithHint: true,
                        border: OutlineInputBorder(),
                      ),
                      validator: (_) {
                        try {
                          final bindings = _parseBindings();
                          if (bindings.isNotEmpty)
                            WorkflowBinding.validate(
                              ComfyWorkflow(
                                id: _id,
                                name:
                                    _name.text.trim().isEmpty
                                        ? '草稿'
                                        : _name.text.trim(),
                                type: _type,
                                workflow: _parseWorkflow(),
                                bindings: bindings,
                              ),
                            );
                          return null;
                        } on FormatException catch (error) {
                          return error.message;
                        }
                      },
                    ),
                    TextFormField(
                      key: const ValueKey('comfy-workflow-json'),
                      controller: _json,
                      readOnly: _readOnly,
                      enabled: !_saving,
                      minLines: 14,
                      maxLines: null,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 14,
                      ),
                      decoration: const InputDecoration(
                        labelText: '工作流 JSON',
                        alignLabelWithHint: true,
                        border: OutlineInputBorder(),
                      ),
                      validator: (_) {
                        try {
                          _parseWorkflow();
                          return null;
                        } on FormatException catch (error) {
                          return error.message;
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Map<String, dynamic> _parseBindings() {
    final value = jsonDecode(_bindings.text);
    if (value is! Map<String, dynamic>)
      throw const FormatException('绑定 JSON 必须是对象');
    return value;
  }
}
