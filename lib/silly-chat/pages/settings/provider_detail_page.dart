import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../api/api.dart';
import '../../models/app_settings.dart';
import '../../notifiers/provider_notifier.dart';
import '../../notifiers/settings_notifier.dart';
import '../../widgets/provider_balance.dart';
import '../../widgets/provider_logo.dart';
import 'provider_editor_dialog.dart';

class ProviderDetailPage extends ConsumerStatefulWidget {
  const ProviderDetailPage({super.key, required this.id});
  final String id;
  @override
  ConsumerState<ProviderDetailPage> createState() => _ProviderDetailPageState();
}

class _ProviderDetailPageState extends ConsumerState<ProviderDetailPage> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _message;
  String? _testModel;
  ApiCancellation? _cancellation;
  @override
  void dispose() {
    _cancellation?.cancel();
    _key.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String> Function(ApiCancellation) action) async {
    if (_busy) return;
    final token = ApiCancellation();
    _cancellation = token;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final result = await action(token);
      if (mounted) setState(() => _message = result);
    } catch (error) {
      if (mounted)
        setState(
          () =>
              _message =
                  error is ApiException
                      ? error.message
                      : '操作失败，请重试；原有配置和模型仍保留。',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addModel() async {
    var text = '';
    final result = await showDialog<String>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('添加模型 ID'),
            content: TextField(
              key: const ValueKey('manual-model-id'),
              autofocus: true,
              decoration: const InputDecoration(labelText: '模型 ID'),
              onChanged: (value) => text = value,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              TextButton(
                key: const ValueKey('confirm-add-model'),
                onPressed: () {
                  if (text.trim().isNotEmpty)
                    Navigator.pop(context, text.trim());
                },
                child: const Text('添加'),
              ),
            ],
          ),
    );
    if (!mounted || result == null) return;
    final notifier = ref.read(providersProvider.notifier);
    await _run((_) async {
      await notifier.addModel(widget.id, result);
      return '模型已添加';
    });
  }

  Future<void> _editContextWindow(
    ModelDescriptor model,
    int? configured,
  ) async {
    var text = configured?.toString() ?? '';
    String? error;
    final result = await showDialog<({int? window})>(
      context: context,
      builder:
          (context) => StatefulBuilder(
            builder:
                (context, setDialogState) => AlertDialog(
                  title: const Text('最大上下文 Token'),
                  content: SizedBox(
                    width: 360,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(model.name ?? model.id),
                        const SizedBox(height: 12),
                        TextFormField(
                          key: const ValueKey('model-context-window'),
                          initialValue: text,
                          autofocus: true,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: '最大上下文 Token',
                            hintText: model.contextWindow?.toString(),
                            errorText: error,
                          ),
                          onChanged: (value) => text = value,
                        ),
                        const SizedBox(height: 8),
                        const Text('留空使用服务商返回的窗口；未提供则保持未知。'),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      key: const ValueKey('save-model-context-window'),
                      onPressed: () {
                        final value = text.trim();
                        final window = int.tryParse(value);
                        if (value.isNotEmpty &&
                            (window == null || window <= 0)) {
                          setDialogState(() => error = '请输入正整数，或留空');
                          return;
                        }
                        Navigator.pop(context, (window: window));
                      },
                      child: const Text('保存'),
                    ),
                  ],
                ),
          ),
    );
    if (!mounted || result == null) return;
    await _run((_) async {
      await ref
          .read(providersProvider.notifier)
          .setModelContextWindow(widget.id, model.id, result.window);
      return '模型上下文窗口已保存';
    });
  }

  Future<void> _toggleFavorite(ModelRef model) async {
    try {
      await ref.read(settingsProvider.notifier).toggleFavorite(model);
    } catch (_) {
      if (mounted) setState(() => _message = '收藏保存失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final providers = ref.watch(providersProvider);
    final favorites =
        ref.watch(settingsProvider).asData?.value.favoriteModels ??
        const <ModelRef>[];
    bool isFavorite(String providerId, String modelId) =>
        favorites.contains(ModelRef(providerId: providerId, modelId: modelId));
    final entry =
        providers.asData?.value.items
            .where((entry) => entry.id == widget.id)
            .firstOrNull;
    if (entry == null)
      return Scaffold(
        appBar: AppBar(title: const Text('服务商')),
        body: const Center(child: Text('服务商不可用，请返回列表重试。')),
      );
    final notifier = ref.read(providersProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    final selected =
        entry.models.where((m) => m.id == _testModel).firstOrNull ??
        entry.models.firstOrNull;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            ProviderLogo(providerId: entry.id, size: 26),
            const SizedBox(width: 10),
            Flexible(child: Text(entry.name, overflow: TextOverflow.ellipsis)),
          ],
        ),
        actions: [
          if (!entry.profile.isBuiltin) ...[
            IconButton(
              tooltip: '编辑服务商',
              onPressed:
                  _busy
                      ? null
                      : () => showDialog<String>(
                        context: context,
                        barrierDismissible: false,
                        builder:
                            (_) => ProviderEditorDialog(profile: entry.profile),
                      ),
              icon: const Icon(Icons.edit_outlined),
            ),
            IconButton(
              tooltip: '删除服务商',
              onPressed:
                  _busy
                      ? null
                      : () async {
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder:
                              (context) => AlertDialog(
                                title: const Text('删除服务商？'),
                                content: const Text(
                                  '密钥将一起清除，相关请求会停止。使用此服务商的模型用途需要重新选择。',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed:
                                        () => Navigator.pop(context, false),
                                    child: const Text('取消'),
                                  ),
                                  FilledButton(
                                    onPressed:
                                        () => Navigator.pop(context, true),
                                    child: const Text('删除'),
                                  ),
                                ],
                              ),
                        );
                        if (!mounted || confirmed != true) return;
                        await _run((_) async {
                          await notifier.delete(widget.id);
                          return '已删除';
                        });
                        if (mounted && _message == '已删除')
                          Navigator.of(context).pop();
                      },
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            entry.profile.isBuiltin ? '预装服务商' : '自定义服务商',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          SelectableText(entry.profile.baseUrl),
          const SizedBox(height: 20),
          TextField(
            key: const ValueKey('api-key'),
            controller: _key,
            enabled: !_busy,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'API Key',
              helperText: entry.hasKey ? '已配置；输入新 Key 可替换' : '尚未配置',
              suffixIcon: const Icon(Icons.lock_outline),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                key: const ValueKey('save-api-key'),
                onPressed:
                    _busy
                        ? null
                        : () {
                          final value = _key.text.trim();
                          if (value.isEmpty) {
                            setState(() => _message = '请输入 API Key');
                            return;
                          }
                          _run((_) async {
                            await notifier.setKey(widget.id, value);
                            if (mounted) _key.clear();
                            return '密钥已安全保存';
                          });
                        },
                child: const Text('保存 Key'),
              ),
              TextButton(
                onPressed:
                    _busy || !entry.hasKey
                        ? null
                        : () => _run((_) async {
                          await notifier.clearKey(widget.id);
                          return 'Key 已清除，相关请求已停止';
                        }),
                child: const Text('清除 Key'),
              ),
            ],
          ),
          if (entry.issue != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(entry.issue!),
            ),
          if (entry.profile.adapterType.supportsBalance) ...[
            const Divider(height: 40),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '账户余额',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        entry.balance == null
                            ? '尚未查询；每次对话结束后自动更新'
                            : '${balanceText(entry.balance)} · 更新于 '
                                '${entry.balanceAt!.toLocal().toString().split('.').first}',
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  key: const ValueKey('refresh-balance'),
                  onPressed:
                      _busy || !entry.hasKey
                          ? null
                          : () => _run((token) async {
                            final settings = await container.read(
                              settingsProvider.future,
                            );
                            final balance = await notifier.refreshBalance(
                              widget.id,
                              network: settings.network,
                              cancellation: token,
                            );
                            return '余额 ${balanceText(balance)}';
                          }),
                  icon: const Icon(Icons.account_balance_wallet_outlined),
                  label: const Text('查询余额'),
                ),
              ],
            ),
          ],
          const Divider(height: 40),
          Row(
            children: [
              Expanded(
                child: Text(
                  '模型',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (!entry.profile.isBuiltin)
                TextButton.icon(
                  onPressed: _busy ? null : _addModel,
                  icon: const Icon(Icons.add),
                  label: const Text('手动添加'),
                ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('refresh-models'),
                onPressed:
                    _busy || !entry.hasKey
                        ? null
                        : () => _run((token) async {
                          final settings = await container.read(
                            settingsProvider.future,
                          );
                          await notifier.refreshModels(
                            widget.id,
                            settings.network,
                            cancellation: token,
                          );
                          return '模型列表已刷新';
                        }),
                icon: const Icon(Icons.sync),
                label: const Text('刷新模型'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('test-connection'),
                onPressed:
                    _busy || !entry.hasKey || selected == null
                        ? null
                        : () => _run((token) async {
                          final settings = await container.read(
                            settingsProvider.future,
                          );
                          final connection = await notifier.resolve(
                            ModelRef(
                              providerId: widget.id,
                              modelId: selected.id,
                            ),
                            settings.network,
                          );
                          final result = await connection.client.testConnection(
                            model: selected.id,
                            modelOverride: connection.model,
                            cancellation: token,
                          );
                          return result.succeeded
                              ? '连接成功 · ${result.elapsed.inMilliseconds} ms · ${selected.id}'
                              : result.result.error?.message ?? '连接测试失败';
                        }),
                icon: const Icon(Icons.network_check),
                label: const Text('测试所选模型'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            entry.refreshedAt == null
                ? '尚未从服务商刷新模型列表'
                : '最近刷新：${entry.refreshedAt!.toLocal().toString().split('.').first}',
          ),
          const Text('测试会发送一次简短请求。模型能力未返回的字段保持未知。'),
          if (_busy)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: LinearProgressIndicator(),
            ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Semantics(liveRegion: true, child: Text(_message!)),
            ),
          if (entry.models.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('暂无模型，请刷新列表或手动添加模型 ID。'),
            ),
          for (final model in entry.models)
            ListTile(
              key: ValueKey('test-model-${model.id}'),
              leading: Icon(
                selected?.id == model.id
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              enabled: !_busy,
              onTap: () => setState(() => _testModel = model.id),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: ValueKey('favorite-model-${model.id}'),
                    tooltip: isFavorite(entry.id, model.id) ? '取消收藏' : '收藏',
                    onPressed:
                        () => _toggleFavorite(
                          ModelRef(providerId: entry.id, modelId: model.id),
                        ),
                    icon: Icon(
                      isFavorite(entry.id, model.id)
                          ? Icons.star
                          : Icons.star_border,
                      color:
                          isFavorite(entry.id, model.id)
                              ? Theme.of(context).colorScheme.primary
                              : null,
                    ),
                  ),
                  if (!entry.profile.isBuiltin)
                    IconButton(
                      key: ValueKey('edit-context-window-${model.id}'),
                      tooltip: '设置最大上下文 Token',
                      onPressed:
                          _busy
                              ? null
                              : () => _editContextWindow(
                                model,
                                entry.profile.models
                                    .where((item) => item.id == model.id)
                                    .firstOrNull
                                    ?.contextWindow,
                              ),
                      icon: const Icon(Icons.tune_rounded),
                    ),
                ],
              ),
              title: Text(model.name ?? model.id),
              subtitle: Text(
                [
                  if (model.name != null) model.id,
                  if (model.contextWindow != null) '上下文 ${model.contextWindow}',
                  if (model.supportsImages == true) '图片',
                  if (model.supportsTools == true) '工具',
                  if (model.supportsReasoning == true) '推理',
                  if (model.contextWindow == null &&
                      model.supportsImages == null &&
                      model.supportsTools == null &&
                      model.supportsReasoning == null)
                    '能力信息未知',
                ].join(' · '),
              ),
            ),
        ],
      ),
    );
  }
}
