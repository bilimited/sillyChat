import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/models/app_settings.dart';
import 'package:flutter_example/silly-chat/models/appearance_settings.dart';
import 'package:flutter_example/silly-chat/notifiers/settings_notifier.dart';
import 'package:flutter_example/silly-chat/pages/settings/appearance_settings_page.dart';
import 'package:flutter_example/silly-chat/repositories/settings_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_example/silly-chat/widgets/app_theme.dart';
import 'package:flutter_example/silly-chat/widgets/character_avatar.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _SettingsRepository extends SettingsRepository {
  _SettingsRepository(super.store);
  bool failSave = false;
  @override
  Future<void> save(AppSettings settings) async {
    if (failSave) throw const FileSystemException('test save failure');
    await super.save(settings);
  }
}

void main() {
  late Directory directory;
  late _SettingsRepository repository;
  late ProviderContainer container;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-appearance-');
    repository = _SettingsRepository(JsonFileStore(directory));
    container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWith((ref) async => repository),
      ],
    );
    await container.read(settingsProvider.future);
  });
  tearDown(() async {
    container.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'v6 migration supplies defaults, v7 validates and unknown versions stay intact',
    () async {
      final old =
          AppSettings(
              themeMode: AppThemeMode.dark,
              defaultModel: ModelRef(providerId: 'provider', modelId: 'model'),
            ).toJson()
            ..remove('appearance');
      await repository.store.write('settings', 'app', old, schemaVersion: 6);
      final migrated = await repository.load();
      expect(migrated.themeMode, AppThemeMode.dark);
      expect(migrated.appearance.toJson(), const AppearanceSettings().toJson());
      expect(migrated.defaultModel!.modelId, 'model');
      await repository.store.write('settings', 'app', old, schemaVersion: 7);
      await expectLater(repository.load(), throwsFormatException);
      await repository.store.write('settings', 'app', {
        ...migrated.toJson(),
        'appearance': {...migrated.appearance.toJson(), 'avatarSize': 900},
      }, schemaVersion: 7);
      await expectLater(repository.load(), throwsFormatException);
      await repository.store.write('settings', 'app', old, schemaVersion: 99);
      final file = File('${directory.path}/settings/app.json');
      final before = await file.readAsString();
      await expectLater(repository.load(), throwsFormatException);
      expect(await file.readAsString(), before);
    },
  );

  test(
    'appearance saves serialize with other settings and retain committed state on failure',
    () async {
      const appearance = AppearanceSettings(
        seedColor: 0xFF6750A4,
        messageFontSize: 22,
        messageLineHeight: 1.8,
        bubbleRadius: 8,
        avatarSize: 56,
      );
      final notifier = container.read(settingsProvider.notifier);
      await Future.wait([
        notifier.setAppearance(AppThemeMode.dark, appearance),
        notifier.setModel(
          ModelPurpose.quick,
          ModelRef(providerId: 'p', modelId: 'm'),
        ),
      ]);
      final restarted =
          await SettingsRepository(JsonFileStore(directory)).load();
      expect(restarted.appearance.toJson(), appearance.toJson());
      expect(restarted.themeMode, AppThemeMode.dark);
      expect(restarted.quickModel!.modelId, 'm');
      repository.failSave = true;
      await expectLater(
        notifier.setAppearance(AppThemeMode.light, const AppearanceSettings()),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        container.read(settingsProvider).requireValue.appearance.toJson(),
        appearance.toJson(),
      );
      expect((await repository.load()).themeMode, AppThemeMode.dark);
      for (final bad in [
        appearance.copyWith(avatarSize: double.nan),
        appearance.copyWith(seedColor: 0x123456),
        appearance.copyWith(messageFontSize: 100),
      ]) {
        expect(
          () => notifier.setAppearance(AppThemeMode.light, bad),
          throwsFormatException,
        );
      }
    },
  );

  Future<void> launch(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) {
            final settings = ref.watch(settingsProvider).requireValue;
            return MaterialApp(
              theme: buildAppTheme(Brightness.light, settings.appearance),
              darkTheme: buildAppTheme(Brightness.dark, settings.appearance),
              themeMode: switch (settings.themeMode) {
                AppThemeMode.system => ThemeMode.system,
                AppThemeMode.light => ThemeMode.light,
                AppThemeMode.dark => ThemeMode.dark,
              },
              home: Builder(
                builder:
                    (context) => Scaffold(
                      body: TextButton(
                        child: const Text('打开外观'),
                        onPressed:
                            () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder:
                                    (_) => AppearanceSettingsPage(
                                      settings: settings,
                                    ),
                              ),
                            ),
                      ),
                    ),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('打开外观'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> adjust(WidgetTester tester, String id) async {
    final finder = find.byKey(ValueKey(id));
    await tester.scrollUntilVisible(finder, 180);
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    final rect = tester.getRect(finder);
    await tester.tapAt(Offset(rect.right - 24, rect.center.dy));
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('save-appearance')));
    await tester.pump();
    final timeout = Stopwatch()..start();
    while (find.text('保存中…').evaluate().isNotEmpty &&
        timeout.elapsed < const Duration(seconds: 10)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('保存中…'), findsNothing);
    // 保存反馈可能随路由保留，等待它退出再操作页面底部控件。
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'phone previews actual message styles, saves, discards drafts and resets',
    (tester) async {
      await launch(tester, const Size(360, 780));
      await tap(tester, find.text('深色'));
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('appearance-preview')),
        -200,
      );
      expect(
        Theme.of(
          tester.element(find.byKey(const ValueKey('appearance-preview'))),
        ).brightness,
        Brightness.dark,
      );
      expect(
        container.read(settingsProvider).requireValue.themeMode,
        AppThemeMode.system,
      );
      await tap(tester, find.text('紫罗兰'));
      for (final id in [
        'message-font-size',
        'message-line-height',
        'bubble-radius',
        'chat-avatar-size',
      ]) {
        await adjust(tester, id);
      }
      await save(tester);
      final saved = container.read(settingsProvider).requireValue;
      expect(saved.themeMode, AppThemeMode.dark);
      expect(saved.appearance.seedColor, 0xFF6750A4);
      expect(saved.appearance.avatarSize, greaterThan(50));
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('appearance-preview')),
        -200,
      );
      final avatar = tester.widget<CharacterAvatar>(
        find.byType(CharacterAvatar).first,
      );
      expect(avatar.radius * 2, saved.appearance.avatarSize);
      final markdown = tester.widget<MarkdownBody>(
        find.byType(MarkdownBody).first,
      );
      expect(
        markdown.styleSheet!.p!.fontSize,
        saved.appearance.messageFontSize,
      );
      expect(
        markdown.styleSheet!.p!.height,
        saved.appearance.messageLineHeight,
      );
      final bubble = tester.widget<Container>(
        find.byKey(const ValueKey('message-content-preview-user')),
      );
      expect(
        (bubble.decoration as BoxDecoration).borderRadius,
        BorderRadius.circular(saved.appearance.bubbleRadius),
      );
      await tap(tester, find.text('浅色'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存的外观修改？'), findsOneWidget);
      await tester.tap(find.text('放弃修改'));
      await tester.pumpAndSettle();
      expect(find.text('打开外观'), findsOneWidget);
      expect(
        container.read(settingsProvider).requireValue.themeMode,
        AppThemeMode.dark,
      );
      await tester.tap(find.text('打开外观'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('reset-appearance')),
        200,
      );
      await tap(tester, find.byKey(const ValueKey('reset-appearance')));
      await save(tester);
      final reset = await tester.runAsync(() => repository.load());
      expect(reset!.appearance.toJson(), const AppearanceSettings().toJson());
      expect(reset.themeMode, AppThemeMode.system);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop custom color validates; failed save keeps draft for retry',
    (tester) async {
      await launch(tester, const Size(1200, 900));
      await tap(tester, find.text('自定义颜色'));
      await tester.enterText(
        find.byKey(const ValueKey('custom-theme-color')),
        'oops',
      );
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(find.text('请输入 6 位十六进制颜色'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('custom-theme-color')),
        '249BAC',
      );
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      repository.failSave = true;
      await save(tester);
      await tester.scrollUntilVisible(find.textContaining('保存失败'), 200);
      expect(find.textContaining('保存失败'), findsOneWidget);
      expect(
        container.read(settingsProvider).requireValue.appearance.seedColor,
        0xFF587B9B,
      );
      repository.failSave = false;
      await save(tester);
      expect(
        container.read(settingsProvider).requireValue.appearance.seedColor,
        0xFF249BAC,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
