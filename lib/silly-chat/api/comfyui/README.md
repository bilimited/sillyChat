# ComfyUI 模块

设置 → ComfyUI 管理服务 URL、单图像素上限、文生图/图生图默认工作流插槽和自定义预设。空绑定可保存为草稿，不向 LLM 暴露或用作默认选择。schemaVersion 1 预设明确读为未绑定草稿，再次保存为版本 2；服务配置版本 3，版本 1 明确补入默认像素上限，版本 1/2 补入两个内置默认工作流 ID。损坏实体逐文件报告，未知版本拒绝读取。

## 参数绑定

应用随包提供 `config/builtin_comfy_workflows.json`（目录版本 1），含 QwenImage1（文生图）和 QwenEdit1（图生图）的完整 API 图及绑定。两者为固定 ID 的只读内置预设，直接从应用资源读取、随应用更新，不复制到数据目录。Repository 同时保护写入和删除。自定义预设独立存放在 `comfy_workflows/<id>.json`，支持创建、编辑、删除。旧版内置副本与初始化标记不再参与读取，磁盘原件保留。

内置副本将提示词直接送入编码器，关闭增强链路；图生图默认 25 步、画布跟随第一张参考图，动态输入组支持 1～16 张。保留上传文件中的模型名称和自定义保存节点，图片加载模板改用通用 `input.png`，实际执行时由上传结果替换。文生图 width/height 默认各为 1024。后端仍需安装对应模型与节点。

默认插槽分别保存文生图、图生图工作流 ID，可选择类型匹配、绑定有效的内置或自定义预设。初始选择为对应 Qwen 内置预设。所选预设被删除、改为草稿或类型改变时保留选择并提示不可用，不静默回退。

输入使用完整节点 ID 和 inputs 字段名；冒号及点号原样保留，不解释为对象路径。普通输入可附 expectedClass 校验节点类型变化。

```json
{
  "prompt": {"nodeId": "459:474", "input": "prompt", "expectedClass": "TextEncodeQwenImage21"},
  "negativePrompt": {"nodeId": "526", "input": "value"},
  "steps": {"nodeId": "516", "input": "value"},
  "seed": {"nodeId": "519", "input": "value"},
  "imageSize": {"multiple": 32},
  "images": {
    "nodeId": "459:474",
    "inputPrefix": "images.image_",
    "loaderNodeId": "470",
    "maxCount": 16
  },
  "result": {"nodeId": "461", "field": "images"}
}
```

这是 QwenEdit1 的绑定示例。内置副本已将 516.inputs.value（步数）设为 25，并把 459:458.inputs.latent_image 直接接到 ["459:474", 2]，不依赖自定义尺寸分支；保留的自定义宽高占位值也已由 0 改为 1024。若自行粘贴最初提供的原始 JSON，需作同样调整。编码器的 resolution: 0 则是合法的按参考图尺寸设置。

QwenImage1 文生图绑定：prompt → 459:452.prompt，negativePrompt → 487.value，steps → 488.value，seed → 489.value，result → 节点 461 的 images，省略 images。以上输入字段均位于节点 inputs 中。

prompt 直接绑定编码器会替换原有连线，追溯 result 后剔除无关的增强、预览等分支。只提交所选输出的依赖图，原始预设不会改变。

- 普通参数支持 prompt、negativePrompt、seed、steps、width、height。除 prompt 外均可省略，省略时保留预设值；只接受已配置绑定的参数，不自动随机化 seed。
- `imageSize: {multiple: 32}` 声明图生图的输出画布由首图尺寸决定。此模式不能再绑定 width/height；两者改由上传前处理消费。不传时用首图原尺寸，仅传一边按原比例推算另一边，同时传则使用目标画布。编码器应保持 resolution=0，避免后端再次重设尺寸。
- 固定图片入口："images": [{"nodeId":"470","input":"image"}]，每项必须为 LoadImage.image，调用图片数必须与入口数相同。
- 动态图片组：克隆 loaderNodeId 所指的 LoadImage，按顺序连接到 inputPrefix 加 1 起始的序号。移除运行副本内该组的旧连线，按本次数量重建；最多 16 张，实际数量须符合后端节点版本。该规则适用于 Qwen 的可增长槽位，不会让任意单图节点自动支持多图。
- result 指定后端历史中返回图片文件列表的保存/预览节点，field 当前只支持 images。它不是内部张量输出端口序号。SaveImageAdvanced 必须确实返回该字段，否则改用标准 SaveImage。
- 保存与执行前检查节点、字段、可选 expectedClass、重复绑定、引用环及输入到结果的依赖路径。配置改变后需在真实后端重新验证；输入类型、模型及资源是否可用由后端最终验证。

