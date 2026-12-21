# dsh-mobile AGENTS

## 常驻军规

- 改 `mock/proto/` 下任何东西后,至少跑 `node mock/proto/tools/verify-icons.cjs`;动了布局/交互再跑 `verify-proto.mjs`,动了权限路径必须跑 `verify-authz.mjs`(18 项须全绿)。
- 原型里所有图标走 `window.DshIcons`(`mock/proto/icons.js`);**禁止新增 unicode 字形当图标**,`node mock/proto/tools/verify-icons.cjs` 会拦。
- 视觉与文案以 `docs/design-and-tech-plan.md` 为基线;与文档冲突时先改文档再改代码。
- 非平凡改动必须留下编号 ADR,代码与记录同批提交;新记录写 `docs/adr/`,格式与判定见 `decision-notes` 技能。
- 引用 DSH 行为时给出 `packages/...:行号`;查不到就写「未找到」,**禁止猜**。
- **宿主语义优先**:DSH 原生怎么处理就怎么处理 —— **不新增宿主没有的边界**(超时 / 档位 / 失败兜底 / 重试与去重策略 / "谁接管"…)。判据是三句话:① 这条规则删掉,DSH 会不会已经给出答案?会 ⇒ 我们不该有;② 它是在补"我们这条通道没有的东西",还是替宿主做决定?补通道可以,替决定不行;③ 它写进 `docs/` 了吗,同一件事是不是只有一处表达?确需偏离时**先改文档、写 ADR**,并在被约束的代码入口回指。
- `mock/proto/` 是**会话页与输入栏**的交互金样,`app/` 是 Flutter 落地端。**一个面只有一条基线**:原型里有的面,改基线要同步改落地端;其余面的基线是 `docs/`,**不为「同步」塞进原型**(见 `docs/architecture.md`「基线划分」)。

## 0. 实施基线

- 环境:Windows / PowerShell(pwsh);Node.js 可用(`node --check`、验证脚本均以 node 运行)。
- 语言/运行时:原型 = 纯浏览器 JS/CSS/HTML(无构建步骤、无 npm 依赖);App = Dart / Flutter(core / data / model / wire / theme / ui / platform 七层均已落地)。
- 主要技术栈:Flutter(目标 iOS / 安卓 / 鸿蒙 OHOS fork);原型用原生 DOM + 手写手势。
- 版本控制:git;远端 `github.com/Imzl-zl/deepseek-harness-mobile`(`main`)。`mock/proto/shots/`(生成物,约 9 MB)与 `setup-collaboration-files.backup/` 不入库。
- 配置根目录:`connector/` 与 `relay/` 是两个独立 pnpm 工程(各有 `package.json` + `pnpm-lock.yaml`,都不是 DSH workspace 成员);`app/` 是 Flutter 工程(`pubspec.yaml`)。
- CI:`.github/workflows/`(GitHub Actions)—— `ci.yml` 跑与本地同一组门禁,`release.yml` 在 `v*` 标签出插件 tgz 与 APK;发版步骤与签名 Secrets 见 `docs/cookbook/release.md`。
- 标准验证命令(完整清单、断言条数与截图命令见 §5 与 `tools.md`):
  - `node protocol/verify-fixtures.mjs` / `verify-loopback.mjs` / `verify-vectors.mjs` / `verify-p2p-vectors.mjs` —— 通道协议(不需要浏览器)
  - `node app/tools/verify-platform-boundary.mjs` —— 多端边界(不需要 Flutter 工程)
  - `node app/tools/verify-size.mjs` —— 尺寸预算棘轮(文件行数 / 类方法数只降不升,不需要 Flutter 工程)
  - `node mock/proto/tools/verify-icons.cjs` —— 图标集完整性(不需要浏览器)
  - `node mock/proto/tools/verify-tool-paths.mjs` —— 工具脚本不许硬编码盘符(不需要浏览器)
  - `pwsh -File mock/proto/tools/cdp.ps1` 起 headless Chrome,再设 `CDP_URL` / `NO_PROXY` 后跑 `verify-*.mjs`
  - `node --check mock/proto/app.js`(以及 `interactions.js`、`tools/*.mjs`)

## 1. 作用

- 本文件是项目级硬规则,只保留长期约束实现结构的内容。
- 详细设计、字段说明、逐屏规格统一回到 `docs/`。

## 2. Source of Truth

- `docs/design-and-tech-plan.md` —— 设计与技术基线(总纲);冲突时以它为准,改它再改代码。
- `docs/settings-porting-notes.md` —— 设置项逐项搬运清单(42 项:搬/只读/不做/必须分叉)。
- `docs/plugin-and-jobs-notes.md` —— 插件体系与后台任务的移动端边界(含"插件页为何无法通用渲染")。
- `docs/standalone-mode-notes.md` —— 本机运行模式(不连电脑)调研与设计草案。
- 原型即事实:`mock/proto/` 的行为以能跑通的验证脚本为准,不以文档描述为准。
- `tools.md` / `memory.md` 只做协作辅助,不覆盖正式设计真值。
- `docs/adr/` 是现行项目决策的编号记录:现状事实由 `docs/` 表达,ADR 保存当初的取舍、代价与适用边界;`.agents/notes/archived/` 只保留迁移前已冻结的历史。

