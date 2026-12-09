import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_settings.dart';
import '../models/provider_profile.dart';
import '../notifiers/provider_notifier.dart';
import 'chat_model_sheet.dart';
import 'provider_logo.dart';

/// 输入框下方的模型入口；仅展示当前生效的选择，写入由页面转交会话 notifier。
class ChatModelButton extends ConsumerWidget {
  const ChatModelButton({
    super.key,
    required this.selection,
    required this.isBound,
    required this.onChanged,
    this.enabled = true,
  });

  /// 已解析出的生效选择（绑定优先，否则默认模型）。
  final ModelSelection? selection;

  /// 会话是否显式绑定；未绑定时浮窗应停在“使用默认模型”。
  final bool isBound;
  final bool enabled;
  final Future<void> Function(ModelSelection?) onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final entries =
        ref.watch(providersProvider).asData?.value.items ??
        const <ProviderEntry>[];
    final target = selection?.model;
    final entry =
        target == null
            ? null
            : entries.where((item) => item.id == target.providerId).firstOrNull;
    final descriptor =
        entry == null
            ? null
            : entry.models
                .where((model) => model.id == target!.modelId)
                .firstOrNull;
    final unavailable = target != null && (entry == null || !entry.hasKey);
    final name = descriptor?.name ?? target?.modelId ?? '选择模型';
    final effort = selection?.reasoningEffort;
    final notes = <String>[
      if (unavailable) '不可用',
      if (effort != null) reasoningEffortLabel(effort),
      if (!isBound && target != null) '默认',
    ];
    final muted = colors.onSurfaceVariant;

    return Tooltip(
      message: '选择模型与思考强度',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('chat-model-button'),
          borderRadius: BorderRadius.circular(8),
          onTap:
              enabled
                  ? () => openChatModelSheet(
                    context,
                    selection: isBound ? selection : null,
                    onSelect: onChanged,
                  )
                  : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (target != null) ...[
                  ProviderLogo(providerId: target.providerId, size: 16),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: enabled ? muted : muted.withValues(alpha: 0.5),
                    ),
                  ),
                ),
                if (notes.isNotEmpty) ...[
                  const SizedBox(width: 4),
                  Text(
                    notes.join(' · '),
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 12,
                      color: unavailable ? colors.error : muted,
                    ),
                  ),
                ],
                const SizedBox(width: 2),
                Icon(Icons.expand_more, size: 16, color: muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
