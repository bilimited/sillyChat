import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_example/silly-chat/widgets/provider_logo.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('内置服务商 ID 按固定规则映射到 Logo 路径', () {
    expect(
      ProviderLogo.assetPath('builtin_deepseek'),
      'assets/provider_logos/deepseek.png',
    );
    expect(
      ProviderLogo.assetPath('builtin_minimax'),
      'assets/provider_logos/minimax.png',
    );
    expect(ProviderLogo.assetPath('builtin_'), isNull);
    expect(ProviderLogo.assetPath('服务商'), isNull);
  });

  test('预装服务商都有对应的 Logo 资源', () async {
    final raw = await rootBundle.loadString(
      'lib/silly-chat/config/builtin_providers.json',
    );
    final data = jsonDecode(raw) as Map<String, dynamic>;
    for (final provider in data['providers'] as List) {
      final id = (provider as Map<String, dynamic>)['id'] as String;
      final path = ProviderLogo.assetPath(id);
      expect(path, isNotNull, reason: '$id 缺少 Logo 路径规则');
      expect(
        await rootBundle.load(path!),
        isNotNull,
        reason: '$id 的 Logo 资源 $path 不存在',
      );
    }
  });
}
