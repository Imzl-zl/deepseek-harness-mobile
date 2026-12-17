/// Phase 2 一级自适应壳（`HomeShell`）、首页双视图（`SessionHomePage`）与电脑页（`HostsTabPage`）测试。
library;

import 'package:dsh_mobile/core/connection.dart';
import 'package:dsh_mobile/core/job.dart';
import 'package:dsh_mobile/core/sync_client.dart';
import 'package:dsh_mobile/data/app_model.dart';
import 'package:dsh_mobile/model/session_dot.dart';
import 'package:dsh_mobile/platform/pairing_store.dart';
import 'package:dsh_mobile/theme/dsh_theme.dart';
import 'package:dsh_mobile/ui/home_shell.dart';
import 'package:dsh_mobile/ui/hosts_tab_page.dart';
import 'package:dsh_mobile/ui/session_drawer.dart';
import 'package:dsh_mobile/ui/session_home_page.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_test/flutter_test.dart';
import 'fake_sync_client.dart';

class _IdleClient extends FakeSyncClient {
  @override
  ConnectionState get state => ConnectionState.serving;

  @override
  Stream<ConnectionState> get connection => const Stream.empty();

  @override
  Future<void> start() async {}

  @override
  Future<void> reconnect() async {}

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
}

void main() {
  group('HomeShell 手机 3 Tab 与平板 >=768dp 常驻双栏', () {
    testWidgets('手机（390x844）默认显示 3 Tab 贴边底栏，进入对话页自动收起底栏', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var inChat = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.light(),
          home: StatefulBuilder(
            builder: (context, setState) => HomeShell(
              inChat: inChat,
              onInChatChanged: (v) => setState(() => inChat = v),
              sessionsView: Center(
                child: TextButton(
                  onPressed: () => setState(() => inChat = true),
                  child: const Text('进入对话'),
                ),
              ),
              hostsView: const Center(child: Text('电脑页内容')),
              settingsView: const Center(child: Text('设置页内容')),
              chatCanvas: const Center(child: Text('对话画布')),
            ),
          ),
        ),
      );

      expect(find.text('会话'), findsOneWidget);
      expect(find.text('电脑'), findsOneWidget);
      expect(find.text('设置'), findsOneWidget);
      expect(find.text('进入对话'), findsOneWidget);

      await tester.tap(find.text('电脑'));
      await tester.pumpAndSettle();
      expect(find.text('电脑页内容'), findsOneWidget);

      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(find.text('设置页内容'), findsOneWidget);

      await tester.tap(find.text('会话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('进入对话'));
      await tester.pumpAndSettle();

      expect(find.text('对话画布'), findsOneWidget);
      expect(find.text('会话'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('平板（1024x768）常驻 296dp 左侧栏 + 右侧对话画布，无溢出', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.light(),
          home: const HomeShell(
            sessionsView: Center(child: Text('左侧项目列表')),
            hostsView: Center(child: Text('电脑管理')),
            settingsView: Center(child: Text('设置面板')),
            chatCanvas: Center(child: Text('右侧对话流')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('左侧项目列表'), findsOneWidget);
      expect(find.text('右侧对话流'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('SessionHomePage 项目/动态双视图与组内直建', () {
    testWidgets('切换「项目 | 动态」显示对应卡片结构，且支持快筛与组内直建', (tester) async {
      final app = AppModel(client: _IdleClient());
      addTearDown(app.dispose);

      String? createdWorkspace;
      String? openedSid;

      final sections = [
        const DrawerSection(
          label: 'dsh-mobile',
          workspaceId: 'ws-1',
          sessions: [
            DrawerSession(
              sid: 's1',
              title: '实现三 Tab 导航壳',
              preview: '正在运行 · 4 步',
              timeLabel: '刚刚',
              dot: SessionDot.ongoing,
            ),
            DrawerSession(
              sid: 's2',
              title: '等待审批命令',
              preview: '1 个待处理',
              timeLabel: '10:20',
              dot: SessionDot.warning,
            ),
          ],
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.light(),
          home: Scaffold(
            body: SessionHomePage(
              app: app,
              paired: true,
              sections: sections,
              onOpenSession: (s) => openedSid = s.sid,
              onNewSession: () {},
              onNewSessionInWorkspace: (ws) => createdWorkspace = ws,
              onOpenHostSwitcher: () {},
              onPair: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('dsh-mobile'), findsOneWidget);
      expect(find.text('实现三 Tab 导航壳'), findsOneWidget);
      expect(find.text('运行中 1'), findsOneWidget);
      expect(find.text('待审批 1'), findsOneWidget);

      // 组内直建 +
      await tester.tap(find.byTooltip('在此项目新建会话'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(createdWorkspace, 'ws-1');

      // 切到动态视图：冰蓝工作区微标签出现
      await tester.tap(find.text('动态'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('dsh-mobile'), findsNWidgets(2));

      // 点快筛「待审批 1」只留 s2
      await tester.tap(find.text('待审批 1'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('等待审批命令'), findsOneWidget);
      expect(find.text('实现三 Tab 导航壳'), findsNothing);

      await tester.tap(find.text('等待审批命令'));
      expect(openedSid, 's2');
      expect(tester.takeException(), isNull);
    });

    testWidgets('点项目头单帧立即折叠与展开，且 AppModel.setWorkspaceExpanded 立即通知监听者', (
      tester,
    ) async {
      final app = AppModel(client: _IdleClient());
      addTearDown(app.dispose);
      var notifications = 0;
      app.addListener(() => notifications += 1);
      await app.setWorkspaceExpanded('ws-1', false);
      expect(notifications, greaterThan(0));

      final expanded = <String, bool>{};
      final sections = [
        const DrawerSection(
          label: 'dsh-mobile',
          workspaceId: 'ws-1',
          sessions: [
            DrawerSession(
              sid: 's1',
              title: '瞬时折叠回归会话',
              preview: '本地状态即时生效',
              timeLabel: '刚刚',
              dot: SessionDot.idle,
            ),
          ],
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.light(),
          home: Scaffold(
            body: SessionHomePage(
              app: app,
              paired: true,
              sections: sections,
              expandedOf: (key) => expanded[key],
              onExpandedChanged: (key, v) => expanded[key] = v,
              onOpenSession: (_) {},
              onNewSession: () {},
              onNewSessionInWorkspace: (_) {},
              onOpenHostSwitcher: () {},
              onPair: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('瞬时折叠回归会话'), findsOneWidget);

      await tester.tap(find.text('dsh-mobile'));
      await tester.pump();
      expect(find.text('瞬时折叠回归会话'), findsNothing);
      expect(expanded['ws-1'], isFalse);

      await tester.tap(find.text('dsh-mobile'));
      await tester.pump();
      expect(find.text('瞬时折叠回归会话'), findsOneWidget);
      expect(expanded['ws-1'], isTrue);
    });

    testWidgets('切到动态进入对话再返回首页，仍保持动态视图不重置为项目', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final app = AppModel(client: _IdleClient());
      addTearDown(app.dispose);
      var inChat = false;
      var viewMode = SessionHomeViewMode.grouped;
      final sections = [
        const DrawerSection(
          label: 'dsh-mobile',
          workspaceId: 'ws-1',
          sessions: [
            DrawerSession(
              sid: 's1',
              title: '验证动态视图保持',
              preview: '退出会话仍留在动态',
              timeLabel: '刚刚',
              dot: SessionDot.idle,
            ),
            DrawerSession(
              sid: 's2',
              title: '第二条会话',
              preview: '用于区分项目与动态标签数',
              timeLabel: '10:00',
              dot: SessionDot.idle,
            ),
          ],
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.light(),
          home: StatefulBuilder(
            builder: (context, setState) => HomeShell(
              inChat: inChat,
              onInChatChanged: (v) => setState(() => inChat = v),
              sessionsView: SessionHomePage(
                app: app,
                paired: true,
                sections: sections,
                viewMode: viewMode,
                onViewModeChanged: (m) => setState(() => viewMode = m),
                onOpenSession: (_) => setState(() => inChat = true),
                onNewSession: () {},
                onNewSessionInWorkspace: (_) {},
                onOpenHostSwitcher: () {},
                onPair: () {},
              ),
              hostsView: const SizedBox.shrink(),
              settingsView: const SizedBox.shrink(),
              chatCanvas: Center(
                child: TextButton(
                  onPressed: () => setState(() => inChat = false),
                  child: const Text('返回首页'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('动态'));
      await tester.pumpAndSettle();
      expect(find.text('dsh-mobile'), findsNWidgets(2));

      await tester.tap(find.text('验证动态视图保持'));
      await tester.pumpAndSettle();
      expect(find.text('返回首页'), findsOneWidget);

      await tester.tap(find.text('返回首页'));
      await tester.pumpAndSettle();
      expect(
        find.text('dsh-mobile'),
        findsNWidgets(2),
        reason: '返回后应仍为动态视图（每行带工作区标签）',
      );
    });
  });

  group('HostsTabPage 电脑与连接管理', () {
    testWidgets('展示当前连接与已配对电脑卡片，1 步可达重新配对与切换', (tester) async {
      final app = AppModel(client: _IdleClient());
      addTearDown(app.dispose);
      var repaired = false;
      var scannedDirect = false;
      String? switchedHost;

      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.dark(),
          home: Scaffold(
            body: HostsTabPage(
              app: app,
              paired: true,
              currentHostId: 'host-a',
              hosts: const [
                PairedHost(hostId: 'host-a', name: 'MB7PLUS'),
                PairedHost(hostId: 'host-b', name: 'Office-PC'),
              ],
              onAddHost: () {},
              onScanDirect: () => scannedDirect = true,
              onSwitchHost: (id) => switchedHost = id,
              onRePair: () => repaired = true,
              onDisconnect: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('MB7PLUS'), findsOneWidget);
      expect(find.text('Office-PC'), findsOneWidget);
      expect(find.text('扫码直连'), findsOneWidget);
      await tester.tap(find.text('扫码直连'));
      expect(scannedDirect, isTrue, reason: '电脑 tab 的扫码直连入口真的接上回调');

      await tester.tap(find.text('重新配对'));
      expect(repaired, isTrue);

      await tester.tap(find.text('Office-PC'));
      expect(switchedHost, 'host-b');
      expect(tester.takeException(), isNull);
    });
  });
}
