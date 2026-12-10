import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_example/silly-chat/models/app_settings.dart';

Map<String, dynamic> _ref(String providerId, String modelId) => {
  'providerId': providerId,
  'modelId': modelId,
};

void main() {
  test('缺少收藏字段的旧设置读为空列表', () {
    final json = {...AppSettings().toJson()}..remove('favoriteModels');
    expect(AppSettings.fromJson(json).favoriteModels, isEmpty);
  });

  test('收藏序列化保留顺序并合并重复项', () {
    final settings = AppSettings.fromJson({
      ...AppSettings().toJson(),
      'favoriteModels': [_ref('p1', 'm1'), _ref('p2', 'm2'), _ref('p1', 'm1')],
    });

    expect(
      settings.favoriteModels.map((ref) => '${ref.providerId}/${ref.modelId}'),
      ['p1/m1', 'p2/m2'],
    );
    expect(settings.toJson()['favoriteModels'], hasLength(2));
  });

  test('copyWith 换空列表即清空收藏', () {
    final settings = AppSettings(
      favoriteModels: [ModelRef(providerId: 'p1', modelId: 'm1')],
    );
    expect(settings.copyWith(favoriteModels: []).favoriteModels, isEmpty);
  });
}