## 3. 架构与项目结构

- `app/lib/theme/` —— Flutter 主题层(`dsh_colors.dart` / `dsh_theme.dart`),token 抽自 DSH `ui-theme`,三端落地的唯一颜色/字体来源。
- `mock/proto/` —— **会话页与输入栏的交互金样**(浏览器里直接跑,无构建):
  - `index.html` 页面标记;`styles.css` 设计 token 与组件样式;`app.js` 手势/抽屉/sheet/文件页/任务/输入栏;`interactions.js` 输入栏接管(审批/提问/计划);`icons.js` 100 个 DSH 图标(机生成,勿手改)。
  - `tools/` 抽取器与验证脚本;`shots/` 截图产物。
  - **它不再是「唯一可运行的完整形态」**:用量 / 插件 / 轨迹 / 文件 / 配对只在产品里存在,基线是 `docs/`(见 `docs/architecture.md`「基线划分」)。
- `docs/` —— 现状事实与设计真值(见 §2)。
- 分层方向:原型内 `interactions.js` 通过注入的 `api` 调用 `app.js`,**不得裸调对方私有符号**(历史事故,见 §6)。
- 模块级约束就近写在该目录的 `AGENTS.md`(现有:`mock/proto/AGENTS.md`、`docs/AGENTS.md`、`.agents/notes/AGENTS.md`),本节不复述。

## 4. 协作文件与决策笔记规则

- 开始任务前,优先读取项目根 `tools.md`、`memory.md`、`docs/agents/domain.md`,并按需检索 `docs/adr/`。
- 只读取当前项目根的协作文件;旧 `memory/archive/` 只按需读当月或最近一个归档,不批量加载历史。
- `tools.md` 记录稳定可复用的命令、路径、模式、坑点;写入前先读;不写单次任务日志。
- `memory.md` 是当前状态快照 + 最近活跃窗口;完整功能/修复闭环后整体覆盖更新,不做流水追加,移除失效项,目标 ≤120 行。
- 非平凡改动(行为 / 架构 / 跨文件契约 / 流程与工具链 / 测试策略 / 落盘格式)必须留下编号 ADR,代码与记录**同批提交**;判定表与四格写法见 `decision-notes` 技能。
- 唯一新决策库是 `docs/adr/`:编号连续、一篇一个主题,待评审 / 已实施 / 已否决 / 被取代的状态写在正文;严禁创建总索引,也不得恢复旧三状态目录作为写入入口。
- 已经生效的决定不能删:旧 ADR 保留原结论,只追加被谁、部分或完全取代的互链;迁移前 `.agents/notes/archived/` 永久冻结,不修改、不重编号。
- 被约束的代码入口留一行注释回指对应 `docs/adr/NNNN-*.md`。
- `docs/postmortem/` 是唯一允许写事故与血泪史的地方;结论要沉淀成一行回到本文件。

## 5. 验证、入口与关键路径

- 语法检查:`node --check <file>`(原型 `app.js` / `interactions.js` / `tools/*.mjs`)。
- 通道协议验证(不需要浏览器/手机/公网):`node protocol/verify-fixtures.mjs`(15 条 fixture / 454 项:恢复只有"增量或快照"两种结果)、`node protocol/verify-loopback.mjs`(26 项三角色回环,含中转清空后重启)、`node protocol/verify-vectors.mjs`(49 项跨端密码学向量:握手派生 + 设备身份 + transcript 拼串与签名 + AEAD 与箱容器 + 篡改拒绝)、`node protocol/verify-p2p-vectors.mjs`(42 项 P2P 向量:包格式/派生/打洞/HMAC/STUN 解析/篡改拒绝;**两侧实现的断言数必须相等**)。**改 `protocol/` 后四条都必须全绿**;改断言时补一次变异校验(做法见 `tools.md`)。
- connector 验证(pnpm 工程,细则见 `tools.md`):`cd connector; pnpm exec tsc --noEmit`、`pnpm build`、`pnpm test`(项数见 `tools.md` —— 不在此处复述,免得两处漂移;**fixtures 断言数须 = 454、向量须 = 49、P2P 向量须 = 42**,与参考侧相等)。**改 `connector/src/**` 后必须跑。**
- 多端边界校验(不需要 Flutter 工程):`node app/tools/verify-platform-boundary.mjs` —— 9 条规则扫 `app/lib`,自带规则自检(细则与项数见 `tools.md`)。**改 `app/lib/` 后必须跑。**
- 尺寸预算棘轮(不需要 Flutter 工程):`node app/tools/verify-size.mjs` —— 15 个文件 / 4 个类的行数与方法数**只降不升**,自带规则自检(细则见 `tools.md`)。**动 `app/lib/` 后必须跑。**
- 浏览器验证(独立 headless,不碰日常浏览器):`pwsh -File mock/proto/tools/cdp.ps1 -Port 9400`,然后
  `$env:CDP_URL='http://127.0.0.1:9400'; $env:NO_PROXY='127.0.0.1,localhost'` 再跑对应脚本。
  - `verify-proto.mjs` 布局与交互;`verify-authz.mjs` 授权矩阵 18 项;`verify-picker.mjs` 列表列固定;`verify-settings.mjs` 设置页导航与边界;`verify-tasks.mjs` 对话 dock 与自动化任务页;`measure-composer.mjs` 量尺寸。
  - `shoot*.mjs` 截图到 `mock/proto/shots/`。
  - 也可用 chrome-devtools MCP 直接驱动**已打开**的 `mock/proto/index.html` 做交互式排查(断言口径同 `verify-*.mjs`)。注意它连的是日常浏览器,而上面这条走独立 headless;**门禁以 headless 那组为准**。
