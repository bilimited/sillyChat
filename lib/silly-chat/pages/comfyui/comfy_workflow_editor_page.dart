import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../models/comfy_workflow.dart';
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
  late ComfyWorkflowType _type =
      widget.workflow?.type ?? ComfyWorkflowType.textToImage;
  bool _saving = false;
  bool _leaving = false;
  String? _error;

  void _changed() => setState(() {});
  bool get _dirty =>
      _name.text != (widget.workflow?.name ?? '') ||
      _json.text != _initialJson ||
      _type != (widget.workflow?.type ?? ComfyWorkflowType.textToImage);

  @override
  void dispose() {
    _name.dispose();
    _json.dispose();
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
    if (_saving || !_form.currentState!.validate()) return;
    final workflow = ComfyWorkflow(
      id: _id,
      name: _name.text.trim(),
      type: _type,
      workflow: _parseWorkflow(),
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
        title: Text(widget.workflow == null ? '新建工作流' : '编辑工作流'),
        actions: [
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
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.all(20),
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
                        DropdownMenuItem(value: type, child: Text(type.label)),
                    ],
                    onChanged:
                        _saving
                            ? null
                            : (type) {
                              if (type != null) setState(() => _type = type);
                            },
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text('粘贴 ComfyUI 的 API 导出 JSON。当前支持保存与编辑，尚未接入图片生成。'),
                  ),
                  TextFormField(
                    key: const ValueKey('comfy-workflow-json'),
                    controller: _json,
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
  );
}
