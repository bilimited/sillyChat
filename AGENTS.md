# Repository Guidelines

## Project Structure & Module Organization
SillyChat is a Flutter AI chat app targeting Android primarily, with desktop support. `lib/main.dart` is the default entry and only delegates to `lib/silly-chat/main.dart`. All application code lives in `lib/silly-chat/`, organized by responsibility: `models/` entities, `repositories/` data access, `notifiers/` Riverpod shared state, `storage/` shared file read/write, `pages/<feature>/` screens, `widgets/` UI components, plus `api/` (provider communication), `tools/`, `config/` and `prototype/`. Do not mix pages, entities and storage implementations in one folder. Bundled resources are in `assets/`, screenshots in `images/`, documentation in `docs/`, and tests in `test/`. Platform folders contain native integration code.

## Implementation Principles
- Keep it compact and light: prefer direct, readable implementations over over-abstraction, redundant layers, unused extension points, or excessive file splitting.
- Keep responsibilities clear and modules small, using practices that fit the current scale and ease later change.
- Do not stack commercial-project architecture, process or tests. Validation should match the size and risk of the change: confirm the key behavior of the touched module, add lean regression tests where they pay off, and skip coverage targets or tests that lock in implementation details.
- Finish one feature module per instruction; do not expand into other modules or pre-build later stages.

## Data Storage & State Management
- The app owns one managed data directory. Do not reintroduce project/repository/Vault switching; exchange data through explicit import/export modules. Old data formats are converted by the import module only.
- Business data maintained by the app is JSON; YAML only for hand-written templates and presets. Keep one internal format per data type and continue handwritten JSON serialization — no code generation.
- One file per entity: characters, lorebooks, presets and sessions each use stable string IDs (UUID by default); lorebook entries stay inside their lorebook. Singleton settings live in their own file; attachments are stored separately; references use IDs or relative paths, never absolute device paths.
- Persisted files carry `schemaVersion`; unknown versions fail explicitly instead of guessing compatibility. Indexes are rebuildable derived data; caches are separate from user data; critical business data never goes into shared preferences. No database at this stage.
- Use the light "UI → Notifier → Repository → file" structure. Repositories handle module data access and model conversion; the shared file layer handles paths and reliable I/O. Do not mechanically add interface/implementation pairs, Services or UseCases.
- Shared state uses Riverpod Notifier/AsyncNotifier without code generation. Keep exactly one mutable state entry per business data type; derive the rest by subscription. Widget animations, expansion state and input controllers stay local.
- Session state is isolated per session ID. Generation tasks are decoupled from page lifecycle and must not be cancelled by navigation; define keep-alive, cancellation and disposal rules when generation lands, and never keep all sessions in memory.
- Serialize writes and deletes per file; write through a temp file + flush + replace (+ recovery) instead of truncating in place, and verify on Android and Windows. A single-file replace is not a multi-file transaction. Failures must be reported to the caller, never swallowed. A corrupted entity is reported individually while its original file is preserved and other entities still load.
- Draft/settings edits may save debounced; explicit saves must await the write. Streaming replies update in memory, persist partial results periodically, and save at the final state.
- Keep API keys separate from ordinary config (system credential storage later); shared exports exclude keys by default. Importing a copy regenerates IDs and remaps internal references; ID-preserving merge and full restore are separate explicit strategies.
- Add fields per stage only. Skeleton-stage entities hold just ID and name; do not pre-add message structures, generation parameters, lorebook entries or preset rules.
- Characters share a sealed `Character` base: `AssistantCharacter` for assistants, `RoleplayCharacter` for full characters. They share ID, name, avatar attachment ID and prompt; full characters add a description and one-way relationship descriptions pointing at character IDs. The concrete class decides the type; both share one Repository/Notifier and the categorized lists derive from the same state.
- Characters are not bound to presets. When presets land, resolve app-level assistant/full-character default preset slots per category; sender identity references stable IDs and stays separate from the transport layer's `ChatRole`.

## Build, Test, and Development Commands
Use the README's Flutter 3.47.9 setup (bundles Dart 3.13.7); `pubspec.yaml` requires Dart `^3.7.0` for Riverpod 3. Android builds need AGP 8.11.1+, Gradle 8.14+ and Kotlin 2.2.20+. Flutter 3.50 is not usable yet: it requires AGP 9, which `flutter_inappwebview` does not support upstream.

- `flutter pub get`: install Flutter dependencies.
- `flutter run`: launch on a connected device or emulator.
- `flutter analyze`: run Dart static analysis.
- `dart format <changed-files>`: format modified Dart files.
- `flutter test`: run Flutter tests.
- `flutter build apk --release --target-platform android-arm64`: build the Android release APK.
- `flutter build windows --release`: build Windows with Visual Studio tooling installed.

## Coding Style & Naming Conventions
Use two-space indentation, `UpperCamelCase` classes/components, and `lowerCamelCase` members. Name new Dart files `snake_case.dart`. Messages are rendered in Dart by the in-tree renderer in `lib/silly-chat/widgets/markdown/` (vendored from flow_ui, MIT) — there is no JS/WebView rendering path and no third-party markdown package. `widgets/markdown/` holds only generic Markdown; file references, previews and chat styling stay in `widgets/markdown_document.dart` and `widgets/message_markdown.dart`. No active Flutter lint preset or formatter config is wired up. Keep the existing `flutter_example` package name and handwritten JSON serialization.

## Testing Guidelines
Use `flutter_test` with descriptive `*_test.dart` files under `test/silly_chat/`. No coverage threshold is configured. Add focused regression tests for behavior changes, and manually verify the affected Android/desktop flows (chat rendering, editing, themes) as applicable.

## Commit & Pull Request Guidelines
Recent commits use short, descriptive Chinese subjects, such as `添加沉浸模式` and `重构了apiSelector`, without enforced prefixes. Keep commits focused. PRs should explain behavior changes, link relevant issues, list validation and platforms tested, and include screenshots for UI changes. Exclude API keys, private chat data, and unrelated generated platform changes.
