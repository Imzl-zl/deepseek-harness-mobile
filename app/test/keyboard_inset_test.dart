/// 键盘让位：原生 IME inset 根部并入 `MediaQuery`，以及底部 sheet / 抽屉 / 滚动的让位。
///
/// 真机（`d61cf622`，Android 16 / targetSdk 36）实测：点聊天输入框后
/// `InsetsSource type=ime frame=[0,1479][1080,2400]`（921px ≈ 350.86dp），
/// 但 `EditText` 仍停在 `[54,2004][1036,2112]`（0px 位移）。
/// 根因与取舍见 `docs/adr/0417-android-ime-inset-and-keyboard-layout.md`。
library;

import 'package:dsh_mobile/core/connection.dart';
import 'package:dsh_mobile/core/errors.dart';
import 'package:dsh_mobile/core/job.dart';
import 'package:dsh_mobile/core/sync_client.dart';
import 'package:dsh_mobile/data/app_model.dart';
import 'package:dsh_mobile/data/app_services.dart';
import 'package:dsh_mobile/main.dart';
import 'package:dsh_mobile/model/session_dot.dart';
import 'package:dsh_mobile/platform/ime_inset.dart';
import 'package:dsh_mobile/platform/notify_memory.dart';
import 'package:dsh_mobile/theme/dsh_theme.dart';
import 'package:dsh_mobile/ui/chat_page.dart';
import 'package:dsh_mobile/ui/dsh_composer.dart';
import 'package:dsh_mobile/ui/dsh_sheet.dart';
import 'package:dsh_mobile/ui/ime_inset_media_query.dart';
import 'package:dsh_mobile/ui/session_drawer.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_sync_client.dart';
import 'support/preview_data.dart';

/// 与真机同档：1080×2400 @ 2.625 → 411.4×914.3dp。
const double _dpr = 2.625;
const double _screenHeight = 2400 / _dpr;

/// 真机 Sogou 键盘高度：`2400 - 1479 = 921px`。
const double _imePx = 921;
const double _imeDp = _imePx / _dpr;

class _FakeClient extends FakeSyncClient {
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
  }) async => throw const ProtocolException(ErrorCode.relayOffline, '测试里不连');
}

Widget _appWithIme(Widget home) => MaterialApp(
  theme: DshTheme.dark(),
  builder: (context, child) =>
      ImeInsetMediaQuery(nativeBottom: ImeInset.bottom, child: child!),
  home: home,
);

