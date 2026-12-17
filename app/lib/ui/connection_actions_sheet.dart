/// 连接操作 sheet —— 顶栏状态点 / 空态 / 抽屉连接行三处共用的一份内容。
///
/// ## 形状（2026-11-13 收窄）
///
/// 一级只放「当前 + 四个动作」：
///
/// ```
/// 当前连接块（走哪条 + 回落原因）
/// 切换电脑 / 切回上一台      ← 多台时才有
/// 换个连接方式
/// 重新连接（放弃自动重连后标题变「重试连接」）
/// 添加电脑
/// 重新配对（换一台电脑）
/// 断开连接
/// ```
///
/// 删掉的三条与理由：
///
/// - **「打开侧面板」**：右侧内容抽屉本来就能从右缘跟手拖出
///   （`chat_page.dart` 的 `endDrawer`），连接面板不该是它的第二个入口；
/// - **「手动填写电脑地址」**：挪进「换个连接方式」那张列表的末尾
///   （`+ 添加地址`）—— 那里才是"选哪条地址"的上下文；
/// - **「重试连接」单独一行**：与「重新连接」同义，现在只剩一行、按状态换标题。
///
/// 小字（副标题）只保留**不可从标题推断的后果**：会清凭据 / 保留这台 / 配对保留。
/// 其余说明一律删。取舍见 `.agents/notes/proposed/2026-11-13-connection-ux-redesign.md`。
///
/// ## 两个形态，同一份内容
///
/// [anchor] 为 `null` ⇒ 底部 sheet（空态出路、抽屉连接行 —— 触发点就在下半屏）；
/// 给了锚点 ⇒ 锚定浮层（顶栏状态点）。用户 2026-10-21 原话：
/// 「这个 APP 还有多少这个种不跟手的操作习惯」—— 顶栏点、底部弹是同一类问题。
/// 内容只画一份：形态不同不该让「重新配对」的入口分成两份。
///
/// Note: Crisp Ocean Craft v3 的玻璃壳 / 分组动作卡重构见
/// `.agents/notes/implemented/2026-12-17-connection-sheet-v3-refactor.md`。
library;

import 'package:flutter/material.dart';

import '../model/chat_item.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import '../theme/dsh_theme.dart';
import 'dsh_glass.dart';
import 'dsh_popover.dart';
import 'input_focus.dart';

/// 连接 sheet 里"换电脑"那几行需要的缝（装配层注入，页面只转发）。
///
/// 收成一条记录而不是四个参数：**它们总是一起出现**（有台数才有入口，
/// 有入口才谈得上"切回上一台"），拆开传只会多三处可能漏。
typedef HostSwitchSeam = ({
  /// 除了当前这台还有几台（0 = 不给「切换电脑」这一行）。
  int otherHostCount,
  VoidCallback? onSwitch,
  VoidCallback? onSwitchBack,
  String? switchBackLabel,
});

