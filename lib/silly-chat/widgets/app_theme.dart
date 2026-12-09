import 'dart:ui' show lerpDouble;
import 'package:material_ui/material_ui.dart';
import '../models/appearance_settings.dart';

ThemeData buildAppTheme(Brightness brightness, AppearanceSettings appearance) =>
    ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: Color(appearance.seedColor),
        brightness: brightness,
      ),
      fontFamily: 'MiSans',
      appBarTheme: const AppBarTheme(centerTitle: false),
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
        alignLabelWithHint: true,
      ),
      extensions: [ChatAppearance(appearance)],
    );

/// 展示组件通过主题读取样式，不订阅业务状态；预览也使用同一套组件。
class ChatAppearance extends ThemeExtension<ChatAppearance> {
  const ChatAppearance(this.settings);
  final AppearanceSettings settings;

  static AppearanceSettings of(BuildContext context) =>
      Theme.of(context).extension<ChatAppearance>()?.settings ??
      const AppearanceSettings();

  @override
  ChatAppearance copyWith({AppearanceSettings? settings}) =>
      ChatAppearance(settings ?? this.settings);

  @override
  ChatAppearance lerp(covariant ChatAppearance? other, double t) {
    if (other == null) return this;
    final end = other.settings;
    return ChatAppearance(
      AppearanceSettings(
        seedColor:
            Color.lerp(
              Color(settings.seedColor),
              Color(end.seedColor),
              t,
            )!.toARGB32(),
        messageFontSize:
            lerpDouble(settings.messageFontSize, end.messageFontSize, t)!,
        messageLineHeight:
            lerpDouble(settings.messageLineHeight, end.messageLineHeight, t)!,
        bubbleRadius: lerpDouble(settings.bubbleRadius, end.bubbleRadius, t)!,
        avatarSize: lerpDouble(settings.avatarSize, end.avatarSize, t)!,
      ),
    );
  }
}
