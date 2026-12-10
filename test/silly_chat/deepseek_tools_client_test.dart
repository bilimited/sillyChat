import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_example/silly-chat/api/deepseek_tools_client.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, int status) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

Dio _dio(_FakeAdapter adapter) => Dio()..httpClientAdapter = adapter;

void main() {
  test('搜索带上密钥，只保留模型需要的字段', () async {
    final adapter = _FakeAdapter(
      (_) => _json({
        'results': [
          {
            'title': 'DeepSeek V4 发布',
            'url': 'https://example.com/a',
            'summary': '长摘要',
            'snippet': '短摘要',
            'date': '2026-06-01T00:00:00+00:00',
            'site_name': 'Example',
            'site_icon': 'https://example.com/favicon.ico',
            'rerank_score': 2.4,
            'authority': 3,
          },
          {'title': '缺少链接的条目', 'summary': '应被跳过'},
        ],
      }, 200),
    );
    final client = DeepSeekToolsClient(
      apiKey: 'sk-test',
      dio: _dio(adapter),
    );

    final hits = await client.search('关键词', count: 3);

    expect(hits, hasLength(1));
    expect(hits.single.title, 'DeepSeek V4 发布');
    expect(hits.single.summary, '长摘要');
    expect(hits.single.score, 2.4);
    final request = adapter.requests.single;
    expect(request.uri.toString(), 'https://api.deepseek.com/v1/tools/search');
    expect(request.headers['Authorization'], 'Bearer sk-test');
    expect(request.data, {'query': '关键词', 'count': 3});
  });

  test('没有摘要时退回 snippet', () async {
    final adapter = _FakeAdapter(
      (_) => _json({
        'results': [
          {'title': 'T', 'url': 'https://example.com', 'snippet': '短摘要'},
        ],
      }, 200),
    );
    final client = DeepSeekToolsClient(apiKey: 'k', dio: _dio(adapter));
    expect((await client.search('q')).single.summary, '短摘要');
  });

  test('401 直接失败，不重试', () async {
    final adapter = _FakeAdapter(
      (_) => _json({
        'error': {'message': 'Authentication Fails', 'type': 'auth_error'},
      }, 401),
    );
    final client = DeepSeekToolsClient(apiKey: 'bad', dio: _dio(adapter));

    await expectLater(
      client.search('q'),
      throwsA(
        isA<ExternalApiException>().having(
          (error) => error.code,
          'code',
          'unauthorized',
        ),
      ),
    );
    expect(adapter.requests, hasLength(1));
  });

  test('429 重试一次后仍失败才报错', () async {
    final adapter = _FakeAdapter(
      (_) => _json({
        'error': {'message': 'rate limited', 'type': 'rate_limit_error'},
      }, 429),
    );
    final client = DeepSeekToolsClient(apiKey: 'k', dio: _dio(adapter));

    await expectLater(
      client.search('q'),
      throwsA(
        isA<ExternalApiException>().having(
          (error) => error.code,
          'code',
          'rate_limited',
        ),
      ),
    );
    expect(adapter.requests, hasLength(2));
  });

  test('读取网页返回标题与 Markdown 正文', () async {
    final adapter = _FakeAdapter(
      (_) => _json({
        'title': '示例文章',
        'content': '# 示例文章\n\n正文',
      }, 200),
    );
    final client = DeepSeekToolsClient(apiKey: 'k', dio: _dio(adapter));

    final page = await client.fetch('https://example.com/article');

    expect(page.title, '示例文章');
    expect(page.content, contains('正文'));
    expect(adapter.requests.single.uri.toString(),
        'https://api.deepseek.com/v1/tools/fetch');
    expect(adapter.requests.single.data, {
      'url': 'https://example.com/article',
    });
  });

  test('正文为空按抓取失败处理', () async {
    final adapter = _FakeAdapter(
      (_) => _json({'title': '', 'content': '  '}, 200),
    );
    final client = DeepSeekToolsClient(apiKey: 'k', dio: _dio(adapter));

    await expectLater(
      client.fetch('https://example.com/empty'),
      throwsA(
        isA<ExternalApiException>().having(
          (error) => error.code,
          'code',
          'fetch_unavailable',
        ),
      ),
    );
  });
}
