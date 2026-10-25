class ComfySettings {
  ComfySettings({String baseUrl = ''}) : baseUrl = normalizeBaseUrl(baseUrl);

  /// 空字符串表示尚未配置；允许反向代理的路径前缀。
  final String baseUrl;

  static String normalizeBaseUrl(String value) {
    final text = value.trim();
    if (text.isEmpty) return '';
    final uri = Uri.tryParse(text);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('请输入有效的 HTTP/HTTPS 服务地址，不包含账号、查询参数或片段');
    }
    return text.replaceFirst(RegExp(r'/+$'), '');
  }

  factory ComfySettings.fromJson(Map<String, dynamic> json) =>
      ComfySettings(baseUrl: json['baseUrl'] as String);

  Map<String, dynamic> toJson() => {'baseUrl': baseUrl};
}
