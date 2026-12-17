/// 计数 chip 在**顶栏那一行**里的接线回归（原 `live_chips_row_test.dart` 的接替者）。
///
/// ## 为什么换了一份
///
/// 原来这份测的是"顶栏下方那一行 chip 的排版"（换不换行、占几行）。2026-10-17
/// 用户定案把子智能体 / 后台任务**放回顶栏**（DSH 本来就是这么放的），那一行撤销 ——
/// 被测对象不存在了，所以整份换成测**新的那个面**：chip 真的挂在顶栏里、
/// 与标题同一行、且标题与分段控件之间**不再夹着一行**。
///
/// 这比只测 `ChatAppBar` 更硬：它走真实 `ChatPage`，于是"计数有没有从
/// `AppModel` 接到顶栏"也在判据里（第一版就是漏了传，截图里那一行空着）。
///
/// ## 为什么 chip 是"图标 + 计数"而不是 DSH 的全文本
///
/// 411.4dp 的真机上顶栏留给「标题 + chip」的只有 **285.4dp**，而实测全文本
/// chip 单枚就要 **137.8dp**（`3 个子智能体`）/ **174.5dp**（`2 个后台任务运行中`）——
/// 两枚 320dp，标题将被压到没位置。所以留形态、把全文本退进 aria/tooltip。
library;

import 'package:dsh_mobile/core/connection.dart';
import 'package:dsh_mobile/core/job.dart';
import 'package:dsh_mobile/core/sync_client.dart';
import 'package:dsh_mobile/data/app_model.dart';
import 'package:dsh_mobile/theme/dsh_theme.dart';
import 'package:dsh_mobile/ui/chat_page.dart';
import 'package:dsh_mobile/ui/dsh_app_bar.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_test/flutter_test.dart';
import 'fake_sync_client.dart';

/// 只回界面需要的形状：会话行、子智能体投影、任务清单。
class _ChipsClient extends FakeSyncClient {
  _ChipsClient({
    required this.subagents,
    required this.liveJobs,
    this.finishedJobs = 4,
    this.hostName,
  });

  final int subagents;
  final int liveJobs;

  /// 已结束的任务条数（用来验证"报的是在跑数，不是总数"）。
  final int finishedJobs;

  /// 电脑自报的名字（`repo.info.hostName`）。`null` = 不报（老连接器 / 没连上）。
  final String? hostName;

  @override
  ConnectionState get state => ConnectionState.idle;

  @override
  Stream<ConnectionState> get connection => const Stream.empty();

  @override
  Future<void> start() async {}

  @override
  Future<void> reconnect() => start();

  @override
  Future<void> setAppState(AppState state) async {}

  @override
  Future<void> close() async {}

  @override
  Stream<JobFrame> get jobUpdates => const Stream<JobFrame>.empty();

  @override
  Future<void> unsubscribe(String sid) async {}

  @override
  Stream<SessionDelta> sessionUpdates(String sid) => const Stream.empty();

  @override
  Future<T> call<T>(
    String method,
    Map<String, Object?> params, {
    String? requestId,
  }) async {
    switch (method) {
      case 'session.list':
        return {
              'sessions': [
                {
                  'sid': 's1',
                  'itemCount': 3,
                  'updatedAt': 1,
                  // 恒发键（`connector/src/handlers.ts:740-744`）：假行必须是线上形状。
                  'running': false,
                  'blank': false,
                  'subagent': false,
                },
                // 子智能体"正在跑"来自**子会话自己**的 `running`
                // （`SubagentHeaderLineage.tsx:471-475`），不是 catalog 的 `mode`。
                for (var i = 0; i < subagents; i += 1)
                  {
                    'sid': 'sub-$i',
                    'updatedAt': 2,
                    'subagent': true,
                    'running': true,
                    'blank': false,
                  },
              ],
            }
            as T;
      case 'session.projections':
        return {
              'subagentCatalog': [
                for (var i = 0; i < subagents; i += 1)
                  {'id': 'sub-$i', 'createdAt': 1, 'mode': 'continuable'},
              ],
            }
            as T;
      case 'job.list':
        return {
              'jobs': [
                for (var i = 0; i < totalJobs; i += 1)
                  {
                    'id': 'j$i',
                    'kind': 'bash',
                    'label': 'flutter build apk --release $i',
                    'status': i < liveJobs ? 'running' : 'completed',
                    'startedAt': 1,
                    // 连接器无条件写它（`connector/src/dsh/jobs.ts:47-59`）：
                    // 假行必须照生产形状，缺了会被解码器整行丢掉。
                    'outputTotal': 0,
                  },
              ],
            }
            as T;
      case 'repo.info':
        // 只报界面展示要的那一格（`caps` 必填 —— 形状见 `wire/rpc/repo.dart`）。
        if (hostName == null) return null as T;
        return {
              'caps': <String, Object?>{},
              'hostName': hostName,
              'methods': <Object?>[],
              'commands': <Object?>[],
            }
            as T;
      default:
        return null as T;
    }
  }

