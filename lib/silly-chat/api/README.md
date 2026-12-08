# API 通信模块

通过 `api.dart` 导入。通信层不依赖 Flutter UI、Riverpod、用户设置或凭据存储；应用桥接与服务商设置见 [新版说明](../README.md#api-设置)。

## 使用

```dart
final connections = ConnectionManager();
await connections.register(ApiConfig(
  id: 'my-provider',
  adapterType: ApiAdapterType.deepseek,
  apiKey: keyFromCredentialStore,
  baseUrl: 'https://api.deepseek.com',
  network: const ApiNetworkOptions(),
));
final client = connections.client('my-provider');
final handle = client.generate(ChatRequest(
  model: selectedModel.id,
  modelOverride: selectedModel,
  messages: [ChatMessage.text(ChatRole.user, '你好')],
));
// 广播事件无重放，generate 后立即订阅。
final subscription = handle.events.listen((event) {
  if (event is TextDelta) print(event.text);
});
final result = await handle.result;
// result 总会完成，失败和取消也保留部分输出。
if (result.state == RequestState.completed) print(result.text);
await subscription.cancel();
await connections.close();
```

`ApiConfig` 仅为运行时连接快照，包含服务商 ID、适配器类型、基础地址、密钥和网络参数；没有配置 JSON 导入/导出或默认模型。`generate` 必须在 `ChatRequest.model` 明确指定模型。基础地址包含版本前缀，但不包含操作路径。

## 协议与模型

- `openaiResponses`：`/responses`，保留现有 OpenAI Responses 的编码、SSE 与加密推理回传。
- `deepseek`：`/chat/completions`，处理 DeepSeek 专用 thinking、工具限制、历史 reasoning_content、模型能力查询和余额。
- `openaiChatCompletions`：通用 `/chat/completions`，不发送 DeepSeek 专用字段，不自动切换协议；支持文本、图片、工具与拒绝内容。兼容服务的具体能力仍由服务端决定。
- `zhipu`：智谱 `/api/paas/v4/chat/completions`，发送 `thinking` 与 `reasoning_effort`，使用 `max_tokens`，服务端仅接受 auto 工具选择；接受但不回传历史推理内容。
- `minimax`：MiniMax `/v1/chat/completions`，发送 `thinking`（adaptive/disabled）、`reasoning_effort` 与 `reasoning_split`，使用 `max_completion_tokens`；工具轮次回传 `reasoning_content`，`none` 工具选择通过不下发工具实现；仅支持图片输入。
- `kimi`：Kimi（Moonshot）`/v1/chat/completions`，K3 采样参数固定，因此不发送 `temperature`/`top_p`/`n`/penalty；思考常开、无 `thinking` 字段，只用顶层 `reasoning_effort`（low/high/max）；使用 `max_completion_tokens`；多轮与工具轮次原样回传 `reasoning_content`；指定函数工具选择与思考不兼容，提前拒绝；仅支持图片输入。
- 两种 Chat Completions 实现只共享响应解码器，编码各自独立。通用实现当前拒绝推理历史回传，避免猜测兼容性。
- 通用 Chat Completions 流式请求开启 `stream_options.include_usage`，解码器独立处理用量块（包括空 `choices`）；DeepSeek 最后内容块和 Responses 终态中的用量统一为 `TokenUsage.inputTokens` 等字段。应用消息只保存本次输入量和窗口快照，不累计通信层用量。
- `ModelDescriptor` 位于 `model_descriptor.dart`，未知能力为 null，不等于不支持。能力优先级为本次请求 `modelOverride`、当前客户端最近发现的非空字段、未知默认值。通信层不再按品牌自动套用静态模型目录；预装和缓存能力由应用按服务商解析后传入。
- `ChatMessage` 保持有序的文本、图像、推理、拒绝、工具调用/结果内容块；工具历史必须完整对应，工具参数须为 JSON 对象。不完整调用不能执行或回放。模块不执行工具。
- 不自动裁剪上下文、估算 token、合并相邻消息或选择用途模型；已知能力用于请求校验。本阶段不发送温度、TopK、TopP 与惩罚参数。

## 生命周期与辅助接口

- `ConnectionManager.client(id)` 必须显式传入服务商 ID；不存在“首个服务商”或默认连接回退。
- 相同快照复用连接。`register` 更换快照后，新请求进入新池，旧客户端通过 `retire()` 停止接收新操作，已有请求完成后关闭。`remove(id)` 显式取消该 ID 的当前及退役连接；`close()` 取消全部请求并等待清理。
- 每个请求独立取消，取消最后一个事件订阅也会停止该请求。`result` 始终返回唯一终态，不另发 stream error；同步配置错误可抛出 `ApiException`。
- `connectTimeout`、`sendTimeout`、`receiveTimeout`、`idleTimeout` 来自应用全局 `ApiNetworkOptions`。响应超时约束等待数据的空闲时间，不限制整个生成总时长。
- `listModels()` 返回远端提供的模型字段，不承诺完整能力信息。`fetchBalance()` 由适配器的 `balanceUri` 决定是否可用：返回 null 时明确报告不支持。辅助请求支持 `ApiCancellation`。
- 余额接口：DeepSeek `GET /user/balance`、Kimi `GET /v1/users/me/balance` 为官方文档接口；智谱 `GET /api/paas/v4/users/me/balance` 与 MiniMax `GET /account/query_balance`（在 `/v1` 之外）为旧版/未公开接口，字段按官方客户端与社区实测解析，可能随账号或 Key 类型变化。`AccountBalance` 统一为「可用标志 + 按币种的总/赠送/充值」，缺失字段归零。
- `testConnection(model: ..., modelOverride: ..., cancellation: ...)` 发送一次简短的真实非流式请求，返回耗时和生成结果，不修改默认模型。请求可能产生服务商用量。
- EOF 缺少结束标记、无效 JSON、网络失败、超时均为失败；服务端的长度上限、内容限制等通过 `finishReason` 保留。模块不自动重试、不记录密钥、不弹窗，也不管理系统后台保活。

协议参考：[OpenAI Chat Completions](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create)、[DeepSeek API](https://api-docs.deepseek.com/)。预装模型信息来自原有基线，随配置文件更新，也可由用户主动刷新列表。

验证：`flutter test --no-pub test/silly_chat/api`。测试使用模拟 HTTP，不请求付费服务；真实 Key 和设备凭据存储需在目标平台联调。
