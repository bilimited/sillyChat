# 新版 SillyChat

新版实现与 `lib/chat-app/` 并存。API 模块参见 [api/README.md](api/README.md)。

## 新版界面

```sh
flutter run -t lib/silly-chat/main.dart
```

默认入口 `lib/main.dart` 仍启动旧版。新版独立入口启动 `SillyChatApp`，沿用原型的柔和配色和抽屉导航；不会初始化旧版控制器或访问旧版资料库。

- 普通聊天支持多行输入、按钮发送和 Ctrl/Cmd+Enter 发送，Enter 换行。选择角色/助手不立即建会话，首次发送才创建；用户消息等待落盘后清空输入并在后台自动生成回复。用户消息保存失败保留草稿；API 失败单独显示“重试回复”，不会重复发送用户消息。
- 用户和完整角色默认使用气泡，助手默认使用无气泡正文。正文统一使用 Markdown，支持标题、列表、引用、链接、代码块、表格和文字选择；代码块与宽表格可横向滚动。点击消息显示独立浮动工具栏，长按或拖动正文选择文字；工具栏支持复制；仅最新用户消息之前的消息显示回溯，最新用户消息显示编辑，保存后创建新节点并自动回复；末条 AI 消息显示重试。顶栏“聊天历史”提供全部路径的扁平导航，可回到任意节点或对话开始前。编辑、重试均创建新节点，原消息和后续路径保留，不提供单条消息删除和独立版本切换。工具栏沿用旧版的局部叠放、底部停靠和 200ms 淡入淡出，与消息正文的同侧边界对齐，头像与名称不纳入锚定范围；选中时底部动画增加 24px 留白，正文不显示选中边框。消息底部超出视口时，工具栏向上吸附到视口底边，移动范围限制在所属消息容器内，不自动翻到消息上方；吸附时可覆盖正文，消息滚出视口后随之离开。聊天图片支持多选、缩略图和点击查看大图。
- 从导航菜单进入设置，管理 API 服务商、默认模型、快速模型和全局网络参数。配置与用途选择持久化；密钥由系统安全存储保存，不进入普通业务 JSON。
- 聊天顶栏提供“聊天信息”和暂未实现的“打开侧边栏”按钮；左上角菜单继续打开应用导航。聊天信息显示当前分支最近一次已记录请求的输入 Token，以及按请求时模型窗口计算的占比；无记录时显示未知，窗口未知时只显示数量。数值不含该次输出，不随新草稿或预设修改估算变化，下次请求取得用量后更新。通过“检视上下文”进入独立页面，复用实际发送的完整预设、变量及世界书构建流程，按发送顺序展示文本和图片及构建诊断。不发送 API 请求，不修改会话；基于打开页面时的已保存消息快照，不包含未发送草稿。
- 侧边栏提供“新聊天”“角色与助手”和“世界书”入口，通过胶囊按钮或左右滑动切换角色/助手历史。角色和助手均按 ID 分组，标题统一显示头像、名称及最新消息预览，点击标题进入最新聊天，右侧按钮可收起/展开整组；默认全部收起，同时仅可展开一组，展开时隐藏摘要并将名称居中，列表与摘要均带过渡动画；每组默认显示最新 5 条，超过时可展开显示或收起。组内会话仅显示首条用户消息摘要作为标题，无用户消息时回退到会话名称。历史区域独立滚动，仅订阅摘要，不保活所有会话。群聊入口暂时禁用；两个内置预设从设置直接编辑。
- `pages/home/home_page.dart` 负责侧边栏、选中会话、设置及角色管理导航；`ChatPage` 只接收会话/角色 ID 和导航回调，不导入设置或侧边栏页面。`ChatComposer`、`MessageBubble`、`MessageToolbar` 是仅接收数据/回调的展示组件，工具栏通过插槽传入气泡。
- 消息方向、正文外观、头像/名称可见性由 `MessagePresentation` 派生，用户视角下所有用户角色消息均显示在用户侧，角色视角按稳定 ID 匹配；助手无气泡的默认外观与方向独立。`ChatPage.localSender` 可切换展示视角，不改变发送或 API 上下文规则；`messageBodyStyle`、`showMessageAvatars`、`showMessageNames` 为展示参数，暂不新增设置界面或持久化字段。同发送者连续消息省略头像和名称并保留头像列对齐。`MessageMarkdown` 统一正文渲染，`MessageToolbarAnchor` 独立处理浮层定位、命中和语义；`MessageBubble.child` 可替换普通布局，为后续旁白/摘要共用外壳预留入口，当前不实现特殊消息类型或其存储结构。
- 输入草稿、消息选择和滚动状态保留在聊天 Widget 本地；切换聊天窗口会重置，未发送草稿暂不持久化。保存中的操作由 Notifier 保活，离开页面仍继续落盘，不回写已销毁页面。列表从末尾打开，发送成功后回到最新消息；读取失败明确提示并提供重试。
- 角色与助手列表通过两个 Tab 分开，支持点击和左右滑动。列表、空状态、加载错误和逐文件错误均来自新版 Riverpod 状态；点击列表项编辑，点击聊天图标返回聊天主界面。
- 新建按钮跟随当前 Tab 创建对应类型。助手编辑名称和提示词；完整角色额外编辑简介、添加/编辑/移除人物关系。两类角色均支持选择、缩放移动、裁剪和移除头像，圆形预览对应方形图片；保存前只修改本地草稿，保存后各处头像同步更新。缺失或损坏时显示类型占位图标，编辑页提示重新选择。
- 保存等待 JSON 落盘后返回列表；保存失败保留当前输入并允许重试。返回时对未保存修改进行确认，放弃修改不改变原数据；不会因为打开编辑页就创建实体。
- 编辑界面不提供角色类别转换或预设绑定。名称为必填字段，其余已实现字段可留空；人物关系选择其他已存在的角色/助手，缺失目标保留原引用并明确显示。
- 布局支持窄屏滚动、键盘避让和桌面内容宽度约束，明暗主题跟随系统。

## 系统骨架

