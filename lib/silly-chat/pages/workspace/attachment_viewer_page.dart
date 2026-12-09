import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/file_reference.dart';
import '../../notifiers/file_reference_notifier.dart';
import '../../widgets/file_reference/html_file_view.dart';

class AttachmentViewerPage extends ConsumerWidget {
  const AttachmentViewerPage({super.key, required this.reference});
  final String reference;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(fileReferenceProvider(reference));
    return Scaffold(
      appBar: AppBar(
        title: Text(value.asData?.value.name ?? reference),
        actions: [
          IconButton(
            tooltip: '重新加载引用',
            onPressed: () => ref.invalidate(fileReferenceProvider(reference)),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: value.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error:
            (error, _) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('无法打开附件：$error'),
              ),
            ),
        data:
            (file) => switch (file.kind) {
              ReferenceFileKind.image => Center(
                child: InteractiveViewer(
                  minScale: .5,
                  maxScale: 5,
                  child: Image.memory(
                    file.bytes,
                    errorBuilder: (_, __, ___) => const Text('图片无法显示'),
                  ),
                ),
              ),
              ReferenceFileKind.html => HtmlFileView(html: file.text!),
              ReferenceFileKind.text => SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: SelectableText(file.text!),
              ),
            },
      ),
    );
  }
}
