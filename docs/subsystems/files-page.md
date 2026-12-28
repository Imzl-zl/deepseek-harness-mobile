# 文件页

现状事实。因果取舍见
`docs/adr/0212-workspace-file-browser.md`，
方法表见 `remote-channel.md` §5.7 的 `file.list` / `file.read`。

## 1. 它是什么

抽屉底栏「文件」→ 工作区目录浏览 + 文本预览。数据来自宿主的
`workspaceFiles`（`packages/api/workspace-files/src/index.ts`）：

| 手机上的事 | 连接器方法 | 宿主方法 |
|---|---|---|
| 列一个目录 | `file.list` `{sid, path}` | `workspaceFiles.list(workspaceFileScope, location, signal)`（`:384`） |
| 读一页文本 | `file.read` `{sid, path, offset?, limit?}` | `workspaceFiles.read(workspaceFileScope, location, range, signal)`（`:253`） |

**scope 由宿主自己的 `workspaceFileScope` lookup 按 sessionId 解析**（`:223-230`）：
0.4 的 `scope` 是 `{sessionId, roots: [{host, rootDir}]}`（`scope-auth.ts:36-41`）。连接器不
自己拼会话 cwd / sandboxPolicy 的回退 —— 拼一份就是第二份真值。

## 2. 路径规则

- `path` 是**相对工作区的路径**，根是空串（手机发空串，连接器归一成 `.`）；连接器再按
  `scope.roots[0].rootDir` 拼成 0.4 要求的绝对 `WorkspaceLocation.path`，exec-host 绑定时带
  `hostId`（`connector/src/dsh/files.ts` 的 `locationOf`）；
- 子项路径 = `父路径 + '/' + name`（宿主 `list` 的类型注释，`types.ts:108-123`）；
- **`list` 的越界（`..`、绝对路径、符号链接）由宿主按 roots 判**（越界回
  `workspace-file/outside-workspace`）；**`read` 按 DSH 0.4 的语义不设工作区围栏**，
  绝对路径与工作区外文件由授权主机的文件系统决定（`workspace-files/README.md` 的
  Addressing and paths）。手机不解析归属。

## 3. 不做什么

- **`readBytes` 不接**：原样字节会撞我们这条管道的单帧预算（契约 §40）。要看图片得先量帧。
- **工作区 `changes` 流（`mode:'stream'`）不订**：改动记录走独立的一次性方法
  `file.changes` / `file.diff`（`changes-card.md`），不是给文件页加订阅。
- **不写文件**：宿主这一面本来也只有读（`stat` / `list` / `read` / `readBytes`）。
- 非普通文件（`type: 'other'`）列出来但**不给点**：宿主 `read` 也会拒。

## 4. 界面

- 顶栏：返回 + 「文件」+ 刷新（从当前目录重读）。
- 位置行：**可点的面包屑**（「工作区根」→ 各级目录，每段一个 `file.list` 的 `path`；
  当前目录那一段禁用；长路径横向滚，不折行）+「上级」（根目录时没有）。
- 行：图标 + 名字 + 大小（普通文件且后端报得出才显示）；目录点一下进去，文件点一下进预览。
- 清单被宿主的条目上限截断时**明说**（「只列出了前面一部分」）—— 不假装列全。
- 三种"没有"分开说：**没有文件服务**（老连接器，不发请求）/ **这个目录是空的** / **读取失败**
  （显示电脑侧原话）。
- 预览页：等宽字体、可选中复制、左列**文件行号**（从 1 起；末尾换行不算一行；
  按最大号补齐宽度）；按行分页，`eof` 之前有「加载更多」；底部报已读行数
  （到末尾时写「共 N 行（已到末尾）」）。
- `.html` / `.htm` 文件在预览页默认走「预览」态（Android 原生 WebView 离线沙箱，
  见 `html-preview.md`），并可切到「源码」态查看带行号分页；非 Android 平台显示
  「HTML 预览目前仅支持在 Android 上渲染」，源码态照常可用。

## 5. 能力位

`repo.info.caps.files`（连接器侧 `filesAvailable(ctx)`：`workspaceFiles` 与 `typert`
两个键俱在才 true，**与挂不挂这两个方法读同一个函数**）。

## 6. 已知边界

- **需要一个当前会话**：scope 按 sessionId 解析，没进任何会话时列不了目录（连接器回
  `internal` 说清"这个会话没有工作目录"）。
- **预览只读一页**：默认页由宿主的 `maxLines` / `maxBytes` 定；很长的大文件要按「加载更多」
  逐页读，且每次翻页都是一次请求。
- **只读文本**：宿主对四种"读得懂但打不开"各回一个码，手机按码换文案
  （`app/lib/model/file_failure.dart`，照桌面
  `ui-sidebar-documentpreview/src/client/failure-line.ts:24-34` 与 `locales.ts:27-31`）：

  | 码 | 手机显示 |
  |---|---|
  | `workspace-file/not-text` | 该格式文件暂时无法预览 |
  | `workspace-file/too-large` | 单页内容超过上限，无法读取 |
  | `workspace-file/not-found` | 找不到这个文件 |
  | `workspace-file/not-regular-file` | 该路径不是普通文件，没有可显示的内容 |

  这四类**不重试**（`disable-and-annotate`，§3.1）。桌面在 `not-text` / `too-large`
  上还提供"用外部程序打开"；手机没有这条能力，所以只说不能预览。
  其它码保留 `读取失败：{宿主原文}`（桌面 `error.unavailable` 同一句）。
  DSH 0.4 的 `list`/`read` 还会回 `outside-workspace` / `not-directory` /
  `host-not-authorized` / `host-unavailable`；前三个是置灰并注明、`host-unavailable`
  是退避重试（§3.1），预览文案走上面的默认分支保留宿主原文。
- **按后缀选渲染器**（与桌面 viewer 注册表同一张表）：`.md` / `.markdown` 走 `DshMarkdown`
  （`app/lib/model/file_open.dart` 的 `isMarkdownPath`，照 `markdown/index.ts:17`），
  其余按等宽代码字体（`text/index.ts:16` 的纯文本兜底）。
- **代码高亮**：认得出的后缀上 `re_highlight`（纯 Dart，28 种语言，
  `app/lib/ui/dsh_code_highlight.dart`），认不出按纯文本；聊天里的围栏代码块同一套。
  图片 / PDF / Excel / Office 在文件页仍要 `file.readBytes`，它不在能力位里
  （`connector/src/dsh/files.ts:14`、`caps.ts:172-177`：原样字节撞单帧预算），属于协议扩展，未做；
  会话事件里的图片走 `attachment.read`（`attachments.md`）。
