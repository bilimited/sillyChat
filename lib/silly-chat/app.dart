import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'models/app_settings.dart';
import 'models/appearance_settings.dart';
import 'widgets/app_theme.dart';
import 'notifiers/settings_notifier.dart';
import 'repositories/provider_repository.dart';

import 'pages/home/home_page.dart';

class SillyChatApp extends ConsumerWidget {
  const SillyChatApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(builtinProvidersProvider);
    final settings = ref.watch(settingsProvider);
    final appearance =
        settings.asData?.value.appearance ?? const AppearanceSettings();
    return MaterialApp(
      title: 'sillychat-next',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(Brightness.light, appearance),
      darkTheme: buildAppTheme(Brightness.dark, appearance),
      themeMode: switch (settings.asData?.value.themeMode ??
          AppThemeMode.system) {
        AppThemeMode.system => ThemeMode.system,
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.dark => ThemeMode.dark,
      },
      home: const HomePage(),
    );
  }
}
