import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'adapters/deepseek_adapter.dart';
import 'adapters/kimi_adapter.dart';
import 'adapters/minimax_adapter.dart';
import 'adapters/openai_adapter.dart';
import 'adapters/openai_chat_completions_adapter.dart';
import 'adapters/provider_adapter.dart';
import 'adapters/zhipu_adapter.dart';
import 'api_config.dart';
import 'api_error.dart';
import 'chat_message.dart';
import 'chat_request.dart';
import 'chat_response.dart';
import 'model_descriptor.dart';
import 'sse_decoder.dart';

class ApiCancellation {
  final _listeners = <void Function()>{};
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in _listeners.toList()) {
      listener();
    }
    _listeners.clear();
  }

  void _listen(void Function() listener) {
    if (_cancelled) {
      listener();
    } else {
      _listeners.add(listener);
    }
  }

  void _unlisten(void Function() listener) => _listeners.remove(listener);
}

/// Subscribe immediately for live events. Events are broadcast without replay;
/// result always resolves, including cancellation/failure, after cleanup.
class ChatHandle {
  final String id;
  final _token = CancelToken();
  final _result = Completer<ChatResult>();
  late final StreamController<ChatEvent> _events;
  RequestState _state = RequestState.preparing;
  bool _cancelRequested = false;

  ChatHandle._(this.id) {
    _events = StreamController<ChatEvent>.broadcast(onCancel: cancel);
  }
  RequestState get state => _state;
  Stream<ChatEvent> get events => _events.stream;
  Future<ChatResult> get result => _result.future;
  void cancel() {
    if (_result.isCompleted || _cancelRequested) return;
    _cancelRequested = true;
    _token.cancel();
  }

  void _transition(RequestState state) {
    _state = state;
    _events.add(ChatStateChanged(state));
  }

  void _finish(ChatResult result) {
    _state = result.state;
    _events.add(ChatFinished(result));
    // A paused listener must not delay resource cleanup or result completion.
    unawaited(_events.close());
    _result.complete(result);
  }
}

class ConnectionCheck {
  final Duration elapsed;
  final ChatResult result;
  const ConnectionCheck(this.elapsed, this.result);
  bool get succeeded => result.state == RequestState.completed;
}

/// Owns one connection configuration and a reusable HTTP pool. No UI, global
/// settings, message preprocessing, tool execution, logging or automatic retry.
class ApiClient {
  final ApiConfig config;
  final Dio _dio;
  final ProviderAdapter _adapter;
  final _active = <CancelToken>{};
  final _handles = <ChatHandle>{};
  final _operations = <Completer<void>>{};
  final _discovered = <String, ModelDescriptor>{};
  bool _closed = false;
  bool _retiring = false;
  Future<void>? _closing;
  static int _nextRequestId = 0;

  /// An injected Dio is owned and closed by this client, too.
  ApiClient(this.config, {Dio? dio})
    : _dio = dio ?? _createDio(config),
      _adapter = switch (config.adapterType) {
        ApiAdapterType.openaiResponses => OpenAiAdapter(),
        ApiAdapterType.deepseek => DeepSeekAdapter(),
        ApiAdapterType.openaiChatCompletions => OpenAiChatCompletionsAdapter(),
        ApiAdapterType.zhipu => ZhipuAdapter(),
        ApiAdapterType.minimax => MinimaxAdapter(),
        ApiAdapterType.kimi => KimiAdapter(),
      } {
    config.validate();
    _dio.options.connectTimeout = config.connectTimeout;
  }

