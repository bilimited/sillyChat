import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';

/// 新版独立入口：flutter run -t lib/silly-chat/main.dart
void main() =>
    runApp(ProviderScope(retry: (_, __) => null, child: const SillyChatApp()));
