import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/app.dart';
import 'package:flutter_example/silly-chat/api/api.dart';
import 'package:flutter_example/silly-chat/models/app_settings.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_connection.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/provider_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/settings_notifier.dart';
import 'package:flutter_example/silly-chat/storage/credential_store.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'api/api_test_support.dart';
import 'settings_test_support.dart';

void main() {
  late Directory directory;
  late ProviderContainer container;
  late MemoryCredentials credentials;
  late ConnectionManager connections;
  late FakeAdapter adapter;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'silly-chat-settings-ui-',
    );
    credentials = MemoryCredentials();
    adapter = FakeAdapter(
      (request) =>
          request.method == 'GET'
              ? jsonBody({
                'data': [
                  {'id': 'extra-model'},
                ],
              })
              : jsonBody(deepResponse(text: '测试通过')),
    );
    connections = ConnectionManager(
      dioFactory: (_) => Dio()..httpClientAdapter = adapter,
    );
    container = ProviderContainer(
      overrides: [
        dataDirectoryProvider.overrideWith(
          (ref) async => Directory('${directory.path}/data'),
        ),
        cacheDirectoryProvider.overrideWith(
          (ref) async => Directory('${directory.path}/cache'),
        ),
        credentialStoreProvider.overrideWithValue(credentials),
        chatConnectionsProvider.overrideWithValue(connections),
      ],
      retry: (_, __) => null,
    );
    await container.read(settingsProvider.future);
    await container.read(providersProvider.future);
    await container.read(conversationsProvider.future);
  });
  tearDown(() async {
    await connections.close();
    container.dispose();
    await directory.delete(recursive: true);
  });

  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    final timeout = Stopwatch()..start();
    while (timeout.elapsed < const Duration(seconds: 10)) {
      await tester.pump(const Duration(milliseconds: 30));
      if (done() && find.byType(LinearProgressIndicator).evaluate().isEmpty) {
        await tester.pumpAndSettle();
        return;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    fail('设置操作未完成');
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty)
      await tester.scrollUntilVisible(
        finder,
        200,
        scrollable: find.byType(Scrollable).last,
      );
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Finder key(String name) => find.byKey(ValueKey(name));
  Future<void> launch(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const SillyChatApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('打开导航菜单'));
    await tester.pumpAndSettle();
    await tap(tester, key('open-settings'));
  }

  testWidgets('settings exposes appearance controls', (tester) async {
    await launch(tester);
    await tap(tester, key('appearance-settings'));
    expect(find.text('外观设置'), findsOneWidget);
    expect(find.byKey(const ValueKey('appearance-preview')), findsOneWidget);
    expect(find.text('跟随系统'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'phone settings configure builtin key, refresh, test, assign model purposes and save global timeouts',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await launch(tester);
      await tap(tester, key('api-settings'));
      await tap(tester, key('provider-builtin_deepseek'));
      expect(find.byTooltip('编辑服务商'), findsNothing);
      expect(find.byTooltip('删除服务商'), findsNothing);
      await tester.enterText(key('api-key'), 'phone-secret');
      await tester.tap(key('save-api-key'));
      await waitFor(tester, () => find.text('密钥已安全保存').evaluate().isNotEmpty);
      await tester.ensureVisible(key('refresh-models'));
      await tester.tap(key('refresh-models'));
      await waitFor(tester, () => find.text('模型列表已刷新').evaluate().isNotEmpty);
      await tap(tester, key('test-model-extra-model'));
      await tester.ensureVisible(key('test-connection'));
      await tester.tap(key('test-connection'));
      await waitFor(
        tester,
        () => find.textContaining('连接成功').evaluate().isNotEmpty,
      );
      expect(adapter.requests.last.data['model'], 'extra-model');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, key('default-model'));
      await tester.ensureVisible(key('select-builtin_deepseek-extra-model'));
      await tester.tap(key('select-builtin_deepseek-extra-model'));
      await waitFor(
        tester,
        () =>
            container
                .read(settingsProvider)
                .requireValue
                .defaultModel
                ?.modelId ==
            'extra-model',
      );
      await tap(tester, key('quick-model'));
      await tester.ensureVisible(key('select-builtin_deepseek-deepseek-flash'));
      await tester.tap(key('select-builtin_deepseek-deepseek-flash'));
      await waitFor(
        tester,
        () =>
            container.read(settingsProvider).requireValue.quickModel?.modelId ==
            'deepseek-flash',
      );
      await tap(tester, key('network-settings'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      await tester.enterText(key('network-0'), '0');
      await tester.tap(key('save-network'));
      await tester.pump();
      expect(find.text('请输入大于零的整数'), findsOneWidget);
      await tester.enterText(key('network-0'), '12');
      await tester.tap(key('save-network'));
      await waitFor(
        tester,
        () =>
            container
                .read(settingsProvider)
                .requireValue
                .network
                .connectTimeout
                .inSeconds ==
            12,
      );
      expect(
        container
            .read(settingsProvider)
            .requireValue
            .network
            .receiveTimeout
            .inSeconds,
        300,
      );
      expect(credentials.values['builtin_deepseek'], 'phone-secret');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop dark settings retry partial custom save, add manual model and retain a deleted selection',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(
        () => container
            .read(settingsProvider.notifier)
            .setThemeMode(AppThemeMode.dark),
      );
      await launch(tester);
      await tap(tester, key('api-settings'));
      await tap(tester, key('add-provider'));
      await tester.enterText(key('provider-name'), '我的兼容接口');
      await tester.enterText(key('provider-url'), 'https://custom.example/v1');
      await tester.enterText(key('provider-key'), 'desktop-secret');
      credentials.failWrite = true;
      await tester.tap(key('save-provider'));
      await waitFor(
        tester,
        () => find.textContaining('保存失败，请重试').evaluate().isNotEmpty,
      );
      expect(
        tester.widget<TextFormField>(key('provider-key')).controller!.text,
        'desktop-secret',
      );
      credentials.failWrite = false;
      await tester.tap(key('save-provider'));
      await waitFor(tester, () => key('api-key').evaluate().isNotEmpty);
      final custom =
          container
              .read(providersProvider)
              .requireValue
              .items
              .where((entry) => !entry.profile.isBuiltin)
              .single;
      expect(
        Theme.of(tester.element(key('api-key'))).brightness,
        Brightness.dark,
      );
      await tap(tester, find.text('手动添加'));
      await tester.enterText(key('manual-model-id'), 'private-model');
      await tester.tap(key('confirm-add-model'));
      await waitFor(
        tester,
        () =>
            container
                .read(providersProvider)
                .requireValue
                .items
                .last
                .models
                .isNotEmpty,
      );
      await tap(tester, key('edit-context-window-private-model'));
      await tester.enterText(key('model-context-window'), '0');
      await tester.tap(key('save-model-context-window'));
      await tester.pumpAndSettle();
      expect(find.text('请输入正整数，或留空'), findsOneWidget);
      await tester.enterText(key('model-context-window'), '128000');
      await tester.tap(key('save-model-context-window'));
      await waitFor(
        tester,
        () => find.text('模型上下文窗口已保存').evaluate().isNotEmpty,
      );
      expect(find.textContaining('上下文 128000'), findsOneWidget);
      await tap(tester, key('edit-context-window-private-model'));
      await tester.enterText(key('model-context-window'), '');
      await tester.tap(key('save-model-context-window'));
      await waitFor(
        tester,
        () =>
            container
                .read(providersProvider)
                .requireValue
                .items
                .last
                .models
                .single
                .contextWindow ==
            null,
      );
      expect(find.text('能力信息未知'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, key('default-model'));
      await tester.ensureVisible(key('select-${custom.id}-private-model'));
      await tester.tap(key('select-${custom.id}-private-model'));
      await waitFor(
        tester,
        () =>
            container
                .read(settingsProvider)
                .requireValue
                .defaultModel
                ?.providerId ==
            custom.id,
      );
      await tap(tester, key('api-settings'));
      await tap(tester, key('provider-${custom.id}'));
      await tester.tap(find.byTooltip('删除服务商'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await waitFor(
        tester,
        () =>
            !container
                .read(providersProvider)
                .requireValue
                .items
                .any((entry) => entry.id == custom.id),
      );
      expect(credentials.values.containsKey(custom.id), false);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('服务商暂不可用'), findsOneWidget);
      expect(
        container.read(settingsProvider).requireValue.defaultModel!.providerId,
        custom.id,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
