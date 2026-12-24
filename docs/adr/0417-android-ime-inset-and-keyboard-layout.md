# Agent Note: Android 15+ 输入法遮挡输入栏 —— 原生 IME inset 根部并入 MediaQuery，连同底部 sheet / 抽屉 / 滚动收键盘

Status: implemented
Date: 2026-12-24

## Problem

真机（`d61cf622`，Xiaomi 23113RKC6C，Android 16 / SDK 36，HyperOS V816，搜狗小米输入法
`com.sohu.inputmethod.sogou.xiaomi/.SogouIME`，已装 `io.github.imzlzl.dsh_mobile` 0.2.28-v5）：
在聊天页点输入框弹起键盘后，**输入栏被键盘整个盖住**，用户看不到自己打的字。

- 键盘弹起后 `uiautomator dump` 的 `EditText` 仍是 `bounds="[54,2004][1036,2112]"`（0px 位移），
  而 `dumpsys window` 的 `InsetsSource id=3 type=ime frame=[0,1479][1080,2400]` 是 921px
  （921 / 2.625 = 350.86dp）；`dumpsys input_method` 的 `mInputShown=true`。
- logcat（app pid 28904）：`InsetsAnimationCtrlImpl: notifyFinished shown: true, currentInsets:
  Insets{left=0, top=0, right=0, bottom=921}` —— 窗口这一层的 IME inset 是在的。
- 清单是 `android:windowSoftInputMode="adjustResize"`（`app/android/app/src/main/AndroidManifest.xml`），
  `targetSdk=36`（`app/android/app/build.gradle.kts`）。Android 15（API 35）起强制 edge-to-edge，
  `adjustResize` 被系统忽略：窗口不缩，系统只把 IME 当 inset 交给应用。
- 隔离 widget test 证明 Dart 侧让位链路正常：`tester.view.viewInsets = FakeViewPadding(bottom: 921)`
  时 `Scaffold` 把底部输入栏从 y≈914 抬到 y≈563（`packages/flutter/lib/src/material/scaffold.dart:3222-3224`）。
  ⇒ 真机上的实际值是 `MediaQuery.viewInsets.bottom == 0`：引擎没有把 IME inset 报进 Dart。
  同机 2026-11-04 的 Android 15 记录（commit `3f711bb` 的笔记、ADR-0318「IME 高度这次不搬」）也是
  「`viewInsets` 恒 0」，当时试过只改清单（`adjustNothing`，`b1bd985`）被真机否掉。

同一轮排查还发现 4 处键盘相关的细节缺口（都是同一个根因面或紧邻的键盘让位）：

1. **所有 `showDshSheet` 底部 sheet**（新建会话的工作区搜索、项目/工作区重命名等带 `TextField` 的
   sheet）：`showModalBottomSheet` 没传 `isScrollControlled: true`，高度被框架钉死在屏高的 9/16
   （`packages/flutter/lib/src/material/bottom_sheet.dart:618-624`）；`ModalBottomSheetRoute` 本身
   不读 `viewInsets`，`_SheetFrame` 也没让位 ⇒ 键盘弹起时输入框被盖住。
2. **消息列表拖不动键盘**：`chat_page.dart` 的消息 `ListView` 没有 `keyboardDismissBehavior: onDrag`
   （`packages/flutter/lib/src/widgets/scroll_view.dart:520-535`），首页/抽屉的会话列表同样没有。
3. **抽屉里搜索时列表底部被键盘盖住**：`session_drawer.dart` 的 `ListView` 没有按
   `MediaQuery.viewInsets` 留底部内边距，最后几条会话滚不到键盘上方。
4. **安装插件对话框**（`plugins_page.dart` 的 `_InstallDialog`）：`AlertDialog` 的 `content` 是不可滚的
   `Column`，`autofocus` 的输入框弹起键盘 + 大字号时可能溢出（`AlertDialog` 自己会把
   `viewInsets` 加进 `insetPadding`，`packages/flutter/lib/src/material/dialog.dart:268-269`，但内容不会缩）。

另外核对过但**不改**的一处：手机 `HomeShell` 的 `Scaffold` 虽 `extendBody: true`，但框架把
`bottomNavigationBar` 定位在 `size.height - height`（`packages/flutter/lib/src/material/scaffold.dart:1037,1050-1053`），
键盘弹起时它是被键盘盖住而不是浮到键盘上；body 由 `minInsets` 缩到键盘上沿。这是框架既有语义，不重复造。

## Decision

### 1. 原生量 IME 高度，只在根部并进 `MediaQuery` 一次

