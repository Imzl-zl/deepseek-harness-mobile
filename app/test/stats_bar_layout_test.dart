/// 输入卡下方那一行统计（`ui/stats_line.dart`）的**排版与交互**回归。
///
/// ## 为什么整份重写（Phase 2，2026-12-13）
///
/// 旧版测的是"三枚药丸排一行、放不下就横滑"（2026-10-17 的定案）。真机上三项合计
/// **632.6dp**、可用宽度只有 **391.4dp** —— 横滚能"滑到"第三项，但**没滑之前看不见**，
/// 还跟左缘 64dp 的抽屉拖出区抢手势（方案 Problem 5）。现在改成一行居中纯文字、
/// 手机只留三项（速度 / 缓存命中 / 上下文占比），所以判据整体换成：
///
/// 1. **一屏看全**：360 / 390 / 411dp 三种宽度下都不横滑、不裁切（`scrollWidth` 那条
///    在原型里由 `verify-proto` 量，这里量 widget 树里**没有**滚动容器）；
/// 2. **一行居中**：文字中心与可用区中心对齐（用户"换行了"那次反馈的反面）；
/// 3. **点整行**弹三合一详情（会话统计 / Token 用量 / 上下文三段），不再是三枚各自弹；
/// 4. **没数据整行收起**：不摆假 `0 tok` / `0%`（2026-10-19 用户原话）；
/// 5. **简洁档**只留速度 + 缓存命中，且没有可点开的浮层（与 Web compact 同一条）。
library;

import 'package:dsh_mobile/model/preferences.dart';
import 'package:dsh_mobile/model/session_stats.dart';
import 'package:dsh_mobile/theme/dsh_theme.dart';
import 'package:dsh_mobile/ui/dsh_sheet.dart';
import 'package:dsh_mobile/ui/stats_line.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 真机逻辑宽度：1080px ÷ (420dpi ÷ 160) = 411.43dp（`adb shell wm size` / `wm density`）。
const double kRealDeviceWidth = 1080 / (420 / 160);

/// 一份"什么都有"的投影（数值与 `widget_test.dart` 的统计组同一份真机口径）。
const SessionStats kStats = SessionStats(
  turns: 3,
  steps: 12,
  llmMs: 4200,
  toolMs: 800,
  ttftMs: 300,
  ttftSteps: 12,
  decodeMs: 10000,
  decodeTokens: 750,
);
const TokenUsage kUsage = TokenUsage(
  uncachedInputTokens: 1000,
  outputTokens: 200,
  cacheReadTokens: 40000,
  cacheWriteTokens: 500,
);
const ContextOccupancy kOccupancy = ContextOccupancy(
  percent: 34,
  usedTokens: 44000,
  contextWindow: 128000,
);
const ContextBreakdown kBreakdown = ContextBreakdown(
  systemTokens: 7200,
  toolsTokens: 10100,
  messageTokens: 2600,
);

/// 这三行文案**逐字**是本阶段的定稿（手机档：速度 / 缓存命中 / 上下文占比）。
String get kStatsLineText => '75 tok/s · 缓存命中 96% · 上下文 34%';

