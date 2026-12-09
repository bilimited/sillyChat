import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../api/api.dart';
import '../../models/provider_profile.dart';
import '../../notifiers/provider_notifier.dart';

class ProviderEditorDialog extends ConsumerStatefulWidget {
  const ProviderEditorDialog({super.key, this.profile});
  final ProviderProfile? profile;
  @override
  ConsumerState<ProviderEditorDialog> createState() =>
      _ProviderEditorDialogState();
}

class _ProviderEditorDialogState extends ConsumerState<ProviderEditorDialog> {
  final _form = GlobalKey<FormState>();
  late final String _id = widget.profile?.id ?? const Uuid().v4();
  late final _name = TextEditingController(text: widget.profile?.name ?? '');
  late final _url = TextEditingController(text: widget.profile?.baseUrl ?? '');
  final _key = TextEditingController();
  late ApiAdapterType _adapter =
      widget.profile?.adapterType ?? ApiAdapterType.openaiChatCompletions;
  bool _saving = false;
  String? _error;
  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final notifier = ref.read(providersProvider.notifier);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final id = await notifier.saveCustom(
        id: _id,
        name: _name.text,
        baseUrl: _url.text,
        adapterType: _adapter,
        apiKey: _key.text.trim().isEmpty ? null : _key.text,
      );
      if (mounted) Navigator.of(context).pop(id);
    } catch (_) {
      if (mounted) setState(() => _error = '保存失败，请重试；已保存的配置可在列表中查看。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(widget.profile == null ? '自定义服务商' : '编辑服务商'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  key: const ValueKey('provider-name'),
                  controller: _name,
                  enabled: !_saving,
                  decoration: const InputDecoration(labelText: '名称'),
                  validator: (v) => v?.trim().isEmpty != false ? '请输入名称' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('provider-url'),
                  controller: _url,
                  enabled: !_saving,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: '基础地址',
                    hintText: 'https://example.com/v1',
                  ),
                  validator: (value) {
                    try {
                      ApiConfig.validateBaseUrl(value?.trim() ?? '');
                      return null;
                    } catch (_) {
                      return '请输入有效的 HTTP(S) 地址';
                    }
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<ApiAdapterType>(
                  initialValue: _adapter,
                  decoration: const InputDecoration(labelText: '兼容协议'),
                  items: const [
                    DropdownMenuItem(
                      value: ApiAdapterType.openaiChatCompletions,
                      child: Text('Chat Completions'),
                    ),
                    DropdownMenuItem(
                      value: ApiAdapterType.openaiResponses,
                      child: Text('Responses'),
                    ),
                  ],
                  onChanged:
                      _saving
                          ? null
                          : (value) => setState(() => _adapter = value!),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('provider-key'),
                  controller: _key,
                  enabled: !_saving,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'API Key（可稍后填写）',
                    helperText: '留空保留已有密钥',
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_error!),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('save-provider'),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? '保存中…' : '保存'),
        ),
      ],
    ),
  );
}