- **原生侧**（`app/android/app/src/main/kotlin/io/github/imzlzl/dsh_mobile/MainActivity.kt`）：
  - `configureFlutterEngine` 里注册 `dsh/ime` 通道（只建通道，不引第三方插件、不新增依赖：
    `androidx.core:core:1.13.1` 已在 `app/android/app/build.gradle.kts` 的 `dependencies` 里）；
  - `onCreate`（`super.onCreate` 之后）在 `window.decorView` 上挂
    `ViewCompat.setOnApplyWindowInsetsListener`：读 `WindowInsetsCompat.Type.ime().bottom`，除以
    `resources.displayMetrics.density` 后经通道 `invokeMethod("inset", dp)` 报给 Dart；
    **原样返回 `insets`（不消费、不改 padding）** —— 让位只在 Dart 侧算一次；
  - `cleanUpFlutterEngine` 里 `ViewCompat.setOnApplyWindowInsetsListener(window.decorView, null)`
    摘掉监听并清空通道句柄。
  - 不改 `AndroidManifest.xml` 的 `adjustResize`：API < 35 维持既有行为（引擎照常报 inset，取 max 后不变）；
    API 35+ 系统本来就忽略它，inset 仍会派发到 `decorView`（上面的 `InsetsSource` 证据）。
- **Dart 平台层**（新增 `app/lib/platform/ime_inset.dart`）：`ImeInset.bottom`（`ValueNotifier<double>`，dp）
  + `ImeInset.attach()` 挂 `dsh/ime` 的 `MethodCallHandler`；`main()` 在
  `WidgetsFlutterBinding.ensureInitialized()` 之后调一次（与 `platform/notify_factory.dart` 同一个装配理由）。
- **根部唯一合并点**（新增 `app/lib/ui/ime_inset_media_query.dart` 的 `ImeInsetMediaQuery`，放在
  `MaterialApp.builder` 里、Navigator 之上）：
  - 原生高度经构造参数 `nativeBottom: ValueListenable<double>` 注入（`main.dart` 传 `ImeInset.bottom`），
    UI 层不直接 import 平台实现；
  - `merged = max(MediaQuery.viewInsets.bottom, nativeBottom)`；
  - 覆盖 `viewInsets.bottom = merged`，并按 `MediaQueryData` 自己的定义
    `padding = max(0, viewPadding - viewInsets)`（`packages/flutter/lib/src/widgets/media_query.dart:154-159`）
    重算 `padding.bottom`（否则键盘弹起时 `SafeArea` / 底部安全区还按「键盘不存在」多留一条手势条高度）；
  - 引擎值已 ≥ 原生值时直接返回 `child`（正常机型零改动）；`WidgetsApp` 自身不加 `MediaQuery`
    （`packages/flutter/lib/src/widgets/app.dart:367`，根 `MediaQuery.fromView` 由 `View` 提供，
    `packages/flutter/lib/src/widgets/view.dart:275`），所以 `builder` 的 context 能读到引擎原始值。
  - 于是 `Scaffold.resizeToAvoidBottomInset`、`AlertDialog`、`showModalBottomSheet` 的让位逻辑
    全部沿用框架语义，**只算一次**（取 max 而不是相加，杜绝双缩）。

### 2. 底部 sheet 随键盘让位并恢复 80% 高度上限

- `app/lib/ui/dsh_sheet.dart` 的 `showDshSheet` 加 `isScrollControlled: true`（解除 9/16 钉死）；
- `_SheetFrame` 在现有 `SafeArea(top: false)` 的内层加
  `Padding(padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom))` 包住 `Column`：
  键盘弹起时 sheet 视觉底边停在键盘上沿；键盘收起时 `padding.bottom` 由根部合并层恢复成手势条高度，
  `SafeArea` 照旧。

### 3. 滚动收键盘 + 抽屉列表底部让位 + 两个文本输入对话框可滚

- `app/lib/ui/chat_page.dart` 的消息 `ListView.builder`、`app/lib/ui/session_home_page.dart`
  `_buildList` 的三个 `ListView`、`app/lib/ui/session_drawer.dart` 的会话 `ListView` 加
  `keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag`；
- `app/lib/ui/session_drawer.dart` 的会话 `ListView` 底部 padding 取
  `MediaQuery.viewInsetsOf(context).bottom`（抽屉槽位 `removeBottomInset` 为默认 `false`，
  `packages/flutter/lib/src/material/scaffold.dart:2985-2990`，能读到根部合并后的值）；
- `app/lib/ui/plugins_page.dart` 的 `_InstallDialog` 与 `app/lib/ui/queue_dock.dart` 的
  `_EditQueueDialog`（`autofocus` 多行 `TextField`）的 `AlertDialog` 都加 `scrollable: true`：
  键盘 + 大字号 + 小屏时标题与内容可滚、保存/取消键固定可见，不溢出也不把输入框挤没。

