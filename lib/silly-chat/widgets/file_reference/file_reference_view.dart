import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:markdown/markdown.dart' as md;

import '../../models/file_reference.dart';
import '../../notifiers/file_reference_notifier.dart';
import 'open_file_reference.dart';

/// 标准 Markdown 图片入口；本地引用和双链共用预览，保留远程和内嵌图片。
Widget buildMarkdownFileImage(Uri uri, String? title, String? alt) {
  final target = FileReference.tryParse(uri.toString(), uriEncoded: true);
  if (target != null) {
    return FileReferencePreview(reference: target.value, label: alt);
  }
  Widget failure(BuildContext context, Object error, StackTrace? stack) =>
      Text(alt?.isNotEmpty == true ? alt! : '图片无法显示');
  if (uri.scheme == 'https' || uri.scheme == 'http') {
    return Image.network(uri.toString(), errorBuilder: failure);
  }
  if (uri.scheme == 'resource')
    return Image.asset(uri.path, errorBuilder: failure);
  if (uri.scheme == 'data') {
    try {
      final data = uri.data;
      if (data != null && data.mimeType.startsWith('image/')) {
        return Image.memory(data.contentAsBytes(), errorBuilder: failure);
      }
    } on FormatException {
      return Text(alt ?? '图片无法显示');
    }
  }
  return Text('[无法预览的引用：${alt?.isNotEmpty == true ? alt : uri}]');
}

class FilePreviewBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => FileReferencePreview(
    reference: element.attributes['target']!,
    label: element.textContent,
  );
}

class FileReferencePreview extends ConsumerWidget {
  const FileReferencePreview({super.key, required this.reference, this.label});
  final String reference;
  final String? label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = FileReference.parse(reference);
    final value = ref.watch(fileReferenceProvider(reference));
    final colors = Theme.of(context).colorScheme;
    void open({bool html = false}) =>
        openFileReference(context, reference, preview: html);

    Widget textCard({ReferenceFile? file, Object? error}) {
      final title =
          label?.isNotEmpty == true ? label! : file?.name ?? target.name;
      return Material(
        color: colors.surfaceContainerHighest.withValues(alpha: .45),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.description_outlined, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (error != null)
                      IconButton(
                        tooltip: '重新加载引用',
                        onPressed:
                            () => ref.invalidate(
                              fileReferenceProvider(reference),
                            ),
                        icon: const Icon(Icons.refresh),
                      ),
                  ],
                ),
                if (file != null && title != file.name)
                  Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  error != null
                      ? '文件无法预览：$error'
                      : file!.excerpt.isEmpty
                      ? '（空文件）'
                      : file.excerpt,
                  maxLines: error != null ? 3 : 5,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: error != null ? colors.error : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // Markdown 将行内组件放进 Wrap；占满可用行宽，内容仍限制为 420。
    // Row 的固有尺寸保持有限，引用在列表、表格中也可参与宽度计算。
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: value.when(
                skipLoadingOnRefresh: false,
                skipLoadingOnReload: false,
                loading:
                    () => const SizedBox(
                      height: 96,
                      child: Center(child: Text('正在加载文件预览…')),
                    ),
                error: (error, _) => textCard(error: error),
                data:
                    (file) => switch (file.kind) {
                      ReferenceFileKind.text => textCard(file: file),
                      ReferenceFileKind.html => _HtmlReferenceCard(
                        name: file.name,
                        onTap: () => open(html: true),
                      ),
                      ReferenceFileKind.image => Material(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: open,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 320),
                            child: Image.memory(
                              file.bytes,
                              fit: BoxFit.contain,
                              cacheWidth: 840,
                              semanticLabel:
                                  label?.isNotEmpty == true ? label : file.name,
                              frameBuilder:
                                  (_, child, frame, synchronous) =>
                                      frame != null || synchronous
                                          ? child
                                          : const SizedBox(
                                            width: 320,
                                            height: 160,
                                            child: Center(
                                              child: Icon(Icons.image_outlined),
                                            ),
                                          ),
                              errorBuilder:
                                  (_, __, ___) => const Text('图片无法显示'),
                            ),
                          ),
                        ),
                      ),
                    },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HtmlReferenceCard extends StatelessWidget {
  const _HtmlReferenceCard({required this.name, required this.onTap});
  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    const base = Color(0xff111629);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: colors.primary.withValues(alpha: .14),
            blurRadius: 18,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Material(
        color: base,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(colors.primary.withValues(alpha: .48), base),
                base,
                Color.alphaBlend(colors.tertiary.withValues(alpha: .35), base),
              ],
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: .15)),
          ),
          child: InkWell(
            onTap: onTap,
            child: Stack(
              children: [
                Positioned(
                  top: -45,
                  right: -25,
                  child: IgnorePointer(
                    child: Container(
                      width: 180,
                      height: 180,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            colors.tertiary.withValues(alpha: .3),
                            colors.tertiary.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          for (final alpha in [.65, .35, .2])
                            Padding(
                              padding: const EdgeInsets.only(right: 5),
                              child: Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white.withValues(alpha: alpha),
                                ),
                              ),
                            ),
                          const Spacer(),
                          Text(
                            'HTML',
                            style: TextStyle(
                              fontSize: 11,
                              letterSpacing: 2,
                              fontWeight: FontWeight.w600,
                              color: Colors.white.withValues(alpha: .65),
                            ),
                          ),
                        ],
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 18),
                        child: Icon(
                          Icons.code_rounded,
                          size: 38,
                          color: Colors.white,
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Tooltip(
                            message: '点击渲染 HTML',
                            child: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: .12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.north_east_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
