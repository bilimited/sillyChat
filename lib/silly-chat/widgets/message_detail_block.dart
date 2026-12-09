import 'package:material_ui/material_ui.dart';

/// 思考与工具调用共用紧凑的折叠外观，展开状态只保留在界面中。
class MessageDetailBlock extends StatefulWidget {
  const MessageDetailBlock({
    super.key,
    required this.icon,
    required this.title,
    required this.summary,
    required this.accent,
    required this.child,
    this.summaryColor,
    this.footer,
    this.expandable = true,
  });

  final IconData icon;
  final String title;
  final String summary;
  final Color accent;
  final Color? summaryColor;
  final Widget child;
  final Widget? footer;
  final bool expandable;

  @override
  State<MessageDetailBlock> createState() => _MessageDetailBlockState();
}

class _MessageDetailBlockState extends State<MessageDetailBlock> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = widget.summary.replaceAll(RegExp(r'\s+'), ' ').trim();
    final runes = text.runes;
    final summary =
        '${String.fromCharCodes(runes.take(60))}${runes.length > 60 ? '…' : ''}';
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          widget.accent.withValues(alpha: .05),
          colors.surfaceContainerLow,
        ),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: widget.accent.withValues(alpha: .2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap:
                widget.expandable
                    ? () => setState(() => _expanded = !_expanded)
                    : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  Icon(widget.icon, size: 13, color: widget.accent),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: widget.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: widget.summaryColor ?? colors.outline,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  if (widget.expandable)
                    AnimatedRotation(
                      turns: _expanded ? .5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: Icon(
                        Icons.chevron_right,
                        size: 14,
                        color: colors.outline,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (widget.footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 12),
              child: widget.footer,
            ),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
            alignment: Alignment.topCenter,
            child:
                _expanded && widget.expandable
                    ? Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                      child: widget.child,
                    )
                    : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
