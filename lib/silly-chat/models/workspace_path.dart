/// 创作空间统一使用可跨平台的相对路径，不保存设备路径。
abstract final class WorkspacePath {
  static String validate(String path) {
    if (path == '.') return path;
    if (path.isEmpty || path.contains('\\') || path.startsWith('/')) {
      throw const FormatException('请输入创作空间内的相对路径，使用 / 分隔目录');
    }
    for (final part in path.split('/')) {
      if (part.isEmpty ||
          part == '.' ||
          part == '..' ||
          part.endsWith('.') ||
          part.endsWith(' ') ||
          RegExp(r'[<>:"|?*\x00-\x1f\x7f]').hasMatch(part) ||
          RegExp(
            r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)',
            caseSensitive: false,
          ).hasMatch(part)) {
        throw const FormatException('路径包含不支持的名称或越界片段');
      }
    }
    return path;
  }
}
