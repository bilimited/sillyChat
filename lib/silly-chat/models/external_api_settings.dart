/// 外部 API 服务商。地址由客户端固定，用户只能选择服务商并填入密钥。
enum ExternalApiProvider {
  deepseek('deepseek', 'DeepSeek', '联网搜索与链接读取', 'https://api.deepseek.com');

  const ExternalApiProvider(
    this.id,
    this.label,
    this.description,
    this.baseUrl,
  );

  /// 写入配置文件，需保持稳定。
  final String id;
  final String label;
  final String description;
  final String baseUrl;

  /// 密钥单独存放，与模型服务商的命名空间分开。
  String get credentialId => 'external_$id';

  /// 未知服务商返回 null，按未启用处理。
  static ExternalApiProvider? fromId(Object? id) {
    if (id is! String) return null;
    for (final provider in values) {
      if (provider.id == id) return provider;
    }
    return null;
  }
}

/// 外部 API 的单例配置；密钥不在这里，只记录选择与能力开关。
class ExternalApiSettings {
  const ExternalApiSettings({
    this.provider,
    this.search = true,
    this.read = true,
  });

  static const schemaVersion = 1;

  final ExternalApiProvider? provider;
  final bool search;
  final bool read;

  bool get enabled => provider != null;

  factory ExternalApiSettings.fromJson(Map<String, dynamic> json) =>
      ExternalApiSettings(
        provider: ExternalApiProvider.fromId(json['activeProvider']),
        search: json['search'] is bool ? json['search'] as bool : true,
        read: json['read'] is bool ? json['read'] as bool : true,
      );

  Map<String, dynamic> toJson() => {
    'activeProvider': provider?.id,
    'search': search,
    'read': read,
  };

  ExternalApiSettings copyWith({
    ExternalApiProvider? provider,
    bool clearProvider = false,
    bool? search,
    bool? read,
  }) => ExternalApiSettings(
    provider: clearProvider ? null : provider ?? this.provider,
    search: search ?? this.search,
    read: read ?? this.read,
  );
}