/// 按 `chat_page.dart` 的实际包裹方式渲染：外层 `Padding(horizontal: 8)`。
Future<void> _pumpLine(
  WidgetTester tester, {
  required double width,
  SessionStats? stats = kStats,
  TokenUsage? usage = kUsage,
  ContextOccupancy? occupancy = kOccupancy,
  ContextBreakdown? breakdown = kBreakdown,
  PerformanceUsage mode = PerformanceUsage.detailed,
}) async {
  final view = tester.view;
  view.physicalSize = Size(width, 900);
  view.devicePixelRatio = 1;
  addTearDown(() {
    view.resetPhysicalSize();
    view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: DshTheme.dark(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: DshStatsLine(
              stats: stats,
              usage: usage,
              occupancy: occupancy,
              breakdown: breakdown,
              mode: mode,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('文案（纯函数，与投影口径同一处）', () {
    test('手机档三项：速度 · 缓存命中 · 上下文占比', () {
      expect(
        statsLineText(
          stats: kStats,
          usage: kUsage,
          occupancy: kOccupancy,
          mode: PerformanceUsage.detailed,
        ),
        kStatsLineText,
      );
    });

    test('简洁档只留速度 + 缓存命中（没有上下文那一项）', () {
      expect(
        statsLineText(
          stats: kStats,
          usage: kUsage,
          occupancy: kOccupancy,
          mode: PerformanceUsage.compact,
        ),
        '75 tok/s · 缓存命中 96%',
      );
    });

    test('全零投影 = 没有数据（不给 `0 tok` / `0%`）', () {
      expect(
        statsLineText(
          stats: const SessionStats(turns: 0, steps: 0, llmMs: 0, toolMs: 0),
          usage: const TokenUsage(
            uncachedInputTokens: 0,
            outputTokens: 0,
            cacheReadTokens: 0,
            cacheWriteTokens: 0,
          ),
          // 没开始用时 `occupancy` 本身就是 null（见 `ContextPressure.occupancy`）。
          occupancy: null,
          mode: PerformanceUsage.detailed,
        ),
        isNull,
      );
    });

    test('缺哪项就不显示哪项（不补零）', () {
      expect(
        statsLineText(
          stats: kStats,
          usage: null,
          occupancy: null,
          mode: PerformanceUsage.detailed,
        ),
        '75 tok/s',
      );
      expect(
        statsLineText(
          stats: null,
          usage: kUsage,
          occupancy: null,
          mode: PerformanceUsage.detailed,
        ),
        '缓存命中 96%',
      );
    });
  });

  group('排版：一行居中、零横滑', () {
    for (final width in [kRealDeviceWidth, 390.0, 360.0]) {
      testWidgets('${width.round()}dp：三项一行看全，且**没有**滚动容器', (tester) async {
        await _pumpLine(tester, width: width);
        expect(find.text(kStatsLineText), findsOneWidget);
        // **零横滑**的判据是"树里没有横向滚动容器" + 文字完整落在屏内：
        // 旧形态正是靠 `SingleChildScrollView` 把第三项推到视口外的。
        expect(
          find.byType(SingleChildScrollView),
          findsNothing,
          reason: '真机那一行必须一屏看全（360/390/411dp）',
        );
        expect(find.byType(ListView), findsNothing, reason: '不许换成另一种滚动容器绕过去');
        final rect = tester.getRect(find.text(kStatsLineText));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(width), reason: '整行文字都在屏内（不是被裁掉）');
        expect(tester.takeException(), isNull, reason: '不许溢出');
      });
    }

    testWidgets('411dp：文字**居中**（不是从左缘起排）', (tester) async {
      await _pumpLine(tester, width: kRealDeviceWidth);
      final text = tester.getRect(find.text(kStatsLineText));
      // 外层 `Padding(horizontal: 8)` 之后的可用区中心。
      expect(text.center.dx, closeTo(kRealDeviceWidth / 2, 1));
    });

    testWidgets('高度 ≤ 36（`kStatsBarHeight` 的预算格）', (tester) async {
      // `chat_page.dart` 的 `_BottomBudget` 按 36 预留这一格；高出去就是键盘态溢出的前兆。
      await _pumpLine(tester, width: kRealDeviceWidth);
      final height = tester.getSize(find.byType(DshStatsLine)).height;
      expect(
        height,
        lessThanOrEqualTo(36),
        reason: '统计行高度（$height）必须 ≤ 底部预算给它的 36',
      );
    });
  });

  group('交互：点整行 → 三合一详情', () {
    testWidgets('点一下弹出三段：会话统计 / Token 用量 / 上下文', (tester) async {
      await _pumpLine(tester, width: kRealDeviceWidth);
      await tester.tap(find.text(kStatsLineText));
      await tester.pumpAndSettle();

      expect(find.text('统计与用量'), findsOneWidget, reason: '一张 sheet 装三段');
      expect(find.text('会话统计'), findsOneWidget);
      expect(find.text('Token 用量'), findsOneWidget);
      expect(find.text('上下文'), findsOneWidget);
      // 三段各自的读数都来自投影：TTFT / 速率 / 四桶 / 三段条。
      expect(find.text('首 token (TTFT)'), findsOneWidget);
      expect(find.text('输出速度'), findsOneWidget);
      expect(find.text('缓存读取'), findsOneWidget);
      expect(find.byType(DshContextMeter), findsOneWidget);
      // **一张** sheet，不是三张：标题只出现一次（旧形态点三次弹三张）。
      expect(find.text('统计与用量'), findsOneWidget);
    });

    testWidgets('简洁档：整行不可点（没有可点开的浮层）', (tester) async {
      await _pumpLine(
        tester,
        width: kRealDeviceWidth,
        mode: PerformanceUsage.compact,
      );
      final line = find.text('75 tok/s · 缓存命中 96%');
      expect(line, findsOneWidget);
      await tester.tap(line);
      await tester.pumpAndSettle();
      expect(find.text('统计与用量'), findsNothing, reason: '简洁档没有浮层');
    });

    testWidgets('没有数据：整行不占高度', (tester) async {
      await _pumpLine(
        tester,
        width: kRealDeviceWidth,
        stats: const SessionStats(turns: 0, steps: 0, llmMs: 0, toolMs: 0),
        usage: null,
        occupancy: null,
      );
      expect(
        tester.getSize(find.byType(DshStatsLine)),
        Size.zero,
        reason: '空行会白占一格底部预算',
      );
    });
  });
}