/// 弹出连接操作面板。取消（点遮罩 / 「取消」行）不触发任何动作。
///
/// [connection] 是顶部的「当前连接」块（一眼能看"走的哪条"，不用进设置）。
///
/// [anchor]：触发控件的矩形。给了就**长在那个点下面**（顶栏状态点），
/// 不给就是底部 sheet（空态 / 抽屉连接行）。
Future<void> showConnectionActionsSheet(
  BuildContext context, {
  required ConnectionSummary connection,
  required VoidCallback onRePair,
  VoidCallback? onDisconnect,

  /// **放弃自动重连**之后的那一条：给了它，「重新连接」这一行改标题为
  /// 「重试连接」并调它；两个回调不再各占一行。
  VoidCallback? onRetry,

  /// 重新拨一次（不改偏好）。
  VoidCallback? onReconnect,

  /// **同机扫码更新直连**：换 WiFi 后扫同一台电脑的新二维码，保留当前配对，
  /// 只更新局域网地址并重连（走同一条配对页 + `previousPairingId` 替换旧行）。
  ///
  /// Note: 为什么独立于「重新配对」、不清凭据 —— 见
  /// `.agents/notes/implemented/2026-12-17-same-host-rescan-direct.md`。
  VoidCallback? onScanDirect,

  /// **换一条并进"连接方式"页**（策略三档 + 地址列表）。
  ///
  /// 2026-11-13 之前这里是「换个连接方式」= 只弹地址列表；策略三档没有入口，
  /// 且"先试哪条"藏在设置页第二组。两者合成一页后，这里只剩一个去处。
  VoidCallback? onOpenMode,

  /// 当前策略的名字（`自动` / `只用直连` / `只用中转`），做成右侧的值。
  String? routePolicyLabel,

  /// **切换电脑**的入口与"切回上一台"（`HostSwitchSeam`）。
  ///
  /// 切换是**用户动作**（方案决策 6/9）：这里只给入口，不自动挑一台、
  /// 也不在"连不上"时偷偷换 —— 那会变成"手机自己换了个电脑"。
  HostSwitchSeam? hostSwitch,

  /// **添加电脑**：进配对页**但不清凭据**（`null` = 不画这一行）。
  ///
  /// 与下面那行「重新配对（换一台电脑）」是两条路：那一条先 `clear()` 当前槽
  /// 再进页面（同一台换身份 / 身份被拒后重来），这一条**只加不删** ——
  /// `PairingStore.save` 按 `pcSignPubHex` 分槽写，另一台原样留着。
  ///
  /// 只在**已配对**时给：没配对时"添加"与"连电脑"是同一件事，多一行只会让人
  /// 在两个同义入口之间多看一眼。
  ///
  /// Note: 为什么它必须是"只加不删"的那一条 —— 见
  /// `.agents/notes/implemented/2026-11-08-add-computer-without-clearing.md`
  VoidCallback? onAddHost,

  /// 触发点矩形。`null` = 底部 sheet。
  Rect? anchor,
}) {
  final c = context.dshColors;
  // 只在确实有"上一台"时才有这一行（`null` / 空串都不给）。
  final switchBackLabel = hostSwitch?.switchBackLabel;
  // 两个回调合成一行：放弃自动重连时标题换成「重试连接」。
  final reconnectAction = onRetry ?? onReconnect;

  // 内容只画一份（形态不同，动作与文案不许漂移）。
  // `inner` 必须是面板路由自己的 context：行里的 `Navigator.pop()`
  // 要 pop 掉这一层，而不是调用方的页面。
  Widget content(BuildContext inner) {
    final colors = inner.dshColors;
    final primaryRows = <Widget>[
      if (hostSwitch != null &&
          hostSwitch.otherHostCount > 0 &&
          hostSwitch.onSwitch != null)
        _ActionRow(
          icon: 'workspaceTree',
          iconColor: colors.accentBlue,
          iconBg: colors.brandSoft,
          title: '切换电脑',
          trailingBadge: '${hostSwitch.otherHostCount} 台',
          showChevron: true,
          onTap: () {
            Navigator.of(inner).pop();
            hostSwitch.onSwitch?.call();
          },
        ),
      if (hostSwitch?.onSwitchBack != null)
        _ActionRow(
          icon: 'chevronLeft',
          iconColor: colors.labelSecondary,
          iconBg: colors.layer3,
          title: '切回上一台',
          subtitle: switchBackLabel == null || switchBackLabel.isEmpty
              ? '回到刚才那台电脑'
              : '回到「$switchBackLabel」',
          onTap: () {
            Navigator.of(inner).pop();
            hostSwitch?.onSwitchBack?.call();
          },
        ),
      if (onOpenMode != null)
        _ActionRow(
          icon: 'chevronsUpDown',
          iconColor: colors.accentBlue,
          iconBg: colors.brandSoft,
          title: '连接方式',
          trailingBadge: routePolicyLabel,
          showChevron: true,
          onTap: () {
            Navigator.of(inner).pop();
            // 回调必须由页面的 context 实现：这个面板的 context 此刻已随路由失效。
            onOpenMode();
          },
        ),
      if (reconnectAction != null)
        _ActionRow(
          icon: 'refresh',
          iconColor: colors.accentBlue,
          iconBg: colors.brandSoft,
          title: onRetry != null ? '重试连接' : '重新连接',
          onTap: () {
            Navigator.of(inner).pop();
            reconnectAction();
          },
        ),
      if (onScanDirect != null)
        _ActionRow(
          icon: 'globe',
          iconColor: colors.accentBlue,
          iconBg: colors.brandSoft,
          title: '扫码更新直连',
          subtitle: '换 WiFi 后扫同一台电脑的新码，保留当前配对',
          onTap: () {
            Navigator.of(inner).pop();
            onScanDirect();
          },
        ),
    ];

    final manageRows = <Widget>[
      // **「添加电脑」紧挨在「重新配对」上面**：两行的后果相反（一个保留、
      // 一个清掉），分开摆等于让用户靠回忆区分。
      if (onAddHost != null)
        _ActionRow(
          icon: 'projectAdd',
          iconColor: colors.labelPrimary,
          iconBg: colors.layer3,
          title: '添加电脑',
          subtitle: '保留这台',
          onTap: () {
            Navigator.of(inner).pop();
            onAddHost();
          },
        ),
      _ActionRow(
        icon: 'refresh',
        iconColor: colors.stateWarn,
        iconBg: colors.stateWarnSoft,
        title: '重新配对（换一台电脑）',
        subtitle: '会清掉本机凭据，需要重新扫码',
        onTap: () {
          Navigator.of(inner).pop();
          onRePair();
        },
      ),
      if (onDisconnect != null)
        _ActionRow(
          // **只断链，不动凭据**：清凭据是「重新配对」的事。
          icon: 'link',
          iconColor: colors.error,
          iconBg: colors.stateErrorSoft,
          title: '断开连接',
          titleColor: colors.error,
          subtitle: '配对保留',
          onTap: () {
            Navigator.of(inner).pop();
            onDisconnect();
          },
        ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ConnectionStatusBanner(connection: connection),
          if (primaryRows.isNotEmpty) ...[
            const SizedBox(height: 10),
            _ActionGroupCard(children: primaryRows),
          ],
          const SizedBox(height: 10),
          _ActionGroupCard(children: manageRows),
          const SizedBox(height: 10),
          _CancelButton(onTap: () => Navigator.of(inner).pop()),
        ],
      ),
    );
  }

  if (anchor != null) {
    // **动作菜单给 0.8**（默认 0.55 会把「重新配对」挤到滚动区外，
    // 而它正是这个面板存在的理由之一）。
    return showDshPopover<void>(
      context: context,
      anchor: anchor,
      maxHeightFactor: 0.8,
      body: Builder(builder: content),
    );
  }
  return dismissInputFocusAround(
    () => showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(DshRadius.panel),
        ),
      ),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.82,
      ),
      builder: (inner) => DshGlass.lightweight(
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(DshRadius.panel),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: c.glassSurface,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(DshRadius.panel),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(top: 8, bottom: 2),
                    decoration: BoxDecoration(
                      color: c.layer3,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Flexible(
                  // **可滚动**：小屏上不触发 RenderFlex overflow；正常屏按内容贴底。
                  child: SingleChildScrollView(child: content(inner)),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// 顶部当前连接状态卡（只呈示、不可点，避免误触）。
class _ConnectionStatusBanner extends StatelessWidget {
  const _ConnectionStatusBanner({required this.connection});

  final ConnectionSummary connection;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final hasIssue =
        connection.note != null ||
        connection.line.contains('重连') ||
        connection.line.contains('断开') ||
        connection.line.contains('失败');
    final accent = hasIssue ? c.stateWarn : c.stateSuccess;
    final badgeBg = hasIssue ? c.stateWarnSoft : c.stateSuccessSoft;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      decoration: BoxDecoration(
        color: c.layer2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.borderL2, width: 0.6),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: badgeBg,
              borderRadius: BorderRadius.circular(9),
            ),
            alignment: Alignment.center,
            child: DshIcon('link', size: 15, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  connection.line,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: c.labelPrimary,
                    height: 1.3,
                  ),
                ),
                if (connection.note case final note?) ...[
                  const SizedBox(height: 3),
                  Text(
                    note,
                    style: TextStyle(
                      fontSize: 12,
                      color: c.labelSecondary,
                      height: 1.38,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 分组卡片容器：统一圆角与发丝分割线。
class _ActionGroupCard extends StatelessWidget {
  const _ActionGroupCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.layer2.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.borderL1, width: 0.6),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < children.length; i += 1) ...[
              if (i > 0)
                Divider(
                  height: 0.6,
                  thickness: 0.6,
                  indent: 52,
                  color: c.borderL1,
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// 单条连接操作行：带圆角图标徽章、清晰层级与合并语义（朗读器视为按钮并连读副标题）。
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.titleColor,
    this.trailingBadge,
    this.showChevron = false,
  });

  final String icon;
  final Color iconColor;
  final Color iconBg;
  final String title;
  final String? subtitle;
  final Color? titleColor;
  final String? trailingBadge;
  final bool showChevron;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  alignment: Alignment.center,
                  child: DshIcon(icon, size: 15, color: iconColor),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: titleColor ?? c.labelPrimary,
                          height: 1.25,
                        ),
                      ),
                      if (subtitle case final sub?) ...[
                        const SizedBox(height: 2),
                        Text(
                          sub,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: c.labelCaption,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailingBadge case final badge?) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: c.layer3,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      badge,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: c.labelSecondary,
                      ),
                    ),
                  ),
                ],
                if (showChevron) ...[
                  const SizedBox(width: 4),
                  DshIcon('chevronRight', size: 14, color: c.labelCaption),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CancelButton extends StatelessWidget {
  const _CancelButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: Material(
          color: c.layer2,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 40),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: c.borderL1, width: 0.6),
              ),
              child: Text(
                '取消',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: c.labelSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