  /// 任务总量：在跑的 + 已结束的。
  int get totalJobs => liveJobs + finishedJobs;
}

/// 起真实的 `ChatPage`，返回顶栏里两枚 chip 的矩形、标题块的纵向中心与副标。
Future<
  ({
    Rect? sub,
    Rect? job,
    String? subLabel,
    String? jobLabel,
    int? subCount,
    int? jobCount,
    double titleMid,
    Rect titleBlock,
    String? subtitle,
    double topBarBottom,
  })
>
_measure(
  WidgetTester tester, {
  required double width,
  required int subagents,
  required int liveJobs,
  int finishedJobs = 4,
  String? hostName,
  VoidCallback? onSwitchHost,
}) async {
  final view = tester.view;
  view.physicalSize = Size(width, 844);
  view.devicePixelRatio = 1;
  addTearDown(() {
    view.resetPhysicalSize();
    view.resetDevicePixelRatio();
  });

  final client = _ChipsClient(
    subagents: subagents,
    liveJobs: liveJobs,
    finishedJobs: finishedJobs,
    hostName: hostName,
  );
  final app = AppModel(client: client);
  await app.refreshSessionRows();
  await app.openSession('s1');
  await app.refreshJobs('s1');
  if (hostName != null) await app.refreshRepoInfo();

  await tester.pumpWidget(
    MaterialApp(
      theme: DshTheme.dark(),
      home: ChatPage(
        app: app,
        onOpenDrawer: () {},
        onNewSession: () {},
        onOpenSession: (_) {},
        // 副标的第一步去处：切电脑 Sheet（生产装配层注入 `_openHostPicker`）。
        // **默认就给这条缝**：已配对时它恒存在，副标因此恒可点（≥44dp）——
        // 不注入缝的形态在生产里不出现，别拿它当被测对象。
        hostSwitch: (
          otherHostCount: 1,
          onSwitch: onSwitchHost ?? () {},
          onSwitchBack: null,
          switchBackLabel: null,
        ),
        drawer: const Drawer(child: SizedBox()),
      ),
    ),
  );
  // **不能用 `pumpAndSettle`**：在跑的任务/chip 会画一枚永不结束的转圈点，
  // settle 会一直等下去（是超时，不是断言失败）。推进两帧就够量布局了。
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));

  // **按图标取 chip，不按 tooltip 文案取**：子智能体那枚的 aria 在"有在跑的"时
  // 会变成 `N 个子智能体，正在运行`，按文案找会随数据漂。
  DshCountChip? chipOf(String icon) {
    for (final chip in tester.widgetList<DshCountChip>(
      find.byType(DshCountChip),
    )) {
      if (chip.icon == icon) return chip;
    }
    return null;
  }

  Rect? rectOf(String icon) {
    final chip = chipOf(icon);
    return chip == null ? null : tester.getRect(find.byWidget(chip));
  }

  // 标题**块**（标题 + 副标）是"同一行"的锚点。标题 `Text` 自己现在只占
  // 块的上半截，拿它的中心去比 chip 会差半行。
  final titleBlock = find.byKey(const ValueKey<String>('appbar-title-block'));
  final sub = chipOf('users');
  final job = chipOf('checklist');

  final subRect = rectOf('users');
  final jobRect = rectOf('checklist');
  for (final hitTarget in [?subRect, ?jobRect]) {
    expect(hitTarget.width, greaterThanOrEqualTo(44), reason: '计数入口命中区');
    expect(hitTarget.height, greaterThanOrEqualTo(44), reason: '计数入口命中区');
  }
  // 副标：标题块里的第二个 `Text`（12px）。它必须存在、且整块可点。
  final blockRect = tester.getRect(titleBlock);
  String? subtitle;
  for (final text in tester.widgetList<Text>(
    find.descendant(of: titleBlock, matching: find.byType(Text)),
  )) {
    if (text.style?.fontSize == 12) subtitle = text.data;
  }
  expect(
    blockRect.height,
    greaterThanOrEqualTo(44),
    reason: '标题 + 副标整块是副标的命中区',
  );
  return (
    sub: subRect,
    job: jobRect,
    subLabel: sub?.label,
    jobLabel: job?.label,
    subCount: sub?.count,
    jobCount: job?.count,
    titleMid: blockRect.center.dy,
    titleBlock: blockRect,
    subtitle: subtitle,
    topBarBottom: tester.getRect(find.byType(ChatAppBar)).bottom,
  );
}

