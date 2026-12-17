# DSH Mobile 移动端设计与技术方案

> 手机端控制电脑端 DSH(DeepSeek Harness,web 版 + 桌面版)的跨平台 App。
> 电脑侧装插件转发,任务在电脑本地执行,手机看/操作会话。
> 本文是设计与技术基线;与本文冲突的实现视为需要先改本文再改代码。

---

## 1. 定位与目标

- **手机负责控制,电脑负责执行。** 不是云端远控电脑;会话、任务在电脑本地跑,手机通过插件转发看进度、发消息、审批。
- **通用插件、多用户**(非纯自用)。
- **体验优先**:原生级手感 + 三端(iOS / 安卓 / 鸿蒙)视觉规格一致 + 立足 DSH 真实能力与术语的原创移动视觉系统 **Crisp Ocean Craft（深海极简工程美学）**。
- **不做**(第一版):Admin、账单、知识库、MCP/Skill 的复杂编辑(与 DEEIX 移动端边界一致,见其 `docs/ARCHITECTURE.md`)。
- **应用名 = `DeepSeek Harness`**,定义一处(`app/lib/ui/dsh_brand.dart` 的 `kAppName`)、
  显示六处:安卓 `android:label`(原生资源里手写同一串)、iOS `CFBundleDisplayName`、
  `MaterialApp.title`、抽屉头部那一行、顶栏没有会话标题时的兜底、**会话里助手说话者的名字**。
  **品牌图 = DSH 桌面端那枚鲸鱼**(源 `D:\sudy\github\deepseek-harness\apps\desktop\resources\icon.png`),
  显示位置四处:
  - 启动图标:`mipmap-*/ic_launcher.png`(48/72/96/144/192)+ 自适应前景
    `mipmap-*/ic_launcher_foreground.png`(108/162/216/324/432,内容占画布 66%),底色 `#FFFFFF`;
  - 侧边抽屉头部 logo、会话流里的「助手」头像:同一个 Flutter 控件
    `app/lib/ui/dsh_brand.dart` 的 `DshBrandMark`(白底圆角方 + `assets/brand/dsh-whale.png`);
  - 新会话页 headline 仍用图标字体的 `fishLogo`(DSH Web 那里就是一枚线性 logo,不是位图)。
  取舍见 `.agents/notes/implemented/2026-10-23-app-name-and-icon-from-dsh.md`。

---

### 渲染策略:原创深海极简（Crisp Ocean Craft），语义锚定 DSH

DSH 桌面是宽屏工程工作台，移动端放开「逐像素照搬桌面皮肤」的束缚，建立原创的 **Crisp Ocean Craft** 视觉系统，同时把能力与语义牢牢锚定在 DSH 真实协议上：

- **语义守恒（严格来自 DSH）**：信息真值、术语（如 `标准模式` / `聊天模式` / `PTC 模式` / `极简模式` / `创造模式`）、状态语义、权限与审批边界、统一「会话面板」分组（`ui-session-panel`）全部 100% 源自 DSH 真实协议与投影，严禁伪造任何字段或假 0。
- **视觉升级（原生移动工程美学）**：DeepSeek 深海蓝核心强调色、冰川白画布与黑曜石深色双主题、无框轻步骤披露、冰蓝行内代码胶囊、柔和弥散阴影与轻液态玻璃固定外壳；杜绝框套框、通栏硬底线、输入框滚动条与社交 IM 彩色圆头像。

一句话:**DSH 决定「真实能力与术语」，Crisp Ocean Craft 决定「移动原生质感」。**

### 移动端交互与布局规范(不是把桌面缩小)

移动端按手机与平板的触控习惯组织交互壳：

- **触摸目标 ≥44×44dp**：顶栏按钮、底栏 Tab、状态入口、输入区图标与展开钮的实际可点区域不随图标或字号缩小。
- **拇指热区**：一级导航（手机 3 Tab 底栏）、发送、审批与输入区选项底部锚定；进入对话页/二级详情页自动收起底栏，避免与输入卡叠罗汉。
- **浮层跟随入口**：全局 `+` 弹选项目新建 Sheet，筛选弹分组/排序/归档 Sheet，会话面板与统计详情用底部圆角 Sheet。
- **手势**：列表左滑归档、长按拖动排序、下拉刷新；消息长按出操作菜单。所有核心入口都有显式按钮，手势只做快捷方式。
- **原生组件**：分段控件、bottom sheet、下拉刷新、SnackBar/Toast、系统级图片查看器（捏合缩放）、键盘感知（输入栏随键盘上移）。
- **安全区**：适配刘海/灵动岛与底部 Home 指示条；输入栏、贴边毛玻璃底栏吃 safe-area inset。
- **一屏一焦点**：手机按「首页（项目 | 动态）→ 对话页 → 会话面板/详情」分层；平板 `≥768dp` 走 `LayoutBuilder` 常驻双栏。

一句话:**手机分层聚焦、平板双栏常驻，所有交互遵循原生触控直觉。**

---

## 2. 总体架构 —— 反向连接 + 哑中转(为什么不需要内网穿透)

家用/办公电脑在 NAT 后面,没有公网 IP。让"手机连进电脑"要内网穿透,痛且不安全。正确做法是**两侧都主动连出到中转**:

```text
[手机 App]  ⇄(WS)⇄  [中转 Server(公网)]  ⇄(WS)⇄  [电脑侧桥接]  ⇄  [DSH]
   连出              不存内容、不解析语义            连出          本地执行
```

- **中转是哑转发器**:不存会话内容、不解析语义、不分配修订号,只做配对鉴权、按连接转发、有界重放窗口与推送投递 → 不配路由器、不要公网 IP、不要内网穿透。
- **电脑侧是唯一真值源**:每个会话的修订号由电脑侧分配并落盘;重连只有两种结果——完整增量,或明确要求基线快照,不存在"大概补上了"。
- **载荷端到端加密**(X25519 协商 + AEAD 封箱):中转只读路由元数据,连"这一帧是发消息还是改密钥"都看不到。
- **锁屏/被杀只发敲门式推送**(待审批、待回答、任务终结、轮次失败四类,一律是给用户看的通知、不做静默推送),正确性由"回到前台无条件补课"保证 → 推送丢了也不丢状态。
- 通道契约(信封、配对、恢复语义、存储边界、推送与前台优化)见 `subsystems/remote-channel.md`;取舍与否决方案见 `.agents/notes/proposed/2026-09-30-remote-channel-reverse-ws-e2ee.md`;可行性、优越性、协议待补项与可复现实测见 `channel-review-notes.md`。
- 参考实现是 `Agents-Anywhere`(Client ⇄ Server ⇄ Connector ⇄ DSH,可自托管):**照它的分层思路自研**,并在四处做得更好——后台任务作为一等公民投影、审批按 DSH 真实动作集、设备配对不做账号体系、内容端到端加密且中转不长期存内容。

### 安全底线(公网中转必须做)
- TLS 全程加密;**配对码一次性、5 分钟有效**;身份由电脑侧判定,中转只转发与记账。
- 手机侧设备私钥与刷新令牌存 iOS Keychain / 安卓 Keystore / 鸿蒙密钥库;访问令牌只存内存;WS 升级用一次性 ticket,令牌不进 URL 与日志。
- **设备可吊销**:电脑侧删除设备公钥即失效。DSH 远控权限很高,插件侧要做**操作白名单 + 审批**,默认不放开高危操作。

---

## 3. 技术栈决策:Flutter(含鸿蒙 ohos fork)

