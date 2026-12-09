import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/app_settings.dart';
import '../../notifiers/provider_notifier.dart';
import '../../notifiers/settings_notifier.dart';
import '../../widgets/provider_logo.dart';
import 'provider_list_page.dart';

class ModelPickerPage extends ConsumerStatefulWidget {
  const ModelPickerPage({super.key, required this.purpose});
  final ModelPurpose purpose;
  @override
  ConsumerState<ModelPickerPage> createState() => _ModelPickerPageState();
}

class _ModelPickerPageState extends ConsumerState<ModelPickerPage> {
  bool _saving = false;
  String? _error;
  Future<void> _select(ModelRef? model) async {
    if (_saving) return;
    final notifier = ref.read(settingsProvider.notifier);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await notifier.setModel(widget.purpose, model);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) setState(() => _error = '保存失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final providers = ref.watch(providersProvider);
    final settings = ref.watch(settingsProvider).asData?.value;
    final selection =
        widget.purpose == ModelPurpose.chat
            ? settings?.defaultModel
            : settings?.quickModel;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.purpose == ModelPurpose.chat ? '默认模型' : '快速模型'),
        ),
        body: providers.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error:
              (_, __) => Center(
                child: TextButton(
                  onPressed: () => ref.invalidate(providersProvider),
                  child: const Text('读取失败，重试'),
                ),
              ),
          data:
              (value) => ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  ListTile(
                    key: const ValueKey('clear-model'),
                    title: Text(
                      widget.purpose == ModelPurpose.quick ? '跟随默认模型' : '暂不选择',
                    ),
                    onTap: _saving ? null : () => _select(null),
                  ),
                  if (_error != null) Text(_error!),
                  if (selection != null)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        '当前：${value.items.where((entry) => entry.id == selection.providerId).firstOrNull?.name ?? '服务商暂不可用'} / ${selection.modelId}',
                      ),
                    ),
                  for (final entry in value.items) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          ProviderLogo(providerId: entry.id, size: 24),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              '${entry.name}${entry.hasKey ? '' : '（未配置 Key）'}',
                              style: Theme.of(context).textTheme.titleSmall,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    for (final model in entry.models)
                      ListTile(
                        key: ValueKey('select-${entry.id}-${model.id}'),
                        enabled: entry.hasKey && !_saving,
                        title: Text(model.name ?? model.id),
                        subtitle: model.name == null ? null : Text(model.id),
                        trailing:
                            selection?.providerId == entry.id &&
                                    selection?.modelId == model.id
                                ? const Icon(Icons.check)
                                : null,
                        onTap:
                            () => _select(
                              ModelRef(providerId: entry.id, modelId: model.id),
                            ),
                      ),
                  ],
                  const SizedBox(height: 20),
                  TextButton(
                    onPressed:
                        _saving
                            ? null
                            : () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const ProviderListPage(),
                              ),
                            ),
                    child: const Text('配置服务商或添加模型'),
                  ),
                ],
              ),
        ),
      ),
    );
  }
}
