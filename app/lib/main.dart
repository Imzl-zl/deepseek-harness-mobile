/// 应用入口与**唯一的装配点**（`app-platform-boundaries.md` §1 的 `platform/`）。
///
/// ## 这一层做什么
///
/// 把"接口"与"实现"接起来：`core/` 定义了 `ChannelTransport` 等缝，
/// 而**只有这里**知道用哪个实现。业务代码（`core/` / `data/` / `ui/`）
/// 一律不认识具体实现 —— 于是换实现（真 socket ↔ 测试桩）不改业务。
///
/// ## 配对之前不建连
///
/// 配对是"把可信的电脑身份从带外搬进来"的那一步（契约 §12.1）。
/// 在做完之前，手机**没有任何可信的公钥**，建连只会拿到一个必然失败的连接，
/// 而用户看到的是"连不上"——他会去查网络，真因却是"还没配对"。
///
/// 所以启动流程是：[PairingPage] → 得到凭据 → [SessionListPage]。
library;

import 'dart:async';
import 'dart:convert' show base64Decode;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui show instantiateImageCodec;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'core/box.dart';
import 'core/crypto.dart';
import 'core/endpoint.dart';
import 'core/endpoint_transport.dart';
import 'core/errors.dart';
import 'core/frame.dart';
import 'core/handshake_driver.dart';
import 'core/outbox.dart';
import 'core/pairing.dart';
import 'core/pairing_client.dart';
import 'core/recovery.dart';
import 'core/sync_client.dart' hide AppState;
import 'core/sync_client_impl.dart';
import 'core/transport.dart';
import 'data/app_model.dart';
import 'data/app_services.dart';
import 'data/connection_recovery.dart';
import 'data/host_scope.dart';
import 'data/host_sessions.dart';
import 'data/p2p_coordinator.dart';
import 'data/scoped_store.dart';
import 'data/store.dart';
import 'model/appearance.dart';
import 'model/chat_item.dart';
import 'model/route_policy.dart';
import 'model/session_dot.dart';
import 'model/theme_mode.dart';
import 'model/workspace.dart';
import 'platform/app_state_reporter.dart';
import 'platform/app_update_downloader.dart' show deviceAbiName;
import 'platform/app_update_factory.dart' show createAppUpdateDownloader;
import 'platform/http_sender.dart';
import 'platform/lan_address.dart';
import 'platform/notify_factory.dart';
import 'platform/pairing_store.dart';
import 'platform/photo_picker.dart';
import 'platform/sqflite_item_store.dart';
import 'platform/ticketed_transport.dart';
import 'platform/transport_factory.dart';
import 'platform/udp_socket_io.dart';
import 'platform/update_checker.dart';
import 'platform/wallpaper_store.dart';
import 'platform/websocket_transport.dart';
import 'theme/dsh_colors.dart';
import 'theme/dsh_theme.dart';
import 'ui/archive_sheet.dart';
import 'ui/chat_page.dart';
import 'ui/connection_actions_sheet.dart';
import 'ui/connection_mode_page.dart';
import 'ui/dsh_brand.dart';
import 'ui/dsh_shimmer.dart';
import 'ui/dsh_toast.dart';
import 'ui/dsh_wallpaper.dart';
import 'ui/files_page.dart';
import 'ui/frame_coalesced.dart';
import 'ui/host_picker_sheet.dart';
import 'ui/pairing_page.dart';
import 'ui/plugins_page.dart';
import 'ui/session_drawer.dart';
import 'ui/settings_page.dart';
import 'ui/usage_page.dart';
import 'wire/events.dart' show kWireEventIdReaders;
import 'wire/host_rpc.dart' show WireHostRpc;
import 'wire/reading.dart';
import 'wire/rpc/p2p.dart' show negotiateP2p;
import 'wire/rpc/session_page.dart' show WireHistoryReader;

void main() {
  // 线上事件形状读不出来时往哪儿说话（`wire/reading.dart` 的 `WireDiagnostics`）。
  //
  // **只在 debug 接**：release 里计数照加，但不去污染日志 —— App 也不打 logcat
  // （`tools.md`），release 里真正能看的是排错面板将来的那个计数。
  // 接在这里而不是 wire 层自己 `debugPrint`：那一层是纯 Dart，判据（回放用例 + 计数）
  // 不该依赖"有没有控制台"。
  if (kDebugMode) {
    WireDiagnostics.sink = (event, detail) {
      debugPrint('[wire] $event: $detail');
    };
  }
  // **绑定先初始化，再建端口**：`platform/notify_factory.dart` 造出来的那个端口
  // 在构造时就向 `dsh/notifications` 注册方法处理器，而 `setMethodCallHandler`
  // 断言"绑定已初始化"（`packages/flutter/lib/src/services/platform_channel.dart:587-593`）。
  // `runApp` 内部也会 ensure 一次，但它的**实参先求值** —— 那时还没有绑定。
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    DshMobileApp(
      // **app 级单例，全进程一份**：通知与前台服务只有一个端口（理由见
      // `data/app_services.dart`）。它随根部 State 一起走到 `dispose`。
      services: AppServices(notify: createNotifyPort()),
    ),
  );
}

/// 应用根。
class DshMobileApp extends StatefulWidget {
  const DshMobileApp({super.key, required this.services});

  /// app 级服务（`data/app_services.dart`）。**整个进程只有一份** ——
  /// 由 [main] 建、交给每次装配（`_assemble`）注入 `AppModel`。
  final AppServices services;

  @override
  State<DshMobileApp> createState() => _DshMobileAppState();
}

