import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/file_reference.dart';
import '../repositories/file_reference_repository.dart';
import 'workspace_notifier.dart';

/// 仅带预览的引用订阅读取；普通链接不会创建此 provider。
final fileReferenceProvider = FutureProvider.autoDispose
    .family<ReferenceFile, String>((ref, value) {
      if (FileReference.workspacePathOf(value) != null)
        ref.watch(workspaceProvider);
      return ref.watch(fileReferenceRepositoryProvider).read(value);
    });
