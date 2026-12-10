import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../api/api_config.dart';
import '../../models/app_settings.dart';
import '../../models/character.dart';
import '../../models/provider_profile.dart';
import '../../models/preset.dart';
import '../../notifiers/character_notifier.dart';
import '../../notifiers/provider_notifier.dart';
import '../../notifiers/settings_notifier.dart';
import '../../widgets/character_avatar.dart';
import '../../widgets/provider_logo.dart';
import '../character/character_editor_page.dart';
import '../character/identity_switch_page.dart';
import 'provider_list_page.dart';
import 'model_picker_page.dart';
import 'appearance_settings_page.dart';
import 'external_api_page.dart';
import '../preset/preset_editor_page.dart';
import '../comfyui/comfy_settings_page.dart';
import '../shortcut/shortcut_list_page.dart';
import 'data_transfer_page.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key, this.characterId, this.conversationId});
  final String? characterId;
  final String? conversationId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final providers =
        ref.watch(providersProvider).asData?.value.items ?? <ProviderEntry>[];
    String label(ModelRef? model, String empty) {
      if (model == null) return empty;
      final provider =
          providers
              .where((provider) => provider.id == model.providerId)
              .firstOrNull;
      return '${provider?.name ?? '服务商暂不可用'} / ${model.modelId}';
    }

    void open(Widget page) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: settings.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error:
            (_, __) => Center(
              child: TextButton(
                onPressed: () => ref.invalidate(settingsProvider),
                child: const Text('设置读取失败，重试'),
              ),
            ),
        data:
            (value) => ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const _ProfileHeader(),
                Center(
                  child: OutlinedButton.icon(
                    key: const ValueKey('switch-identity'),
                    onPressed: () => open(const IdentitySwitchPage()),
                    icon: const Icon(Icons.switch_account_outlined),
                    label: const Text('切换身份'),
                  ),
                ),
                const Divider(),
                ListTile(
                  key: const ValueKey('data-transfer'),
                  leading: const Icon(Icons.import_export),
                  title: const Text('导入/导出数据'),
                  subtitle: const Text('按分类备份、合并和恢复 ZIP 数据包'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(const DataTransferPage()),
                ),
                ListTile(
                  key: const ValueKey('appearance-settings'),
                  leading: const Icon(Icons.palette_outlined),
                  title: const Text('外观设置'),
                  subtitle: const Text('主题、颜色、消息样式和头像尺寸'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(AppearanceSettingsPage(settings: value)),
                ),
                ListTile(
                  key: const ValueKey('shortcut-settings'),
                  leading: const Icon(Icons.bolt_outlined),
                  title: const Text('快捷指令'),
                  subtitle: const Text('选中消息文字添加，输入 / 快速插入'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(const ShortcutListPage()),
                ),
                const Divider(),
                ListTile(
                  key: const ValueKey('api-settings'),
                  leading: const Icon(Icons.dns_outlined),
                  title: const Text('API 服务商'),
                  subtitle: const Text('配置密钥、管理模型与测试连接'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(const ProviderListPage()),
                ),
                ListTile(
                  key: const ValueKey('comfyui-settings'),
                  leading: const Icon(Icons.image_outlined),
                  title: const Text('ComfyUI'),
                  subtitle: const Text('服务地址与工作流预设'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(const ComfySettingsPage()),
                ),
                ListTile(
                  key: const ValueKey('external-api-settings'),
                  leading: const Icon(Icons.travel_explore_outlined),
                  title: const Text('联网服务'),
                  subtitle: const Text('DeepSeek 搜索与链接读取'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(const ExternalApiPage()),
                ),
                const Divider(),
                ListTile(
                  key: const ValueKey('default-model'),
                  leading: ProviderLogo(
                    providerId: value.defaultModel?.providerId,
                    size: 36,
                  ),
                  title: const Text('默认模型'),
                  subtitle: Text(label(value.defaultModel, '未选择')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap:
                      () => open(
                        const ModelPickerPage(purpose: ModelPurpose.chat),
                      ),
                ),
                ListTile(
                  key: const ValueKey('quick-model'),
                  leading: ProviderLogo(
                    providerId:
                        value.quickModel?.providerId ??
                        value.defaultModel?.providerId,
                    size: 36,
                  ),
                  title: const Text('快速模型'),
                  subtitle: Text(label(value.quickModel, '跟随默认模型')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap:
                      () => open(
                        const ModelPickerPage(purpose: ModelPurpose.quick),
                      ),
                ),
                const Divider(),
                for (final kind in PresetKind.values)
                  ListTile(
                    key: ValueKey('edit-preset-${kind.name}'),
                    leading: const Icon(Icons.tune_rounded),
                    title: Text(kind.label),
                    subtitle: const Text('编辑提示词条目、顺序与开关'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap:
                        () => open(
                          PresetEditorPage(
                            kind: kind,
                            characterId: characterId,
                            conversationId: conversationId,
                          ),
                        ),
                  ),
                const Divider(),
                ListTile(
                  key: const ValueKey('network-settings'),
                  leading: const Icon(Icons.timer_outlined),
                  title: const Text('网络设置'),
                  subtitle: Text(
                    '连接 ${value.network.connectTimeout.inSeconds} 秒 · 响应 ${value.network.receiveTimeout.inSeconds} 秒',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap:
                      () => showDialog<void>(
                        context: context,
                        barrierDismissible: false,
                        builder:
                            (_) =>
                                NetworkSettingsDialog(network: value.network),
                      ),
                ),
              ],
            ),
      ),
    );
  }
}

/// 设置页顶部的当前身份资料，点击进入头像、昵称与简介编辑。
class _ProfileHeader extends ConsumerWidget {
  const _ProfileHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(activeUserCharacterProvider);
    final character = user.asData?.value;
    final theme = Theme.of(context);
    return InkWell(
      key: const ValueKey('edit-user-profile'),
      borderRadius: BorderRadius.circular(16),
      onTap:
          character == null
              ? null
              : () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder:
                      (_) => CharacterEditorPage(
                        kind: CharacterKind.roleplay,
                        character: character,
                        userRole: true,
                      ),
                ),
              ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          children: [
            CharacterAvatar(character: character, radius: 44),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      character?.name ?? (user.isLoading ? '读取中…' : '用户资料不可用'),
                      style: theme.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.edit_outlined,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
            if (character != null && character.brief.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  character.brief,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class NetworkSettingsDialog extends ConsumerStatefulWidget {
  const NetworkSettingsDialog({super.key, required this.network});
  final ApiNetworkOptions network;
  @override
  ConsumerState<NetworkSettingsDialog> createState() =>
      _NetworkSettingsDialogState();
}

class _NetworkSettingsDialogState extends ConsumerState<NetworkSettingsDialog> {
  final _form = GlobalKey<FormState>();
  late final _controllers = [
    for (final duration in [
      widget.network.connectTimeout,
      widget.network.sendTimeout,
      widget.network.receiveTimeout,
      widget.network.idleTimeout,
    ])
      TextEditingController(text: '${duration.inSeconds}'),
  ];
  bool _saving = false;
  String? _error;
  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final notifier = ref.read(settingsProvider.notifier);
    final values =
        _controllers
            .map((controller) => Duration(seconds: int.parse(controller.text)))
            .toList();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await notifier.setNetwork(
        ApiNetworkOptions(
          connectTimeout: values[0],
          sendTimeout: values[1],
          receiveTimeout: values[2],
          idleTimeout: values[3],
        ),
      );
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) setState(() => _error = '保存失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: const Text('网络设置'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < _controllers.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: TextFormField(
                      key: ValueKey('network-$i'),
                      controller: _controllers[i],
                      enabled: !_saving,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: ['连接超时', '发送超时', '响应空闲超时', '连接池空闲时间'][i],
                        suffixText: '秒',
                      ),
                      validator:
                          (value) =>
                              (int.tryParse(value ?? '') ?? 0) <= 0
                                  ? '请输入大于零的整数'
                                  : null,
                    ),
                  ),
                const Text('适用于所有服务商。响应超时按等待数据的空闲时间计算，修改后对新请求生效。'),
                if (_error != null) Text(_error!),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('save-network'),
          onPressed: _saving ? null : _save,
          child: const Text('保存'),
        ),
      ],
    ),
  );
}
