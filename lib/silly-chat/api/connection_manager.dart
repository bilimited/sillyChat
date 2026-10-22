import 'dart:async';
import 'package:dio/dio.dart';
import 'api_client.dart';
import 'api_config.dart';
import 'api_error.dart';

/// 只管理按服务商 ID 隔离的连接池；用途和默认模型属于应用设置。
class ConnectionManager {
  ConnectionManager({
    List<ApiConfig> configs = const [],
    Dio Function(ApiConfig)? dioFactory,
  }) : _dioFactory = dioFactory {
    for (final config in configs) {
      config.validate();
      if (_configs.containsKey(config.id))
        throw const ApiException(ApiErrorType.configuration, '连接 ID 重复。');
      _configs[config.id] = config;
    }
  }
  final _configs = <String, ApiConfig>{};
  final _clients = <String, ApiClient>{};
  final _retired = <ApiClient>{};
  final Dio Function(ApiConfig)? _dioFactory;
  bool _closed = false;
  Future<void>? _closing;

  Future<void> register(ApiConfig config) async {
    _ensureOpen();
    config.validate();
    if (_configs[config.id]?.sameConnection(config) == true) return;
    _configs[config.id] = config;
    final previous = _clients.remove(config.id);
    if (previous != null) {
      _retired.add(previous);
      unawaited(
        previous.retire().whenComplete(() => _retired.remove(previous)),
      );
    }
  }

  /// 删除服务商或清除 Key 是显式撤销，取消该服务商的全部活动连接。
  Future<void> remove(String id) async {
    _ensureOpen();
    _configs.remove(id);
    final clients = [
      if (_clients.remove(id) case final client?) client,
      ..._retired.where((client) => client.config.id == id),
    ];
    await Future.wait(clients.map((client) => client.close()));
  }

  ApiClient client(String id) {
    _ensureOpen();
    final config = _configs[id];
    if (config == null)
      throw const ApiException(ApiErrorType.configuration, '未配置可用连接。');
    final current = _clients[id];
    if (current != null && !current.isClosed) return current;
    return _clients[id] = ApiClient(config, dio: _dioFactory?.call(config));
  }

  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _closed = true;
    final clients = {..._clients.values, ..._retired};
    _clients.clear();
    _configs.clear();
    await Future.wait(clients.map((client) => client.close()));
  }

  void _ensureOpen() {
    if (_closed)
      throw const ApiException(ApiErrorType.configuration, '连接管理器已关闭。');
  }
}