| 维度 | 结论 |
|---|---|
| 覆盖三端 | 一套 Dart 代码 → iOS / 安卓 / 鸿蒙。鸿蒙走 CPF-Flutter 维护的 Flutter OHOS fork(`flutter_flutter`,由 OpenHarmony 跨平台框架 PMC 下属 Flutter SIG 主导的开放社区组织)。 |
| 体验 | 自绘引擎(Skia/Impeller),120fps,三端视觉规格一致(渲染后端不同:鸿蒙由 `buildinfo.json5` 控制、模拟器不支持 Vulkan),复杂时间线/甘特/流式动画好控。 |
| 已排除 | RN+RNOH(鸿蒙滞后上游、三方库仅约 205/368 适配)、uni-app(复杂 UI 天花板)、纯原生三端(3 套代码维护不起)、WebView 薄壳(手感将就)。 |
| 代价 | DSH 的 Markdown/代码高亮/时间线/甘特要用 Dart 重写。**用第 5 节抽出的真实 token + 组件规格**保证"重写=换语言,不是重设计"。 |

**鸿蒙现实**:纯血鸿蒙(HarmonyOS NEXT/5)不兼容安卓 APK,是独立 ArkTS/ArkUI 栈 → 原生安卓覆盖不了,必须跨平台框架。SDK 在 **CPF-Flutter**(AtomGit,由 Flutter SIG 主导;旧组织 `openharmony-tpc` / `openharmony-sig` / `OpenHarmony-Flutter` 已整体迁入并停更),稳定版本按 tag 发布,当前最新稳定线基于上游 **3.41.9**(`3.41.10-ohos-1.0.1` / `3.41.9+ohos-1.0.2`),其规划滞后 4 个月(3.35 线为 7 个月)→ **锁 3.41 线**;三方库选型以 CPF-Flutter 的适配清单为闸门,详见 `subsystems/remote-channel.md`。**注意 tag 有两种命名格式并存**(`3.41.10-ohos-1.0.1` 与 `3.41.9+ohos-1.0.2` 是同一条线),写依赖时按实际存在的 tag 为准。另外 **Dart build hooks(native assets)在 OHOS 上不可用**,需要原生库时走 `plugin_ffi` + `externalNativeOptions` 或预编译 so。

---

## 4. 工程结构

```text
dsh-mobile/
├── app/                      Flutter 应用(唯一 UI 与业务)
│   ├── lib/
│   │   ├── core/             纯 Dart 零平台依赖:通道客户端、流帧解析、恢复引擎、消息 reducer
│   │   ├── data/             DTO / 协议编解码(对齐 protocol/ fixtures)、存储与密钥的注入接口
│   │   ├── model/            共享领域模型:session / device / timeline item / usage / context
│   │   ├── wire/             ★ 线上形状的唯一解码层(RPC 面 + 事件字段)
│   │   ├── theme/            ★ 从 DSH 抽出的 DshTheme(第 5 节)
│   │   ├── ui/               screens + widgets(逐屏,第 7 节,不含平台分支)
│   │   ├── platform/         ★ 各端实现与装配点:端口 `<能力>.dart` / 实现 `<能力>_<端>.dart` / 兜底 `<能力>_memory.dart`
│   │   └── main.dart
│   ├── android/ ios/         壳工程;各端原生代码只住在这里(鸿蒙壳工程尚未创建)
│   ├── windows/              桌面调试壳(`flutter run -d windows`)
│   └── tools/                多端边界校验脚本
├── mock/proto/               交互基线原型(唯一入口 index.html)
├── protocol/                 通道规格唯一源:信封定义 + fixtures + 向量 + 校验脚本(两侧共用)
├── connector/                电脑侧:DSH 插件(薄适配层,自己持有出站长连接)
├── relay/                    中转服务:配对、转发、有界重放窗口、推送投递
└── docs/                     本文档、子系统规范与 cookbook
```

通道四件的职责与契约见 `subsystems/remote-channel.md`;多端边界(核心零平台分支、平台实现只住 `lib/platform/`、边界规则)见 `subsystems/app-platform-boundaries.md`;电脑侧与中转的落地设计见 `subsystems/connector-and-relay.md`,手机端客户端见 `subsystems/app-channel-client.md`,开工步骤与验证命令见 `cookbook/channel-bootstrap.md`。

分层依赖只向下:`ui → core/model`,`data → model`,`core` 零平台依赖(I/O 注入,可在纯 Dart 单测)。参考 DEEIX 的 `packages/core` 与 AA 的 `android/ARCHITECTURE.md` 分层。

### 鸿蒙接入要点
- 用 Flutter OHOS fork 的 SDK + DevEco Studio;`ohos/` 是 ArkTS 宿主工程,加载 Flutter engine。
- CI 里鸿蒙目标单独一条流水线(与 iOS/安卓的 `flutter build` 分开)。
- 三方库风险:选 Flutter 插件时优先挑纯 Dart 或已适配 OHOS 的;涉及原生能力(推送、安全存储、相机)的插件要确认鸿蒙实现或自己写 ohos platform channel。

---

## 5. 设计系统（Crisp Ocean Craft 双套 token → Flutter）

移动端采用 **Crisp Ocean Craft（深海极简工程美学）** 浅/深双主题 token，作为对 DSH 桌面 `design-platform.css` 的**有意偏离**（原因：桌面低对比灰层与重 1px 边线在手机高反光屏与触控密度下显脏且层次弱）。所有 Flutter 界面只消费 `context.dshColors`（`app/lib/theme/dsh_colors.dart`），严禁裸 hex。

### 5.1 颜色（浅色主推 + 黑曜石深色）

| 语义角色 | 浅色（冰川白） | 深色（黑曜石） | 说明 |
|---|---|---|---|
| 根画布 / 侧栏 | `#F6F7FB` | `#0C0E13` | 首页底画布与平板左侧栏 |
| 对话画布 | `#FFFFFF` | `#0C0E13` | 干净阅读面 |
| 浮层白卡 / layer1 | `#FFFFFF` | `#141720` | 柔和弥散阴影，无重灰外框 |
| 抬升表面 / layer2 | `#F0F2F7` | `#1C202B` | 深色配顶部 `0.5px` 极细高光 |
| 用户气泡（底 / 字） | `#EEF2FF` / `#131B36` | `#1C2542` / `#EEF2FF` | 轻海蓝底，告别灰气泡 |
| 分隔 / 描边 | `rgba(15,23,42,0.075)` | `rgba(255,255,255,0.085)` | 发丝级轻边，禁止通栏硬底线 |
| 主 / 次 / 弱 / 说明文字 | `#10141F` / `#434B5C` / `#646E82` / `#8B95A8` | `#F2F4F8` / `#B6BFCE` / `#8792A6` / `#636D80` | 正文与常规说明对实际表面均须 ≥4.5:1 |
| 深海蓝强调色 | `#3B5BFF`（柔底 10%） | `#5C7CFA`（柔底 17%） | DeepSeek 品牌识别色 |
| 行内代码胶囊（底 / 字） | `#EEF2FA` / `#26439E` | `rgba(92,124,250,0.14)` / `#9DB5FF` | 冰蓝灰胶囊 |
| 状态色（成功 / 警告 / 危险） | `#16A34A` / `#D97706` / `#DC2626` | `#22C55E` / `#F59E0B` / `#EF4444` | 各自配 10%–16% 柔底 |

**对比度底线**：浅/深两套主题里的正文、次要、弱化、说明文字对其承载的实际不透明表面均由单测强制校验 **≥4.5:1**（若需微调说明色深浅，以通过 ≥4.5:1 为准）。