## 执行与工具

ComfyTasksNotifier.textToImage / imageToImage 是应用执行方法，后者接收经过读取校验的 ImageDraft 列表。任务冻结预设、参数和服务地址，以本地 ID 关联 conversationId、toolCallId、promptId；共享 Notifier 只保留活动任务。

ComfyClient 独立于 Flutter、Riverpod 和 LLM 协议。使用 POST /upload/image、POST /prompt、GET /history/{id}、GET /queue、GET /view；保留代理 URL 前缀。提交前连接 /ws，每个任务的连接和提交共用独立 client_id。WebSocket 接收当前节点与采样步数，断线重连；同时每秒通过 HTTP 查询状态，最终结果始终以历史为准。单次 HTTP 默认超时 30 秒，执行等待 30 分钟。WebSocket 不可用时仅失去细粒度进度，不影响 HTTP 生成。

单图像素上限由设置页对数滑块调整（512²～4096²，默认 1024²，约 105 万像素）。画布超限时宽高同时乘 sqrt(上限/面积)，向下对齐并复查面积，最长边不超过 16384。首图先等比适配到目标画布、居中补不透明白色背景；其余参考图各自限额并保留比例。只上传临时 PNG，不覆盖原图或改变原附件 ID。每张适配 PNG 仍受 10 MB 上限约束。多图逐张限额，不代表整个任务的累计预算。普通宽高绑定的画布也应用上限；默认值可为整数或 PrimitiveInt 引用，无法解析时要求明确提供宽高。未声明画布尺寸能力的自定义工作流无法保证输出面积上限。

提交仅发送一次。响应丢失或异常返回 submission_uncertain，不猜测失败或重新提交。取得 promptId 后，停止本地等待和超时返回 pending 并保留 promptId；不调用全局 /interrupt。找不到任务时继续核对，直到终态或超时。

成功必须经过后端终态、所选输出提取、下载、真实格式/尺寸校验和附件落盘。生成失败、缺失输出、下载失败及保存失败分别报告，保留已知 promptId。图片沿用附件上限（单张 10 MB、3200 万像素），单次最多接收 16 张结果。多附件写入不是事务；部分落盘后失败仍报告失败，使用后端历史核对，不自动重跑。

工具入口：

```text
comfy_text_to_image(prompt, workflowId?, parameters?)
comfy_image_to_image(prompt, imageReferences[], workflowId?, parameters?)
```

parameters 可含预设支持的 negativePrompt、seed、steps、width、height。省略 workflowId 时使用该类型的默认插槽；显式指定时使用指定预设。默认预设无效时返回 default_workflow_unavailable。工具描述提供默认 ID、有效预设的 ID、名称、图片数量上限和参数能力。成功返回 {ok, promptId, imageReferences}，能确定画布时附 imageSize；错误返回 code/message，已知时带 promptId。采样进度只保留在活动任务中，不写入工具结果或消息历史。

聊天通过 ChatTools 分发，复用现有工具循环。助手编辑页可以单独授权两种图像工具；完整角色不能调用。读取、上传、提交和保存前重查真实发送者授权。附件 ID 只允许当前会话路径已有图片及成功 ComfyUI 工具结果；创作空间图片使用 workspace:相对路径，遵守同一目录授权和链接限制。LLM 参数不能伪造发送者或可信附件范围。

结果持久化在工具调用记录中，进度在工具卡片内部显示，折叠参数详情仍可见。生成图片在卡片外按原比例展示，最长边最多 480 逻辑像素并适应窄屏，可点击查看大图。预览与大图提供保存到本机、保存到工作空间和引用到输入框按钮；工作空间同名文件要求改名，不覆盖原件。引用复用原附件 ID、不自动发送，遵守 8 张草稿上限并去重。进度与图片操作不随工具详情隐藏。后续调用可引用结果继续编辑。工具结果按引用回放，不自动将生成图片作为视觉输入发送给 LLM；用户发送图片时，在组装请求时为每个图片 part 紧邻添加 `[图片引用：ID]` 文本，不修改原消息正文。聊天 Notifier 在生成期间保活，切换页面不取消任务；停止回复只停止本地等待。应用退出后不自动恢复或重放工具。

尚未实现：AI 编辑预设、鉴权、工作流导入导出、生成中的图片预览帧、后端任务取消及跨进程恢复。

协议参考：[路由](https://docs.comfy.org/development/comfyui-server/comms_routes)、[结果读取示例](https://github.com/Comfy-Org/ComfyUI/blob/master/script_examples/websockets_api_example.py)、[Qwen 多图节点](https://github.com/Comfy-Org/ComfyUI/blob/master/comfy_extras/nodes_qwen.py)。
