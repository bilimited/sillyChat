# 动态界面（草案）

让模型在回复里直接产出一段声明式界面，由 App 用原生 Flutter 组件渲染，点击再回到对话。
渲染层选 **rfw 2.0.0**（`package:rfw`，Flutter 官方团队维护），只作为 Markdown 的一种新围栏块存在。

## 一、可行性与边界

已验证（本机 Flutter 3.47.9 / Dart 3.13.7 / rfw 2.0.0，与 `material_ui ^1.13.0` 同源，无拆包冲突）：

- 文本库 `parseLibraryFile()` → `Runtime.update()` → `RemoteWidget` 渲染，链路可用；
- 自定义本地组件可读 `Theme.of(context)`，天然跟随明暗主题与 MiSans；
- `...for` 遍历 `data.` 数据、`switch` 分支、`set state.` 局部状态、`event` 回传宿主均可用；
- 解析开销：650B ≈ 0.3ms，3KB ≈ 2.6ms（JIT，AOT 更低）。每消息解析一次完全可接受；
- 语法错误由 `parseLibraryFile` **同步抛出**，可捕获后降级；未知组件名走内部 `_buildErrorWidget`，只报错不崩。

不能做的（rfw 固有限制，与需求不冲突）：页面转场、自定义绘制（图表要自己做组件）、拖拽类手势动画、`if` 条件（只有 `switch`）。

## 二、接入方式

不改 vendored 的 Markdown 渲染器，只加一层围栏识别：

1. 新增 `lib/silly-chat/widgets/generated_ui/`：
   - `ui_library.dart`：静态 `LocalWidgetLibrary`（下节组件目录），所有组件读主题、不接样式参数；
   - `generated_ui_block.dart`：`StatefulWidget`，`initState` 建 `Runtime` + `update` 一次，
     `didUpdateWidget` 内容变了才重解析，`dispose` 释放 `Runtime`；
   - 外层 `RepaintBoundary` + 固定内边距，宽度跟随气泡，高度自适应。
2. `MarkdownDocument._split()` 已有按行扫描、跳过围栏、把独占行切成 preview 段的逻辑。
   在 `fence` 关闭时，若语言为 `ui`，把整块内容切成 `_Segment.preview(..., GeneratedUiBlock(code: ...))`。
   流式未闭合时什么都不做，仍走普通代码块，闭合后再换。
3. `onEvent` 统一映射：`reply`（作为用户消息发出）、`copy`、`open`（外链/文件引用）、`value`（写回该消息的 data）。
4. 解析失败 / 组件不存在：退回渲染原代码块，附一行灰色小字，不打断对话。
5. 布局兜底：消息正文被 `SelectionArea` 包着，一次布局断言会让整棵树停在
   NEEDS-LAYOUT，随后选中区的微任务取 `size` 失败，一条消息的错会滚成全屏报错。
   所以 `UiRow` / `UiMetric` / `UiBar` 在无界宽度下自动退成竖排，且编译前拦掉
   `Scaffold`、`ListView`、`GridView`、`Expanded`、`Spacer`、`Stack`、`Positioned`、
   `Intrinsic*`、`Table` —— 这些都是「拿到无界约束必炸」的组件。

每消息一个 `Runtime`（随 widget 释放），避免全局 `Map` 泄漏；同一个 `LocalWidgetLibrary` 静态复用。

## 三、给模型的说明（可直接作为提示词片段）

### 3.1 什么时候用

只在「信息适合用结构和交互表达」时用：数据对比、进度、多选一、参数调节、清单勾选。
纯叙述、解释、代码、长文一律用 Markdown。整条回复最多 2 个界面块，块外用 Markdown 写说明，
不要把整条回复塞进界面。

### 3.2 输出格式

一个 ```` ```ui ```` 围栏，里面是一个完整的 rfw 文本库：`import` 若干行，加**恰好一个** `widget root`。

````
```ui
import core;
import ui;