## Alternatives considered

1. **在 `ChatPage` 里按 `viewInsets` 手动 `Padding`（`b1bd985` / PR #4 的路子：`resizeToAvoidBottomInset: false`
   + `Padding(bottom: viewInsets.bottom)`）**
   - 最强理由：不碰原生、不新增通道，纯 Dart 可测。
   - 为何被否：① 真机实测引擎报 0，那条路在目标机型上根本没效果（ADR-0318 已记「已被否」）；
     ② 即便引擎正常，它把「谁缩」从 `Scaffold` 挪到页面层，`AlertDialog`、底部 sheet、抽屉都拿不到，
     每个面还得再写一遍。
2. **只改清单为 `adjustNothing`**
   - 最强理由：Android 官方对 edge-to-edge 的推荐写法，一行搞定。
   - 为何被否：`b1bd985` 已在同机实测无效（窗口不再缩，但引擎照样不报 `viewInsets`）；而且会改变
     API < 35 设备的系统行为。
3. **把原生值直接当 `viewInsets`（覆盖而非取 max）**
   - 最强理由：逻辑更简单。
   - 为何被否：iOS / Windows / 正常 Android 机型上没有原生发送方（`ImeInset.bottom` 恒 0），覆盖会把
     本来正常的 `viewInsets` 清零；取 max 让「引擎报不报」在界面上没有第二种表现。
4. **给原生 inset 接 `WindowInsetsAnimationCompat` 逐帧上报 / 自己做键盘跟手动画**
   - 最强理由：键盘升降时输入栏可以逐帧贴着键盘走，而不是起止两帧跳。
   - 为何被否：本片的判据是「输入栏不被遮挡、位置正确」；逐帧上报要把每帧 insets 跨通道发到 Dart
     并触发整页重建，复杂度和掉帧风险都高。`onApplyWindowInsets` 在动画结束时给出最终值已满足判据；
     跟手动画留作后续（本 ADR 记录为已知边界）。
5. **在 `HomeShell` 的 `Scaffold` 上 `resizeToAvoidBottomInset: false` + 自己给列表加键盘 padding**
   - 最强理由：担心底部导航栏浮到键盘上。
   - 为何被否：读框架源码（`scaffold.dart:1037,1050-1053`）确认 `bottomNavigationBar` 固定在
     `size.height - height`（键盘弹起时在键盘后面），body 已经缩到键盘上沿 —— 不需要改。

## Consequences

- 收益：Android 15/16 上点输入框，聊天输入栏、底部 sheet（工作区搜索 / 重命名）、`AlertDialog`、
  抽屉会话列表都能正确让位到键盘上方；其它平台 / 正常机型上 `max(引擎, 原生)` 值不变，行为不回退；
  不新增依赖、不改协议与连接器。
- 代价：新增一条平台通道 `dsh/ime` 与两个小文件（`platform/ime_inset.dart`、`ui/ime_inset_media_query.dart`）；
  `main.dart` 行数 2044 → 2050（棘轮上限 2050），`chat_page.dart` 4249 → 4250（上限 4250）；
  `dsh_sheet.dart` 的 sheet 最高从 9/16 屏高恢复为既有的 80% 设计上限（带 `TextField` 的 sheet 会更高一些）。
- 边界：原生只在 `onApplyWindowInsets` 回调时上报（键盘起止），不做逐帧跟手动画；Dart 侧 `ImeInset.bottom`
  默认 0，非 Android 平台没有原生发送方（仍注册了 `dsh/ime` 的处理器，但恒为 0，合并结果与引擎值一致）；
  `MediaQuery.viewInsets` 被 `Scaffold` 消费后，body 内部读到的仍是 0（框架既有语义），本片没有新增依赖它的读取。

## 代码入口回指

- `app/android/app/src/main/kotlin/io/github/imzlzl/dsh_mobile/MainActivity.kt`（`dsh/ime` 通道 + `decorView` 的 IME insets 监听）
- `app/lib/platform/ime_inset.dart`（`ImeInset.bottom` / `attach()`）
- `app/lib/ui/ime_inset_media_query.dart`（根部 `max(引擎, 原生)` 合并 + `padding.bottom` 重算）
- `app/lib/main.dart`（`ImeInset.attach()` 与 `MaterialApp.builder` 里的 `ImeInsetMediaQuery(nativeBottom: ImeInset.bottom)`）
- `app/lib/ui/dsh_sheet.dart`（`isScrollControlled: true` + `_SheetFrame` 键盘让位）
- `app/lib/ui/chat_page.dart`、`app/lib/ui/session_home_page.dart`、`app/lib/ui/session_drawer.dart`（`keyboardDismissBehavior: onDrag`；抽屉列表底部让位）
- `app/lib/ui/plugins_page.dart`（`_InstallDialog` 的 `scrollable: true`）
- `app/lib/ui/queue_dock.dart`（`_EditQueueDialog` 的 `scrollable: true`）