  static Dio _createDio(ApiConfig config) {
    config.validate();
    return Dio()
      ..httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () => HttpClient()..idleTimeout = config.idleTimeout,
      );
  }

  bool get isClosed => _closed;
  int get activeRequestCount => _active.length;

  ModelDescriptor model(String id, {ModelDescriptor? override}) {
    var result = ModelDescriptor(id: id);
    if (_discovered[id] != null) result = result.overlay(_discovered[id]!);
    if (override != null) {
      if (override.id != id)
        throw const ApiException(ApiErrorType.configuration, '模型能力覆盖的 ID 不匹配。');
      result = result.overlay(override);
    }
    return result;
  }

  ChatHandle generate(ChatRequest request) {
    _ensureOpen();
    final handle = ChatHandle._('${config.id}:${++_nextRequestId}');
    _handles.add(handle);
    _active.add(handle._token);
    scheduleMicrotask(() => _generate(handle, request));
    return handle;
  }

  Future<void> _generate(ChatHandle handle, ChatRequest request) async {
    final decoder = _adapter.createDecoder();
    var modelId = request.model ?? '';
    String? requestId;
    ApiException? error;
    var state = RequestState.completed;
    try {
      handle._transition(RequestState.preparing);
      _checkCancelled(handle._token);
      _adapter.validate(
        request,
        model(modelId, override: request.modelOverride),
      );
      final body = _adapter.encode(request, modelId);
      handle._transition(RequestState.connecting);
      final response = await _send(
        _adapter.generationPath,
        handle._token,
        body: body,
      );
      requestId = _requestId(response);
      handle._transition(RequestState.receiving);
      final bytes = response.data!.stream.timeout(config.receiveTimeout);
      if (request.stream) {
        final contentType =
            response.headers.value(Headers.contentTypeHeader) ?? '';
        if (!contentType.toLowerCase().startsWith('text/event-stream')) {
          throw const ApiException(
            ApiErrorType.protocol,
            '流式请求未返回 text/event-stream。',
          );
        }
        await for (final event in decodeSse(bytes)) {
          _checkCancelled(handle._token);
          for (final update in decoder.add(event)) {
            handle._events.add(update);
          }
          if (decoder.done) break;
        }
      } else {
        final json = decodeObject(await utf8.decoder.bind(bytes).join());
        for (final update in decoder.decodeResponse(json)) {
          handle._events.add(update);
        }
      }
      _checkCancelled(handle._token);
      if (!decoder.done)
        throw const ApiException(ApiErrorType.protocol, '响应流意外断开，未收到完整结束标记。');
    } catch (exception) {
      error = _normalize(exception).withRequestId(requestId);
      requestId ??= error.requestId;
      state =
          handle._cancelRequested || error.type == ApiErrorType.cancelled
              ? RequestState.cancelled
              : RequestState.failed;
      if (state == RequestState.cancelled) {
        error = ApiException(
          ApiErrorType.cancelled,
          '请求已取消。',
          requestId: requestId,
        );
      }
    } finally {
      // Dio's response pump may still be reading after an SSE terminal event.
      // Cancelling this request also stops that pump and its receive timer.
      if (!handle._token.isCancelled) handle._token.cancel();
      _active.remove(handle._token);
      _handles.remove(handle);
    }
    modelId = decoder.model ?? modelId;
    var message = decoder.message;
    if (state != RequestState.completed) {
      message = ChatMessage(
        role: ChatRole.assistant,
        parts: [
          for (final part in message.parts)
            part is ToolCallPart
                ? ToolCallPart(
                  id: part.id,
                  name: part.name,
                  arguments: part.arguments,
                  isComplete: false,
                )
                : part,
        ],
      );
    }
    handle._finish(
      ChatResult(
        state: state,
        message: message,
        model: modelId,
        responseId: decoder.responseId,
        requestId: requestId,
        finishReason: decoder.finishReason,
        rawFinishReason: decoder.rawFinishReason,
        usage: decoder.usage,
        error: error,
      ),
    );
  }

  Future<List<ModelDescriptor>> listModels({ApiCancellation? cancellation}) =>
      _operation(cancellation, (token) async {
        final json = await _getJson('/models', token);
        final models = _adapter.decodeModels(json);
        if (models.any((entry) => entry.id.trim().isEmpty))
          throw const FormatException('Invalid model ID');
        _discovered
          ..clear()
          ..addEntries(models.map((entry) => MapEntry(entry.id, entry)));
        return List.unmodifiable(models.map((entry) => model(entry.id)));
      });

  Future<AccountBalance> fetchBalance({ApiCancellation? cancellation}) =>
      _operation(cancellation, (token) async {
        final uri = _adapter.balanceUri(config);
        if (uri == null)
          throw const ApiException(ApiErrorType.unsupported, '该服务商不提供余额查询。');
        return _adapter.decodeBalance(await _getJsonUri(uri, token));
      });

  Future<ConnectionCheck> testConnection({
    required String model,
    ModelDescriptor? modelOverride,
    ApiCancellation? cancellation,
  }) async {
    final watch = Stopwatch()..start();
    final handle = generate(
      ChatRequest(
        messages: [ChatMessage.text(ChatRole.user, 'Reply OK.')],
        model: model,
        modelOverride: modelOverride,
        maxOutputTokens: 64,
        stream: false,
        reasoningEffort:
            config.adapterType == ApiAdapterType.deepseek ? 'none' : null,
      ),
    );
    void cancel() => handle.cancel();
    cancellation?._listen(cancel);
    try {
      final result = await handle.result;
      return ConnectionCheck(watch.elapsed, result);
    } finally {
      cancellation?._unlisten(cancel);
    }
  }

  Future<T> _operation<T>(
    ApiCancellation? cancellation,
    Future<T> Function(CancelToken token) action,
  ) async {
    _ensureOpen();
    // Use a fresh internal token even when callers reuse their cancellation.
    final token = CancelToken();
    final ended = Completer<void>();
    _operations.add(ended);
    void cancel() {
      if (!token.isCancelled) token.cancel();
    }

    cancellation?._listen(cancel);
    _active.add(token);
    try {
      _checkCancelled(token);
      final result = await action(token);
      _checkCancelled(token);
      return result;
    } catch (exception) {
      _checkCancelled(token);
      throw _normalize(exception);
    } finally {
      cancellation?._unlisten(cancel);
      ended.complete();
      _operations.remove(ended);
      if (!token.isCancelled) token.cancel();
      _active.remove(token);
    }
  }

  Future<Map<String, dynamic>> _getJson(String path, CancelToken token) =>
      _getJsonUri(Uri.parse('${config.effectiveBaseUrl}$path'), token);

  Future<Map<String, dynamic>> _getJsonUri(Uri uri, CancelToken token) async {
    final response = await _sendTo(uri, token);
    try {
      return decodeObject(
        await utf8.decoder
            .bind(response.data!.stream.timeout(config.receiveTimeout))
            .join(),
      );
    } catch (exception) {
      throw _normalize(exception).withRequestId(_requestId(response));
    }
  }

  Future<Response<ResponseBody>> _send(
    String path,
    CancelToken token, {
    Map<String, dynamic>? body,
  }) =>
      _sendTo(Uri.parse('${config.effectiveBaseUrl}$path'), token, body: body);

  Future<Response<ResponseBody>> _sendTo(
    Uri uri,
    CancelToken token, {
    Map<String, dynamic>? body,
  }) async {
    final response = await _dio.requestUri<ResponseBody>(
      uri,
      data: body,
      cancelToken: token,
      options: Options(
        method: body == null ? 'GET' : 'POST',
        responseType: ResponseType.stream,
        followRedirects: false,
        validateStatus: (_) => true,
        sendTimeout: config.sendTimeout,
        receiveTimeout: config.receiveTimeout,
        headers: {
          'Authorization': 'Bearer ${config.apiKey}',
          'Accept':
              body?['stream'] == true
                  ? 'text/event-stream'
                  : 'application/json',
        },
        contentType: Headers.jsonContentType,
        extra: {'sillyChatConnection': config.id},
      ),
    );
    if (response.data == null)
      throw const FormatException('Missing response body');
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) throw await _httpError(response);
    return response;
  }

  Future<ApiException> _httpError(Response<ResponseBody> response) async {
    Map<String, dynamic> detail = {};
    // Bound diagnostic payloads; proxies may return large HTML error pages.
    final bytes = <int>[];
    try {
      await for (final chunk in response.data!.stream.timeout(
        config.receiveTimeout,
      )) {
        final remaining = 65536 - bytes.length;
        bytes.addAll(chunk.take(remaining));
        if (bytes.length >= 65536) break;
      }
      final json = decodeObject(utf8.decode(bytes));
      final value = json['error'];
      if (value is Map<String, dynamic>) detail = value;
      if (value is String) detail = {'message': value};
    } catch (_) {
      // Preserve the known HTTP error even when its body is not JSON.
    }
    return _normalize(
      providerError(
        detail,
        statusCode: response.statusCode,
        requestId: _requestId(response),
        retryAfter: _retryAfter(response.headers.value('retry-after')),
      ),
    );
  }

  static String? _requestId(Response response) =>
      response.headers.value('x-request-id') ??
      response.headers.value('x-ds-request-id');

  static Duration? _retryAfter(String? value) {
    if (value == null) return null;
    final seconds = int.tryParse(value);
    if (seconds != null) return Duration(seconds: seconds < 0 ? 0 : seconds);
    try {
      final duration = HttpDate.parse(value).difference(DateTime.now().toUtc());
      return duration.isNegative ? Duration.zero : duration;
    } catch (_) {
      return null;
    }
  }

  ApiException _normalize(Object exception) {
    ApiException error;
    if (exception is ApiException) {
      error = exception;
    } else if (exception is DioException) {
      error = switch (exception.type) {
        DioExceptionType.cancel => const ApiException(
          ApiErrorType.cancelled,
          '请求已取消。',
        ),
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => const ApiException(
          ApiErrorType.timeout,
          '请求超时。',
        ),
        DioExceptionType.badCertificate || DioExceptionType.connectionError =>
          const ApiException(ApiErrorType.network, '无法建立安全连接，请检查网络和服务地址。'),
        _ => const ApiException(ApiErrorType.network, '网络请求失败。'),
      };
    } else if (exception is TimeoutException) {
      error = const ApiException(ApiErrorType.timeout, '等待响应数据超时。');
    } else if (exception is SocketException ||
        exception is HttpException ||
        exception is HandshakeException) {
      error = const ApiException(ApiErrorType.network, '网络连接中断。');
    } else {
      error = const ApiException(ApiErrorType.protocol, '服务商响应格式无效或不受支持。');
    }
    // Providers sometimes echo supplied credentials in error messages.
    return ApiException(
      error.type,
      error.message.replaceAll(config.apiKey, '[REDACTED]'),
      statusCode: error.statusCode,
      providerCode: error.providerCode?.replaceAll(config.apiKey, '[REDACTED]'),
      requestId: error.requestId?.replaceAll(config.apiKey, '[REDACTED]'),
      retryAfter: error.retryAfter,
    );
  }

  static void _checkCancelled(CancelToken token) {
    if (token.isCancelled)
      throw const ApiException(ApiErrorType.cancelled, '请求已取消。');
  }

  void _ensureOpen() {
    if (_closed || _retiring)
      throw const ApiException(ApiErrorType.configuration, '连接已关闭或已被替换。');
  }

  /// 配置替换后不接收新操作，让已有请求自然结束，再回收池。
  Future<void> retire() async {
    _retiring = true;
    await Future.wait([
      ..._handles.map((handle) => handle.result),
      ..._operations.map((operation) => operation.future),
    ]);
    await close();
  }

  /// Cancels generation and auxiliary requests before releasing the pool.
  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _closed = true;
    final pending = _handles.toList();
    final operations =
        _operations.map((operation) => operation.future).toList();
    for (final handle in pending) {
      handle.cancel();
    }
    for (final token in _active.toList()) {
      if (!token.isCancelled) token.cancel();
    }
    _dio.close(force: true);
    await Future.wait(pending.map((handle) => handle.result));
    await Future.wait(operations);
  }
}