widget root = UiCard(
  title: "标题",
  child: Column(mainAxisSize: "min", children: [ ... ]),
);
```
````

### 3.3 语法速查

| 写法 | 说明 |
| --- | --- |
| `import ui;` / `import core;` | 引入组件库；用 `Column`/`Row` 才需要 `core` |
| `widget root = 组件(...);` | 根组件，名字必须叫 `root` |
| `args.x` | 本组件收到的参数（只在自定义 `widget` 体内用） |
| `data.x` | App 注入的运行时数据（本次不用） |
| `state.x` | 局部状态，需在 `widget root { open: false } = ...` 声明 |
| `...for item in 列表: 组件(...)` | 展开循环，只能写在 `[...]` 里 |
| `switch state.x { 值: 表达式, default: 表达式 }` | 唯一的分支写法，没有 `if` |
| `set state.x = 值` | 修改状态，用于 `onPressed` 这类回调位 |
| `event 'ui.action' { kind: "reply", text: "…" }` | 事件，只有名字和参数，没有逻辑 |
| `["前缀", data.x, "后缀"]` | 文本拼接（`Text` 的 `text` 收字符串或列表） |

字面量：字符串 `"…"`、整数 `12`、小数 `12.5`、布尔 `true/false`、列表 `[a, b]`、映射 `{ k: v }`。
**没有** `null`、没有算术、没有字符串方法。

### 3.4 可用组件

只有下列组件，参数名必须一字不差；**不写颜色、字号、边距、宽高**，样式由 App 决定。

| 组件 | 参数 | 用途 |
| --- | --- | --- |
| `UiCard(title?, child)` | `title` 标题，`child` 内容 | 根容器，必用 |
| `UiText(text, role?, tone?)` | `role`: `title`/`body`/`caption`；`tone`: `normal`/`muted`/`accent`/`danger` | 文字 |
| `UiRow(label, value, hint?)` | `hint` 右侧补充说明 | 左标签右值的一行 |
| `UiMetric(label, value, delta?)` | `delta` 形如 `"+12%"`，带正负号 | 大号数字指标 |
| `UiBar(label, value, total?)` | `total` 缺省 100 | 进度/占比 |
| `UiTag(text, tone?)` | 同 `UiText` 的 `tone` | 小标签 |
| `UiButton(label, onPressed, kind?)` | `kind`: `primary`/`text` | 按钮，`onPressed` 必须是 `event` 或 `set state.` |
| `UiGap(size?)` | `size` 缺省 12 | 垂直间距 |
| `Column`, `Row` | `children`，`mainAxisSize: "min"` | 布局，仅此两个 |

### 3.5 硬性规则

1. 根必须是 `UiCard`；嵌套不超过 3 层；可见条目不超过 10 条。
2. 禁止 `Scaffold`、`ListView`、`GridView`、`Expanded`、`Spacer`、`Stack`、`Positioned`、`Container`、`Image`、裸 `Text`。
3. 文案单条不超过 40 字，整个块不超过 1200 字符。
4. 事件只有一种名字 `ui.action`，`kind` 只能是 `reply`、`copy`、`open`、`value`。
5. 不写样式参数，不写颜色值。想要强调用 `tone`。
6. `Row` 里只放 `UiText`、`UiTag`、`UiButton`；`UiRow`、`UiMetric`、`UiBar` 放进 `Row` 会退化成竖排（能显示，但排布不是本意）。
7. 没有把握就别输出界面块——退回 Markdown 比给出半成品好。

### 3.6 示例

信息卡：

```ui
import core;
import ui;

widget root = UiCard(
  title: "上海 · 三日天气",
  child: Column(
    mainAxisSize: "min",
    children: [
      UiRow(label: "今天", value: "18°", hint: "多云"),
      UiRow(label: "明天", value: "21°", hint: "晴"),
      UiRow(label: "后天", value: "16°", hint: "小雨"),
      UiGap(),
      UiTag(text: "建议带伞", tone: "accent"),
    ],
  ),
);
```

指标 + 进度：

```ui
import core;
import ui;

