import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../notifiers/workspace_notifier.dart';

/// 仅通过创作空间的受限读接口加载图片；缩略图限制解码尺寸。
class WorkspaceImage extends ConsumerWidget {
  const WorkspaceImage({super.key, required this.path, this.thumbnail = false});

  final String path;
  final bool thumbnail;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(workspaceFileProvider(path))
      .when(
        loading:
            () =>
                const Center(child: CircularProgressIndicator(strokeWidth: 2)),
        error:
            (error, _) => Tooltip(
              message: '$error',
              child: const Center(child: Icon(Icons.broken_image_outlined)),
            ),
        data:
            (file) => Image.memory(
              file.bytes,
              fit: thumbnail ? BoxFit.cover : BoxFit.contain,
              width: thumbnail ? double.infinity : null,
              height: thumbnail ? double.infinity : null,
              cacheWidth: thumbnail ? 256 : null,
              errorBuilder:
                  (_, __, ___) => const Center(
                    child: Text('图片无法显示', textAlign: TextAlign.center),
                  ),
            ),
      );
}
