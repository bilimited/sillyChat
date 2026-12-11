import 'dart:typed_data';

enum DataCategory {
  attachments('附件', ['attachments']),
  workspace('创作空间', ['workspace']),
  characters('角色/助手（包括用户角色）', ['characters']),
  groups('群聊', ['groups']),
  lorebooks('世界书', ['lorebooks']),
  conversations('会话', ['conversations']),
  settings('设置（含预设、快捷指令、服务商、联网服务和 ComfyUI）', [
    'settings',
    'presets',
    'shortcuts',
    'providers',
    'comfy_workflows',
  ]);

  const DataCategory(this.label, this.directories);
  final String label;
  final List<String> directories;

  static DataCategory? forPath(String path) {
    final root = path.split('/').first;
    for (final category in values) {
      if (category.directories.contains(root)) return category;
    }
    return null;
  }
}

class DataConflict implements Exception {
  DataConflict(this.paths);
  final List<String> paths;
  @override
  String toString() => '以下文件命名冲突，未导入任何数据：\n${paths.join('\n')}';
}

/// 解析后的压缩包。密钥不属于任何数据分类，单独带出，由调用方决定是否写入。
class DataPackage {
  const DataPackage(this.files, this.providerKeys);
  final Map<String, Uint8List> files;

  /// null 表示包内没有密钥文件；空 Map 表示有文件但没有密钥。
  final Map<String, String>? providerKeys;
}

/// 一次导入的结果。缺失引用警告需要用户确认；密钥写入失败单独报告，
/// 不改变已提交的数据。
class DataImportResult {
  const DataImportResult({
    this.warnings = const [],
    this.providerKeys,
    this.keyErrors = const [],
  });
  final List<String> warnings;
  final Map<String, String>? providerKeys;
  final List<String> keyErrors;

  DataImportResult withKeyErrors(List<String> errors) => DataImportResult(
    warnings: warnings,
    providerKeys: providerKeys,
    keyErrors: errors,
  );
}
