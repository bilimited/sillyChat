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