widget root = UiCard(
  title: "本月预算",
  child: Column(
    mainAxisSize: "min",
    children: [
      UiMetric(label: "已用", value: "¥3,240", delta: "+8%"),
      UiGap(),
      UiBar(label: "餐饮", value: 1240, total: 2000),
      UiRow(label: "剩余", value: "¥760"),
    ],
  ),
);
```

选择按钮（点击后作为用户回复发回对话）：

```ui
import core;
import ui;

widget root = UiCard(
  title: "选一个方向",
  child: Column(
    mainAxisSize: "min",
    children: [
      UiText(text: "我按你选的方向继续写。", role: "caption", tone: "muted"),
      UiGap(),
      UiButton(
        label: "更克制",
        kind: "primary",
        onPressed: event 'ui.action' { kind: "reply", text: "更克制一点" },
      ),
      UiButton(
        label: "更戏剧化",
        onPressed: event 'ui.action' { kind: "reply", text: "再戏剧化一些" },
      ),
    ],
  ),
);
```

局部展开（不往返模型，只改本地状态）：

```ui
import core;
import ui;

widget root { open: false } = UiCard(
  title: "三条要点",
  child: Column(
    mainAxisSize: "min",
    children: [
      UiText(text: "结论先行，细节按需展开。", role: "body"),
      UiGap(),
      UiButton(
        label: "展开细节",
        kind: "text",
        onPressed: set state.open = true,
      ),
      switch state.open {
        false: UiGap(size: 0),
        default: Column(
          mainAxisSize: "min",
          children: [
            UiRow(label: "一", value: "…"),
            UiRow(label: "二", value: "…"),
            UiRow(label: "三", value: "…"),
          ],
        ),
      },
    ],
  ),
);
```

## 四、精简提示词

日常挂载用这段就够（长版规则见 §三，出问题再补）：

````text
你可以在回复里嵌一段可交互界面，用 ```ui 围栏包住，内容是 rfw 文本库。

只在信息适合结构化表达时用：数据对比、进度、多选一、清单。
整条回复最多 2 块，块外仍用 Markdown 说明；纯叙述、代码、长文不要用界面。

硬性规则：
- 围栏内先 import ui;（要用 Column/Row 再 import core;），然后定义唯一的
  widget root = ...；根节点必须是 UiCard
- 只用这些组件，参数名一字不差：
  UiCard(title, child)  UiText(text, role, tone)  UiRow(label, value, hint)
  UiMetric(label, value, delta)  UiBar(label, value, total)  UiTag(text, tone)
  UiButton(label, onPressed, kind)  UiGap(size)  布局用 Column / Row
- Column、Row 必须写 mainAxisSize: "min"
- role: title / body / caption；tone: normal / muted / accent / danger；
  kind: primary / text（UiButton）
- 不写颜色、字号、边距、宽高；禁止 Scaffold、ListView、Expanded、Stack、
  Positioned、Container、裸 Text
- 嵌套不超过 3 层，可见条目不超过 10 条，单条文案不超过 40 字
- 点击用 onPressed: event 'ui.action' { kind: "reply", text: "要发出去的话" }；
  kind 只能是 reply / copy / open / value；copy 要带 text，open 要带 url
- 没把握就用普通 Markdown，不要给半成品

示例：
```ui
import core;
import ui;

widget root = UiCard(
  title: "本月预算",
  child: Column(
    mainAxisSize: "min",
    children: [
      UiMetric(label: "已用", value: "¥3,240", delta: "+8%"),
      UiGap(),
      UiBar(label: "餐饮", value: 1240, total: 2000),
      UiButton(
        label: "看看怎么省",
        onPressed: event 'ui.action' { kind: "reply", text: "帮我想想怎么省" },
      ),
    ],
  ),
);
```
````

## 五、视觉扩展的可行性（边框 / 阴影 / 渐变 / Stack / SVG / 字体）

结论先说：**结构上几乎都能表达，值表达和容错上大多不能直接开放。**
下面每条都在本机真跑过（rfw 2.0.0，320px 消息宽度，`buildAppTheme` 下）。