class _DshMobileAppState extends State<DshMobileApp>
    with WidgetsBindingObserver {
  /// 聊天页的 key —— 用来从外面开抽屉（[ChatPageState.openDrawer]）。
  ///
  /// 抽屉要盖住整个 `Scaffold`（含顶栏），所以它必须是聊天页 `Scaffold`
  /// 的 `drawer`；而"谁来开它"是外层的事（顶栏的 `☰`、空态的按钮）。
  ///
  /// **类型必须是 `ChatPageState`，不能是 `ScaffoldState`**（踩过）：
  /// 挂着 `GlobalKey<ScaffoldState>` 的 `ChatPage` 拿不到 `ScaffoldState`，
  /// 于是 `currentState` **恒为 `null`**，而调用处写的是
  /// `_chatKey.currentState?.openDrawer()` —— 那个 `?.` **静默失效**：
  /// 点 `☰`、点空态里的"打开会话抽屉"都毫无反应，**且不报任何错**（真机实测）。
  ///
  /// Note: `.agents/notes/implemented/2026-10-07-three-wire-shape-mismatches.md`
  final _chatKey = GlobalKey<ChatPageState>();

  /// 配对结果（`null` = 还没配对）。
  ///
  /// **它不再是"要不要显示界面"的依据** —— 没配对也进主界面（见 `_boot`）。
  /// 它只决定"要不要去连"。
  ///
  /// 它同时是**"哪台可见"的真值**：可见模型 = 池子里 `pcSignPubHex` 那一份
  /// （没凭据时是 [_unpaired]）。所以"只显示当前这台的数据"由装配结构保证，
  /// 不靠界面过滤。
  PairedCredentials? _credentials;

  /// 没配对时那个模型（**不进池**：它不属于任何电脑）。
  AppModel? _unpaired;

  /// **按电脑池化的模型**：切走不拆，移除才拆（`data/host_sessions.dart`）。
  ///
  /// 装配仍是本文件的事（它是唯一知道用哪个实现的地方），所以池子只负责记账：
  /// "有没有这一台"与"什么时候拆"。
  final HostSessions _sessions = HostSessions();

  /// 界面读的那一份。
  AppModel? get _app => _credentials == null
      ? _unpaired
      : _sessions.of(_credentials!.pcSignPubHex);

  /// 池子里所有活着的模型（**含没配对那个**）：前后台态要广播给每一台。
  ///
  /// 池子空着时自然是空的 —— 那一次无常可报（客户端自己的初相就是前台，
  /// 而移动端冷启动必然在前台），不是兜底。
  Iterable<AppModel> get _liveApps => <AppModel>[..._sessions.live, ?_unpaired];

  bool _booting = true;
  String? _bootError;

  /// **已配对的电脑**（凭据层的派生读：`PairingStore.hosts()`）。
  ///
  /// 不另存"电脑清单"：槽本身就是那份事实，这里只是它的一份**会过期的缓存**
  /// （配对成功 / 切换之后重读一次）。台数只用来决定"要不要给切换入口"。
  List<PairedHost> _pairedHosts = const <PairedHost>[];

  /// 刚切走的那一台（`hostId`）：给「切回上一台」那一键。
  ///
  /// 切换**失败不回滚**（方案决策 6：回滚会让人以为切成功了），
  /// 所以"回去"只能是用户点一下这个显式出口。
  String? _previousHostId;

  /// 抽屉搜索框里当前的查询（空 = 不过滤）。
  ///
  /// 2026-10-27 之前 `SessionDrawer.onSearch` **没人传**：搜索框能打字、但
  /// 一行都不筛（死控件）。过滤放在装配层，是因为"哪些会话算可见"本来就在这里
  /// 算（`sessionVisible` + 分桶），多一处过滤就是第二份真值。
  String _drawerQuery = '';

  /// 点了「展开其余 N 个会话」的组（键同抽屉的 [SessionDrawer.groupKeyOf]）。
  ///
  /// **不落盘**：它是"这次打开抽屉想多看几条"的临时意图，与"这一组折叠/展开"
  /// 那种跨重启记忆（`host.drawer_expansion`）不是一回事。
  final Set<String> _revealedGroups = <String>{};

  /// 主题真值（三档 + 当下亮暗）。
  ///
  /// 2026-10-19 加浅色套时引入：DSH 的 `design-platform.css` 一上来就有
  /// 两套（浅色是 `:root`、深色是覆盖块），我们原先只落了深色。
  /// 它是 `ChangeNotifier`，亮暗变化时 `build` 里读它决定 `MaterialApp.themeMode`。
  final ThemeController _theme = ThemeController.restore(
    null,
    systemBrightness: PlatformDispatcher.instance.platformBrightness,
  );

  /// 当前的壁纸图（`null` = 没设）。
  ///
  /// **真值是磁盘上那张图**（`platform/wallpaper_store.dart`）：这里只是它的一份
  /// 已加载副本。放 State 而不是 `AppModel`：它属于"外观"，与连接/会话无关，
  /// 变更频率也是人手级。
  ///
  /// 存 `ImageProvider` 而不是 `File`：`ui/` 不许 import `dart:io`，
  /// "图从哪来"是装配层的事。
  ImageProvider? _wallpaper;

  /// 壁纸文件的读写口（App 私有目录）。
  static const WallpaperStore _wallpapers = WallpaperStore();

  /// 是否停在配对页（用户主动进来的，不是"没配对就挡在这里"）。
  bool _pairing = false;

  /// 配对页顶部横幅的一句话（**为什么会被送到这一页**）；主动进来时为 `null`。
  String? _pairingNotice;

  /// 前后台态的上报者（契约 §2.2、§9）：**唯一的**那个观察者。
  ///
  /// 它只把 Flutter 的态翻成"前台/后台"，扇出在 [_onAppLifecycle] ——
  /// 一台手机可能同时连着几台电脑，每台都要知道（判据仍只有 `isForeground` 一处）。
  late final AppStateReporter _reporter = AppStateReporter(_onAppLifecycle);

  /// 前后台态变了：**每台都收**。
  ///
  /// 池化之后"当前可见"只是其中一台，而通知、保活与连接三件都按这个态算：
  /// 只报可见那台的话，后台里其它台会一直以为自己是前台（心跳照走、长连接不退），
  /// 它们的提醒判据也会停在旧值上。
  void _onAppLifecycle(bool foreground) {
    final live = _liveApps.toList();
    for (final app in live) {
      app.setAppForeground(foreground);
      // 报给连接层的态：保活生效时后台也照报 `foreground`
      // （判据在 `AppModel.connectionForeground`，这里只转达）。
      app.reportToClient(foreground);
    }
    if (foreground) {
      // 回到前台时**对齐一次远端状态**（2026-10-31 真机：Web 改了模型，手机还显示旧的）。
      // 刷新哪些快照由登记表的 `appResume` 列决定，这里不点菜。
      for (final app in live) {
        unawaited(app.refreshHostStateOnResume());
      }
    } else {
      // 退到后台就把在途草稿写下去：Android 可能随时杀进程，
      // 而防抖窗口（300ms）内的最后几个字不该因此丢（设计 §2.4 的代价收窄）。
      for (final app in live) {
        unawaited(app.flushDrafts());
      }
    }
  }

  /// 连接终态失败的恢复编排（议题 2 的 `ClientAction` 唯一执行处）。
  ///
  /// 三个缝都指向本 State：清凭据 = `pairingStore.clear()`，回配对页 =
  /// [_enterPairing]，上报 = [_reportConnectionDefect]。手动"重新配对"
  /// （议题 3，用户点）与自动"身份被拒"（议题 2，连接层呈递）都经它，
  /// 收敛到同一个动作 —— 别处不再各自判 `notPaired`。
  late final ConnectionRecovery _recovery;

  @override
  void initState() {
    super.initState();
    _recovery = ConnectionRecovery(
      // 只清当前电脑；旧定位信息由同一PairingStore先持久记录，再清秘密。
      clearCredentials: pairingStore.clear,
      openPairing: _enterPairing,
      report: _reportConnectionDefect,
    );
    WidgetsBinding.instance.addObserver(_reporter);
    // **主题恢复必须在 `_boot` 之后**：它要从 `AppModel` 读偏好，
    // 而 `_app` 是 `_boot()` 建的。两条 `unawaited` 并行跑的话，
    // 主题恢复会读到 null（`_readPreference` 在 `_app == null` 时返回 null）
    // —— 于是用户选过的主题每次重启都被打回"跟随系统"（2026-10-19 真机复现）。
    unawaited(_bootWithError());
  }

  Future<void> _bootWithError() async {
    if (mounted) {
      setState(() {
        _booting = true;
        _bootError = null;
      });
    }
    try {
      await _boot();
      await _restoreAppearance();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _booting = false;
        _bootError = '读取本机配对或启动失败：$error';
      });
    }
  }

  /// 读回**外观**偏好（主题三档 / 透明度 / 壁纸）并落到界面层。
  ///
  /// **失败不影响启动**：这三件都是装饰，拿不到就按默认走。这一点与
  /// "连接/配对必须如实报错"不同 —— 后者拿不到用户就用不了 App。
  ///
  /// 2026-10-31 从 `_restoreTheme` 扩成外观三件：壁纸与透明度必须与主题
  /// 在同一处恢复，否则首帧会是"主题对了、背景还没"的半成品。
  Future<void> _restoreAppearance() async {
    String? stored;
    try {
      stored = await _readPreference(kThemeModeKey);
    } catch (_) {
      // 偏好读不到（库还没开 / 盘坏了）：主题按默认走 —— 但**不 return**，
      // 壁纸与透明度还要恢复（它们不依赖这次读）。
      stored = null;
    }
    if (!mounted) return;
    final restored = ThemeController.restore(
      stored,
      systemBrightness: PlatformDispatcher.instance.platformBrightness,
    );
    _theme.setMode(restored.mode);
    _theme.setTransparency(
      clampTransparency(_app?.uiState?.transparency ?? kTransparencyOpaque),
    );
    final wallpaper = await _wallpapers.load();
    if (!mounted) return;
    setState(
      () => _wallpaper = wallpaper == null ? null : MemoryImage(wallpaper),
    );
  }

  /// 换透明度并落盘。
  ///
  /// 与 [setThemeMode] 同一条：**落盘失败不撤回内存里的选择** ——
  /// 用户已经看到界面变了，撤回来只会更错；下次启动会读回旧值。
  Future<void> setTransparency(int percent) async {
    final next = clampTransparency(percent);
    final before = _theme.transparency;
    _theme.setTransparency(next);
    if (next == before) return;
    try {
      await _app?.uiState?.setTransparency(next);
    } catch (_) {
      // 同上：不撤回。
    }
  }

  /// 从相册挑一张图做壁纸（另存一份到 App 私有目录，**不引用相册路径**）。
  ///
  /// Note: 壁纸与透明度整套的取舍见
  /// `.agents/notes/implemented/2026-10-31-wallpaper-and-surface-alpha.md`。
  /// 这里多做两件事的理由:① 落盘前真解码一次（坏图不写）；② 设完时若透明度还是
  /// `0`（表面实心 = 壁纸被整张盖住），给一个看得见的初始值 `kTransparencyOnWallpaper`
  /// —— 只当初始值，用户随时能调回 0。
  Future<void> _pickWallpaper() async {
    final result = await pickPhoto(source: PhotoSource.gallery);
    if (!mounted) return;
    switch (result) {
      case PhotoPicked():
        break;
      case PhotoPickCancelled():
        return;
      case PhotoPickUnavailable(:final reason):
        DshToast.show(
          _navContext,
          '这个平台没有接选图通道：$reason',
          kind: DshToastKind.error,
        );
        return;
      case PhotoPickUnsupportedType(:final mediaType):
        DshToast.show(
          _navContext,
          '这张图的格式不支持（$mediaType）',
          kind: DshToastKind.error,
        );
        return;
      case PhotoPickTooLarge(:final byteCount):
        DshToast.show(
          _navContext,
          '这张图太大了（$byteCount 字节），换一张小点的',
          kind: DshToastKind.error,
        );
        return;
      case PhotoPickPermissionDenied(:final reason):
        DshToast.show(_navContext, '没有相册权限：$reason', kind: DshToastKind.error);
        return;
      case PhotoPickFailed(:final reason):
        DshToast.show(_navContext, '选图失败：$reason', kind: DshToastKind.error);
        return;
    }
    // 其余分支都在上面 `return` 了，sealed 类的穷尽性让 `result` 在这里已被收窄。
    final picked = result;
    final Uint8List bytes;
    try {
      bytes = base64Decode(picked.data);
    } on FormatException catch (error) {
      // 原生说拿到了、但给的字节不是合法 base64 —— 如实报，不写一张坏图下去。
      DshToast.show(_navContext, '这张图读不出来：$error', kind: DshToastKind.error);
      return;
    }
    // **落盘前先真解码一次**：坏图不写进壁纸位置，否则壁纸层只能一直退到底色，
    // 而用户以为"设了"。这里失败是可解释的错，报出来。
    if (!mounted) return;
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      frame.image.dispose();
      codec.dispose();
    } catch (error) {
      if (!mounted) return;
      DshToast.show(_navContext, '这张图解码失败：$error', kind: DshToastKind.error);
      return;
    }
    await _wallpapers.save(bytes);
    if (!mounted) return;
    // `MemoryImage` 的缓存键是"这堆字节的散列"，所以换了图一定换得出新图。
    setState(() => _wallpaper = MemoryImage(bytes));
    // **透明度还是 0 = 表面实心，壁纸整张被盖住**（设了看着像没反应）。
    // 给一个看得见的初始值；它只是起点，调回 0 也完全允许。
    if (isTransparencyOpaque(_theme.transparency)) {
      await setTransparency(kTransparencyOnWallpaper);
    }
    if (!mounted) return;
    DshToast.show(_navContext, '背景已设置');
  }

  /// 去掉壁纸（文件删掉 = 没有壁纸，没有第二个键要改）。
  Future<void> _clearWallpaper() async {
    await _wallpapers.clear();
    if (!mounted) return;
    setState(() => _wallpaper = null);
  }

  /// 读一个字符串偏好（`meta` 表）。
  ///
  /// 缝由装配点给（[AppModel] 持着库），这一层不认识 sqflite。
  Future<String?> _readPreference(String key) async {
    final app = _app;
    if (app == null) return null;
    return app.readPreference(key);
  }

  /// 换主题模式并落盘。
  ///
  /// 设置页的那一行调它。**落盘失败不撤回内存里的选择** ——
  /// 用户已经看到界面变了，撤回来只会更错；而下次启动会读回旧值，
  /// 那时它自己会再变一次。
  Future<void> setThemeMode(DshThemeMode mode) async {
    _theme.setMode(
      mode,
      systemBrightness: PlatformDispatcher.instance.platformBrightness,
    );
    try {
      await _app?.writePreference(kThemeModeKey, mode.wire);
    } catch (_) {
      // 同上：不撤回。
    }
  }

  /// 系统亮暗变了（"跟随系统"档下要跟着变；显式选了浅/深时忽略）。
  ///
  /// 挂在 [WidgetsBindingObserver] 的 `didChangePlatformBrightness` 上 ——
  /// 官方给这条路的入口（`packages/flutter/lib/src/widgets/binding.dart:346`）。
  /// **它不带参数**，所以新的亮暗要从 `PlatformDispatcher` 自己读
  /// （`binding.dart:341-345` 的注释说明了这一点）。
  @override
  void didChangePlatformBrightness() {
    super.didChangePlatformBrightness();
    _theme.onSystemBrightness(PlatformDispatcher.instance.platformBrightness);
  }

  /// 回到前台时**对齐一次远端状态**（2026-10-31 真机：Web 改了模型，手机还显示旧的）。
  ///
  /// 电脑侧改了东西会来 `host` 帧（契约 §5.9），所以正常情况下抬眼看手机的那一刻
  /// 已经是对的；这一条是**漏收兜底**（后台被杀、通知在断连窗口里丢了）。
  /// 刷新哪些快照由登记表的 `appResume` 列决定，这里不点菜 —— 界面层与数据层
  /// 各写一份"回前台要拉什么"就是两处会漂的判据；**每台各拉各的**（扇出在
  /// [_onAppLifecycle]）。
  Future<void> _boot() async {
    final saved = await pairingStore.load();
    final hosts = await pairingStore.hosts();
    if (!mounted) return;
    _pairedHosts = hosts;
    if (saved == null) {
      // **没配对也进主界面**。
      //
      // 早先的写法是"没配对就显示配对页"，而那让"这一版做出来是什么样"
      // 无法回答 —— 用户打开 App 只看得到一张配对表单，看不到任何界面。
      // 界面本来就该能看：它不依赖电脑，只依赖数据。
      //
      // 所以：没有凭据时**建一个不连的客户端**（`client` 存在但不 start），
      // 界面照常渲染（会话列表会是空的，能进各屏）。
      final app = await _assembleUnpaired();
      if (!mounted) return;
      // **首帧前**把设备本地 UI 状态读回来（字号/主题/密度/上次会话）：
      // 放在 `_booting = false` 之前，首帧就是正确的，不会先画默认值再跳。
      await app.loadUiState();
      if (!mounted) return;
      setState(() {
        _unpaired = app;
        _booting = false;
      });
      return;
    }
    final session = await _sessions.acquire(
      saved.pcSignPubHex,
      build: () => _assembleHost(saved),
    );
    if (!mounted) return;
    await session.app.loadUiState();
    if (!mounted) return;
    setState(() {
      _credentials = saved;
      _booting = false;
    });
    await session.app.start();
    // **启动时静默查一次更新**（结论落在设置页那一行；不弹窗、不打断）。
    // 与连接无关：没连上电脑也该知道自己是不是新版。
    unawaited(session.app.checkAppUpdate());
  }

  /// **装配某一台**（配对 / 启动 / 切换都走这里）。
  ///
  /// 只为一件事存在：把"这一台可不可见"这根晚绑定的线接上 —— 它在
  /// `_assemble` 里无处可取（那是顶层函数，不认识"当前是哪台"）。
  Future<AppModel> _assembleHost(PairedCredentials credentials) => _assemble(
    widget.services,
    credentials,
    onConnectionTerminated: _recovery.onTerminated,
    visibleOf: () => _credentials?.pcSignPubHex == credentials.pcSignPubHex,
  );

  /// 装配"没配对"那个模型（它可见当且仅当没有凭据）。
  Future<AppModel> _assembleUnpaired() => _assembleWithoutCredentials(
    widget.services,
    onConnectionTerminated: _recovery.onTerminated,
    visibleOf: () => _credentials == null,
  );

  /// 进配对页（**用户主动**：`没配对`时的入口按钮，或设置里"重新配对"）。
  ///
  /// 主动进来时**没有"为什么"**，所以把横幅清掉 —— 留着上一次的原因会让人
  /// 以为"我刚又被拒了一次"。
  void _openPairing() {
    // 直接进配对页（凭据还在）：现算旧配对标识。被清掉之后进来的走快照。
    setState(() {
      _pairing = true;
      _pairingNotice = null;
    });
  }

  void _closePairing() => setState(() => _pairing = false);

  Future<void> _onPaired(PairingResult result) async {
    // **进这一趟之前是哪台**：在第一个 `await` 之前取。
    // 「添加电脑」走完要能一步切回原来那台（`_switchBackTarget`），而这个指针
    // 平时只由 `_switchTo` 记 —— 新增这一路不是"切换"，不在这里补就永远没有
    // 「切回上一台」那一行。
    final previousHost = _credentials?.pcSignPubHex;
    // 端点表的种子：**局域网直连在前、中转在后**（`core/pairing.dart` 的
    // `pairingEndpoints` —— 那里有单测，这里只负责落盘）。
    //
    // 为什么直连必须种下来：这次配对要么就是走它成功的，要么至少是电脑侧当场报得出来的
    // 地址。不种的话，关掉中转之后第一次连会"没有端点可拨" —— 而"之后纯局域网可用"
    // 正是这次配对的目的（老载荷没有 `lan`，那就只有中转那一条）。
    //
    // **种子上就盖归属**（`hostId` = 配对钉死的电脑公钥）：端点的身份是
    // `hostId|url`（`core/endpoint.dart` 的 `endpointIdOf`），不带归属的话
    // 连接器第一次自报同一条地址会认不出"这是同一条"而追加出重复项。
    final endpoints = pairingEndpoints(result.offer);
    final credentials = PairedCredentials(
      relayUrl: result.offer.relayUrl,
      endpoints: endpoints,
      pcSignPubHex: result.offer.pcSignPubHex,
      pcDhPubHex: result.offer.pcDhPubHex,
      pairingId: result.pairingId,
      masterSeedHex: result.masterSeedHex,
      devSignPubHex: result.devSignPubHex,
      devDhPubHex: result.devDhPubHex,
      // 这两个是**长期凭据**（之后每次重连换票用它；配对码已经用掉了）。
      deviceToken: result.deviceToken,
      refreshToken: result.refreshToken,
      pcId: result.pcId,
      devId: result.devId,
    );
    await pairingStore.save(credentials);
    // **配对页的确认卡就是"公网明文"的同意书**：那一步把中转地址与电脑身份
    // 摆给用户看，并（地址是公网 `ws://` 时）明写"元数据可见，点确认即接受"。
    // 这里把这次同意落成用户级偏好 —— 否则配对成功之后，每一次换票都会被
    // 地址边界拒（症状是"配上了、一直连不上"）。
    final relayUri = Uri.tryParse(result.offer.relayUrl);
    if (relayUri != null &&
        relayUri.scheme == 'ws' &&
        !isPrivateOrLoopback(relayUri.host)) {
      await _app?.setAllowPlaintextPublic(true);
    }
    // 配对可能新增了一台（也可能是替换同一台的行）：列表重读一次。
    final hosts = await pairingStore.hosts();
    if (!mounted) return;
    // **重新配对 = 换掉这一台**：旧模型手里是旧 token（设备行已被替换），
    // 复用它等于拿作废的凭据去连 —— 症状是"配上了、一直连不上"。
    // 换的是**同一台**的槽，别的电脑的模型不受影响（池子里各占一格）。
    final app = await _sessions.replace(
      credentials.pcSignPubHex,
      build: () => _assembleHost(credentials),
    );
    if (!mounted) return;
    await app.loadUiState();
    if (!mounted) return;
    // **这里不清 `host.*`**。`host.<hostId>.*` 已经按电脑分桶：同一台电脑重配
    // 之后那一段仍然属于它（会话/草稿不该因为换了一次身份就丢），换了另一台
    // 电脑则读到的是另一个桶。"忘掉这一台"是用户动作（`clearHostUiState`），
    // 不是"每次配对成功"的副作用 —— 否则切走再切回永远看不到上次的草稿。
    // 取舍与准入门槛见
    // `.agents/notes/implemented/2026-10-30-endpoint-and-ui-state-host-scoping.md`。
    setState(() {
      _credentials = credentials;
      _pairing = false;
      _pairedHosts = hosts;
      // 换了一台才记"上一台"（同一台重新配对时它等于当前，`_switchBackTarget`
      // 自己会滤掉；不写这一条是为了别把更早的那次指针冲掉）。
      if (previousHost != null && previousHost != credentials.pcSignPubHex) {
        _previousHostId = previousHost;
      }
    });
    // 下一次重新配对要报**新**的 pairingId（旧的那一行已经被替换掉了）。
    await app.start();
  }

  /// **切换电脑**（一台手机配多台电脑）：换凭据槽 + 换可见指针。
  ///
  /// ## 池化之后，"切换"不再是"重新装配"
  ///
  /// 每台在池子里各有一份 `AppModel`（`data/host_sessions.dart`）：
  /// 切过去只是把它变成**当前可见的那个**，切走的那台**不 dispose、不重启** ——
  /// 它的连接、订阅与界面缓存都留着，切回来立刻就是原样（不必重新拨号、重刷信息流）。
  /// 两台同时在网是正常状态：电脑侧"在服务的设备"那条判据本来就不限台数。
  ///
  /// ## 三条已定案的边界（方案决策 6）
  ///
  /// 1. **立刻生效、不回滚**：`active` 与 `_credentials` 在这次调用里就换了，
  ///    界面只会显示目标那台的数据。失败停在它的"未连接（原因）"，
  ///    **不回到上一台** —— 回滚会让人以为切成功了。
  /// 2. **先装配、后改 `active`**：装配是本地动作（开库 + 派生身份），失败时
  ///    `active` 还指着上一台 —— 下一次启动仍然起得来。
  /// 3. **绝不自动挑一台 / 不自动抢占**：这是用户点的；失败只给「重试连接」与
  ///    「切回上一台」两个显式出口。
  Future<void> _switchTo(String hostId) async {
    if (!mounted) return;
    if (_credentials?.pcSignPubHex == hostId) {
      // 点的是同一台：等同于"立刻重连一次"（手动动作，不清凭据）。
      await _app?.client.reconnect();
      return;
    }
    final next = await pairingStore.load(hostId: hostId);
    if (next == null) {
      // 槽不完整（半份凭据 / 被别处删了）：停在原地并说明。
      _reportConnectionDefect(
        const ProtocolException(ErrorCode.internal, '切换电脑失败：这台电脑的配对凭据不完整'),
      );
      return;
    }
    final previous = _credentials?.pcSignPubHex;
    // 池子里有就复用（**不 restart**）；没有才装配。
    final session = await _sessions.acquire(
      hostId,
      build: () => _assembleHost(next),
    );
    if (!mounted) return;
    // 只有新装配的要读回本地 UI 状态（首帧前）；已经在池子里的那份早读过了，
    // 再读一次就是拿盘上的值覆盖用户这期间改过的界面状态。
    if (session.created) await session.app.loadUiState();
    if (!mounted) return;
    try {
      // **换凭据槽**：`active` 指向新那台（槽本身早就写全了，这里只改指针）。
      await pairingStore.activate(hostId);
    } catch (error) {
      // 切不过去就停在原地：不动 `active`、不动 `_credentials`。
      // 这不是"回滚"，是"压根没切"（`active` 还没变过）。
      // 只丢掉**这次新建**的那份；复用的那份是别人正在用的，不能拆。
      if (session.created) _sessions.forget(hostId);
      _reportConnectionDefect(
        ProtocolException(ErrorCode.internal, '切换电脑失败：$error'),
      );
      return;
    }
    setState(() {
      _credentials = next;
      _previousHostId = previous;
    });
    if (session.created) await session.app.start();
  }

  /// 打开电脑列表并切过去（连接 sheet 的「切换电脑」）。
  Future<void> _openHostPicker() async {
    if (!mounted) return;
    final hosts = await pairingStore.hosts();
    if (!mounted) return;
    setState(() => _pairedHosts = hosts);
    final hostId = await pickPairedHost(
      _navContext,
      hosts: hosts,
      currentHostId: _credentials?.pcSignPubHex,
    );
    if (hostId == null) return;
    await _switchTo(hostId);
  }

  /// 「切回上一台」的那个 `hostId`（没有就 `null`）。
  String? get _switchBackTarget {
    final previous = _previousHostId;
    if (previous == null || previous.isEmpty) return null;
    if (previous == _credentials?.pcSignPubHex) return null;
    return previous;
  }

  /// 一台已配对电脑的展示名（读不到名字就用短码）。
  String _hostLabelOf(String hostId) {
    for (final host in _pairedHosts) {
      if (host.hostId == hostId) return host.label;
    }
    return PairedHost(hostId: hostId).label;
  }

  /// 连接 sheet 的「切换电脑 / 切回上一台」那一组缝（没配对时 `null`）。
  HostSwitchSeam? get _hostSwitchSeam {
    final current = _credentials?.pcSignPubHex;
    if (current == null) return null;
    final back = _switchBackTarget;
    return (
      otherHostCount: _pairedHosts
          .where((host) => host.hostId != current)
          .length,
      onSwitch: () => unawaited(_openHostPicker()),
      onSwitchBack: back == null ? null : () => unawaited(_switchTo(back)),
      switchBackLabel: back == null ? null : _hostLabelOf(back),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(_reporter);
    // app 走了：池子里每一台各自收（socket、订阅、它贴过的通知），
    // 没配对那个也收，最后才轮到 app 级的端口与服务。
    _sessions.disposeAll();
    _unpaired?.dispose();
    _unpaired = null;
    // **端口由 app 关**（`data/app_services.dart`）：模型撤通知、报"不再需要保活"，
    // 但不关端口 —— 关掉等于让还活着的那台电脑一起收不到通知（池化之后就是那样）。
    // 顺序：先让模型收尾，再注销通道处理器。
    unawaited(widget.services.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // **主题变化要重建整棵树**：`MaterialApp.themeMode` 在这一层读，
    // 而控制器是 `ChangeNotifier` —— `ListenableBuilder` 是官方给的缝
    // （`packages/flutter/lib/src/widgets/framework.dart`）。
    return ListenableBuilder(
      listenable: _theme,
      builder: (context, _) => MaterialApp(
        // 任务切换器里显示的名字。与安卓 `android:label`、iOS
        // `CFBundleDisplayName` 同一处口径（用户 2026-10-23 指定）；
        // 抽屉头部、会话里助手说话者的名字读的是同一个常量。
        title: kAppName,
        debugShowCheckedModeBanner: false,
        // **主题跟着 ThemeController 换**（2026-10-19：加浅色套）。
        //
        // `theme` / `darkTheme` 两个都给，而 `themeMode` 由控制器决定：
        // Flutter 的 `MaterialApp.themeMode` 正好是三档
        // （`ThemeMode.system` / `light` / `dark`，`material/app.dart`），
        // 与 DSH 的三档一一对应，不需要自己写分派。
        //
        // **两个 theme 都必须挂色板扩展**（`DshColorTokens`）：UI 经
        // `context.dshColors` 读当下那一套，而它挂在 ThemeData 上 ——
        // 只给一个 theme 挂扩展的话，另一个亮暗下会读到 null 退深色。
        // **透明度一起给**：表面色降到半透明壁纸才透得出来；两套都给同一个值，
        // 否则切换亮暗时背景会忽然变实。
        theme: DshTheme.light(
          surfaceAlpha: surfaceAlphaOf(_theme.transparency),
        ),
        darkTheme: DshTheme.dark(
          surfaceAlpha: surfaceAlphaOf(_theme.transparency),
        ),
        themeMode: switch (_theme.mode) {
          DshThemeMode.system => ThemeMode.system,
          DshThemeMode.light => ThemeMode.light,
          DshThemeMode.dark => ThemeMode.dark,
        },
        navigatorKey: navigatorKey,
        // **系统栏（状态栏 / 导航栏）跟主题走**（2026-10-20）。
        //
        // 用户反馈："背景是不是不是全屏的？下面有一块都没覆盖"。
        // 实测（真机 1080×2400，深色主题，`x=30` 竖向扫描）：页面是
        // `#151517` 一直到 `y=2341`，但从 **`y=2342` 到屏幕底**是 `#19191A` ——
        // 约 19dp 的一整条，颜色与页面底不同。那不是我们的组件画的：
        // 我们的 `Scaffold.backgroundColor` 就是 `c.bgBase`。
        //
        // 根因（**照 SDK 文档，不是猜**）：
        // 1. `SystemUiMode` 的枚举注释写明 —— "If your app targets Android SDK 16
        //    (API 36) or later, then the Android system will ignore this value"；
        //    本机是 API 36、`targetSdk` 也是 36（`adb shell getprop
        //    ro.build.version.sdk` = 36），所以 `SystemUiMode` 那条路已经无效。
        // 2. `SystemUiMode.edgeToEdge` 的注释写明系统栏**永久显示在应用之上**，
        //    并指到 `SystemUiOverlayStyle`："can be used to configure transparent
        //    status and navigation bars with or without a contrast scrim"。
        // ⇒ 唯一有效的杠杆是 `SystemUiOverlayStyle`：把两条栏都设成**透明**，
        //    系统就不再在那块画自己的底色，我们自己的 `#151517` 直接透出来；
        //    图标亮暗跟随主题，浅色主题下才看得见。
        //
        // 用 `AnnotatedRegion` 而不是 `SystemChrome.setSystemUIOverlayStyle`：
        // 前者是**声明式**的（随路由/主题生效），后者是命令式的全局副作用，
        // 在主题热切换时会与真实状态漂移。
        builder: (context, child) {
          final dark = Theme.of(context).brightness == Brightness.dark;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: dark
                  ? Brightness.light
                  : Brightness.dark,
              // iOS 的状态栏亮度语义务与 Android 相反（SDK 的
              // `statusBarBrightness` 注释），所以按平台给。
              statusBarBrightness: dark ? Brightness.dark : Brightness.light,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarDividerColor: Colors.transparent,
              systemNavigationBarIconBrightness: dark
                  ? Brightness.light
                  : Brightness.dark,
            ),
            // **壁纸垫在最底下**（壁纸 → 全部界面；图上不叠任何遮罩）。
            // 放在 `builder` 里而不是每个页面里：所有路由与 sheet 都在它上面，
            // 换壁纸只需要这一处。
            child: DshWallpaperLayer(
              wallpaper: _wallpaper,
              child: _uiScaled(
                DshShimmerHost(child: child ?? const SizedBox.shrink()),
              ),
            ),
          );
        },
        home: _body(),
      ),
    );
  }

  /// 把「界面字号」乘进 `MediaQuery.textScaler`（**两层**：系统 × App）。
  ///
  /// ## 为什么是这一条路
  ///
  /// 手机上字号本来就是两层的：系统字号（Android 的字体大小 / iOS Dynamic Type，
  /// Flutter 通过 `MediaQuery.textScaler` 递进来）与 App 内档位。主流 App 都是
  /// **两层相乘**，不是二选一。`TextScaler.linear(f)` 会把**所有** `fontSize`
  /// 等比放大 —— 包括 chrome 与 caption，且**不改变任何对比关系**
  /// （11/14 还是 11/14）。这正是"全局"，也不会出现"内容与 chrome 差一倍"。
  ///
  /// 整体再 `clamp(0.85, 2.0)`：下限防止系统把字缩到看不清；上限 2.0 是实测
  /// 还能用的那条线（系统 2.0 无溢出，只是挤；见
  /// `shots-2026-10-22/font-f-2.0-home.png`）。
  ///
  /// **只重建这一层**：`child` 当 `ListenableBuilder` 的 `child` 传进去（同一个实例），
  /// `AppModel` 的每次通知不会重建整棵树；字号真的变了才重建依赖它的文字。
  Widget _uiScaled(Widget child) {
    final app = _app;
    if (app == null) return child;
    return ListenableBuilder(
      listenable: app,
      child: child,
      builder: (context, child) {
        final platform = MediaQuery.textScalerOf(context);
        final combined = TextScaler.linear(
          platform.scale(1.0) * app.uiScale,
        ).clamp(minScaleFactor: 0.85, maxScaleFactor: 2.0);
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: combined),
          child: child!,
        );
      },
    );
  }

  /// 全局导航键。
  /// **为什么必须有它**：State 自己的 `context` 在 `MaterialApp` **之上**，
  /// 它的祖先里没有 Navigator / ScaffoldMessenger（那两个都由 MaterialApp 在
  /// **内部**创建）。所以拿 State 自带的 context 去调 `Navigator.of` 在真机上
  /// 必抛 `Navigator operation requested with a context that does not include
  /// a Navigator` —— 2026-10-16 真机实测：抽屉「归档」「设置」、抽屉连接行的
  /// sheet、「文件/自动化」的 toast、新建会话失败的提示，**全部一碰就抛**，
  /// 而 widget 测试里它们照过（测试宿主在 Navigator 之下）。所有跨屏导航与
  /// 提示统一走这个键，不再用 State 自带的 context。
  final navigatorKey = GlobalKey<NavigatorState>();

  /// sheet / SnackBar / 对话框的宿主要它：**必须在 Navigator 之下**。
  ///
  /// `navigatorKey.currentContext` 是 Navigator **自己**的 context（它的祖先里
  /// 没有 Navigator），`Navigator.of` 拿到它照抛（2026-10-16 真机实测第二轮：
  /// 连接 sheet 就是这么挂的）。overlay 的 context 是 Navigator 的子节点，
  /// `Navigator.of` / `ScaffoldMessenger.of` 都找得到 —— 这是用 GlobalKey 取
  /// "路由内 context"的标准做法。
  BuildContext get _navContext => navigatorKey.currentState!.overlay!.context;

  Widget _body() {
    if (_bootError != null) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_bootError!),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () => unawaited(_bootWithError()),
                    child: const Text('重试读取'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (_booting) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final app = _app;
    if (app == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    // 配对页是**用户主动进来的**（点"连电脑"），不是"没配对就挡在这里"。
    if (_pairing) {
      return PairingPage(
        onPaired: _onPaired,
        onCancel: _closePairing,
        // 两个缝在这里注入：UI 不认识 `package:http`，也不认识 WebSocket ——
        // 真实实现在 `platform/`，而"用哪个实现"只发生在装配点（本文件）。
        send: _httpSender,
        transportFor: _pairingTransport,
        // **明文分两档**（`core/endpoint.dart`）：非公网一律放行；公网明文由配对页
        // 的确认卡征得同意（那一步把电脑身份摆出来，地址是公网 `ws://` 时还会
        // 明写"元数据可见"）。同意记录在 `_onPaired` 里落成用户级偏好。
        allowInsecureLocal: true,
        allowInsecurePublic: true,
        // **为什么会被送到这一页**：常驻横幅（身份被拒 / 手动重配各一句话）。
        // 不用 SnackBar：它 4 秒就消失，而用户是被自动送到这里的。
        notice: _pairingNotice,
        // 旧配对标识（重新配对同一台电脑时电脑侧据此替换旧行）。
        loadDeviceCode: pairingStore.getOrCreateDeviceCode,
        previousPairingIdOf: (offer) => pairingStore.previousPairingIdFor(
          pcSignPubHex: offer.pcSignPubHex,
          pcId: offer.pcId,
        ),
        // 局域网地址的拨号顺序要用它（同一 /24 的先拨）；拿不到就是 null（不猜）。
        myIpv4: app.myLanIpv4,
        // 先试哪条路由设备级策略决定（与连接共用同一个设置）。
        prefer: app.routePolicy,
      );
    }
    // **抽屉必须跟着 `AppModel` 重建**。
    //
    // 这一层原先直接 `_drawerSections(app)` 取一次列表就完事 —— 而
    // `AppModel` 是 `ChangeNotifier`：会话列表、连接状态都靠 `notifyListeners()` 通知。
    // 不监听它就等于**列表永远停在首帧**：真实会话拉回来了，抽屉里却还是"还没有会话"。
    // **合并成每帧一次**（2026-10-31）：这一层一重建就要现算
    // `_drawerSections(app)`（过滤 + 分组 + 每行拼副标题），而抽屉即使没打开
    // 也在树里（SDK 的 `DrawerControllerState.build` 无条件构造 child，
    // `packages/flutter/lib/src/material/drawer.dart:711-745`）。
    // 流式输出一秒几十次通知，不合并就等于每秒重算几十遍。
    return FrameCoalescedBuilder(
      listenable: app,
      builder: (context, _) => ChatPage(
        key: _chatKey,
        app: app,
        paired: _credentials != null,
        onConnect: _openPairing,
        // 连接操作 sheet 的「重新配对」（清凭据、回配对页）与「断开连接」。
        // **断开只断链**：凭据留着，用户随时点「重新连接」回来 —— 清凭据是
        // 「重新配对」的事，一个动作不该顺手把配对抹了（误触代价太大）。
        onRePair: _repair,
        onDisconnect: () => unawaited(app.disconnectLink()),
        hostSwitch: _hostSwitchSeam,
        onOpenDrawer: () => _chatKey.currentState?.openDrawer(),
        onNewSession: _newSession,
        // 主界面上的内联会话列表：与抽屉走**同一条**通路（`openSession`），
        // 免得两处各写一份"点了之后怎么办"。
        onOpenSession: (session) => unawaited(app.openSession(session.sid)),
        drawer: SessionDrawer(
          sections: _drawerSections(app),
          connection: DrawerConnection(
            name: _credentials == null ? '未配对' : '我的电脑',
            detail: _credentials == null
                ? '还没连电脑 · 点这里去配对'
                : _connectionDetail(app.connection, app.activeEndpoint),
            platform: _credentials == null ? '' : 'DSH',
            online: app.connection == ConnectionStateView.serving,
          ),
          footItems: [
            // **文件**：工作区目录浏览 + 文本预览（`file.list` / `file.read`，
            // 契约 §5.7）。只做"看"—— 二进制由宿主拒，`readBytes` / `changes` 不接。
            DrawerFootItem(
              icon: 'folderClose',
              label: '文件',
              onTap: () => _openFiles(app),
            ),
            DrawerFootItem(
              icon: 'archive',
              label: '归档',
              onTap: () => unawaited(_openArchive()),
            ),
            // **用量**（2026-10-19 用户原话：「用量在侧滑窗口菜单单独页面啊，
            // 这不是显眼，因为这个挺常用的，你藏太深了」；次日又追一条
            // 「用量应该在设置前面吧？」）。
            //
            // 所以它是抽屉底栏的一枚、**排在设置之前**：常用功能不该埋在
            // 不常改的偏好后面。点开是独立一页（`ui/usage_page.dart`：
            // 总量 + 按项目 + 按会话）。
            DrawerFootItem(
              icon: 'gauge',
              label: '用量',
              onTap: () => _openUsage(app),
            ),
            // **插件**（清单 + 行级启停，契约 §5.7）。排在设置之前：它答的是
            // "这台电脑上装了什么"，比偏好更常被点开；安装 / 卸载 / 升级不在这里
            // （改的是 profile 的依赖与锁文件，手机上做不了）。
            DrawerFootItem(
              icon: 'cordisPlugin',
              label: '插件',
              onTap: () => _openPlugins(app),
            ),
            DrawerFootItem(
              icon: 'settings',
              label: '设置',
              onTap: () => _openSettings(app),
            ),
          ],
          onNewSession: _newSession,
          // 折叠态**不属于抽屉 widget**：关一次抽屉/重启都要还在，
          // 而键是工作区身份（`ui/session_drawer.dart` 的注释与
          // `ui_state_test` 各钉一条）。
          expandedOf: app.drawerExpandedOf,
          onExpandedChanged: (groupKey, expanded) =>
              unawaited(app.setWorkspaceExpanded(groupKey, expanded)),
          // 搜索框（2026-10-27 之前这个回调没人传 —— 打字完全没反应）：
          // 过滤在装配层，与"哪些会话可见"用同一份可见集。
          onSearch: (value) {
            if (value == _drawerQuery) return;
            setState(() => _drawerQuery = value);
            // **搜索是全量动作**：过滤在本层按 `app.sessions` 做，而分页之后它只是
            // 已加载的一段 —— 只在 50 行里搜会把后面的会话判成"不存在"
            //（见 `AppModel.ensureFullSessionRows` 的四条判据）。
            if (value.trim().isNotEmpty && app.hasMoreSessions) {
              unawaited(app.ensureFullSessionRows());
            }
          },
          // 「展开其余 N 个会话」：这一组不再按 watermark 裁（只活这次抽屉）。
          onRevealMore: (section) =>
              setState(() => _revealedGroups.add(SessionDrawer.keyOf(section))),
          // 分页：抽屉与首页看的是同一份 `app.sessions`，两处都能往下翻
          //（契约 §5.7 的 `hasMore`；一页多少行见 `data/app_model.dart` 的 `kSessionRowPageSize`）。
          hasMore: app.hasMoreSessions,
          onLoadMore: app.hasMoreSessions
              ? () => unawaited(app.loadMoreSessionRows())
              : null,
          onOpenSession: (session) {
            _closeDrawer();
            unawaited(app.openSession(session.sid));
          },
          // 行动作（长按菜单）。`workspace.archive` 是 2026-10-16 接上的；
          // 置顶 / 重排是 2026-10-21 接的，三个都是 Web 侧栏已有的 Host 方法。
          onArchive: (session) => unawaited(_archiveFromDrawer(session)),
          onPin: (session) => unawaited(_pinFromDrawer(app, session, true)),
          onUnpin: (session) => unawaited(_pinFromDrawer(app, session, false)),
          onMove: (session, beforeSid) =>
              unawaited(_moveFromDrawer(app, session, beforeSid)),
          onMoveWorkspace: (workspaceId, beforeWorkspaceId) => unawaited(
            _moveWorkspaceFromDrawer(app, workspaceId, beforeWorkspaceId),
          ),
          // 工作区行的「＋」：在**这一组**里新建会话（与顶部那个全局新建是
          // 两条：那个落到"最近的工作区"，这条落到用户点的这一组）。
          onNewSessionInWorkspace: (workspaceId) =>
              unawaited(_newSessionInWorkspace(workspaceId)),
          onRenameWorkspace: (workspaceId, title) async {
            final ok = await app.renameWorkspace(workspaceId, title);
            // 失败要让用户看到**宿主的原话**：空标题是 `gateway/bad-request`、
            // 重名是 `workspace/name-conflict` —— 都在 `ERROR_TABLE` 里，
            // 所以 `_showActionFailure` 打出来的是可读的原因而不是 `internal`。
            if (!ok && mounted) _showActionFailure(app);
            return ok;
          },
          onDeleteWorkspace: (workspaceId) async {
            final ok = await app.deleteWorkspace(workspaceId);
            if (!ok && mounted) _showActionFailure(app);
            return ok;
          },
          // 点连接状态行 → 已配对时给"重新配对 / 断开"的选择，没配对上配对页。
          onClose: () {
            if (_credentials == null) {
              _closeDrawer();
              _openPairing();
              return;
            }
            unawaited(_showConnectionSheet());
          },
        ),
      ),
    );
  }

  /// 收起会话抽屉（没有被打开时是空操作）。
  ///
  /// **不用 `Navigator.maybePop()`**：它是 async，`await willPop()` 回来时如果栈顶
  /// 已经变了就整条放弃（`packages/flutter/lib/src/widgets/navigator.dart:5539,5547-5551`），
  /// 而"收抽屉 + 紧接 push"正是这个形状 —— 那句 `maybePop()` 因此静默失效，
  /// 从设置页返回时抽屉还开着。机制与完整时序见 `ChatPageState.closeDrawer`。
  void _closeDrawer() => _chatKey.currentState?.closeDrawer();

  /// 从抽屉里 push 一个全屏页（收抽屉 + 收输入法都在 `ChatPageState.openFromDrawer`）。
  void _openFromDrawer(WidgetBuilder builder) {
    final chat = _chatKey.currentState;
    if (chat == null) return;
    unawaited(chat.openFromDrawer(MaterialPageRoute<void>(builder: builder)));
  }

  /// 打开设置页（抽屉底栏「设置」）。
  ///
  /// **先收抽屉再 push**：全屏页盖着开着的抽屉会留下幽灵层（见 [_closeDrawer]）。
  /// 设置页有哪些行、哪些只读，见 `docs/subsystems/settings-and-versions.md`。
  void _openSettings(AppModel app) {
    // 输入法**不许**自己弹出来：从设置页 pop 回来时框架会把焦点还给输入栏
    // （`EditableText` 一拿回焦点就开输入连接）。开与关各收一次，见 `ui/input_focus.dart`。
    _openFromDrawer(
      (_) => SettingsPage(
        app: app,
        // **传控制器而不是当下的值**：设置页的两行（主题 / 透明度）改完要立刻
        // 显示新值，而"推过去的那份快照"在下次 push 之前不会更新（这个页面
        // 属于 Navigator 的栈，父层重建不会重建它）。
        theme: _theme,
        onThemeMode: setThemeMode,
        onTransparency: setTransparency,
        hasWallpaper: _wallpaper != null,
        onPickWallpaper: _pickWallpaper,
        onClearWallpaper: _clearWallpaper,
      ),
    );
  }

  /// 打开用量页（抽屉底栏「用量」）。
  ///
  /// **先收抽屉再 push**，与 `_openSettings` / `_openArchive` 同一条：
  /// 全屏页盖着开着的抽屉会留下幽灵层。
  ///
  /// 进页面前先拉一次：汇总是"此刻的总量"，随时在变，**不落盘不缓存**
  /// （`AppModel.refreshUsageSummary`）。
  void _openUsage(AppModel app) {
    // **不要在这里先拉再传快照**：`UsagePage` 不监听 `AppModel`，
    // 传进去的那一份永远是"拉之前"的 null（真机上就是永远的「还没有用量数据」）。
    // 拉与重画都在 `UsagePageHost` 里（它 `initState` 拉、`ListenableBuilder` 重画）。
    _openFromDrawer(
      (_) => UsagePageHost(
        app: app,
        // 用量页是**一条路由**，这里的"收"就是真的 pop 掉它 —— 与收抽屉不同，
        // 它压在上面且紧接着没有 push，`maybePop()` 在这里没有栈顶竞态。
        onOpenSession: (sid) {
          unawaited(navigatorKey.currentState?.maybePop());
          unawaited(app.openSession(sid));
        },
      ),
    );
  }

  /// 打开文件页（抽屉底栏「文件」）。
  ///
  /// **先收抽屉再 push**（与 `_openUsage` / `_openPlugins` 同一条）。
  /// 目录由 `FilesPageHost` 自己拉，且它要一个**当前会话**（scope 按 sessionId 解析）。
  void _openFiles(AppModel app) {
    _openFromDrawer((_) => FilesPageHost(app: app));
  }

  /// 打开插件页（抽屉底栏「插件」）。
  ///
  /// **先收抽屉再 push**（与 `_openUsage` / `_openSettings` 同一条：全屏页盖着
  /// 开着的抽屉会留下幽灵层）。清单由 `PluginsPageHost` 自己拉 —— 与用量页同一条
  /// 纪律：页面不接"push 之前"的快照，否则永远停在空态。
  void _openPlugins(AppModel app) {
    _openFromDrawer((_) => PluginsPageHost(app: app));
  }

  /// 打开归档列表（抽屉底栏「归档」）。
  ///
  /// 先收抽屉再弹 sheet —— 与 `_showConnectionSheet` 同一条：sheet 盖开着抽屉
  /// 会留下一个幽灵层（原型里那条 `closeLayer("sheet", true)` 的教训），
  /// 手机上则表现为"关掉 sheet 后抽屉还开着"。
  Future<void> _openArchive() async {
    final app = _app;
    if (app == null) return;
    _closeDrawer();
    // **归档列表要整表**：它按 `archivedSids` 去 `app.sessions` 里取行，
    // 而行可能落在已加载窗口之外 —— 不补全的话，归档过的会话会整条不见
    //（见 `AppModel.ensureFullSessionRows` 的四条判据）。
    if (app.hasMoreSessions) {
      await app.ensureFullSessionRows();
      if (!mounted) return;
    }
    await showArchiveSheet(
      _navContext,
      app: app,
      onUnarchive: (sid) => app.unarchiveSession(sid),
    );
  }

  /// 归档一个会话（抽屉行左滑的动作）。
  ///
  /// **"还在跑"不是错误**：会话有在跑的轮次 / 子智能体 / 后台任务时，
  /// 宿主回 `workspace/session-active`（`workspace-controller/src/commands.ts:172-178`）——
  /// 那是信息，不是故障。照 Web 的同一条（`ui-workspace/src/client/index.ts:190-208`）：
  /// 弹「停止并归档」确认，用户点了才带 `stopActivity` 重发。
  Future<void> _archiveFromDrawer(DrawerSession session) async {
    final app = _app;
    if (app == null) return;
    if (await app.archiveSession(session.sid)) return;
    if (!mounted) return;
    if (app.lastError?.code != ErrorCode.workspaceSessionActive) return;
    if (!await confirmStopAndArchive(_navContext, title: session.title)) return;
    if (!mounted) return;
    await app.archiveSession(session.sid, stopActivity: true);
  }

  /// 置顶 / 取消置顶（长按菜单）。失败照实说，不吞。
  Future<void> _pinFromDrawer(
    AppModel app,
    DrawerSession session,
    bool pinned,
  ) async {
    final ok = pinned
        ? await app.pinSession(session.sid)
        : await app.unpinSession(session.sid);
    if (!ok && mounted) _showActionFailure(app);
  }

  /// 组内上移 / 下移 / 拖动落点。[beforeSid] 由抽屉按**显示顺序**算好：
  /// `null` 是末尾（Host 的追加语义）。
  Future<void> _moveFromDrawer(
    AppModel app,
    DrawerSession session,
    String? beforeSid,
  ) async {
    final ok = await app.moveSession(session.sid, beforeSid: beforeSid);
    if (!ok && mounted) _showActionFailure(app);
  }

  /// 工作区排序（拖动项目头）。[beforeWorkspaceId] 为 `null` = 移到末尾。
  Future<void> _moveWorkspaceFromDrawer(
    AppModel app,
    String workspaceId,
    String? beforeWorkspaceId,
  ) async {
    final ok = await app.moveWorkspace(
      workspaceId,
      beforeWorkspaceId: beforeWorkspaceId,
    );
    if (!ok && mounted) _showActionFailure(app);
  }

  /// 行动作失败的原因（`AppModel.lastError` 的 code + message）。
  void _showActionFailure(AppModel app) {
    final error = app.lastError;
    DshToast.show(
      _navContext,
      error == null ? '操作失败' : '操作失败：${error.code.wire}：${error.message}',
      kind: DshToastKind.error,
    );
  }

  /// 抽屉连接行的详情（换设备 / 断开重配）。
  ///
  /// 它必须有：否则**配错了就出不来** —— 手机认的是配对那一刻的电脑公钥，
  /// 而重配对会换 `pairingId`（电脑侧记的是旧的那个）。没有这条出路时，
  /// 用户只能卸载重装。
  ///
  /// 复用 `ui/connection_actions_sheet.dart` 的同一形状（议题 3：三个入口
  /// 共用一个 sheet，不各画一份）。抽屉这条路保留，不影响既有用户。
  Future<void> _showConnectionSheet() async {
    _closeDrawer();
    final app = _app;
    if (app == null) return;
    await showConnectionActionsSheet(
      _navContext,
      // 「当前连接」块（连接方式选择器第 1 步）：走的哪条 + 为什么没走首选。
      // 与设置页顶部、聊天页顶栏入口同一块同一套说法（`connectionSummary`）。
      connection: connectionSummary(
        state: app.connection,
        active: app.activeEndpoint,
        endpoints: app.endpoints,
        attemptOf: app.attemptOf,
        hint: app.connectionHint,
        userDisconnected: app.userDisconnected,
      ),
      // **换电脑**（与聊天页顶栏那个 sheet 同一份缝）。
      hostSwitch: _hostSwitchSeam,
      // **添加电脑**：同一个 `_openPairing` —— 它只把配对页推到前面，**不动凭据**。
      // 没配对时不给这一行（那时"连电脑"就是它本身）。
      onAddHost: _credentials == null ? null : _openPairing,
      onRePair: _repair,
      // 连接方式（策略 + 地址）在同一页：与聊天页顶栏那个入口同一份实现。
      onOpenMode: () => unawaited(openConnectionModePage(_navContext, app)),
      routePolicyLabel: app.routePolicy.label,
      // 断开连接：**只断链，不动凭据**（清凭据是「重新配对」的事，藏在设置里）。
      onDisconnect: () => unawaited(app.disconnectLink()),
    );
  }

  /// 重新配对（换一台电脑）：清凭据 + 回配对页。
  ///
  /// 手动入口（连接操作 sheet 的"重新配对"）与自动入口（身份被拒，
  /// 经 `ConnectionRecovery.onTerminated`）都收敛到 `_recovery.repair()` ——
  /// 那是 `ClientAction.rePair` 的唯一执行处。
  void _repair() => unawaited(_recovery.repair());

  /// 身份被拒/重新配对后：换一个"没配对"的 AppModel + 进配对页 + 给一句话。
  ///
  /// `ConnectionRecovery.openPairing` 缝接到这里。旧客户端已终态停摆
  /// （换票被拒 → 不重连），后台换掉它；前台立刻进配对页。
  ///
  /// 那句话走**配对页顶部的常驻横幅**（`PairingPage.notice`）而不是 SnackBar：
  /// 用户是被自动送到这一页的，SnackBar 4 秒就没了，看到时已经不解释"为什么"。
  void _enterPairing(String message) {
    unawaited(_reassembleUnpaired());
    setState(() {
      _pairingNotice = message;
      _pairing = true;
    });
  }

  /// 如实上报一个连接层处理不了的终态错误（`ConnectionRecovery.report` 缝）。
  ///
  /// **不加静默兜底**：映射不到的动作照实显示，绝不"试试看继续重连"。
  void _reportConnectionDefect(ProtocolException error) {
    DshToast.show(
      _navContext,
      '连接失败：${error.code.wire}：${error.message}',
      kind: DshToastKind.error,
    );
  }

  /// 新建会话：**先复用现有的 blank，没有才建**（照 DSH 的 `reuseOrCreateBlank`）。
  ///
  /// `ui-sidebar/src/client/contract/slots.ts:119-121` 原话：
  /// "with a workspace, reuse-or-create its blank session and open it;
  ///  without one, inherit the current Session Workspace, then the recent
  ///  Workspace, or clear into the New Session pure view when none exist."
  ///
  /// 我们原先直接 `session.create` —— 每点一次「新建会话」就在电脑侧多一个
  /// 会话（用户反悔不發消息也留着）。2026-10-19 用户问「你这个新会话的逻辑
  /// 是啥样的？和 web 的逻辑一样吗？」才发现这条差异。
  ///
  /// **没配对时不做假动作**：直接提示去配对 —— 而不是造一个本地空会话
  ///（那会在抽屉里留下一个永远发不出消息的条目）。
  void _newSession() {
    _closeDrawer();
    if (_credentials == null) {
      _openPairing();
      return;
    }
    final app = _app;
    if (app == null) return;
    // 目标工作区照 DSH 的链（显式没有 → 当前会话工作区 → 最近工作区，
    // 见 `AppModel.defaultNewSessionWorkspaceId`）：
    // **不带 `workspaceId` 建的会话不会进任何工作区的账本**，于是它在抽屉里
    // 永远落在「未分组」（2026-10-22 真机反馈）。
    unawaited(
      _newSessionIn(app: app, workspaceId: app.defaultNewSessionWorkspaceId),
    );
  }

  /// 在工作区行的「＋」里新建：**落到用户点的那一组**。
  ///
  /// 与顶部那个全局新建共用 [_newSessionIn] —— 两条入口的差别只有"目标工作区
  /// 怎么定"，其余（复用 blank、在途合并、失败照实说）必须完全一致：
  /// 各写一份迟早有一边忘了复用 blank，于是每点一次电脑上就多一条空会话。
  Future<void> _newSessionInWorkspace(String workspaceId) async {
    _closeDrawer();
    if (_credentials == null) {
      _openPairing();
      return;
    }
    final app = _app;
    if (app == null) return;
    await _newSessionIn(app: app, workspaceId: workspaceId);
  }

  Future<void> _newSessionIn({
    required AppModel app,
    required String? workspaceId,
  }) async {
    // **在第一个 await 之前拿好 context**：`_navContext` 是个 getter，
    // 跨 await 再用会被 `use_build_context_synchronously` 拦（它没有错，
    // 只是读不出来"这个 context 属于本 State 的 Navigator 且一直活着"）。
    final navContext = _navContext;
    // ① 先复用**这个工作区里**现有的 blank（**不新建**）。
    final existing = await app.findBlankSession(workspaceId: workspaceId);
    if (existing != null) {
      await app.openSession(existing);
      return;
    }
    // ② 没有才建。建失败照实说，不吞。
    try {
      // **只说一次**：在途合并之后，连点几下也只会建一个（`AppModel.createSession`
      // 的 `connecting` 表）；没有这句时"半天没反应"会被读成"没点上"。
      if (navContext.mounted && !app.creatingNewSession) {
        DshToast.show(navContext, '正在新建会话…');
      }
      await app.createSession(workspaceId: workspaceId);
    } catch (error) {
      // **不借用 `_notYet`**：那是"这个功能还没做"，而这里是"电脑侧拒绝了"。
      // 两句话混在一起会让用户以为功能缺失（2026-11-08 顺带修）。
      if (navContext.mounted) {
        DshToast.show(navContext, '新建会话失败：$error', kind: DshToastKind.error);
      }
    }
  }

  /// 抽屉连接行的详情（换设备 / 断开重配）。
  ///
  /// **"走的哪条"从 `activeEndpoint` 来，不再写死"中转"**：局域网直连落地后
  /// （2026-10-16 无线验证）日常走的就是直连，写死的那句每一条连接都是错的。
  /// 说法与连接 sheet / 设置页同源（`endpointKindLabel`）。
  static String _connectionDetail(
    ConnectionStateView state,
    Endpoint? active,
  ) => switch (state) {
    ConnectionStateView.serving =>
      active == null ? '已连接 · 空闲' : '${endpointKindLabel(active.kind)}已连接 · 空闲',
    ConnectionStateView.backoff => '重连中…',
    ConnectionStateView.connecting => '连接中…',
    ConnectionStateView.handshaking => '握手中…',
    _ => '未连接',
  };

  /// 会话按**工作区**分组（Web 的侧栏就是 工作区 → 该项目下的会话）。
  ///
  /// 顺序照电脑侧给的顺序（`workspace.list` 的行序即偏好）；不属于任何工作区的
  /// 会话进「未分组」—— 那是如实的兜底，不是错误。拿不到工作区清单时
  /// （`app.workspaces` 为空）整份退回**不分组**，而不是按 `cwd` 猜。
  ///
  /// 2026-10-15 之前这里按"今天 / 昨天 / 更早"分 —— 项目一多就得在时间里翻会话，
  /// 而 Web 的结构是"先选项目再看它的会话"。
  List<DrawerSection> _drawerSections(AppModel app) {
    final now = DateTime.now();
    // 搜索：**只筛标题**（与桌面 `session.search` 命中会话名的口径一致），
    // 大小写不敏感；空串不过滤。筛的是"可见集"，所以归档/blank 那几条规则
    // 仍然先算，不会因为搜索把不该露的会话翻出来。
    final query = _drawerQuery.trim().toLowerCase();
    // **可见性规则逐条照 DSH Web**（`model/workspace.dart` 的 `sessionVisible`）:
    // 子智能体的子会话不列、从没跑过的 blank 除当前外不列。
    // 2026-10-15 真机对比:Web 的 anatomy-test 3 条,手机 4 条 —— 多的那条
    // 就是子智能体会话,而连接器一直在发 `subagent` 标志,是手机没用。
    final visible = app.sessions
        .where(
          (s) => sessionVisible(
            subagent: s.subagent,
            // **行里的 blank 可能停在旧值**：拿得出来西就不算新会话（见
            // `AppModel.sessionBlankOf`）。抽屉与顶栏、复用判据必须同一道门。
            blank: app.sessionBlankOf(s.sid),
            isCurrent: s.sid == app.currentSid,
            // 已归档的默认不列（照 Web 的默认过滤档）——
            // 它们在自己的「归档」列表里，取消归档就回原位。
            archived: app.archivedSids.contains(s.sid),
          ),
        )
        .toList();
    DrawerSession rowOf(SessionSummary s) => DrawerSession(
      sid: s.sid,
      title: app.sessionBlankOf(s.sid)
          ? s.displayTitle
          : s.displayTitleOfHistory,
      // **待处理数进副标题**：多会话并行时，用户靠它知道该切去哪个会话
      // （DSH 的待处理是 per-session 的，切过去才看得见）。
      //
      // blank 会话不数条目：它刚建出来，宿主落的 3 条系统事件会被投影成条目，
      // 写"2 条"会让一个**什么都没聊过**的会话看起来有内容（2026-11-08 真机）。
      preview: app.sessionBlankOf(s.sid)
          ? '尚未开始'
          : [
              if (s.pendingCount > 0) '${s.pendingCount} 个待处理',
              // **子智能体在跑**：桌面在行里画第二枚点，手机塞进副标题
              // （360dp 放不下两枚点，见 `ui/chat_page.dart` 的 `_SubagentRunningLine`）。
              // 数是客户端算的（桌面 `tree.ts:381-386` 同一条），不是宿主字段。
              if (app.runningChildrenOf(s.sid) > 0)
                '${app.runningChildrenOf(s.sid)} 个子智能体在跑',
              if (s.itemCount > 0) '${s.itemCount} 条',
              if (s.pendingCount == 0 && s.itemCount == 0) s.sid,
            ].join(' · '),
      timeLabel: _relativeTime(
        DateTime(
          now.year,
          now.month,
          now.day,
        ).difference(DateTime.fromMillisecondsSinceEpoch(s.updatedAt)).inDays,
        DateTime.fromMillisecondsSinceEpoch(s.updatedAt),
      ),
      isActive: s.sid == app.currentSid,
      isPinned: app.pinnedSids.contains(s.sid),
      // 与上面两处同一个判据（`sessionBlankOf`，不是行上的 `blank` 字段）：
      // 组内分区据此把它钉在第一位，菜单据此把上移/下移置灰。
      isBlank: app.sessionBlankOf(s.sid),
      // 行首那枚点表达**状态**（照 DSH 的 `Rows.tsx:344-398`），"是不是当前"
      // 由底色说。三个输入都是既有事实：待处理计数、宿主运行态、未读收口。
      // `running` 取 `app.runningOf` 而不是行上的 `s.running` —— 前者的
      // 唯一真值是 `_runningSids`（`status` 帧 + 快照覆盖），后者只是快照。
      dot: sessionDotOf(
        pendingCount: s.pendingCount,
        running: app.runningOf(s.sid),
        completionUnread: app.completionUnreadOf(s.sid),
      ),
    );

    final bySid = {for (final s in app.sessions) s.sid: s};
    // **分组规则只有一份**（模型层的纯函数 `bucketSessionsByWorkspace`）——
    // 抽屉与内联列表都用它,免得两处各写一遍"谁进哪个桶"。
    final matched = query.isEmpty
        ? visible
        : [
            for (final s in visible)
              if (s.displayTitle.toLowerCase().contains(query)) s,
          ];
    return [
      for (final bucket in bucketSessionsByWorkspace(
        matched.map((s) => s.sid).toList(),
        app.workspaces,
        // 置顶的排在**各自分组**的最前（DSH 的 `sectionMembers`），
        // 不是把置顶项抽到整张表最上面。
        pinnedSessionIds: app.pinnedSids,
        // blank 行打头（同一条 `sectionMembers`，配合桌面的 `pinCurrentBlank`）：
        // 「新建会话」出来的那一行永远在组首，不跟账本里它被建出来时的老位置走。
        // 判据与上面 `visible` / watermark 同一道门，不另算一份。
        isBlank: app.sessionBlankOf,
        // **组内顺序照档位**（`device.session_order`）：默认「最近更新」=
        // 桌面 `orderBy: 'updated'`（`ui-workspace/src/client/stores.ts:86`），
        // 「手动」= 账本序。`updatedAtOf` 与新建会话落点同一个口径
        // （`AppModel.updatedAtOf`：不在清单里回 `-1`）。
        order: app.sessionOrder,
        updatedAtOf: app.updatedAtOf,
      ))
        _sectionOfBucket(app, bucket, bySid, rowOf),
    ];
  }

  /// 一个桶 → 一节抽屉。**watermark 在这里裁**（`watermarkRowsOf`）：
  /// 每组默认只放 [kSessionWatermarkBase] 条非 blank 会话，其余收进
  /// 「展开其余 N 个会话」—— 与 DSH 桌面同一条
  /// （`ui-workspace/src/client/rows/WorkspaceBrowser.tsx:55,665`）。
  ///
  /// 用户点过「展开其余」的组（[_revealedGroups]）不再裁：那是本次打开抽屉的
  /// 临时意图，不落盘。
  DrawerSection _sectionOfBucket(
    AppModel app,
    WorkspaceBucket bucket,
    Map<String, SessionSummary> bySid,
    DrawerSession Function(SessionSummary session) rowOf,
  ) {
    final key = bucket.workspaceId ?? bucket.label;
    final revealed = _revealedGroups.contains(key);
    final wm = watermarkRowsOf(
      bucket.sessionIds,
      // 同抽屉行那一处的门（`AppModel.sessionBlankOf`）：行停在旧值时不裁错人。
      isBlank: (sid) => bySid[sid] == null || app.sessionBlankOf(sid),
      // 桌面的 `requiredWatermark`：在跑 / 有子在跑 / 有待处理 / 当前
      // 这几类**不许被裁掉**（裁掉就等于"正在出活的会话看不见"）。
      mustShow: <String>{
        if (app.currentSid != null) app.currentSid!,
        for (final sid in bucket.sessionIds)
          if (app.runningOf(sid) ||
              app.runningChildrenOf(sid) > 0 ||
              (bySid[sid]?.pendingCount ?? 0) > 0)
            sid,
      },
    );
    final shown = revealed ? bucket.sessionIds : wm.rows;
    return DrawerSection(
      label: bucket.label,
      // 哪一组能重排由分桶函数给（`null` = 兜底桶，菜单里上移/下移不可点）。
      workspaceId: bucket.workspaceId,
      hiddenCount: revealed ? 0 : wm.hiddenCount,
      sessions: [
        for (final sid in shown)
          if (bySid[sid] case final session?) rowOf(session),
      ],
    );
  }

  static String _relativeTime(int days, DateTime at) {
    if (days <= 0) {
      final h = at.hour.toString().padLeft(2, '0');
      final m = at.minute.toString().padLeft(2, '0');
      return '$h:$m';
    }
    if (days == 1) return '昨天';
    if (days < 7) return '$days 天前';
    return '${at.month}/${at.day}';
  }

  /// 换一个"没配对"的 AppModel（**不清凭据** —— 清不清由调用方决定）。
  ///
  /// 分离出来：`ConnectionRecovery` 已经自己清过凭据，回配对页时只要"换客户端"，
  /// 不要再清一次。
  ///
  /// **这是"移除这台"的一条路**：凭据已被清掉（身份被拒 / 重新配对），
  /// 那一台的模型连同它的 socket 一起从池子里移除 —— 别的电脑不动。
  Future<void> _reassembleUnpaired() async {
    if (!mounted) return;
    final app = await _assembleUnpaired();
    if (!mounted) return;
    final goneHostId = _credentials?.pcSignPubHex;
    setState(() {
      _unpaired = app;
      _credentials = null;
    });
    if (goneHostId != null) _sessions.forget(goneHostId);
  }
}

