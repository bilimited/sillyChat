import 'package:material_ui/material_ui.dart';
import 'package:rfw/rfw.dart';

/// 消息里动态界面的组件目录。
///
/// 模型只组合这些组件：颜色、字号、间距全由 App 决定，模型只给内容和语义
/// 色调，所以它拼不出与主题冲突的界面。参数名与 `docs/dynamic-ui.md` 一致，
/// 改这里记得同步文档——那份文档就是模型的提示词。
const LibraryName uiLibraryName = LibraryName(<String>['ui']);

/// 无状态、不持有 context，可全局复用一个实例。
final LocalWidgetLibrary uiWidgetLibrary =
    LocalWidgetLibrary(<String, LocalWidgetBuilder>{
      'UiCard': _card,
      'UiText': _text,
      'UiRow': _row,
      'UiMetric': _metric,
      'UiBar': _bar,
      'UiTag': _tag,
      'UiButton': _button,
      'UiGap': _gap,
    });

/// 模型给的是文本，数字可能是 `12` 也可能是 `12.0`，两种都收。
double? _number(DataSource source, String key) {
  final integer = source.v<int>(<Object>[key]);
  if (integer != null) return integer.toDouble();
  return source.v<double>(<Object>[key]);
}

String? _string(DataSource source, String key) =>
    source.v<String>(<Object>[key]);

Color _tone(ColorScheme colors, String? tone) => switch (tone) {
  'muted' => colors.onSurfaceVariant,
  'accent' => colors.primary,
  'danger' => colors.error,
  _ => colors.onSurface,
};

Widget _card(BuildContext context, DataSource source) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final title = _string(source, 'title');
  final child = source.optionalChild(<Object>['child']);
  return Container(
    margin: const EdgeInsets.symmetric(vertical: 6),
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
    decoration: BoxDecoration(
      color: colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: colors.outlineVariant.withValues(alpha: .6)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (title != null && title.isNotEmpty) ...<Widget>[
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (child != null) child,
      ],
    ),
  );
}

Widget _text(BuildContext context, DataSource source) {
  final theme = Theme.of(context);
  final style = switch (_string(source, 'role')) {
    'title' => theme.textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w600,
    ),
    'caption' => theme.textTheme.bodySmall,
    _ => theme.textTheme.bodyMedium,
  };
  return Text(
    _string(source, 'text') ?? '',
    style: style?.copyWith(
      color: _tone(theme.colorScheme, _string(source, 'tone')),
    ),
  );
}

Widget _row(BuildContext context, DataSource source) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final hint = _string(source, 'hint');
  final labelStyle = theme.textTheme.bodyMedium?.copyWith(
    color: colors.onSurfaceVariant,
  );
  final valueStyle = theme.textTheme.bodyMedium?.copyWith(
    fontWeight: FontWeight.w500,
  );
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    // 模型可能把 UiRow 塞进 Row，那里宽度无界，横排里的 flex 会直接断言。
    // 无界时退成上下两行：难看，但不会拖垮整条消息。
    child: LayoutBuilder(
      builder:
          (context, constraints) =>
              constraints.maxWidth.isFinite
                  ? Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          _string(source, 'label') ?? '',
                          style: labelStyle,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          _string(source, 'value') ?? '',
                          textAlign: TextAlign.end,
                          overflow: TextOverflow.ellipsis,
                          style: valueStyle,
                        ),
                      ),
                      if (hint != null && hint.isNotEmpty) ...<Widget>[
                        const SizedBox(width: 6),
                        Text(
                          hint,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  )
                  : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(_string(source, 'label') ?? '', style: labelStyle),
                      Text(
                        hint == null || hint.isEmpty
                            ? _string(source, 'value') ?? ''
                            : '${_string(source, 'value') ?? ''} · $hint',
                        style: valueStyle,
                      ),
                    ],
                  ),
    ),
  );
}

Widget _metric(BuildContext context, DataSource source) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final delta = _string(source, 'delta');
  final rise = delta == null || !delta.startsWith('-');
  final value = Text(
    _string(source, 'value') ?? '',
    overflow: TextOverflow.ellipsis,
    style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
  );
  final change =
      delta == null || delta.isEmpty
          ? null
          : Text(
            delta,
            style: theme.textTheme.bodySmall?.copyWith(
              color: rise ? colors.primary : colors.error,
              fontWeight: FontWeight.w600,
            ),
          );
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: LayoutBuilder(
      builder:
          (context, constraints) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                _string(source, 'label') ?? '',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 2),
              if (change == null)
                value
              else if (!constraints.maxWidth.isFinite)
                // 宽度无界时横排放不下，数字和增减分开两行。
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[value, change],
                )
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: <Widget>[
                    Flexible(child: value),
                    const SizedBox(width: 8),
                    change,
                  ],
                ),
            ],
          ),
    ),
  );
}

Widget _bar(BuildContext context, DataSource source) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final total = _number(source, 'total') ?? 100;
  final value = _number(source, 'value') ?? 0;
  final ratio = total <= 0 ? 0.0 : (value / total).clamp(0.0, 1.0).toDouble();
  final label = _string(source, 'label');
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (label != null && label.isNotEmpty) ...<Widget>[
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
        ],
        LayoutBuilder(
          // 进度条要求有界宽度；被塞进 Row 时退成固定长度。
          builder:
              (context, constraints) => SizedBox(
                width:
                    constraints.maxWidth.isFinite ? constraints.maxWidth : 200,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: ratio,
                    minHeight: 6,
                    backgroundColor: colors.surfaceContainerHighest,
                    color: colors.primary,
                  ),
                ),
              ),
        ),
      ],
    ),
  );
}

Widget _tag(BuildContext context, DataSource source) {
  final theme = Theme.of(context);
  final color = _tone(theme.colorScheme, _string(source, 'tone'));
  return Align(
    alignment: Alignment.centerLeft,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        _string(source, 'text') ?? '',
        style: theme.textTheme.bodySmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w500,
        ),
      ),
    ),
  );
}

Widget _button(BuildContext context, DataSource source) {
  final theme = Theme.of(context);
  final label = _string(source, 'label') ?? '';
  final onPressed = source.voidHandler(<Object>['onPressed']);
  final style = theme.textTheme.bodyMedium?.copyWith(
    fontWeight: FontWeight.w600,
  );
  return Padding(
    padding: const EdgeInsets.only(top: 4),
    child:
        _string(source, 'kind') == 'text'
            ? TextButton(
              onPressed: onPressed,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                alignment: Alignment.centerLeft,
              ),
              child: Text(label, style: style),
            )
            : FilledButton(
              onPressed: onPressed,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 38),
                padding: const EdgeInsets.symmetric(horizontal: 16),
              ),
              child: Text(label, style: style),
            ),
  );
}

Widget _gap(BuildContext context, DataSource source) =>
    SizedBox(height: _number(source, 'size') ?? 12);
