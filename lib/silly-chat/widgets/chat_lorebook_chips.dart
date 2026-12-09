import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/lorebook_evaluation.dart';
import '../notifiers/lorebook_notifier.dart';

/// 全局/角色来源合并为只读摘要，聊天独立激活的世界书可逐一停用。
class ChatLorebookChips extends ConsumerWidget {
  const ChatLorebookChips({
    super.key,
    required this.sources,
    this.onDeactivate,
  });

  final Map<String, Set<LorebookActivationSource>> sources;
  final ValueChanged<String>? onDeactivate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (sources.isEmpty) return const SizedBox.shrink();
    final snapshot = ref.watch(lorebooksProvider);
    final books = {
      for (final book in snapshot.asData?.value.items ?? []) book.id: book,
    };
    final damaged = {
      for (final issue in snapshot.asData?.value.issues ?? []) issue.id,
    };
    String name(String id) => books[id]?.name ?? '世界书：$id';
    String description(String id) => [
      name(id),
      if (damaged.contains(id))
        '无法读取，原文件已保留'
      else if (books[id] == null && !snapshot.isLoading && !snapshot.hasError)
        '已删除或不存在',
      sources[id]!
          .map(
            (source) => switch (source) {
              LorebookActivationSource.global => '全局',
              LorebookActivationSource.character => '角色',
              LorebookActivationSource.conversation => '聊天',
            },
          )
          .join(' · '),
    ].join(' · ');
    final inherited = [
      for (final entry in sources.entries)
        if (entry.value.contains(LorebookActivationSource.global) ||
            entry.value.contains(LorebookActivationSource.character))
          entry.key,
    ];
    final local = sources.keys.where((id) => !inherited.contains(id));
    Widget label(String text) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 160),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall,
      ),
    );
    return SingleChildScrollView(
      key: const ValueKey('chat-lorebook-chips'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          if (inherited.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Tooltip(
                message: inherited.map(description).join('\n'),
                child: Chip(
                  shape: const StadiumBorder(),
                  key: const ValueKey('inherited-lorebook-chip'),
                  avatar: const Icon(Icons.auto_stories_outlined, size: 16),
                  label: label(
                    inherited.length == 1
                        ? name(inherited.single)
                        : '+${inherited.length}',
                  ),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: EdgeInsets.zero,
                  labelPadding: const EdgeInsets.only(right: 6),
                ),
              ),
            ),
          for (final id in local)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Tooltip(
                message: description(id),
                child: InputChip(
                  shape: const StadiumBorder(),
                  key: ValueKey('active-lorebook-$id'),
                  avatar: const Icon(Icons.auto_stories_outlined, size: 16),
                  label: label(name(id)),
                  deleteIcon: const Icon(Icons.close_rounded, size: 14),
                  deleteButtonTooltipMessage: '停用世界书',
                  onDeleted:
                      onDeactivate == null ? null : () => onDeactivate!(id),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: EdgeInsets.zero,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
