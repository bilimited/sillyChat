import 'package:material_ui/material_ui.dart';

/// 角色聊天在正文尚未到达时的气泡内容：说明当前阶段，正文出现后由消息正文接管，
/// 这里自然消失。
///
/// 角色聊天的思考过程默认不展示，这里只用文字本身提示进展，
/// 不改变「完成后不保留思考内容」的展示规则。
class MessageThinking extends StatefulWidget {
  const MessageThinking({super.key, this.thinking = false});

  /// 是否已经收到思考内容；否则仍在等待首个输出。
  final bool thinking;

  @override
  State<MessageThinking> createState() => _MessageThinkingState();
}

class _MessageThinkingState extends State<MessageThinking>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..repeat();

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return AnimatedBuilder(
      animation: _sweep,
      builder:
          (context, _) => ShaderMask(
            // 用着色器替换文字颜色，字形的抗锯齿由 srcIn 保留。
            blendMode: BlendMode.srcIn,
            shaderCallback:
                (bounds) => LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    colors.onSurfaceVariant,
                    colors.primary,
                    colors.onSurfaceVariant,
                  ],
                  stops: const [.35, .5, .65],
                  // 亮带随时间从左扫到右，两端停在底色上，文字始终可读。
                  transform: _SlideGradient(_sweep.value * 2 - 1),
                ).createShader(bounds),
            child: Text(
              widget.thinking ? '正在思考…' : '正在等待回复…',
              style: (theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(
                // 具体颜色由着色器决定，这里只需不透明。
                color: colors.onSurface,
              ),
            ),
          ),
    );
  }
}

class _SlideGradient extends GradientTransform {
  const _SlideGradient(this.slide);

  /// -1 亮带在最左，1 在最右；0 居中。
  final double slide;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * slide, 0, 0);
}
