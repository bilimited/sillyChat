import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/api_config.dart';
import '../../api/deepseek_tools_client.dart';
import '../../models/external_api_settings.dart';
import '../../models/provider_profile.dart';
import '../../notifiers/external_api_notifier.dart';
import '../../notifiers/provider_notifier.dart';
import '../../tools/tool_context.dart';

/// 外部联网服务的配置页：只能选预置服务商并填入密钥。
class ExternalApiPage extends ConsumerStatefulWidget {
  const ExternalApiPage({super.key});

  @override
  ConsumerState<ExternalApiPage> createState() => _ExternalApiPageState();
}

class _ExternalApiPageState extends ConsumerState<ExternalApiPage> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _message;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final message = await action();
      if (mounted) setState(() => _message = message);
    } on ExternalApiException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } on StateError catch (error) {
      if (mounted) setState(() => _message = '${error.message}');
    } on ArgumentError catch (error) {
      if (mounted) setState(() => _message = '${error.message}');
    } catch (_) {
      if (mounted) setState(() => _message = '操作失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  ExternalApiNotifier get _notifier => ref.read(externalApiProvider.notifier);

  void _toggle(bool value) => _run(() async {
    await _notifier.setProvider(value ? ExternalApiProvider.deepseek : null);
    return value ? '已启用联网工具' : '已停用联网工具';
  });

  void _selectProvider(ExternalApiProvider provider) => _run(() async {
    await _notifier.setProvider(provider);
    return '已选择 ${provider.label}';
  });

  void _saveKey() {
    final value = _key.text.trim();
    if (value.isEmpty) {
      setState(() => _message = '请输入 API Key');
      return;
    }
    _run(() async {
      await _notifier.saveKey(value);
      _key.clear();
      return '密钥已保存';
    });
  }

  void _clearKey() => _run(() async {
    await _notifier.clearKey();
    return '密钥已清除，联网工具将不再暴露';
  });

  void _reuseKey(ProviderEntry entry) => _run(() async {
    await _notifier.reuseKeyFrom(entry.profile.id);
    return '已沿用「${entry.name}」的密钥';
  });

  void _test() => _run(() async {
    final elapsed = await _notifier.testConnection();
    final seconds = (elapsed.inMilliseconds / 1000).toStringAsFixed(1);
    return '连接正常，用时 $seconds 秒';
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final async = ref.watch(externalApiProvider);
    // 已配置密钥的 DeepSeek 模型服务商，可把密钥复制过来。
    final reusable =
        ref
            .watch(providersProvider)
            .asData
            ?.value
            .items
            .where(
              (entry) =>
                  entry.profile.adapterType == ApiAdapterType.deepseek &&
                  entry.hasKey,
            )
            .firstOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('联网服务')),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error:
            (_, __) => Center(
              child: TextButton(
                onPressed: () => ref.invalidate(externalApiProvider),
                child: const Text('读取失败，重试'),
              ),
            ),
        data: (state) {
          final settings = state.settings;
          final enabled = settings.enabled;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: SwitchListTile(
                  key: const ValueKey('web-tools-enabled'),
                  title: const Text('启用联网工具'),
                  subtitle: const Text('助手自行决定是否搜索或读取链接'),
                  value: enabled,
                  onChanged: _busy ? null : _toggle,
                ),
              ),
              const SizedBox(height: 16),
              Text('服务商', style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                '只提供预置服务商，地址固定，不支持自定义。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Card(
                child: Column(
                  children: [
                    for (final provider in ExternalApiProvider.values)
                      ListTile(
                        key: ValueKey('external-provider-${provider.id}'),
                        enabled: !_busy,
                        selected: settings.provider == provider,
                        leading: const Icon(Icons.travel_explore_outlined),
                        title: Text(provider.label),
                        subtitle: Text(
                          '${provider.description}\n${provider.baseUrl}',
                        ),
                        isThreeLine: true,
                        trailing: Icon(
                          settings.provider == provider
                              ? Icons.check_circle
                              : Icons.circle_outlined,
                          color:
                              settings.provider == provider
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.onSurfaceVariant,
                        ),
                        onTap: _busy ? null : () => _selectProvider(provider),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text('API Key', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('external-api-key'),
                controller: _key,
                enabled: !_busy && enabled,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'DeepSeek API Key',
                  helperText:
                      !enabled
                          ? '先选择并启用服务商'
                          : state.hasKey
                          ? '已保存；输入新 Key 可替换'
                          : '尚未配置',
                  suffixIcon: const Icon(Icons.lock_outline),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    key: const ValueKey('save-external-api-key'),
                    onPressed: _busy || !enabled ? null : _saveKey,
                    child: const Text('保存 Key'),
                  ),
                  TextButton(
                    key: const ValueKey('clear-external-api-key'),
                    onPressed: _busy || !state.hasKey ? null : _clearKey,
                    child: const Text('清除 Key'),
                  ),
                  if (reusable != null)
                    OutlinedButton.icon(
                      key: const ValueKey('reuse-deepseek-key'),
                      onPressed:
                          _busy || !enabled ? null : () => _reuseKey(reusable),
                      icon: const Icon(Icons.content_copy, size: 18),
                      label: const Text('沿用已有密钥'),
                    ),
                ],
              ),
              if (reusable != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '将复制「${reusable.name}」的密钥，之后两者可分别更换。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              if (state.issue != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    state.issue!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_message!),
                ),
              const Divider(height: 32),
              Text('能力', style: theme.textTheme.titleMedium),
              SwitchListTile(
                key: const ValueKey('web-search-enabled'),
                contentPadding: EdgeInsets.zero,
                title: const Text('联网搜索'),
                subtitle: const Text('向助手暴露 web_search，只返回标题、链接与摘要'),
                value: settings.search,
                onChanged:
                    _busy || !enabled
                        ? null
                        : (value) => _run(() async {
                          await _notifier.setCapabilities(search: value);
                          return value ? '已开启联网搜索' : '已关闭联网搜索';
                        }),
              ),
              SwitchListTile(
                key: const ValueKey('web-read-enabled'),
                contentPadding: EdgeInsets.zero,
                title: const Text('读取链接'),
                subtitle: const Text('向助手暴露 web_read，抓取网页正文'),
                value: settings.read,
                onChanged:
                    _busy || !enabled
                        ? null
                        : (value) => _run(() async {
                          await _notifier.setCapabilities(read: value);
                          return value ? '已开启读取链接' : '已关闭读取链接';
                        }),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  key: const ValueKey('test-external-api'),
                  onPressed: _busy || !state.hasKey ? null : _test,
                  icon: const Icon(Icons.wifi_tethering),
                  label: const Text('测试连接'),
                ),
              ),
              const Divider(height: 32),
              Text(
                '密钥存放在系统安全存储，不会进入数据导出包。'
                '搜索与抓取按 DeepSeek 的成功请求计费（5 元/千次），限速由账号决定。'
                '助手需在角色编辑的「工具授权」里勾选「联网」，单次回复内两个联网工具'
                '合计最多调用 ${ToolCallBudget.defaultWebCalls} 次。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.6,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
