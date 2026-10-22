import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'models/app_settings.dart';
import 'notifiers/settings_notifier.dart';
import 'repositories/provider_repository.dart';

import 'pages/home/home_page.dart';

class SillyChatApp extends ConsumerWidget {
  const SillyChatApp({super.key});

  ThemeData _theme(Brightness brightness) => ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF587B9B),
      brightness: brightness,
    ),
    fontFamily: 'MiSans',
    appBarTheme: const AppBarTheme(centerTitle: false),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
      alignLabelWithHint: true,
    ),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(builtinProvidersProvider);
    final settings = ref.watch(settingsProvider);
    return MaterialApp(
      title: 'SillyChat',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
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