创作空间的文件管理见下文。文件由应用统一管理，助手通过各自授权的文件工具访问，并在聊天中展示调用记录。

- `models/`：各模块实体、单例设置及共同的命名实体基类。
- `repositories/`：各模块数据访问、Repository provider 及共同的列表 Repository。
- `notifiers/`：各模块共享状态、派生 provider 及共同的列表 AsyncNotifier。
- `storage/`：公共 JSON 文件读写、数据/缓存目录及安全凭据存储。
- `pages/`：按功能分组的界面，包含 `home/` 导航外壳、`chat/`、`character/`、`lorebook/`、`preset/` 和 `settings/`。
- `widgets/`：侧边栏、角色头像等界面组件。
- `api/`：独立的 API 通信模块；`prototype/`：保留的界面原型。

角色、聊天、世界书、预设、服务商配置、设置均按上述职责分目录，不再将页面和持久化代码放在同一模块文件夹。入口 `main.dart` 和应用配置 `app.dart` 保留在新版根目录。

服务商配置见下文；`ProviderProfile` 与 Riverpod 的 `Provider`、通信适配器 `ApiAdapterType` 分开。`AppSettings` 保存主题、默认/快速模型用途、全局网络参数与全局激活世界书 ID。

世界书包含不可变的有序条目，预设包含提示词、历史与世界书插槽条目，见下文。列表 Notifier 的 `create(name)` 使用 UUID，`save(entity)`、`delete(id)`、`reload()` 提供最小操作。角色使用 `createAssistant()` / `createRoleplay()`；会话和消息操作见下文。列表状态为 `AsyncValue<EntityCollection<T>>`：`items` 为有效实体、摘要或服务商视图，`issues` 为逐文件加载错误；损坏文件不视为不存在。设置加载失败通过 AsyncError 报告，不覆盖原文件。

新版入口包裹 `ProviderScope`，列表及编辑页面订阅角色状态；其他骨架 provider 仍按需初始化。骨架也可独立使用：

```dart
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';

final character = await ref.read(charactersProvider.notifier).createRoleplay(
  '新角色',
  prompt: '角色的基础设定',
  brief: '一句话介绍',
);
await ref.read(charactersProvider.notifier).save(character.copyWith(name: '改名'));
final collection = await ref.read(charactersProvider.future);
```

数据默认位于应用文档目录的 `SillyChatNext/data/`；角色、世界书、预设、会话、自定义服务商配置分别存放在 `characters/`、`lorebooks/`、`presets/`、`conversations/`、`providers/` 下的 `<id>.json`，设置存放在 `settings/app.json`。角色写入 `schemaVersion: 5`，预设写入版本 3，服务商和世界书写入版本 2，会话写入版本 9，设置写入版本 6；Repository 声明可读版本及写入版本，读取时拒绝未知版本及 ID 不匹配的实体。测试可 override `dataDirectoryProvider` 到临时目录。

## 创作空间

从应用导航的“创作空间”进入文件管理。文件保存在统一数据目录的 `workspace/`，支持中文名称和多层文件夹；这些是普通用户文件，不按实体 ID 命名，也不注入 `schemaVersion` 或改写上传内容。删除会话或助手不会清理此目录。

- 支持浏览、面包屑导航、刷新、新建文件和文件夹、重命名、移动、删除、单文件上传和下载。移动输入完整相对路径，目标父目录须已存在；同名冲突明确报错，不自动覆盖。只删除文件或空目录，删除前确认。
- 文本编辑支持最多 2 MB 的 UTF-8 文件；Markdown 可切换预览，Ctrl/Cmd+S 保存。其他格式保留原始文件，可以下载后打开；上传和下载的单文件上限为 32 MB。系统文件选择器处理设备文件导入和导出，无云端上传步骤。下载取得已落盘文件的快照，不包含编辑器未保存的草稿。
- 编辑草稿在页面本地，明确保存等待落盘；离开或重新读取前提示未保存修改。保存时在文件队列内比较内容 SHA-256，过时草稿不会覆盖新内容，也不会重建已被删除或移动的文件。编辑页在前台每 3 秒检查一次文件变化，收到应用内变更或恢复前台时也检查；发生外部变化时提示并保留草稿。
- `WorkspaceNotifier` 是唯一可修改入口，目录列表按路径派生并按需释放；不会加载所有文件正文或缓存整个目录树。页面离开后，已提交的文件操作仍继续完成。
- `WorkspaceFileStore` 在应用实例内串行协调读取、写入、移动和删除。写入采用刷新后的临时文件、原文件备份和替换，恢复记录位于 `data/.workspace-recovery/`，不出现在创作空间中。重启后在读取前恢复中断替换；未知恢复版本明确报错并保留记录。操作不是跨文件事务，也不承诺与外部进程原子协调。
- 路径统一使用 `/` 分隔的相对路径，`.` 表示根目录；拒绝路径穿越、设备绝对路径、Windows 特殊文件名，以及符号链接和 junction 重定向。单个不支持或不可读项目单独提示，仍列出其他文件。

助手编辑页的“工具与文件授权”与其他角色字段一起保存：`allTools: true` 默认允许所有已注册及未来新增工具；关闭后只允许字符串 `toolIds` 中的工具，空列表表示禁用全部。`allowedDirectories` 默认 `["."]`，空列表表示不允许访问文件；`deniedDirectories` 默认 `[]`。目录以相对路径字符串保存，按完整路径段匹配自身及子树，禁止优先；Windows 按不区分大小写比较。界面每行填写一个目录，不支持 glob、设备绝对路径或创作空间外目录。完整角色只读返回空授权，模型没有可写授权字段，v4 角色文件若附带授权字段会报错。用户自己的文件管理不受助手授权限制。

`tools/workspace_tools.dart` 提供 `workspaceToolsProvider`，独立于 API 通信层，由 ChatNotifier 接入聊天自动执行循环。由应用传入选定角色的稳定 ID，工具参数不能指定或覆盖身份：

