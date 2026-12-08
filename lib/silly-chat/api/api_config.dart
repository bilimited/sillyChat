import 'api_error.dart';

/// 通信实现，与用户添加的服务商身份分开。
enum ApiAdapterType {
  openaiResponses,
  deepseek,
  openaiChatCompletions,
  zhipu,
  minimax,
  kimi,
}

/// 界面提示用；真实能力以适配器的 `balanceUri` 为准，两者由测试保持同步。
extension ApiAdapterTypeBalance on ApiAdapterType {
  bool get supportsBalance => switch (this) {
    ApiAdapterType.deepseek ||
    ApiAdapterType.zhipu ||
    ApiAdapterType.minimax ||
    ApiAdapterType.kimi => true,
    ApiAdapterType.openaiResponses ||
    ApiAdapterType.openaiChatCompletions => false,
  };
}

class ApiNetworkOptions {
  const ApiNetworkOptions({
    this.connectTimeout = const Duration(seconds: 20),
    this.sendTimeout = const Duration(seconds: 60),
    this.receiveTimeout = const Duration(minutes: 5),
    this.idleTimeout = const Duration(seconds: 60),
  });
  final Duration connectTimeout;
  final Duration sendTimeout;
  final Duration receiveTimeout;
  final Duration idleTimeout;

  void validate() {
    if ([
      connectTimeout,
      sendTimeout,
      receiveTimeout,
      idleTimeout,
    ].any((v) => v <= Duration.zero)) {
      throw const ApiException(ApiErrorType.configuration, '网络超时必须大于零。');
    }
  }

  factory ApiNetworkOptions.fromJson(Map<String, dynamic> json) =>
      ApiNetworkOptions(
        connectTimeout: Duration(milliseconds: json['connectTimeoutMs'] as int),
        sendTimeout: Duration(milliseconds: json['sendTimeoutMs'] as int),
        receiveTimeout: Duration(milliseconds: json['receiveTimeoutMs'] as int),
        idleTimeout: Duration(milliseconds: json['idleTimeoutMs'] as int),
      )..validate();

  Map<String, dynamic> toJson() => {
    'connectTimeoutMs': connectTimeout.inMilliseconds,
    'sendTimeoutMs': sendTimeout.inMilliseconds,
    'receiveTimeoutMs': receiveTimeout.inMilliseconds,
    'idleTimeoutMs': idleTimeout.inMilliseconds,
  };
}

/// 运行时快照，不是持久化文档；模型由每次 ChatRequest 明确指定。
class ApiConfig {
  const ApiConfig({
    required this.id,
    required this.adapterType,
    required this.apiKey,
    required this.baseUrl,
    this.network = const ApiNetworkOptions(),
  });
  final String id;
  final ApiAdapterType adapterType;
  final String apiKey;
  final String baseUrl;
  final ApiNetworkOptions network;
  String get effectiveBaseUrl => baseUrl.replaceFirst(RegExp(r'/+$'), '');
  Duration get connectTimeout => network.connectTimeout;
  Duration get sendTimeout => network.sendTimeout;
  Duration get receiveTimeout => network.receiveTimeout;
  Duration get idleTimeout => network.idleTimeout;

  static void validateBaseUrl(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const ApiException(
        ApiErrorType.configuration,
        '基础地址无效，请填写包含版本前缀的 HTTP(S) 地址。',
      );
    }
  }

  void validate() {
    if (id.trim().isEmpty || apiKey.trim().isEmpty) {
      throw const ApiException(ApiErrorType.configuration, '请配置服务商 API Key。');
    }
    validateBaseUrl(baseUrl);
    network.validate();
  }

  bool sameConnection(ApiConfig other) =>
      id == other.id &&
      adapterType == other.adapterType &&
      apiKey == other.apiKey &&
      effectiveBaseUrl == other.effectiveBaseUrl &&
      connectTimeout == other.connectTimeout &&
      sendTimeout == other.sendTimeout &&
      receiveTimeout == other.receiveTimeout &&
      idleTimeout == other.idleTimeout;

  @override
  String toString() => 'ApiConfig(id: $id, adapterType: ${adapterType.name})';
}
