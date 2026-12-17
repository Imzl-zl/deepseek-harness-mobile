/// 输入卡下方那一行统计（DSH 的 composer dock）。
///
/// ```
/// ┌──────────────────────────────┐
/// │  ……输入卡片……                │
/// │   56 tok/s · 缓存命中 89% · 上下文 69%   │  ← 一行居中纯文字(无底色/无边框/不横滑)
/// └──────────────────────────────┘
/// ```
///
/// ## 为什么从三枚横滑药丸改成一行纯文字
///
/// 三项合计 **632.6dp**，而 411.4dp 真机的可用宽度只有 **391.4dp**（`stats_bar_layout_test`
/// 记着这三个实测值）：横滚能"滑到"第三项，但**没滑之前看不见**，还跟左缘 64dp 的抽屉
/// 拖出区抢手势（方案 Problem 5）。改成一行纯文字后 360/390/411dp 一屏看全、零横滑。
///
/// ## 手机只留三项
///
/// 速度 / 缓存命中 / 上下文占比。**轮次步数与 token 总量只在平板上出现**
/// （设计基线 §3.3），所以它们不在这一行的手机档里 —— 不是"暂时没写"。
/// 「简洁」档（`PerformanceUsage.compact`）再少一项：只留速度与缓存命中，
/// 与 Web 的 `usePerformanceUsage === 'compact'` 同一条（`StatsPills.tsx:242,291-293`）。
///
/// ## 点整行开一张三合一详情
///
/// 会话统计（用时 / TTFT / 速率 / 轮步）、Token 四桶与缓存命中、上下文三段条 ——
/// 内容全部来自 `session.projections` 的既有投影，**没有第二份统计口径**。
/// 「简洁」档不弹（Web 的浮层本来只在详细档有）。
///
/// ## 没有数据就整行收起
///
/// 全零 / 无投影时**不摆假 0**（2026-10-19 用户原话："输入框下面的没有数据的时候
/// 应该都不显示，怎么还有一个用量在显示 0？"）：`statsLineText` 给 `null`，
/// 于是这一行什么都不画、也不占高度。
///
/// Note: 旧形态（三枚横滚药丸）的取舍见
/// `.agents/notes/archived/2026-10-17-topbar-single-row-and-stats-scroll.md`；
/// 本形态的取舍见 `.agents/notes/implemented/2026-12-13-mobile-ui-phase2-topbar-and-stats-line.md`。
library;

import 'package:flutter/material.dart';

import '../model/preferences.dart';
import '../model/session_stats.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_theme.dart';
import '../theme/dsh_type.dart';
import 'dsh_sheet.dart';
import 'dsh_state_dot.dart';

/// 这一行该显示的那句话；没有可显示的数据时是 `null`（整行收起）。
///
/// **纯函数**：文案规则在这里一处表达，[DshStatsLine] 只负责摆位置。
/// 每一段都只在有真值时才拼：
/// - 速度：`sessionStats.tokensPerSecond`（解码还没开始时是 null）；
/// - 缓存命中：`tokenUsage.cacheHitText`（没有计费输入时是 null，**绝不显示 `缓存 0%`**）；
/// - 上下文：`contextPressure.occupancy`（没开始用就是 null，绝不显示 `0%`）。
String? statsLineText({
  required SessionStats? stats,
  required TokenUsage? usage,
  required ContextOccupancy? occupancy,
  required PerformanceUsage mode,
}) {
  final parts = <String>[];
  final tps = stats?.tokensPerSecond;
  if (tps != null) parts.add('${formatTokensPerSecond(tps)} tok/s');
  final hit = usage?.cacheHitText;
  if (hit != null) parts.add('缓存命中 $hit%');
  // 「简洁」档只留前两项（Web compact 的同一个门）。
  if (mode == PerformanceUsage.detailed && occupancy != null) {
    parts.add('上下文 ${occupancy.percent}%');
  }
  return parts.isEmpty ? null : parts.join(' · ');
}

