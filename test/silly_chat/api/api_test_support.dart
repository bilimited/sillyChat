import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_example/silly-chat/api/api.dart';

class FakeAdapter implements HttpClientAdapter {
  final FutureOr<ResponseBody> Function(RequestOptions options) respond;
  final requests = <RequestOptions>[];
  bool closed = false;
  FakeAdapter(this.respond);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return await respond(options);
  }

  @override
  void close({bool force = false}) {
    closed = true;
  }
}

ApiConfig config([
  ApiAdapterType provider = ApiAdapterType.deepseek,
  Duration receiveTimeout = const Duration(seconds: 2),
]) => ApiConfig(
  id: provider.name,
  adapterType: provider,
  apiKey: 'test-secret-key',
  baseUrl:
      provider == ApiAdapterType.deepseek
          ? 'https://api.deepseek.com'
          : 'https://api.openai.com/v1',
  network: ApiNetworkOptions(receiveTimeout: receiveTimeout),
);

ApiClient fakeClient(FakeAdapter adapter, {ApiConfig? connection}) =>
    ApiClient(connection ?? config(), dio: Dio()..httpClientAdapter = adapter);

ChatRequest request({
  bool stream = true,
  List<ChatMessage>? messages,
  ModelDescriptor? modelOverride,
}) => ChatRequest(
  model: modelOverride?.id ?? 'deepseek-flash',
  messages: messages ?? [ChatMessage.text(ChatRole.user, 'Hello')],
  stream: stream,
  modelOverride: modelOverride,
);

ModelDescriptor testModel(String id) => ModelDescriptor(
  id: id,
  supportsImages: id != 'deepseek-v4-pro',
  supportsTools: true,
  supportsReasoning: id != 'gpt-4.1',
  maxOutputTokens: 393216,
  reasoningEfforts: ['none', 'low', 'high', 'max'],
);

String sse(Map<String, dynamic> json) => 'data: ${jsonEncode(json)}\n\n';

Map<String, dynamic> deepChunk({
  String? text,
  String? reasoning,
  List<Map<String, dynamic>>? calls,
  String? finish,
  Map<String, dynamic>? usage,
}) => {
  'id': 'deep-1',
  'model': 'deepseek-flash',
  'choices': [
    {
      'index': 0,
      'delta': {
        if (text != null) 'content': text,
        if (reasoning != null) 'reasoning_content': reasoning,
        if (calls != null) 'tool_calls': calls,
      },
      'finish_reason': finish,
    },
  ],
  if (usage != null) 'usage': usage,
};

Map<String, dynamic> deepResponse({
  String text = 'OK',
  String finish = 'stop',
}) => {
  'id': 'deep-1',
  'model': 'deepseek-flash',
  'choices': [
    {
      'index': 0,
      'message': {'role': 'assistant', 'content': text},
      'finish_reason': finish,
    },
  ],
};

ResponseBody jsonBody(
  Map<String, dynamic> json, {
  int status = 200,
  Map<String, List<String>> headers = const {},
}) => ResponseBody.fromString(
  jsonEncode(json),
  status,
  headers: {
    'content-type': ['application/json'],
    ...headers,
  },
);

ResponseBody sseBody(String data) => ResponseBody.fromString(
  data,
  200,
  headers: {
    'content-type': ['text/event-stream; charset=utf-8'],
  },
);

ResponseBody liveBody(StreamController<Uint8List> controller) => ResponseBody(
  controller.stream,
  200,
  headers: {
    'content-type': ['text/event-stream'],
  },
);

Uint8List wire(String text) => Uint8List.fromList(utf8.encode(text));

Map<String, dynamic> openResponse({
  String status = 'completed',
  List<Map<String, dynamic>>? output,
  String? reason,
}) => {
  'id': 'response-1',
  'model': 'gpt-4.1',
  'status': status,
  'output':
      output ??
      [
        {
          'type': 'message',
          'id': 'message-1',
          'role': 'assistant',
          'status': 'completed',
          'content': [
            {'type': 'output_text', 'text': 'Hello', 'annotations': []},
          ],
        },
      ],
  if (reason != null) 'incomplete_details': {'reason': reason},
  'usage': {
    'input_tokens': 10,
    'output_tokens': 2,
    'total_tokens': 12,
    'input_tokens_details': {'cached_tokens': 4},
    'output_tokens_details': {'reasoning_tokens': 0},
  },
};
