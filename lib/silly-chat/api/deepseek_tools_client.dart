import 'dart:async';

import 'package:dio/dio.dart';

import 'api_config.dart';
import '../models/external_api_settings.dart';

/// 联网服务的失败类型，code 直接作为工具错误码返回给模型。
class ExternalApiException implements Exception {
  const ExternalApiException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => 'ExternalApiException($code): $message';
}

class SearchResult {
  const SearchResult({
    required this.title,
    required this.url,
    required this.summary,
    this.publishedAt,
    this.siteName,
    this.score,
  });

  final String title;
  final String url;
  final String summary;
  final String? publishedAt;
  final String? siteName;
  final double? score;

  /// 只保留模型需要判断的字段，展示用图标等一律不返回。
  Map<String, dynamic> toJson() => {
    'title': title,
    'url': url,
    'summary': summary,
    if (publishedAt != null) 'publishedAt': publishedAt,
    if (siteName != null) 'siteName': siteName,
    if (score != null) 'score': score,
  };

  factory SearchResult.fromJson(Map<String, dynamic> json) => SearchResult(
    title: json['title'] is String ? json['title'] as String : '',
    url: json['url'] is String ? json['url'] as String : '',
    summary: switch (json) {
      {'summary': final String summary} when summary.trim().isNotEmpty =>
        summary,
      {'snippet': final String snippet} => snippet,
      _ => '',
    },
    publishedAt: json['date'] is String ? json['date'] as String : null,
    siteName: json['site_name'] is String ? json['site_name'] as String : null,
    score:
        json['rerank_score'] is num
            ? (json['rerank_score'] as num).toDouble()
            : null,
  );
}

class FetchedPage {
  const FetchedPage({
    required this.url,
    required this.title,
    required this.content,
  });

  final String url;
  final String title;
  final String content;
}

/// DeepSeek 的独立 Search / Fetch 接口，供助手按需联网。
///
/// 与服务端联网工具不同，这里由客户端执行，任何服务商的模型都能用。
class DeepSeekToolsClient {
  DeepSeekToolsClient({
    required this.apiKey,
    ApiNetworkOptions? network,
    Dio? dio,
  }) : network = network ?? const ApiNetworkOptions(),
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout:
                   (network ?? const ApiNetworkOptions()).connectTimeout,
             ),
           );

  final String apiKey;
  final ApiNetworkOptions network;
  final Dio _dio;

  /// 联网请求只在一次工具调用内完成，不沿用聊天接口的 5 分钟等待。
  static const _requestTimeout = Duration(seconds: 30);
  static const _retryDelay = Duration(seconds: 1);

  String get _baseUrl => ExternalApiProvider.deepseek.baseUrl;

  Future<List<SearchResult>> search(
    String query, {
    int count = 5,
    String? originQuestion,
    bool Function()? isCancelled,
  }) async {
    final data = await _post('/v1/tools/search', {
      'query': query,
      'count': count,
      if (originQuestion != null && originQuestion.trim().isNotEmpty)
        'ori_question': originQuestion.trim(),
    }, isCancelled: isCancelled);
    final results = data['results'];
    if (results is! List) {
      throw const ExternalApiException('upstream_error', '搜索返回格式异常');
    }
    return [
      for (final item in results)
        if (item is Map<String, dynamic>)
          if ((item['url'] is String) && (item['url'] as String).isNotEmpty)
            SearchResult.fromJson(item),
    ];
  }

  Future<FetchedPage> fetch(String url, {bool Function()? isCancelled}) async {
    final data = await _post('/v1/tools/fetch', {
      'url': url,
    }, isCancelled: isCancelled);
    final content = data['content'];
    if (content is! String || content.trim().isEmpty) {
      throw const ExternalApiException('fetch_unavailable', '未能获取网页正文');
    }
    return FetchedPage(
      url: url,
      title: data['title'] is String ? data['title'] as String : '',
      content: content,
    );
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body, {
    bool Function()? isCancelled,
  }) async {
    for (var attempt = 0; ; attempt++) {
      if (isCancelled?.call() == true) {
        throw const ExternalApiException('cancelled', '工具调用已停止');
      }
      final cancel = CancelToken();
      // Dio 没有回调式取消，这里轮询停止标记，避免停不下来。
      final watcher =
          isCancelled == null
              ? null
              : Timer.periodic(const Duration(milliseconds: 250), (_) {
                if (isCancelled()) cancel.cancel('cancelled');
              });
      try {
        final response = await _dio.post<Map<String, dynamic>>(
          '$_baseUrl$path',
          data: body,
          cancelToken: cancel,
          options: Options(
            headers: {'Authorization': 'Bearer $apiKey'},
            contentType: Headers.jsonContentType,
            sendTimeout: _requestTimeout,
            receiveTimeout: _requestTimeout,
            validateStatus:
                (status) => status != null && status >= 200 && status < 300,
          ),
        );
        final data = response.data;
        if (data == null) {
          throw const ExternalApiException('upstream_error', '联网服务返回空响应');
        }
        return data;
      } on DioException catch (error) {
        if (CancelToken.isCancel(error)) {
          throw const ExternalApiException('cancelled', '工具调用已停止');
        }
        final status = error.response?.statusCode;
        // 失败请求不计费；只有可恢复的错误重试一次，避免放大限速。
        if (attempt == 0 && (status == null || _retryable(status))) {
          await Future<void>.delayed(_retryDelay);
          continue;
        }
        throw _mapError(error);
      } finally {
        watcher?.cancel();
      }
    }
  }

  static bool _retryable(int status) =>
      status == 408 || status == 429 || status >= 500;

  ExternalApiException _mapError(DioException error) {
    final status = error.response?.statusCode;
    final detail = _serverMessage(error.response?.data);
    return switch (status) {
      400 => ExternalApiException('invalid_arguments', detail ?? '联网请求参数不合法'),
      401 => const ExternalApiException(
        'unauthorized',
        'DeepSeek 密钥无效或已失效，请在联网服务设置中重新填写',
      ),
      402 => const ExternalApiException(
        'out_of_credit',
        'DeepSeek 账户余额不足，联网服务暂不可用',
      ),
      403 => ExternalApiException('fetch_blocked', detail ?? '该链接被站点或安全策略拒绝'),
      404 => ExternalApiException('fetch_unavailable', detail ?? '未能获取网页内容'),
      408 => const ExternalApiException('upstream_error', '联网服务响应超时'),
      413 => const ExternalApiException('invalid_arguments', '联网请求内容过大'),
      429 => const ExternalApiException('rate_limited', '联网请求过于频繁，请稍后再试'),
      504 => const ExternalApiException('upstream_error', '联网服务读取网页超时'),
      _ =>
        error.type == DioExceptionType.connectionTimeout ||
                error.type == DioExceptionType.connectionError
            ? const ExternalApiException('upstream_error', '无法连接联网服务，请检查网络')
            : const ExternalApiException('upstream_error', '联网服务暂时不可用'),
    };
  }

  static String? _serverMessage(Object? data) {
    if (data is Map && data['error'] is Map) {
      final message = (data['error'] as Map)['message'];
      if (message is String && message.trim().isNotEmpty) return message;
    }
    return null;
  }
}
