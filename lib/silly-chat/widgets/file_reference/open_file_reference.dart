import 'package:material_ui/material_ui.dart';

import '../../models/file_reference.dart';
import '../../pages/workspace/attachment_viewer_page.dart';
import '../../pages/workspace/workspace_editor_page.dart';

/// 工作空间列表和消息引用共用入口；普通链接的文件读取发生在目标页面中。
Future<void> openFileReference(
  BuildContext context,
  String value, {
  bool preview = false,
}) async {
  final reference = FileReference.parse(value);
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder:
          (_) => switch (reference.workspacePath) {
            final path? => WorkspaceEditorPage(
              path: path,
              initialPreview: preview,
            ),
            null => AttachmentViewerPage(reference: value),
          },
    ),
  );
}
