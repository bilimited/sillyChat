import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class ComfyException implements Exception {
  const ComfyException(this.code, this.message, {this.promptId, this.details});
  final String code;
  final String message;
  final String? promptId;
  final Object? details;
  @override
  String toString() => message;
}

class ComfyImageFile {
  const ComfyImageFile(this.filename, this.subfolder, this.type);
  final String filename, subfolder, type;
  Map<String, String> toJson() => {
    'filename': filename,
    'subfolder': subfolder,
    'type': type,
  };
}

class ComfyProgress {
  const ComfyProgress({
    this.promptId,
    this.nodeId,
    this.value,
    this.max,
    this.connected,
    this.executing = false,
  });
  final String? promptId, nodeId;
  final int? value, max;
  final bool? connected;
  final bool executing;
}

/// HTTP 轮询与页面生命周期无关。仅查询可重试，提交始终只发送一次。
class ComfyClient {
  ComfyClient(
    String baseUrl, {
    http.Client? httpClient,
    this.requestTimeout = const Duration(seconds: 30),
    this.pollInterval = const Duration(seconds: 1),
    this.executionTimeout = const Duration(minutes: 30),
    this.enableProgress = true,
    Future<WebSocket> Function(Uri)? connectSocket,
  }) : _base = Uri.parse('${baseUrl.replaceFirst(RegExp(r'/+$'), '')}/'),
       _http = httpClient ?? http.Client(),
       _connectSocket =
           connectSocket ?? ((uri) => WebSocket.connect(uri.toString()));
  final Uri _base;
  final http.Client _http;
  final Duration requestTimeout, pollInterval, executionTimeout;
  final bool enableProgress;
  final Future<WebSocket> Function(Uri) _connectSocket;
  WebSocket? _socket;
  Timer? _reconnect;
  bool _closed = false;
  void close() {
    _closed = true;
    _reconnect?.cancel();
    _socket?.close();
    _http.close();
  }

  /// 进度连接失败不影响 HTTP 提交/查询；每个执行使用独立 clientId。
  Future<void> watchProgress(
    String clientId,
    void Function(ComfyProgress) onProgress,
  ) async {
    if (!enableProgress || _closed) return;
    void lost() {
      if (_closed) return;
      onProgress(const ComfyProgress(connected: false));
      _reconnect?.cancel();
      _reconnect = Timer(const Duration(seconds: 2), () {
        watchProgress(clientId, onProgress);
      });
    }

    try {
      final uri = _uri('ws', {'clientId': clientId});
      final connecting = _connectSocket(
        uri.replace(scheme: uri.scheme == 'https' ? 'wss' : 'ws'),
      );
      // 超时后到达的连接也释放，防止后台遗留连接。
      var expired = false;
      connecting.then((socket) {
        if (expired || _closed) socket.close();
      }, onError: (Object _) {});
      WebSocket socket;
      try {
        socket = await connecting.timeout(const Duration(seconds: 2));
      } catch (_) {
        expired = true;
        rethrow;
      }
      if (_closed) {
        socket.close();
        return;
      }
      _socket = socket;
      onProgress(const ComfyProgress(connected: true));
      socket.listen(
        (raw) {
          if (_closed || raw is! String) return;
          try {
            final message = jsonDecode(raw);
            final data = message['data'];
            if (data is! Map || data['prompt_id'] is! String) return;
            final kind = message['type'];
            if (kind != 'executing' && kind != 'progress') return;
            final value = data['value'], max = data['max'];
            onProgress(
              ComfyProgress(
                promptId: data['prompt_id'],
                nodeId: data['node']?.toString(),
                executing: kind == 'executing',
                value:
                    kind == 'progress' && value is int && max is int && max > 0
                        ? value.clamp(0, max)
                        : null,
                max: kind == 'progress' && max is int && max > 0 ? max : null,
              ),
            );
          } catch (_) {
            /* 未识别事件不影响结果查询。 */
          }
        },
        onError: (Object _) {
          socket.close();
          lost();
        },
        onDone: lost,
        cancelOnError: true,
      );
    } catch (_) {
      lost();
    }
  }

  Uri _uri(String route, [Map<String, String>? query]) =>
      _base.resolve(route).replace(queryParameters: query);

