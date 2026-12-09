import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';

/// 新版启动入口，由 lib/main.dart 调用，也可通过 -t 单独启动。
void main() =>
    runApp(ProviderScope(retry: (_, __) => null, child: const SillyChatApp()));
