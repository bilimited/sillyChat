/// null means unknown, not unsupported. Entries match exact model IDs only.
class ModelDescriptor {
  final String id;
  final String? name;
  final bool? supportsImages;
  final bool? supportsTools;
  final bool? supportsReasoning;
  final int? contextWindow;
  final int? maxOutputTokens;
  final List<String>? reasoningEfforts;

  ModelDescriptor({
    required this.id,
    this.name,
    this.supportsImages,
    this.supportsTools,
    this.supportsReasoning,
    this.contextWindow,
    this.maxOutputTokens,
    List<String>? reasoningEfforts,
  }) : reasoningEfforts =
           reasoningEfforts == null
               ? null
               : List.unmodifiable(reasoningEfforts) {
    if (contextWindow != null && contextWindow! <= 0) {
      throw const FormatException('上下文窗口必须为正整数');
    }
  }

  ModelDescriptor withContextWindow(int? value) => ModelDescriptor(
    id: id,
    name: name,
    supportsImages: supportsImages,
    supportsTools: supportsTools,
    supportsReasoning: supportsReasoning,
    contextWindow: value,
    maxOutputTokens: maxOutputTokens,
    reasoningEfforts: reasoningEfforts,
  );

  /// Non-null fields from the override take precedence.
  ModelDescriptor overlay(ModelDescriptor other) => ModelDescriptor(
    id: id,
    name: other.name ?? name,
    supportsImages: other.supportsImages ?? supportsImages,
    supportsTools: other.supportsTools ?? supportsTools,
    supportsReasoning: other.supportsReasoning ?? supportsReasoning,
    contextWindow: other.contextWindow ?? contextWindow,
    maxOutputTokens: other.maxOutputTokens ?? maxOutputTokens,
    reasoningEfforts: other.reasoningEfforts ?? reasoningEfforts,
  );

  factory ModelDescriptor.fromJson(Map<String, dynamic> json) =>
      ModelDescriptor(
        id: json['id'] as String,
        name: json['name'] as String?,
        supportsImages: json['supportsImages'] as bool?,
        supportsTools: json['supportsTools'] as bool?,
        supportsReasoning: json['supportsReasoning'] as bool?,
        contextWindow: json['contextWindow'] as int?,
        maxOutputTokens: json['maxOutputTokens'] as int?,
        reasoningEfforts: (json['reasoningEfforts'] as List?)?.cast<String>(),
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    if (name != null) 'name': name,
    if (supportsImages != null) 'supportsImages': supportsImages,
    if (supportsTools != null) 'supportsTools': supportsTools,
    if (supportsReasoning != null) 'supportsReasoning': supportsReasoning,
    if (contextWindow != null) 'contextWindow': contextWindow,
    if (maxOutputTokens != null) 'maxOutputTokens': maxOutputTokens,
    if (reasoningEfforts != null) 'reasoningEfforts': reasoningEfforts,
  };
}