### 5.2 角色 / 徽标色(时间线、轨迹)

来源:`ui-trajectory/.../TrajectoryTable.module.css`。

| 角色 | 文字 | 底色 |
|---|---|---|
| 上下文 context | 绿 `#22C55E`(与次文字 mix) | 深绿 `#233C2C` |
| 助手 assistant | 紫(蓝 `#5686FE` 60% mix 红 `#F25A5A`) | 该紫 @15% 叠在 `#232324` 上 |
| 工具 tool | 琥珀 `#DD8629` | 深琥珀 `#27241F` |
| 错误 error | 红 `#F25A5A` | 红 @12% 叠在 `#232324` |
| 系统/中性 | 次文字 `#CFD3D6` | `#353638` |

> 助手紫和 message 解码色在 DSH 里是 CSS `color-mix()` 运行时算的;Flutter 里用 `Color.lerp(蓝, 红, 0.4)` 近似,或直接固化成一个紫常量。

### 5.3 甘特 / 时间线条(`data-timeline-span`)

来源:`ui-trajectory/.../TrajectoryTimeline.module.css`。

| span | 填充 |
|---|---|
| user 输入 | `#7AAAFF` |
| context 上下文 | 绿 mix `#22C55E` |
| message 助手(TTFT→解码 渐变) | 紫;TTFT 段更浅(紫 54% mix `#2C2C2E`),左→右渐变 |
| tool / subtool 工具 | 琥珀 `#DD8629` |
| 出错 | 红 `#F25A5A` |

### 5.4 上下文用量环 / 分段(ContextMeter)

来源:`ui-conversation/.../ContextMeter.module.css`。SVG 环 14px viewBox,r=5.5,2px stroke。分段条 4px。

| 分段 | 色 |
|---|---|
| 系统提示词 | `#ADB2B8` |
| 工具定义 | 紫 `#A78BFA`(字面量) |
| 对话消息 | 蓝 `#4D93F8` |

### 5.5 圆角 / 字体 / 动效

- 圆角:`xs 4 / sm 8 / md 12 / lg 16 / xl 20 / composer 24 / panel 28`;全圆胶囊 999。
- 字号基准见 `subsystems/type-scale.md`：正文 15、界面 / 按钮 / 披露行 13.5、元数据 12；标题沿用独立层级，系统字号与 App 四档倍率统一缩放，数值启用 `tabularFigures`。
- 字体:Sans 含 `PingFang SC / HarmonyOS Sans SC / Microsoft YaHei`;**等宽(代码/工具参数)**:`SF Mono / JetBrains Mono / Fira Code / Consolas`(故意不落 `monospace`)。
- 动效:`cubic-bezier(0.4,0,0.2,1)`,时长 0.1 / 0.2 / 0.3s。SegmentedControl 指示器 160ms 滑动。
- **轻液态玻璃限域**：`BackdropFilter` 仅限小面积固定外壳（悬浮顶栏、悬浮输入卡、贴边底部导航、接管卡与弹出 Sheet）；正文、代码块、会话卡片与滚动子项保持实色高对比，禁止在滚动列表项挂 `BackdropFilter`。壁纸透明度规则见 `subsystems/appearance-wallpaper.md`。
- **柔和弥散阴影**：卡片与悬浮输入卡使用轻柔弥散阴影（浅色低不透明冷灰影，深色配顶部 `0.5px` 极细高光），替代 1px 重灰外框。

### 5.6 diff 配色(代码变更,深色)

来源:`ui-theme/.../design-platform.css` 暗色块(L360–367) + `ui-primitives/DiffBlock`、`ui-deliverables/FileDiff`。

| 用途 | 值 |
|---|---|
| 内联 diff 增行底(code-diff-added) | 绿 `#22C55E` @12% |
| 内联 diff 删行底(code-diff-deleted) | 红 `#F25A5A` @12% |
| 文件 diff 增行:底 / 行号槽 / 标记 | `#1F3124` / `#132016` / `#41C977` |
| 文件 diff 删行:底 / 行号槽 / 标记 | `#3C1F1B` / `#28130E` / `#FA423E` |
| 工具行 +N/−M 统计 | 增=绿标记,删=红标记 |

### 5.7 Flutter 落地

**落地代码即真值,本节不抄第二份**:色板在 `app/lib/theme/dsh_colors.dart`(`DshColors`),
圆角 / 排版 / 等宽栈在 `app/lib/theme/dsh_theme.dart`(`DshRadius` / `DshTheme` / `dshMonoFallback`)。
两者按 §5.1–§5.6 的 token 落地,各有 `design-platform.css` 的来源注释。

**改色板改 Dart 文件,不要改本文档**:本节只留指针,不复制代码(副本必然与代码漂移)。

**壁纸 / 透明度**(手机侧自有的外观扩展,DSH 没有这两项)见
[appearance-wallpaper.md](subsystems/appearance-wallpaper.md)。

---

## 6. 信息架构（手机 3 Tab 壳 + 平板 `≥768dp` 常驻双栏）

- **手机（`<768dp`）**：一级导航为**贴边原生毛玻璃 3 Tab 底栏（`会话` / `电脑` / `设置`）**；进入对话页、Diff、轨迹、用量、插件等二级页面时底栏自动收起，不与输入卡叠罗汉。
- **平板（`>=768dp`）**：用 `LayoutBuilder` 可用宽度切到**左侧常驻 `296dp` 导航栏**（顶部主机快切 + 项目/动态双视图会话列表 + 底部电脑/设置入口）+ **右侧圆角浮起主画布**（消息流 `maxWidth: 720dp` 居中），右侧画布不重复摆电脑选择器。
- **导航真值共享**：电脑目录直接读 `PairingStore.hosts()`，会话来自既有 `HostSessions` 池化切换，严禁复制第二份清单或状态。工作区沿用既有折叠、置顶、watermark 与排序语义。
- **统一「会话面板」Sheet**：1:1 对齐 DSH 0.3 `ui-session-panel`，单张底部圆角 Sheet 整合 **环境（目录 / 分支 / 本地变更 `+N -M`）+ 子智能体 + 后台任务**，右上角直达执行轨迹；详情见 `subsystems/adaptive-layout.md`。
- 终端只存在于电脑侧；用量、插件、文件与 Diff、轨迹均为独立页面或 Sheet，全面统一 Crisp Ocean Craft 卡片规范。

---

## 7. 逐屏设计

### 7.1 会话首页（项目 | 动态）与电脑 Tab

- **会话首页顶栏**：`深海蓝鲸标 + 原生分段 [项目 | 动态] + 搜索 / 筛选 / 实心深海蓝 +`。
- **当前主机状态条**：位于顶栏下方，显示 `● 主机名 · 延迟/线路`（点击可切主机）+ `运行中 N` / `待审批 N` 快筛胶囊（有待处理时高亮）。
- **项目视图**：按工作区折叠的白卡分组，组头自带 `···`（重命名 / 归档全部 / 删除）与 **`+` 组内直建新会话**，保留 watermark 展开与手动排序。
- **动态视图**：按时间流排列的单列表，每行首部仅留极简状态呼吸点，预览首部挂低饱和**冰蓝工作区微标签**。
- **全局 `+` 与「筛选」Sheet**：点全局 `+` 弹「选择项目新建会话 Sheet」（带搜索与最近使用置顶）；点「筛选」弹「分组 / 排序（最近更新·手动）/ 归档筛选（隐藏·全部·仅归档）Sheet」。
- **电脑 Tab（`hosts_tab_page`）**：展示已配对电脑卡片（当前连接高亮、局域网/P2P/中转线路、延迟、DSH 宿主版本）+ 扫码配对 `+` + 进入 `connection_mode_page`；维持**任意状态 ≤2 步可达「重新配对」**。

