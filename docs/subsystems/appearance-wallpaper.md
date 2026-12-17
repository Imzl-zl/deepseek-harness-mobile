# 外观：壁纸与透明度

手机端的"背景 + 透明度"。**这是 DSH 没有的两项**（DSH 外观只有三档亮暗 + 字号字体），
属于手机侧自有的外观扩展；取舍与代价见
`.agents/notes/archived/2026-10-31-wallpaper-and-surface-alpha.md`（玻璃限域一条已被
[2026-12-13 手机端主题、字号、玻璃外壳与触控基线](../../.agents/notes/implemented/2026-12-13-mobile-ui-foundation-phase1.md) 取代）。

## 设置页两行

| 行 | 值 | 交互 |
|---|---|---|
| 背景 | `无` / `已设置` | sheet：从相册选一张 / 去掉背景（有壁纸时才出现） |
| 透明度 | `0%`–`100%` | Sheet 内滑杆，拖动即时预览受该偏好控制的表面 |

两行紧跟「主题」，不附解释性文案。

## 透明度与玻璃材质

壁纸透明度是本地偏好：`0%` 为不透明，`100%` 为该偏好作用的表面无填色。轻液态玻璃是固定外壳预设，不是对壁纸或滚动内容整页加滤镜。正文、代码块和会话树不随透明度落入低对比度；固定浮壳上的文字按合成后背景校验对比度。

| 常量 | 值 | 作用 |
|---|---|---|
| `kTransparencyOpaque` | 0 | 实心 |
| `kTransparencyMax` | 100 | 全透 |
| `kTransparencyOnWallpaper` | 12 | 刚设壁纸且透明度还是 0 时给的初始值（只是起点，可调回 0） |
| `kGlassBlurSigma` | 20 | 固定悬浮外壳轻玻璃的模糊半径（逻辑像素） |

表面 alpha = `1 − 透明度/100`，只用于固定悬浮外壳；正文、代码块与会话树保持不透明。常量与换算都在 `app/lib/model/appearance.dart`。

## 存储

- **壁纸**：`<App 私有目录>/files/appearance/wallpaper.img`，固定名、不带扩展名（格式由选图原生侧定，
  解码器按内容识别）。目录由 `sqflite` 的 `getDatabasesPath()` 父目录推出。
- **透明度**：`device.transparency`，整数百分数 `0`–`100`（`data/ui_state.dart` 的 `UiKey.transparency`）。
- **没有"有没有壁纸"的键**：由那张文件在不在决定，避免两份真值。

## 渲染链

1. `main.dart` 的 `MaterialApp.builder` 包一层 `DshWallpaperLayer`：壁纸 → 全部界面。
   所有路由与 sheet 都在它上面，换壁纸只需这一处。
2. 壁纸与表面色分层：页面背景显示壁纸；`DshColorTokens.withSurfaceAlpha` 只给固定悬浮外壳派生透明表面色，正文、代码块、会话树与列表行仍用不透明主题 token，文字 / 强调色 / 描边不随滑杆变。`scaffoldBackgroundColor` 与 `colorScheme.surface` 保持页面背景职责，不覆盖内容层级。
3. 壁纸按屏幕像素宽解码（`ResizeImage.resizeIfNeeded`），独立 `RepaintBoundary`。
4. **轻液态玻璃只贴固定悬浮外壳**（`DshGlass`）：顶栏、输入卡、接管卡与弹出 Sheet 可用轻模糊与高光描边；只有背景表面透明时才挂 `BackdropFilter`。正文、代码块、会话树与滚动列表子项保持不透明高对比，禁止在其中挂 `BackdropFilter`。
5. **底部 Dock 栈不涂整宽底色**（`chat_page.dart` 包裹层与 `dsh_composer.dart` band 只负责间距）：壁纸铺到屏幕底；输入卡、接管卡与需要浮起的摘要使用各自固定外壳表面，统计行是无底色纯文字。目标条与排队条保持实色高对比。

## 边界

- **不做全屏实时模糊**：每帧对整窗口走高斯，滚动稳定掉帧。壁纸保持清晰。
- **不进协议**：壁纸与透明度是纯本地渲染，电脑侧不知道也不需要知道。
- **壁纸以 `ImageProvider` 进 UI**：`ui/` 不许 `import 'dart:io'`
  （`app/tools/verify-platform-boundary.mjs` 的 `ui-no-platform-import`）；读盘在
  `platform/wallpaper_store.dart`，装配层包成 `MemoryImage`。
- **选图另存一份**，不引用相册路径：权限被收回或原图被删时，引用会让壁纸某天变白。
- 保存前真解码一次；坏图不落盘，错误如实弹提示。

## 验证

- `cd app; flutter test test/appearance_test.dart test/appearance_wallpaper_test.dart test/settings_appearance_test.dart`
- `node app/tools/verify-platform-boundary.mjs`
- 真机：`flutter build apk --debug` + `adb install -r build\app\outputs\flutter-apk\app-debug.apk`。
