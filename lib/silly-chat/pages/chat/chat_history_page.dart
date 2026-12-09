import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/character.dart';
import '../../models/message.dart';
import '../../models/message_history_graph.dart';
import '../../notifiers/character_notifier.dart';
import '../../notifiers/chat_notifier.dart';
import '../../notifiers/chat_reply_state.dart';
import '../../widgets/history_graph_tile.dart';
import '../../widgets/image_attachments.dart';
import '../../widgets/message_presentation.dart';

class ChatHistoryPage extends ConsumerStatefulWidget {
  const ChatHistoryPage({super.key, required this.conversationId});
  final String conversationId;

  @override
  ConsumerState<ChatHistoryPage> createState() => _ChatHistoryPageState();
}

class _ChatHistoryPageState extends ConsumerState<ChatHistoryPage> {
  final _vertical = ScrollController();
  final _horizontal = ScrollController();
  String? _selectedId;
  bool _initialized = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  Future<void> _moveTo() async {
    final notifier = ref.read(chatProvider(widget.conversationId).notifier);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await notifier.moveTo(_selectedId);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = '回溯失败，仍保留原位置，请重试';
        });
    }
  }

  void _locate(MessageHistoryGraph graph, String? id) {
    setState(() => _selectedId = id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_vertical.hasClients) return;
      final index = graph.rows.indexWhere((row) => row.message?.id == id);
      if (index < 0) return;
      _vertical.jumpTo(
        (index * HistoryGraphTile.height -
                _vertical.position.viewportDimension / 2 +
                HistoryGraphTile.height / 2)
            .clamp(0.0, _vertical.position.maxScrollExtent),
      );
      if (_horizontal.hasClients) {
        _horizontal.jumpTo(
          (graph.rows[index].lane * HistoryGraphTile.laneSpacing - 40).clamp(
            0.0,
            _horizontal.position.maxScrollExtent,
          ),
        );
      }
    });
  }

  // 使用稳定身份而非消息序号确定颜色，回溯和切换分支不改变发送者颜色。
  Color _senderColor(MessageSender sender, Brightness brightness) {
    final id = switch (sender) {
      UserSender(:final userId) => userId,
      CharacterSender(:final characterId) => characterId,
    };
    var hash = 0;
    for (final unit in id.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    final hue = sender is UserSender ? 150.0 + hash % 35 : 215.0 + hash % 110;
    return HSLColor.fromAHSL(
      1,
      hue,
      .6,
      brightness == Brightness.dark ? .67 : .4,
    ).toColor();
  }

  Widget _graph(
    MessageHistoryGraph graph,
    Map<String, Character> characters,
    Map<String, Color> colorsByNode,
    Set<String> activeIds,
    String? cursor,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      final graphWidth =
          graph.laneCount * HistoryGraphTile.laneSpacing +
          HistoryGraphTile.laneInset;
      final width = math.max(constraints.maxWidth, graphWidth + 240);
      return Scrollbar(
        controller: _horizontal,
        thumbVisibility: width > constraints.maxWidth,
        notificationPredicate:
            (notification) => notification.metrics.axis == Axis.horizontal,
        child: SingleChildScrollView(
          controller: _horizontal,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            height: constraints.maxHeight,
            child: Scrollbar(
              controller: _vertical,
              child: ListView.builder(
                key: const ValueKey('history-graph'),
                controller: _vertical,
                itemExtent: HistoryGraphTile.height,
                itemCount: graph.rows.length,
                itemBuilder: (context, index) {
                  final row = graph.rows[index];
                  final message = row.message;
                  final sender = message?.sender;
                  final character = switch (sender) {
                    CharacterSender(:final characterId) =>
                      characters[characterId],
                    UserSender(:final userId) => characters[userId],
                    null => null,
                  };
                  final presentation =
                      sender == null
                          ? null
                          : MessagePresentation.resolve(
                            sender: sender,
                            character: character,
                          );
                  return HistoryGraphTile(
                    key: ValueKey(
                      message == null
                          ? 'history-start'
                          : 'history-node-${message.id}',
                    ),
                    row: row,
                    graphWidth: graphWidth,
                    colorsByNode: colorsByNode,
                    activeNodeIds: activeIds,
                    senderName: presentation?.name ?? '对话开始前',
                    character: presentation?.character,
                    selected: message?.id == _selectedId,
                    current: message?.id == cursor,
                    onTap: () {
                      if (!_saving)
                        setState(() {
                          _selectedId = message?.id;
                          _error = null;
                        });
                    },
                  );
                },
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _preview(HistoryGraphRow row, String name, String? cursor, bool busy) {
    final message = row.message;
    final colors = Theme.of(context).colorScheme;
    return Material(
      key: const ValueKey('history-preview'),
      color: colors.surfaceContainerLow,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: math.min(300, MediaQuery.sizeOf(context).height * .4),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        message == null
                            ? name
                            : '#${row.number} · $name${message.state == MessageState.incomplete ? ' · 未完成' : ''}${_selectedId == cursor ? ' · 当前位置' : ''}',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        message == null
                            ? '从空白上下文开始新的分支。'
                            : message.content.isEmpty
                            ? '[图片消息]'
                            : message.content,
                        key: const ValueKey('history-preview-content'),
                        maxLines: 5,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (message != null &&
                          message.attachmentIds.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        ImageAttachments(ids: message.attachmentIds),
                      ],
                      if (_error != null)
                        Text(_error!, style: TextStyle(color: colors.error)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  key: const ValueKey('history-rewind'),
                  onPressed: busy || _selectedId == cursor ? null : _moveTo,
                  icon: const Icon(Icons.restore_rounded),
                  label: Text(_saving ? '正在回溯…' : '回溯到此处'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.conversationId;
    final snapshot = ref.watch(chatProvider(id));
    final conversation = snapshot.asData?.value;
    final graph = ref.watch(chatHistoryGraphProvider(id));
    final busy = _saving || ref.watch(chatReplyProvider(id)).running;
    final characters = {
      for (final character
          in ref.watch(charactersProvider).asData?.value.items ?? <Character>[])
        character.id: character,
    };
    final cursor = conversation?.history.cursorNodeId;
    if (graph != null && !_initialized) {
      _initialized = true;
      _selectedId = cursor;
      // 首次打开直接定位当前会话位置。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _locate(graph, cursor);
      });
    }
    final colorsByNode = {
      for (final row in graph?.rows ?? <HistoryGraphRow>[])
        if (row.message != null)
          row.message!.id: _senderColor(
            row.message!.sender,
            Theme.of(context).brightness,
          ),
    };
    final activeIds = {
      for (final message in conversation?.messages ?? <Message>[]) message.id,
    };
    HistoryGraphRow? selected;
    for (final row in graph?.rows ?? <HistoryGraphRow>[]) {
      if (row.message?.id == _selectedId) {
        selected = row;
        break;
      }
    }
    final selectedMessage = selected?.message;
    final sender = selectedMessage?.sender;
    final character = switch (sender) {
      CharacterSender(:final characterId) => characters[characterId],
      UserSender(:final userId) => characters[userId],
      null => null,
    };
    final name =
        sender == null
            ? '对话开始前'
            : MessagePresentation.resolve(
              sender: sender,
              character: character,
            ).name;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('聊天历史'),
          actions: [
            IconButton(
              tooltip: '定位当前位置',
              onPressed:
                  graph == null || _saving
                      ? null
                      : () => _locate(graph, cursor),
              icon: const Icon(Icons.my_location_rounded),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child:
              graph == null
                  ? Center(
                    child:
                        snapshot.isLoading
                            ? const CircularProgressIndicator()
                            : const Text('聊天历史无法读取'),
                  )
                  : Column(
                    children: [
                      const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Text('点击节点预览消息，回溯后继续发送会形成新分支。'),
                      ),
                      Expanded(
                        child: _graph(
                          graph,
                          characters,
                          colorsByNode,
                          activeIds,
                          cursor,
                        ),
                      ),
                      if (selected != null)
                        _preview(selected, name, cursor, busy),
                    ],
                  ),
        ),
      ),
    );
  }
}
