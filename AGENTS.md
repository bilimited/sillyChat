# Repository Guidelines

## Project Structure & Module Organization
SillyChat is a Flutter AI chat app targeting Android primarily, with desktop support. `lib/main.dart` initializes the app. Application code lives in `lib/chat-app/`: `models/` holds data structures, `providers/` contains GetX controllers, `pages/` and `widgets/` implement UI, and `utils/` and `tools/` handle providers, prompts, imports, and chat tools. The Vue 3/Vite message renderer lives in `lib/webview/src/`. Bundled resources are in `assets/`, screenshots in `images/`, documentation in `docs/`, and Flutter tests in `test/`. Platform folders contain native integration code.

## Build, Test, and Development Commands
Use the README's Flutter 3.35.5 setup; `pubspec.yaml` requires Dart `^3.5.4`.

- `flutter pub get`: install Flutter dependencies.
- `flutter run`: launch on a connected device or emulator.
- `flutter analyze`: run Dart static analysis.
- `dart format <changed-files>`: format modified Dart files.
- `flutter test`: run Flutter tests.
- `flutter build apk --release --target-platform android-arm64`: build the Android release APK.
- `flutter build windows --release`: build Windows with Visual Studio tooling installed.

For the renderer, run `npm ci` in `lib/webview/`, then `npm run dev` for Vite at `http://localhost:5173/`, or `npm run build` to produce `dist/`. Run Vite and Flutter in separate terminals. The current chat WebView loads localhost directly; verify release asset loading when packaging frontend changes. Production assets belong in `assets/webview/`.

## Coding Style & Naming Conventions
Use two-space indentation, `UpperCamelCase` classes/components, and `lowerCamelCase` members. Prefer `snake_case.dart` for new Dart files; preserve existing legacy paths. Vue components use PascalCase filenames and Composition API `<script setup>`. Follow nearby JavaScript formatting. No ESLint/Prettier configuration or active Flutter lint preset is configured. Keep the legacy `flutter_example` package name and existing handwritten JSON serialization. Read `docs/webview-bridge.md` before changing Dart–JavaScript communication.

## Testing Guidelines
Use `flutter_test` with descriptive `*_test.dart` files. The existing `test/widget_test.dart` is empty; no coverage threshold or frontend test script is configured. Add focused regression tests for behavior changes. Manually verify affected Android/desktop flows and WebView streaming, editing, and themes as applicable.

## Commit & Pull Request Guidelines
Recent commits use short, descriptive Chinese subjects, such as `添加沉浸模式` and `重构了apiSelector`, without enforced prefixes. Keep commits focused. PRs should explain behavior changes, link relevant issues, list validation and platforms tested, and include screenshots for UI changes. Exclude API keys, private chat/vault data, and unrelated generated platform changes.