```dart
final tools = ref.read(workspaceToolsProvider);
final definitions = await tools.definitions(assistantId); // List<api.ToolDefinition>
final output = await tools.executeCall(assistantId, completeToolCall);
// output 为可 JSON 编码的 {ok: true, ...} 或 {ok: false, error: {code, message}}。
```

| 模型名称 | 内部授权 ID | 参数与行为 |
| --- | --- | --- |
| `list_files` | `workspace_list` | `path`、可选 `offset/limit`；直属列表，默认每页 200，最多 500 |
| `read_file` | `workspace_read` | `path`、可选 `offset/limit`；UTF-8 正文与整个文件的 SHA-256 `revision`，默认 8000 / 最多 16000 个 Unicode 码点 |
| `write_file` | `workspace_write` | `path/text`、可选 `expectedRevision`；新建省略版本，覆盖必须传当前版本，不提供强制覆盖 |
| `create_directory` | `workspace_mkdir` | `path`；新建单层目录，父目录必须存在 |
| `move` | `workspace_move` | `source/destination`；移动或重命名，不覆盖目标 |
| `delete` | `workspace_delete` | `path`；永久删除文件或空目录，不递归删除 |

对模型的描述只说明功能，必要的用法放在参数说明中。授权继续使用稳定 ID，已有配置无需迁移；执行器同时识别简短名称和旧名称，历史记录原样保存，回传模型及工具块展示时统一使用简短名称。

工具读取和写入文本最多 2 MB，不暴露系统文件选择器、上传下载接口、任意 File 句柄或设备路径。工具 schema 和执行器都校验参数，未完成的工具调用不执行。工具结果不回传系统异常中的绝对路径；列表隐藏禁止条目及其错误名称，允许列出授权目录的祖先用于导航，但祖先只显示路径和类型。移动同时检查源与目标子树，包含禁止目录的父目录也不能整体移动或删除，防止将受限内容移入允许位置后读取。

执行器每次调用都从唯一角色状态读取当前授权，文件队列开始执行、读取返回和写入替换前再校验；排队期间撤销授权或删除助手会拒绝该操作。已经开始的系统文件操作不会回滚为未发生，外部进程并发限制与文件管理一致。成功修改仍通过 `WorkspaceNotifier` 发布，刷新文件列表并提醒打开的编辑草稿。停止生成也会在文件队列与提交前检查取消状态，已提交操作仍记录结果，不回滚。

### 聊天中的工具轮次

`models/message_part.dart` 的 `MessageToolRoundPart` 保存单轮原始 assistant 响应（含正文、推理回传和调用列表）及按调用顺序对应的 `ToolExecution`。调用与结果引用同一个调用 ID，每轮边界明确；连续无正文的轮次也不会合并。整次多轮生成只有一个 `Message` 节点，回溯、历史深度、重试和分支均以整条消息为单位。`<ToolCallResult>` 等正文标签永不解释成调用；角色不能执行工具，用户内容块不能包含工具轮次或推理。

`ChatNotifier` 每轮按助手的当前授权获取定义，等待协议完整结束后顺序执行文件工具，将 JSON 结果以 tool 消息发回模型。工具错误也返回模型，支持修正路径、参数或版本后继续调用。最多执行 10 轮工具调用；下一次模型若仍请求工具，保留待执行记录并明确终止为未完成，不执行超限轮次。模型明确不支持工具时不发送定义。

完整调用列表先保存；每次调用前将 `running` 记录落盘，保存失败禁止开始文件操作；执行后立即等待结果落盘，再开始下一个调用或模型请求。`pending/running/succeeded/failed/uncertain` 区分待执行、执行中、成功、失败和状态未确认。重启读取 `running` 时转换成 `uncertain`，因为文件操作可能已提交但结果尚未保存。任何待执行或未确认调用都不自动续跑。

停止阻止后续调用和仍在排队的操作，已完成的文件修改保留。文件副作用不属于消息树事务：回溯和重新生成不会撤销文件修改；重新生成创建兄弟节点并重新请求模型，不重放历史调用。文件已提交而会话结果保存失败时，内存保留结果并报告保存失败，磁盘可能仍显示状态未确认。

`widgets/message_content.dart` 按内容块顺序展示文本、图片和工具轮次。思考与工具调用共用 `MessageDetailBlock` 的紧凑折叠布局、最多 60 个 Unicode 码点的单行摘要、展开箭头与动画。思考使用思考图标、主色及“思考过程”标题；工具使用终端图标、第三配色和工具名，展开显示格式化 JSON 参数和原始结果。参数接收中、执行中、失败或未确认状态直接在工具块中显示。原始协议回传信息不作为正文显示。

## 预设

`Preset` 保存 ID、名称与不可变的有序 `entries`。sealed `PromptEntry` 分为 `TextPromptEntry`（system/user/assistant、正文）、`HistoryPromptEntry`（历史插槽）和 `LorebookSlotPromptEntry`（命名世界书插槽），共用稳定 ID、名称与开关。同一预设最多一个历史条目，禁用时不发送历史。数组顺序就是展开顺序，不合并消息、不裁剪历史；世界书可以按历史深度插入独立消息。世界书插槽以 `slotKey` 匹配，同一预设内不得为空或重复，即使停用也不能重复。两个默认预设在角色定义前后提供 `before_character` / `after_character` 插槽。

设置中直接编辑“助手预设”和“完整角色预设”，不提供预设列表、新建、复制、删除或切换。两者使用固定 ID `builtin_assistant` / `builtin_roleplay`，名称固定，正文与条目可写；条目支持新增、拖拽、开关、编辑、复制和删除。草稿仅在页面中，保存等待落盘。编辑页右上角提供重置按钮，确认后恢复该类别的默认条目并立即保存；重置只影响当前预设，失败保留草稿并允许重试。预览可选择角色及一个会话，默认使用经设置带入的当前聊天上下文；只订阅所选会话。预览和实际请求共用 `buildLorebookChatContext`，显示世界书激活来源、条目命中原因和跳过原因。编辑器可新增、编辑、拖动、停用和删除世界书插槽。

