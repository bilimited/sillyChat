/// 外观配置只保存可移植的数值，不依赖 Flutter 的主题对象。
class AppearanceSettings {
  const AppearanceSettings({
    this.seedColor = 0xFF587B9B,
    this.messageFontSize = 16,
    this.messageLineHeight = 1.5,
    this.bubbleRadius = 18,
    this.avatarSize = 32,
  });

  final int seedColor;
  final double messageFontSize;
  final double messageLineHeight;
  final double bubbleRadius;

  /// 聊天消息头像的直径，不影响导航、列表和编辑页。
  final double avatarSize;

  void validate() {
    if (seedColor < 0xFF000000 || seedColor > 0xFFFFFFFF) {
      throw const FormatException('主题色必须是不透明的 ARGB 颜色');
    }
    for (final (value, min, max) in [
      (messageFontSize, 12, 28),
      (messageLineHeight, 1.0, 2.2),
      (bubbleRadius, 0, 32),
      (avatarSize, 24, 64),
    ]) {
      if (!value.isFinite || value < min || value > max) {
        throw const FormatException('外观设置数值超出范围');
      }
    }
  }

  factory AppearanceSettings.fromJson(Map<String, dynamic> json) {
    final value = AppearanceSettings(
      seedColor: json['seedColor'] as int,
      messageFontSize: (json['messageFontSize'] as num).toDouble(),
      messageLineHeight: (json['messageLineHeight'] as num).toDouble(),
      bubbleRadius: (json['bubbleRadius'] as num).toDouble(),
      avatarSize: (json['avatarSize'] as num).toDouble(),
    );
    value.validate();
    return value;
  }

  Map<String, dynamic> toJson() {
    validate();
    return {
      'seedColor': seedColor,
      'messageFontSize': messageFontSize,
      'messageLineHeight': messageLineHeight,
      'bubbleRadius': bubbleRadius,
      'avatarSize': avatarSize,
    };
  }

  AppearanceSettings copyWith({
    int? seedColor,
    double? messageFontSize,
    double? messageLineHeight,
    double? bubbleRadius,
    double? avatarSize,
  }) => AppearanceSettings(
    seedColor: seedColor ?? this.seedColor,
    messageFontSize: messageFontSize ?? this.messageFontSize,
    messageLineHeight: messageLineHeight ?? this.messageLineHeight,
    bubbleRadius: bubbleRadius ?? this.bubbleRadius,
    avatarSize: avatarSize ?? this.avatarSize,
  );
}
