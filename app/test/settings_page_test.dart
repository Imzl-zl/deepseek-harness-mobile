/// 设置页「连接方式」（端点选择器）的 widget 回归。
///
/// ## 这一组守什么
///
/// 1. **顺序即偏好**：行序 = 端点表序，第一条带「首选」；点一条 = 置顶
///    （`AppModel.preferEndpoint`，只改序不删条目）并落盘；
/// 2. **状态全部来自真实拨号记录**：`当前连接` / `拨不通：原因` / `拨通过` /
///    `还没试过` 四档，没有记录就说"还没试过"—— 不猜；
/// 3. **「当前连接」只在服务态标**：拨通记录跨连接保留，重连中把上一条的
///    赢家标成"当前"会与顶栏/连接 sheet 的说法打架；
/// 4. 空端点表（没配对）给空态，**不摆假行**。
library;

import 'dart:async';

import 'package:dsh_mobile/core/app_update.dart';
import 'package:dsh_mobile/core/connection.dart';
import 'package:dsh_mobile/core/endpoint.dart';
import 'package:dsh_mobile/core/errors.dart';
import 'package:dsh_mobile/core/job.dart';
import 'package:dsh_mobile/core/sync_client.dart';
import 'package:dsh_mobile/data/app_model.dart';
import 'package:dsh_mobile/model/theme_mode.dart';
import 'package:dsh_mobile/theme/dsh_theme.dart';
import 'package:dsh_mobile/ui/settings_page.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_test/flutter_test.dart';
import 'fake_sync_client.dart';

class _FakeClient extends FakeSyncClient {
  _FakeClient({ConnectionState state = ConnectionState.serving})
    : _state = state;

  final ConnectionState _state;
  final _states = StreamController<ConnectionState>.broadcast();

  @override
  ConnectionState get state => _state;

  @override
  Stream<ConnectionState> get connection => _states.stream;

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
    // **`usage.summary` 是设置页唯一会主动发的方法**（用量组进页面就拉一次）。
    // 其余方法一律视为越界 —— 设置页只读端点与偏好，不该碰会话。
    if (method == 'usage.summary') {
      if (throwOnUsage) {
        throw const ProtocolException(ErrorCode.internal, '电脑侧炸了');
      }
      return usageReply as T;
    }
    throw UnimplementedError('设置页不该发方法: $method');
  }

  /// `usage.summary` 的答复载荷。默认是**一个正常汇总**（两会话、一上榜）。
  Object? usageReply = <String, Object?>{
    'sessions': 2,
    'grandTotalTokens': 249000000,
    'bySession': <Object?>[
      <String, Object?>{
        'sid': 'sid-1',
        'title': '插件UI与交互体验优化',
        'tokens': 200000000,
      },
      <String, Object?>{'sid': 'sid-2', 'title': '', 'tokens': 49000000},
    ],
  };

  /// 为真时 `usage.summary` 抛协议错（测"拉不到"那条路）。
  bool throwOnUsage = false;
}

const _direct = Endpoint(
  kind: EndpointKind.direct,
  url: 'ws://192.168.2.43:8790',
  label: 'Wi-Fi',
);
const _relay = Endpoint(
  kind: EndpointKind.relay,
  url: 'ws://192.168.2.43:8787',
  label: '中转',
);

/// 把「查更新 / 下载」两件事做成可数的替身。
///
/// 为什么重写而不是注入缝：`AppModel.checkAppUpdate` 的结论要拿构建期注入的
/// `kAppVersion` 去比（测试里是 `dev`，按规矩不参与比对），而这一组要钉的恰恰是
/// **有新版时那一行长什么样、点下去做什么** —— 所以把结论直接给定，只留两条动作
/// 可以被数次数。
class _UpdateApp extends AppModel {
  _UpdateApp({required super.client, this.release});

  /// 远端 Release；`null` = 查出来"没有可比的版本"。
  final AppRelease? release;

  int checks = 0;
  int downloads = 0;

  AppUpdate? _result;

  @override
  AppUpdate? get appUpdate => _result;