文本占位符为 `{{char}}`、`{{prompt}}`、`{{brief}}`、`{{relations}}`、`{{user}}`、`{{user_brief}}`、`{{time}}`，名称区分大小写。关系仅包含当前角色指向会话内其他已存在成员的描述；助手的简介和关系为空。`{{user}}` 和 `{{user_brief}}` 分别取当前用户角色的名称和简介，仅由预设引用后展开，不硬编码追加用户介绍。内置预设默认提供可编辑、移动和停用的“用户角色”条目；已有保存的预设不自动补入该条目。只扫描模板一次，替换值不递归求值，历史正文不替换；`\{{char}}` 输出字面量 `{{char}}`。未知变量保留原文并在编辑器与预览中提示，替换后纯空白文本不生成消息。

`presetsProvider` 是两个预设的唯一共享可修改状态，提供 `save()`、`reset(kind)`、`reload()` 和 `resolve(kind)`。Repository 只读取两个固定 ID，未编辑时使用内置内容；文件损坏时单独报告并阻止该类别的请求，可在设置编辑页重试或明确重置。保存与重置串行执行。生成直接按角色类别使用对应预设，不再依赖设置中的预设 ID，不绑定角色、会话、模型或请求参数。生成开始时解析预设、角色和时间，消息快照在流式请求期间不再受编辑影响。

固定 ID 的 v1 预设仅接受原骨架的 ID、名称，明确转换为原内置条目（不追加用户角色），保存时写入 v3。已有 v2 编辑预设保持原条目及顺序，不猜测插槽位置；需要在编辑器中明确添加世界书插槽，或主动重置预设。历史自定义预设文件保留，但不再扫描或使用；不自动转换旧版 ChatOption。设置 v1/v2/v3/v4 保留主题、模型和网络配置，忽略已移除的预设选择字段，补齐空的全局世界书引用，保存为 v6。损坏或未知版本文件保留并逐文件报告，只有明确重置时覆盖对应固定预设。本阶段不包含世界书宏、正则配置、上下文处理脚本或 JS 钩子。

## 世界书基础设施

`Lorebook(id, name, entries)` 按书保存在 `lorebooks/<id>.json`，每个 `LorebookEntry` 包含稳定 UUID、名称、正文、开关、业务消息角色 `PromptRole` 和结构化位置。书内数组顺序就是条目顺序；所有列表及引用均复制并冻结。v1 世界书只接受骨架 ID/名称，读取时显式补空条目，保存为 v2；未知版本或损坏文件逐文件报告并保留原文件。

三种引用分别由 `AppSettings.globalLorebookIds`、`Character.lorebookIds`、`Conversation.lorebookIds` 保存。`resolveLorebookSources` 按全局 → 本次回复角色 → 聊天列表顺序合并并首次去重，保留全部激活来源；取消单个来源不抵消其他来源。群聊只取本次回复角色的绑定，不自动合并所有成员。删除世界书不级联改写引用；缺失引用跳过并产生诊断，被请求引用的损坏世界书阻止请求，无关损坏书不影响生成。

`lorebooksProvider` 是唯一世界书可修改状态，复用 `create/save/delete/reload`，并提供 `createEntry`、`saveEntry`、`deleteEntry`、`moveEntry`；条目变动在模块队列内读最新书、修改整书、等待落盘后发布，失败向调用方报告。`moveEntry` 的 index 是移动后的最终位置。三种绑定分别调用 `settingsProvider.setGlobalLorebookIds`、`charactersProvider.setLorebookIds(characterId, ids)`、`chatProvider(conversationId).setLorebookIds(ids)` 对应 Notifier 方法，不另存激活状态。

`SlotPosition(slotKey)` 对应预设中的世界书插槽；缺少或停用插槽时跳过并诊断。`HistoryDepthPosition(depth)` 从本次选中的完整历史末尾计数：0 为历史末尾，1 为最后一条历史之前，超过长度插在历史开头，负数非法。所有位置先以未注入的历史定位，同边界条目按书及条目顺序插入；空历史的所有深度都落在同一边界。历史插槽缺失或停用时，深度条目也跳过并诊断。预设消息、群聊身份消息及其他世界书消息不计入深度，重生成只使用目标消息之前的历史。

`buildLorebookChatContext` 使用传入的会话、角色、设置引用、世界书和预设快照，先解析来源，再调用异步 `evaluateLorebookEntries`，最后交给纯函数 `buildChatContextResult` 按预设组装。`lorebookEvaluatorProvider` 可注入替代筛选函数；`LorebookEvaluationContext` 只包含会话 ID、回复角色 ID 和未注入且已经截断、排除未完成消息的历史。当前所有开启条目均命中，原因是“始终激活”；输出 `ResolvedLorebookEntry` 带书 ID 和原因，结果仅用于本次请求，不写回文件。未来关键词/RAG 在此扩展，当前不保存其配置，不实现递归激活、预算裁剪和优先级。世界书正文按普通文本原样插入独立消息，空白正文跳过并诊断，不替换宏或改写持久化聊天历史。

普通聊天发送、重试、重生成及预设预览已使用同一流程。生成期间的世界书编辑只影响下次请求；预览可显示来源、命中和位置诊断。群聊上下文已支持上述规则，但群聊生成入口仍未开放。

从 Drawer 的“世界书”进入管理页，可新建、编辑、删除世界书，并即时保存全局激活开关；逐文件错误和失效的全局引用明确显示，失效引用可以手动移除。删除世界书前确认，不级联清理其他模块的引用。

世界书编辑页包含名称与条目列表。条目支持增删、上下移动、启停，以及编辑名称、正文、消息角色和插入位置；位置可选角色定义前、角色定义后、自定义预设插槽或历史深度。自定义插槽键必填，深度必须为非负整数。编辑期间只修改本地草稿，保存整本世界书等待落盘后返回；失败保留修改可重试，未保存离开需要确认，新建后直接放弃不会创建文件。

角色和助手编辑页均通过独立的“绑定世界书”卡片多选已有世界书，支持移除和调整绑定顺序；缺失或损坏引用保留并提示。选择器取消不改变草稿，绑定随角色一起保存，不会即时写入；新建角色也支持同时绑定。