void main() {
  testWidgets('411dp（真机宽度）：两枚 chip 在顶栏里，与标题同行', (tester) async {
    final m = await _measure(
      tester,
      width: 1080 / (420 / 160),
      subagents: 3,
      liveJobs: 2,
    );
    expect(m.sub, isNotNull, reason: '子智能体 chip 必须在顶栏里');
    expect(m.job, isNotNull, reason: '后台任务 chip 必须在顶栏里');
    expect(
      m.sub!.center.dy,
      m.titleMid,
      reason: '与标题**同一行**（DSH 的 header actions band 就是这个形态）',
    );
    expect(m.job!.center.dy, m.titleMid);
    expect(tester.takeException(), isNull, reason: '411dp 下不许溢出');
  });

  testWidgets('计数口径照 DSH：子智能体报总数，后台任务报在跑数', (tester) async {
    final m = await _measure(tester, width: 411.43, subagents: 3, liveJobs: 2);
    expect(m.subCount, 3, reason: '子智能体那枚显示的是**总数**');
    expect(m.jobCount, 2, reason: '后台任务那枚显示的是**在跑数**（总共有 6 条）');
    // 全文本那句（DSH 的原文）在 aria/tooltip 里，不占顶栏宽度。
    // 子智能体的 aria 在**有在跑的**时报在跑数（替身给的目录行没有 `finishedAt`，
    // 按"还没结束"算 —— 与 DSH 的 `SubagentHeaderLineage.tsx:679-680` 同一条规则）；
    // 后台任务那边报的本来就是在跑数。
    expect(m.subLabel, '3 个子智能体，正在运行');
    expect(m.jobLabel, '2 个后台任务运行中');
  });

  testWidgets('聊天页**没有**常驻「对话 / 轨迹」分段条（Phase 2 正向断言）', (tester) async {
    final m = await _measure(tester, width: 360, subagents: 3, liveJobs: 2);
    // 2026-10-17 的定案是"分段条紧贴顶栏、中间不夹 chip 行"；Phase 2 把整条
    // 分段撤了（首屏那 46dp 换给对话流），判据因此改成**它根本不存在** ——
    // 而不是"不存在就不断言"（那等于删掉断言）。
    expect(
      find.byType(DshSegmented),
      findsNothing,
      reason: '聊天页不再常驻分段：轨迹只从工作区检查器进',
    );
    expect(find.text('对话'), findsNothing);
    expect(
      find.descendant(of: find.byType(ChatAppBar), matching: find.byType(Text)),
      findsWidgets,
      reason: '顶栏本身还在（标题 + 副标）',
    );
    // 分段没了之后，顶栏下面第一块就是对话流 —— 没有第二行占位。
    expect(m.topBarBottom, lessThan(70), reason: '顶栏高度不变（56 + safe-top）');
    expect(tester.takeException(), isNull, reason: '360px 下不许溢出');
  });

  testWidgets('副标：名字读不到时**只说状态**（不编一个电脑名）', (tester) async {
    final m = await _measure(tester, width: 411.43, subagents: 3, liveJobs: 2);
    expect(m.subtitle, '未连接', reason: '名字来自电脑自报；没有名字就只剩状态词');
    expect(
      m.titleBlock.height,
      greaterThanOrEqualTo(44),
      reason: '副标是切电脑的 1 步入口：整块命中区 ≥44dp',
    );
    expect(m.titleBlock.bottom, lessThanOrEqualTo(m.topBarBottom));
  });

  testWidgets('副标：电脑名 + 状态词，两段各有真值源', (tester) async {
    final m = await _measure(
      tester,
      width: 411.43,
      subagents: 3,
      liveJobs: 2,
      hostName: '工作室-PC',
    );
    expect(
      m.subtitle,
      contains('工作室-PC'),
      reason: '名字来自 `repo.info.hostName`（电脑自报）',
    );
    expect(m.subtitle, contains(' · '), reason: '`电脑名 · 状态` 两段之间是分隔点');
    expect(m.subtitle, contains('未连接'), reason: '状态词只有 `connectionLabel` 一套');
  });

  testWidgets('点副标 = **一步**到切电脑（不新造二级路径）', (tester) async {
    var switched = 0;
    await _measure(
      tester,
      width: 411.43,
      subagents: 3,
      liveJobs: 2,
      onSwitchHost: () => switched += 1,
    );
    await tester.tap(find.byKey(const ValueKey<String>('appbar-title-block')));
    await tester.pump();
    expect(switched, 1, reason: '副标点一下就直接开切电脑 Sheet');
  });

  testWidgets('右侧有清爽「面板 N」胶囊按钮（撤去 panelLeft 图标）', (tester) async {
    await _measure(tester, width: 411.43, subagents: 3, liveJobs: 2);
    final pillFinder = find.byType(DshPanelPillButton);
    expect(pillFinder, findsOneWidget);
    final pill = tester.widget<DshPanelPillButton>(pillFinder);
    expect(pill.tooltip, '会话面板');
    expect(pill.count, greaterThan(0));
    final rect = tester.getRect(pillFinder);
    expect(rect.width, greaterThanOrEqualTo(44));
    expect(rect.height, greaterThanOrEqualTo(44));
    expect(find.byTooltip('会话面板'), findsOneWidget);
  });

  testWidgets('两位数计数 + 长会话名：chip 不溢出、不换行', (tester) async {
    final m = await _measure(tester, width: 360, subagents: 12, liveJobs: 12);
    expect(m.sub, isNotNull);
    expect(m.job, isNotNull);
    expect(m.sub!.center.dy, m.titleMid, reason: '两位数也不许掉到第二行');
    expect(tester.takeException(), isNull);
  });

  testWidgets('真机宽度 + 两位数计数：不溢出', (tester) async {
    final m = await _measure(
      tester,
      width: 1080 / (420 / 160),
      subagents: 12,
      liveJobs: 12,
    );
    expect(m.sub?.center.dy, m.titleMid);
    expect(tester.takeException(), isNull);
  });

  testWidgets('两类计数都为 0：整枚不占位，且顶栏仍是原来那三个控件', (tester) async {
    final m = await _measure(
      tester,
      width: 360,
      subagents: 0,
      liveJobs: 0,
      finishedJobs: 0,
    );
    expect(m.sub, isNull, reason: '0 个时不显示，而不是显示"0 个子智能体"');
    expect(m.job, isNull);
    expect(find.byType(DshCountChip), findsNothing);
    expect(find.byTooltip('打开会话抽屉'), findsOneWidget);
    expect(find.byTooltip('新建会话'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