  /// 这台"设备"能直接下载（真实判据是装配层有没有注入下载器）。
  @override
  bool get canDownloadUpdate => true;

  @override
  Future<void> checkAppUpdate() async {
    checks += 1;
    final version = release?.version;
    _result = AppUpdate(
      current: '0.2.17',
      latest: version,
      downloadUrl: version == null
          ? null
          : 'https://example.invalid/dsh-mobile-v$version-arm64-v8a.apk',
    );
    notifyListeners();
  }

  @override
  Future<String?> downloadAppUpdate() async {
    downloads += 1;
    return null;
  }
}

Widget _host(AppModel app) => MaterialApp(
  theme: DshTheme.dark(),
  home: SettingsPage(
    app: app,
    // 外观几参：默认控制器（跟随系统 / 不通透）+ 空实现。
    // 它们不影响这一组断言的其它行（端点 / 模型 / 偏好）。
    theme: ThemeController(),
    onThemeMode: (_) async {},
    onTransparency: (_) async {},
    hasWallpaper: false,
    onPickWallpaper: () async {},
    onClearWallpaper: () async {},
  ),
);

/// 滚到某个 widget 可见（ListView 懒加载 + 设置页有多组）。
///
/// **必须指定 `scrollable`**：页面上可能不止一个 `Scrollable`；
/// 不指定时会抛 `Bad state: Too many elements`。外层那个才是真正要滚的。
Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  // ---------------------------------------------------------------------------
  // 用量组（`usage.summary`，只读）
  // ---------------------------------------------------------------------------

  // ---------------------------------------------------------------------------
  // 用量不在设置页（2026-10-19 搬到侧滑抽屉底栏）
  // ---------------------------------------------------------------------------

  testWidgets('设置页不再摆用量入口（它搬到侧滑抽屉底栏了）', (tester) async {
    // 用户 2026-10-19 原话：「用量在侧滑窗口菜单单独页面啊，这不是显眼，
    // 因为这个挺常用的，你藏太深了」。所以它是**抽屉底栏的一枚**
    // （`main.dart` 的 `DrawerFootItem`），点开独立页（`ui/usage_page.dart`）；
    // 设置页只留不常改的偏好。
    //
    // 这一条守的是"别又长回来"：设置页出现「用量」就是放回深洞里了。
    final app = AppModel(
      client: _FakeClient(),
      endpoints: const [_direct, _relay],
    );
    addTearDown(app.dispose);
    await tester.pumpWidget(_host(app));
    await tester.pumpAndSettle();

    // **不滚动就断言**：用量若在，它会在「通用」组附近（设置页中部），
    // 而 ListView 懒加载 —— 滚过头反而把它回收了。先查当前位置没有。
    expect(find.text('用量'), findsNothing);
    expect(find.text('249M'), findsNothing);

    // 再滚到底，确认设置页该有的还在（端点组在最后）。
    // **只往下滚不滚回**：`scrollUntilVisible` 是单向的，往回滚要另写。
    await _scrollTo(tester, find.text('关于与连接'));
    await tester.pumpAndSettle();
    expect(find.text('关于与连接'), findsOneWidget);
  });

  AppModel buildApp({
    List<Endpoint> endpoints = const [_direct, _relay],
    void Function(List<Endpoint>)? onEndpointsChanged,
    ConnectionState state = ConnectionState.serving,
  }) {
    final app = AppModel(
      client: _FakeClient(state: state),
      endpoints: endpoints,
      onEndpointsChanged: onEndpointsChanged == null
          ? null
          : (list) async => onEndpointsChanged(list),
    );
    return app;
  }

  testWidgets('回落时顶部块说清"为什么没走直连"', (tester) async {
    final app = buildApp();
    await app.start();
    app.reportActiveEndpoint(_relay);
    app.reportEndpointAttempt(
      _direct,
      const EndpointAttempt(ok: false, reason: '连接超时'),
    );
    await tester.pumpWidget(_host(app));
    await tester.pumpAndSettle();

    expect(find.text('当前连接：中转 · ws://192.168.2.43:8787'), findsOneWidget);
    expect(find.text('直连 ws://192.168.2.43:8790 拨不通（连接超时）'), findsOneWidget);
    addTearDown(app.dispose);
  });

  testWidgets('重连中：不把上一条的赢家标成"当前连接"', (tester) async {
    // 拨通记录跨连接保留，而连接 sheet/顶栏此时说的是"重连中…"——
    // 同一个事实只能有一套说法。
    final app = buildApp(state: ConnectionState.backoff);
    await app.start();
    app.reportActiveEndpoint(_relay);
    await tester.pumpWidget(_host(app));
    await tester.pumpAndSettle();

    expect(find.text('重连中…'), findsOneWidget);
    expect(find.text('当前连接'), findsNothing);
    addTearDown(app.dispose);
  });

  testWidgets('关于与连接：「App 版本」只有一行，点一下就是检查更新（不再有独立的「检查更新」行）', (tester) async {
    // 2026-11-15 用户原话：「为啥一个版本号一个检测更新，检测更新还只是检测更新，
    // 不是直接下载」。上一版拆成两行（动作 + 版本号点按复制），点完还只得到一句
    // "去 Releases 页下载"。这一条钉住：**一行**，点它就是动作。
    final app = _UpdateApp(client: _FakeClient());
    addTearDown(app.dispose);
    await tester.pumpWidget(_host(app));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('关于与连接'));
    await tester.pumpAndSettle();

    expect(find.text('App 版本'), findsOneWidget);
    expect(find.text('检查更新'), findsNothing, reason: '动作并进版本号那一行');
    expect(find.text('App 版本（点按复制）'), findsNothing);

    await tester.tap(find.text('App 版本'));
    await tester.pumpAndSettle();
    expect(app.checks, 1, reason: '点一下就是查一次');
  });

  testWidgets('查到新版：那一行给出箭头；再点一下**直接下载**（不再问一次网络）', (tester) async {
    final app = _UpdateApp(
      client: _FakeClient(),
      release: const AppRelease(
        version: '0.2.18',
        assets: [
          AppAsset(name: 'dsh-mobile-v0.2.18-arm64-v8a.apk', url: 'u-arm64'),
        ],
      ),
    );
    addTearDown(app.dispose);
    await tester.pumpWidget(_host(app));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('关于与连接'));
    await tester.pumpAndSettle();

    // 第一次点：查 → 有新版 → 弹一句确认（不自动下载）。
    await tester.tap(find.text('App 版本'));
    await tester.pumpAndSettle();
    expect(app.checks, 1);
    expect(find.text('有新版本 v0.2.18'), findsOneWidget);
    expect(app.downloads, 0, reason: '几十 MB 的流量该由用户点');

    // 确认 → 交给系统下载器。
    await tester.tap(find.text('下载并安装'));
    await tester.pumpAndSettle();
    expect(app.downloads, 1);

    // 现在那一行已经写着"有新版本"：再点一下**直接下载**，不再查一次。
    await tester.tap(find.text('App 版本'));
    await tester.pumpAndSettle();
    expect(app.checks, 1, reason: '已知有新版就别再白查一次网络');
    expect(app.downloads, 2);
  });

  testWidgets('关于与连接：设备短码与电脑面板同值（前 6 位，点按复制完整 id）', (tester) async {
    // 2026-11-06 真机：同一台手机重扫三次 = 三行同名记录。电脑面板每行显示
    // `devId` 前 6 位，手机这里显示同一个短码，用户才能认出"哪行是手里这台"。
    final app = AppModel(
      client: _FakeClient(),
      deviceId: 'abcdef1234567890abcd',
    );
    addTearDown(app.dispose);
    await tester.pumpWidget(_host(app));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('设备短码（点按复制）'));
    await tester.pumpAndSettle();

    expect(find.text('设备短码（点按复制）'), findsOneWidget);
    expect(find.text('abcdef'), findsOneWidget, reason: '展示前 6 位，与电脑面板同一口径');
    expect(app.deviceShortCode, 'abcdef');
  });

  // ---------------------------------------------------------------------------
  // 语义角色（a11y）
  // ---------------------------------------------------------------------------
}
