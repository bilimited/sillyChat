import 'package:material_ui/material_ui.dart';

/// 过长的用户消息默认只露 [maxLines] 行，底部渐隐，下面挂一个展开入口。
///
/// Markdown 没有按行截断的能力，这里用同一套正文样式做一次纯文本排版：
/// 估算超过 [maxLines] 行才限高裁切。渲染后的块间距会让实际可见行略少，
/// 正好落在「5 行左右」的预期里；短消息完全不接管，原样返回 [child]。
class MessageCollapse extends StatefulWidget {
  const MessageCollapse({
    super.key,
    required this.text,
    required this.style,
    required this.child,
    this.maxLines = 5,
  });

  /// 用于估算行数的原文（Markdown 源）。
  final String text;

  /// 正文实际使用的样式，只取字号与行高做估算和按钮着色。
  final TextStyle style;

  final Widget child;
  final int maxLines;

  @override
  State<MessageCollapse> createState() => _MessageCollapseState();
}

class _MessageCollapseState extends State<MessageCollapse> {
  bool _expanded = false;

  @override
  void didUpdateWidget(MessageCollapse oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 消息被编辑后正文换了，收起状态不该跟到新内容上。
    if (oldWidget.text != widget.text) _expanded = false;
  }

  double get _lineHeight =>
      (widget.style.fontSize ?? 16) * (widget.style.height ?? 1.2);

  bool _overflows(double width, TextDirection direction) {
    if (widget.text.trim().isEmpty || !width.isFinite) return false;
    final painter = TextPainter(
      // 末尾换行会被排成空行，先去掉，免得刚好 5 行也被折叠。
      text: TextSpan(text: widget.text.trimRight(), style: widget.style),
      textDirection: direction,
    )..layout(maxWidth: width);
    return painter.computeLineMetrics().length > widget.maxLines;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final direction = Directionality.of(context);
        if (!_overflows(constraints.maxWidth, direction)) return widget.child;
        final theme = Theme.of(context);
        final ink = widget.style.color ?? theme.colorScheme.onSurface;
        // 沿用主题的小字切口，字体族跟正文保持一致。
        final label = (theme.textTheme.labelMedium ??
                const TextStyle(fontSize: 12))
            .copyWith(
              fontSize: 12,
              height: 1.2,
              fontWeight: FontWeight.w500,
              color: ink,
            );
        final collapsedHeight = _lineHeight * widget.maxLines;
        final body = ClipRect(
          // 展开后父列高度无界，直接把完整正文交给它；收起时限高裁切。
          child:
              _expanded
                  ? widget.child
                  : ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: collapsedHeight),
                    child: ShaderMask(
                      // 从可见区域底部渐隐到透明，任意聊天背景上都成立。
                      blendMode: BlendMode.dstIn,
                      shaderCallback:
                          (rect) => const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: [0, .78, 1],
                            colors: [
                              Colors.white,
                              Colors.white,
                              Colors.transparent,
                            ],
                          ).createShader(rect),
                      // 交给 unbounded 让正文按完整高度排版，再裁到可见高度，
                      // 避免 Column 在受限高度里报溢出。
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minHeight: 0,
                        maxHeight: double.infinity,
                        child: widget.child,
                      ),
                    ),
                  ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeInOut,
              alignment: Alignment.topCenter,
              child: body,
            ),
            _toggle(ink, label),
          ],
        );
      },
    );
  }

  Widget _toggle(Color ink, TextStyle label) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton(
      onPressed: () => setState(() => _expanded = !_expanded),
      style: TextButton.styleFrom(
        foregroundColor: ink,
        minimumSize: const Size(0, 26),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        textStyle: label,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_expanded ? '收起' : '展开'),
          const SizedBox(width: 2),
          AnimatedRotation(
            turns: _expanded ? .5 : 0,
            duration: const Duration(milliseconds: 200),
            child: const Icon(Icons.expand_more, size: 16),
          ),
        ],
      ),
    ),
  );
}