### 7.2 会话详情 · 对话与悬浮输入卡
```
┌────────────────────────────────┐
│ ← 标题 · ● 主机·工作区  面板 N │  左对齐轻玻璃顶栏
│  助手：Markdown + 冰蓝行内代码  │  正文保持实色
│  ▸ 已完成 N 步过程 · Xs        │  无框轻步骤披露
│  ┃ 变更审查 / 交付物卡          │  左深海蓝竖轨
│ ┌────────────────────────────┐ │
│ │ [附件轨(有附件才出现)]       │ │  ★ 附件在输入卡片内部上方
│ │ 输入消息…(无滚动条)          │ │  ★ 文字独占一行
│ │ ＋ 权限 模型·等级 思考  ↑   │ │  ★ 左组去描边 / 右圆深海蓝主键
│ └────────────────────────────┘ │
│ ● 主机名      tok/s · 缓存 · ◯ │  左主机切换 / 右真实 DSH 遥测
└────────────────────────────────┘
```

对话顶栏左对齐轻玻璃：`←` + 标题 + `● 主机 · 工作区` 轻副标 + 右侧清爽 **`面板 N`** 胶囊（撤去 `panelLeft` 图标）；子会话显示返回键 + 子智能体名切换器。正文流采用无框过程披露、冰蓝行内代码胶囊、左深海蓝竖轨「变更审查 / 交付物」卡与极简单行轮尾。

**输入区的三条硬规则**(踩过坑,写死):

1. **附件在卡片内部上方**,不是卡片外单独一行 —— 卡片外会被状态行和输入框夹住,视觉上像"被顶上去的一块"。
2. **文字独占一行**,`＋` 和发送键**不进文字行** —— 否则占位符被迫折行、模型名被截成 `claude-...`。
3. **控制行按手机触控结构排**：左组为 `＋ / 权限 / 模型 chip / 思考程度独立 chip`，右组仅纯圆深海蓝发送或停止主键。
   - **这是有意偏离 DSH 桌面结构**：桌面 `InputBar` 把模型放在 `.trailing`（右侧）；手机把控制项集中左侧，右侧只留主键。
   - 权限在模型之前；思考程度独立成 chip（有等级才显）。模型名称可省略，宽度最多占**左组可用空间的 62%**。
   - 控制行内部按钮去掉冗余白框描边，仅**完全权限 / Auto review 用柔红告警胶囊**(`is-warn`)一眼警示。
   - 后台任务不常驻输入栏，统一收在顶栏 **`面板 N`** 入口的会话面板（§7.8）。

**悬浮输入卡视觉**：`24dp` 大圆角柔光白卡（深色为抬升黑曜石 + `0.5px` 顶部高光）、禁用输入框滚动条、不给外层垫整宽色带。

**发送模式**(排队 / 插话)是**偏好**,在设置页「通用」组选,输入栏不摆图标;运行中的模式由发送键(此时是**停止**)与它的 tooltip 体现。详见 `docs/settings-porting-notes.md` 的「繁忙时的发送行为」行。

输入框占位符用 DSH 原文:`发消息或创建任务, / 调用指令, @ 文件或对话`(短屏由 CSS 自然折行,不手动截断)。

**排队条与停止键**(2026-10-17 落地,照 DSH Web 的 `conversation.input.dock` 槽):

- 会话正在跑时发出去的消息排进下一个轮次,输入卡片**上方**一条排队条列出来
  (`{n} 条排队消息` 计数头,多条时折叠),每项可**编辑 / 删除 / 插话**。
  队列读 `inbox` 投影的 `next-turn` 段,三个动作走 `session.updateQueue`
  (与 Web 排队 dock 同一个 DSH 方法);插话仅运行中可点(DSH 文案"仅运行中可插话发送"),
  编辑只对纯文本项可点(DSH 的 `updateQueue` 编辑只收纯文本)。
- **主键在运行中且没有草稿时是"停止"**(照 Web `InputBar.tsx:323` 的 `primaryStops`),
  走 `session.cancel`("取消当前轮次但保留待处理收件箱");有草稿时主键仍是发送,
  按当前发送模式排队/插进去。停止键**不受"空草稿"门限**(那会儿门是"有没有停止出口")。

**目标条**(照 DSH `ui-goal/src/client/GoalBar.tsx`):输入卡片**上方**、排队条**之上**一条 36dp 的 dock —— 图标 + 阶段标签(进行中的目标 / 已暂停的目标 / 受阻的目标)+ 目标正文(一行省略)+ 暂停 / 恢复 / 编辑(行内)/ 清除;`complete` 与没有目标都**不画条**。数据是 `goal` 投影,四个动作走 `/goal …` 斜杠命令。规格见 `subsystems/goal-bar.md`。

**思考过程 / 附件 / 工具明细 / 插话标**(2026-10-17 补齐,形状照真实会话日志):

- 助手消息的 `{type:'reasoning'}` 块渲染成可折叠的「思考过程」(默认收起);展开后正文**不封顶**,标题行**钉在列表顶部**(照 DSH 的 `position: sticky`,Flutter 侧的等价实现见 `subsystems/turn-groups.md` §4);
- 用户消息的图片块渲染为缩略图(走 `attachment.read` 按需加载,点开全屏预览);非图片文件块仍计数显示;
- 工具卡展开区显示**结果输出预览**;`metadata.diffs` hunks 折成 +N/−M 小计;
- 轮次跑到一半插进去的用户消息带「插话」标(判据逐字移植 DSH `SteeringHistory`)。

**动效**(容易漏,记在这):右抽屉是"抽屉",必须有位移+遮罩过渡 —— 过渡挂在 `.page--side`(`transform/opacity 0.3s cubic-bezier(.4,0,.2,1)`),背后压一层 `.side-scrim`(点它关闭);抽屉内切换面板用轻微横向淡入;输入栏接管卡从下往上浮入。**只做位移不做遮罩、或忘了挂过渡,都会变成"啪一下"**。

**blank 会话 = DSH 的新会话页(hero)**(2026-10-17 落地):连上电脑后落到那个 blank 会话时,
对话区换成鱼 + 「探索未至之境」+ 预览版徽标 + 工作区 chip + 模式 chip,输入框占位符换成
`placeholder.hero` 那句(`ui-conversation/src/client/locales.ts:23`)。**只有这一屏** ——
左/右侧栏、插件页、设置页、内嵌浏览器仍然只在电脑上。规格(尺寸的触屏重算、工作区标签链、
预设显示名与只读判据、写路径为何是 `session.create({agentPreset})`)见
`subsystems/blank-session-hero.md`;它与空态的分界是一句话:**blank 会话 → hero,其余空屏 → 原来的空态**。

### 7.9 选择类列表的行结构(别自己发明第三列)

模型 / 推理等级 / 任何单选列表,行结构照主流(核对过两个来源):

| 来源 | 行的构成 |
|---|---|
| DSH `ModelSelect.tsx:587-594` | `[名称(占满)] [勾位]` —— **能力项根本不渲染**,没有第三列 |
| rikkahub `ModelList.kt:742-805` | `[图标] [名称 + 其下标签组] [tail(勾)]` —— **能力标签在名称下面第二行**,用 `FlowRow` 排 `ModelTypeTag`/`ModelModalityTag`/`ModelAbilityTag` |