### 5.1 按能力分级

| 能力 | rfw 原生 | 实测结果 | 建议 |
| --- | --- | --- | --- |
| 卡片边框 / 圆角 / 阴影 / 渐变 | 是，`Container(decoration: {...})` | 0 异常 | 不开放 `Container`，改成 `UiCard` 的受限参数 |
| 纯色 / 渐变填充 | 是（`BoxDecoration.gradient` 支持 linear / radial / sweep） | 0 异常 | 同上 |
| 简单形状（圆形、圆角矩形） | 是，`decoration.shape: "circle"` | 0 异常 | 开放；环形 / 折线要 `CustomPaint` |
| Stack + 定位 | 是，但**父级无界必崩** | 放进 `UiCard` 9 条异常、放进 `Column` 13 条 | 不开放裸 `Stack`，给有界的 `UiStack` |
| 字体大小 / 粗细 / 字距 / 行高 / 颜色 | 是，`Text(style: {...})` | 0 异常 | **最该开放**，包进 `UiText` 限制上下限 |
| SVG | 要 `flutter_svg`，本地组件可桥接 | 渲染成功，含 `colorFilter` 换色 | 优先级最低，只给用户素材 |
| 图片 | 是，`Image(source: "https://…")` 或资源路径 | 可用 | 不给模型，模型能塞追踪像素 |

### 5.2 「和 Flutter 原生相似」只在结构上成立

组件名、参数名、嵌套方式确实是同一套；但**值**的表达方式差得远，这是模型最容易写错的地方：

| Flutter | rfw 文本 | 写错的后果 |
| --- | --- | --- |
| `Color(0xFF4C6FFF)` | `0xFF4C6FFF` | 写成 `"#4C6FFF"` → 静默变黑 |
| `EdgeInsets.all(12)` | `[12.0]` | 写成 `12` → **静默无内边距** |
| `BorderRadius.circular(12)` | `[{ x: 12.0 }]` | 写成 `{ x: 12.0 }` → **静默变直角** |
| `FontWeight.w600` | `600` | 写成 `"w600"` → 静默回默认 |
| `Alignment.topLeft` | `{ x: -1.0, y: -1.0 }` | 直写 `"topLeft"` → **静默 null** |
| `Positioned(left: 8)` | 只有 `start` / `end` | 写 `left:` → **静默贴左上** |
| `if (x) ...` | 无 | 只能 `switch` |
| `a + b` | 无 | 算不了，只能写死数值 |

要点：**rfw 对未知参数、类型不符的参数一律静默忽略**，不抛错。所以「写错」大多不表现为崩溃，而是界面悄悄变样——模型自己也发现不了。这比崩溃更难查。

### 5.3 失败谱系（决定哪些能开放）

- **硬崩**（一条消息变成全屏报错，因为外层是 `SelectionArea`）：
  `Stack` 无界父级（`size.isFinite` 断言）、`Positioned` 不在 `Stack` 里（`ParentDataWidget`）、
  渐变少于 2 色（`colors.length >= 2`）、`colors` 与 `stops` 长度不等、负数尺寸（`negative minimum width`）。
- **静默无效**：上表那些写法。不报错、不降级，只是没生效。
- **视觉错**：写死浅色/深色（暗色模式下看不清）、`width` 超过气泡宽度（溢出条纹）、字号过大破坏行高。

开放任何一项自由度，都要先回答「它落在这三类的哪一类」。

### 5.4 建议的三层结构

**L0 语义组件**（现状）：`UiCard` `UiText` `UiRow` `UiMetric` `UiBar` `UiTag` `UiButton` `UiGap`。默认路径，主题自适应，模型零决策。

**L1 外观参数**（新增，性价比最高）：参数加在现有组件上，不引入新组件。
- `UiCard(accent, fill, border, radius, shadow, gradient, padding)`
- `UiText(size, weight, tone, color, align, maxLines)`
- `UiBar(height, corner, fill)`

