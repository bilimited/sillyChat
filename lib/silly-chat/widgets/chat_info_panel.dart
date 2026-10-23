import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/lorebook_evaluation.dart';
import '../notifiers/lorebook_notifier.dart';

/// 当前聊天引用的信息面板；激活来源从聊天、角色和设置派生。
class ChatInfoPanel extends ConsumerWidget {
  const ChatInfoPanel({
    super.key,
    required this.sources,
    this.onDeactivate,
    this.sourcesUnavailable = false,
  });

  final Map<String, Set<LorebookActivationSource>> sources;
  final ValueChanged<String>? onDeactivate;
  final bool sourcesUnavailable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(lorebooksProvider);
    final collection = state.asData?.value;
    final books = {for (final book in collection?.items ?? []) book.id: book};
    final damaged = {for (final issue in collection?.issues ?? []) issue.id};
    final size = MediaQuery.sizeOf(context);
    final height = size.height - MediaQuery.viewInsetsOf(context).bottom;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: Container(
          key: const ValueKey('chat-info-panel'),
          constraints: BoxConstraints(
            maxHeight: math.min(260, math.max(64, height * .3)),
          ),
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('激活的世界书', style: Theme.of(context).textTheme.titleSmall),
                if (sourcesUnavailable) const Text('部分激活来源暂不可用，无法修改世界书。'),
                if (state.isLoading) const LinearProgressIndicator(),
                if (state.hasError)
                  Row(
                    children: [
                      const Expanded(child: Text('世界书加载失败')),
                      TextButton(
                        onPressed: () => ref.invalidate(lorebooksProvider),
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                if (sources.isEmpty && !sourcesUnavailable)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('尚未激活世界书，可在空输入框中输入 # 选择。'),
                  ),
                for (final entry in sources.entries)
                  ListTile(
                    key: ValueKey('active-lorebook-${entry.key}'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.auto_stories_outlined),
                    title: Text(
                      books[entry.key]?.name ?? '世界书：${entry.key}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        entry.value
                            .map(
                              (source) => switch (source) {
                                LorebookActivationSource.global => '全局',
                                LorebookActivationSource.character => '角色',
                                LorebookActivationSource.conversation => '聊天',
                              },
                            )
                            .join(' · '),
                        if (damaged.contains(entry.key))
                          '无法读取，原文件已保留'
                        else if (books[entry.key] == null &&
                            !state.isLoading &&
                            !state.hasError)
                          '已删除或不存在',
                      ].join(' · '),
                    ),
                    trailing:
                        entry.value.length == 1 &&
                                entry.value.contains(
                                  LorebookActivationSource.conversation,
                                ) &&
                                !sourcesUnavailable
                            ? IconButton(
                              key: ValueKey('deactivate-lorebook-${entry.key}'),
                              tooltip: '停用世界书',
                              onPressed:
                                  onDeactivate == null
                                      ? null
                                      : () => onDeactivate!(entry.key),
                              icon: const Icon(Icons.close_rounded),
                            )
                            : null,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ChatInfoToggle extends StatelessWidget {
  const ChatInfoToggle({
    super.key,
    required this.expanded,
    required this.onPressed,
  });

  final bool expanded;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 800),
      child: Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          key: const ValueKey('toggle-chat-info'),
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 32),
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: onPressed,
          icon: const Icon(Icons.info_outline_rounded, size: 18),
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('聊天信息'),
              Icon(expanded ? Icons.expand_less : Icons.expand_more),
            ],
          ),
        ),
      ),
    ),
  );
}