**规则**:`[名称 / 其下标签组] [勾位(恒占位)]`。

- 能力**不要**做成"和名称同一行的第三列" —— 一旦同行,列宽互相牵制:勾一出现(或能力文字长短不一)就把邻列顶走。这正是"选中哪个,`图片/纯文本` 那列就跟着挪"的成因。
- 标签放名称下方,长短不一也不影响其它列;勾位 `flex: 0 0 16px` 恒占位(照 DSH `.check { flex: 0 0 14px }`),**不要"选中才渲染勾"**。
- 验证:`mock/proto/tools/verify-picker.mjs` 断言"切换选中前后 `nameRight`/`ckLeft` 不变 + 标签确实在第二行"。

### 7.10 授权边界(必须按"未授权 → 绝不生效"验收)

权限相关的路径不能只靠肉眼点一遍,已写成可重跑的验证脚本 `mock/proto/tools/verify-authz.mjs`(18 项),要求全绿:

| 场景 | 期望 |
|---|---|
| 打开风险门但**不勾**"我已了解风险"就点启用 | 权限不变、门仍开着、返回栈不被误关 |
| 勾选后点**取消** | 权限不变 |
| 关掉后**重开**风险门 | 勾选态**不残留**,点启用仍无效 |
| 勾选 + 启用 | 才切到 `danger-full-access`,图标转告警色 |
| 已是完全权限时 | 审批**不入队**(这是"已授权"的结果,不是绕过) |
| 回到安全档 | 越权调用**重新入队**等审批 |
| 点"拒绝" | 队列清空 + 产生回执节点 |
| 点"允许一次" | **只对这一次**;下一次仍重新要授权 |
| 提问未回答 | 队列不减;放弃整组问题后才出队 |

**踩过的坑**:`interactions.js` 里曾裸调 `app.js` 作用域内的 `haptic()`,在异步回答回调里抛 `ReferenceError`,导致"拒绝/允许一次"点了不推进队列、也不出回执 —— 表面像权限生效了。**跨模块只走注入的 `api`,不要裸调对方的私有符号**。

**sheet 切 sheet 的返回栈约束**(踩过,安全相关):`openSheet` 内部**复用同一个 sheet 层**(`topLayer().kind === 'sheet'` 时不压新栈),`perm-set → 风险确认门` 这类"关一个 sheet 立刻开另一个"的路径**不要先 `closeSheet()`** —— `closeSheet` 会 `history.back()`,与 `openSheet` 的 `pushState` 交错后,晚到的 popstate 会按"层数自愈"把**刚打开的风险门**弹掉(等于确认门永远打不开)。只换 DOM 不压栈,是最稳的做法。

### 7.3 工作区检查器 · 轨迹
```
┌──────────────────────────┐
│ 工作区检查 · 轨迹        │
│ 共 12 轮 · 已知用时 8 分… │  汇总行(有未加载的轮要说明)
│ 第 12 轮      2 分 36 秒 ›│ ┐ 一轮一行,轮次为主
│ ▓▓▓▓▓▓▓░░░░░░░░░░░░░░░░░ │ ┤ 迷你条 = 该轮/最长一轮,色见 5.2
│ 提问 记录一下给我新会话…  │ ┤
│ 已写进 docs/,并补了三条…  │ ┘ 点开 = 纵向块详情
└──────────────────────────┘
```
手机只做**轮次**一个视图:每轮一行 + 用时迷你条,点开是提问与结果的纵向块。
甘特与「调用」明细要每步起止:事件里有 `time`(Web 就是客户端现算的),手机侧投影还没留起点 ——
来源、缺哪一步与做法见 `subsystems/trajectory-page.md` §1。

### 7.4 底栏状态条与三合一详情 Sheet

输入卡下方为一行无底色无边框的状态条，不横滑：左侧为 **`● 主机名`**（点击切电脑/线路），右侧为 100% 真实 DSH 遥测（手机：`tok/s · 缓存 % · ◯ 上下文 %`；平板：完整五项）。全零或无投影时右侧遥测收起不摆假 0；当主机与遥测均无内容时整行收起。

点击遥测区打开三合一详情 Sheet：会话统计（模型用时 / 工具用时 / TTFT / TPS）、Token 四桶与缓存命中、上下文三段条。数值全部来自真实投影，缺失字段不渲染占位值。

### 7.5 设置 / 用量 / 插件

**逐项清单见 `docs/settings-porting-notes.md`**(42 项,每项带 DSH 源码 `路径:行号`、控件形态、取值来源、处置与理由)。本节只定原则与边界。

**处置分四档**:搬(19)/ 只读(2)/ 不做(6)/ 必须分叉(15)。

- **设置页结构**：顶部「当前连接」单一入口卡 + **用量统计 / 插件管理 / 已归档**三联捷径卡 + **移动端外观与交互**（主题 / 背景壁纸 / 表面透明度 / 4 档界面字号 / 繁忙时发送 / 通知与后台保活）+ **DSH 宿主同步设置**（默认权限含风险门 / 默认模式 / 工作步骤展示 / 性能与用量 / 模型目录 / Session Log）+ **关于与版本**（App 与 DSH 双版本 + 设备短码复制 + 检查更新）。
- **手机本地偏好**：外观、壁纸、透明度、语言、字号、工作步骤、性能与用量、链接打开方式和发送行为仅影响本机呈现，保存在设备侧（有意偏离）。
- **模型与密钥**：连接模式下模型目录来自电脑，本机模式由手机管理（§13）；API 密钥只允许单向写入，经端到端加密发送，密钥值不回传手机（`settings-controller/src/credentials.ts:83-113`）。
- **电脑设置边界与状态**：DSH 设置客户端仅在 loopback 创建持久化 `SettingsDocumentStore`（`ui-settings-general/src/client/index.ts:180-190`）；经 bridge 暴露真实能力并区分 `readOnly`、`unavailable`、`overridden`、`saveFailed`（见 `subsystems/settings-and-versions.md`），不为未接通能力造假入口。
- **独立用量页与插件页**：统一采用 Crisp Ocean Craft 卡片规范；用量页展示累计总量、7/30/90 天窗口、输入/缓存/输出构成、每日柱图与按项目分布；插件页按组合包分组，含安装/卸载二次确认与组件级启停。
- **基线按面划分**：会话页与输入栏以 `mock/proto/` 为交互金样；首页双视图、电脑、用量、插件、轨迹、文件、设置、配对以专项 `docs/` + `app/` 为基线。不进第一版：快捷键、桌面更新、预览版说明和首次引导。

---

### 7.6 富内容渲染(消息 / 工具结果里的 diff、预览等)

DSH 会话里不止文字,还有这些内容类型,移动端都要还原(括号=源包):

- **内联 diff 卡**(`ui-primitives/DiffBlock`):工具编辑结果里的 +/− 变更,增行绿底、删行红底(色见 5.6)。手机等宽字体、长行可横滑。
- **文件 diff / 审查视图**(`ui-deliverables/FileDiff`):行号 + hunk 头 + 行号槽标记;支持 unified 与 split(`data-diff-side`)。**手机默认 unified**(split 太宽),横屏/宽屏可切 split。状态要处理:loading / missing / binary(二进制) / oversized(过大) / created(新建) / deleted(删除) / unchanged(无变更) / coarse(粗粒度);超长按 `MAX_RENDERED_LINES` 截断,提示"只显示前 N 行"。
- **变更文件列表 + 审查 tab**(`ui-deliverables` ChangedFiles/ReviewTab):列出改了哪些文件 + 每个 +N/−M。桌面 hover 预览 → 手机改成点击进入 diff 页。
- **工具行 diff 统计**(`ui-tool` ToolRow):工具行右侧 +N/−M 小计,增绿删红。
- **图片**(`ui-attachment` MessageImage):消息内缩略图(多图 64px 方块、单图按比例),点开**全屏 lightbox 预览**(宿主按 `thumb`/`preview` 档压缩,手机加双指缩放 / 滑动切换);草稿附件在输入区也有缩略图预览。
- **交付物预览**(`ui-deliverables` PresentedFileCard):docx/pdf/表格等产出物,桌面"在侧栏预览"。手机无侧栏 → **全屏预览页 / 底部 sheet**(文本/markdown 直接渲染;office/pdf 走系统预览或转图)。
- **Prompt diff**(`ui-trajectory` promptDiff):系统提示词变更的分段 diff,轨迹里展示。

