/// DSH 顶栏（照 `mock/proto/index.html` 的 `.appbar`）。
///
/// ## 它长什么样（数值取自 `styles.css`，**不是估的**）
///
/// ```
/// ┌──────────────────────────────────────┐
/// │ ☰  标题(超长省略)  ⑵任务运行中  ⊕   │  height: 56px + safe-top
/// └──────────────────────────────────────┘
/// ```
///
/// - 左：`☰` 开抽屉（`.ib`，`panelLeft` 图标）；
/// - 中：标题，`flex:1` 且 `min-width:0` 好让省略号生效；
/// - **状态位**（`.statuspill`，`min-height:30` / `border-radius:15` /
///   `max-width:42vw`）：有后台任务显任务数，否则显文件变更；点它开右侧抽屉；
/// - 右：`＋` 新建会话（`newChat` 图标）。
///
/// ## 为什么这一条单独成组件
///
/// 三个页面（聊天 / 设置 / 任务）各有一个顶栏，而它们的左右按钮语义相同、
/// 只换标题与中段。分开写会让"抽屉按钮在聊天页是 `panelLeft`、
/// 在设置页是 `chevronLeft`"这类不一致悄悄出现。
library;

import 'package:flutter/material.dart';

import '../model/chat_item.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import '../theme/dsh_theme.dart';
import '../theme/dsh_type.dart';
import 'dsh_glass.dart';
import 'dsh_menu_glyph.dart';
import 'dsh_popover.dart';
import 'dsh_state_dot.dart';

/// 顶栏上的一个图标按钮（`.ib`）。
///
/// 实际命中区 `44×44dp`；视觉图标保持 16~20dp。
class DshAppBarButton extends StatelessWidget {
  const DshAppBarButton({
    super.key,
    this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 16,
    this.mirrorX = false,
    this.glyph,
  }) : assert((icon == null) != (glyph == null), '图标名与自画字形二选一（图标集里没有的字形才自画）');

  /// DSH 图标名（必须是 [DshIcons.names] 里的一员）；与 [glyph] 二选一。
  final String? icon;

  /// 自画字形。图标集里没有的字形走它（例如 `☰`，见 `dsh_menu_glyph.dart`）。
  final Widget? glyph;

  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;

  /// 把图标**水平镜像**再画。
  ///
  /// 只有右抽屉按钮用：DSH 那个按钮的图形就是左侧栏图标的镜像
  /// （`ui-sidebar-right/src/client/shell/ExpandButton.tsx:13-14` 原注释
  /// "The glyph is the left sidebar's collapse icon mirrored"），
  /// 而图标集里只有 `panelLeft` 一个面板图标 —— 镜像它，不新增字形。
  final bool mirrorX;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final mark = glyph ?? DshIcon(icon!, size: size, color: c.labelSecondary);
    final button = SizedBox(
      width: 44,
      height: 44,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: Center(
            child: mirrorX ? Transform.flip(flipX: true, child: mark) : mark,
          ),
        ),
      ),
    );
    return Semantics(
      // 纯图标钮：角色自己报（`InkWell` 只装点击动作，不装 `isButton`）。
      // 判据与验证见 `app/test/tappable_semantics_test.dart`。
      button: true,
      child: tooltip == null
          ? button
          : Tooltip(message: tooltip!, child: button),
    );
  }
}

/// 顶栏上的**连接状态点**（可点）。
///
/// ## 为什么是点，不是文字胶囊
///
/// 原型原来是 `.statuspill`（文字："已连接" / "重连中…"）。手机顶栏宽度有限，
/// 一行里要塞 `☰ 标题 状态 右抽屉 ＋`，文字状态位把标题挤到只剩一半；
/// 而 DSH Web 那边**连接正常时根本不显示指示器**（`ConnectionIndicator` 只在
/// 异常/重连/刚恢复三态出现，`ui-primitives/src/ConnectionIndicator.tsx:29-45`）。
///
/// 所以这里取中间形态：**点缩小成状态点**（形状与颜色照 DSH 的 `StateDot`，
/// 见 `dsh_state_dot.dart`），文字退进 tooltip。
///
/// ## 点它做什么（照 DSH 的按钮语义）
///
/// DSH 的异常/重连指示器**本身就是"立即重连"按钮**
/// （`ConnectionIndicator.tsx:75-81`：`onClick={onReconnect}`）。
/// 手机上把"点它"统一成**连接操作 sheet**：重试连接 / 重新配对 / 打开侧面板 / 断开。
/// 这样"任何状态 ≤2 步走到重新配对"的硬判据仍然成立（点 1 → sheet 里选 1），
/// 而右抽屉的入口移交给了隔壁那个独立按钮（见 [ChatAppBar.onOpenSide]）。
class DshConnectionDotButton extends StatelessWidget {
  const DshConnectionDotButton({
    super.key,
    required this.state,
    required this.tooltip,
    required this.onAnchorPressed,
  });

