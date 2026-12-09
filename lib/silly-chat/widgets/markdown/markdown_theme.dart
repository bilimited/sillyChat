import 'package:material_ui/material_ui.dart';

import 'markdown_code_block_style.dart';
import 'markdown_style.dart';
import 'syntax_colors.dart';

/// Markdown 代码用的等宽字体，资源在 `assets/fonts/jetbrains_mono/` 下。
const String _monoFamily = 'JetBrains Mono';

/// 关掉连字（`calt`），让 `->`、`=>`、`//` 按源码原样显示：
/// 聊天里的代码常被整段复制，字形不该改写内容。
const List<FontFeature> _monoFeatures = [FontFeature.disable('calt')];

/// 正文、代码块和表格读取的颜色，全部来自应用的 `ColorScheme`。
///
/// 名称沿用渲染器内部的分层：`onSurface` 是正文墨色，`onSurfaceVariant`
/// 退一档（引用、表格头），`onSurfaceMuted` 再退一档（代码块标题栏）。
@immutable
class MarkdownColors {
  const MarkdownColors({
    required this.onSurface,
    required this.onSurfaceVariant,
    required this.onSurfaceMuted,
    required this.primary,
    required this.secondary,
    required this.surfaceContainer,
    required this.surfaceContainerLowest,
    required this.surfaceContainerHigh,
    required this.outline,
    required this.outlineVariant,
  });

  final Color onSurface;
  final Color onSurfaceVariant;
  final Color onSurfaceMuted;
  final Color primary;
  final Color secondary;
  final Color surfaceContainer;
  final Color surfaceContainerLowest;
  final Color surfaceContainerHigh;
  final Color outline;
  final Color outlineVariant;
}

/// 正文与各级标题的字阶，取自应用 `TextTheme`；渲染器按语义角色取用。
///
/// `*Emphasised` 是标题用的加粗切口，`*Dark` 是“更重的墨”而非暗色主题。
@immutable
class MarkdownTypography {
  const MarkdownTypography({
    required this.bodyLarge,
    required this.bodyMedium,
    required this.titleLargeEmphasised,
    required this.titleMediumEmphasised,
    required this.titleSmallEmphasised,
    required this.bodyLargeDark,
    required this.bodyMediumDark,
    required this.code,
    required this.codeInline,
    required this.labelMedium,
  });

  /// 正文基准，`Markdown.style` 会并到它上面。
  final TextStyle bodyLarge;
  final TextStyle bodyMedium;

  /// `# ` 的字阶。
  final TextStyle titleLargeEmphasised;

  /// `## ` 的字阶。
  final TextStyle titleMediumEmphasised;

  /// `### ` 的字阶。
  final TextStyle titleSmallEmphasised;

  /// `#### ` 的字阶。
  final TextStyle bodyLargeDark;

  /// `##### ` / `###### ` 与表格头的字阶。
  final TextStyle bodyMediumDark;

  /// 代码块正文字体。
  final TextStyle code;

  /// 行内代码字体。
  final TextStyle codeInline;

  /// 代码块标题栏的字体。
  final TextStyle labelMedium;

  /// [style] 换粗细或斜体。
  ///
  /// 系统字体只有一套字重文件，直接 `copyWith` 即可；保留这个入口是为了让
  /// 渲染器里的调用点不必关心字体从哪里来。
  static TextStyle recut(
    TextStyle style, {
    FontWeight? fontWeight,
    FontStyle? fontStyle,
  }) => style.copyWith(fontWeight: fontWeight, fontStyle: fontStyle);
}

/// Markdown 渲染读取的一整套样式，按 [ThemeData] 实例缓存。
///
/// 缓存是必需的：渲染器按 `identical` 判断颜色与字阶是否变化，每次 build 造一套
/// 新对象会把已完成块的内联缓存全部清掉，流式揭示会逐帧重排。
@immutable
class MarkdownTheme {
  const MarkdownTheme({
    required this.colors,
    required this.typography,
    required this.syntax,
    this.markdownStyle,
    this.codeBlockStyle,
  });