## 验证

- `dart format --output=none --set-exit-if-changed lib test` → 478 个文件 0 改动。
- `dart analyze --fatal-infos lib test` → No issues found。
- `flutter test --no-pub --timeout 60s` → **2185 / 2185** 全过（新增 `app/test/keyboard_inset_test.dart`
  10 条：`dsh/ime` 通道解码、真实装配点 `DshMobileApp` 根部接入、引擎 0 + 原生 921px 只让位一次、
  引擎与原生同值取 max 不相加、只有引擎报时照旧让位、键盘收起回底部、`padding.bottom` 归零、
  底部 sheet 恢复 80% 高度且输入框在键盘上方、拖动消息列表收键盘、抽屉列表最后一行滚到键盘上方；
  `app/test/queue_dock_test.dart` 增 1 条：小屏 + 2.0 字号 + 键盘弹起时编辑排队消息对话框可滚、
  输入框与保存键仍在屏内 —— 去掉 `scrollable: true` 时该用例失败，恢复后转绿）。
  写码前先跑该文件确认红灯（装配点 / sheet / 拖动 / 抽屉 4 条失败），实现后转绿。
- `node app/tools/verify-platform-boundary.mjs` → ALL CHECKS PASSED — 1218 项（规则自检 37 +
  扫描 263 个 Dart 文件 + 9 条规则各有适用文件）。
- `node app/tools/verify-size.mjs` → PASS（263 个文件 / 666 个类；`main.dart` 2050 ≤ 2050、
  `chat_page.dart` 4250 ≤ 4250）。
- `node app/tools/verify-rpc-single-caller.mjs` → PASS；`node mock/proto/tools/verify-icons.cjs` → ALL CHECKS PASSED。
- **真机回归**（`d61cf622`，`flutter build apk --release --build-name=0.2.28-v6 --build-number=2038
  --target-platform android-arm64` → `adb install -r`；`firstInstallTime=2026-12-17 09:57:57` 不变）：
  - 修前（v0.2.28-v5）：键盘 `InsetsSource type=ime frame=[0,1479][1080,2400]`（921px = 350.86dp）、
    `mInputShown=true` 时，聊天输入框 `EditText bounds="[54,2004][1036,2112]"`（0px 位移，被完全盖住）。
  - 修后（v0.2.28-v6）：同一键盘帧下 `EditText bounds="[54,1125][1036,1233]"` —— 底边 1233 ≤ 键盘上沿
    1479，上移 879px ≈ 334.9dp；输入框下方依次是输入卡控制行、统计条 36dp 与 6dp 底距（合计 246px ≈ 93.7dp），
    整张输入卡在键盘上方。`adb shell input text ime-check` 后 `EditText text="ime-check"`，截图可见
    （`phone-ime-typed.png`）；按返回收键盘后 `mInputShown=false`、`EditText` 回到 `[54,2004][1036,2112]`。
  - 底部 sheet（选择项目新建会话）：点搜索框弹键盘后滚到底，最后一个工作区 `deepseek-harness`
    的 bounds 为 `[53,1253][1028,1437]`（底边 1437 ≤ 1479），整行在键盘上方。
  - 拖动消息列表（(540,700) → (540,1200)）后 `mInputShown` 由 `true` 变 `false`。
  - 评审后重建 **v0.2.28-v7（2039）**（`firstInstallTime=2026-12-17 09:57:57` 不变）复测：点聊天输入框
    后 `mInputShown=true`、`InsetsSource type=ime frame=[0,1479][1080,2400]`，`EditText`
    `bounds="[54,1125][1036,1233]"`；`input text ime-v7-check` 后 `text="ime-v7-check"` 且截图里输入卡
    （输入框 + 控制行 + 统计条）整块位于键盘上方（`phone-v7-typed.png`）；按返回后 `mInputShown=false`、
    `EditText` 回到 `[54,2004][1036,2112]`，草稿已清空。
  - 未在真机单独复测：抽屉搜索列表底部让位（由 `keyboard_inset_test.dart` 的 widget 用例覆盖）、
    安装插件对话框 `scrollable: true`（框架行为，未加专项用例）、编辑排队消息对话框（由
    `queue_dock_test.dart` 的 widget 用例覆盖，真机未构造排队消息）；iOS / Windows 未涉及（没有原生
    发送方，`ImeInset.bottom` 恒 0）。
