import 'package:flutter/material.dart';

import '../models/character.dart';
import '../models/message.dart';
import '../models/message_history_graph.dart';
import 'character_avatar.dart';

/// 只绘制已计算好的轨道片段，不访问父引用或遍历消息树。
class HistoryGraphTile extends StatelessWidget {
  const HistoryGraphTile({
    super.key,
    required this.row,
    required this.graphWidth,
    required this.colorsByNode,
    required this.activeNodeIds,
    required this.senderName,
    required this.onTap,
    this.character,
    this.selected = false,
    this.current = false,
  });
  static const height = 76.0;
  static const laneSpacing = 40.0;
  static const laneInset = 24.0;
  final HistoryGraphRow row;
  final double graphWidth;
  final Map<String, Color> colorsByNode;
  final Set<String> activeNodeIds;
  final String senderName;
  final Character? character;
  final bool selected;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final message = row.message;
    final color = colorsByNode[message?.id] ?? colors.outline;
    final content =
        message?.content
            .trim()
            .characters
            .take(100)
            .toString()
            .replaceAll(RegExp(r'\s+'), ' ') ??
        '对话开始前';
    final summary = content.isEmpty ? '[图片消息]' : content;
    return Semantics(
      button: true,
      selected: selected,
      label:
          message == null
              ? '对话开始前'
              : '第 ${row.number} 条，$senderName${current ? '，当前位置' : ''}',
      child: Material(
        color:
            selected
                ? colors.secondaryContainer.withValues(alpha: .45)
                : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Row(
            children: [
              SizedBox(
                width: graphWidth,
                height: height,
                child: CustomPaint(
                  painter: _TrackPainter(
                    row,
                    colorsByNode,
                    activeNodeIds,
                    colors.outlineVariant,
                  ),
                  child: Stack(
                    children: [
                      Positioned(
                        left: laneInset + row.lane * laneSpacing - 18,
                        top: height / 2 - 18,
                        child: Tooltip(
                          message: senderName,
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: RadialGradient(
                                center: const Alignment(-.4, -.5),
                                colors: [
                                  Color.lerp(color, Colors.white, .6)!,
                                  color,
                                ],
                              ),
                              border: Border.all(
                                color: selected ? colors.onSurface : color,
                                width: selected ? 2.5 : 1.5,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: color.withValues(alpha: .22),
                                  blurRadius: 5,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            alignment: Alignment.center,
                            child:
                                message == null
                                    ? Icon(
                                      Icons.first_page_rounded,
                                      size: 20,
                                      color: colors.surface,
                                    )
                                    : message.sender is CharacterSender &&
                                        character != null
                                    ? CharacterAvatar(
                                      character: character,
                                      radius: 12,
                                    )
                                    : Icon(
                                      message.sender is UserSender
                                          ? Icons.person_rounded
                                          : Icons.smart_toy_outlined,
                                      size: 22,
                                      color: Colors.white,
                                    ),
                          ),
                        ),
                      ),
                      if (current)
                        Positioned(
                          left: laneInset + row.lane * laneSpacing + 8,
                          top: height / 2 + 7,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.surface,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.my_location_rounded,
                              size: 16,
                              color: color,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 20),
                  child: Row(
                    children: [
                      Text(
                        '#${row.number}',
                        style: Theme.of(
                          context,
                        ).textTheme.labelLarge?.copyWith(color: color),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TrackPainter extends CustomPainter {
  _TrackPainter(this.row, this.colors, this.activeIds, this.fallback);
  final HistoryGraphRow row;
  final Map<String, Color> colors;
  final Set<String> activeIds;
  final Color fallback;

  @override
  void paint(Canvas canvas, Size size) {
    for (final line in row.lines) {
      final start = Offset(
        HistoryGraphTile.laneInset +
            line.fromLane * HistoryGraphTile.laneSpacing,
        size.height * line.fromY,
      );
      final end = Offset(
        HistoryGraphTile.laneInset + line.toLane * HistoryGraphTile.laneSpacing,
        size.height * line.toY,
      );
      final color = colors[line.targetId] ?? fallback;
      final active = activeIds.contains(line.targetId);
      final paint =
          Paint()
            ..color = color.withValues(alpha: active ? .8 : .3)
            ..strokeWidth = active ? 2.5 : 1.5
            ..style = PaintingStyle.stroke;
      final middle = (start.dy + end.dy) / 2;
      canvas.drawPath(
        Path()
          ..moveTo(start.dx, start.dy)
          ..cubicTo(start.dx, middle, end.dx, middle, end.dx, end.dy),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TrackPainter oldDelegate) =>
      row != oldDelegate.row ||
      colors != oldDelegate.colors ||
      activeIds != oldDelegate.activeIds ||
      fallback != oldDelegate.fallback;
}
