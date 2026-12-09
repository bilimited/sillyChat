import 'package:flutter/foundation.dart' show mapEquals;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/app_settings.dart';
import '../../models/appearance_settings.dart';
import '../../models/message.dart';
import '../../notifiers/settings_notifier.dart';
import '../../widgets/app_theme.dart';
import '../../widgets/message_bubble.dart';
import '../../widgets/message_presentation.dart';

class AppearanceSettingsPage extends ConsumerStatefulWidget {
  const AppearanceSettingsPage({super.key, required this.settings});
  final AppSettings settings;

  @override
  ConsumerState<AppearanceSettingsPage> createState() =>
      _AppearanceSettingsPageState();
}

class _AppearanceSettingsPageState
    extends ConsumerState<AppearanceSettingsPage> {
  late AppThemeMode _mode = widget.settings.themeMode;
  late AppearanceSettings _appearance = widget.settings.appearance;
  late AppThemeMode _savedMode = _mode;
  late AppearanceSettings _savedAppearance = _appearance;
  bool _saving = false;
  bool _discard = false;
  String? _error;

  bool get _dirty =>
      _mode != _savedMode ||
      !mapEquals(_appearance.toJson(), _savedAppearance.toJson());

  void _change(AppearanceSettings appearance) => setState(() {
    _appearance = appearance;
    _error = null;
  });

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(settingsProvider.notifier)
          .setAppearance(_mode, _appearance);
      if (!mounted) return;
      setState(() {
        _savedMode = _mode;
        _savedAppearance = _appearance;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('外观已保存')));
    } catch (_) {
      if (mounted) setState(() => _error = '保存失败，请重试；当前调整已保留');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _back(bool didPop) async {
    if (didPop || _saving || !_dirty) return;
    final discard = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('放弃未保存的外观修改？'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('继续编辑'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('放弃修改'),
              ),
            ],
          ),
    );
    if (discard == true && mounted) {
      setState(() => _discard = true);
      Navigator.of(context).pop();
    }
  }

  Future<void> _customColor() async {
    var input =
        _appearance.seedColor.toRadixString(16).substring(2).toUpperCase();
    final form = GlobalKey<FormState>();
    final color = await showDialog<int>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('自定义主题色'),
            content: Form(
              key: form,
              child: TextFormField(
                key: const ValueKey('custom-theme-color'),
                initialValue: input,
                onChanged: (value) => input = value,
                autofocus: true,
                maxLength: 6,
                decoration: const InputDecoration(
                  labelText: '十六进制颜色',
                  prefixText: '#',
                  hintText: '587B9B',
                ),
                validator:
                    (value) =>
                        RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(value ?? '')
                            ? null
                            : '请输入 6 位十六进制颜色',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () {
                  if (form.currentState!.validate())
                    Navigator.pop(
                      context,
                      0xFF000000 | int.parse(input, radix: 16),
                    );
                },
                child: const Text('确定'),
              ),
            ],
          ),
    );
    if (color != null && mounted)
      _change(_appearance.copyWith(seedColor: color));
  }

  Widget _slider({
    required String id,
    required String title,
    required String label,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('$title · $label', style: Theme.of(context).textTheme.titleSmall),
      Slider(
        key: ValueKey(id),
        value: value,
        min: min,
        max: max,
        divisions: divisions,
        label: label,
        semanticFormatterCallback: (_) => '$title $label',
        onChanged: _saving ? null : onChanged,
      ),
    ],
  );

  Widget _preview() {
    final brightness = switch (_mode) {
      AppThemeMode.system => MediaQuery.platformBrightnessOf(context),
      AppThemeMode.light => Brightness.light,
      AppThemeMode.dark => Brightness.dark,
    };
    return Theme(
      data: buildAppTheme(brightness, _appearance),
      child: Builder(
        builder:
            (context) => Card(
              key: const ValueKey('appearance-preview'),
              color: Theme.of(context).colorScheme.surface,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('外观预览', style: Theme.of(context).textTheme.titleSmall),
                    for (final outgoing in [false, true])
                      MessageBubble(
                        message: Message(
                          id: outgoing ? 'preview-user' : 'preview-character',
                          sender:
                              outgoing
                                  ? const UserSender()
                                  : const CharacterSender('preview'),
                          createdAt: DateTime.utc(2026),
                          content:
                              outgoing
                                  ? '你好，今天也请多关照。'
                                  : '**你好！** 这是消息正文。\n可以预览字号、行距和头像尺寸。',
                        ),
                        presentation: MessagePresentation(
                          name: outgoing ? '我' : '角色',
                          side:
                              outgoing
                                  ? MessageSide.outgoing
                                  : MessageSide.incoming,
                          bodyStyle: MessageBodyStyle.bubble,
                        ),
                        onSelect: () {},
                      ),
                  ],
                ),
              ),
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving && (!_dirty || _discard),
    onPopInvokedWithResult: (didPop, _) => _back(didPop),
    child: Scaffold(
      appBar: AppBar(
        title: const Text('外观设置'),
        actions: [
          TextButton(
            key: const ValueKey('save-appearance'),
            onPressed: _saving || !_dirty ? null : _save,
            child: Text(_saving ? '保存中…' : '保存'),
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _preview(),
              const SizedBox(height: 16),
              const Text('主题模式'),
              const SizedBox(height: 8),
              SegmentedButton<AppThemeMode>(
                segments: const [
                  ButtonSegment(
                    value: AppThemeMode.system,
                    label: Text('跟随系统'),
                  ),
                  ButtonSegment(value: AppThemeMode.light, label: Text('浅色')),
                  ButtonSegment(value: AppThemeMode.dark, label: Text('深色')),
                ],
                selected: {_mode},
                onSelectionChanged:
                    _saving
                        ? null
                        : (selection) =>
                            setState(() => _mode = selection.single),
              ),
              const SizedBox(height: 20),
              const Text('主题色'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (color, name) in const [
                    (0xFF587B9B, '雾蓝'),
                    (0xFF6750A4, '紫罗兰'),
                    (0xFF3D8063, '青绿'),
                    (0xFFAD5369, '玫瑰'),
                    (0xFF9A6B30, '琥珀'),
                    (0xFF607D8B, '灰蓝'),
                  ])
                    ChoiceChip(
                      label: Text(name),
                      avatar: CircleAvatar(
                        backgroundColor: Color(color),
                        radius: 8,
                      ),
                      selected: _appearance.seedColor == color,
                      onSelected:
                          _saving
                              ? null
                              : (_) => _change(
                                _appearance.copyWith(seedColor: color),
                              ),
                    ),
                  ActionChip(
                    label: const Text('自定义颜色'),
                    onPressed: _saving ? null : _customColor,
                  ),
                ],
              ),
              const SizedBox(height: 20),
              _slider(
                id: 'message-font-size',
                title: '消息字号',
                label: _appearance.messageFontSize.toStringAsFixed(0),
                value: _appearance.messageFontSize,
                min: 12,
                max: 28,
                divisions: 16,
                onChanged:
                    (v) => _change(_appearance.copyWith(messageFontSize: v)),
              ),
              _slider(
                id: 'message-line-height',
                title: '消息行距',
                label: '${_appearance.messageLineHeight.toStringAsFixed(1)} 倍',
                value: _appearance.messageLineHeight,
                min: 1,
                max: 2.2,
                divisions: 12,
                onChanged:
                    (v) => _change(_appearance.copyWith(messageLineHeight: v)),
              ),
              _slider(
                id: 'bubble-radius',
                title: '气泡圆角',
                label: _appearance.bubbleRadius.toStringAsFixed(0),
                value: _appearance.bubbleRadius,
                min: 0,
                max: 32,
                divisions: 32,
                onChanged:
                    (v) => _change(_appearance.copyWith(bubbleRadius: v)),
              ),
              _slider(
                id: 'chat-avatar-size',
                title: '聊天头像尺寸',
                label: _appearance.avatarSize.toStringAsFixed(0),
                value: _appearance.avatarSize,
                min: 24,
                max: 64,
                divisions: 20,
                onChanged: (v) => _change(_appearance.copyWith(avatarSize: v)),
              ),
              const Text('字号和行距用于消息正文；头像尺寸仅用于聊天消息，不影响列表和编辑页。修改先在上方预览，保存后应用。'),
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
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const ValueKey('reset-appearance'),
                onPressed:
                    _saving
                        ? null
                        : () => setState(() {
                          _mode = AppThemeMode.system;
                          _appearance = const AppearanceSettings();
                          _error = null;
                        }),
                icon: const Icon(Icons.restore),
                label: const Text('恢复默认'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
