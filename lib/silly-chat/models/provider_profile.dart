import '../api/adapters/provider_adapter.dart' show AccountBalance;
import '../api/api_config.dart';
import '../api/model_descriptor.dart';
import 'named_entity.dart';

/// 不含密钥；builtin 标志只由打包目录加载器赋予，不从用户 JSON 接受。
class ProviderProfile extends NamedEntity {
  ProviderProfile({
    required super.id,
    required super.name,
    required this.adapterType,
    required this.baseUrl,
    Iterable<ModelDescriptor> models = const [],
    this.isBuiltin = false,
  }) : models = List.unmodifiable(models) {
    if (id.trim().isEmpty || name.trim().isEmpty)
      throw const FormatException('服务商 ID 和名称不能为空');
    ApiConfig.validateBaseUrl(baseUrl);
    final ids = this.models.map((model) => model.id).toSet();
    if (ids.length != this.models.length || ids.any((id) => id.trim().isEmpty))
      throw const FormatException('模型 ID 必须非空且唯一');
  }
  final ApiAdapterType adapterType;
  final String baseUrl;
  final List<ModelDescriptor> models;
  final bool isBuiltin;

  factory ProviderProfile.fromJson(
    Map<String, dynamic> json, {
    bool builtin = false,
  }) => ProviderProfile(
    id: json['id'] as String,
    name: json['name'] as String,
    adapterType: ApiAdapterType.values.byName(json['adapterType'] as String),
    baseUrl: json['baseUrl'] as String,
    models: (json['models'] as List).map(
      (model) => ModelDescriptor.fromJson(model as Map<String, dynamic>),
    ),
    isBuiltin: builtin,
  );
  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'adapterType': adapterType.name,
    'baseUrl': baseUrl,
    'models': models.map((model) => model.toJson()).toList(),
  };

  ProviderProfile copyWith({
    String? name,
    ApiAdapterType? adapterType,
    String? baseUrl,
    Iterable<ModelDescriptor>? models,
  }) => ProviderProfile(
    id: id,
    name: name ?? this.name,
    adapterType: adapterType ?? this.adapterType,
    baseUrl: baseUrl ?? this.baseUrl,
    models: models ?? this.models,
    isBuiltin: isBuiltin,
  );
}

/// 从服务商定义、凭据状态、余额记录和可重建缓存派生，不单独持久化。
class ProviderEntry extends NamedEntity {
  ProviderEntry({
    required this.profile,
    required this.hasKey,
    required Iterable<ModelDescriptor> models,
    this.refreshedAt,
    this.issue,
    this.balance,
    this.balanceAt,
  }) : models = List.unmodifiable(models),
       super(id: profile.id, name: profile.name);
  final ProviderProfile profile;
  final bool hasKey;
  final List<ModelDescriptor> models;
  final DateTime? refreshedAt;
  final String? issue;

  /// 最近一次查询到的余额；null 表示尚未查询或服务商不提供。
  final AccountBalance? balance;
  final DateTime? balanceAt;
}
