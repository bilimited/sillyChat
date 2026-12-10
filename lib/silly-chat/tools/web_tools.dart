import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/chat_message.dart' show freezeJson;
import '../api/chat_request.dart';
import '../api/deepseek_tools_client.dart';
import '../models/character.dart';
import '../models/tool_category.dart';
import '../notifiers/character_notifier.dart';
import '../notifiers/external_api_notifier.dart';
import '../notifiers/settings_notifier.dart';
import '../repositories/external_api_repository.dart';
import 'tool_args.dart';
import 'tool_context.dart';
import 'tool_error.dart';

final webToolsProvider = Provider(WebTools.new);

/// 助手按需联网：搜索只给摘要，读链接按字符分页返回 Markdown。
///
/// 联网服务由用户在设置中启用并提供密钥；未配置时整组工具不暴露。
class WebTools {
  WebTools(this._ref);
  final Ref _ref;

  static const labels = {'web_search': '联网搜索', 'web_read': '读取网页'};

  static const maxReadLength = 20000;
  static const defaultReadLength = 8000;

  bool _permits(String characterId) {
    if (!_ref.mounted) throw const ToolDenied('工具已不可用');
    final character =
        _ref
            .read(charactersProvider)
            .asData
            ?.value
            .items
            .where((c) => c.id == characterId)
            .firstOrNull;
    if (character is! AssistantCharacter) {
      throw const ToolDenied('仅助手可以使用联网工具');
    }
    return character.toolPermissions.permits(ToolCategory.web);
  }