  Future<Map<String, dynamic>> _json(
    http.BaseRequest request, {
    bool submitting = false,
  }) async {
    try {
      final streamed = await _http.send(request).timeout(requestTimeout);
      final response = await http.Response.fromStream(
        streamed,
      ).timeout(requestTimeout);
      if (response.statusCode >= 500)
        throw ComfyException(
          submitting ? 'submission_uncertain' : 'connection_error',
          submitting ? '后端响应异常，提交结果未确认，请检查队列' : '后端暂时不可用',
        );
      Map<String, dynamic> body;
      try {
        body =
            jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      } catch (_) {
        throw const ComfyException('protocol_error', '服务返回了无法识别的响应');
      }
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          body['error'] != null) {
        throw ComfyException(
          'backend_rejected',
          'ComfyUI 拒绝请求，请检查节点和参数${body['node_errors'] is Map ? '：${(body['node_errors'] as Map).keys.join(', ')}' : ''}',
          details: body,
        );
      }
      return body;
    } on ComfyException catch (error) {
      if (submitting && error.code == 'protocol_error')
        throw const ComfyException(
          'submission_uncertain',
          '提交响应无法确认，请检查后端队列，勿直接重试',
        );
      rethrow;
    } catch (_) {
      throw ComfyException(
        submitting ? 'submission_uncertain' : 'connection_error',
        submitting ? '提交结果未确认，请检查后端队列，勿直接重试' : '无法连接 ComfyUI 服务',
      );
    }
  }

  Future<String> upload(Uint8List bytes, String filename) async {
    final request =
        http.MultipartRequest('POST', _uri('upload/image'))
          ..fields['type'] = 'input'
          ..fields['overwrite'] = 'false'
          ..files.add(
            http.MultipartFile.fromBytes('image', bytes, filename: filename),
          );
    final result = await _json(request);
    if (result['name'] is! String || result['name'].isEmpty)
      throw const ComfyException('protocol_error', '上传响应缺少图片名称');
    final folder = result['subfolder'] as String? ?? '';
    return '${folder.isEmpty ? '' : '$folder/'}${result['name']}';
  }

  Future<String> submit(Map<String, dynamic> graph, String clientId) async {
    final request =
        http.Request('POST', _uri('prompt'))
          ..headers['Content-Type'] = 'application/json'
          ..body = jsonEncode({'prompt': graph, 'client_id': clientId});
    final body = await _json(request, submitting: true);
    if (body['prompt_id'] is! String || body['prompt_id'].isEmpty)
      throw const ComfyException(
        'submission_uncertain',
        '提交响应缺少 prompt_id，请检查后端队列',
      );
    // 部分输出校验失败也可能接受其余输出。必须保留已知 ID，不能报告完整成功。
    if (body['node_errors'] is Map && (body['node_errors'] as Map).isNotEmpty) {
      throw ComfyException(
        'backend_rejected',
        '部分节点校验失败，请检查后端任务',
        promptId: body['prompt_id'],
        details: body['node_errors'],
      );
    }
    return body['prompt_id'] as String;
  }

  Future<List<ComfyImageFile>> waitForImages(
    String promptId,
    String outputNodeId, {
    bool Function()? isCancelled,
    void Function(String)? onPhase,
  }) async {
    final clock = Stopwatch()..start();
    while (clock.elapsed < executionTimeout) {
      if (isCancelled?.call() == true)
        throw ComfyException(
          'pending',
          '已停止本地等待；后端任务可能继续执行',
          promptId: promptId,
        );
      try {
        final history = await _json(
          http.Request('GET', _uri('history/${Uri.encodeComponent(promptId)}')),
        );
        final entry = history[promptId];
        if (entry is Map) {
          final status = entry['status'];
          if (status is Map && status['status_str'] == 'error') {
            throw ComfyException(
              'generation_failed',
              'ComfyUI 生成失败',
              promptId: promptId,
              details: status['messages'],
            );
          }
          if (status is Map && status['completed'] == true) {
            final outputs = entry['outputs'];
            final node = outputs is Map ? outputs[outputNodeId] : null;
            final images = node is Map ? node['images'] : null;
            if (images is! List || images.isEmpty)
              throw ComfyException(
                'missing_output',
                '指定输出节点没有返回图片文件',
                promptId: promptId,
              );
            if (images.length > 16)
              throw ComfyException(
                'too_many_outputs',
                '单次最多接收 16 张结果图片',
                promptId: promptId,
              );
            return images.map((image) {
              if (image is! Map ||
                  image['filename'] is! String ||
                  image['filename'].isEmpty)
                throw ComfyException(
                  'protocol_error',
                  '输出图片引用无效',
                  promptId: promptId,
                );
              return ComfyImageFile(
                image['filename'] as String,
                image['subfolder'] as String? ?? '',
                image['type'] as String? ?? 'output',
              );
            }).toList();
          }
        }
        final queue = await _json(http.Request('GET', _uri('queue')));
        bool contains(String key) =>
            queue[key] is List &&
            (queue[key] as List).any(
              (item) => item is List && item.length > 1 && item[1] == promptId,
            );
        onPhase?.call(
          contains('queue_running')
              ? 'running'
              : contains('queue_pending')
              ? 'queued'
              : 'reconciling',
        );
      } on ComfyException catch (error) {
        if (error.code != 'connection_error') {
          throw ComfyException(
            error.code,
            error.message,
            promptId: promptId,
            details: error.details,
          );
        }
        onPhase?.call('reconnecting');
      }
      await Future<void>.delayed(pollInterval);
    }
    throw ComfyException(
      'pending',
      '等待超时，任务结果待确认；请检查后端历史，勿直接重复提交',
      promptId: promptId,
    );
  }

  Future<Uint8List> download(
    ComfyImageFile image, {
    required int maxBytes,
  }) async {
    try {
      final response = await _http
          .send(http.Request('GET', _uri('view', image.toJson())))
          .timeout(requestTimeout);
      if (response.statusCode != 200 ||
          (response.contentLength ?? 0) > maxBytes)
        throw const ComfyException('download_failed', '结果图片下载失败或超过大小限制');
      final builder = BytesBuilder(copy: false);
      await for (final bytes in response.stream.timeout(requestTimeout)) {
        if (builder.length + bytes.length > maxBytes)
          throw const ComfyException('download_failed', '结果图片超过大小限制');
        builder.add(bytes);
      }
      return builder.takeBytes();
    } on ComfyException {
      rethrow;
    } catch (_) {
      throw const ComfyException('download_failed', '结果图片下载失败');
    }
  }
}
