import 'dart:convert';

import '../api_config.dart';
import '../api_error.dart';
import '../chat_message.dart';
import '../chat_request.dart';
import '../chat_response.dart';
import '../model_descriptor.dart';
import '../sse_decoder.dart';

abstract class ProviderAdapter {
  ApiAdapterType get adapterType;
  String get generationPath;
  Map<String, dynamic> encode(ChatRequest request, String model);
  ResponseDecoder createDecoder();

  /// 余额查询地址；null 表示该服务商没有可用的余额接口。
  /// 路径不一定挂在基础地址下（MiniMax 的余额在 /v1 之外），由实现自行拼接。
  Uri? balanceUri(ApiConfig config) => null;

  void validate(ChatRequest request, ModelDescriptor model) {
    void invalid(String message) =>
        throw ApiException(ApiErrorType.configuration, message);
    void unsupported(String message) =>
        throw ApiException(ApiErrorType.unsupported, message);
    if (model.id.trim().isEmpty || request.messages.isEmpty)
      invalid('模型和上下文消息不能为空。');
    if (request.modelOverride != null && request.modelOverride!.id != model.id)
      invalid('模型能力覆盖的 ID 与请求模型不匹配。');
    if (request.maxOutputTokens != null &&
        (request.maxOutputTokens! <= 0 ||
            (model.maxOutputTokens != null &&
                request.maxOutputTokens! > model.maxOutputTokens!)))
      invalid('输出 token 上限超出模型允许范围。');
    final effort = request.reasoningEffort;
    if (effort != null &&
        (effort.isEmpty ||
            model.supportsReasoning == false ||
            (model.reasoningEfforts != null &&
                !model.reasoningEfforts!.contains(effort))))
      unsupported('模型不支持指定的推理档位。');
    if (request.tools.isNotEmpty && model.supportsTools == false)
      unsupported('模型不支持工具调用。');
    final names = <String>{};
    for (final tool in request.tools) {
      if (!RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(tool.name) ||
          !names.add(tool.name) ||
          tool.parameters['type'] != 'object')
        invalid('工具名称必须唯一且合法，参数必须使用 object JSON Schema。');
    }
    final choice = request.toolChoice;
    if (choice != null &&
        (request.tools.isEmpty ||
            (choice.mode == ToolChoiceMode.function &&
                !names.contains(choice.functionName))))
      invalid('工具选择策略未对应已定义的工具。');
    final calls = <String>{};
    final pending = <String>{};
    for (final message in request.messages) {
      if (message.parts.isEmpty) invalid('消息内容不能为空。');
      if (pending.isNotEmpty && message.role != ChatRole.tool)
        invalid('工具调用之后必须提供对应的工具结果。');
      for (final part in message.parts) {
        switch (part) {
          case ImagePart():
            if (model.supportsImages == false) unsupported('模型不支持图像输入。');
            final uri = Uri.tryParse(part.url);
            if (uri == null ||
                !['https', 'http', 'data'].contains(uri.scheme) ||
                (uri.scheme != 'data' &&
                    (uri.host.isEmpty || uri.userInfo.isNotEmpty)) ||
                (uri.scheme == 'data' &&
                    !RegExp(
                      r'^data:image/(jpeg|png|gif|webp);base64,[A-Za-z0-9+/]+={0,2}$',
                    ).hasMatch(part.url)))
              invalid('图像必须使用 HTTP(S) URL 或有效的图像 data URL。');
          case ToolCallPart():
            if (model.supportsTools == false) unsupported('模型不支持工具调用历史。');
            if (message.role != ChatRole.assistant ||
                !part.isComplete ||
                part.id.isEmpty ||
                part.name.isEmpty ||
                !calls.add(part.id))
              invalid('工具调用必须完整、属于助手消息且 ID 唯一。');
            validateToolArguments(part.arguments);
            pending.add(part.id);
          case ToolResultPart():
            if (message.role != ChatRole.tool || !pending.remove(part.callId))
              invalid('工具结果缺少对应的工具调用。');
          case ReasoningPart():
            if (message.role != ChatRole.assistant) invalid('推理内容只能属于助手消息。');
            if (part.replay != null && part.replay!.provider != adapterType)
              unsupported('推理回传数据不能跨服务商使用，请由调用方移除后重试。');
          case RefusalPart():
            if (message.role != ChatRole.assistant) invalid('拒绝内容只能属于助手消息。');
          case TextPart():
            if (message.role == ChatRole.tool)
              invalid('工具消息请使用 ToolResultPart。');
        }
      }
      if (message.role == ChatRole.tool &&
          message.parts.any((part) => part is! ToolResultPart))
        invalid('工具消息只能包含工具结果。');
    }
    if (pending.isNotEmpty) invalid('上下文中存在未提供结果的工具调用。');
  }