/// 输入卡下方那一行统计。
///
/// 三项数据都是**可空**的投影值（`session.projections` 一次读回来，
/// 值类型在 `model/session_stats.dart`）。谁没有就不显示谁，不补零、不猜。
class DshStatsLine extends StatelessWidget {
  const DshStatsLine({
    super.key,
    this.stats,
    this.usage,
    this.occupancy,
    this.breakdown,
    this.mode = PerformanceUsage.detailed,
    this.hostLabel,
    this.hostDotState,
    this.onTapHost,
  });

  final SessionStats? stats;
  final TokenUsage? usage;
  final ContextOccupancy? occupancy;

  /// 上下文三段（详情 sheet 里的分段条）；`null` = 只画总占用。
  final ContextBreakdown? breakdown;

  final PerformanceUsage mode;

  /// 左侧当前主机名（如 `MB7PLUS`），`null` 时整行居中仅展示遥测。
  final String? hostLabel;
  final DshStateDotState? hostDotState;
  final VoidCallback? onTapHost;

  /// 这一行的高度（含上边距）。
  ///
  /// 旧药丸是 36（6 + 30 的 `min-height`），这里必须 **≤ 它** ——
  /// `chat_page.dart` 的 `_BottomBudget` 按 36 预留（`kStatsBarHeight`），
  /// 键盘态的高度预算就是从那个数里分的。
  static const double height = 34;

  @override
  Widget build(BuildContext context) {
    final text = statsLineText(
      stats: stats,
      usage: usage,
      occupancy: occupancy,
      mode: mode,
    );
    if (text == null) return const SizedBox.shrink();
    final c = context.dshColors;
    final showHost = hostLabel != null && hostLabel!.isNotEmpty;
    final line = Text(
      text,
      maxLines: 1,
      textAlign: showHost ? TextAlign.right : TextAlign.center,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: context.dshType.caption,
        color: c.labelCaption,
        fontFeatures: DshType.tabularFigures,
      ),
    );
    final Widget telemetry = mode == PerformanceUsage.compact
        ? Align(
            alignment: showHost ? Alignment.centerRight : Alignment.center,
            heightFactor: 1,
            child: line,
          )
        : Semantics(
            button: true,
            label: '统计与用量：$text',
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(DshRadius.sm),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => showStatsDetailSheet(
                  context,
                  stats: stats,
                  usage: usage,
                  occupancy: occupancy,
                  breakdown: breakdown,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: height - 2),
                  child: Align(
                    alignment: showHost
                        ? Alignment.centerRight
                        : Alignment.center,
                    heightFactor: 1,
                    child: line,
                  ),
                ),
              ),
            ),
          );

    if (!showHost) {
      return Padding(
        padding: EdgeInsets.only(top: mode == PerformanceUsage.compact ? 6 : 2),
        child: telemetry,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Semantics(
            button: onTapHost != null,
            label: '当前主机：${hostLabel!}',
            child: InkWell(
              onTap: onTapHost,
              borderRadius: BorderRadius.circular(999),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: height - 2),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DshStateDot(hostDotState ?? DshStateDotState.done),
                      const SizedBox(width: 5),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 96),
                        child: Text(
                          hostLabel!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: context.dshType.caption,
                            fontWeight: FontWeight.w600,
                            color: c.labelSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: telemetry),
        ],
      ),
    );
  }
}

