import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/attachment.dart';
import '../notifiers/chat_images.dart';

/// 用同一个组件展示草稿和已保存图片，业务状态仍由调用方持有。
class ImageAttachments extends StatelessWidget {
  const ImageAttachments({
    super.key,
    this.ids = const [],
    this.drafts = const [],
    this.onRemove,
  });
  final List<String> ids;
  final List<ImageDraft> drafts;
  final ValueChanged<int>? onRemove;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (var i = 0; i < ids.length + drafts.length; i++)
        Stack(
          children: [
            if (i < ids.length)
              _SavedImage(id: ids[i])
            else
              _Thumbnail(
                image: Image.memory(
                  drafts[i - ids.length].bytes,
                  width: 88,
                  height: 88,
                  fit: BoxFit.cover,
                  cacheWidth: 176,
                ),
              ),
            if (onRemove != null)
              Positioned(
                top: 0,
                right: 0,
                child: IconButton.filledTonal(
                  visualDensity: VisualDensity.compact,
                  tooltip: '移除图片 ${i + 1}',
                  onPressed: () => onRemove!(i),
                  icon: const Icon(Icons.close, size: 16),
                ),
              ),
          ],
        ),
    ],
  );
}

class _SavedImage extends ConsumerWidget {
  const _SavedImage({required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final image = ref.watch(chatImageProvider(id));
    return image.when(
      loading:
          () => const SizedBox.square(
            dimension: 88,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          ),
      error:
          (error, _) => Tooltip(
            message: '$error',
            child: const SizedBox.square(
              dimension: 88,
              child: Center(
                child: Text('图片缺失\n或已损坏', textAlign: TextAlign.center),
              ),
            ),
          ),
      data:
          (draft) => InkWell(
            onTap: () => _showImage(context, draft),
            child: _Thumbnail(
              image: Image.memory(
                draft.bytes,
                width: 88,
                height: 88,
                fit: BoxFit.cover,
                cacheWidth: 176,
                errorBuilder:
                    (_, __, ___) => const SizedBox.square(
                      dimension: 88,
                      child: Center(child: Text('图片无法显示')),
                    ),
              ),
            ),
          ),
    );
  }

  void _showImage(BuildContext context, ImageDraft draft) {
    showDialog<void>(
      context: context,
      builder:
          (context) => Dialog.fullscreen(
            child: Scaffold(
              appBar: AppBar(
                title: Text(
                  draft.workspacePath ?? draft.attachment.originalName,
                ),
                leading: IconButton(
                  tooltip: '关闭图片',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
              body: Center(
                child: InteractiveViewer(
                  minScale: .5,
                  maxScale: 5,
                  child: Image.memory(
                    draft.bytes,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => const Text('图片无法显示'),
                  ),
                ),
              ),
            ),
          ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.image});
  final Widget image;
  @override
  Widget build(BuildContext context) =>
      ClipRRect(borderRadius: BorderRadius.circular(10), child: image);
}
