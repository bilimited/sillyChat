import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import '../models/file_reference.dart';
import 'app_theme.dart';
import 'file_reference/file_reference_view.dart';
import 'file_reference/open_file_reference.dart';
import 'shortcut_selection_area.dart';

/// 普通消息与后续特殊消息共用的正文，不读取消息状态或旧版控制器。
class MessageMarkdown extends StatelessWidget {
  const MessageMarkdown({
    super.key,
    required this.content,
    this.style,
    this.onTapLink,
    this.onTap,
    this.onAddShortcut,
  });

  final String content;
  final TextStyle? style;
  final ValueChanged<String>? onTapLink;
  final VoidCallback? onTap;

  /// 选中正文后可从菜单把这段文字存为快捷指令。
  final ValueChanged<String>? onAddShortcut;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final appearance = ChatAppearance.of(context);
    final text = theme.textTheme.bodyLarge!
        .copyWith(
          fontSize: appearance.messageFontSize,
          height: appearance.messageLineHeight,
        )
        .merge(style);
    final foreground = text.color ?? colors.onSurface;
    TextStyle heading(TextStyle? base) => base!.copyWith(color: foreground);
    return ShortcutSelectionArea(
      onAddShortcut: onAddShortcut,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.translucent,
        child: MarkdownBody(
          data: content,
          softLineBreak: true,
          extensionSet: md.ExtensionSet.gitHubFlavored,
          inlineSyntaxes: [FileReferenceSyntax()],
          builders: {'file-preview': FilePreviewBuilder()},
          imageBuilder: buildMarkdownFileImage,
          onTapLink: (_, href, _) {
            if (href == null) return;
            final target = FileReference.tryParse(href, uriEncoded: true);
            if (target != null) {
              openFileReference(context, target.value);
            } else {
              onTapLink?.call(href);
            }
          },
          styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
            p: text,
            h1: heading(theme.textTheme.headlineSmall),
            h2: heading(theme.textTheme.titleLarge),
            h3: heading(theme.textTheme.titleMedium),
            h4: heading(theme.textTheme.bodyLarge),
            h5: heading(theme.textTheme.bodyLarge),
            h6: heading(theme.textTheme.bodyLarge),
            a: TextStyle(
              color: foreground,
              decoration: TextDecoration.underline,
            ),
            listBullet: text,
            checkbox: text,
            blockquote: text.copyWith(fontStyle: FontStyle.italic),
            blockquoteDecoration: BoxDecoration(
              color: foreground.withValues(alpha: .04),
              border: Border(
                left: BorderSide(
                  color: foreground.withValues(alpha: .4),
                  width: 3,
                ),
              ),
            ),
            code: text.copyWith(
              fontFamily: 'monospace',
              fontSize: text.fontSize! * .9,
              backgroundColor: foreground.withValues(alpha: .08),
            ),
            codeblockDecoration: BoxDecoration(
              color: foreground.withValues(alpha: .06),
              borderRadius: BorderRadius.circular(8),
            ),
            tableHead: text.copyWith(fontWeight: FontWeight.w600),
            tableBody: text,
            // 由渲染器提供横向滚动，宽表格不挤压正文或撑破气泡。
            tableColumnWidth: const IntrinsicColumnWidth(),
            tableBorder: TableBorder.all(
              color: foreground.withValues(alpha: .2),
            ),
            horizontalRuleDecoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: foreground.withValues(alpha: .25)),
              ),
            ),
            textScaler: MediaQuery.textScalerOf(context),
          ),
        ),
      ),
    );
  }
}