颜色策略是这里的关键：**让模型给一个 `accent`，组件自己派生整套配色**——
填充 = `accent` 12% 叠在 `surface` 上，边框 = 30%，文字 = 主题前景，阴影 = accent 20%。
模型只写一个色，明暗两套都成立，同时避免「写死背景色在暗色模式下翻车」。
`radius` / `size` 做 clamp（如 0–24、10–28），越界取边界值而不是报错。

**L2 受限布局 / 图形**（新增，需要时会用，但由我们保证有界）：
- `UiStack(width, height, layers: [...])`：内部固定包 `SizedBox`，位置用 `topStart` / `center` / `bottomEnd` 这类枚举加 `inset`，不给 `Positioned` 坐标。
- `UiShape(kind, values, size, tone)`：`kind` 取 `ring` / `sparkline` / `donut`，内部 `CustomPaint`，零依赖，取主题色。
- `UiIcon(name)`：精选 40 个左右图标名 → `const IconData` 映射（保持 icon tree-shaking）。比 SVG 便宜得多，覆盖八成场景。

**不开放清单**：裸 `Container`、`Positioned`、`Expanded`、`Image`、`Text`、`Scaffold`、`ListView`、`Stack`。
每条都对应一个具体理由：无界崩溃、静默失效、或安全面（`Image` 能发任意请求）。

### 5.5 成本

同样一张卡片的三种写法，实测：

| 写法 | 字符数 | 解析 |
| --- | --- | --- |
| 目录式（现方案） | 332 | 180µs |
| 目录 + 外观参数（L1） | 746 | 585µs |
| 自由 Flutter 语法 | 859 | 745µs |

解析从来不是瓶颈（毫秒以下）。真正的成本是**输出 token**（+125% ~ +159%）和**错误率**。
所以「加外观参数」要克制：参数不是越多越好，每多一个都是模型多一次写错的机会。

### 5.6 SVG 的具体结论

可行，但得不偿失，理由按实际踩到的顺序：

1. `flutter_svg 2.5.1` 要 Flutter ≥3.44 / Dart ^3.12，本项目满足；一次引入 **5 个新包**（`vector_graphics*`、`xml` 等）。
2. RFW 字符串**不允许换行**，只能外层单引号 + 内层双引号写成一行。多行 SVG 直接解析失败——第一次验证我就是这么挂的。
3. 运行时要把 XML 编译成 vector_graphics 二进制，测试环境首帧 300ms 量级；相同字符串有全局缓存（`svg.cache`，键含主题和 colorFilter），重复渲染才便宜。
4. 安全面：SVG 里的 `<image href>` 会真的发网络请求（依赖 `http`）。要开放就得先剥掉外部引用，等于自己写一个 SVG 白名单。

模型自己写 SVG 的收益，`UiIcon` 加 `UiShape` 能拿到八成，成本是零依赖、零新语法。**SVG 更适合作为「用户素材」的入口**（剪贴板/附件里的图），而不是让模型凭空生成路径数据。

### 5.7 如果将来确实需要更大的自由度

正确路径是换渲染层到 A2UI / `genui`：它有 schema 校验和 `allowedParents` / `allowedChildren` 层级约束，
能把「模型写了非法结构」变成编译期拒绝而不是运行时崩溃，也支持增量流式渲染。
前提是组件目录已经按 catalog 形式沉淀好——L0 / L1 的划分正好是那份 catalog 的雏形。

## 六、待定项

- 组件目录先定 8 个，跑通后再补 `UiSlider`（需要局部状态 + 松手回传）、`UiChart`（自定义绘制，rfw 表达不了，必须写原生组件）。
- 若以后要「边生成边渲染」，rfw 不支持增量解析，需换成 A2UI / `genui`：它按 JSON 消息流增量更新、带 schema 校验和父子层级约束。
  届时组件目录与事件协议可按 A2UI 的 catalog 形式平移，提示词改动不大，所以先做 rfw 不会白做。
- 是否需要把界面块单独存进消息模型（而非只存在正文里），影响重发、编辑、导出。