/// **HTTP 缝的真实实现**（换票用）。
///
/// 它只在配对那一刻被调到（一次配对一次请求），所以不必常驻连接池 ——
/// 实现里每次调用建一个短命的 client 并关掉（见 `platform/http_sender.dart`）。
final HttpSender _httpSender = createHttpSender();

/// **配对传输的真实实现**：给一条**已经拼好地址**的 URL，建一条 WS。
///
/// 配对那条连接**用完即关**（`PairingChannel.close`）：配对是一次短交互，
/// 完成后 App 会用正式传输重新连（那一次才是长期连接）。留着这条 socket
/// 只会让中转上多出一条谁也不用的连接 —— 而同一个身份只该有一条。
///
/// 缝为什么设在这里（"URL 已拼好"，而不是"整个交换"）：URL 的形状是**协议知识**
/// （owner 是 `core/pairing.dart` 的 `pairingDialUrl` 与 `core/endpoint.dart` 的
/// `deviceUpgradeUrl`），而"怎么拨号"才是平台的事。缝设在更外面，就得把换票、
/// 握手、封箱在平台层再实现一遍。
///
/// **建连超时按地址分档**（与 `platform/transport_factory.dart` 同一条判据）：
/// 局域网/回环是"同一局域网，要么毫秒级应答、要么就是死的"，3 s；中转可能在公网，
/// 保留 10 s。少了这一档，跨网配对会先为每一条死掉的局域网地址等满 10 秒才轮到中转。
ChannelTransport _pairingTransport(String upgradeUrl) {
  final host = Uri.tryParse(upgradeUrl)?.host ?? '';
  return WebSocketTransport(
    WebSocketTransportOptions(
      url: upgradeUrl,
      connectTimeout: isPrivateOrLoopback(host)
          ? const Duration(seconds: 3)
          : const Duration(seconds: 10),
    ),
  );
}

