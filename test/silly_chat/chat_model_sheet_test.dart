import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_example/silly-chat/api/api_config.dart';
import 'package:flutter_example/silly-chat/api/model_descriptor.dart';
import 'package:flutter_example/silly-chat/models/app_settings.dart';
import 'package:flutter_example/silly-chat/models/provider_profile.dart';
import 'package:flutter_example/silly-chat/notifiers/provider_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/settings_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/entity_repository.dart';
import 'package:flutter_example/silly-chat/widgets/chat_model_button.dart';
import 'package:flutter_example/silly-chat/widgets/chat_model_sheet.dart';

class _FakeProviders extends ProviderProfileNotifier {
  @override
  Future<EntityCollection<ProviderEntry>> build() async => EntityCollection([
    ProviderEntry(
      profile: ProviderProfile(
        id: 'builtin_demo',
        name: '演示',
        adapterType: ApiAdapterType.openaiChatCompletions,
        baseUrl: 'https://example.test/v1',
      ),
      hasKey: true,
      models: [
        ModelDescriptor(
          id: 'demo-model',
          name: 'Demo Model',
          supportsReasoning: true,
          reasoningEfforts: const ['low', 'medium', 'high'],
        ),
        ModelDescriptor(
          id: 'long-model',
          name: 'A Very Long Model Name That Needs Ellipsis',
        ),
      ],
    ),
    ProviderEntry(
      profile: ProviderProfile(
        id: 'builtin_nokey',
        name: '无密钥',
        adapterType: ApiAdapterType.openaiChatCompletions,
        baseUrl: 'https://example.test/v1',
      ),
      hasKey: false,
      models: [ModelDescriptor(id: 'hidden-model', name: 'Hidden')],
    ),
  ]);
}

class _FakeSettings extends SettingsNotifier {
  @override
  Future<AppSettings> build() async => AppSettings();
}

void main() {
  testWidgets('浮窗只列出可用服务商，滑块分段来自模型档位', (tester) async {
    ModelSelection? selected;
    await tester.binding.setSurfaceSize(const Size(400, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          providersProvider.overrideWith(_FakeProviders.new),
          settingsProvider.overrideWith(_FakeSettings.new),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ChatModelSheet(
              current: null,
              onSelect: (value) async => selected = value,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Demo Model'), findsOneWidget);
    expect(find.text('Hidden'), findsNothing);
    // 没有可用模型时固定栏只给说明，不画滑块。
    expect(find.text('未选择模型'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);

    await tester.tap(find.text('Demo Model'));
    await tester.pumpAndSettle();

    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.divisions, 2);
    expect(selected?.model.modelId, 'demo-model');
    expect(selected?.reasoningEffort, 'medium');
  });

  testWidgets('思考强度固定在列表上方，滚动模型列表不影响可见性', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          providersProvider.overrideWith(_FakeProviders.new),
          settingsProvider.overrideWith(_FakeSettings.new),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ChatModelSheet(
              current: ModelSelection(
                model: ModelRef(
                  providerId: 'builtin_demo',
                  modelId: 'demo-model',
                ),
                reasoningEffort: 'high',
              ),
              onSelect: (_) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final before = tester.getRect(find.byType(Slider));
    expect(before.width, greaterThan(0));
    expect(find.text('高'), findsWidgets);

    // 列表滚到底后滑块仍在原位，不需要翻到列表末尾才能调整。
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(Slider)), before);
    expect(find.text('思考强度'), findsOneWidget);
  });

  testWidgets('模型不支持档位时固定栏只显示说明', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          providersProvider.overrideWith(_FakeProviders.new),
          settingsProvider.overrideWith(_FakeSettings.new),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ChatModelSheet(
              current: ModelSelection(
                model: ModelRef(
                  providerId: 'builtin_demo',
                  modelId: 'long-model',
                ),
              ),
              onSelect: (_) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('该模型不支持调整'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets('模型按钮在窄宽度下截断而不溢出', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          providersProvider.overrideWith(_FakeProviders.new),
          settingsProvider.overrideWith(_FakeSettings.new),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: 200,
                child: ChatModelButton(
                  selection: ModelSelection(
                    model: ModelRef(
                      providerId: 'builtin_demo',
                      modelId: 'long-model',
                    ),
                    reasoningEffort: 'high',
                  ),
                  isBound: true,
                  onChanged: (_) async {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('A Very Long Model'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