**移动端通则**:凡 DSH 用"侧栏 / hover / split"呈现的,手机一律换成**全屏页或底部 sheet + 点击进入**;diff 默认单栏;长内容截断 + "展开/查看全部"。

### 7.7 会话节点导航(轮次轨 / TurnNavigator)
DSH 右侧有一条**轮次导航轨**(`ui-chat/TurnNavigator.tsx`):每一轮一个标记(mark),点击跳转到该轮(`navigateToTurn`);悬停/聚焦弹出**预览**,显示该轮的用户提问 + 回复摘要(即截图那个)。数据 = 已加载轮次(`navigation.items()`)与整段大纲投影(`turnOutline`)合并(`mergeTurnRailItems`),未加载的轮次也在轨上;正在分页加载的标记会脉冲。locale:`chat.turnNavigation.jump/jumpLoad/label/turn`。

移动端改造:
- 右边缘保留一条**细轮次轨**(每轮一个点,可拖动 scrub 快速定位);桌面的 hover 预览改成**点按弹预览气泡 / 长按**。
- 另给一个"大纲/跳转"入口(标题栏图标或 ⋮)→ 打开**底部 sheet / 全屏的轮次大纲列表**(每轮:提问 + 回复摘要 + 时间),点一条跳过去。手指操作比细轨更稳。
- 状态照搬:当前轮高亮、加载中脉冲、点击 `navigateToTurn`。

### 7.8 统一「会话面板」Sheet（1:1 对齐 DSH 0.3 `ui-session-panel`）

对话顶栏右侧 **`面板 N`** 胶囊打开单一圆角底部 Sheet（`packages/client/ui-session-panel/src/client/SessionPanel.tsx`、`EnvironmentSection.tsx`、`ActivitySection.tsx`），整合三段：

1. **环境**：工作目录、分支与本地变更 `+N -M`（点按直达文件与 Diff 审查页）；
2. **子智能体**：运行状态、耗时与只读子会话入口；
3. **后台任务**：状态图标、相对时间、展开输出流与两段式停止（宿主启用 Agent Teams 且为根会话时内嵌共享任务板）。

面板右上角提供直达**执行轨迹时间轴**入口；审批与提问仍由输入栏接管，按会话隔离队列。详规见 `subsystems/adaptive-layout.md`。

## 8. DSH → 移动端 组件对照表

| DSH 包 / 组件 | 移动端对应 |
|---|---|
| `ui-conversation` skeleton + `conversation.view` slot | 会话详情容器；手机不常驻轨迹分段，轨迹进入工作区检查器 |
| `ui-chat` ChatView/MessageItem/AssistantMarkdown | 对话消息列表 + Markdown/代码渲染 |
| `ui-chat` StatsPills / stat-dialog / TurnUsagePanel | 输入卡下单行统计 + 三合一详情 Sheet |
| `ui-conversation` ContextMeter | 上下文三段条 + 详情 Sheet |
| `ui-trajectory` Toolbar/Timeline/Table | 工作区检查器的轨迹页：10dp 三泳道 + 常驻图例 + 轮次账本 |
| `ui-primitives` SegmentedControl/tabs/code card | 通用分段控件/标签/代码卡 |
| `ui-primitives` DiffBlock / `ui-deliverables` FileDiff | 内联 diff 卡 / 文件 diff(unified 优先) |
| `ui-deliverables` ChangedFiles/ReviewTab/PresentedFileCard | 变更文件列表 + 审查 + 交付物预览 |
| `ui-attachment` MessageImage/ComposerAttachments | 消息图片 + lightbox + 草稿附件预览 |
| `ui-chat` TurnNavigator | 会话节点导航(轮次轨 + 预览 + 跳转) |
| `ui-settings*` sections/items | 设置页分组与项 |
| `ui-settings-models` | 模型提供商/密钥/base URL/协议/模型目录 配置 |
| `ui-plugin-manager` | 插件安装/启停/组件开关/配置/安装源 |
| `contracts/dsh-bridge` (AA) | `core` 里的 bridge 协议客户端 |

---

## 8.5 完整界面清单(DSH `packages/client/ui-*` → 移动端覆盖)

对着 DSH 全部 ui-* 包核对,避免遗漏。★=控制类 App 必需,○=功能面,△=按需/低优先。

**已在本文覆盖**:ui-conversation/ui-chat(对话)、ui-trajectory(轨迹/甘特)、ui-tool(工具行)、ui-deliverables(diff/交付物预览)、ui-attachment(图片)、ui-theme(主题)、ui-primitives(基础组件)、ui-settings*/ui-plugin-manager/ui-permission-presets/ui-agent-preset(设置/模型/插件)。

**★ 控制类必需**(之前漏了,是远程控制的核心):
`ui-approval`(工具/权限审批)→ 待审批卡 + 推送,允许/拒绝;
`ui-user-questions`(Agent 提问)→ 输入区上方插卡回答;
`ui-model-selection`(会话内模型 + 权限模式)→ 输入栏模型选择器;
`ui-plan`(计划审查)→ 计划卡:批准/修改/继续;
`ui-conversation composer`(输入/排队/打断)→ 输入栏 + 排队消息 + 运行中打断。

**○ 功能面**(逐步补):`ui-goal` 目标卡;`ui-jobs` 与 `ui-subagent` → **右侧抽屉的「任务」「子代理」面板**(行规格照源码,停止两段式不乐观更新,不做重试);`ui-schedule`/`ui-input-trigger` 任务管理页 + 触发来源标记;`ui-commands` 输入栏 "/" 唤起;`ui-skill` 技能列表;`ui-workflow-run` 运行进度;`ui-reference` @ 引用;`ui-message-feedback` 消息反馈;`ui-settings-web-search` 设置项;`ui-workspace`/`ui-directory-picker` 新建会话选目录;`connection` 复用为"中转连接/设备在线"状态。

**△ 侧栏族**(桌面侧栏 → 手机全屏页/sheet,按 bridge 能力上):`ui-sidebar-files` 文件页、`ui-sidebar-terminal` 终端页、`ui-sidebar-documentpreview` 全屏预览、`ui-sidebar-browser` 应用内 WebView 或系统浏览器、`ui-sidebar-right` 帮助/引导页。

**基建(不单独做界面)**:`ui-layout` / `ui-dockkit` / `ui-slots` / `ui-renderer` / `ui-session` / `ui-open-in-app` / `ui-brand-official` / `product-analytics` / `store` / `hmr` / `modules` / `resources` / `locale` / `shortcuts` / `file-upload` / `web`。其中 **`ui-renderer`** 是内容渲染基座(Markdown/代码)= 我们的渲染层;**`file-upload`** = 附件上传能力。

## 9. 协议与桥接面

