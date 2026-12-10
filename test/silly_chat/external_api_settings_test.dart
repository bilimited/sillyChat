import 'package:flutter_example/silly-chat/models/external_api_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('默认停用，缺字段时能力保持开启', () {
    final settings = ExternalApiSettings.fromJson({'activeProvider': null});
    expect(settings.enabled, isFalse);
    expect(settings.search, isTrue);
    expect(settings.read, isTrue);
  });

  test('未知服务商来自更新版本，按未启用处理', () {
    final settings = ExternalApiSettings.fromJson({
      'activeProvider': 'unknown',
      'search': true,
      'read': false,
    });
    expect(settings.provider, isNull);
    expect(settings.read, isFalse);
  });

  test('往返序列化保持选择与能力开关', () {
    const settings = ExternalApiSettings(
      provider: ExternalApiProvider.deepseek,
      search: false,
    );
    final decoded = ExternalApiSettings.fromJson(settings.toJson());
    expect(decoded.provider, ExternalApiProvider.deepseek);
    expect(decoded.search, isFalse);
    expect(decoded.read, isTrue);
  });

  test('清除服务商不会残留旧选择', () {
    const settings = ExternalApiSettings(
      provider: ExternalApiProvider.deepseek,
    );
    final cleared = settings.copyWith(clearProvider: true);
    expect(cleared.provider, isNull);
    expect(cleared.enabled, isFalse);
  });
}
