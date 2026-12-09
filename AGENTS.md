# Repository Guidelines

## 分阶段重构目标与原则

### 重构目标与范围
- 在现有项目中并行建设新版实现，逐步完成整个项目的重构；重构期间新旧实现共存，不一次性替换整个项目。
- 所有重构新增代码统一放在 `lib/silly-chat/`，不继续向旧目录扩展新版功能。阶段任务需要入口接入或配置调整时，仅作必要改动。
- 新版按职责整理文件：实体放在 `models/`，数据访问放在 `repositories/`，共享状态放在 `notifiers/`，公共文件读写放在 `storage/`，页面放在 `pages/<功能>/`，界面组件放在 `widgets/`；不要将页面、实体与存储实现混放在同一模块文件夹。独立通信模块 `api/` 和界面原型 `prototype/` 保留各自目录。
- 重构按用户指令分阶段推进，每次完整完成当前指令要求的一个功能模块，不擅自扩大到其他模块或提前实现后续阶段。

### 实现原则
- 保持紧凑、轻量，优先选择直接、易懂的实现；避免过度抽象、冗余设计、无实际需求的扩展点和过多文件拆分。
- 保持代码清晰、职责明确、模块化，在符合当前规模和需求的前提下采用最佳实践，方便后续修改和拓展。
- 以当前阶段需求为依据重新组织实现，不机械照搬旧代码中的结构和冗余逻辑。
- 不按商业项目的标准堆叠架构、流程和测试；验证应与改动规模和风险相称，重点确认模块的关键行为，必要时补充精简的回归测试，不追求覆盖率或重复测试实现细节。
- 上述原则适用于 `lib/silly-chat/` 的分阶段重构；其余仓库约定继续适用。

### 新版数据存储与状态管理
- 新版使用应用统一管理的数据目录，不再引入项目、储存库或 Vault 的创建和切换；通过独立的导入/导出模块交换数据。新旧实现的数据目录相互隔离，旧数据以后通过明确的导入转换进入新版。
- 应用自动维护的业务数据以 JSON 为主；YAML 仅用于确实需要手写的模板、预设等内容。同类数据只确定一种内部格式，继续手写 JSON 序列化，不为此引入代码生成。
- 按独立实体拆文件：角色、世界书、预设、会话分别使用稳定字符串 ID（默认 UUID）命名，每个实体一个文件；世界书条目保留在所属世界书中。设置等单例配置单独保存，附件独立存放，引用使用 ID 或相对路径，不持久化设备绝对路径。
- 持久化文件带 `schemaVersion`，未知版本明确报错，不猜测兼容。索引只作为可重建的派生数据；缓存与用户数据分开保存，不用 shared_preferences 存储关键业务数据。当前阶段不引入数据库。
- 采用轻量的“界面 → Notifier → Repository → 文件”结构。Repository 负责模块数据访问与模型转换，公共文件层负责路径和可靠读写；它是代码中的数据访问对象，与旧 Vault 无关。不机械增加接口/实现、Service、UseCase 等层级。
- 新版共享状态使用 Riverpod 的 Notifier/AsyncNotifier，先不使用代码生成；旧版 GetX 保持独立。每类业务数据只维护一个共享的可修改状态入口，其他状态通过订阅或派生取得；Widget 的动画、展开状态和输入控件优先留在本地。
- 会话状态按会话 ID 隔离。生成任务与页面生命周期分离，不能因切换页面意外取消；后续接入生成时明确保活、取消和释放规则，不把全部历史会话常驻内存。
- 同一文件的写入与删除应串行执行；通过临时文件、刷新、替换与恢复机制避免直接截断原文件，并验证 Android/Windows 行为。单文件替换不等于多文件事务。失败必须向调用方报告，不能伪装成功；单个损坏实体应单独报告并保留原文件，其他实体仍可读取。
- 编辑草稿/设置可防抖保存，明确保存操作应等待落盘；流式回复在内存更新、定期保存部分结果，终态再保存。后续实施导出时先取得一致快照；导入先解析、校验版本和引用、处理 ID 冲突，再提交，禁止直接解压覆盖运行中的数据。
- API 密钥与普通配置分开，后续接入系统凭据存储；分享导出默认不含密钥。导入副本时重新生成 ID 并重映射内部引用；保留 ID 的合并与完整恢复使用明确的独立策略。
- 各模块按阶段补齐字段。骨架阶段实体仅包含 ID、名称等必要字段；不要提前加入消息结构、生成参数、世界书条目或预设规则等后续业务设计。
- 角色模块共用 sealed `Character` 基类，助手为 `AssistantCharacter`，完整角色为 `RoleplayCharacter`。共用 ID、名称、头像附件 ID、提示词；完整角色包含简介及指向角色 ID 的单向关系描述。类型由具体类决定，两类角色共用 Repository/Notifier，分类列表从同一状态派生。
- 角色不绑定预设。后续预设接入时按角色类别解析应用级助手/完整角色默认预设槽位；发送者身份通过稳定 ID 引用，与通信层 `ChatRole` 分离。

## Project Structure & Module Organization
SillyChat is a Flutter AI chat app targeting Android primarily, with desktop support. `lib/main.dart` initializes the app. Application code lives in `lib/chat-app/`: `models/` holds data structures, `providers/` contains GetX controllers, `pages/` and `widgets/` implement UI, and `utils/` and `tools/` handle providers, prompts, imports, and chat tools. The Vue 3/Vite message renderer lives in `lib/webview/src/`. Bundled resources are in `assets/`, screenshots in `images/`, documentation in `docs/`, and Flutter tests in `test/`. Platform folders contain native integration code.

## Build, Test, and Development Commands
Use the README's Flutter 3.47.9 setup (bundles Dart 3.13.7); `pubspec.yaml` requires Dart `^3.7.0` for Riverpod 3. Android builds need AGP 8.11.1+, Gradle 8.14+ and Kotlin 2.2.20+. Flutter 3.50 is not usable yet: it requires AGP 9, which `flutter_inappwebview` (core to the WebView renderer) does not support upstream.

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
