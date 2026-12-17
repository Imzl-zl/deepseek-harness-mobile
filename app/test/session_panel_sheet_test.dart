/// Phase 3 统一「会话面板」Sheet（对齐 DSH 0.3 `ui-session-panel`）与满载停靠摘要测试。
library;

import 'package:dsh_mobile/theme/dsh_theme.dart';
import 'package:dsh_mobile/ui/compact_dock_summary.dart';
import 'package:dsh_mobile/ui/session_panel_sheet.dart';
import 'package:dsh_mobile/ui/side_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('SessionPanelSheet 展示环境 + 子智能体 + 后台任务，并支持右上角直达执行轨迹', (
    tester,
  ) async {
    var openedFiles = false;
    var openedTrajectory = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: DshTheme.light(),
        home: Scaffold(
          body: SessionPanelSheet(
            workspaceLabel: 'dsh-mobile',
            cwd: '/workspace/dsh-mobile',
            changedFileCount: 2,
            addedLines: 65,
            removedLines: 10,
            subagentCount: 1,
            runningSubagents: 0,
            subsBody: const Padding(
              padding: EdgeInsets.all(12),
              child: Text('子代理 #1 · 已完成'),
            ),
            jobs: const [
              SideJob(
                id: 'j1',
                label: 'pnpm test',
                kind: '终端',
                state: 'completed',
                statusText: '已完成',
                durationText: '12s',
                output: '997 passed',
              ),
            ],
            openJobIds: const {},
            onToggleJob: (_) {},
            onStopJob: (_) {},
            onOpenFiles: () => openedFiles = true,
            onOpenTrajectory: () => openedTrajectory = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('会话面板'), findsOneWidget);
    expect(find.text('环境'), findsOneWidget);
    expect(find.text('/workspace/dsh-mobile'), findsOneWidget);
    expect(find.text('本地变更 · 2 个文件'), findsOneWidget);
    expect(find.text('+65'), findsOneWidget);
    expect(find.text('-10'), findsOneWidget);
    expect(find.text('子智能体'), findsOneWidget);
    expect(find.text('子代理 #1 · 已完成'), findsOneWidget);
    expect(find.text('后台任务'), findsOneWidget);
    expect(find.text('pnpm test'), findsOneWidget);

    await tester.tap(find.text('本地变更 · 2 个文件'));
    expect(openedFiles, isTrue);

    await tester.tap(find.text('执行轨迹'));
    expect(openedTrajectory, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CompactDockSummary 在满载态收拢目标与排队消息并可切换展开', (tester) async {
    var toggled = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: DshTheme.light(),
        home: Scaffold(
          body: CompactDockSummary(
            hasGoal: true,
            goalPhaseLabel: '进行中的目标',
            queueCount: 2,
            expanded: false,
            onToggle: () => toggled = true,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('进行中的目标 · 2 条排队消息'), findsOneWidget);
    expect(find.text('展开'), findsOneWidget);
    await tester.tap(find.text('展开'));
    expect(toggled, isTrue);
    expect(tester.takeException(), isNull);
  });
}