聊天输入框上方用紧凑胶囊展示激活世界书：全局与当前角色来源去重合并为只读胶囊，一本显示名称，多本显示 `+n`，悬停或长按可查看名称及来源。聊天独立激活的世界书各显示一个带叉号的胶囊，停用等待会话保存成功；重复来源不重复展示，生成期间禁止修改。顶部不再提供聊天信息面板。

空输入框中输入 `#` 打开紧凑的世界书补全，后续文字按名称筛选；正文中的 `#` 不触发。候选排除当前已激活的世界书，以及绑定了任意角色或助手的世界书。`characterBoundLorebookIdsProvider` 从唯一角色状态派生反向查询，不重复持久化绑定。选择后调用 `ChatNotifier.activateLorebook()` 立即保存会话引用，不等待发送消息；保存成功才清空查询并显示激活胶囊，失败保留输入并允许重试。新聊天首次选择时创建含该引用的空会话，一次提交，失败不留下空会话。激活不生成消息或触发 API，只有文字或图片才能发送。补全组件 `InputAutocomplete<T>` 不依赖世界书，提供浮层、上下键、Enter 选择与 Esc 关闭，组合输入期间不选中候选，Ctrl/Cmd+Enter 保持发送行为。

## API 设置

`config/builtin_providers.json` 是预装目录，启动时读取，包含稳定 ID、名称、协议实现、基础地址和基础模型能力。预装定义不复制到用户目录，应用更新可更新目录；用户不能添加、修改或删除 `builtin_` 身份，只能配置/清除其 Key。自定义服务商使用 UUID，每个实体一个 JSON，支持通用 Chat Completions 或显式选择 Responses。服务商模型列表不绑定默认用途。

`providersProvider` 是服务商模块唯一可修改状态。`ProviderEntry` 是从定义、密钥可用状态、模型缓存派生的视图，不持久化第二份索引。`ProviderProfileRepository` 合并预装与自定义定义，并分别报告损坏实体。旧 v1 占位文件缺少协议和地址，明确报错并保留原文件，不猜测迁移；设置 v1 保留主题并补齐空的模型用途和默认网络参数，下次保存为当前版本。