/// 没配对时的**装配**：客户端存在但**不连**（没有可信的电脑身份就没法连）。
///
/// 它让界面照常可用 —— 会话列表是空的、能进各屏。
/// 这比"没配对就只显示一张配对表"有用得多：**界面不该被连接状态挡住**。
///
/// ## 为什么这里能复用真装配的零件
///
/// 因为那些零件**本来就不需要凭据**：本地库、发件箱、落盘缝的**接口**都与电脑无关
/// （分域是装配时套上去的装饰器，见 `_assemble`；这里没配对，所以不套）。
/// 只有"握手 ↔ 谁"需要电脑公钥，而这里给一个**不存在的对端**
/// （空串公钥、空配对标识）—— 它连不上任何真实的电脑，但**也不会被用到**：
/// 本函数不调 `start()`，而"连"只有一个触发点（配对成功后那一处）。
Future<AppModel> _assembleWithoutCredentials(
  AppServices appServices, {
  void Function(ProtocolException)? onConnectionTerminated,
  bool Function()? visibleOf,
}) async {
  final store = SqfliteItemStore();
  await store.open();
  return AppModel(
    // 偏好走同一个库的 `meta` 表（`MetaPreferences` 包一层窄缝）——
    // 发送模式这类"穿过协议"的偏好必须落盘，重启后还是用户选的那个。
    // **这里不套作用域**：没配对就没有"哪台电脑"，`device.*` / 平铺的 `host.<field>`
    // 本来也不属于某一台。条目面因此是空的（盘上的行都带 `<hostId>/` 前缀），
    // 这正是要的 —— 没配对时不该有"上次看过的内容"冒充成某个会话。
    prefs: MetaPreferences(store),
    // 冷启动读回本地条目：没配对时没有可归属的电脑，读回空（判据同上）。
    readLocalItems: (sid) => store.itemsOf(sid),
    // 没配对也照样能查更新（版本与连接无关）。
    latestAppRelease: fetchLatestAppRelease,
    deviceAbi: deviceAbiName,
    downloadAppUpdate: createAppUpdateDownloader(),
    // 这一台（没配对那个）在"没有凭据"时就是界面上那一台（提醒判据用）。
    visibleOf: visibleOf,
    // 通知端口与真装配**是同一个**：端口属于 App，不属于"哪台电脑"。
    // 这台模型不 `start()`（没有可连的对端），所以它不会贴提醒；但它退到后台时
    // 照样对齐前台服务（`setAppForeground` → `_syncKeepAlive`）—— 那是 App 级的事。
    services: appServices,
    onConnectionTerminated: onConnectionTerminated,
    client: createSyncClient(
      SyncClientDeps(
        // 翻页 / 事件身份 / 读电脑侧快照（三个端口，实现只在 `wire/`）。
        history: const WireHistoryReader(),
        eventIds: kWireEventIdReaders,
        hostRpc: WireHostRpc.new,
        // 没东西可连：一个永远建不起来的传输（它不会被用到）。
        transport: _UnpairedTransport(),
        handshake: createHandshakeDriver(
          identity: HandshakeIdentity(
            // 临时的本机身份（不落盘、不进安全存储）：**它不是设备身份**，
            // 只为了让驱动能构造出来。真身份来自配对后的主种子。
            staticKeys: await x25519FromSeed('00' * 32),
            signSeedHex: '00' * 32,
            devId: 'unpaired',
          ),
          peer: const PeerIdentity(
            pcSignPubHex: '',
            pcDhPubHex: '',
            pcId: '',
            pairingId: '',
          ),
          newEphemeralSeedHex: () => toHex(randomBytes(32)),
          newNonceHex: () => toHex(randomBytes(32)),
          newFrameIdHex: () => newFrameId(randomBytes(frameIdBytes)),
        ),
        box: (keys) => BoxCodec(keys: keys, role: HandshakeRole.initiator),
        outbox: Outbox(store: SqfliteOutboxStore(store)),
        session: DeviceSession(),
        persistence: StoreItemPersister(store),
      ),
    ),
  );
}