- 关键入口:`mock/proto/index.html`(原型唯一入口);`app/lib/theme/dsh_theme.dart`(Flutter 主题入口)。
- 图标机生成:`node mock/proto/tools/extract-dsh-icons.mjs`(DSH 升级后重跑,勿手改产物)。
- 参考源码(只读,勿改):DSH `D:\sudy\github\deepseek-harness`;Agents-Anywhere `D:\sudy\github\Agents-Anywhere`;rikkahub `D:\sudy\github\rikkahub`。

## 6. 项目特定规则

- **改源码只用编辑工具,不用 shell 字符串替换**:shell 出错是静默的(已两次把源文件写成空/造出空文件),而编辑工具会报「没找到」。提交前必看 `git status` 完整清单,重点是**意外的文件**(空的、消失的、没见过的新文件)。事故记录见 `docs/postmortem/`。
- **工作区外的文件(如 `~/.dsh/**` 的 profile 配置)相反**:编辑工具会**报成功但不落盘**(2026-10-16 实测:`edit` 返回 Updated file,mtime/内容纹丝不动,由此白查了三轮)。这类文件用 shell 写,并**当场回读 + 看 mtime** 验证;改前先备份。判据与修法见 `tools.md` 的「无线局域网直连」小节。
- **Flutter 行为不许猜**:动 UI / 手势 / 布局前先 `node app/tools/flutter-api.mjs <符号>` 查**本机 SDK 源码**,引用写 `packages/flutter/lib/src/...:行号`;查不到按 `tools.md`「Flutter 行为查证」那张表的顺序继续(api.flutter.dev → docs.flutter.dev → issue/PR → **真机实测**)。框架外的行为(ROM 手势、输入法、权限)文档不保证,**量了才算数**,实测数据写进对应 ADR。
- **DSH 是权威,但手机不是缩小版桌面**:结构与文案优先照 DSH 源码;当 DSH 的桌面形态不适合触屏时(如模型放右侧、统计条位置)允许**有意偏离**,但必须在 `docs/design-and-tech-plan.md` 写明"这是有意偏离 + 原因"。
- **输入区三条硬规则**(方案 §7.2):附件在卡片内部上方;文字独占一行;控制行左组(`＋`/模型/权限)+ 右只有发送。
- **选择类列表**:行 = `[名称 / 其下标签组] [勾位(恒占位)]`;能力**不得**做成与名称同行的第三列(方案 §7.9)。
- **授权路径**:未授权绝不生效、勾选态不跨次残留、"允许一次"≠永久授权(方案 §7.10)。
- **插件**:不做"逐插件页面适配"(架构上不存在通用渲染);只做清单/状态/启停/安装日志 + `volatile` 字段通用表单,其余标注"需在电脑上编辑"(方案 §12)。
- **密钥**:API 密钥值不回传手机,改密钥只发新值(方案 §7.5)。
- **从别人的 PR 重做代码**:原始提交在 `refs/pull/<n>/head`(PR 关闭后 GitHub 仍保留),`git fetch origin refs/pull/<n>/head` 可取。重写不是 cherry-pick —— **要保留作者就用 `git commit --author='Name <email>'` 写提交**(committer 仍是维护者),PR 正文再写「来源与署名」、ADR 记来源。**PR 正文里的 `Co-authored-by` 不进贡献者列表**:GitHub 按 commit 的 author 统计,正文只是给人看的。

## 7. 维护原则

- 本文件保持短、小、硬,≤1,950 词;超限先下沉到 `docs/` 再精简,不删约束凑数。
- 近期状态放 `memory.md`,稳定协作知识放 `tools.md`,现状事实放 `docs/`,现行项目决策的因果取舍放 `docs/adr/`。
- 模块级规则就近放子目录 `AGENTS.md`,不往根上堆。
- 解释性长文回到 `docs/`。