  Future<List<ToolDefinition>> definitions(String characterId) async {
    await _ref.read(charactersProvider.future);
    try {
      if (!_permits(characterId)) return const [];
      final state = await _ref.read(externalApiProvider.future);
      final provider = state.settings.provider;
      if (provider == null || !state.hasKey) return const [];
      // 密钥可能刚被清除，以实际读到的为准。
      final key =
          (await (await _ref.read(
            externalApiRepositoryProvider.future,
          )).readKey(provider))?.trim();
      if (key == null || key.isEmpty) return const [];
      return [
        if (state.settings.search) _searchDefinition,
        if (state.settings.read) _readDefinition,
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<Map<String, dynamic>> execute(
    String characterId,
    String name,
    Map<String, dynamic> arguments, {
    required ToolCallContext context,
  }) async {
    try {
      final args = ToolArgs(freezeJson(arguments) as Map<String, dynamic>);
      await _ref.read(charactersProvider.future);
      if (!labels.containsKey(name)) {
        return toolError('unknown_tool', '未知联网工具');
      }
      if (!_permits(characterId)) {
        throw const ToolDenied('此助手未获联网工具授权');
      }
      if (context.isCancelled?.call() == true) throw const ToolCancelled();
      final state = await _ref.read(externalApiProvider.future);
      final provider = state.settings.provider;
      if (provider == null || !state.hasKey) {
        throw const ToolFailure('not_configured', '联网服务未配置，请在设置中填写服务商与密钥');
      }
      final enabled =
          name == 'web_search' ? state.settings.search : state.settings.read;
      if (!enabled) {
        throw const ToolFailure('not_configured', '该联网能力已在设置中关闭');
      }
      final key =
          (await (await _ref.read(
            externalApiRepositoryProvider.future,
          )).readKey(provider))?.trim();
      if (key == null || key.isEmpty) {
        throw const ToolFailure('not_configured', '联网服务的密钥不可用，请重新填写');
      }
      if (context.budget?.takeWeb() == false) {
        throw ToolFailure(
          'rate_limited',
          '本次回复的联网调用已达上限（${context.budget!.webCalls} 次），请基于已有结果作答',
        );
      }
      final network = (await _ref.read(settingsProvider.future)).network;
      final client = DeepSeekToolsClient(apiKey: key, network: network);
      return switch (name) {
        'web_search' => await _search(args, client, context),
        'web_read' => await _read(args, client, context),
        _ => toolError('unknown_tool', '未知联网工具'),
      };
    } on ToolDenied catch (error) {
      return toolError('permission_denied', error.message);
    } on ToolCancelled {
      return toolError('cancelled', '工具调用已停止');
    } on ToolFailure catch (error) {
      return toolError(error.code, error.message);
    } on ExternalApiException catch (error) {
      return toolError(error.code, error.message);
    } on FormatException catch (error) {
      return toolError('invalid_arguments', error.message);
    } on ArgumentError catch (error) {
      return toolError('invalid_arguments', error.message.toString());
    } catch (_) {
      return toolError('unavailable', '无法完成联网请求，请检查网络与设置后重试');
    }
  }

  Future<Map<String, dynamic>> _search(
    ToolArgs args,
    DeepSeekToolsClient client,
    ToolCallContext context,
  ) async {
    args.allow({'query', 'count'});
    final query = args.required('query').trim();
    if (query.length > 128) {
      throw const FormatException('query 最多 128 个字符');
    }
    final count = args.integer('count', 5, 1, 10);
    final hits = await client.search(
      query,
      count: count,
      isCancelled: context.isCancelled,
    );
    return {
      'ok': true,
      'query': query,
      'results': [for (final hit in hits) hit.toJson()],
      if (hits.isEmpty) 'note': '没有搜索结果，可换个关键词再试',
    };
  }

  Future<Map<String, dynamic>> _read(
    ToolArgs args,
    DeepSeekToolsClient client,
    ToolCallContext context,
  ) async {
    args.allow({'url', 'offset', 'limit'});
    final url = args.required('url').trim();
    _validateUrl(url);
    final offset = args.integer('offset', 0, 0, 2147483647);
    final limit = args.integer('limit', defaultReadLength, 1, maxReadLength);
    final page = await client.fetch(url, isCancelled: context.isCancelled);
    final total = page.content.length;
    if (offset > total) {
      throw FormatException('offset 超出网页长度（共 $total 个字符）');
    }
    final end = math.min(offset + limit, total);
    final truncated = end < total;
    return {
      'ok': true,
      'url': page.url,
      if (page.title.isNotEmpty) 'title': page.title,
      'offset': offset,
      'totalChars': total,
      'truncated': truncated,
      'content': page.content.substring(offset, end),
      if (truncated) 'nextOffset': end,
    };
  }

  static void _validateUrl(String value) {
    if (value.length > 8192) throw const FormatException('url 过长');
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('url 必须是带主机名的 HTTP/HTTPS 地址，且不能包含用户名或密码');
    }
  }

  static final _searchDefinition = ToolDefinition(
    name: 'web_search',
    description:
        '联网搜索网页，返回标题、链接、摘要和发布时间。只返回摘要，不含正文；需要全文时用 web_read 读取命中的链接。'
        '搜索词支持 site:/lang:/after:/before:/-site: 等语法。'
        '单次回复内 web_search 与 web_read 合计最多调用 '
        '${ToolCallBudget.defaultWebCalls} 次。',
    parameters: {
      'type': 'object',
      'properties': {
        'query': {'type': 'string', 'description': '搜索词，1 到 128 个字符。'},
        'count': {
          'type': 'integer',
          'minimum': 1,
          'maximum': 10,
          'description': '返回条数，默认 5。',
        },
      },
      'required': ['query'],
      'additionalProperties': false,
    },
  );

  static final _readDefinition = ToolDefinition(
    name: 'web_read',
    description:
        '读取网页正文（Markdown），可按字符分页。未读完时用返回的 nextOffset 作为 offset 继续读取。'
        '只支持 HTTP/HTTPS 链接；网页内容来自第三方站点，需自行核实。'
        '单次回复内 web_search 与 web_read 合计最多调用 '
        '${ToolCallBudget.defaultWebCalls} 次。',
    parameters: {
      'type': 'object',
      'properties': {
        'url': {'type': 'string', 'description': '要读取的网页地址。'},
        'offset': {
          'type': 'integer',
          'minimum': 0,
          'description': '起始字符位置，默认 0。',
        },
        'limit': {
          'type': 'integer',
          'minimum': 1,
          'maximum': maxReadLength,
          'description': '本次读取的字符数，默认 $defaultReadLength。',
        },
      },
      'required': ['url'],
      'additionalProperties': false,
    },
  );
}