/// 没配对时的占位传输：**永远连不上**，而它不该被调用。
///
/// 它如实抛错（而不是静默成功）—— 若哪天有人误调了 `start()`，
/// 这条错误会立刻指出来，而不是留下一个"看着像连上了"的假状态。
class _UnpairedTransport implements ChannelTransport {
  @override
  Future<Stream<TransportEvent>> connect() async {
    throw const TransportException('还没配对：没有可信的电脑身份，无法建连');
  }

  @override
  bool send(String line) => false;

  @override
  Future<void> close() async {}
}

/// **装配**：把 `core/` 的零件接到一起，产出可用的 `AppModel`。
///
/// 这是全项目唯一一处"知道用哪个实现"的地方（见文件头）。
///
/// [services] 是 **app 级单例**（`data/app_services.dart`）：装配只**注入**它带的东西，
/// 不自己造 —— 端口这类"全进程只能有一个"的东西一旦每次装配各建一个，
/// 后建的那个会把先建的顶掉，而症状是静默的。
Future<AppModel> _assemble(
  AppServices appServices,
  PairedCredentials credentials, {
  void Function(ProtocolException)? onConnectionTerminated,
  bool Function()? visibleOf,
}) async {
  // 本地库：**先开库再装配**。条目与水位都落在这里（契约 §8.3 的 schema
  // 定义在 `data/store.dart`，驱动是 sqflite —— 三端同源、只有驱动分叉）。
  final inner = SqfliteItemStore();
  await inner.open();
  // **条目与水位按电脑分域**（`<hostId>/<sid>`）：两台电脑各占一段，撞名也不互相覆盖。
  // 作用域是**构造参数**，不是"读写之前记得先设一下"的可变字段 —— 后者忘一次的症状是
  // "读到别处的内容"而不是崩溃（取舍见 `data/host_scope.dart`）。
  final scope = HostScope(credentials.pcSignPubHex);
  final store = ScopedItemStore(inner, scope);

  // 身份：从主种子派生两把长期密钥（契约 §4.1）。
  // 只存一个 secret —— 三端安全存储才统一得起来（`app-platform-boundaries.md` §5）。
  final identity = await deriveIdentity(credentials.masterSeedHex);
  final staticKeys = await x25519FromSeed(identity.dhSeedHex);
  // `devId` 优先用**电脑侧给的那个**（配对回执里的权威值），
  // 没有才本地推导（与电脑侧 `deviceIdOf` 同一算式）—— `hello` 里要带它，
  // 而两端算得不一样的话，电脑侧会把它当成一台没见过的设备（症状是"配对成功但连不上"）。
  final deviceId = await credentials.helloDeviceId();

  // 传输：**按有序端点表拨号，失败自动换下一个**。
  //
  // 中转与直连的差别只在"要不要先换一张票"：中转只接受
  // `/ws/device?ticket=…`（拿根路径去连会得到 404，而中转对 404 只
  // `log?.debug`，手机侧表现为"连不上、日志无原因"），且票是**一次性**的 ——
  // 连接层退避后会反复重连，所以换票必须发生在每一次建连里。
  // 直连没有票、没有固定路径：鉴权就是握手本身。
  //
  // 每个中转端点各持一个 `PairingClient`（按地址缓存）：换端点不该让
  // "票从哪来"这件事有第二个答案。
  //
  // **"公网明文已确认"要晚绑定**：`AppModel` 建在下面，而用户在设置页/配对页
  // 确认之后，下一次换票就必须放行 —— 建库时抓一次值会让"换了没用"。
  // 与 `endpointsOf` 用同一个手法（读 `appRef`），不另立第二个真值。
  var allowPlaintextPublicOf = () => false;
  final pairingClients = <String, PairingClient>{};
  TicketSource? ticketSourceFor(Endpoint endpoint) {
    if (endpoint.kind != EndpointKind.relay) return null;
    final client = pairingClients.putIfAbsent(
      endpoint.url,
      () => PairingClient(
        relayUrl: endpoint.url,
        send: _httpSender,
        // **明文联调放行必须与 PairingPage 用同一个判据**。
        //
        // 少了它，配对成功也换不到票：`PairingClient` 默认拒绝 `ws://`
        // （`core/pairing_client.dart` 的 `allowInsecureLocal` 默认 false），
        // 而症状正是"码认了、票换不了"—— 真机实测踩到（2026-10-13）。
        //
        // **明文分两档**（`core/endpoint.dart` 的 `checkedRelayUri`）：
        // ① 非公网（局域网 / 回环 / 组网 CGNAT）**一律放行** —— 电脑侧直连面本来
        //    就不终结 TLS，通道在握手后逐帧 AEAD，明文只暴露元数据；
        // ② 公网明文**只给用户确认过的自部署中转**（`net.allow_plaintext_public`）。
        // 别指望 Android 侧再拦一层：仓库里既没有 `network_security_config.xml`，
        // manifest 也没有 `usesCleartextTraffic` —— Flutter 的 `dart:io` 不走那套。
        allowInsecureLocal: true,
        allowInsecurePublic: allowPlaintextPublicOf(),
      ),
    );
    return () async =>
        (await client.ticketByDeviceToken(credentials.deviceToken)).ticket;
  }

  // 端点表**可换**：`endpoint.describe` 的发现结果写回 `AppModel`，
  // 而 `EndpointTransport` 每次 `connect()` 现读它。发现**不踹掉正在用的
  // 连接**（那只影响下一次建连）。
  //
  // **不能直接捕获下面那个 `endpoints` 列表**：`AppModel` 每次改动都**换一个
  // 新 list**（`_endpoints = merged`），捕获的旧引用永远不变 —— 于是
  // "发现了一条直连"要等重启 App 才生效（`tools.md` 那句"重开 App 它就会
  // 改用直连"其实就是这个别名 bug 的症状，不是设计意图）。
  // 所以这里读 `appRef`（晚绑定），并套上 `dialOrder`：
  // **直连桶 → 中转桶**（桶内：记住的 → 同网段 → 用户顺序 → 冷却区最后）。
  AppModel? appRef;
  final transport = EndpointTransport(
    // 连接方式策略：用户说"只用直连 / 只用中转"时，另一半不进候选集合。
    // 现取 —— 设置页改完下一轮重连立刻生效。
    policyOf: () => appRef?.routePolicy ?? RoutePolicy.auto,
    endpointsOf: () {
      final app = appRef;
      final table = app?.endpoints ?? credentials.endpoints;
      return dialOrder(
        table,
        myIpv4: app?.myLanIpv4,
        rememberedEndpointId: app?.rememberedEndpointId,
        // 只有**当前这台电脑**的地址排前面；别的电脑报的排后面（不删，换回去还要用）。
        currentHostId: credentials.pcSignPubHex,
        // 刚失败过的排最后：避免每轮退避重连都为同一个死地址白等一次超时。
        attempts: app?.endpointAttempts ?? const {},
        nowMs: DateTime.now().millisecondsSinceEpoch,
      );
    },
    factory: (endpoint) =>
        transportFor(endpoint, ticket: ticketSourceFor(endpoint)),
  );

  final client = createSyncClient(
    SyncClientDeps(
      // 翻页 / 事件身份 / 读电脑侧快照（三个端口，实现只在 `wire/`）。
      history: const WireHistoryReader(),
      eventIds: kWireEventIdReaders,
      hostRpc: WireHostRpc.new,
      transport: transport,
      handshake: createHandshakeDriver(
        identity: HandshakeIdentity(
          staticKeys: staticKeys,
          signSeedHex: identity.signSeedHex,
          devId: deviceId,
        ),
        peer: PeerIdentity(
          // **公钥只来自二维码**（契约 §12.1 的硬规则）：
          // 不接受任何网络下发的电脑公钥。它们经 `PairingStore` 从配对那一刻存下来。
          pcSignPubHex: credentials.pcSignPubHex,
          pcDhPubHex: credentials.pcDhPubHex,
          pcId: credentials.pcId,
          pairingId: credentials.pairingId,
        ),
        // 临时密钥与 nonce **每次建连都新生成**（契约 §4.1）。
        newEphemeralSeedHex: () => toHex(randomBytes(32)),
        newNonceHex: () => toHex(randomBytes(32)),
        newFrameIdHex: () => newFrameId(randomBytes(frameIdBytes)),
      ),
      box: (keys) => BoxCodec(keys: keys, role: HandshakeRole.initiator),
      // 发件箱与本地库**都落到真正的库上**。
      //
      // 出帧口不在这里传 —— 只有 `SyncClient` 知道"帧怎么发"（要过流控、
      // 走 `_write`、带 `fc`），所以它在自己构造完之后装上（见
      // `Outbox.attachSender` 的说明：装配点传假实现会让队列**永远发不出去**
      // 而没有任何报错）。
      // 待发项也要分域：`requestId` 是客户端生成的幂等键，两台电脑各自生成、可能撞号。
      outbox: Outbox(
        store: ScopedOutboxStore(SqfliteOutboxStore(inner), scope),
      ),
      session: DeviceSession(),
      persistence: StoreItemPersister(store),
    ),
  );

  // "公网明文"的确认是**用户级偏好**（`net.allow_plaintext_public`）：
  // 自部署中转、暂无域名/证书的用户在这里确认一次，之后重启也认。
  final allowPlaintextPublic =
      (await MetaPreferences(store).read('net.allow_plaintext_public')) == '1';

  // **本地条目属于一台电脑**（上面那个 `ScopedItemStore` 已经在做这件事）：
  // `sid` 是电脑侧分配的不透明别名，换一台电脑可能撞名 —— 拿那一台的历史去喂这一台，
  // 界面上就是"别处的消息"。分域取代了"换电脑清库"：清库会把 `device.*` 偏好与
  // `schema.data_version` 一起删掉，代价是切一次电脑主题/字号回默认、切回去整段重刷。

  // **P2P 升级的协调器**（阶段 4）：只在装配层建一次。
  //
  // 三道缝都由这里注入：开 socket / 枚举本机地址（`dart:io` 只在 `platform/`）/
  // 发一次协商（协议知识只在 `wire/rpc/`）。**什么时候试**不在这里判 ——
  // 那是 `AppModel` 的事（判据是 `data/p2p_trigger.dart` 的纯函数）。
  //
  // STUN 列表：**内置中转的 `:3478` 在前**（它就在这台电脑用的那台中转上），
  // 公共兜底在后 —— 自建中转的安全组没放行时，客户端要能自动改用公共 STUN
  // （`docs/subsystems/p2p-direct.md` §2 的硬要求）。
  final relayStunHost = Uri.tryParse(credentials.relayUrl)?.host;
  final p2pCoordinator = P2pCoordinator(
    negotiate: ({required connId, required punchKey, required candidates}) =>
        negotiateP2p(
          client,
          connId: connId,
          punchKey: punchKey,
          candidates: candidates,
        ),
    openSocket: UdpSocketIo.bind,
    localAddresses: localUdpAddresses,
    // STUN 列表里写的是人记的名字（`stun.miwifi.com`），而 socket 层只收 IP 字面量 ——
    // 域名 → IP 的解析只在平台层（`InternetAddress.lookup` 是 `dart:io`）。
    resolve: resolveUdpHost,
    stunServers: [
      if (relayStunHost != null &&
          relayStunHost.isNotEmpty &&
          relayStunHost != '127.0.0.1' &&
          relayStunHost != 'localhost')
        '$relayStunHost:3478',
      'stun.miwifi.com:3478',
      'stun.qq.com:3478',
    ],
  );

  final app = AppModel(
    // 偏好走同一个库的 `meta` 表（见 `_assembleWithoutCredentials` 同一处）。
    prefs: MetaPreferences(store),
    client: client,
    // 本机设备 id：**只用于展示**（设置页的「设备短码」，与电脑面板对照）。
    // 它不是授权判据；`hello` 里的那个仍由连接层从同一份凭据取。
    deviceId: await pairingStore.getOrCreateDeviceCode(),
    // 冷启动读回本地条目（判据见 `core/session_restore.dart`）。
    readLocalItems: (sid) => store.itemsOf(sid),
    // 通知端口与后台保活：**app 级单例**（`data/app_services.dart`），
    // 这里只注入、不新建 —— 每次装配新建一个的话，后建的那个会把
    // `dsh/notifications` 的方法处理器顶掉，先装配的那台于是收不到通知上的答复。
    // Note: `.agents/notes/implemented/2026-11-06-s3-app-services.md`
    services: appServices,
    // 端点表交给 `AppModel` 当所有者：界面要读、设置页要改，而上面的
    // `EndpointTransport` 每次 `connect()` 经 `appRef` 现读它。
    endpoints: credentials.endpoints,
    // 路由记忆（上次连哪条 / 藏了哪些 / 哪些成功过）—— 它们决定拨号顺序。
    rememberedEndpointId: credentials.endpointMeta.rememberedEndpointId,
    hiddenEndpointIds: credentials.endpointMeta.hiddenEndpointIds,
    succeededEndpointIds: credentials.endpointMeta.succeededEndpointIds,
    // 本机 LAN 地址（拨号排序判"同网段"用）。拿不到就退化，不猜。
    myLanIpv4Of: currentLanIpv4,
    // 查更新：只问 GitHub Release（平台层实现，见 `platform/update_checker.dart`），
    // 下载交给系统下载器（`platform/app_update_factory.dart`：只有 Android 有）。
    latestAppRelease: fetchLatestAppRelease,
    deviceAbi: deviceAbiName,
    downloadAppUpdate: createAppUpdateDownloader(),
    // **这条地址是哪台电脑报的**：用配对时钉死的电脑公钥（`pcSignPubHex`），
    // 不用 `pcId` —— 连接器 id 默认就是 `"local"`，两台电脑会撞。
    // 换一台电脑后旧电脑的地址会被剪掉（永远拨不通，留着只拖慢每轮拨号）。
    hostIdOf: () => credentials.pcSignPubHex,
    // 用户级"公网明文"确认（见上面那次偏好读）。
    allowPlaintextPublic: allowPlaintextPublic,
    // **这一台是不是界面上那一台**（提醒判据要它：池化之后别台的"当前会话"
    // 用户看不见，照旧要提醒）。晚绑定：切换只换指针，不问也不通知模型。
    visibleOf: visibleOf,
    // **点名连接**的两根线（设置页"用这个连接"用）：
    // ① 告诉传输层"下一次只试这一条"；② 立刻断开重拨。
    // 分开是因为传输层不认识连接层 —— 谁拨号、谁重拨，各管一段。
    onRequestEndpoint: transport.requestEndpoint,
    onReconnect: client.reconnect,
    // **P2P 换腿**：打通的通道交给传输层，再走一次**正常重连** —— 关旧中转数据通道、
    // 重新握手、`sync.hello` 带水位续接全在那套既有语义里
    // （见 `implemented/2026-12-08-p2p-upgrade-seam.md`）。
    // 打不通就什么都不做：连接照旧在中转上，用户无感。
    onP2pUpgrade: () async {
      final result = await p2pCoordinator.upgrade();
      if (result is! P2pUpgraded) {
        // **静默留在中转**，但要在日志里留下原因：这条链在后台，没有界面可看。
        if (result is P2pUpgradeRefused) {
          debugPrint('[p2p] 留在了中转：${result.reason}');
        }
        return;
      }
      debugPrint('[p2p] 换腿 → ${result.peerLabel}');
      transport.adopt(result.transport);
      // 失败原因由 `EndpointTransport.connect()` 的 adopted 分支记
      // （`[p2p] 已打通的通道建连失败：…`）：这里只负责推进，不另记一份。
      await client.reconnect();
    },
    // **写回这一台的槽**：端点表与路由记忆都属于当前配对的这台电脑。
    onEndpointsChanged: (list) => pairingStore.saveEndpoints(
      hostId: credentials.pcSignPubHex,
      endpoints: list,
    ),
    onEndpointsMetaChanged: (meta) => pairingStore.saveEndpointMeta(
      hostId: credentials.pcSignPubHex,
      meta: meta,
    ),
    // 连接终态失败（身份不被认）→ 清凭据回配对页。见 `_recovery`。
    onConnectionTerminated: onConnectionTerminated,
    // **电脑自报的名字缓存到那一台的槽**：切换列表要说得出"这是哪台"。
    // 名字是展示值（可改 / 可重名），不参与判据，所以写失败也不该影响连接。
    onHostName: (name) =>
        pairingStore.saveHostName(credentials.pcSignPubHex, name),
  );
  appRef = app;
  // 现在起，"公网明文已确认"以 `AppModel` 为准（用户在设置页/配对页确认后立刻生效）。
  allowPlaintextPublicOf = () => app.allowPlaintextPublic;
  // 起一次：第一轮拨号就有网段可比（否则第一轮只能按用户顺序）。
  unawaited(app.refreshMyLanIpv4());
  // 拨通了就报给界面：设置页据此显示"当前走哪条"。**只报事实** ——
  // 表的所有权在 `AppModel`，传输层不写它。
  transport.onActivated = app.reportActiveEndpoint;
  // 每个端点试过的结局也报给界面：设置页的"通不通"与"为什么走了中转"
  // （连接方式选择器第 3 步）都读它。同样只报事实。
  transport.onAttempt = app.reportEndpointAttempt;
  // P2P 打通/断开时报"这条是不是直连"：界面显示「P2P 直连」只能靠它
  // （P2P 没有 `Endpoint`，`activeEndpoint` 是 null）。
  transport.onTransportKind = app.reportP2p;
  return app;
}