Future<void> _pumpChat(WidgetTester tester, {Widget? drawer}) async {
  final app = AppModel(client: _FakeClient());
  await tester.pumpWidget(
    _appWithIme(
      ChatPage(
        app: app,
        paired: true,
        onOpenDrawer: () {},
        onNewSession: () {},
        drawer: drawer ?? const Drawer(child: SizedBox()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  seedPreview(app);
  await tester.pumpAndSettle();
  await app.openSession('preview-1');
  await tester.pumpAndSettle();
}

void _useRealDeviceViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = _dpr;
  addTearDown(tester.view.reset);
  addTearDown(() => ImeInset.bottom.value = 0);
}

void main() {
  testWidgets('dsh/ime 通道把原生报的 dp 值写进 ImeInset.bottom', (tester) async {
    addTearDown(() => ImeInset.bottom.value = 0);
    ImeInset.attach();
    const codec = StandardMethodCodec();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'dsh/ime',
          codec.encodeMethodCall(const MethodCall('inset', 350.86)),
          (_) {},
        );
    expect(ImeInset.bottom.value, closeTo(350.86, 0.001));
  });

  testWidgets('真实装配点 DshMobileApp 在根部接入 ImeInsetMediaQuery', (tester) async {
    const storage = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      storage,
      (_) async => throw PlatformException(code: 'test-secure-read-failed'),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(storage, null));
    addTearDown(() => ImeInset.bottom.value = 0);

    await tester.pumpWidget(
      DshMobileApp(services: AppServices(notify: MemoryNotify())),
    );
    await tester.pump();
    final content = find.text('重试读取');
    expect(content, findsOneWidget);
    // 读 Scaffold 自己的 context（它上面才是根部 MediaQuery；Scaffold.body 内部的
    // MediaQuery 已被 `resizeToAvoidBottomInset` 消费掉 viewInsets，属框架语义）。
    final scaffold = find.byType(Scaffold);
    expect(scaffold, findsOneWidget);
    expect(MediaQuery.viewInsetsOf(tester.element(scaffold)).bottom, 0);

    ImeInset.bottom.value = 321;
    await tester.pump();
    expect(
      MediaQuery.viewInsetsOf(tester.element(scaffold)).bottom,
      321,
      reason: '装配点没包 ImeInsetMediaQuery 时这里仍是 0（原生高度传不到任何页面）',
    );
    await tester.pumpWidget(const SizedBox());
  });

  group('根部 IME inset 合并', () {
    testWidgets('引擎报 0、原生报 921px：输入栏抬到键盘上方，且只让位一次', (tester) async {
      _useRealDeviceViewport(tester);
      ImeInset.bottom.value = _imeDp;
      await _pumpChat(tester);

      const keyboardTop = _screenHeight - _imeDp;
      final composer = tester.getRect(find.byType(DshComposer));
      expect(tester.takeException(), isNull);
      expect(
        composer.bottom,
        lessThanOrEqualTo(keyboardTop + 0.01),
        reason: '输入栏底边必须在键盘上沿之上（修前在 y≈804，被键盘盖住）',
      );
      expect(
        composer.bottom,
        greaterThan(keyboardTop - 80),
        reason: '只能让位一次：若引擎与原生相加，输入栏会被顶到键盘上方两倍高度',
      );
      expect(composer.top, greaterThan(0), reason: '输入栏整块留在屏内');
    });

    testWidgets('引擎也报同样高度：取 max 而不是相加（位置与只用原生一致）', (tester) async {
      _useRealDeviceViewport(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: _imePx);
      ImeInset.bottom.value = _imeDp;
      await _pumpChat(tester);

      const keyboardTop = _screenHeight - _imeDp;
      final composer = tester.getRect(find.byType(DshComposer));
      expect(tester.takeException(), isNull);
      expect(composer.bottom, lessThanOrEqualTo(keyboardTop + 0.01));
      expect(
        composer.bottom,
        greaterThan(keyboardTop - 80),
        reason: '引擎值 + 原生值都生效会叠成两倍让位',
      );
    });

    testWidgets('只有引擎报（原生 0，如 iOS / 普通机型）：照旧让位', (tester) async {
      _useRealDeviceViewport(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: _imePx);
      await _pumpChat(tester);

      const keyboardTop = _screenHeight - _imeDp;
      final composer = tester.getRect(find.byType(DshComposer));
      expect(composer.bottom, lessThanOrEqualTo(keyboardTop + 0.01));
      expect(composer.bottom, greaterThan(keyboardTop - 80));
    });

    testWidgets('键盘收起：输入栏回到底部', (tester) async {
      _useRealDeviceViewport(tester);
      await _pumpChat(tester);

      final composer = tester.getRect(find.byType(DshComposer));
      expect(composer.bottom, greaterThan(_screenHeight - 60));
    });

    testWidgets('键盘弹起时 padding.bottom 按 viewPadding − viewInsets 归零（不叠一条手势条）', (
      tester,
    ) async {
      _useRealDeviceViewport(tester);
      // 手势条 24dp = 63px：键盘收起时它既是 viewPadding 也是 padding。
      tester.view.viewPadding = const FakeViewPadding(bottom: 63);
      tester.view.padding = const FakeViewPadding(bottom: 63);
      ImeInset.bottom.value = _imeDp;

      late EdgeInsets padding;
      late EdgeInsets insets;
      await tester.pumpWidget(
        _appWithIme(
          Builder(
            builder: (context) {
              padding = MediaQuery.paddingOf(context);
              insets = MediaQuery.viewInsetsOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pump();
      expect(insets.bottom, closeTo(_imeDp, 0.01));
      expect(
        padding.bottom,
        0,
        reason:
            '键盘盖住了手势条：padding.bottom 必须按 max(0, viewPadding − viewInsets) 归零',
      );
    });
  });

  group('底部 sheet 随键盘让位', () {
    testWidgets('高度恢复 80% 上限；键盘弹起后 sheet 里的输入框在键盘上方', (tester) async {
      _useRealDeviceViewport(tester);
      await tester.pumpWidget(
        _appWithIme(
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showDshSheet<void>(
                    context: context,
                    title: '选择项目新建会话',
                    body: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const TextField(autofocus: true),
                        for (var i = 0; i < 24; i += 1)
                          ListTile(dense: true, title: Text('工作区 $i')),
                      ],
                    ),
                  ),
                  child: const Text('打开 sheet'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开 sheet'));
      await tester.pumpAndSettle();

      final titleTop = tester.getRect(find.text('选择项目新建会话')).top;
      expect(
        titleTop,
        lessThan(_screenHeight * 0.3),
        reason:
            'isScrollControlled: true 后 sheet 才能长到 80%（旧行为被钉在 9/16，标题会落到 y≈400）',
      );

      ImeInset.bottom.value = _imeDp;
      await tester.pumpAndSettle();

      const keyboardTop = _screenHeight - _imeDp;
      final field = tester.getRect(find.byType(TextField));
      expect(tester.takeException(), isNull);
      expect(
        field.bottom,
        lessThanOrEqualTo(keyboardTop + 0.01),
        reason: 'sheet 里的输入框必须被顶到键盘上方',
      );
      expect(find.byType(TextField).hitTestable(), findsOneWidget);
    });
  });

  group('滚动与抽屉', () {
    testWidgets('拖动消息列表收起键盘（onDrag）', (tester) async {
      tester.view.physicalSize = const Size(1080, 1400);
      tester.view.devicePixelRatio = _dpr;
      addTearDown(tester.view.reset);
      await _pumpChat(tester);

      final field = find.descendant(
        of: find.byType(DshComposer),
        matching: find.byType(TextField),
      );
      await tester.tap(field);
      await tester.pumpAndSettle();
      final editable = tester.widget<EditableText>(
        find.descendant(
          of: find.byType(DshComposer),
          matching: find.byType(EditableText),
        ),
      );
      expect(editable.focusNode.hasFocus, isTrue, reason: '点输入框之后它应当有焦点');
      expect(tester.testTextInput.isVisible, isTrue);

      final list = find.byType(ListView);
      expect(list, findsOneWidget, reason: '有会话时消息列表是唯一的 ListView');
      await tester.drag(list, const Offset(0, 300));
      await tester.pumpAndSettle();

      expect(
        editable.focusNode.hasFocus,
        isFalse,
        reason: '拖动消息列表应收起键盘（ScrollViewKeyboardDismissBehavior.onDrag）',
      );
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('抽屉里键盘弹起时，列表最后一行能滚到键盘上方', (tester) async {
      _useRealDeviceViewport(tester);
      final drawer = SessionDrawer(
        sections: [
          DrawerSection(
            label: '项目 A',
            workspaceId: 'ws-a',
            sessions: [
              for (var i = 0; i < 30; i += 1)
                DrawerSession(
                  sid: 's$i',
                  title: '会话 $i',
                  preview: '',
                  timeLabel: '刚刚',
                  dot: SessionDot.idle,
                ),
            ],
          ),
        ],
        connection: const DrawerConnection(
          name: '我的电脑',
          detail: '中转已连接 · 空闲',
          platform: 'Windows',
        ),
        footItems: const [],
        onNewSession: () {},
        onOpenSession: (_) {},
        onClose: () {},
      );
      await _pumpChat(tester, drawer: drawer);

      await tester.tap(find.byTooltip('打开会话抽屉'));
      await tester.pumpAndSettle();
      ImeInset.bottom.value = _imeDp;
      await tester.pumpAndSettle();

      const keyboardTop = _screenHeight - _imeDp;
      final list = find.descendant(
        of: find.byType(SessionDrawer),
        matching: find.byType(ListView),
      );
      expect(list, findsOneWidget);
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: list, matching: find.byType(Scrollable)),
      );
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();

      final last = tester.getRect(find.text('会话 29'));
      expect(
        last.bottom,
        lessThanOrEqualTo(keyboardTop + 0.01),
        reason: '抽屉列表底部没有让出键盘高度时，最后一行只能滚到键盘后面',
      );
    });
  });
}