**通道协议自研**,契约见 `subsystems/remote-channel.md`;参考实现的契约与 fixtures 在 AA `dsh-bridge` 1.0 / next(JSON-RPC over WebSocket,行级 UTF-8 帧,8 MiB 上限),可按需核对方法形状:`session.list/getSnapshot/getState/getNotices/getCapabilities`,写侧 `createAndStart`、`startTurn`(带 `clientMessageId`)、`interrupt`、`steer`、`respondInteraction`,事件 `runtime.sync.subscribe/batch/ack`;图片附件在 **AA 契约层**叫 `allowedMimeTypes`(= png/jpeg/webp/gif),在 **DSH 侧**实名是 `mediaTypes`(`ImageMediaType` 联合,`packages/attachment/attachment/src/types.ts:8`)——两层名字不同,别互相检索。

**审批与计划审查:已具备。** 出货的 `dsh-bridge-next` 把审批作为 interaction notice 送出并接受应答(单次允许 / 拒绝两个动作),计划审查走 question 的 `plan-review` intent 并保留完整计划文本;1.0 契约文本里"不支持"的表述与实现不符,**以实际服务为准**。第一版按这两个动作起步。

**一个必须纠正的名字**:DSH 自己的服务里**没有** `session.startTurn` / `clientMessageId`(全仓库无此字段),发送是 `sessionController.prompt({ requestId, mode: 'queue' | 'steer' })`,幂等靠 `requestId` → 桥接的幂等键就映射到它,并且桥接要自建去重表(DSH 没有跨进程去重存储)。

**电脑侧只做适配,不重建投影语义**:会话流、审批、提问、历史、任务都取自 DSH 已有服务(`sessionController.follow/page/prompt/cancel`、`approval`、`userQuestions`、`ctx.jobs`),映射表见 `subsystems/remote-channel.md` §2.2。注意:**后台任务在参考实现里没有任何投影**(它甚至主动隐藏 subagent 会话),而在 DSH 侧 `ctx.jobs` 是真的 → 这一块必须自己投影(见 §12)。

**契约与实现有落差,别按契约估工作量**:`request.schema.json` 列了 `catalog.listAgentPresets`、`runtime.sync.*`,但 `dsh-bridge` 的 switch 未实现、只在 `dsh-bridge-next`。按实际要用的那份实现估。

**扩桥接面的落点**(设置/模型/插件):DSH 侧 `settings-controller` 已实现完整 `settings.describe/update/replace/mutate` + `credentials.describe/set/unset`(读半侧已按 secret 脱敏)→ 桥接主要做**转发**;落点是桥接插件注入这两个服务并同步扩写路径白名单。该面是 DSH **有意设的边界**(非 loopback 客户端不给写设置),详见 §7.5。

---

## 10. 落地路线(每步独立可交付)

操作步骤、精确验证命令与完成判据见 `cookbook/channel-bootstrap.md`。

1. **交互基线**(已完成):`mock/proto/` 可运行原型 + 验证脚本,覆盖抽屉、文件预览、授权接管、输入栏、任务与子代理。
2. **协议规格与回环**(已完成):`protocol/` 的 16 条 fixtures + 参考实现 + 三个校验脚本(恢复只有两种结果、三角色回环、**中转状态清空后重启仍能收敛**、跨端密码学向量)。
3. **电脑侧插件骨架**(已完成):`connector/` 做成 npm bundle,数据取自 DSH 已有服务(`sessionController.follow/page/prompt/cancel`、`approval`、`userQuestions`、`ctx.jobs`),对着同一批 fixtures 跑(275 项全绿)。**工程形态照参考插件的形状定**:`dsh.bundle.patch` 指向 4 行 `cordis.patch.yml`(`insert: [{ id, name, config }]`),`engines.dsh` 对 rc5 / 0.3.0-rc.1 / rc2 使用精确 OR 白名单(**兼容性判据是它**:存在即单独决定、忽略 `@deepseek-ai/dsh*` peer,见 `boot/app-boot/src/plugin-compatibility.ts:55-61`),开发类型基线为 DSH 0.3.0-rc.2；模型目录按服务存在选择 `sessionController.modelCatalog` / `modelController.catalog`。
4. **连通验证**:**分两件事**。① 传输层连通:目前只有**测试替身**(`connector/tests/support/phone.ts`)在真 socket 上跑通过,**仓库里没有任何可运行的客户端**;要真跑一次得先写一个临时客户端(纯 Node,不碰 Flutter,比手机端小得多)。② *真机*跑通"发一句/回一句"——**前置是第 5 步整条链**,没有 App 就没有东西能发起握手。本条排在第 5 步之前只表示"验证手段先备好",**不表示它先完成**。
5. **Flutter 工程 + 骨架 + 主题**:先 `flutter create` 建出工程(`app/` 只有主题层,连 `pubspec.yaml` 都没有),再把 §5 token 与原型交互在 Dart 复刻骨架,一屏 Demo 对比原型验收还原度。**前置:先装 Flutter SDK**。**这是当前唯一"零进度"的部分,也是第 4 步②与所有手机端工作的闸门。**
6. **只读会话**:接通道,手机看会话列表 + 对话 + 轨迹(不可发)。
7. **可操作**:发消息 / 打断 / 插话 / 提问与审批回应。
8. **后台任务面板**:投影 `ctx.jobs`(清单 + 状态 + 按需输出流 + 停止 + 清空为本地隐藏)。
9. **每端专属表达**(体验上限,按 `subsystems/app-platform-boundaries.md` §2 分端做):iOS 锁屏实时活动 + 通知上直接审批;安卓进度通知(提升通知只用于**本机发起**的任务)+ 厂商通道;鸿蒙关键节点通知 + 服务与通讯类权益。
10. **轨迹与统计**：工作区检查器中的轮次轨迹（10dp 三泳道 + 图例）与输入卡下方单行统计、三合一详情 Sheet。
11. **设置页第一版**:5 组(通用 / 模型 / 内置插件 / Agent 预设 / 关于连接),逐项处置见 `docs/settings-porting-notes.md`。
12. **中转产品化**:自建中转替掉 Tailscale,补齐配对 / 鉴权 / 限流 / 吊销。
13. **鸿蒙目标**:接 Flutter OHOS(锁同一条版本线),过一遍三方库适配(安全存储 / 本地库 / 推送)与 §5 的鸿蒙已知问题清单。

---

## 11. 风险与待确认