  List<ModelDescriptor> decodeModels(Map<String, dynamic> json) => [
    for (final entry in json['data'] as List)
      ModelDescriptor(id: (entry as Map)['id'] as String),
  ];

  AccountBalance decodeBalance(Map<String, dynamic> json) =>
      throw const ApiException(ApiErrorType.unsupported, '服务商不支持余额查询。');
}

abstract class ResponseDecoder {
  bool done = false;
  String? responseId;
  String? model;
  TokenUsage? usage;
  FinishReason? finishReason;
  String? rawFinishReason;
  ChatMessage get message;
  List<ChatEvent> add(SseEvent event);
  List<ChatEvent> decodeResponse(Map<String, dynamic> json);
}

class BalanceEntry {
  final String currency;
  final String total;
  final String granted;
  final String toppedUp;
  const BalanceEntry({
    required this.currency,
    required this.total,
    required this.granted,
    required this.toppedUp,
  });
}

class AccountBalance {
  final bool available;
  final List<BalanceEntry> entries;
  AccountBalance({required this.available, required List<BalanceEntry> entries})
    : entries = List.unmodifiable(entries);
}

/// 余额字段有的返回字符串、有的返回数字；非法或缺失值返回 null。
double? parseAmount(Object? value) => switch (value) {
  num() => value.toDouble(),
  String() => double.tryParse(value),
  _ => null,
};

/// 金额统一保留两位小数；缺失按 0 处理，避免界面出现 null 或空串。
String formatAmount(Object? value) =>
    (parseAmount(value) ?? 0).toStringAsFixed(2);

Map<String, dynamic> decodeObject(String data) {
  final json = jsonDecode(data);
  if (json is! Map<String, dynamic>)
    throw const FormatException('Expected a JSON object');
  return json;
}

void validateToolArguments(String arguments) {
  try {
    if (jsonDecode(arguments) is! Map<String, dynamic>)
      throw const FormatException();
  } on FormatException {
    throw const ApiException(ApiErrorType.protocol, '工具调用参数不是完整的 JSON 对象。');
  }
}

ApiException providerError(
  Map<String, dynamic> error, {
  int? statusCode,
  String? requestId,
  Duration? retryAfter,
}) {
  final code = error['code']?.toString() ?? error['type']?.toString();
  final type = switch (statusCode) {
    401 => ApiErrorType.authentication,
    403 => ApiErrorType.permission,
    402 => ApiErrorType.quota,
    429 when code == 'insufficient_quota' => ApiErrorType.quota,
    429 => ApiErrorType.rateLimit,
    408 || 504 => ApiErrorType.timeout,
    int value when value >= 500 => ApiErrorType.server,
    int value when value >= 400 => ApiErrorType.invalidRequest,
    _ => switch (code) {
      'invalid_api_key' ||
      'authentication_error' => ApiErrorType.authentication,
      'rate_limit_exceeded' => ApiErrorType.rateLimit,
      'insufficient_quota' => ApiErrorType.quota,
      'invalid_request_error' => ApiErrorType.invalidRequest,
      _ => ApiErrorType.server,
    },
  };
  return ApiException(
    type,
    error['message'] is String ? error['message'] as String : '服务商返回错误。',
    statusCode: statusCode,
    providerCode: code,
    requestId: requestId,
    retryAfter: retryAfter,
  );
}