  /// 点的语义（由调用方按连接状态映射）。
  final DshStateDotState state;

  /// tooltip / 无障碍名。文案由 `model/chat_item.dart` 的 `connectionLabel` 给，
  /// 不在这里另写一套说法。
  final String tooltip;

  /// 点它做什么：把**自己的矩形**交给调用方（连接操作浮层要长在这个点下面）。
  ///
  /// 锚点由这枚按钮自己的 44×44dp 触摸区域量；用整条顶栏或屏幕宽度当锚点会跑偏。
  final void Function(Rect anchor)? onAnchorPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Builder(
        builder: (inner) => SizedBox(
          // 状态点仍然是 10~14px，外层命中区按 ≥44×44dp 计算。
          width: 44,
          height: 44,
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onAnchorPressed == null
                  ? null
                  : () => onAnchorPressed!(dshAnchorOf(inner)),
              child: Center(child: DshStateDot(state)),
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶栏上的**计数 chip**（子智能体 / 后台任务）。
///
/// ## 为什么是"图标 + 计数"，没有文字
///
/// DSH Web 把这两枚放在 header 的 actions band 里，是**全文本**的
/// （`ui-subagent` 的 `{count} 个子智能体`、`ui-jobs` 的 `{count} 个后台任务运行中`，
/// `ui-conversation/src/client/skeleton/ConversationSession.tsx:127-129`）。
/// 手机放不下：411.4dp 屏上顶栏留给「标题 + chip」的只有 285.4dp，而
/// 单枚全文本 chip 实测 **137.8dp** / **174.5dp**（`topbar_chips_test.dart` 里记着这两个数）。
///
/// 所以手机上留**形态**（同一行、可点、在跑时画转圈点），把**全文本退进
/// aria/tooltip** —— 文案仍与 DSH 逐字一致，只是不再占顶栏宽度。
/// 取舍见 `.agents/notes/archived/2026-10-17-topbar-single-row-and-stats-scroll.md`。
class DshCountChip extends StatelessWidget {
  const DshCountChip({
    super.key,
    required this.count,
    required this.running,
    required this.icon,
    required this.label,
    required this.onTap,
    this.failed = false,
  });

  /// 显示的数字（子智能体报总数、后台任务在跑时报在跑数 —— 由调用方按
  /// `subagentChipLabel` / `jobChipLabel` 算好，这里不重算一遍）。
  final int count;

  /// 在跑的个数；> 0 时前导槽画转圈点（DSH 的 `activitySlot`）。
  final int running;

  /// 不在跑时前导槽里的图标（触屏没有 hover，图标是"这是哪一类"的唯一线索）。
  final String icon;

  /// aria / tooltip：与 DSH 逐字一致的那句全文本。
  final String label;

  /// 目录**读失败**（`SubagentCatalog.state == error`）。
  ///
  /// 有它这枚 chip 才会在 `count == 0` 时也显示：DSH 的判据是
  /// "有子级 **或** 加载失败值得重试"才渲染
  /// （`SubagentHeaderLineage.tsx:617-631` 的 `visible`）。我们以前只按
  /// `count > 0` 显示 ⇒ 目录失败时连入口都没有，面板里那个重试按钮
  /// （`subagent_tree.dart` 的 `_ErrorRow`）永远够不着。
  final bool failed;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final live = running > 0;
    // 失败时把原因并进同一句（tooltip 与 Semantics 共用一个字符串 ——
    // 两处各写一遍就会漂）。
    final message = failed ? '$label · 目录加载失败，点开重试' : label;
    return Tooltip(
      message: message,
      child: Semantics(
        label: message,
        button: true,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.layer2,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SizedBox(
                  height: 28,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (live)
                          const DshStateDot(DshStateDotState.ongoing)
                        else
                          DshIcon(
                            failed ? 'refresh' : icon,
                            size: 13,
                            color: c.labelSecondary,
                          ),
                        const SizedBox(width: 5),
                        Text(
                          '$count',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: c.labelSecondary,
                            fontFeatures: DshType.tabularFigures,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 对话顶栏右侧的清爽「面板 N」胶囊（撤去旧 `panelLeft` 图标，1:1 对齐 DSH 0.3 `ui-session-panel`）。
class DshPanelPillButton extends StatelessWidget {
  const DshPanelPillButton({
    super.key,
    required this.onPressed,
    this.count = 0,
    this.tooltip = '会话面板',
  });

  final VoidCallback onPressed;
  final int count;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: count > 0 ? '$tooltip（$count）' : tooltip,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(999),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
              child: Center(
                widthFactor: 1,
                child: Container(
                  height: 28,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: count > 0 ? c.brandSoft : c.layer2,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: count > 0
                          ? c.accentBlue.withValues(alpha: 0.25)
                          : c.borderL2,
                      width: 0.6,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '面板',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: count > 0 ? c.brandInk : c.labelSecondary,
                        ),
                      ),
                      if (count > 0) ...[
                        const SizedBox(width: 3),
                        Text(
                          '$count',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: c.accentBlue,
                            fontFeatures: DshType.tabularFigures,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶栏标题的**硬上限**。
///
/// DSH 的 `.crumb { max-width: 220px }`
/// （`ui-conversation/src/client/skeleton/ConversationRoot.module.css:125-139`）
/// 是**桌面**尺度：那边 header 的计数 chip 与标题同行、宽屏放得下。
/// 手机上同一行还要塞两枚计数 chip（`☰`+`●`+`⊕` 已占 126dp），
/// 所以按同一形态**收窄一档**到 140 —— 标题仍可省略，但给 chip 让出位置。
/// 411.4dp 屏上的账：126（按钮）+ 140（标题）+ 100（两枚 chip）≈ 366，留 45dp 余量。
const double kDshTitleMaxWidth = 140;

/// 聊天页顶栏。
///
/// ```
/// ┌──────────────────────────────────────────────────┐
/// │ ☰  标题(≤140,13.5px,省略)   👥3 ☑2   ●  ▤  ⊕  │  height: 56px + safe-top
/// │    电脑名 · 已连接                                │  轻副标(点它切电脑)
/// └──────────────────────────────────────────────────┘
/// ```
///
/// - `☰` 左侧是 `☰`（照 DSH Web 的 sidebar toggle：`ui-sidebar/src/client/SidebarRoot.tsx:178-197`
/// 的 `IconPanelLeftOutlineRegular`）—— **图标就该在顶栏左侧**，这是用户 2026-10-16 纠正的：
/// 我曾把它移到屏幕左缘当"把手"，那是自创的形态。
/// - `▤` 是**显式工作区检查按钮**（`panelLeft` 镜像）：右抽屉原来只有一个右缘手势，
///   可发现性弱（方案 Problem 1）。
/// - 聊天页**不常驻「对话 / 轨迹」分段条**（Phase 2）：首屏那一行 46dp 换给对话流，
///   轨迹从工作区检查器进。
///
/// **计数 chip 与标题同一行**（2026-10-17）：DSH 就是把子智能体 / 后台任务放在 header 的
/// actions band 里；手机原来让它们**另起一行**，因为按全文本 chip 算，360~390px 上确实放不下。
/// 换成图标 + 计数后每枚约 50dp，同一条宽度够用了 —— 于是那一行撤销，省下约 34dp 的对话高度。
///
/// Note: 副标与显式检查按钮的取舍（为什么不把状态点并进副标、为什么 6 个槽位）见
/// `.agents/notes/implemented/2026-12-13-mobile-ui-phase2-topbar-and-stats-line.md`。
///
/// 左抽屉同时支持**从屏幕左缘跟手拖出**（`Scaffold.drawerEdgeDragWidth`，Flutter 自带的
/// 跟手拖动）；右抽屉（`SidePane`）走 `Scaffold.endDrawer`，从右缘跟手拖出，
/// 右缘那条**棒棒**是它的标识（抽屉开着时消失）。与系统返回手势的冲突用
/// `platform/gesture_exclusion.dart` 解决（只排除上半屏 192dp）。
class ChatAppBar extends StatelessWidget implements PreferredSizeWidget {
  const ChatAppBar({
    super.key,
    required this.title,
    required this.onOpenDrawer,
    required this.onNewSession,
    required this.connectionState,
    required this.connectionTooltip,
    required this.onConnectionTap,
    this.subagentCount = 0,
    this.subagentRunning = 0,
    this.subagentCatalogFailed = false,
    this.jobCount = 0,
    this.jobRunning = 0,
    this.onTapSubagents,
    this.onTapJobs,
    this.onBack,
    this.backTooltip = '返回父会话',
    this.onTitleTap,
    this.subtitle,
    this.onSubtitleTap,
    this.onOpenSide,
    this.panelCount = 0,
  });

  final String title;

  /// 标题下面那行轻副标：`电脑名 · 连接状态`。
  ///
  /// **它是切电脑的 1 步入口**（设计基线 §3.1 / §7.2）：点它直接弹切电脑 Sheet，
  /// 不必再走「状态点 → 连接面板 → 切换电脑」三级。`null` / 空串 = 不画这一行
  /// （子会话的标题是切换器，没有副标）。
  ///
  /// 文案的两段各有真值源，这里**不新造状态**：
  /// - 名字是电脑自报的 `AppModel.hostName`（读不到就只说状态，不编一个名字）；
  /// - 状态词是 `model/chat_item.dart` 的 [connectionLabel]（全仓同一套说法）。
  final String? subtitle;

  /// 点副标：切电脑 Sheet（`null` = 副标不可点，只作说明）。
  final VoidCallback? onSubtitleTap;

  /// 右侧**显式工作区检查按钮**（`null` = 不画）。
  ///
  /// 这一枚是"右抽屉只有右缘手势"那件事的收口：手势仍留着当快捷方式，但
  /// 可发现性不能只靠一条小棒棒。字形是 `panelLeft` 的镜像（DSH 的
  /// `ExpandButton.tsx:13-14` 原注释 "the glyph is the left sidebar's collapse
  /// icon mirrored"）—— 图标集里只有 `panelLeft` 一个面板图标，镜像它，
  /// **不新增字形**。
  final VoidCallback? onOpenSide;

  /// 顶栏「面板 N」胶囊显示的聚合计数（子智能体 + 后台任务 + 变更文件）。
  final int panelCount;

  /// `☰` —— 左抽屉（会话历史）。
  final VoidCallback onOpenDrawer;

  /// **子会话里左侧换成 `←`**：回父会话（`null` = 用 `☰`）。
  ///
  /// 这是手机的主流形态（"进入下一层"= 导航栏左侧返回），也省掉了一条
  /// 40dp 的额外头部条。抽屉仍能从左缘跟手拖出，所以不丢入口。
  final VoidCallback? onBack;
  final String backTooltip;

  /// **子会话里标题可点**：开「切换子智能体」面板（`null` = 标题不可点）。
  ///
  /// 标题右边带一枚 `chevronDown` —— 有箭头才是"能下拉"，不靠猜。
  ///
  /// **回调带锚点矩形**：那个面板是**锚定下拉**，要长在标题下面，
  /// 不是从屏幕底部升上来的 sheet（用户 2026-10-21 原话「点击在上面，
  /// 下面弹出你不觉得不跟手吗」）。锚点在这里量：只有它知道自己在哪。
  final void Function(Rect anchor)? onTitleTap;

  /// `＋` —— 新建会话。
  final VoidCallback onNewSession;

  /// 连接状态点的语义（由调用方按 `ConnectionStateView` 映射）。
  final DshStateDotState connectionState;

  /// 状态点的 tooltip：文案来自 `model/chat_item.dart` 的 `connectionLabel` ——
  /// **同一个状态只有一套说法**（抽屉连接行、设置页、这里共用）。
  final String connectionTooltip;

  /// 点连接状态点：弹连接操作浮层。
  ///
  /// **回调带锚点矩形**，与 [onTitleTap] 同一条规则（2026-10-21 用户原话
  /// 「这个 APP 还有多少这个种不跟手的操作习惯」）：顶栏的触发点用锚定浮层，
  /// 只有输入栏那一侧才用底部 sheet。
  final void Function(Rect anchor)? onConnectionTap;

  /// 子智能体总数 / 在跑数；`0` 且没失败 = 不显示这枚 chip。
  final int subagentCount;
  final int subagentRunning;

  /// 子智能体目录**读失败**：`0` 也要显示 chip（那是唯一能进面板重试的入口）。
  /// 判据照 DSH 的 `visible`（`SubagentHeaderLineage.tsx:617-631`）。
  final bool subagentCatalogFailed;

  /// 后台任务总数 / 在跑数；`0` = 不显示这枚 chip。
  final int jobCount;
  final int jobRunning;

  /// 点 chip 开右抽屉对应面板。**为 `null` 时那枚 chip 不可点**（只读计数）。
  final VoidCallback? onTapSubagents;
  final VoidCallback? onTapJobs;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return DshGlass.lightweight(
      highlight: false,
      child: Container(
        // 顶栏仍保持 DSH 的底部发丝线；固定外壳背景用专属玻璃 token，
        // 模糊和高光由外层 DshGlass.lightweight 提供（见 Phase 1 决策）。
        padding: EdgeInsets.only(top: MediaQuery.of(context).padding.top),
        height: 56 + MediaQuery.of(context).padding.top,
        // **底色与边线都在 `decoration` 里**：`Container` 不允许同时给
        // `color` 与 `decoration`（`container.dart:277` 的断言）。
        // 0.5px 发丝线是 DSH 的 `border-bottom`（`ConversationRoot.module.css:22`）。
        decoration: BoxDecoration(
          color: c.glassSurface,
          border: Border(bottom: BorderSide(color: c.borderL3, width: 0.5)),
        ),
        child: Row(
          children: [
            const SizedBox(width: 4),
            if (onBack != null)
              DshAppBarButton(
                icon: 'chevronLeft',
                tooltip: backTooltip,
                onPressed: onBack,
              )
            else
              DshAppBarButton(
                // **有意偏离 DSH**：桌面顶栏那枚是 `panelLeft`（折叠侧栏），
                // 手机这里开的是**会话列表抽屉**；16px 的面板图标在 24dp 下就是
                // 一个空方框（2026-11-07 真机："左上角图标有点丑"）。
                // 设计基线画的是 `☰`，图标集里没有它 ⇒ 自画（`dsh_menu_glyph.dart`）。
                glyph: DshMenuGlyph(size: 20, color: c.labelSecondary),
                tooltip: '打开会话抽屉',
                onPressed: onOpenDrawer,
              ),
            const SizedBox(width: 2),
            // `Expanded` 把右簇钉在右边（否则右簇跟着标题长度漂）。
            //
            // 普通标题再加一档 `kDshTitleMaxWidth` 的**上限**（否则长标题吃光整行）；
            // **子会话的切换器不加这个上限**：`Expanded` 给它的就是"右簇摆完剩下的
            // 真实宽度"，比写死的 140 准。
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: onTitleTap == null
                    ? ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: kDshTitleMaxWidth,
                        ),
                        child: _titleBlock(context),
                      )
                    : _switcher(context),
              ),
            ),
            const SizedBox(width: 2),
            // **计数 chip**：有才显示（0 且没失败时整枚不占位，不是显示"0 个子智能体"）。
            // 文案（全文本那句）走 `subagentChipLabel` / `jobChipLabel`，
            // 与 Web 逐字一致，只是退进了 aria/tooltip。
            if (subagentCount > 0 || subagentCatalogFailed) ...[
              DshCountChip(
                count: subagentCount,
                running: subagentRunning,
                icon: 'users',
                failed: subagentCatalogFailed,
                label: subagentChipAria(
                  total: subagentCount,
                  running: subagentRunning,
                ),
                onTap: onTapSubagents ?? () {},
              ),
              const SizedBox(width: 2),
            ],
            if (jobCount > 0) ...[
              DshCountChip(
                count: jobRunning > 0 ? jobRunning : jobCount,
                running: jobRunning,
                icon: 'checklist',
                label: jobChipLabel(live: jobRunning, total: jobCount),
                onTap: onTapJobs ?? () {},
              ),
              const SizedBox(width: 2),
            ],
            DshConnectionDotButton(
              state: connectionState,
              tooltip: connectionTooltip,
              onAnchorPressed: onConnectionTap,
            ),
            // 清爽「面板 N」胶囊（撤去旧 `panelLeft` 镜像图标）。
            if (onOpenSide != null)
              DshPanelPillButton(count: panelCount, onPressed: onOpenSide!),
            DshAppBarButton(
              icon: 'newChat',
              tooltip: '新建会话',
              onPressed: onNewSession,
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }

  /// 普通标题（当前会话名）。
  Widget _title(BuildContext context) {
    final c = context.dshColors;
    return Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      // **13.5px / w500**：形态照 DSH Web 的 `.crumb`
      // （`ConversationRoot.module.css:125-139` 的
      // `font-size: 14px; line-height: 20px`，当前那条是 w500），
      // 手机上收窄一档 —— 同一行还要放两枚计数 chip。
      style: TextStyle(
        fontSize: context.dshType.secondary,
        fontWeight: FontWeight.w500,
        color: c.labelPrimary,
        fontFeatures: DshType.tabularFigures,
      ),
    );
  }

  /// 标题 + 它下面那行「电脑名 · 连接状态」轻副标。
  ///
  /// ## 为什么副标比"独立电脑卡"或"再加一枚状态点"好
  ///
  /// 390×844 的手机上，独立电脑卡会把对话流压得更狠（方案 Alternatives 2）；
  /// 再加一枚状态点则等于**同一个事实在一行里出现两次** —— 隔壁已经有
  /// [DshConnectionDotButton]（它的 2 步到「重新配对」硬判据不能丢）。
  /// 所以副标只有文字：名字 + 状态词，点它一步到切电脑 Sheet。
  ///
  /// ## 命中区
  ///
  /// 标题 + 副标整块是一个 ≥44dp 高的可点区（副标本身只有 12px 文字，
  /// 按文字高度算会小到点不中）。
  Widget _titleBlock(BuildContext context) {
    final c = context.dshColors;
    final sub = subtitle;
    final tap = onSubtitleTap;
    final showSub = sub != null && sub.isNotEmpty;
    final column = Column(
      // 量"chip 与标题同一行"的锚点（`topbar_chips_test.dart`）：标题块是两行时，
      // 拿标题那一行 `Text` 的中心去比会差半行 —— 判据要的是**整块**的中心。
      key: const ValueKey<String>('appbar-title-block'),
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(context),
        if (showSub)
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            // 副标是**元数据**（12px），字号角色只在 `dsh_type.dart` 一处。
            style: TextStyle(
              fontSize: context.dshType.caption,
              color: c.labelCaption,
              fontFeatures: DshType.tabularFigures,
            ),
          ),
      ],
    );
    if (!showSub || tap == null) return column;
    return Tooltip(
      message: '切换电脑',
      child: Semantics(
        // 手写的 `InkWell` 只装点击动作、不装角色（见 `tappable_semantics_test`）。
        button: true,
        child: InkWell(
          onTap: tap,
          borderRadius: BorderRadius.circular(DshRadius.sm),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: column,
          ),
        ),
      ),
    );
  }

  /// 子会话的标题 = **可切换的子智能体名**（点开「切换子智能体」sheet）。
  ///
  /// 与 Web 的 `switcher`（`SubagentHeaderLineage.tsx:802-821`）同一条：
  /// 那里标题本身就是一个切换器，显示的**只有当前子级名**
  /// （`switcherDisplayTitle`，`:490-495` —— 父级名不出现在标题里，
  /// 父级在哪由切换面板的 root 表达）。
  Widget _switcher(BuildContext context) {
    final c = context.dshColors;
    final tap = onTitleTap;
    return Tooltip(
      message: '切换子智能体',
      // `Builder` 让下面这块拿到**自己的** `RenderBox`：锚点必须是被点的
      // 那一枚（标题 + 箭头），不是整条顶栏。
      child: Builder(
        builder: (inner) => InkWell(
          onTap: tap == null ? null : () => tap(dshAnchorOf(inner)),
          borderRadius: BorderRadius.circular(DshRadius.sm),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: _title(context)),
                const SizedBox(width: 4),
                DshIcon('chevronDown', size: 12, color: c.labelCaption),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶部分段控件（`.seg`，对话 / 轨迹）。
///
/// 数值取自原型：`padding:3` / `border-radius:999`，
/// 滑块（`.seg-ind`）随选中项平移 —— **这是动画，不是两个静态高亮**。
class DshSegmented extends StatelessWidget {
  const DshSegmented({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
  });

  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.layer1,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i += 1)
            Expanded(
              child: GestureDetector(
                onTap: () => onChanged(i),
                behavior: HitTestBehavior.opaque,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    // 选中项有底色滑块（未选中透明）—— 这就是 `seg-ind`。
                    color: i == index ? c.layer3 : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    labels[i],
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: i == index
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: i == index ? c.labelPrimary : c.labelSecondary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
