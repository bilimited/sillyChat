import 'package:flutter_example/silly-chat/api/adapters/deepseek_adapter.dart';
import 'package:flutter_example/silly-chat/api/adapters/kimi_adapter.dart';
import 'package:flutter_example/silly-chat/api/adapters/minimax_adapter.dart';
import 'package:flutter_example/silly-chat/api/adapters/openai_adapter.dart';
import 'package:flutter_example/silly-chat/api/adapters/openai_chat_completions_adapter.dart';
import 'package:flutter_example/silly-chat/api/adapters/provider_adapter.dart';
import 'package:flutter_example/silly-chat/api/adapters/zhipu_adapter.dart';
import 'package:flutter_example/silly-chat/api/api_config.dart';
import 'package:flutter_example/silly-chat/api/api_error.dart';
import 'package:flutter_test/flutter_test.dart';

ApiConfig config(ApiAdapterType type, String baseUrl) => ApiConfig(
  id: 'builtin_test',
  adapterType: type,
  apiKey: 'sk-test',
  baseUrl: baseUrl,
);

ProviderAdapter adapterOf(ApiAdapterType type) => switch (type) {
  ApiAdapterType.deepseek => DeepSeekAdapter(),
  ApiAdapterType.zhipu => ZhipuAdapter(),
  ApiAdapterType.minimax => MinimaxAdapter(),
  ApiAdapterType.kimi => KimiAdapter(),
  ApiAdapterType.openaiResponses => OpenAiAdapter(),
  ApiAdapterType.openaiChatCompletions => OpenAiChatCompletionsAdapter(),
};

void main() {
  test('DeepSeek 余额使用字符串字段并保留币种', () {
    final balance = DeepSeekAdapter().decodeBalance({
      'is_available': true,
      'balance_infos': [
        {
          'currency': 'CNY',
          'total_balance': '110.00',
          'granted_balance': '10.00',
          'topped_up_balance': '100.00',
        },
        {
          'currency': 'USD',
          'total_balance': '5.50',
          'granted_balance': '0.00',
          'topped_up_balance': '5.50',
        },
      ],
    });
    expect(balance.available, isTrue);
    expect(balance.entries.map((e) => e.currency), ['CNY', 'USD']);
    expect(balance.entries.first.total, '110.00');
    expect(balance.entries.last.toppedUp, '5.50');
  });

  test('Kimi 余额从 data 中取数字字段，非正数视为不可用', () {
    final adapter = KimiAdapter();
    final positive = adapter.decodeBalance({
      'code': 0,
      'data': {
        'available_balance': 49.58894,
        'voucher_balance': 46.58893,
        'cash_balance': 3.00001,
      },
    });
    expect(positive.available, isTrue);
    expect(positive.entries.single.total, '49.59');
    expect(positive.entries.single.granted, '46.59');
    expect(positive.entries.single.toppedUp, '3.00');

    final empty = adapter.decodeBalance({
      'data': {
        'available_balance': 0,
        'voucher_balance': 0,
        'cash_balance': -2,
      },
    });
    expect(empty.available, isFalse);
  });

  test('MiniMax 余额地址跳出 /v1，代金券与积分合并为赠金', () {
    final adapter = MinimaxAdapter();
    final uri = adapter.balanceUri(
      config(ApiAdapterType.minimax, 'https://api.minimax.cn/v1'),
    );
    expect(uri.toString(), 'https://api.minimax.cn/account/query_balance');

    final balance = adapter.decodeBalance({
      'available_amount': 13.91,
      'cash_balance': 3.91,
      'voucher_balance': 8,
      'credit_balance': 2,
      'owed_amount': 0,
    });
    expect(balance.available, isTrue);
    expect(balance.entries.single.total, '13.91');
    expect(balance.entries.single.granted, '10.00');
    expect(balance.entries.single.toppedUp, '3.91');
  });

  test('智谱余额合计现金、赠金与代金券', () {
    final adapter = ZhipuAdapter();
    final uri = adapter.balanceUri(
      config(ApiAdapterType.zhipu, 'https://open.bigmodel.cn/api/paas/v4'),
    );
    expect(
      uri.toString(),
      'https://open.bigmodel.cn/api/paas/v4/users/me/balance',
    );

    final balance = adapter.decodeBalance({
      'balanceInfo': {
        'balance': 10,
        'giftBalance': 5,
        'voucherBalance': 2.5,
        'usedTokens': 1000,
      },
    });
    expect(balance.entries.single.total, '17.50');
    expect(balance.entries.single.granted, '7.50');
    expect(balance.entries.single.toppedUp, '10.00');
  });

  test('OpenAI 协议没有余额接口，解码明确报不支持', () {
    for (final type in [
      ApiAdapterType.openaiResponses,
      ApiAdapterType.openaiChatCompletions,
    ]) {
      final adapter = adapterOf(type);
      expect(
        adapter.balanceUri(config(type, 'https://api.openai.com/v1')),
        isNull,
      );
      expect(
        () => adapter.decodeBalance(const {}),
        throwsA(
          isA<ApiException>().having(
            (error) => error.type,
            'type',
            ApiErrorType.unsupported,
          ),
        ),
      );
    }
  });

  test('界面能力标记与适配器的余额地址保持一致', () {
    for (final type in ApiAdapterType.values) {
      final adapter = adapterOf(type);
      expect(
        adapter.balanceUri(config(type, 'https://example.com/v1')) != null,
        type.supportsBalance,
        reason: '${type.name} 的 supportsBalance 与 balanceUri 不一致',
      );
    }
  });
}
