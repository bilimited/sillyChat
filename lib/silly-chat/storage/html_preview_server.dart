import 'dart:convert';
import 'dart:io';

import 'package:uuid/uuid.dart';

import '../repositories/workspace_repository.dart';

/// 每个预览有独立的回环地址；资源只能经工作空间受限接口读取。
/// 不暴露磁盘目录，也不提供写入接口。关闭页面时关闭服务器。
class HtmlPreviewServer {
  HtmlPreviewServer._(this._server, this.html, this._path, this._repository);

  final HttpServer _server;
  final String _token = const Uuid().v4();
  final String _path;
  final WorkspaceRepository? _repository;
  String html;

  Uri get uri => Uri(
    scheme: 'http',
    host: InternetAddress.loopbackIPv4.address,
    port: _server.port,
    pathSegments: [_token, ..._path.split('/')],
  );

  static Future<HtmlPreviewServer> start({
    required String html,
    String? workspacePath,
    WorkspaceRepository? repository,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final preview = HtmlPreviewServer._(
      server,
      html,
      workspacePath ?? 'index.html',
      repository,
    );
    server.listen(preview._serve);
    return preview;
  }

  Future<void> _serve(HttpRequest request) async {
    try {
      if (request.method != 'GET' && request.method != 'HEAD') {
        request.response.statusCode = HttpStatus.methodNotAllowed;
        return;
      }
      final segments = request.uri.pathSegments;
      if (segments.isEmpty ||
          segments.first != _token ||
          segments
              .skip(1)
              .any((part) => part.contains('/') || part.contains('\\'))) {
        request.response.statusCode = HttpStatus.notFound;
        return;
      }
      final path = segments.skip(1).join('/');
      final bytes =
          path == _path
              ? utf8.encode(html)
              : _repository == null
              ? null
              : (await _repository.readFile(path)).bytes;
      if (bytes == null) {
        request.response.statusCode = HttpStatus.notFound;
        return;
      }
      request.response.headers
        ..set(HttpHeaders.contentTypeHeader, contentType(path))
        ..set(HttpHeaders.cacheControlHeader, 'no-store')
        ..set('X-Content-Type-Options', 'nosniff')
        ..set(
          'Content-Security-Policy',
          "default-src 'self' data: blob: https:; script-src 'self' 'unsafe-inline' 'unsafe-eval' https:; style-src 'self' 'unsafe-inline' https:; object-src 'none'; frame-src 'none'; base-uri 'self'",
        );
      request.response.contentLength = bytes.length;
      if (request.method == 'GET') request.response.add(bytes);
    } catch (_) {
      // 路径非法、缺失或读取失败统一为资源失败，不泄露设备路径。
      request.response.statusCode = HttpStatus.notFound;
    } finally {
      await request.response.close();
    }
  }

  bool contains(Uri target) =>
      target.scheme == 'http' &&
      target.origin == uri.origin &&
      target.pathSegments.isNotEmpty &&
      target.pathSegments.first == _token;

  Future<void> close() => _server.close(force: true);

  static String contentType(String path) => switch (path
      .split('.')
      .last
      .toLowerCase()) {
    'html' || 'htm' => 'text/html; charset=utf-8',
    'css' => 'text/css; charset=utf-8',
    'js' || 'mjs' => 'text/javascript; charset=utf-8',
    'json' => 'application/json; charset=utf-8',
    'svg' => 'image/svg+xml',
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    'ico' => 'image/x-icon',
    'woff' => 'font/woff',
    'woff2' => 'font/woff2',
    'ttf' => 'font/ttf',
    _ => 'application/octet-stream',
  };
}
