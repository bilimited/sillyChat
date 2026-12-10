import '../api/api_config.dart';
import 'named_entity.dart';
import 'appearance_settings.dart';

enum AppThemeMode { system, light, dark }

enum ModelPurpose { chat, quick }

class ModelRef {
  ModelRef({required this.providerId, required this.modelId}) {
    if (providerId.trim().isEmpty) throw const FormatException('服务商 ID 不能为空');
    if (modelId.trim().isEmpty) throw const FormatException('模型 ID 不能为空');
  }
  final String providerId;
  final String modelId;
  factory ModelRef.fromJson(Map<String, dynamic> json) => ModelRef(
    providerId: json['providerId'] as String,
    modelId: json['modelId'] as String,
  );
  Map<String, dynamic> toJson() => {
    'providerId': providerId,
    'modelId': modelId,
  };
  @override
  bool operator ==(Object other) =>
      other is ModelRef &&
      other.providerId == providerId &&
      other.modelId == modelId;
  @override
  int get hashCode => Object.hash(providerId, modelId);
}

/// 会话级模型绑定；`reasoningEffort` 为 null 表示使用服务商默认档位。
class ModelSelection {
  const ModelSelection({required this.model, this.reasoningEffort});
  final ModelRef model;
  final String? reasoningEffort;
  factory ModelSelection.fromJson(Map<String, dynamic> json) => ModelSelection(
    model: ModelRef.fromJson(json['model'] as Map<String, dynamic>),
    reasoningEffort: json['reasoningEffort'] as String?,
  );
  Map<String, dynamic> toJson() => {
    'model': model.toJson(),
    if (reasoningEffort != null) 'reasoningEffort': reasoningEffort,
  };
  @override
  bool operator ==(Object other) =>
      other is ModelSelection &&
      other.model == model &&
      other.reasoningEffort == reasoningEffort;
  @override
  int get hashCode => Object.hash(model, reasoningEffort);
}

class AppSettings {
  AppSettings({
    this.themeMode = AppThemeMode.system,
    this.appearance = const AppearanceSettings(),
    this.activeUserCharacterId,
    this.defaultModel,
    this.quickModel,
    this.network = const ApiNetworkOptions(),
    Iterable<String> globalLorebookIds = const [],
    Iterable<ModelRef> favoriteModels = const [],
  }) : globalLorebookIds = immutableIds(globalLorebookIds),
       favoriteModels = _uniqueRefs(favoriteModels);
  final AppThemeMode themeMode;
  final AppearanceSettings appearance;
  final String? activeUserCharacterId;
  final ModelRef? defaultModel;
  final ModelRef? quickModel;
  final ApiNetworkOptions network;
  final List<String> globalLorebookIds;

  /// 收藏的模型，顺序即展示顺序；重复项静默合并，避免手改文件导致设置整体读不出。
  final List<ModelRef> favoriteModels;

  ModelRef? modelFor(ModelPurpose purpose) => switch (purpose) {
    ModelPurpose.chat => defaultModel,
    ModelPurpose.quick => quickModel ?? defaultModel,
  };
  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
    activeUserCharacterId: json['activeUserCharacterId'] as String?,
    themeMode: AppThemeMode.values.byName(json['themeMode'] as String),
    appearance:
        json['appearance'] == null
            ? const AppearanceSettings()
            : AppearanceSettings.fromJson(
              json['appearance'] as Map<String, dynamic>,
            ),
    globalLorebookIds: (json['globalLorebookIds'] as List).cast<String>(),
    favoriteModels: (json['favoriteModels'] as List? ?? const []).map(
      (item) => ModelRef.fromJson(item as Map<String, dynamic>),
    ),
    defaultModel:
        json['defaultModel'] == null
            ? null
            : ModelRef.fromJson(json['defaultModel'] as Map<String, dynamic>),
    quickModel:
        json['quickModel'] == null
            ? null
            : ModelRef.fromJson(json['quickModel'] as Map<String, dynamic>),
    network:
        json['network'] == null
            ? const ApiNetworkOptions()
            : ApiNetworkOptions.fromJson(
              json['network'] as Map<String, dynamic>,
            ),
  );
  Map<String, dynamic> toJson() => {
    'activeUserCharacterId': activeUserCharacterId,
    'themeMode': themeMode.name,
    'appearance': appearance.toJson(),
    'defaultModel': defaultModel?.toJson(),
    'quickModel': quickModel?.toJson(),
    'network': network.toJson(),
    'globalLorebookIds': globalLorebookIds,
    'favoriteModels': favoriteModels.map((ref) => ref.toJson()).toList(),
  };

  AppSettings copyWith({
    String? activeUserCharacterId,
    AppThemeMode? themeMode,
    AppearanceSettings? appearance,
    ModelRef? defaultModel,
    ModelRef? quickModel,
    bool clearDefaultModel = false,
    bool clearQuickModel = false,
    ApiNetworkOptions? network,
    Iterable<String>? globalLorebookIds,
    Iterable<ModelRef>? favoriteModels,
  }) => AppSettings(
    activeUserCharacterId: activeUserCharacterId ?? this.activeUserCharacterId,
    themeMode: themeMode ?? this.themeMode,
    appearance: appearance ?? this.appearance,
    defaultModel: clearDefaultModel ? null : defaultModel ?? this.defaultModel,
    quickModel: clearQuickModel ? null : quickModel ?? this.quickModel,
    network: network ?? this.network,
    globalLorebookIds: globalLorebookIds ?? this.globalLorebookIds,
    favoriteModels: favoriteModels ?? this.favoriteModels,
  );
}

/// 收藏列表保留首次出现的顺序，去掉重复项后与调用方的可变列表隔离。
List<ModelRef> _uniqueRefs(Iterable<ModelRef> refs) {
  final seen = <ModelRef>{};
  return List<ModelRef>.unmodifiable(refs.where(seen.add));
}