- **自研通道 = 净增三块维护面**(电脑侧桥接、中转、手机端协议栈)。参考实现已经踩过的坑集中在**恢复语义**(重连补课、幂等重发、单帧上限)与受监管重订阅上;这三块必须自己做对并有可执行用例,不允许"先全量刷新、以后再补增量"。**当前协议未覆盖的五条**(流式帧、快照水位与分页、待审批的持久投影、流控、接收端重放规则)见 `channel-review-notes.md` §3。
- **端到端加密的算法与 nonce 策略待实测择定**:XChaCha20 不在 `cryptography_flutter` 的平台加速清单里(始终纯 Dart),且 `cryptography` 的默认随机源是 `Random.secure()`(系统调用)——逐帧随机 nonce 等于逐帧系统调用。→ `ev` 帧的 nonce 由 `(sid, seq)` 派生,算法以真机小帧基准择定(候选 ChaCha20-Poly1305 / AES-GCM)。另:无前向保密、第一版无密钥轮换,且三端保护强度不对等(鸿蒙 HUKS 支持 X25519 且私钥不可导出;iOS Secure Enclave 只支持 P-256,Curve25519 只能作 Keychain 软件密钥)。
- **中转是常在线组件**:需要限流、审计、吊销与最小权限。内容端到端加密且不长期存内容,但推送摘要对通道可见——已写成用户可选的两档开关。
- **推送必须由常在线的一方发出**:电脑侧桥接不在线时不会有任何通知;电脑关机 = 手机只能看已缓存部分。
- **通道前提**(逐条见 `subsystems/remote-channel.md` §11):插件自开长连接与持久化**已确认可行**(必须是 npm bundle,不能用动态 Cordis 包;**兼容性判据是 `engines.dsh`**);DSH 的会话 `seq` 可直接当修订号、`sessionController` 可由插件直调、心跳取 60 秒均已确认。**审批的仲裁路径也已核实**:`ctx.approval.request()` 无限等(仅 signal 取消竞速)、应答链 fail-closed、迟到应答被丢弃;提问可 120 s 转 pending 且迟到应答成为 `answer_to_pending_question` 用户消息(逐条出处见 `remote-channel.md` §6.3.1)。据此,手机上先转**提问与计划审查**,审批留桌面。仍待定的是鸿蒙端的自写范围(设备私钥 channel / 本地库 / 推送)。
- **推送的触达能力被平台政策封顶**:iOS 被强杀后只能靠用户点通知(静默推送会被丢弃);安卓大陆 FCM 不可用、须走厂商通道并接受分类报备与模板(小米 2026-07-01 起私信须带 `channel_id` + 模板 ID,vivo 运营消息仅 7:00–23:00 可下发);鸿蒙未申请"通知消息自分类权益"时**单设备每日 2 条**(5 条仅持证新闻类),超发直接丢弃,且聚合推送(极光等)数据面仍走系统 Push Kit、**绕不过该频控**。→ 能承诺的是"打开 App 后状态一定正确",不是"审批必达手机";鸿蒙端只做关键节点通知。
- **鸿蒙 Flutter fork**:非上游主线,版本跟随 CPF-Flutter / Flutter SIG 节奏(当前稳定线基于上游 3.41.9,滞后 4 个月;3.35 线 7 个月,见 §3);**设备安全存储必须自写 platform channel 接 HUKS**(适配表里的 secure storage fork 无 HUKS 说明,不能当作已解决);推送只能走 Push Kit(未申请自分类权益时单设备每日 2 条);`sqlite3` / `drift` 无适配,本地库只能选 sqflite 或 realm;**Dart build hooks 在 OHOS 不可用**(需要原生库时走 `plugin_ffi` + `externalNativeOptions`)→ 三端同期交付仍有真实风险,落地路线第 13 步已把它排在最后。
- **阴影 token 缺失**:DSH elevation 在上游 `deepsuite`,需量取或索取,否则阴影只能近似。
- **助手紫/渐变**:DSH 是 `color-mix` 运行时算,移动端用近似常量,验收时对比微调。
- **改电脑设置是 DSH 有意关闭的路径**:非 loopback 客户端持久化降级 `memory`、写被拒;我们靠"桥接是插件、有完整 ctx"绕过,需承担升级被影响的可能(见 §7.5)。
- **插件自定义界面无法通用渲染**(架构限制),第一版只做管理面 + volatile 表单(见 §12)。

---

## 12. 插件与后台任务(手机端边界,已查实)

**逐条依据(带 DSH 源码 `路径:行号`)见 `docs/plugin-and-jobs-notes.md`**;本节只定边界结论。

**后台任务(ui-jobs)—— 放右侧抽屉,不在对话流里铺开**:明细在右侧抽屉(§7.8),会话里只留一行提示。状态机照抄 `running | stopping | completed | killed | failed`;行规格分进行中两行 / 已结束一行。停止是**行尾图标按钮 + 二次点击确认**,先落 `stopping` 等权威帧、**不乐观更新**。"清空"只是客户端本地隐藏(**不承诺删除**),**不做"重试"**(无该接口)。详情展开即订阅输出流、收起即停;截断阈值与"结算后 DSH 侧只留 16 KiB"见专项文档。

**插件(ui-plugin-manager / ui-settings-plugin-inventory)—— 手机做不到什么**:

- **不能渲染插件自己的界面**。插件 UI = 浏览器里的 React 组件 + slot 注册表,slot 拿到的是 `state`/`mutate` **活对象**,**没有可序列化的页面描述** → 让手机渲染任意插件页 ≡ 在手机上跑 DSH Web 客户端。这是**架构性限制,不是工作量问题**。
- **但配置有一条真实通用路径**:Schemastery `schema.toJSON()` 信封带 UI 元数据,可 rehydrate;限制是只有 `.volatile()` 字段过线。→ **配置分两档**:`volatile` 用自建通用表单,其余只读并标"需在电脑上编辑"。
- **三条策略**:不做逐插件页面适配;给插件作者正路(声明 `.volatile()` + `description` 即自动进手机表单);其余标"在电脑端打开"。
- 手机**可做**:只读清单 + 状态、行级开关、安装日志、安装卸载(两段确认)。**不该做**:静默批准 build script、安装做成一次点击。

> **电脑端 DSH 插件管理弹框（`connector/client.js`）**：严格遵守 `window.__ModuleLoader__.load` 闭包格式、仅 `require('react')` / `require('react-dom')`、仅引用 `--dsw-alias-*` CSS token、`sidebar.panellist`（`order: 5`）+ `main` 弹框槽与 `/api/dsh-mobile/*` 契约。采用 `min(640px, 92vw)` 轻玻璃圆角弹框、一体化分段头（`概览 | 连接设置`）、双列 Bento 状态与配对卡（大圆角二维码 + 倒计时条 + 可拨地址清单）、现代设备卡片列表、精简单行版本栏与三选一向导式连接模式卡片；保留行首 checkbox + 顶部浮现多选批量栏、页面内 DOM 确认对话框（禁用 `window.confirm`）及按状态清跳过在线设备安全红线。详见 `cookbook/ui-redesign-v3-plan.md` §3 与 `.agents/notes/implemented/2026-10-15-device-admin-face-dsh-house-style.md`。

> **设备删除与确认框(2026-11-01)**:在用的行也能删(界面先停用、再删除两步);确认框挂 body 居中;中转地址改成选择框(内置 / 自定义)。取舍见 `.agents/notes/implemented/2026-11-01-dsh-panel-owns-the-delete.md`。

---

## 13. 本机运行模式(不连电脑)

**调研与设计草案见 `docs/standalone-mode-notes.md`**(rikkahub 对照);本节只定结论。

- **定位**:同一个 App 两条路 —— ①连接电脑上的 DSH(遥控器)②**手机自己跑**(自带服务商/密钥/模型参数)。首启动就让用户选,别默认进聊天再报错。
- **推理档位**:rikkahub 是跨 provider 统一的 7 档枚举 + 离散滑杆;**DSH 是按模型的能力**(`reasoning.efforts`/`defaultEffort`,菜单两格钻取)。手机端**跟随 DSH 这套**;本机模式再退回滑杆。风险:7 档在各家语义**不等价** → 第一版只做兜底 `reasoning_effort` + 白名单,并在 UI 标注翻译可能与预期不同。
- **不照抄 rikkahub 的两处**:密钥它**完全明文**(DataStore + 备份 ZIP 明文含 Key)→ 我们走 iOS Keychain / Android Keystore / 鸿蒙 HUKS;附件它把二进制当文本读 → 不要重复这个坑。
- 两模式共存时,密钥库里**绝不能出现 DSH 凭据**(§7.5:密钥不回传手机)。