/// 点整行弹出的**三合一**详情：会话统计 / Token 用量 / 上下文。
///
/// 三段内容全部沿用迁移前那三张 sheet 的行与门（`StatsPills.tsx:249-277,311-330`）：
/// 哪一项没有数据就不摆那一行，空的那一段说"还没有…"而不是摆一串 0。
Future<void> showStatsDetailSheet(
  BuildContext context, {
  SessionStats? stats,
  TokenUsage? usage,
  ContextOccupancy? occupancy,
  ContextBreakdown? breakdown,
}) {
  final c = context.dshColors;
  final tps = stats?.tokensPerSecond;
  final ttft = stats?.averageTtftMs;
  final hit = usage?.cacheHitText;
  final statsRows = <Widget>[
    if (stats != null && stats.llmMs > 0)
      DshKeyValue(label: '模型用时', value: formatCompactDuration(stats.llmMs)),
    if (stats != null && stats.toolMs > 0)
      DshKeyValue(label: '工具用时', value: formatCompactDuration(stats.toolMs)),
    if (ttft != null)
      DshKeyValue(
        label: '首 token (TTFT)',
        value: '${ttft.round()}',
        unit: 'ms',
      ),
    if (tps != null)
      DshKeyValue(
        label: '输出速度',
        value: formatTokensPerSecond(tps),
        unit: 'tok/s',
      ),
    if (stats != null && stats.turns > 0)
      DshKeyValue(label: '轮次 / 步数', value: '${stats.turns} / ${stats.steps}'),
  ];
  final usageRows = <Widget>[
    if (hit != null) DshKeyValue(label: '缓存命中', value: '$hit%'),
    DshKeyValue(
      label: '未缓存输入',
      value: formatExactTokens(usage?.uncachedInputTokens ?? 0),
    ),
    DshKeyValue(
      label: '缓存读取',
      value: formatExactTokens(usage?.cacheReadTokens ?? 0),
    ),
    if ((usage?.cacheWriteTokens ?? 0) != 0)
      DshKeyValue(
        label: '缓存写入',
        value: formatExactTokens(usage!.cacheWriteTokens),
      ),
    DshKeyValue(
      label: '输出',
      value: formatExactTokens(usage?.outputTokens ?? 0),
    ),
    Divider(height: 20, color: c.layer2),
    DshKeyValue(label: '合计', value: formatExactTokens(usage?.grandTotal ?? 0)),
  ];
  // 有分段就画三段条；没有就只画一个 total 段（Web 的 ContextMeter 同样如此）。
  final meter = occupancy == null
      ? null
      : breakdown == null
      ? DshContextMeter(
          systemTokens: 0,
          toolTokens: 0,
          messageTokens: occupancy.usedTokens,
          limitTokens: occupancy.contextWindow,
        )
      : DshContextMeter(
          systemTokens: breakdown.systemTokens,
          toolTokens: breakdown.toolsTokens,
          messageTokens: breakdown.messageTokens,
          limitTokens: occupancy.contextWindow,
        );
  return showDshSheet<void>(
    context: context,
    title: '统计与用量',
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _SectionTitle(text: '会话统计'),
        if (statsRows.isEmpty)
          const _EmptyNote(what: '这个会话还没有计时数据')
        else
          ...statsRows,
        Divider(height: 24, color: c.layer2),
        const _SectionTitle(text: 'Token 用量'),
        if (usage == null)
          const _EmptyNote(what: '这个会话还没有 token 用量')
        else
          ...usageRows,
        Divider(height: 24, color: c.layer2),
        const _SectionTitle(text: '上下文'),
        if (meter == null)
          const _EmptyNote(what: '电脑侧还没有报告上下文用量（需要至少一次请求）')
        else ...[
          if (breakdown == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                '电脑侧没有给出三段分段，这里只显示总占用。',
                style: TextStyle(fontSize: 12, color: c.labelTertiary),
              ),
            ),
          meter,
        ],
      ],
    ),
  );
}

/// sheet 里的一段标题（三段之间靠它分段，不靠猜）。
class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: context.dshType.caption,
          fontWeight: FontWeight.w600,
          color: c.labelTertiary,
        ),
      ),
    );
  }
}

/// 某一段没有数据时的说明。
///
/// **不摆零值行**：`0 秒` / `0%` 会被读成"有数据、恰好是零"，而真相是
/// "电脑侧还没报告"。空态把这两件事分开说。
class _EmptyNote extends StatelessWidget {
  const _EmptyNote({required this.what});

  final String what;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Text(
        what,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 13, color: c.labelTertiary),
      ),
    );
  }
}