  final MarkdownColors colors;
  final MarkdownTypography typography;
  final SyntaxColors syntax;

  /// 全局的逐元素覆盖，组件自己的 `markdownStyle` 按字段覆盖它。
  final MarkdownStyle? markdownStyle;

  /// 全局的代码块覆盖，代码块自己的 `style` 按字段覆盖它。
  final MarkdownCodeBlockStyle? codeBlockStyle;

  static final Expando<MarkdownTheme> _cache = Expando<MarkdownTheme>(
    'MarkdownTheme',
  );

  static MarkdownTheme of(BuildContext context) {
    final data = Theme.of(context);
    return _cache[data] ??= MarkdownTheme._derive(data);
  }

  factory MarkdownTheme._derive(ThemeData data) {
    final scheme = data.colorScheme;
    final text = data.textTheme;
    final bodyLarge = text.bodyLarge ?? const TextStyle(fontSize: 16);
    final bodyMedium = text.bodyMedium ?? const TextStyle(fontSize: 14);
    final strong = FontWeight.w600;
    final bodyFamily = bodyMedium.fontFamily;
    final monoFallback = <String>[if (bodyFamily != null) bodyFamily];

    return MarkdownTheme(
      colors: MarkdownColors(
        onSurface: scheme.onSurface,
        onSurfaceVariant: scheme.onSurfaceVariant,
        onSurfaceMuted: scheme.onSurfaceVariant.withValues(alpha: .72),
        primary: scheme.primary,
        secondary: scheme.secondary,
        surfaceContainer: scheme.surfaceContainer,
        surfaceContainerLowest: scheme.surfaceContainerLowest,
        surfaceContainerHigh: scheme.surfaceContainerHigh,
        outline: scheme.outline,
        outlineVariant: scheme.outlineVariant,
      ),
      typography: MarkdownTypography(
        bodyLarge: bodyLarge,
        bodyMedium: bodyMedium,
        titleLargeEmphasised: (text.headlineSmall ?? bodyLarge).copyWith(
          fontWeight: strong,
        ),
        titleMediumEmphasised: (text.titleLarge ?? bodyLarge).copyWith(
          fontWeight: strong,
        ),
        titleSmallEmphasised: (text.titleMedium ?? bodyLarge).copyWith(
          fontWeight: strong,
        ),
        bodyLargeDark: bodyLarge.copyWith(fontWeight: strong),
        bodyMediumDark: bodyMedium.copyWith(fontWeight: strong),
        code: bodyMedium.copyWith(
          fontFamily: _monoFamily,
          // 等宽字体没有中文字形，代码里的中文回落正文，字形才不割裂。
          fontFamilyFallback: monoFallback,
          fontFeatures: _monoFeatures,
          fontSize: (bodyMedium.fontSize ?? 14) - 1,
          height: 1.5,
        ),
        codeInline: bodyLarge.copyWith(
          fontFamily: _monoFamily,
          fontFamilyFallback: monoFallback,
          fontFeatures: _monoFeatures,
          fontSize: (bodyLarge.fontSize ?? 16) * .92,
        ),
        labelMedium:
            text.labelMedium ??
            const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
      ),
      syntax:
          data.brightness == Brightness.dark
              ? SyntaxColors.dark
              : SyntaxColors.light,
      // 链接走主色，而不是 M3 里偏灰的 secondary。
      markdownStyle: MarkdownStyle(linkColor: scheme.primary),
    );
  }
}

extension MarkdownThemeContext on BuildContext {
  MarkdownTheme get markdownTheme => MarkdownTheme.of(this);

  MarkdownColors get markdownColors => markdownTheme.colors;

  MarkdownTypography get markdownTypography => markdownTheme.typography;

  SyntaxColors get syntaxColors => markdownTheme.syntax;
}
