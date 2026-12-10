import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/deepseek_tools_client.dart';
import '../models/external_api_settings.dart';
import '../repositories/external_api_repository.dart';
import 'settings_notifier.dart';

final externalApiProvider =
    AsyncNotifierProvider<ExternalApiNotifier, ExternalApiState>(
      ExternalApiNotifier.new,
      retry: (_, __) => null,
    );

/// 联网工具的运行态：配置、是否已存密钥、密钥读取的问题。
class ExternalApiState {
  const ExternalApiState({
    required this.settings,
    required this.hasKey,
    this.issue,
  });

  final ExternalApiSettings settings;
  final bool hasKey;
  final String? issue;

  bool get usable => settings.enabled && hasKey;
}

class ExternalApiNotifier extends AsyncNotifier<ExternalApiState> {
  late Future<ExternalApiRepository> _repository;
  Future<void> _pending = Future<void>.value();

  @override
  Future<ExternalApiState> build() async {
    _repository = ref.watch(externalApiRepositoryProvider.future);
    final repository = await _repository;
    final settings = await repository.load();
    return _stateWithKey(settings, await _readHasKey(repository, settings));
  }

  /// 配置保存后才刷新密钥状态；密钥读取失败不阻断配置使用。
  Future<(bool, String?)> _readHasKey(
    ExternalApiRepository repository,
    ExternalApiSettings settings,
  ) async {
    final provider = settings.provider;
    if (provider == null) return (false, null);
    try {
      return (await repository.hasKey(provider), null);
    } catch (_) {
      return (false, '密钥读取失败，请重新保存密钥');
    }
  }

  ExternalApiState _stateWithKey(
    ExternalApiSettings settings,
    (bool, String?) key,
  ) => ExternalApiState(settings: settings, hasKey: key.$1, issue: key.$2);

  Future<void> _change(
    Future<ExternalApiState> Function(
      ExternalApiRepository repository,
      ExternalApiState current,
    )
    action,
  ) {
    final result = _pending.then((_) async {
      final repository = await _repository;
      final current = await future;
      final next = await action(repository, current);
      if (ref.mounted) state = AsyncData(next);
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  /// 只允许选择预置服务商；传入 null 表示停用。
  Future<void> setProvider(ExternalApiProvider? provider) =>
      _change((repository, current) async {
        final settings = current.settings.copyWith(
          provider: provider,
          clearProvider: provider == null,
        );
        await repository.save(settings);
        return _stateWithKey(settings, await _readHasKey(repository, settings));
      });

  Future<void> setCapabilities({bool? search, bool? read}) =>
      _change((repository, current) async {
        final settings = current.settings.copyWith(search: search, read: read);
        await repository.save(settings);
        return ExternalApiState(
          settings: settings,
          hasKey: current.hasKey,
          issue: current.issue,
        );
      });

  Future<void> saveKey(String value) => _change((repository, current) async {
    final provider = current.settings.provider;
    if (provider == null) throw StateError('请先选择服务商');
    await repository.writeKey(provider, value);
    return ExternalApiState(settings: current.settings, hasKey: true);
  });

  Future<void> clearKey() => _change((repository, current) async {
    final provider = current.settings.provider;
    if (provider != null) await repository.clearKey(provider);
    return ExternalApiState(settings: current.settings, hasKey: false);
  });

  /// 沿用已配置的模型服务商密钥。
  Future<void> reuseKeyFrom(String providerId) =>
      _change((repository, current) async {
        final provider = current.settings.provider;
        if (provider == null) throw StateError('请先选择服务商');
        await repository.copyKeyFrom(providerId, provider);
        return ExternalApiState(settings: current.settings, hasKey: true);
      });

  /// 用一次最小搜索验证密钥与网络，返回耗时。
  Future<Duration> testConnection() async {
    final current = await future;
    final provider = current.settings.provider;
    if (provider == null) {
      throw const ExternalApiException('not_configured', '请先选择服务商');
    }
    final repository = await _repository;
    final key = (await repository.readKey(provider))?.trim();
    if (key == null || key.isEmpty) {
      throw const ExternalApiException('not_configured', '请先填写 API Key');
    }
    final network = (await ref.read(settingsProvider.future)).network;
    final watch = Stopwatch()..start();
    await DeepSeekToolsClient(
      apiKey: key,
      network: network,
    ).search('DeepSeek', count: 1);
    return watch.elapsed;
  }
}
