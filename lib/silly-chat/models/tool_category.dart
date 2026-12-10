/// 工具授权按类别划分。类别 ID 会写入角色文件，需保持稳定。
enum ToolCategory {
  data('data', '数据操作', '读取和修改角色、群聊、世界书'),
  chat('chat', '聊天操作', '读取和检索聊天记录'),
  workspace('workspace', '工作空间操作', '创作空间中的文件读写'),
  web('web', '联网', '搜索网页和读取链接'),
  comfy('comfy', 'ComfyUI', '使用已配置的工作流生成图片');

  const ToolCategory(this.id, this.label, this.description);

  final String id;
  final String label;
  final String description;

  /// 未知类别返回 null；旧文件或新版本写入的未知值直接忽略。
  static ToolCategory? fromId(String id) {
    for (final category in values) {
      if (category.id == id) return category;
    }
    return null;
  }
}
