import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'data_access.dart';
import 'json_file_store.dart';

final mutationLogProvider = FutureProvider<MutationLog>((ref) async {
  final data = await ref.watch(dataDirectoryProvider.future);
  return MutationLog(Directory(p.join(data.path, 'logs')));
});

/// 只追加的变更日志，按月分文件。只记录定位与版本信息，不写入正文，
/// 避免把聊天内容和角色设定复制到另一处。
class MutationLog {
  MutationLog(this.directory);

  final Directory directory;

  Future<void> append({
    required String tool,
    required String category,
    required String action,
    required String targetKind,
    required String targetId,
    required String result,
    required String actorCharacterId,
    required String conversationId,
    required String toolCallId,
    String? before,
    String? after,
    String? errorCode,
  }) {
    final now = DateTime.now().toUtc();
    final entry = jsonEncode({
      'at': now.toIso8601String(),
      'tool': tool,
      'category': category,
      'action': action,
      'target': {'kind': targetKind, 'id': targetId},
      'result': result,
      if (errorCode != null) 'error': errorCode,
      if (before != null) 'before': before,
      if (after != null) 'after': after,
      'actor': actorCharacterId,
      'conversationId': conversationId,
      'toolCallId': toolCallId,
    });
    final file = File(
      p.join(
        directory.path,
        'mutations',
        '${now.year}-${now.month.toString().padLeft(2, '0')}.jsonl',
      ),
    );
    return DataAccess.forDirectory(directory).run(() async {
      await file.parent.create(recursive: true);
      await file.writeAsString('$entry\n', mode: FileMode.append, flush: true);
    });
  }
}