`CredentialStore` 使用 [flutter_secure_storage 9.2.4](https://pub.dev/packages/flutter_secure_storage/versions/9.2.4)，独立命名空间，逐项读取/写入/删除，不使用 Windows 不支持的批量接口。Android 使用加密偏好存储并排除凭据文件的系统备份，Windows 使用插件的系统保护实现；不提供明文降级。保存操作等待完成，失败保留编辑内容并明确提示。服务商 JSON 与密钥不是多文件事务：部分提交会重读并显示真实状态，自定义服务商对话框提前分配稳定 ID，重试不会另建副本。

模型刷新结果带时间，保存在应用临时目录的 `SillyChatNext/cache/provider_models/<id>.json`，与用户数据分开；缓存不包含 Key，绑定地址和适配器类型。刷新成功后保存，失败保留原缓存。有效模型按 ID 合并基础目录和远端非空字段；自定义端点不会继承同名官方模型的能力。未知能力保持 null；自定义服务商可手动添加模型 ID，该 ID 属于用户数据而非缓存。刷新列表不自动清除已有用途引用。

自定义模型可在服务商详情设置最大上下文 Token，必须为正整数；留空使用远端能力，远端未提供则保持未知。手填窗口保存在服务商定义的模型中，优先于缓存，刷新或清除缓存不会丢失。预装模型窗口由打包目录维护。修改配置只影响下一次请求，新旧消息各自保留请求时的窗口快照。

`ModelRef(providerId, modelId)` 保存明确的服务商/模型组合。`defaultModel` 用于聊天，`quickModel` 为空时跟随默认模型。默认模型为空或引用已删除服务商时明确提示，不自动选择其他服务商。删除自定义服务商后保留失效引用，等待用户重新选择。

`resolveChatModel(ref, purpose: ...)` 读取用途与全局 `ApiNetworkOptions`，委托服务商 Notifier 读取凭据并构造运行时 `ApiConfig`、有效模型描述和连接。`ApiConfig` 不持久化、不保存默认模型。`ConnectionManager` 按服务商 ID 管理池，没有隐式默认连接；同一快照复用客户端，更换 Key/地址/协议/超时时，新请求使用新客户端，旧请求自然结束后回收。清除 Key 或删除服务商会明确取消相关活动连接。聊天 UI 仍只调用 ChatNotifier，设置页面的模型列表和测试请求可在退出页面时取消。

## 角色模型

`Character` 是不可直接实例化的共同基类；`AssistantCharacter` 与 `RoleplayCharacter` 是两个具体类型，通过 JSON 的 `kind: assistant/roleplay` 分发解码。共同字段为 `id`、`name`、可空的头像附件引用 `avatarId`、基础提示词 `prompt`、有序世界书引用 `lorebookIds`。完整角色另外包含 `brief` 和不可修改的 `relations` 列表；每个 `CharacterRelation` 用 `targetCharacterId` 与 `description` 描述一条单向关系，不自动生成反向关系，不级联删除。关系目标允许暂时缺失，后续界面按缺失引用显示。

`copyWith` 保留 ID 和具体类型；传入空字符串可清空提示词/简介，空列表可清空关系，`clearAvatar: true` 明确移除头像引用。`assistantCharactersProvider` / `roleplayCharactersProvider` 从 `charactersProvider` 派生类型列表，同时保留加载错误，没有独立可修改缓存。

v1 骨架仅有 ID/名称，读取时通过明确的旧格式分支映射为助手并保留 ID，头像置空、提示词置为空字符串；读取不改写原文件，v2 角色补齐空世界书引用，v1/v2/v3 助手使用默认全部工具及整个创作空间授权，完整角色固定无工具。下一次显式保存时升级为 v5 并保留旧文件备份；v4 起助手缺少或损坏授权配置会报错，不回退为全部允许。不识别带额外字段的 v1 文件，也不将缺少 `kind` 或未知类型的 v2 文件默认为助手。旧版 `lib/chat-app/` 的完整角色仍需将来的导入模块转换。

用户角色是 `RoleplayCharacter` 的 `usage: user` 用途，与 `usage: regular` 的普通角色共用文件目录、Repository 和 Notifier；v1–v4 明确按普通用途读取。普通角色列表和回复对象排除用户角色，用户角色通过侧边栏右下角的当前头像进入专门列表，支持创建、编辑名称/简介/头像、使用和删除。初始化自动创建默认“我”，应用设置 v6 保存 `activeUserCharacterId`，重启恢复；最后一个可用用户角色不可删除，删除当前角色先保存替代选择再删除，失败按实际提交情况报告。损坏角色文件单独报告，不被默认角色覆盖。

`userCharactersProvider` 和 `activeUserCharacterProvider` 从角色、设置状态派生，不另存角色副本。一次发送和随后的生成共用用户身份快照，生成中切换不会改变该次请求；后续发送、重试、重新生成和检视使用当时的当前身份。暂不增加会话级用户绑定、披露开关或用户专属业务字段。

角色不含预设绑定，生成按角色类别使用对应的应用级内置预设。类型转换操作留待后续实现。

## 图片附件与头像

附件统一位于 `data/attachments/<用途>/`，用途为 `avatars`、`backgrounds`、`messages`；背景仅预留分类。每个附件使用 UUID，包含 `<id>.json`（schemaVersion 1）和按真实格式命名的 `<id>.jpg/png/webp/gif`。元数据保存用途、原文件名、MIME、字节数和 UTC 创建时间，不保存来源路径。头像仅供显示，不进入 AI 请求。

`AttachmentRepository` 统一校验和访问图片，`AttachmentFileStore` 按用途/ID 排队。提交时先写图片 `.tmp` 并 flush、重命名，再使用公共 JSON 层提交元数据；元数据是附件提交标记。已有图片不可覆盖，使用相同草稿 ID 可重试。未知版本、格式损坏、分类不符、文件缺失或不完整均报错并保留原文件。这不是多文件事务；中断可能留下无引用图片，删除业务引用、替换头像或删除会话不会立即删除图片，本阶段不自动清理。

图片通过现有文件选择器导入，按签名和实际解码检查 JPEG、PNG、WebP、GIF，每张最多 10 MiB、3200 万像素，每条消息最多 8 张。聊天保留原图；头像裁剪前转换为静态 PNG（GIF 使用首帧），最长边限制 2048，极小图片适当放大以保证裁剪坐标有效。裁剪界面支持圆形预览、缩放和平移，结果按方形图片保存，由头像组件圆形展示。

输入框支持文字、纯图片和图文消息。选择的图片跟随本地草稿，切换会话或放弃编辑后释放；用户消息成功落盘后清空草稿。消息图片可点击缩放查看；编辑默认保留原节点的图片，并可添加、移除，旧节点引用不变。纯图片的会话摘要为“[图片]”。

发送、重试和重新生成按预设历史开关、当前路径的完整消息及重生成前缀检查实际图片上下文。`supportsImages: false` 时阻止请求并保留发送草稿；未知时须确认，授权仅用于当前服务商地址和模型的一次发送或重试；已知支持时正常发送。发送前和生成开始时均检查，不静默删图。图片在请求构造时转换为内存中的 data URL，不写入会话 JSON；每次请求的不同图片总大小限制为 32 MiB，服务端仍可能有自身限制。缺失图片明确报错，不发送残缺请求。纯文本发送保留“先保存消息，再报告模型配置/生成错误”的既有行为。

## 聊天基础设施

当前实现数据、状态、文本上下文转换、普通聊天 UI 和流式自动回复。

- `models/message.dart`：不可变的消息节点 `Message` 包含 UUID、父节点 ID、发送者、有序的 `parts`、UTC 创建时间及 `complete/incomplete` 状态。用户、助手和完整角色共用同一结构；文本、图片引用、推理和工具轮次使用独立内容块。`content/text` 和 `attachmentIds` 均为派生访问器，不再保存第二份正文或图片列表。自动生成可附带 `contextUsage`，只保存服务端实际 `inputTokens` 和请求时可空的 `contextWindow`；不持久化输出、累计或单条正文 Token。`MessageHistory.contextUsage` 从当前路径末尾寻找最近快照，不跨分支，也不保存第二份统计状态。编辑和重试创建新节点，没有消息内部版本或可切换的正文。
- `models/message_history.dart`：`MessageHistory` 只保存节点表和可空的 `cursorNodeId`，空指针表示对话开始前。模型统一校验整棵树的节点 ID、父引用、循环和指针，并派生不可变的当前线性 `messages` 与扁平导航 `locations`；页面与上下文构建器不遍历树。追加接在当前指针后，回溯只移动指针，共同前缀不复制，不保存分支实体。
- `MessageSender` 分为 `UserSender(userId)` 与 `CharacterSender(characterId)`。新用户消息通过 `userId` 引用发送时的用户角色，切换后历史归属不变；旧 `user:self` 消息仍显示“我”，已删除身份显示占位。角色/助手通过 ID 引用，不保存角色副本、界面样式或 API `ChatRole`。
- sealed `Conversation` 共用 ID、名称、UTC 创建/修改时间及消息树，`messages` 是当前路径的只读派生列表；`DirectConversation` 绑定一个角色，`GroupConversation` 仅保存独立群聊的 `groupId`。集合不可修改；空群聊或只剩一个成员仍是群聊，移除成员保留历史消息。
- 会话及其消息树、当前位置整体保存在 `conversations/<id>.json`，写入 schemaVersion 8，明确支持读取 6、7、8。v6/v7 的正文和附件列表明确转换成内容块，标签保留为普通文本；v6 没有上下文快照时保持未知。读取不改写文件，下一次保存升级为 v8。更早的消息格式和未知版本不读取为有效会话，分别报告错误，不自动改写原文件。
- `conversationsProvider` 提供 `ConversationCatalog`：派生摘要、逐文件错误，以及单独的 `indexError`。摘要包含 ID、名称、模式、角色 ID、修改时间、消息数量，以及最多 160 个 Unicode 码点的末条正文和首条用户消息预览，按修改时间倒序排列。
- 摘要索引独立保存在临时缓存目录 `SillyChatNext/cache/indexes/conversations.json`，`schemaVersion: 1`，包含摘要、逐文件错误、源文件元数据指纹、会话格式标识和 `dirty` 标记；不包含正文、消息节点或设备绝对路径。会话仍使用 UUID，位置仍为 `data/conversations/<id>.json`，原存储位置不变。
- 首次建立 Repository 时读取摘要索引并核对文件清单、大小及修改/变更时间；索引有效时不读取正文，进入会话才读取其文件。缺失或中断的索引自动重建；损坏/未知版本缓存重建后同时报告异常，不覆盖会话正文。元数据检查用于发现通常的外部变更，不保证识别刻意保留全部元数据的修改；运行期间外部修改通过显式刷新/修复重建。
- 会话保存、删除和索引重建通过同一个 Repository 队列串行协调。正常保存只从当前会话生成并替换对应摘要，不重新读取其他会话；摘要文件整体写入。索引提交前先写入 `dirty: true`，正文完成后再提交干净索引。若中断标记无法写入，必须先移除旧索引才能修改正文，避免重启误用旧摘要。正文保存与索引提交不是多文件事务。
- 正文提交失败正常抛错；正文成功而索引提交失败时 Repository 抛出 `ConversationIndexException`，Notifier 发布已保存的会话和摘要警告，页面不把它误报为发送/编辑失败。聊天页和会话列表提供“修复摘要”；修复等待重建与落盘，不重新发送消息。损坏会话单独报告并保留原文件。
- `chatProvider(id)` 替代原骨架的 `conversationProvider`，是每个会话唯一的完整可修改状态，类型为 `AsyncValue<Conversation?>`；不存在时为 null，读取失败为 AsyncError，不依赖摘要加载。

通过列表 Notifier 的 `createDirect(name, characterId: ...)` / `createGroup(name, groupId: ...)` 创建会话，内部委托给对应的 `ChatNotifier.create`；`delete(id)` 同样委托给对应会话。新建群聊会话校验群聊存在；群成员调整由群聊 Notifier 管理，添加角色回复按当前群定义校验成员与角色存在；读取历史保留缺失引用。

`ChatNotifier` 提供 `rename`、`setMembers`（仅群聊）、`send`、`addCharacterMessage`、`editMessage`、`moveTo`、`delete`、`reload`。名称不接受空白；新增/编辑消息至少包含非空白正文或一张图片。修改统一排队，基于最新状态构造快照，正文和摘要同步后发布状态，正常更新不使列表失效；正文保存失败抛出且保留上一次成功状态，可重试。索引提交失败通过 `ConversationCatalog.indexError` 单独报告，已保存正文仍发布；只重试摘要修复，避免重复消息或分叉。不提供任意整份 `save`，避免旧快照覆盖新消息。

`send(text)` 返回 `(message, replyCharacterId)`，仅保存用户消息。`addCharacterMessage` 手动提交完整回复。`moveTo(nodeId)` 可回溯到任意节点，`moveTo(null)` 回到对话开始前，保存后同步当前路径和摘要，不删除节点；历史错误提示在切换路径后清除。`editMessage` 仅接受当前路径的最新用户消息，从原消息父节点创建新输入并自动回复，旧输入和原回复完整保留。会话配置仍由所有路径共享，世界书筛选只消费当前线性路径。

`ChatHistoryPage` 是独立的全屏历史页。`models/message_history_graph.dart` 根据整棵树派生行、轨道和连续的连线片段，经 `chatHistoryGraphProvider(id)` 提供给页面；不持久化布局，也不在界面中遍历树。`HistoryGraphTile` 用 `CustomPainter` 绘线、圆球内的头像和稳定的发送者颜色展示节点，旁边仅显示路径内序号和简短摘要；同深度的替代节点序号相同。列表按可见行构建，分支较多时可横向滚动。选中节点只更新底部的五行正文/图片预览，点击“回溯到此处”才等待指针落盘并返回聊天页；失败保留原位置并允许重试。当前位置另有标记，支持直接定位。生成期间禁用回溯，线性聊天记录、上下文组装和生成队列保持原有职责。

页面应订阅 `ref.watch(chatProvider(id))`，通过 `.notifier` 执行操作。空闲且无订阅的会话会自动释放，未订阅时每次操作重新 `ref.read`。排队操作和生成任务临时保活，离开页面仍完成请求与保存，终态后释放。关闭整个应用会取消活动请求；不承诺操作系统后台保活，也不会在进程重启后自动续跑请求。持久化检查点会显示为未完成回复，用户可重新生成。

`sendAndReply(text, images: ...)` 是页面发送入口：检查图片并保存附件与用户消息后返回，生成失败写入 `chatReplyProvider(id)`，不误报为用户消息发送失败。保存和随后生成占用同一个队列项，从入口调用起保留生成位置，不允许中间插入回溯、发送或编辑。`editMessage` 同样在新输入落盘后返回、后台自动回复。`generateReply(regenerateMessageId: ...)` 仅接受当前路径末条角色/助手消息，使用其父节点之前的完整上下文，创建兄弟节点并推进指针；早期回复须先回溯。未收到任何内容块且未取得输入用量的失败不创建节点；已取得输入用量时保留带快照的未完成节点。停止或失败不会伪造用量，保存失败正常报告；重试不会重复用户消息。群聊生成尚未开放。

桥接集中在 `ChatNotifier`：读取角色、设置、世界书、预设和连接，使用 `buildLorebookChatContext` 构造请求快照，订阅 API 更新同一个生成节点，终态保存消息树、指针和摘要后解除忙碌状态。临时请求状态只由此 Notifier 写入。生成期间禁止切换同一会话的历史位置，不同会话独立运行；停止调用 `stopReply()`，离开聊天页面不取消请求。

流式正文、推理和调用参数先更新内存，有新内容且距上次保存至少两秒时串行保存检查点，终态再次等待落盘。只有成功结束的完整工具轮次可执行，部分参数即使已经能解析也不执行。中断、取消、截断、保存失败及达到调用上限均保留 `incomplete`，不传入后续 API 的完整历史。模型在工具执行后正常结束但没有最终正文时，可以完成整条回复，界面仍保留工具块。用户编辑创建完整的新输入节点。

```dart
import 'package:flutter_example/silly-chat/notifiers/chat_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';

final conversation = await ref.read(conversationsProvider.notifier).createDirect(
  '新的对话', characterId: character.id,
);
// 聊天页面 build 中：ref.watch(chatProvider(conversation.id));
final sent = await ref.read(chatProvider(conversation.id).notifier).send('你好');
// 此时已落盘，尚未请求模型。
await ref.read(chatProvider(conversation.id).notifier).moveTo(null);
// 此时当前历史为空，但原消息仍在树中。
await ref.read(chatProvider(conversation.id).notifier).moveTo(sent.message.id);
```

`notifiers/chat_context.dart` 的纯函数 `buildChatContext` 接收会话、角色映射和预设快照，返回 `api.ChatMessage` 列表。普通聊天默认使用绑定角色；群聊必须指定回复成员。目标角色历史映射为 assistant，其余发送者映射为 user；群聊历史附加名称和稳定 ID，并用单独的 system 消息明确要求只扮演目标角色。同名成员通过 ID 区分，缺失历史发送者使用占位，缺失目标或非成员目标报错。`regenerateMessageId` 自动使用原消息角色，且只截取目标消息之前的历史；只能重生成角色/助手消息。预设按顺序展开条目和当前路径中完整消息的正文、图片引用；预览显示图片 ID 占位，生成通过 `chat_images.dart` 读取实际图片后转换成 API 内容块。世界书经 `buildLorebookChatContext` 筛选后交给 `buildChatContextResult` 组装；历史深度仍按完整业务消息计算，再将工具轮次展开为 assistant/tool 序列，禁止在调用与结果之间插入条目。只有目标助手的结构化工具记录还原协议，其他成员的工具记录转成普通文本占位。推理回传数据保留在原始记录中，仅向所属适配器回传，通用兼容接口剔除推理内容；检视上下文采用相同规则。

`widgets/message_presentation.dart` 通过 `MessagePresentation.resolve` 独立派生 `MessageSide` 与 `MessageBodyStyle`：用户和完整角色默认为气泡，助手默认为无气泡正文；缺失或错配的角色引用显示占位身份。本地用户视角下所有用户角色消息显示在用户侧，名称和头像按各自 ID 解析；角色视角仍按稳定 ID 匹配。`sameMessageSender` 同时比较身份类型与稳定 ID，连续消息合并不会跨用户角色。切换正文外观不改变方向，以上展示信息不写入消息 JSON。

公共文件层对同一文件的读写和删除排队，先写 `.tmp` 并 flush，再保留 `.bak` 后提交；正式文件缺失时从 `.bak` 恢复。备份仅保留上一版，不属于实体或未来分享导出的内容；这不是多文件事务，也不保证断电时文件系统元数据持久性。当前以单应用实例写入为前提，Windows 文件恢复行为有回归测试，Android 设备验证待后续接入。

导入/导出、旧数据迁移、背景设置、通用文档附件、世界书管理界面及复杂激活规则及其他模块界面均留给后续阶段。当前不会初始化旧版控制器或读取旧版数据。

验证：`flutter analyze lib/silly-chat test/silly_chat`、`flutter test --no-pub test/silly_chat`。

## 界面原型预览

```sh
flutter run -t lib/silly-chat/prototype/main.dart
```

此入口保留原始交互原型，不初始化旧控制器、WebView 或资料库，与已接入角色存储的新版界面独立。

- 主界面只显示当前聊天窗口；左上菜单或从左边缘滑动打开侧边栏。
- 侧边栏上方的聊天、群聊、角色、世界书、设置均打开独立路由，返回键回到聊天窗口。
- 侧边栏会话历史分为“角色”和“助手”两个标签页，可点击标签或左右滑动切换，各自滚动；两页均按角色/助手 ID 分组，标题展示头像、名称和最新消息，右侧按钮可收起/展开分组；默认每组最多五条，超过五条可展开显示、收起。
- 点击最近会话，或在聊天／群聊／角色页面选择会话，回到主窗口；切换时保留本次运行的消息和输入草稿。
- 发送消息会添加固定演示回复；设置页可切换明暗主题，世界书可展开示例描述。

该界面仅是 Android 布局和导航的可交互原型，并非最终设计。所有内容均为本地示例，重启后重置；没有接入 API、持久化或模块管理功能，也不会修改旧版数据。桌面可用同一入口预览。

## 独立群聊基础设施

`ChatGroup` 定义群聊 ID、名称、有序且不可重复的 `memberCharacterIds` 和 `prompt`，存放在 `groups/<id>.json`，版本为 1。空群和单成员群均有效。`chatGroupsProvider` 是唯一共享修改入口，支持 `create`、`save`、`changeEntity`、`delete`、`reload`；新增成员引用必须可读取，已缺失的原成员可保留并继续编辑其他字段。

一个群聊可拥有多个 `GroupConversation`，会话只引用 `groupId`，不复制成员或群提示词。`groupConversationsProvider(groupId)` 从会话摘要派生列表，不加载消息树。删除群聊不级联删除会话与历史；已缺失的群聊引用保留，但不能再为其新建会话。普通单聊行为不变。

会话写入版本 9，继续读取版本 6–8 的单聊。旧群聊会话因没有独立群定义，明确报告需要转换并保留原文件，不猜测归属或自动创建群。上下文纯函数读取群成员时需要传入 ID 匹配的 `ChatGroup` 快照；本阶段不开放群聊页面或实际生成，纯上下文构建器已将非空群提示词注入群聊系统消息，后续实际对话复用该流程。
