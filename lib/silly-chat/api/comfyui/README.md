# ComfyUI 模块契约

第一阶段仅实现工作流管理与服务地址配置。此目录暂不提供客户端实现，也不发起网络请求。所有通信类型独立于 LLM 的 ChatRequest、ChatRole 和提供商适配器。

## 已实现的数据边界

- `ComfyWorkflow`：UUID、名称、文生图/图生图类型、API 导出的工作流 JSON 对象。只检查非空节点映射及 `class_type` / `inputs` 结构，不验证后端节点、模型和运行能力，也不自动转换画布 JSON。
- `ComfySettings`：单一 `baseUrl`，空值表示未配置。仅 HTTP/HTTPS，允许代理路径前缀，不接受内嵌账号、查询参数、片段。末尾斜杠在保存时移除。
- 工作流保存到统一数据目录 `comfy_workflows/<id>.json`，服务配置保存到 `settings/comfyui.json`，各使用 `schemaVersion: 1`。复用 JsonFileStore；工作流逐文件报告损坏，设置读取失败不得覆盖原文件。
- 共享修改入口为 `comfyWorkflowsProvider` / `comfySettingsProvider`。分类通过 `comfyWorkflowsByTypeProvider` 派生。编辑草稿留在页面，明确保存等待落盘。

## 后续通信层约定（尚未实现）

预期由 `ComfyClient` 和协议类型文件提供以下能力，不依赖 Flutter、Riverpod、角色权限或本地业务 Repository：

| 能力 | 后端接口 | 返回内容 |
| --- | --- | --- |
| 提交执行图 | POST /prompt | promptId 或节点校验错误 |
| 上传输入图片 | POST /upload/image | 后端图片引用 |
| 接收进度 | /ws | 按 promptId 关联的执行事件 |
| 核对执行状态 | GET /history/{prompt_id}、GET /queue | 运行、排队、终态或待确认 |
| 下载结果 | GET /view | 图片内容 |

客户端维持稳定 clientId，并在 WebSocket 与提交请求中一致使用。HTTP/HTTPS 对应 WS/WSS；拼接操作路径时保留 baseUrl 的代理路径前缀。

连接状态与执行状态分离。WebSocket 重连后通过历史与队列核对活动任务，不将断线直接判定为生成失败，不自动重新提交结果不明的请求。节点进度不冒充整张图的精确百分比。

后续由 `ComfyTasksNotifier` 协调任务，以本地任务 ID 管理活动任务，关联 conversationId、toolCallId、promptId，冻结服务地址及工作流快照。只保活活动任务，切换页面不取消，终态后释放资源。首版任务保持仅限应用运行期间，跨进程恢复另行设计。

本地停止等待、删除排队项、打断正在执行的后端任务分别处理；实际取消能力及作用范围需核对后端版本，不能默认 `/interrupt` 仅影响某个会话。状态查询失败或提交响应丢失时保留“待确认”，而非伪装失败或成功。

远端生成完成后由应用协调层下载并保存到现有附件体系；仅在本地保存成功后返回可持久化图片引用。远端生成失败、下载失败、本地保存失败分别报告，保留已知 promptId 以便核对。

## 后续工具层约定（尚未实现）

- `comfy_text_to_image(workflowId, prompt)`。
- `comfy_image_to_image(workflowId, prompt, imageReference)`。
- 工作流 ID、名称、类型可放入工具描述；工具检查类型匹配、真实发送者授权及图片访问权限。发送者身份来自应用，不能取自 LLM 参数。
- 复用现有工具调用循环、记录与结果结构，通过薄分发入口区分 WorkspaceTools / ComfyTools；不把 ComfyUI 业务加入 WorkspaceTools 内部。
- 图片使用附件 ID 或受授权的创作空间相对路径引用，不向 LLM 返回绝对路径或大段 base64。上传图片之前明确检查权限。
- 后续补齐显式的提示词/图片输入绑定和输出节点选择，运行时只修改工作流副本。当前类型标签不代表已具备自动生成能力。
- 本阶段不创建占位客户端、任务 Notifier、工具定义或注册，不返回模拟成功。AI 编辑工作流的工具、鉴权、导入导出及跨重启任务恢复留待后续阶段。

协议参考：[路由](https://docs.comfy.org/development/comfyui-server/comms_routes)、[消息](https://docs.comfy.org/development/comfyui-server/comms_messages)、[API 格式示例](https://github.com/Comfy-Org/ComfyUI/blob/master/script_examples/basic_api_example.py)。
