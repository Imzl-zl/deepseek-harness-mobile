/// 应用级状态（`ChangeNotifier`），UI 的唯一数据入口。
///
/// ## 为什么是 `ChangeNotifier` 而不是引第三方状态管理
///
/// Flutter 官方就带 `ChangeNotifier` + `ListenableBuilder`，而它满足这里的全部需求：
/// **一个 owner、若干只读投影、变更时通知**。引 Riverpod / Bloc 会多一层概念，
/// 而本项目的状态形状很简单（会话列表 + 一个当前会话 + 连接状态）。
/// 换状态管理库是"以后真需要时再换"的决定，不是开工前必须定的事。
///
/// 先例：Flutter 官方的 `provider` 包就是 `ChangeNotifier` 的薄包装，
/// 而它的 README 明说"`ChangeNotifier` 可访问性高、易于理解与实现"。
///
/// ## 它做三件事
///
/// 1. **持有 `SyncClient`**（连接、订阅、写操作全走它）；
/// 2. **把 `SessionDelta` 归并进 `SessionStore`**（UI 读 store 的不可变快照）；
/// 3. **暴露连接状态与错误**，供界面显示。
///
/// 它**不做**：不认识帧、不解析事件（那是 `data/projection.dart` 的事）、
/// 不做重连（那是 `core/` 的事）。
library;

import 'dart:async';

import 'package:flutter/foundation.dart'
    show
        ChangeNotifier,
        ValueListenable,
        ValueNotifier,
        debugPrint,
        visibleForTesting;

import '../core/app_update.dart';
import '../core/connection.dart';
import '../core/endpoint.dart';
import '../core/errors.dart';
import '../core/event_fields.dart';
import '../core/host_rpc.dart';
import '../core/job.dart';
import '../core/live_message.dart';
import '../core/notify.dart';
import '../core/recovery.dart' show RecoveryOutcome;
import '../core/session_list_page.dart';
import '../core/session_projections.dart';
import '../core/session_restore.dart';
import '../core/snapshot_call.dart';
import '../core/snapshot_digest.dart';
import '../core/sync_client.dart';
import '../core/type_scale.dart';
import '../model/agent_preset.dart';
import '../model/changes.dart';
import '../model/chat_item.dart';
import '../model/command.dart';
import '../model/file_diff.dart';
import '../model/file_open.dart';
import '../model/goal.dart';
import '../model/image_limits.dart';
import '../model/interaction.dart';
import '../model/mention.dart';
import '../model/model_catalog.dart';
import '../model/permission.dart';
import '../model/plugins.dart';
import '../model/preferences.dart';
import '../model/queue_item.dart';
import '../model/route_policy.dart';
import '../model/send_mode.dart';
import '../model/session_order.dart';
import '../model/session_stats.dart';
import '../model/skill.dart';
import '../model/subagent.dart';
import '../model/task_notice_policy.dart';
import '../model/team_board.dart';
import '../model/trajectory.dart';
import '../model/turn_outline.dart';
import '../model/usage_summary.dart';
import '../model/workspace.dart';
import '../model/workspace_files.dart';
import 'app_services.dart';
import 'attachment_images.dart';
import 'device_prefs.dart';
import 'endpoint_book.dart';
import 'file_preview.dart';
import 'host_catalogs.dart';
import 'host_state.dart';
import 'ids.dart';
import 'item_derivations.dart';
import 'job_book.dart';
import 'notices.dart';
import 'p2p_trigger.dart' show shouldTryP2pUpgrade;
import 'projection.dart';
import 'projection_coalescer.dart';
import 'session_rows.dart';
import 'session_store.dart';
import 'store.dart';
import 'subagent_catalog_cache.dart';
import 'ui_state.dart';

/// 应用级状态。
///
/// ## 名字为什么是 `AppModel` 而不是 `AppState`
///
/// `core/sync_client.dart` 已经有一个 `AppState` —— 那是**前后台状态**
/// （`foreground` / `background`，决定要不要维持连接与发心跳，契约 §2.2）。
/// 两者同名会让 `import` 冲突（实测编译报 `ambiguous_import`），
/// 而更糟的是**读代码时分不清哪个是哪个**：一个是协议层的输入，一个是数据层的 owner。
///
/// 所以按职责命名：`AppState` 留给协议层（契约里已经这么叫），
/// 这里叫 `AppModel`（"界面要读的那份应用模型"）。

/// 会话列表**一页多少行**（`session.list` 的 `limit`，契约 §5.7）。
///
/// 为什么是 50：一屏抽屉大约 8–12 行、主界面列表约 6–10 行，50 行 ≈ 4–6 屏，
/// 滚动时不会一眼见底；而整表（本机 351 行）的代价是每次标题变更都重取一遍。
/// **它不是"宿主给的边界"**：超过这一页的会话不是不存在，是"还没翻到"
/// （`hasMore` 说了算），滑动 / 点"加载更多"照样能看到全部。
const int kSessionRowPageSize = 50;

class AppModel extends ChangeNotifier implements HostStateTarget {
  AppModel({
    required this.client,
    PreferenceStore? prefs,

    /// 冷启动时**读回本地库的条目**（`items` 表，按 `seq` 升序）。
    ///
    /// 不传 = 不读（测试与"没有本地库"的装配）。传了之后打开会话的顺序是：
    /// 读回条目 → 界面立刻有内容 → 水位取这些条目的 `seq` 上界 → 订阅带它。
    ///
    /// **判据**（`core/session_restore.dart` 的文件头）：水位取**内容的上界**
    /// 而不是 `cursors` 表里的计数器 —— 后者在"事件因空洞没入库、却照样落了盘"时
    /// 可能超前于条目，拿它当 `since` 就是声称"我有到 N"而界面没有。
    Future<List<StoredItem>> Function(String sid)? readLocalItems,

    /// `host` 帧的**同 key 合并窗口**（契约 §5.9 给的是 100–300 ms）。
    ///
    /// 只在测试里改：产品里永远是 [kHostStateMergeWindow]。做成参数是因为
    /// "合并生效"这条判据必须能被一条单测钉住，而等 150 ms 的用例既慢又脆。
    Duration hostStateMergeWindow = kHostStateMergeWindow,
    List<Endpoint> endpoints = const [],
    String? rememberedEndpointId,
    Set<String> hiddenEndpointIds = const {},
    Set<String> succeededEndpointIds = const {},
    Future<String?> Function()? myLanIpv4Of,

    /// 查最新 App 发布（装配层注入 `platform/update_checker.dart`；
    /// `null` = 这个装配不查更新，界面显示"还没查过"）。
    Future<AppRelease?> Function()? latestAppRelease,

    /// 这台设备的 ABI 名（`platform/app_update_downloader.dart`）；
    /// `null` = 不知道 ⇒ 挑包退到"任意 `.apk`"（判据在 `core/app_update.dart`）。
    String Function()? deviceAbi,

    /// 把新版本交给系统下载器（Android 的 `DownloadManager`，经 `dsh/app-update`）。
    /// `null` = 这台设备不能直接下载 ⇒ 界面退成"复制下载链接"。
    Future<void> Function({required Uri url, required String fileName})?
    downloadAppUpdate,

    /// 当前配对那台电脑的身份 = 它的 Ed25519 公钥（`pcSignPubHex`）。
    ///
    /// 端点表靠它区分"同一台电脑换了地址"与"换了一台电脑"：后者报过的地址
    /// 永远拨不通（对端身份不同，握手必被 `protocol/not-paired` 拒），
    /// 留着只会让每轮拨号多等一个超时。没装配时返回空串 = 不知道，剪枝退回旧规则。
    String Function()? hostIdOf,

    /// 这一台此刻是不是界面上那一台。
    ///
    /// 只影响一件事：**提醒**里"看着它就不提醒"那条判据（`_desiredNotices`）。
    /// 池化之后几台同时在池子里，只有可见那台的"当前会话"真的在眼前 ——
    /// 别台的当前会话用户看不见，照旧要提醒。
    ///
    /// 不传 = 永远算可见（单测与单台装配）。
    bool Function()? visibleOf,

    /// 用户是否已经确认过"自部署中转走公网明文"（偏好里持久化，默认 false）。
    ///
    /// 它是 [Endpoint] 地址边界里 `allowInsecurePublic` 的那一半：
    /// 公网 `ws://` 只在用户显式同意后才放行（手填端点时勾选 / 配对确认卡）。
    bool allowPlaintextPublic = false,
    this.onRequestEndpoint,
    this.onReconnect,
    this.onP2pUpgrade,
    this.onEndpointsChanged,
    this.onEndpointsMetaChanged,
    this.onConnectionTerminated,
    this.onHostName,

    /// 本机在这一台电脑上的设备 id（`hello` 里的 `devId`，由配对身份派生）。
    ///
    /// 只用于**展示**：电脑面板上的「设备短码」取它的前 6 位，用户据此认出
    /// "哪一行是手里这台"。它不是新的授权判据 —— 授权仍由握手与凭据决定。
    String deviceId = '',

    /// app 级服务（`data/app_services.dart`）：通知端口 + 前台服务的起停仲裁。
    ///
    /// **不传 = 这个模型没有通知能力**（单测常见），所有通知路径直接跳过。
    /// 传进来的那一份属于 App、多台电脑共用 —— 模型只读它、不关它。
    AppServices? services,
  }) : _prefs = prefs,
       _deviceId = deviceId,
       _readLocalItems = readLocalItems,
       _services = services,
       _initialEndpoints = List<Endpoint>.of(endpoints),
       _initialRememberedEndpointId = rememberedEndpointId,
       _initialHiddenEndpointIds = Set<String>.of(hiddenEndpointIds),
       _initialSucceededEndpointIds = Set<String>.of(succeededEndpointIds),
       _myLanIpv4Of = myLanIpv4Of,
       _latestAppRelease = latestAppRelease,
       _deviceAbi = deviceAbi,
       _downloadAppUpdate = downloadAppUpdate,
       _hostIdOf = hostIdOf,
       _visibleOf = visibleOf,
       _allowPlaintextPublic = allowPlaintextPublic,
       _hostStateMergeWindow = hostStateMergeWindow;

  /// 冷启动读回本地条目的缝（不传 = 不读本地库）。
  final Future<List<StoredItem>> Function(String sid)? _readLocalItems;

  /// 查最新 App 发布（版本 + 发布物）的缝（不传 = 这一版不查更新）。
  final Future<AppRelease?> Function()? _latestAppRelease;

  /// 这台设备 ABI 的缝（不传 = 不知道 ⇒ 挑包退到"任意 `.apk`"）。
  final String Function()? _deviceAbi;

  /// 把新版本交给系统下载器的缝（不传 = 这台设备不能直接下载）。
  final Future<void> Function({required Uri url, required String fileName})?
  _downloadAppUpdate;

  /// 最近一次版本查询的结论（`null` = 还没查过）。
  AppUpdate? get appUpdate => _appUpdate;
  AppUpdate? _appUpdate;

  /// 这台设备能不能**直接下载**新版本（否则界面退成"复制下载链接"）。
  bool get canDownloadUpdate => _downloadAppUpdate != null;

  /// 正在查（界面显示"查询中…"）。
  bool get updateChecking => _updateChecking;
  bool _updateChecking = false;

  /// 查一次最新版本。**失败也留结论**（`AppUpdate.error`），不把失败画成"已是最新"。
  ///
  /// 幂等：正在查时再点直接返回（不并发打两次网络）。
  ///
  /// **查到的结论里带"该下哪个包"**（`AppUpdate.downloadUrl`）：发布物是按 ABI 拆包的
  /// （`release.yml` 的 `--split-per-abi`），装错 ABI 的包装不上 —— 所以
  /// "给个 Releases 链接让人自己找"不算做完这件事。
  Future<void> checkAppUpdate() async {
    final fetch = _latestAppRelease;
    if (fetch == null || _updateChecking) return;
    _updateChecking = true;
    notifyListeners();
    try {
      final release = await fetch();
      _appUpdate = AppUpdate(
        current: kAppVersion,
        latest: release?.version,
        downloadUrl: release?.assetFor(_deviceAbi?.call() ?? '')?.url,
      );
    } on Object catch (error) {
      _appUpdate = AppUpdate(
        current: kAppVersion,
        error: error is Exception
            ? error.toString().replaceFirst('Exception: ', '')
            : '$error',
      );
    } finally {
      _updateChecking = false;
      notifyListeners();
    }
  }

  /// 把查到的那个 APK **交给系统下载器**（Android `DownloadManager`，下载完
  /// 通知栏点开即安装）。
  ///
  /// 返回 `null` = 已入队；非 null = 失败原话（交给界面如实显示）。
  /// **不自己实现下载**：断点续传、通知、安装时的签名校验都是系统那套的事，
  /// 自己写一遍只会多一个会过期的下载器。
  Future<String?> downloadAppUpdate() async {
    final update = _appUpdate;
    final url = update?.downloadUrl;
    if (url == null) return '还没有可下载的版本（先检查更新）';
    final download = _downloadAppUpdate;
    if (download == null) return '这台设备不能直接下载';
    try {
      await download(
        url: Uri.parse(url),
        // 文件名取 URL 末段（发布物名就是 `dsh-mobile-<tag>-<abi>.apk`）：
        // 下载到 `Downloads/` 里一眼能认出是哪一版、哪个 ABI。
        fileName: url.split('/').last,
      );
      return null;
    } on Object catch (error) {
      return error is Exception
          ? error.toString().replaceFirst('Exception: ', '')
          : '$error';
    }
  }

  /// 用户是否已确认"自部署中转走公网明文"（`net.allow_plaintext_public`）。
  bool get allowPlaintextPublic => _allowPlaintextPublic;
  bool _allowPlaintextPublic;

  /// 记住用户的这次确认（配对页确认卡 / 手填端点的勾选都会走到这里）。
  Future<void> setAllowPlaintextPublic(bool value) async {
    if (_allowPlaintextPublic == value) return;
    _allowPlaintextPublic = value;
    notifyListeners();
    await _prefs?.write('net.allow_plaintext_public', value ? '1' : '0');
  }

  /// 通道客户端（连接 / 订阅 / 写操作的唯一 owner）。
  final SyncClient client;

  /// 会话图片附件的按需缓存（`attachment.read`）。
  late final AttachmentImageCache attachmentImages = AttachmentImageCache(
    hostRpcOf(client).reads,
  );

  /// 偏好缝（`meta` 表的窄接口）；`null` = 不落盘（测试 / 未装配）。
  final PreferenceStore? _prefs;

  /// 宿主侧只读目录面（模型 / 权限 / Agent 预设），收窄计划第一簇：
  /// 三类目录同形（请求 → 解析 → 缓存 → getter），只建一次；`onChange` 走守卫过的 notify。
  /// 条目列表派生表（改动清单 / 每轮产出 / 收口助手 / 提及表）只依赖条目列表，可纯 Dart 构造。
  late final ItemDerivations _derivations = ItemDerivations(() => items);

  late final HostCatalogs _catalogs = HostCatalogs(
    client: client,
    onChange: () {
      if (!_disposed) notifyListeners();
    },
  );

  /// 设备本地 UI 状态的唯一缝（`data/ui_state.dart`）。
  ///
  /// `null` = 这个宿主没装配（单测里常见）。**所有 `device.*` / `host.*` 的读写都经它**，
  /// 页面不许自己拼键名；未装配时各 getter 退到"无持久化"的默认值。
  UiStateStore? get uiState => _uiState;
  UiStateStore? _uiState;

  /// 每会话页签（内存缓存，`sid → viewId`）。落盘由 [UiStateStore] 负责。
  final Map<String, String?> _views = <String, String?>{};

  /// 通知与后台保活的**端口**（`core/notify.dart` 的接口，实现在 `platform/`）。
  ///
  /// 它属于 App 而不属于这台电脑（`data/app_services.dart` 的文件头讲了为什么），
  /// 所以这里只是从 [AppServices] 上取—— **不持有、不关闭**。
  ///
  /// `null` = 这个宿主没有通知能力（测试 / 未装配）—— 所有通知路径直接跳过，
  /// **不做假成功**。
  NotifyPort? get _notify => _services?.notify;

  /// app 级服务（端口 + 前台服务的起停仲裁）。`null` = 单测里没装配。
  final AppServices? _services;

  /// 这台电脑的身份（`hostId` = 配对时钉死的 Ed25519 公钥）；没装配身份时是空串。
  ///
  /// 两个用处都要求"同一台电脑同一个键"：**通知 id 的前缀**（两台撞名也得撤得对）
  /// 与**前台服务的诉求记账**（一条服务，多台各报各的）。
  String get _hostKey => _hostIdOf?.call() ?? '';

  /// 这一台此刻是不是界面上那一台（没装配这条缝 = 算可见）。
  final bool Function()? _visibleOf;
  bool get _visible => _visibleOf?.call() ?? true;

  /// 端点表变了之后落盘（装配层注入：`pairingStore.saveEndpoints`，写当前槽）。
  ///
  /// **在这里而不是在 `AppModel` 里直接写存储**：`data/` 不认识 `platform/`
  /// （`verify-platform-boundary.mjs` 的 `core-no-platform-import` 管的是 `core/`，
  /// 但同一条纪律在 `data/` 上更要守 —— 它要能在纯 Dart 单测里跑）。
  final Future<void> Function(List<Endpoint>)? onEndpointsChanged;

  /// 端点表的**附属状态**变了之后落盘（记住的那条 / 隐藏集 / 成功过的集）。
  ///
  /// 与 [onEndpointsChanged] 分开：那几个是"表格之外的路由记忆"，
  /// 而每次拨号成功都会改"记住的那条" —— 混在一起会让每拨一次就重写整张表。
  final Future<void> Function(EndpointMeta)? onEndpointsMetaChanged;

  /// 读到电脑自报的名字时通知装配层（它写进那个 hostId 的槽：`host_name`）。
  ///
  /// 为什么在数据层不做持久化：`data/` 不认识 `platform/`（存储是平台侧的事）。
  /// 为什么值得存：切换电脑的列表要说得出"这是哪台"，而名字只在**连上之后**
  /// 才读得到 —— 不缓存的话，非当前那台永远只有一串公钥短码。
  final void Function(String name)? onHostName;

  /// 连接**终态**失败时呈递一次那个协议错误（身份不被认 → 清凭据回配对页）。
  ///
  /// 装配点（`main.dart`）把它接到 `ConnectionRecovery.onTerminated` ——
  /// 那是 `ClientAction` 的**唯一执行处**。这里只负责"识别出连接层已终态停摆、
  /// 并把那个错误呈递一次"，不认识平台、不导航、也不自己判 `notPaired`。
  ///
  /// 网络类失败（`relay/offline` 等）不到这里：连接层会自行退避重连。
  final void Function(ProtocolException error)? onConnectionTerminated;

  /// 本连接周期是否已呈递过终态失败（避免重复触发重新配对）。
  bool _connectionTerminatedSurfaced = false;

  /// 端点簿（表 + 附属路由记忆）。**唯一所有者**，本类只转发。
  ///
  /// 搬出去的理由与判据集中在 `data/endpoint_book.dart` 的文件头；
  /// 行为钉子见 `app/test/endpoint_book_test.dart`。
  final List<Endpoint> _initialEndpoints;
  final String? _initialRememberedEndpointId;
  final Set<String> _initialHiddenEndpointIds;
  final Set<String> _initialSucceededEndpointIds;

  /// 读本机 LAN 地址的实现（装配层注入 `platform/lan_address.dart`；
  /// `data/` 不认识 `dart:io`）。
  final Future<String?> Function()? _myLanIpv4Of;
  final String Function()? _hostIdOf;

  late final EndpointBook _endpointsBook = EndpointBook(
    endpoints: _initialEndpoints,
    rememberedEndpointId: _initialRememberedEndpointId,
    hiddenEndpointIds: _initialHiddenEndpointIds,
    succeededEndpointIds: _initialSucceededEndpointIds,
    myLanIpv4Of: _myLanIpv4Of,
    onTableChanged: onEndpointsChanged,
    onMetaChanged: onEndpointsMetaChanged,
    onChange: () {
      if (!_disposed) notifyListeners();
    },
  );

  /// 有序端点表。**序即偏好**：`connect()` 按这个顺序拨，第一个通的赢。
  ///
  /// 它的所有者是 [EndpointBook]（界面要读、设置页要改），而拨号方
  /// （`platform/transport_factory.dart` 经 `EndpointTransport`）每次
  /// `connect()` 现读它 —— 所以"发现了一条直连"立刻生效，不用重启 App。
  List<Endpoint> get endpoints => _endpointsBook.endpoints;

  /// 当前拨通的那个端点（`null` = 还没连上）。
  ///
  /// 由装配层把 `EndpointTransport.onActivated` 接到这里。
  Endpoint? get activeEndpoint => _endpointsBook.activeEndpoint;

  /// 报一次"这条连接走的是哪个端点"。
  ///
  /// **顺带记住它**：拨号顺序的第一优先就是"上次拨通的那条"
  /// （见 `core/endpoint.dart` 的 `dialOrder`）。同一台电脑很少换地址，
  /// 先试它最省 —— 而"换地点之后同网段优先"是它失败之后的第二手。
  void reportActiveEndpoint(Endpoint endpoint) =>
      _endpointsBook.reportActiveEndpoint(endpoint);

  /// 把连接器自报的端点并进表里（`endpoint.describe` 的结果）。
  ///
  /// **合并而不是覆盖**：覆盖会抹掉用户手动排的偏好序，而连接器某次少报一个
  /// （例如直连刚好在重启）就把手机里的条目删了。规则见 `core/endpoint.dart`
  /// 的 `mergeEndpoints` —— 已知的原位更新，未知的按 kind 插。
  ///
  /// **合并后剪枝**：连接器不再自报、且本机拨过并失败的条目删掉。两个条件
  /// 同时成立才删 —— ① 这次 describe 没报它（连接器是"现在有哪些地址"的
  /// 权威）；② 本机拨过且记录是失败（没拨过的可能是刚发现、还没轮到）。
  /// 只增不删的表会无限变长：连接器的 IPv6 隐私地址每次轮换都是新的一条，
  /// 旧的永远留在表里（2026-10-17 真机实测：三个拨不通的 IPv6 地址，
  /// 冷启动每个等满超时，合计 30 秒——用户原话"退出软件怎么就连不上了"）。
  Future<void> mergeDiscoveredEndpoints(List<Endpoint> discovered) =>
      _endpointsBook.mergeDiscoveredEndpoints(
        discovered,
        hostId: _hostIdOf?.call(),
      );

  /// 上限保险丝的值。用户自己的删除总是优先于它 —— 它只防"表无限变长"。
  static const int maxEndpoints = EndpointBook.maxEndpoints;

  /// 上次拨通的那个端点 id（`dialOrder` 的第一优先）。**带电脑归属**。
  String? get rememberedEndpointId => _endpointsBook.rememberedEndpointId;

  /// 用户藏掉的端点 id（连接器再报也不加回来）。
  Set<String> get hiddenEndpointIds => _endpointsBook.hiddenEndpointIds;

  /// 本机在**当前局域网**里的 IPv4（`null` = 还不知道 / 拿不到）。
  ///
  /// 拨号排序用它判"这条直连端点是不是和我同一网段"（`core/endpoint.dart`
  /// 的 `dialOrder`）。**缓存着**：真实现要调 `dart:io`，而 `dialOrder`
  /// 在同步的 `endpointsOf()` 里跑。
  String? get myLanIpv4 => _endpointsBook.myLanIpv4;

  /// 刷新本机 LAN 地址（**在"拨不通"之后才调**，见 `EndpointBook`）。
  Future<void> refreshMyLanIpv4() => _endpointsBook.refreshMyLanIpv4();

  /// 端点表的附属状态（落盘用）。
  EndpointMeta get endpointMeta => _endpointsBook.endpointMeta;

  // ---------------------------------------------------------------------------
  // 点名连接（与"自动队列"是两个功能）
  // ---------------------------------------------------------------------------

  /// 用户点名的端点（`null` = 走自动队列）。界面据此显示"正在按你的选择连"。
  Endpoint? get requestedEndpoint => _requestedEndpoint;
  Endpoint? _requestedEndpoint;

  /// 点名连接的结论（成功 / 失败原因）。`null` 表示没有结论（或已恢复正常）。
  EndpointRequestResult? get endpointRequestResult => _requestResult;
  EndpointRequestResult? _requestResult;

  /// 设置"下一次拨号只用这个端点"。由装配层接到 `EndpointTransport.requestEndpoint`。
  final void Function(Endpoint? endpoint)? onRequestEndpoint;

  /// 立刻重拨。由装配层接到 `SyncClient.reconnect`。
  final Future<void> Function()? onReconnect;

  /// 试一次 P2P 升级（阶段 4）。由装配层接到 `data/p2p_coordinator.dart`。
  ///
  /// **它自己决定"怎么试"**（开 socket、协商、打洞、换腿）；这一层只决定"什么时候试"：
  /// 进服务态、此刻走的是中转、这台电脑愿意（`caps.p2p`）、策略是 auto，且这一网络
  /// 周期还没试过。失败就留在中转 —— 那不是错误，不该弹任何东西。
  final Future<void> Function()? onP2pUpgrade;

  /// **用这个端点立刻连接**（点名连接）。
  ///
  /// 与"设为首选"是两件事：
  /// - 首选项 = 自动队列的**顺序**，下次自动重连时影响优先级；
  /// - 点名 = **这一次就只试它**，立刻断开当前连接重拨。
  ///
  /// **失败就回到自动**（用户原话：选了就开始连，但连不上要能自动试别的）：
  /// 结果记进 [endpointRequestResult] 让界面说清"是因为什么"，然后清掉点名 ——
  /// 下一轮由连接层自己的退避 + 自动队列接管，不需要用户再点一次。
  ///
  /// @returns 这次点名是否成功（便于界面立刻给反馈）。
  Future<bool> useEndpointNow(Endpoint endpoint) async {
    final request = onRequestEndpoint;
    final reconnect = onReconnect;
    if (request == null || reconnect == null) return false;

    _requestedEndpoint = endpoint;
    _requestResult = null;
    // 先清掉这台的旧结论：不然界面会把上一次的失败当成这一次的。
    _endpointsBook.clearAttempt(endpoint.id);
    notifyListeners();

    request(endpoint);
    try {
      await reconnect();
    } on Object {
      // 重拨失败不在这里判：连接层会把失败经 `reportEndpointAttempt` 报回来，
      // 那才是判断"通没通"的唯一依据（这里 await 到的只是"发起完了"）。
    }

    final attempt = _endpointsBook.attemptOf(endpoint);
    final ok = attempt?.ok == true;
    _requestResult = EndpointRequestResult(
      endpoint: endpoint,
      ok: ok,
      reason: ok ? null : attempt?.reason,
    );
    // **失败即回到自动**：点名只是一次性意图，不该把用户困在"只试这一个"。
    // 成功也清：连上之后要让自动队列（记住的 / 同网段的）重新成为常态。
    _requestedEndpoint = null;
    request(null);
    notifyListeners();
    return ok;
  }

  /// 清掉点名连接的结论（用户关掉那条提示时调）。
  void clearEndpointRequestResult() {
    if (_requestResult == null) return;
    _requestResult = null;
    notifyListeners();
  }

  /// 用户手填一条端点（地址校验由调用方做，见 `EndpointBook`）。
  ///
  /// **手填的也要标上是哪台电脑**：手填不走剪枝（用户意图永不自动删），但拨号时
  /// 要能把它排在"别的电脑"那一桶（`dialOrder`）——否则换机之后它仍会跟当前电脑
  /// 的地址抢时间。
  Future<void> addManualEndpoint(Endpoint endpoint) =>
      _endpointsBook.addManualEndpoint(_stampHost(endpoint));

  /// 给一条**还没标主机**的端点盖上当前配对电脑（不知道就原样返回）。
  Endpoint _stampHost(Endpoint endpoint) {
    final host = _hostIdOf?.call() ?? '';
    if (endpoint.hostId.isNotEmpty || host.isEmpty) return endpoint;
    return endpoint.withHost(host);
  }

  /// 删一条端点（自报的进隐藏集，手填的直接去掉）。
  Future<void> removeEndpoint(Endpoint endpoint) =>
      _endpointsBook.removeEndpoint(endpoint);

  /// 把藏掉的端点放回来（设置页的"已隐藏"区用）。
  Future<void> unhideEndpoint(String id) => _endpointsBook.unhideEndpoint(id);

  /// 拖动换位置（队列的顺序就是自动拨号的优先级）。
  ///
  /// 参数是**表下标**，且 [newIndex] 已经是"移动后的目标下标"（调用方负责把
  /// `ReorderableListView` 的"插入位置"换算成它 —— 那是个 UI 框架概念，
  /// 不该漏到这里）。
  Future<void> moveEndpoint(int oldIndex, int newIndex) =>
      _endpointsBook.moveEndpoint(oldIndex, newIndex);

  /// 手动挑一个端点当首选（设置页用）。**只改顺序，不删条目**。
  Future<void> preferEndpoint(Endpoint endpoint) =>
      _endpointsBook.preferEndpoint(endpoint);

  /// 某个端点**最近一次拨号**的结果（没有记录就没有结论 —— 不猜、不探测）。
  EndpointAttempt? attemptOf(Endpoint endpoint) =>
      _endpointsBook.attemptOf(endpoint);

  /// 全部端点的最近一次拨号结论（只读快照）。`dialOrder` 判"冷却中"读它。
  Map<String, EndpointAttempt> get endpointAttempts => _endpointsBook.attempts;

  /// 记一次拨号结果（由传输层报事实，见 `EndpointBook`）。
  void reportEndpointAttempt(Endpoint endpoint, EndpointAttempt attempt) =>
      _endpointsBook.reportEndpointAttempt(endpoint, attempt);

  // ---------------------------------------------------------------------------
  // 会话投影（`session.projections`，契约 §5.7）—— 一个方法打开全部只读面
  // ---------------------------------------------------------------------------

  /// 电脑侧的两个能力口（端口在 `core/host_rpc.dart`，实现在
  /// `wire/host_reads.dart` / `wire/host_writes.dart`）。
  ///
  /// 客户端兼作这个能力（`_SyncClient implements HostRpcHolder`，只多两个 getter），
  /// 所以这里按 `is` 取 —— 与 [disconnectLink] 对 `LinkControl` 是同一个手法，
  /// **`SyncClient` 接口一个成员都没加**（全仓二十多个替身因此不用跟着改）。
  ///
  /// 取不到的判据与错误文案只写在 `hostRpcOf` 一处（`HostCatalogs` / `FilePreview` 也用它）：
  /// 缺能力是装配错误，不是"这台电脑读不出东西"，所以抛而不是静默降级。
  HostReads get _reads => hostRpcOf(client).reads;

  /// 写口：**失败必须大声**（操作没进去不能装成功）。
  HostWrites get _writes => hostRpcOf(client).writes;

  /// 事件载荷的读法（纯解码，不碰连接）：投影要它来解 `data`，这一层不认识字段名。
  EventFields get _eventFields => hostRpcOf(client).eventFields;

  /// 最近一次读到的投影包（`null` = 还没读过 / 读不到）。
  ///
  /// **类型是解码结果，不是裸 map**：15 个键的键名与类型只在
  /// `wire/rpc/projections.dart` 里出现一次（解码那一层正好是"知道线上形状"的那一层），
  /// 值类型 `SessionProjections` 住在 `core/session_projections.dart`（端口要能返回它），
  /// 这里各面拿字段而不是 `values['x']`。连接器原样透传整包（不挑键）这一点没变。
  SessionProjections? _projections;

  /// 这一包是**哪个会话**的。
  ///
  /// 投影包没有版本号也没有会话字段（`session.projections` 的应答就是 `values`），
  /// 所以"它属于谁"只能在这里记。**换会话的那一刻**（新包还没落地）以及
  /// 新会话**读失败**时，都不许再把上一包当成当前的 —— 那会让统计条 / token /
  /// 权限档显示上一个会话的数字（真机上就是"进了子会话，数字还是父会话的"）。
  String? _projectionsSid;

  /// 当前会话的投影包；**不匹配就当作没有**（见 [_projectionsSid]）。
  SessionProjections? get projections =>
      _projectionsSid == _currentSid ? _projections : null;

  /// 读一次投影。**点开会话时调**（与 `refreshJobs` 同一步）。
  ///
  /// 失败只留声：投影读不到时那些只读面显示空态，而"整个会话打不开"更糟。
  @override
  Future<void> refreshProjections(String sid) async {
    final reply = await _readProjections(sid, what: '读取会话投影失败');
    final values = reply.value;
    // `notModified`：这一包与手里那份逐字相同 ⇒ 什么都不做（见 [refreshSessionRows]）。
    if (values == null) return;
    _applyProjectionValues(sid, values);
    client.commitSnapshot(reply.key);
  }

  /// 重读投影，但**同一会话不并发**（在飞那次跑完后补一次）。
  ///
  /// 合并规则本身搬到了 `data/projection_coalescer.dart`（尺寸棘轮只降不升，
  /// 那一格自成体系）。为什么要有这一层见那个文件的文件头。
  void _refreshProjectionsOnce(String sid) {
    if (_disposed) return;
    _projectionReads.request(sid);
  }

  /// 每次读投影走它：在飞不并发、攒一次。
  late final ProjectionCoalescer _projectionReads = ProjectionCoalescer(
    refreshProjections,
  );

  /// 只重读一个会话的**子智能体目录**（展开子级时的懒加载）。
  ///
  /// DSH 的 catalog 投影**只含直接子级**
  /// （`packages/subagent/subagent/src/catalog.ts:111-131`：
  /// "current direct-child rows in parent catalog event order"），
  /// 所以树是"直接子级 + 按需展开"，展开哪一级才读哪一级 ——
  /// 与 Web 的 `toggleBranch(childSessionId)` → `refreshProjection(child)`
  /// 同一条（`SubagentHeaderLineage.tsx:570-577`）。
  /// **不新增方法面**：读的还是 `session.projections`。
  ///
  /// 与 [refreshProjections] 的差别只有一处：当前会话之外，这里**不写**
  /// `_projections`（那一包是当前会话的统计条 / 标题 / 权限档的来源，
  /// 被某个子会话的投影覆盖会让统计条显示别人的数字）。
  Future<void> refreshSubagentCatalog(String sid) async {
    final reply = await _readProjections(sid, what: '读取子智能体目录失败');
    final values = reply.value;
    if (values == null) return;
    _applyProjectionValues(sid, values);
    client.commitSnapshot(reply.key);
  }

  /// 读一个会话的投影值包，**顺带把 `subagentCatalog` 落进目录三态**。  ///
  /// 返回 `notModified` = 这一包与手里那份逐字相同（**什么都没做**）；
  /// `value == null` = 这次没读到（失败已记进 [lastError]，目录进 `error` 态）。
  ///
  /// ## 为什么读之前先置 `loading`（但带摘要的刷新不置）
  ///
  /// "还没读到"与"读到空"在界面上必须是两句话：前者要等，后者要换地方找。
  /// Web 的判据在同一处（`SubagentHeaderLineage.tsx:465-467` 把 `idle` 当
  /// `loading`；`:212` 只在 `loading` **且 entries 空**时显示"正在加载"）。
  /// 置 `loading` 时**保留上一次的 entries** —— 刷新不闪空（同 Web `:244-245`）。
  ///
  /// **手里已经有这一包时不进 `loading`**：带着摘要去刷新，多半会得到"没变"，
  /// 那就不该先闪一下"正在加载"再退回原样（`notModified` 的判据是"什么都不动"）。
  Future<SnapshotReply<SessionProjections?>> _readProjections(
    String sid, {
    required String what,
  }) async {
    final key = snapshotKeyOf('session.projections', {'sid': sid});
    // **能力口在 try 之外取**：缺能力是装配错误（见 [_reads]），不该被下面那个
    // "读不到就显示空态"的兜底吞成"这台电脑投影是空的"。
    final reads = _reads;
    // "手里已经有这一包"的判据是**目录四态**（`ready` = 读到过），不是另记一份标记。
    final holdsValue = _subagentCatalogs.holds(sid);
    if (_disposed) {
      return SnapshotReply<SessionProjections?>.body(null, key: key);
    }
    if (!holdsValue) {
      _subagentCatalogs.begin(sid);
      if (!_disposed) notifyListeners();
    }
    try {
      final reply = await reads.projections(sid: sid);
      if (_disposed) {
        return SnapshotReply<SessionProjections?>.body(null, key: reply.key);
      }
      if (reply.notModified) {
        // **"没变"只在"手里真有这一包"时成立**：服务端说的是"你上次应用过的那份
        // 仍然是最新的"。手里没有却收到"没变"，说明摘要（提交于一次更早的成功）
        // 比内容活得久 —— 那**不能**让三态停在 `loading`：界面会永远转圈，
        // 而重试行只画在 `error` 态（`subagent_tree.dart` 的 `_ErrorRow`），
        // 于是连补救的入口都没有（2026-11-21 真机）。
        if (holdsValue) return reply;
        _subagentCatalogs.fail(sid);
        _recordError(what, StateError('服务端答"没变"，但手机手里没有这一包（摘要比内容活得久）'));
        return SnapshotReply<SessionProjections?>.body(null, key: key);
      }
      final values = reply.value;
      if (values == null) {
        // **形状不对也是失败**，不是"没有子智能体" —— 静默当空会让
        // "这台电脑没装 subagent 插件"与"我们没看懂回复"分不开。
        // （形状错已经在 `wire/rpc/projections.dart` 计过数了，这里只落错误态。）
        // 手里有内容时**保留它**：一次畸形回复不该把已经画出来的树擦掉。
        if (holdsValue) {
          _subagentCatalogs.keep(sid);
        } else {
          _subagentCatalogs.fail(sid);
        }
        _recordError(
          what,
          const FormatException('session.projections 的应答不是对象'),
        );
        return reply;
      }
      _subagentCatalogs.applied(sid, values.subagentCatalog);
      return reply;
    } catch (error) {
      // **兜住所有异常，不只 `ProtocolException`**（与 `refreshSessionRows` 同一条纪律）：
      // 解析出错 / 类型不对 / 超时都只该让"这一批只读面显示空态"，
      // 逃逸成未处理的异步错误会让 `openSession` 半途而废 ——
      // 症状是"会话打开了但统计条/权限档永远空着且不报错"。
      //
      // **失败保留上一次的内容**（状态仍是 `ready`）：清成 `failed` 等于把
      // "曾经读到过"改写成"从没读到过"，而服务端那边的摘要还在 —— 下一次
      // 带摘要的读取会得到"没变"，这一屏就再也拿不回正文。清空只在手里
      // 本来就没有内容时才有意义。规则本身在 `SubagentCatalogCache`。
      if (holdsValue) {
        _subagentCatalogs.keep(sid);
      } else {
        _subagentCatalogs.fail(sid);
      }
      _recordError(what, error);
      // 失败**不是**"没变"：交一个没有正文的 body，调用方据此什么都不应用，
      // 而错误已经进 `lastError`（与 `notModified` 的安静是两件事）。
      return SnapshotReply<SessionProjections?>.body(null, key: key);
    }
  }

  /// 把一次成功的投影读落进各面。
  ///
  /// **`_projections` 只写当前会话**：它是"当前会话那一包"（统计条 / 标题 /
  /// 权限档 / 队列的来源）。别名会话（子智能体）的投影覆盖它会让统计条
  /// 显示别人的数字 —— 2026-10-21 之前正是无条件覆盖的
  /// （笔记 §2.1 的既有缺陷）。
  void _applyProjectionValues(String sid, SessionProjections values) {
    if (sid == _currentSid) {
      _projections = values;
      _projectionsSid = sid;
      // 收件箱播种：插话判定要从此前的 splice 历史推出来，而投影里的
      // next-turn / next-step 列表正是那个历史的当前值。
      _seedInboxTracker(sid);
    }
    // **标题也在这个包里**（`title` 投影）。它是比 `session.list` 的投影提示
    // **更新**的那个来源：会话刚生成标题时列表提示还是旧的。
    // 只在非空时落——空值表示"还没有标题"，不该把列表提示擦掉。
    final title = values.title;
    if (title != null && title.isNotEmpty) _applySessionTitle(sid, title);
    if (!_disposed) notifyListeners();
  }

  // ---- 统计条（`tokenUsage` / `contextPressure` / `sessionStats` 三个投影）----

  /// token 用量。**认不出就是 null**，不猜 —— 猜一个就是把
  /// "看起来连着"当成"连着"。
  TokenUsage? get tokenUsage => projections?.tokenUsage;

  /// 会话统计（`sessionStats` 投影）。
  ///
  /// 字段与投影的 wire view 逐字对应
  /// （`packages/session/session-stats/src/projection.ts:72-81`）——
  /// `decodeMs` / `decodeTokens` 是输出速率的唯一来源，缺了它
  /// 手机就算不出 Web 上那个 `75 tok/s`；`ttftMs` / `ttftSteps`
  /// 是统计 sheet 里 TTFT 那一行的来源。
  SessionStats? get sessionStats => projections?.sessionStats;

  /// 轮次大纲（`turnOutline` 投影，wire view 是 `[{turn, seq, prompt, response}]`）。
  ///
  /// 形状逐字对应 DSH 的 `session-turn-outline/src/projection.ts:61-75`
  /// （`turnOutlineEntriesSchema`）。**轨迹页的账本用它**：一轮一行，
  /// `prompt` 是用户那句的预览、`response` 是助手回复的预览。
  ///
  /// 拿不到（没这个投影 / 形状不对）就是空表 —— 轨迹页显示空态，
  /// 不造一份假的（2026-10-15 删掉 `_sampleRows` 的理由）。
  List<TurnOutlineEntry> get turnOutline =>
      projections?.turnOutline ?? const [];

  /// 轨迹时间轴（`trajectory` 投影）。
  ///
  /// **手机一个时间减法都不做**：每轮 / 每步的 `durationMs` 由电脑侧折好
  /// （连接器 `src/dsh/trajectory.ts`），这一层只认形状（`model/trajectory.dart`）。
  /// 2026-10-22 之前 `data/projection.dart` 拿同一批事件在本批内做减法，
  /// 跨批（`turn/start` 在更早一页）就退化成"不到 1 秒" —— 那一处已删除。
  ///
  /// 返回 `null` = **这台电脑没给时间轴**（键缺席 / 形状不对）；空视图 =
  /// 给了但还没有轮。界面上这是两句不同的话。
  ///
  /// 解析已在 `wire/rpc/projections.dart` 做过（随那一包一起解），
  /// **按包缓存为了"换包才重算"**：`identical` 判断的是"这一包换没换"。
  TrajectoryView? get trajectory {
    final source = projections;
    if (identical(source, _trajectorySource)) return _trajectory;
    _trajectorySource = source;
    _trajectory = source?.trajectory;
    return _trajectory;
  }

  SessionProjections? _trajectorySource;
  TrajectoryView? _trajectory;

  /// 某一轮的时间轴（对话流的过程摘要读它取用时）。
  ///
  /// 取不到就是 `null` —— 界面照"用时未知"渲染，不补零、不估。
  TrajectoryTurn? trajectoryTurnOf(int turn) => trajectory?.turnOf(turn);

  /// 上下文三段分段（`contextBreakdown` 投影，wire view 就是三项）。
  /// **启发式估算**（DSH 的文件头原话 "Heuristic composition"）——
  /// 界面照 Web 标 `~`。三项全 0 时当没有（那与"没有这个投影"在界面上
  /// 同一表现：上下文 sheet 只画百分比条，不画分段图例）。
  ContextBreakdown? get contextBreakdown => projections?.contextBreakdown;

  /// 上下文占用压力（`contextPressure` 投影）。三个字段都没有就是 `null`。
  ///
  /// `contextWindow` 是**分母**：没有它"占了多少"无解，而 Web 的
  /// `ContextMeter` 同样在只有分子时不渲染。
  ContextPressure? get contextPressure => projections?.contextPressure;

  // ---- 权限档（`permission.catalog` 目录 + `permissions` 投影的当前值）----

  /// 权限预设目录（`permission.catalog`，原样过线）。
  ///
  /// **拿不到就是 null** —— 手机显示"拿不到目录"，不摆三档手抄的名字
  /// （2026-10-15 之前输入栏的权限档正是三个写死的枚举值）。
  /// 预设表是**部署可配**的（DSH `bundle/base/cordis.patch.yml:262-271`），
  /// 手抄一份就是第二份真值。
  PermissionCatalog? get permissionCatalog => _catalogs.permissionCatalog;

  /// 当前会话的权限档（`permissions` 投影的 `currentValue`）。
  ///
  /// **认不出就是 null**：投影没注册（这台电脑没装权限插件）与
  /// "这一帧没有这个键"是同一件事，而正确表现都是"不知道"——
  /// 界面显示空态，不猜一个档位。
  ///
  /// 不另判 `_currentSid == null`：`projections` getter 判的就是**这一包属于谁**，
  /// 没选中会话时它必然给 null（`_projections` 与 `_projectionsSid` 同批写）。
  String? get permissionValue => projections?.permissionValue;

  /// 图片附件的**宿主上限**（`imageLimits` 投影）。
  ///
  /// `null` = 这一包没有这个键（老连接器没注册投影 / 还没读到）⇒
  /// **不前置拦**，靠 DSH 自己的拒绝码（`IMAGES_TOO_LARGE` / `TOO_MANY_IMAGES`）。
  /// 由来与"为什么手机不写死这些数"见 `model/image_limits.dart` 的文件头。
  DshImageLimits? get imageLimits => projections?.imageLimits;

  /// 当前目标（`goal` 投影，DSH 的「目标条」那一格）。
  ///
  /// **`null` = 不画条**，它盖住三种情况：线上是 `null`（没设过 / 清掉了）、
  /// 这一包没有这个键（老连接器 / 没装目标插件）、形状认不出。
  /// `phase == complete` 也解析得出一个值，但那是**界面**不画
  /// （`GoalView.visible`）—— 判据分在两处是因为"已完成"与"读不懂"在
  /// 投影层必须分得开（`model/goal.dart` 的 [parseGoalView]）。
  ///
  /// **不含 `activation`**：那是进程内状态（`goal/src/types.ts:66`），
  /// 手机没有那条 Remote 读，所以 active 一律当已激活（见 `docs/subsystems/goal-bar.md` §2）。
  GoalView? get goal => projections?.goal;

  /// 存一份预设目录（连接器 `permission.catalog` 的应答）。转发给 [HostCatalogs]。
  void setPermissionCatalog(PermissionCatalog? catalog) =>
      _catalogs.setPermissionCatalog(catalog);

  /// 切这个会话的权限预设。**与 Web 同一条写路径**：
  /// DSH 的 `/permission <档位>` 斜杠命令
  /// （`packages/interaction/permission-presets/src/index.ts:255-276`，
  /// DSH 注释原话 "the one write path a web client uses"），Web 侧经
  /// `remote.commands.execute` 调它
  /// （`packages/client/ui-permission-presets/src/client/index.ts:126`）。
  ///
  /// 切完立刻重读一次投影：当前值在 `permissions` 投影里，
  /// 而投影只在打开会话时拉过一次 —— 不重读就要等下次开会话才变。
  ///
  /// @returns 电脑侧的结论；`null` = 这次调用没成功（原因在 [lastError]）。
  Future<CommandOutcome?> switchPermission(String preset) async {
    final sid = _currentSid;
    if (sid == null) return null;
    try {
      // 方法名、参数形状与`{matched, execution?}` 的回执都在 `wire/rpc/permission.dart`。
      final switched = await _writes.switchPermission(
        sid: sid,
        preset: preset,
        requestId: newRequestId('perm'),
      );
      if (switched == null) {
        // 回执认不出：**如实报错**，别让界面读上一条错误（`_commandOutcomeOf` 的旧账）。
        _recordError('切换权限档失败', StateError('电脑侧的命令应答形状认不出'));
        return null;
      }
      if (_disposed) return null;
      if (switched.succeeded) await refreshProjections(sid);
      return switched;
    } catch (error) {
      // **兜住所有异常，不只 `ProtocolException`**（与 `refreshSessionRows`
      // 同一条纪律）：解析出错 / 形状不对 / 超时都不该逃逸成未处理的异步错误。
      _recordError('切换权限档失败', error);
      return null;
    }
  }

  /// 跑一条斜杠命令（`command.execute`）。
  ///
  /// **与 Web 同一个 DSH 方法**：`commands.execute`
  /// （`packages/interaction/commands/src/index.ts:360` 的 `@Remote`），Web 侧
  /// `SessionFace.command(line)` 落到 `remote.commands.execute(sessionId, line, [])`
  /// （`session-controller/src/client/sessions/session.ts:388`）。
  ///
  /// 参数是 `{sid, line}`：**`agentId` 由连接器从 `sid` 解析**（Typert 的线上键是
  /// `agentId`，见 `tools.md` 铁律①），手机不传 agent id。附件恒为空数组 ——
  /// 这一版命令不随附件发送（契约 §5.7）。
  ///
  /// @returns 电脑侧的结论；`null` = 这次没跑成（原因在 [lastError]）。
  /// `matched == false` **不是失败**：那是"电脑上没这条命令"（DSH 的 `execute`
  /// 回 `undefined`），调用方按 Web 的同一条推导退成普通消息（`model/command.dart`）。
  Future<CommandOutcome?> executeCommand(String line) async {
    final sid = _currentSid;
    if (sid == null) return null;
    try {
      // 方法名 / 参数形状 / 回执形状都在 `wire/rpc/command.dart`。
      final outcome = await _writes.executeCommand(
        sid: sid,
        line: line,
        requestId: newRequestId('cmd'),
      );
      if (outcome == null) {
        // 形状认不出也要留声：只回 null 的话，调用方读到的 lastError 会是上一条错误。
        _recordError('执行命令失败', StateError('电脑侧的命令应答形状认不出'));
        return null;
      }
      return outcome;
    } catch (error) {
      _recordError('执行命令失败', error);
      return null;
    }
  }

  // ---- 子智能体（`subagentCatalog` 投影）----

  /// 每个会话读到的目录（sid → 四态 + 内容）。**迁移规则只在
  /// `data/subagent_catalog_cache.dart` 一处**（含"失败保留上一次内容"那条）。
  final SubagentCatalogCache _subagentCatalogs = SubagentCatalogCache();

  /// 一个会话的子智能体目录（**直接子级**，四态见 [SubagentCatalog]）。
  ///
  /// **没读过 ⇒ `never`，不是 `loading`**（2026-11-21 真机）：给 `loading` 等于
  /// 声称"有一条读取在飞"，而并没有 —— 面板于是永久转圈，且手里没有一处事实能
  /// 回答"到底有没有人在读"。`never` 让"该谁发起"可判定：面板被看见时由
  /// `HostStateTrigger.panelVisible` 那一列发起。
  ///
  /// **空表不等于"没有子智能体"**：判空看 `isKnownLeaf`（`ready` + 空）。
  SubagentCatalog subagentCatalogOf(String sid) => _subagentCatalogs.of(sid);

  /// 在**已读到的目录**里找 [sid] 这一行，返回它所在的父级 sid（找不到 = `null`）。
  String? subagentParentOfCatalogEntry(String sid) =>
      _subagentCatalogs.parentOf(sid);

  /// 打断：取消当前轮次但**保留待处理收件箱**。
  ///
  /// 走 `session.cancel`（与 Web 同一个 DSH 方法，`@Remote('cancel')`，
  /// `session-controller/src/index.ts:472`）。DSH 的注释原话是"Cancel one
  /// active Agent turn without dropping its pending inbox"—— 排队中的消息
  /// 不会被这一次取消丢掉，所以它安全地当"停止"用。
  /// **不带幂等键**（契约 §5.7 那一列是空的）：取消没有第二次副作用。
  ///
  /// @returns 成功与否；失败原因在 [lastError]。
  Future<bool> cancel(String sid) async {
    try {
      await _writes.cancelSession(sid: sid);
      return true;
    } on ProtocolException catch (error) {
      _lastError = error;
      if (!_disposed) notifyListeners();
      return false;
    }
  }

  // ---- 发送（界面层发消息的唯一入口：`ui/` 不 import `wire/`）----

  /// 发一条人写的消息（`session.prompt`，契约 §5.7）。
  ///
  /// **失败照原样抛**（输入栏据此说"发送失败：…"）：吞掉它会让用户以为发出去了，
  /// 而那条消息从未进会话。方法名 / 参数形状在 `wire/rpc/session.dart`，
  /// 界面只知道"发一条消息"。
  Future<void> sendPrompt({
    required String sid,
    required List<Object?> content,
    required String mode,
    required String requestId,
  }) => _writes.sendPrompt(
    sid: sid,
    content: content,
    mode: mode,
    requestId: requestId,
  );

  /// 给**子会话**发一条消息（`subagent.prompt`）。
  ///
  /// 子会话直接吃 `session.prompt` 会被宿主拒成
  /// `internal: session "…" is owned by subagent routing`（2026-10-21 真机实测），
  /// 所以这是另一个方法名，不能与 [sendPrompt] 合并。
  Future<void> sendSubagentPrompt({
    required String sid,
    required List<Object?> content,
    required String mode,
    required String requestId,
  }) => _writes.sendSubagentPrompt(
    sid: sid,
    content: content,
    mode: mode,
    requestId: requestId,
  );

  // ---- 排队消息（`inbox` 投影的 next-turn 段）----

  /// 当前会话排队中的消息（**按 sid 取**：投影包是最近一次读的那个会话的）。
  ///
  /// 队列**不是新方法** —— 它是 `inbox` 投影的一段，随 `session.projections`
  /// 到手机（契约 §5.7 已把 `inbox` 列进核实过的键）。插进当前轮次的
  /// `next-step` 段不列（Web 同一条：那已经生效了，不在队列里）。
  List<QueueItem> queueOf(String sid) {
    // **两个条件不是同一件事**：这里判"调用方问的是谁"，`projections` getter 判
    // "这一包属于谁"（`_projectionsSid == _currentSid`）。少了这一行，问别的会话
    // 会拿到当前会话的队列（`queue_dock_test.dart` 的"队列按 sid 取"盯着它）。
    if (_currentSid != sid) return const [];
    return parseQueueItems(projections?.inbox);
  }

  /// 变异一个排队项（编辑 / 删除 / 插话）。
  ///
  /// 走 `session.updateQueue`（与 Web 排队 dock 同一个 DSH 方法）。
  /// **成功失败都重读一次投影**：队列变化不走投影推送（它乘
  /// `agent/inbox/spliced` 会话事件到手机，而投影只在打开会话时读一次），
  /// 所以不重读就要等下次开会话才变。失败时重读同样必要 ——
  /// `session/steer-unavailable` / `session/queue-item-not-found` 的语义
  /// 正是"队列已经变了，刷新"。
  ///
  /// @returns 成功与否；失败原因在 [lastError]。
  Future<bool> updateQueue(
    String sid,
    String itemId,
    QueueActionKind kind, {
    String? text,
  }) async {
    try {
      await _writes.updateQueue(
        sid: sid,
        itemId: itemId,
        action: switch (kind) {
          QueueActionKind.edit => {
            'kind': 'edit',
            'content': [
              {'type': 'text', 'text': text ?? ''},
            ],
          },
          QueueActionKind.remove => {'kind': 'remove'},
          QueueActionKind.steer => {'kind': 'steer'},
        },
        requestId: newRequestId('q'),
      );
      return true;
    } on ProtocolException catch (error) {
      _lastError = error;
      if (!_disposed) notifyListeners();
      return false;
    } finally {
      // 成功失败都重读：见方法头。`_disposed` 时 `refreshProjections` 自己早退。
      await refreshProjections(sid);
    }
  }

  // ---- 插话判定（DSH `SteeringHistory` 的忠实移植）----

  /// 每个会话的收件箱追踪器（`sid → tracker`）。
  ///
  /// **为什么需要它**：一条 `user/message` 是不是"插话"（轮次跑到一半从
  /// next-step 收件箱插进去的），只看它自己看不出来 —— 判据在它前面的
  /// `agent/inbox/spliced` 事件里。DSH Web 用的是同一个算法
  /// （`ui-chat/src/client/model/steering-history.ts`）：从 next-step 里
  /// **被 claim 掉**的 id，随后作为 `user/message` 到达时就是插话。
  final Map<String, _InboxTracker> _inboxTrackers = {};

  /// 打开会话时用投影里的当前收件箱播种追踪器（否则恢复会漏掉早先的 splice）。
  void _seedInboxTracker(String sid) {
    final inbox = projections?.inbox;
    if (inbox is! Map) return;
    _inboxTrackers
        .putIfAbsent(sid, () => _InboxTracker())
        .seed(Map<String, Object?>.from(inbox));
  }

  // ---------------------------------------------------------------------------
  // 后台任务（契约 §7 的 job.* / §5.3 的 job 帧）
  //
  // **状态全在 `data/job_book.dart`**：四个表、桶的归属规则、终态单向合并都在那里。
  // 这一段只做两件事：转发读面，与本层的编排（网络端口 + 通知）。
  // ---------------------------------------------------------------------------

  final JobBook _jobs = JobBook();

  /// 当前会话的后台任务（按 sid 分桶：切会话看的是那一会话的任务）。
  List<JobRow> jobsOf(String sid) => _jobs.jobsOf(sid);

  /// 某个任务已收到的输出文本（没有订阅过就是空串）。
  String jobOutput(String jobId) => _jobs.outputOf(jobId);

  /// 某个任务的订阅问题；`null` = 没问题。
  String? jobError(String jobId) => _jobs.errorOf(jobId);

  bool isJobFollowed(String sid, String jobId) => _jobs.isFollowed(sid, jobId);

  /// 拉一次任务清单。**只在进服务态与切会话时调** —— 它是一次性快照，
  /// 后续变化走 `job` 帧的 `status`。
  @override
  Future<void> refreshJobs(String sid) async {
    // **能力位还没读到，就先等那一次读取**（上一轮留下的假故障）：
    // `_jobsAvailable` 的默认值是「有」（老连接器照样能拉，见 `wire/rpc/repo.dart`），
    // 所以它**不是这台电脑的答复**。首屏那条路是「九项并行发起 → 只等行 → 落点」，
    // 落点开会话时 `repo.info` 往往还没回来 —— 本来要在它的答复之后才能决定发不发。
    //
    // 等的是**首屏批次已经发起的那一次**（`HostStateRefresher.inFlightOf`），
    // 不是新造一次读取，也不是新的触发点：没有在飞就不等 ——
    // "从未读过 `repo.info`"的路径（单测 / 老流程）照旧发，不会变成静默不发。
    //
    // Note: 取舍与被否方案（把 openSession 的触发整体后移 / 未知一律不发）
    // 见 `.agents/notes/implemented/2026-11-12-caps-settlement.md`。
    if (!_repoInfoKnown) {
      final inFlight = _hostState.inFlightOf(HostStateKey.repoInfo);
      if (inFlight != null) await inFlight;
    }
    // **缺服务就不发**：没装 jobs 的部署里连接器根本不挂 `job.*`
    // （`connector/src/handlers.ts:1582`），发出去只会拿 `connector/unsupported`，
    // 而它会被画成"任务读取失败"—— 把缺服务画成故障。
    if (!_jobsAvailable) return;
    // **先建桶再早退**：`job` 帧不带 sid，只能靠"这个会话有桶"归位。
    // 桶不存在时帧会被丢 —— 而表现是"任务在跑但没有输出"，最难查的那类。
    _jobs.ensureBucket(sid);
    // 形状（`{jobs: [...]}` 与一行任务）在 `wire/rpc/job.dart`。
    final reply = await _reads.jobList(sid: sid);
    // 没变 ⇒ 桶里已经是这一包（任务表只在任务增删 / 落终态时变）。
    if (reply.notModified) return;
    final rows = reply.value;
    if (_disposed || rows == null) return;
    client.commitSnapshot(reply.key);
    // 快照合并的规则（终态单向）只在 `core/job.dart`，这里只给桶。
    _jobs.applySnapshot(sid, rows);
    // 任务清单是一次性快照，但"该不该提醒"要跟着重算：进服务态时那批刚结束的
    // 任务正是要靠这一下贴上（否则要等下一个无关事件才提醒）。
    _syncNotices();
    notifyListeners();
  }

  /// 展开一个任务：订阅它的输出流。
  ///
  /// **幂等**：同一个 `(sid, jobId)` 重复 follow 由电脑侧合流，但本地也要挡一次，
  /// 否则 UI 上会出现"点了两下、输出翻倍"。
  Future<void> followJob(String sid, String jobId) async {
    if (!_jobs.markFollowed(sid, jobId)) return;
    try {
      // **应答不读**：开流的作用在服务端，输出走 `job` 帧。
      await _writes.followJob(sid: sid, jobId: jobId);
    } on ProtocolException catch (error) {
      // 订阅没开成：把本地标记撤掉，否则 UI 会显示"已订阅"却永远没有输出。
      _jobs.markUnfollowed(sid, jobId);
      _jobs.setError(jobId, error.message);
      notifyListeners();
    }
  }

  /// 收起一个任务：退订。
  Future<void> unfollowJob(String sid, String jobId) async {
    _jobs.markUnfollowed(sid, jobId);
    try {
      await _writes.unfollowJob(sid: sid, jobId: jobId);
    } on ProtocolException catch (error) {
      _jobs.setError(jobId, error.message);
    }
    notifyListeners();
  }

  /// 停一个任务。**走宿主的人类发起门面**，返回电脑侧的结论。
  Future<String?> killJob(String sid, String jobId) async {
    try {
      return await _writes.killJob(sid: sid, jobId: jobId);
    } on ProtocolException catch (error) {
      _jobs.setError(jobId, error.message);
      notifyListeners();
      return null;
    }
  }

  /// 把一条 `job` 帧应用到状态（四种 kind 的形状在 `core/job.dart`）。
  void _applyJobFrame(JobFrame frame) {
    // `fallbackSid` = 老连接器不带 sid 时的退路（归到当前会话，且只在桶已存在时）。
    final maybeRemind = _jobs.applyFrame(frame, fallbackSid: _currentSid);
    // 任务行变化是"该不该提醒"的输入（后台任务完成通知）。
    // **只有开任务 / 状态帧要重算**：输出帧按 chunk 计，跟着算一遍提醒太浪费。
    if (maybeRemind) _syncNotices();
    notifyListeners();
  }

  final Map<String, SessionStore> _stores = {};

  /// 会话列表。**标题只有电脑侧一个来源**：`session.list` 行的投影提示
  /// （`projections.values.title`），打开会话后再由 `title` 投影与会话事件流里的
  /// `session/title` 更新（见 [_applySessionTitle]）。
  List<SessionSummary> _sessions = const [];

  /// 当前打开的会话（`null` = 在列表页）。
  String? _currentSid;

  ConnectionStateView _connection = ConnectionStateView.idle;

  /// 最近一次错误（界面显示用；`null` = 没有）。
  ProtocolException? _lastError;

  /// **这条连接为什么被关掉**（来自客户端的诊断面；`null` = 没关过）。
  ///
  /// 必须暴露到界面：真机上出现过"列表恒空 + 反复重连"，而**两端日志都看不出原因** ——
  /// 因为原因一直存在 `SyncClientProbe.lastProtocolError` 里，而那是"只给测试用"的字段。
  /// 一个只给测试看的诊断面，在真机上等于没有诊断面。
  String? get connectionDiagnosis {
    // `SyncClientProbe` 与 `SyncClient` 是**两个独立接口**（前者是诊断面，
    // 故意不并进产品接口 —— 免得界面层顺手去解析帧）。所以这里不能靠
    // `is SyncClientProbe` 收窄（`client` 的静态类型是 `SyncClient`，两者无子型关系），
    // 得显式转一次。
    final probe = client is SyncClientProbe ? client as SyncClientProbe : null;
    if (probe == null) return null;
    final error = probe.lastProtocolError;
    if (error != null) return '${error.code.wire}：${error.message}';
    // **握手失败排在"对端关闭"之前**：它是更具体的原因 ——
    // 握手失败也会导致连接被关，先看更具体的那一个（真机上"每 10 秒重连"就是它）。
    final handshake = probe.lastHandshakeFailure;
    if (handshake != null) return '握手失败（$handshake）';
    final silent = probe.lastHalfOpenSilentMs;
    if (silent != null) return '判为半开（沉默 ${silent}ms）';
    // **断开但没有任何协议错误** —— 真机上"每 10 秒重连"就是这种。
    // 关闭码与理由是唯一的线索，必须显示出来。
    final code = probe.lastCloseCode;
    final reason = probe.lastCloseReason;
    if (code != null || reason != null) {
      return '连接被关闭（code=${code ?? '无'}${reason == null ? '' : '，$reason'}）';
    }
    return null;
  }

  StreamSubscription<ConnectionState>? _stateSub;
  StreamSubscription<JobFrame>? _jobSub;
  StreamSubscription<SessionStatus>? _statusSub;
  StreamSubscription<HostStateChanged>? _hostStateSub;
  final Map<String, StreamSubscription<SessionDelta>> _deltaSubs = {};

  /// 交互信号流（契约 §6.3：待处理集合是会话事件的投影）。
  ///
  /// **广播**流：UI 的接管队列要听，会话列表的角标也要听。
  final StreamController<InteractionSignal> _interactions =
      StreamController<InteractionSignal>.broadcast();

  bool _disposed = false;

  /// 交互信号（开一个待处理项 / 收束一个）。
  Stream<InteractionSignal> get interactions => _interactions.stream;

  /// 会话列表（只读快照）。
  List<SessionSummary> get sessions => _sessions;

  /// 按别名取一个会话；没有就 `null`。
  ///
  /// 输入栏的模型名走它（`chat_page.dart` 的 `_modelLabel`）——
  /// 直接从 `sessions` 里 `firstWhereOrNull` 会让"当前会话不在列表里"变成一个异常，
  /// 而那是正常情况（刚 `openSession` 一个还没被 `session.list` 刷到的会话）。
  SessionSummary? sessionOf(String sid) => _sessionIndexMap()[sid];

  /// `_sessions` 换成新列表的**同一性**判据 + 按 sid 的索引。
  ///
  /// ## 为什么用"身份"而不是在每个赋值点重建
  ///
  /// `_sessions` 在 7 个地方被整体替换（列表刷新 / 新建会话 / 计数更新 / 标题更新…），
  /// 逐个去记得重建索引 = 7 个会漏的地方。这里只认"列表对象换了没有"：
  /// 换了就重建一次（O(n)），没换就 O(1) 查 —— 换来的是**少 7 个必须同步的入口**。
  ///
  /// 它替掉的是原来每次调用都线性扫（10 处调用点，其中几处在 `build` 里）。
  Map<String, SessionSummary> _sessionIndexMap() {
    if (!identical(_indexedSessions, _sessions)) {
      _indexedSessions = _sessions;
      _sessionIndex = <String, SessionSummary>{
        for (final s in _sessions) s.sid: s,
      };
    }
    return _sessionIndex;
  }

  List<SessionSummary>? _indexedSessions;
  Map<String, SessionSummary> _sessionIndex = const {};

  /// 当前会话的条目（只读快照；没打开会话时是空表）。
  List<ChatItem> get items =>
      _currentSid == null ? const [] : _storeOf(_currentSid!).items;

  /// 当前会话里**被改动过的文件**（右侧「文件」面板用）。
  ///
  /// 数据来源是工具调用本身：`write` / `edit` / `str_replace_editor` 的参数形状
  /// 满足条件时，`changedPathOf` 给出路径（判据照 DSH 的 `mutationPath`，
  /// `ui-deliverables/src/client/turn-deliverables.ts:61-77`）。
  /// 这是 **model-free** 的 —— 不靠模型自述，靠真实调用。
  ///
  /// **但"这一轮改了什么"最终以电脑的记录为准**：真实文件、行数增减、二进制与超大
  /// 的判定都在宿主的 `workspace-changes`（`workspace-changes/src/types.ts:25-76`）。
  /// 手机这一份是**过渡期的来源**（协议里还没有 `file.changes`，见方案笔记批 C）；
  /// 桌面记录过线后，改动卡与差异面板改读它，`changedPath` 只留给正文提及当词表。
  ///
  /// 去重：同一路径多次改动只留一行，**取最后一次的统计**（最新事实）；
  /// 顺序按"最后一次改动"从新到旧 —— 面板的第一行应该是刚动过的那个。
  ///
  /// ## 为什么要缓存（2026-10-20）
  ///
  /// 它是**每次 build 都会被问**的：`_sideHeader()` 与 `_fileBody()`
  /// 在 `ChatPage.build` 里各问一次（`_sideHeader()` 里还问了两次）。
  /// 而它要扫**全部条目**。八千条事件时那是每帧几万次判断 ——
  /// 流式输出期间每秒几十帧，白烧 CPU。
  ///
  /// 失效判据用**列表同一性**：`SessionStore` 每次归并都换成新的
  /// `List.unmodifiable`（`session_store.dart:118`），所以
  /// `identical` 为假等于"条目真的变了"；没变就复用上次的结果。
  /// 这比加一个 `revision` 计数更稳 —— 少一处可能与真实状态漂移的真值。
  List<({String path, ({int added, int removed})? stat})> get changedFiles =>
      _derivations.changedFiles;

  // ---- 模型（`session/modelCatalog` + `modelSelection` 投影）----

  /// 模型目录（`session/modelCatalog`，DSH `buildModelCatalog` 的真形状解析）。
  ///
  /// **拿不到就是 null** —— 手机显示"未选择"，不手抄第二份名单
  /// （2026-10-15 之前 picker 里是四个写死的模型名）。
  /// 2026-10-17 修：解析器原来认的是一个臆想形状（`List<{provider, models}>`），
  /// 而真形状是 `{default, routableProviders, groups, failures}` —— 顶层是对象，
  /// 于是目录在生产里**一次都没解析成功过**。详见 `model/model_catalog.dart` 文件头。
  ModelCatalog? get modelCatalog => _catalogs.modelCatalog;

  /// 当前会话的模型（`modelSelection` 投影，`next ?? lastUsed`）。
  ///
  /// 取的是 [SessionSummary.model]，而那一项**优先来自行的投影提示**
  /// （`app/lib/wire/rpc/session.dart` 的 `readSessionRow`：`values.modelSelection`
  /// 先于行顶层 `model`）—— 子会话没有活 agent，只有这条能给出模型。
  /// 输入栏的模型名 / 推理等级 / 模型选择面板的"当前"标记都走这里，不各自取。
  ///
  /// **会话没记录选择时回落宿主默认**（桌面 `directory.ts:162,180`：
  /// `projected.next ?? catalog.value.default`；会话侧也活跟随默认，
  /// `api/session-controller/src/agent.ts:464-472`）。少了这一档，
  /// 新会话就显示「请选择模型」—— 而桌面从不显示它，因为默认一直在。
  /// 目录拿不到时 `defaultSelection` 是空 provider/model：照实返回 null
  /// （界面说"拿不到"，不编一个）。
  ModelRef? get currentModel {
    final sid = _currentSid;
    if (sid == null) return null;
    final recorded = sessionOf(sid)?.model;
    if (recorded != null) return recorded;
    final fallback = _catalogs.modelCatalog?.defaultSelection;
    if (fallback == null) return null;
    if (fallback.provider.isEmpty || fallback.model.isEmpty) return null;
    return fallback;
  }

  /// 切这个会话的模型。**与 Web 用同一个 DSH 方法**（`session/select-model`），
  /// 没有第二套接口 —— 已核实 Web 侧调的就是它
  /// （`packages/client/ui-model-selection/src/client/directory.ts:98`）。
  ///
  /// 语义（`packages/core/agent-default-model/src/index.ts:82-94` + README）：
  /// ① **当前会话**立即生效（README: "Session-specific selection takes
  ///    precedence in the consumer"）；
  /// ② **以后新建的** agent 默认用它；没有 configEditor 时这步是 no-op；
  /// ③ **不改别的会话**。
  /// 所以"新会话默认跟随"是 Web 一直有的行为，不是副作用。
  ///
  /// @returns 电脑侧归一后的选择（可能与请求略有出入，如补上默认 effort）
  Future<ModelRef?> selectModel({
    required String provider,
    required String model,
    String? reasoningEffort,
  }) async {
    final sid = _currentSid;
    if (sid == null) return null;
    try {
      final selected = await _writes.selectModel(
        sid: sid,
        provider: provider,
        model: model,
        reasoningEffort: reasoningEffort,
        requestId: newRequestId('sel'),
      );
      // 切完立刻重拉一次清单：`session.list` 的行带 `model` 字段，
      // 而输入栏的模型名走的是它。不拉就要等下一次自然刷新才变。
      // **走登记表的 `ownWrite` 列**（要的是哪份快照，登记表说得比这里准）。
      if (!_disposed) await refreshAfterOwnWrite();
      if (_disposed) return null;
      // **认不出回执就用刚发出去的那个值**：切模型是写操作，"我请求了 X、
      // 回执读不出"时显示 X 比显示「未选择」更接近事实（这不是猜电脑侧的状态，
      // 是复述我们自己的请求）。回执读不出已经计数了一次。
      return selected ??
          ModelRef(
            provider: provider,
            model: model,
            reasoningEffort: reasoningEffort,
          );
    } on ProtocolException catch (error) {
      _lastError = error;
      if (!_disposed) notifyListeners();
      return null;
    }
  }

  /// 当前会话 id。
  String? get currentSid => _currentSid;

  /// 当前会话的标题（顶栏用）。
  ///
  /// **与列表逐字同一条链**（[SessionSummary.displayTitle]：投影提示标题 →
  /// 「未命名」）。顶栏与列表必须是同一个字符串——2026-10-15 的真机反馈
  /// ("名字对了，但我点进去会话名字又变了"）就是两个真值源（列表读提示、
  /// 顶栏读本地从条目推导的标题）各自算出不同名字。
  ///
  /// 2026-10-16 把最后的本地推导兜底也删了：`displayTitle` 永不为空
  /// （最差也是「未命名」），所以"兜底"只在会话不在 `_sessions` 里时生效 ——
  /// 而那时它给出的是一个**列表里看不见的名字**，正是分叉的由来。
  /// 会话不在列表里（刚建还没刷新）时顶栏显示 null，由界面退到 'DSH'。
  String? get currentTitle {
    final sid = _currentSid;
    if (sid == null) return null;
    final row = _sessions.where((s) => s.sid == sid).firstOrNull;
    if (row == null) return null;
    // 同一道门：拿得出来西就不是新会话（见 [sessionBlankOf]）。
    if (!sessionBlankOf(sid)) return row.displayTitleOfHistory;
    return row.displayTitle;
  }

  // ---- 设备本地 UI 状态（`data/ui_state.dart` 的消费者）----
  //
  // 这几条是"会话级/列表级"的状态，**它们不属于 widget**：关一次抽屉、
  // 切一次会话、重启一次 App 都不该丢。落盘与迁移全在 `UiStateStore` 里，
  // 这里只做内存缓存与转发（`notifyListeners` 只发给真正变化的那一次）。

  /// 一个会话的页签 id（`chat` / `trajectory`）；`null` = 还没读过（UI 回 `chat`）。
  String? viewOf(String sid) => _views[sid];

  /// 切页签。存的是**注册项 id**，不是下标（桌面 `ui-conversation/src/client/stores.ts:23-25`）。
  Future<void> setView(String sid, String viewId) async {
    if (_views[sid] == viewId) return;
    _views[sid] = viewId;
    if (!_disposed) notifyListeners();
    await _uiState?.setView(sid, viewId);
  }

  /// 工作区组展开态（键为 `workspaceId` 或分组 `label`）；`null` 按展开处理。
  bool? drawerExpandedOf(String groupKey) =>
      _uiState?.drawerExpandedOf(groupKey);

  Future<void> setWorkspaceExpanded(String groupKey, bool expanded) async {
    final pending = _uiState?.setWorkspaceExpanded(groupKey, expanded);
    if (!_disposed) notifyListeners();
    await pending;
  }

  /// 一个会话的草稿正文（**旁路**：不进 `notifyListeners`）。
  ///
  /// 草稿的活文本由 `ChatPage` 的 `TextEditingController` 持有；这里只负责读盘
  /// 与"记一次击键"。为什么不放进 `AppModel` 通知：`notifyListeners()` 同步遍历
  /// 全部监听者（`foundation/change_notifier.dart:410-451`），草稿一进去就是
  /// 每击键整页重建（设计 §3）。
  Future<String?> draftOf(String sid) async {
    final ui = _uiState;
    if (ui == null) return null;
    return ui.sessionDraftOf(sid);
  }

  /// 记一次击键（防抖在 `UiStateStore` 里，默认 300ms）。
  void noteDraft(String sid, String text) => _uiState?.noteDraft(sid, text);

  /// 把在途草稿立刻落盘（发送后 / 切会话前 / 退到后台）。
  Future<void> flushDrafts() => _uiState?.flushDrafts() ?? Future<void>.value();

  /// 一个会话的**提问作答进度**（JSON；形状由 `ui/takeover.dart` 决定）。
  ///
  /// 存储层不认识交互语义，只当字符串存取 —— 解析在控制器里（那里知道题目与选项）。
  Future<String?> questionDraftOf(String sid) =>
      _uiState?.questionDraftOf(sid) ?? Future<String?>.value();

  /// 写提问进度；`null` = 删（这一项已收束）。
  void saveQuestionDraft(String sid, String? json) =>
      _uiState?.setQuestionDraft(sid, json);

  /// **忘掉这一台**：清掉当前电脑那一段界面记忆（`host.<hostId>.*`），
  /// `device.*` 与别的电脑的桶都不动。
  ///
  /// 它**不是**"配对成功"的副作用：配对成功时不清（分桶已经把两台电脑分开）；
  /// 由"忘掉这台"这类用户动作显式调用（见 `data/ui_state.dart` 的 `clearHostScope`）。
  Future<void> clearHostUiState() async {
    _views.clear();
    await _uiState?.clearHostScope();
  }

  /// 懒读一个会话的页签（`openSession` 时调一次；**不在 `build` 里读盘**）。
  Future<void> _loadView(String sid) async {
    final ui = _uiState;
    if (ui == null) return;
    final view = await ui.viewOf(sid);
    if (_disposed) return;
    if (_views.containsKey(sid) && _views[sid] == view) return;
    _views[sid] = view;
    notifyListeners();
  }

  /// 连接状态（界面视图）。
  ConnectionStateView get connection => _connection;

  /// **用户主动断开了连接**（凭据仍在，随时能连回来）。
  ///
  /// 与"连不上"不是一回事：这是用户的意图，界面要如实说"已按你的要求断开"，
  /// 并且**不自动重连** —— 连接层的 `start()`（启动 / 回前台 / 退避到点）都会被挡。
  /// 恢复只走 [reconnectLink]（连接 sheet 的「重新连接」）。
  bool get userDisconnected => _userDisconnected;
  bool _userDisconnected = false;

  /// 用户按「断开连接」：断链 + 停止自动重连（**不动凭据、不回配对页**）。
  ///
  /// 客户端不支持 [LinkControl]（测试替身 / 别的实现）时就只置意图位 —— 界面照样
  /// 如实显示"已断开"，不假装做了没做的事。
  Future<void> disconnectLink() async {
    if (_userDisconnected) return;
    _userDisconnected = true;
    notifyListeners();
    final link = client is LinkControl ? client as LinkControl : null;
    await link?.disconnect();
  }

  /// 用户按「重新连接」：把"我要离线"那条意图清掉再拨。
  Future<void> reconnectLink() async {
    _userDisconnected = false;
    notifyListeners();
    final reconnect = onReconnect;
    if (reconnect != null) {
      await reconnect();
      return;
    }
    await client.reconnect();
  }

  /// 拨号阶段的提示（2 s 出阶段、8 s 说"网络很慢"），`null` = 还不到 2 s。
  ///
  /// 它**只是文案**：判据（15 s 总预算）在 `core/endpoint_transport.dart`，
  /// 结论态由连接层给（`connection`）。手机上不该有第二套计时判据。
  String? get connectionHint => _connectionHint;
  String? _connectionHint;

  /// 本轮拨号的起点（进入 `connecting` 时盖一次）；`null` = 不在拨号。
  DateTime? _dialStartedAt;
  Timer? _hintTicker;

  /// 起一次提示时钟（**每次进入 `connecting` 重置**：提示是"这一轮拨了多久"）。
  void _startHintClock() {
    _dialStartedAt = DateTime.now();
    _hintTicker?.cancel();
    _setConnectionHint(null);
    _hintTicker = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _refreshConnectionHint(),
    );
  }

  void _stopHintClock() {
    _hintTicker?.cancel();
    _hintTicker = null;
    _dialStartedAt = null;
    _setConnectionHint(null);
  }

  void _refreshConnectionHint() {
    final started = _dialStartedAt;
    if (started == null || _disposed) return;
    // 文案在 model 层（与 `connectionLabel` 同一处），这里只负责"什么时候换"。
    _setConnectionHint(connectionHintAt(DateTime.now().difference(started)));
  }

  void _setConnectionHint(String? value) {
    if (_connectionHint == value) return;
    _connectionHint = value;
    if (!_disposed) notifyListeners();
  }

  /// 最近一次错误。
  ProtocolException? get lastError => _lastError;

  /// 当前会话的变更流（UI 用它做**区块级**重建，而不是整页 setState）。
  Stream<List<ChatItem>> changesOf(String sid) => _storeOf(sid).changes;

  /// 某个会话投影失败的事件（`sid → 第一条失败的原因`）；`null` = 没失败过。
  ///
  /// **必须暴露到界面**：逐条隔离之后，一条坏事件不再炸掉整批，但它也不该
  /// 无声无息地少掉 —— 空态/对话页据此说出"有 N 类事件没能渲染"，
  /// 而不是让用户以为"会话里就没有这些"。
  String? projectionFailureOf(String sid) => _projectionFailures[sid];

  final Map<String, String> _projectionFailures = {};

  /// **只给测试**：把一份会话与条目直接放进内存。
  ///
  /// 产品里的"示例数据"已删除（2026-10-26：发版不该带演示内容）；UI 用例仍需要
  /// 一份确定的会话内容，示例内容搬到了 `app/test/support/preview_data.dart`，
  /// 这里只留写入口。**不在任何产品路径上调用**（release 树摇会丢掉它）。
  @visibleForTesting
  void seedForTest({
    required String sid,
    required String title,
    required int updatedAt,
    required List<ChatItem> items,
    // **`blank` 必须能种**：新会话页（hero）与"blank 会话没有工作区就不能发"
    // 这两条判据都只在 blank 上成立，而真实 blank 需要一次 `session.list` 往返。
    bool blank = false,
  }) {
    if (_disposed) return;
    _storeOf(sid).replaceAll(items);
    final summary = SessionSummary(
      sid: sid,
      title: title,
      updatedAt: updatedAt,
      blank: blank,
      itemCount: items.length,
      pendingCount: items
          .whereType<ApprovalItem>()
          .where((item) => !item.decided)
          .length,
    );
    _sessions = [
      for (final session in _sessions)
        if (session.sid != sid) session,
      summary,
    ];
    _lastError = null;
    notifyListeners();
  }

  /// **只给测试**：推进一条交互信号。
  ///
  /// 真实信号来自会话事件投影（`_onProjected` 里的 `interactionSignalOf`）；
  /// 产品里的"演示接管"菜单已删除（2026-10-26），UI 用例改从这里注入。
  @visibleForTesting
  void emitInteractionForTest(InteractionSignal signal) =>
      _interactions.add(signal);

  /// **首帧前**把设备本地 UI 状态读回来（装配层在 `main.dart` 的 `_assemble` 里调）。
  ///
  /// 为什么不在 `start()` 里读（2026-10-27 之前就是）：`start()` 在内容首帧**之后**才跑，
  /// 于是首帧用的是默认值，字号与主题会跳一下。桌面是同步 `localStorage`（首帧前），
  /// 手机要做到同一件事只能把这一步提前到 boot splash 期间。
  Future<void> loadUiState() async {
    final prefs = _prefs;
    if (prefs == null) return;
    // **`host.*` 按电脑分桶**（`data/ui_state.dart`）：读的是当前这台电脑那一段，
    // 而不是一份全局的"上次看的会话/草稿"。没装配身份时退回旧的平铺键（单测常见）。
    final store = UiStateStore(prefs: prefs, hostId: _hostIdOf?.call() ?? '');
    await store.open();
    if (_disposed) return;
    _uiState = store;
    // `device.*` 的读回在 `DevicePrefs` 里（同一个类也管写，见 `data/device_prefs.dart`）。
    _devicePrefs.applyFromStore(store);
  }

  // ---------------------------------------------------------------------------
  // 宿主状态同步（`host` 帧，契约 §5.9）
  // ---------------------------------------------------------------------------

  /// `host` 帧的重取器：按 key 合并 → 调登记表里的那个快照方法。
  ///
  /// `late final` 而不是在构造函数里建：它要一个 `AppModel` 引用（`this`），
  /// 而初始化列表里拿不到自己。`data/host_state.dart` 是这张表的唯一出处。
  late final HostStateRefresher _hostState = HostStateRefresher(
    app: this,
    window: _hostStateMergeWindow,
  );

  final Duration _hostStateMergeWindow;

  /// 收到过多少个**登记表不认识**的 key（诊断 / 测试）。
  ///
  /// 必须是可观察的数：将来连接器多一个 key，症状要么是"界面跟着变了"，
  /// 要么是"这个数在涨"；否则就是"通知到了但什么都没发生"，无迹可查。
  int get unknownHostStateKeys => _hostState.unknownKeys;

  /// 一条重取失败（登记表里的某个 key）：**只留声，不打断其它 key**。
  ///
  /// 不往外抛：重取是提示驱动的刷新，失败已经落进 [lastError]（界面能显示），
  /// 再抛回定时器回调只会变成未处理的异步错误。
  @override
  void reportHostStateFailure(String key, Object error) =>
      _recordError('刷新宿主状态失败（$key）', error);

  /// **回到前台**时对齐一次远端状态（装配层在 `main.dart` 的生命周期回调里调）。
  ///
  /// 触发点只有一处（登记表的 `appResume` 行），所以"回前台刷新哪些快照"
  /// 不会在界面层与数据层各写一遍。
  Future<void> refreshHostStateOnResume() async {
    if (_disposed) return;
    await _hostState.triggered(HostStateTrigger.appResume, sid: _currentSid);
  }

  /// **切到某一屏**时对齐这一屏要的快照（登记表的 `viewFocus` / `panelVisible` 列）。
  ///
  /// 两个调用方，同一条纪律（"进入这一屏"就是触发点，该读什么由登记表决定）：
  /// - **轨迹页签**（`viewFocus`）：那一屏的轮次行与时间轴全在 `session.projections`
  ///   这一个包里，而这一包只在"打开会话 / `turn/end` / 队列变化"时重读 —— 一轮跑
  ///   二十分钟时一个触发点都不来，手里那份包旧了就一直旧着，用户看到的是空态。
  /// - **右抽屉的「子智能体」页**（`panelVisible`）：治的是另一种病 —— 那条读取
  ///   从来没人发起过（目录停在 `never`），面板只能永远转圈。
  ///
  /// 代价都是一次带摘要的往返（没变约 41 B，`notModified`）。
  ///
  /// 失败只留声（与 [reportHostStateFailure] 同一条）：这一屏显示"没读到"并给
  /// 「重读」，不把异常抛进 widget 的 post-frame 回调变成未处理异步错误。
  ///
  /// Note: 取舍见 `.agents/notes/implemented/2026-11-04-trajectory-view-refetch.md`。
  Future<void> focusView(
    String sid, {
    HostStateTrigger trigger = HostStateTrigger.viewFocus,
  }) async {
    if (_disposed) return;
    try {
      await _hostState.triggered(trigger, sid: sid);
    } catch (error) {
      _recordError('进入这一屏时重读失败', error);
    }
  }

  /// **自己发起的写之后**按登记表重取（`ownWrite` 那一列）。
  ///
  /// 切模型 / 分支 / 会话页的"重试"都走这里 —— 该重取哪份快照是登记表的一列，
  /// 写死成一个方法调用就又变成"按函数捆"。**立即执行**（不压 150 ms 窗口）：
  /// 它不是高频事件，压窗口只让界面白等一帧。
  ///
  /// 为重拉行而不是用回执改本地行：行是**电脑侧的身份字段**（模型 / 标题 /
  /// `updatedAt` / 计数），本地改写就是第二份真值。
  /// Note: `.agents/notes/implemented/2026-11-01-refetch-scope-by-trigger.md`
  /// 「已经定掉的四件」第 4 条。
  Future<void> refreshAfterOwnWrite({String? sid}) async {
    if (_disposed) return;
    await _hostState.triggered(
      HostStateTrigger.ownWrite,
      sid: sid ?? _currentSid,
    );
  }

  /// 通知闸的深度（>0 = 正在跑一个"只通知一次"的批次）。
  int _notifyHold = 0;

  /// 闸内是否攒下过一次该发的通知。
  bool _notifyHeld = false;

  /// **通知闸**：批次内的 `notifyListeners` 只记一笔，批次收尾补发一次。
  ///
  /// 为什么在 `notifyListeners` 上开这个口子：首屏那一次会同时到达行、设置、
  /// 工作区、`repo.info` 与三个目录（每个目录的 `onChange` 各通知一次），
  /// 不合并就是**启动那一下整棵树重建六次以上**（判据见 `app-channel-client.md` §2.3；
  /// 计数桩实测 8 次）。
  /// 只合并批次窗口内的通知，窗口外的照旧即时；批次里即使有别的来源（流式帧）
  /// 也一样只是"晚一次"，收尾那一次一定发得出去。
  @override
  void notifyListeners() {
    if (_notifyHold > 0) {
      _notifyHeld = true;
      return;
    }
    super.notifyListeners();
  }

  /// 把一个异步批处理包成"通知合并成一次"（可嵌套：内层批次不再单发）。
  Future<T> _coalesced<T>(Future<T> Function() body) async {
    _notifyHold += 1;
    try {
      return await body();
    } finally {
      _notifyHold -= 1;
      if (_notifyHold == 0 && _notifyHeld) {
        _notifyHeld = false;
        if (!_disposed) super.notifyListeners();
      }
    }
  }

  /// 启动：连通道。
  Future<void> start() async {
    _stateSub = client.connection.listen(_onConnectionChanged);
    // 宿主状态变更：电脑侧改了模型 / 权限档 / 设置 / 标题 / 任务表 → 按 key 重取快照。
    // 合并（同 key 100–300 ms）与"断连不排队"都在 [HostStateRefresher] 里。
    _hostStateSub = client.hostStateChanges.listen(_hostState.notified);
    // 任务输出帧：任务面板与角标都听它。**广播流**，所以这里只订一份。
    _jobSub = client.jobUpdates.listen(_applyJobFrame);
    // 会话运行态：宿主 `api-session/status` 的原样转发（`status` 帧）。
    // **这是 running 的唯一实时来源** —— 以前是"数 turn/start / turn/end + 重连重建 + 轮次代号"，
    // 那套东西已经删掉（宿主本来就有这条推送，见 `lib/core/sync_client.dart` 的说明）。
    _statusSub = client.sessionStatus.listen(_applySessionStatus);
    // 通知上的「允许一次 / 拒绝」：原生把动作回给这里，再走既有的唯一出口
    // `interaction.respond`（这个类里没有第二套答复路径）。
    _approvalSub ??= _notify?.approvals.listen((action) {
      unawaited(_answerFromNotification(action));
    });
    // 开屏就问一次通知权限现状（设置页那一行要显示"已开启 / 点这里开启"，
    // 而不是一直"未读到"）。顺手把保活对齐。
    unawaited(_syncKeepAlive());
    _connection = _viewOf(client.state, client);
    // **发送模式的初始种子**：真值在宿主设置 `ui-conversation.busyEnter`
    // （`refreshSettings` 回来后会覆盖这里），本机这份只在两种时刻起作用：
    // ① 首帧还没读到设置时别闪；② **老连接器没有那个设置面**时的退路。
    // 读不到就保持默认的排队 —— 与 DSH 的默认一致，也不猜。
    final stored = await _prefs?.read(kSendModeKey);
    final restored = SendMode.fromWire(stored);
    if (restored != null) _sendMode = restored;
    // 其余本地偏好（工作步骤展示 / 性能与用量 / 连接方式 / 会话排序 …）：装配层
    // 已经用 `loadUiState()` 在**首帧前**读过了；没装配这条缝时（单测）才退到
    // 旧的单键读法（同一个类 `DevicePrefs` 也有 `loadFromPrefs`）。
    if (_uiState == null) await _devicePrefs.loadFromPrefs();
    notifyListeners();
    await client.start();
  }

  /// 落盘的 meta 键：发送模式。**契约两端共用的字符串**，改动等于作废用户的偏好。
  static const String kSendModeKey = 'send_mode';

  /// 落盘的 meta 键：上次看的会话（连上/冷启动的落点，见 [landingSessionOf]）。
  static const String kLastSessionKey = 'last_session';

  SendMode _sendMode = SendMode.queue;

  /// 当前的发送模式（排队 / 插话）。
  SendMode get sendMode => _sendMode;

  /// 切发送模式。同一个值重复切是空操作。
  ///
  /// **真值在宿主**：`ui-conversation.busyEnter`（桌面也写这里，
  /// `packages/client/ui-conversation/src/submission-settings.ts:1-33`）。
  /// 手机只在**老连接器**（没有这个设置面）时才退回本地键 —— 两份真值并存
  /// 会让"手机显示插话、电脑显示排队"而无处解释，而那是本轮审计点名的
  /// §C-5。写失败**不回滚界面**：用户已经看到按钮变了，回滚只会更错。
  Future<void> setSendMode(SendMode mode) async {
    if (_disposed || mode == _sendMode) return;
    _sendMode = mode;
    notifyListeners();
    if (_settingsValues.containsKey(kBusyEnterNs)) {
      await updateSetting(kBusyEnterNs, kBusyEnterField, mode.wire);
      return;
    }
    await _prefs?.write(kSendModeKey, mode.wire);
  }

  // ---- 手机本地的界面偏好（DSH 的"纯 UI 偏好"，有意偏离存本地）----
  //
  // **值与写入口都在 `data/device_prefs.dart`（`DevicePrefs`）**：这七项是同形的
  // （typed 值 + wire 字符串 + 落盘键 + "改了才写"的守卫），以前在这里各写一份
  // setter —— 加一档偏好就多抄一遍，2026-11-24 加「会话排序」时正是这样把尺寸
  // 棘轮顶破了。现在这一簇只剩**读的 passthrough**（getter，不占方法预算）与
  // 一个 [devicePrefs] 写入口；加一档偏好去 `device_prefs.dart`，不碰这个 façade。
  //
  // 装配顺序：`_prefs` 构造时就有；`UiStateStore` 要等首帧前的 `loadUiState()`
  // 才装上 —— 所以 `DevicePrefs` 拿的是它**取当前 store 的闭包**，不是一份快照。
  late final DevicePrefs _devicePrefs = DevicePrefs(
    prefs: _prefs,
    uiState: () => _uiState,
    isDisposed: () => _disposed,
    onChanged: notifyListeners,
  );

  /// 设备级偏好的**读写入口**（`data/device_prefs.dart`）：写走它，
  /// 读直接用下面这些 getter。
  DevicePrefs get devicePrefs => _devicePrefs;

  TranscriptView get transcriptView => _devicePrefs.transcriptView;
  PerformanceUsage get performanceUsage => _devicePrefs.performanceUsage;

  /// 轮组的过程什么时候收起来（`docs/subsystems/turn-groups.md`）。
  CollapseTiming get collapseTiming => _devicePrefs.collapseTiming;

  /// 这台手机想走哪条路（`model/route_policy.dart`）：**配对与连接共用**。
  RoutePolicy get routePolicy => _devicePrefs.routePolicy;

  /// 会话列表的**组内排序档**（`model/session_order.dart`）：默认「最近更新」。
  SessionOrder get sessionOrder => _devicePrefs.sessionOrder;

  /// 后台任务结束要不要提醒（默认关；判据见 `model/task_notice_policy.dart`）。
  TaskNoticePolicy get taskNoticePolicy => _devicePrefs.taskNoticePolicy;

  /// 界面字号档位的下标（[kUiScaleSteps] 的下标）。
  int get uiScaleIndex => _devicePrefs.uiScaleIndex;

  /// 当前倍率（叠在系统字号之上；`main.dart` 把它乘进 `MediaQuery.textScaler`）。
  double get uiScale => _devicePrefs.uiScale;

  /// 切后台任务提醒档。
  ///
  /// **副作用留在这里**：改档要立刻重算已贴的提醒（`_syncNotices`）—— 它读的是
  /// 会话 / 任务状态，不是一条偏好，所以不下沉到 `DevicePrefs`。
  Future<void> setTaskNoticePolicy(TaskNoticePolicy policy) async {
    if (policy == _devicePrefs.taskNoticePolicy) return;
    await _devicePrefs.setTaskNotice(policy);
    // 改档立刻重算：切到"全部"时窗口内已结束的补上，切回"关"时把已贴的撤掉。
    if (!_disposed) _syncNotices();
  }

  // ---- 电脑侧设置（`settings.describe` / `settings.update`，契约 §5.7）----
  //
  // 手机只碰**三个命名空间**（连接器的 `dsh/settings-face.ts` 用两张 allowlist 定死）：
  // `permission`（默认权限档）、`agent-preset-registry`（默认 Agent 预设）、
  // `session-log-deepseek`（Session Log 开关）。读到的值是**已脱敏**的
  // （`role('secret')` 字段被剔除，密钥位只剩"设没设"）。

  /// `ns → 已脱敏的值`。
  final Map<String, Map<String, Object?>> _settingsValues = {};

  /// `ns → 乐观锁版本`（下一次写要带回去；过期会回 `settings/conflict`）。
  final Map<String, Object?> _settingsRevision = {};

  /// 手机关心的四个命名空间。
  ///
  /// 第四个（`ui-conversation`）只读一个字段：**发送模式 `busyEnter`**。
  /// 它是宿主设置里已有的东西（`packages/client/ui-conversation/src/submission-settings.ts:1-33`），
  /// 桌面也写这里 —— 手机不再自己存一份（那是第二份真值，见
  /// `proposed/2026-10-27-state-semantics-audit.md` §C-5）。
  static const List<String> kSettingsNamespaces = [
    'permission',
    'agent-preset-registry',
    'session-log-deepseek',
    'ui-conversation',
  ];

  /// 发送模式在宿主设置里的位置（`ui-conversation.busyEnter`）。
  static const String kBusyEnterNs = 'ui-conversation';
  static const String kBusyEnterField = 'busyEnter';

  /// 某个命名空间的当前值；`null` = 还没读到（**不拿默认值冒充**）。
  Map<String, Object?>? settingsOf(String ns) => _settingsValues[ns];

  /// 读一个字段；`null` = 没有 / 还没读到。
  Object? settingsValue(String ns, String path) => _settingsValues[ns]?[path];

  /// 拉一次三个命名空间的设置快照。
  ///
  /// `settings.describe` 是**读方法**（不带幂等键），重发只是再读一次。
  @override
  Future<void> refreshSettings() async {
    try {
      // 形状（`{sections: [{ns, revision, values, secrets}]}`）在 `wire/rpc/settings.dart`；
      // 这里只把快照落进三张表。
      final reply = await _reads.settings(namespaces: kSettingsNamespaces);
      // 没变 ⇒ 三张表原样（设置是低频动作，重取大多换回同一份）。
      if (reply.notModified) return;
      final sections = reply.value;
      if (sections == null) return;
      for (final section in sections) {
        _settingsValues[section.ns] = section.values;
        _settingsRevision[section.ns] = section.revision;
      }
      // **发送模式以宿主为准**：`busyEnter` 有值就覆盖本机那份种子
      // （读不到 = 老连接器 / 没这个 ns，保持种子不动）。
      final hostMode = SendMode.fromWire(
        switch (_settingsValues[kBusyEnterNs]?[kBusyEnterField]) {
          final String value => value,
          _ => null,
        },
      );
      if (hostMode != null) _sendMode = hostMode;
      client.commitSnapshot(reply.key);
      _lastError = null;
      if (!_disposed) notifyListeners();
    } catch (error) {
      // 与 `refreshSessionRows` 同一条纪律：兜住所有异常，记下来，界面说"拉不到"。
      _recordError('拉取设置失败', error);
    }
  }

  /// 改一个设置字段（**只发新值**）。返回 `true` = 电脑侧已落值。  ///
  /// 冲突（`settings/conflict`，expectedRevision 过期）时**自动重读一次再返回 false**：
  /// 下一次点击就会带上新的 revision，用户不必自己"刷新页面"。
  Future<bool> updateSetting(String ns, String path, Object? value) async {
    try {
      final section = await _writes.updateSetting(
        ns: ns,
        path: [path],
        value: value,
        expectedRevision: _settingsRevision[ns],
        requestId: newRequestId('set'),
      );
      // `section: null` 是合法应答（宿主没给新快照）⇒ 这一行不刷新，但写已生效。
      if (section != null && section.ns == ns && !_disposed) {
        _settingsValues[ns] = section.values;
        _settingsRevision[ns] = section.revision;
      }
      _lastError = null;
      if (!_disposed) notifyListeners();
      return true;
    } on ProtocolException catch (error) {
      if (error.code == ErrorCode.settingsConflict) {
        // 乐观锁过期：重读一次（**不重试这次写** —— 值可能已经被别人改了）。
        await refreshSettings();
      }
      // **失败原因要在重读之后再写回去**：`refreshSettings` 成功时会把 `lastError`
      // 清空，先写就被擦掉了 —— 界面于是只剩一句没有 code 的"改设置失败"。
      _lastError = error;
      if (!_disposed) notifyListeners();
      return false;
    } catch (error) {
      _recordError('改设置失败', error);
      return false;
    }
  }

  // ---- 电脑侧版本（`repo.info.dshVersion`，只读）----

  /// 电脑侧 DSH 版本；`null` = 还没读到 / 这台没报（**不编一个版本号**）。
  String? get dshVersion => _dshVersion;
  String? _dshVersion;

  /// 电脑自报的名字（`repo.info.hostName`，`os.hostname()` 的原值）。
  ///
  /// **纯展示值**：可改、可伪造、会重名，从不参与任何判据
  /// （`proposed/2026-10-29-one-phone-many-computers.md` 决策 2）。
  /// 手机侧改名（`host.<hostId>.name`）在切换那一步落地；这里只如实保存电脑自报的。
  /// `null` = 没读到 / 老连接器不报。
  String? get hostName => _hostName;
  String? _hostName;

  /// 本机安装级设备显示码；鉴权的 hello.devId 仍从配对凭据取得。
  ///
  /// Note: 显示与鉴权代次分离 —— 见
  /// `.agents/notes/implemented/2026-11-24-stable-device-code-and-pairing-continuity.md`
  String get deviceId => _deviceId;
  final String _deviceId;

  /// 面板上显示的设备短码：**前 6 位**。与电脑侧 `client.js` 同一长度；
  /// 22 位全量太长，6 位在"一台电脑最多几十行"的规模里够认且不吵。
  String get deviceShortCode =>
      _deviceId.length <= 6 ? _deviceId : _deviceId.substring(0, 6);

  /// 斜杠命令表（`repo.info.commands`，**电脑侧原样过线**：宿主的命令表面）。
  ///
  /// 空表 = **不知道**（老连接器不报这个键）⇒ `/` 不出候选菜单。
  /// **手机侧不抄第二份**：抄一份的后果是电脑上装个插件多了一条命令，手机菜单里
  /// 永远没有它（同一个事实两处表达必然漂）。判据与取舍在契约 §5.7 的 `repo.info` 行。
  ///
  /// 两种形状都收（老连接器的 `string[]` 与新连接器的 `{name, description?}[]`），
  /// 解析在 `model/command.dart` 的 `parseSlashCommands` —— 说明是**宿主命令定义里的话**，
  /// 手机不自带文案。
  List<SlashCommand> get slashCommands => _slashCommands;
  List<SlashCommand> _slashCommands = const <SlashCommand>[];

  /// 当前会话可见的**技能目录**（`skill.catalog`；桌面 `/` 菜单的另一半）。
  ///
  /// 与 [_projections] 同一条归属判据：目录**按会话**，换会话时新包还没落地之前
  /// 不许把上一个会话的技能摆出来（那会让菜单里出现别的项目才有的技能）。
  List<SkillEntry> _skills = const <SkillEntry>[];

  /// 上面那份目录是**哪个会话**的。
  String? _skillsSid;

  /// 当前会话可见的技能（**不匹配就当作没有**，见 [_skillsSid]）。
  List<SkillEntry> get slashSkills =>
      _skillsSid == _currentSid ? _skills : const <SkillEntry>[];

  /// 这一会话的技能目录（`skill.catalog`，契约 §5.7）。失败只留声：
  /// 菜单里少一段技能，比 `openSession` 半途而废轻。
  ///
  /// `notModified` = "手里那份就是最新的"（摘要的键含 `sid`），什么都不做。
  @override
  Future<void> refreshSkillCatalog(String sid) async {
    // **缺能力位就不发**（与 `refreshJobs` 同一条）：没装 skill 服务的部署里
    // 连接器根本不挂 `skill.catalog`，发出去只会拿 `connector/unsupported`，
    // 而它会被画成"技能读取失败"—— 把缺服务画成故障。
    if (!_skillsAvailable) return;
    try {
      final reply = await _reads.skillCatalog(sid: sid);
      if (reply.notModified) return;
      final skills = reply.value;
      if (skills == null) {
        // 形状认不出：菜单退回"没有技能"，并留声（不静默当空）。
        if (sid == _currentSid) {
          _skills = const <SkillEntry>[];
          _skillsSid = sid;
          if (!_disposed) notifyListeners();
        }
        _recordError(
          '读取技能目录失败',
          const FormatException('skill.catalog 的应答不是对象'),
        );
        return;
      }
      if (sid == _currentSid) {
        _skills = skills;
        _skillsSid = sid;
        if (!_disposed) notifyListeners();
      }
      client.commitSnapshot(reply.key);
    } catch (error) {
      _recordError('读取技能目录失败', error);
    }
  }

  /// 电脑侧有没有技能目录（`repo.info.caps.skills`）。
  ///
  /// 缺了（老连接器 / 没装 skill 插件的部署）⇒ `/` 菜单里**整段不出现**，
  /// 而不是画一个永远空的列表。
  bool get skillsAvailable => _skillsAvailable;
  bool _skillsAvailable = false;

  /// 电脑侧有没有 `@` 候选（`repo.info.caps.references`）。
  ///
  /// **只看能力位，不看方法表**：连接器那边两个判据是同一个函数
  /// （`connector/src/dsh/caps.ts` 的 `referencesAvailable`，`readCaps` 与挂载点共用），
  /// 所以"有能力位 ⇒ 方法一定在表里"。老连接器不报这个键 ⇒ false ⇒
  /// 手机上**不显示** `@` 面板（不是显示一个永远空的列表）。
  bool get mentionsAvailable => _mentionsAvailable;
  bool _mentionsAvailable = false;

  /// 读一次 `repo.info`（排错要它：手机版本与电脑版本并排看）。
  ///
  /// 连接器只在**拿得到宿主运行时版本**时才报这个字段（见
  /// `connector/src/dsh/host-version.ts`），所以拿不到是正常形态之一 ——
  /// 那时界面说"未读到"，而不是显示连接器自己的 `package.json` 版本冒充。
  @override
  Future<void> refreshRepoInfo() async {
    try {
      // 形状在 `wire/rpc/repo.dart`；`protocol` / `aliasVersion` / `methods` 不消费。
      final reply = await _reads.repoInfo();
      // 没变 ⇒ 什么都不做（版本 / 能力位是进程级事实，一次会话里不会变）。
      if (reply.notModified) return;
      final info = reply.value;
      if (info == null) {
        // 应答读不出来：能力位一律 false（界面退回"没有那个面"），并如实记下。
        _dshVersion = null;
        _hostName = null;
        _slashCommands = const <SlashCommand>[];
        _mentionsAvailable = false;
        _skillsAvailable = false;
        _filesAvailable = false;
        _pluginsAvailable = false;
        _p2pAvailable = false;
        if (!_disposed) notifyListeners();
        return;
      }
      _dshVersion = info.dshVersion;
      _hostName = info.hostName;
      // 名字是展示值，缓存一份给"切换电脑"的列表用（非当前那台只有它认得出）。
      final name = info.hostName;
      if (name != null && name.isNotEmpty) onHostName?.call(name);
      _slashCommands = info.slashCommands;
      _mentionsAvailable = info.mentionsAvailable;
      _skillsAvailable = info.skillsAvailable;
      _filesAvailable = info.filesAvailable;
      _changesAvailable = info.changesAvailable;
      _pluginsAvailable = info.pluginsAvailable;
      _jobsAvailable = info.jobsAvailable;
      _teamAvailable = info.teamAvailable;
      _p2pAvailable = info.p2pAvailable;
      // **读到了**才置位：界面靠它区分"这台电脑没有这个面"与"还没读到"
      // （离线时 `caps.files` 只是默认 false，不是电脑的答复）。
      _repoInfoKnown = true;
      // **`repo.info` 可能比"进服务态"晚到**：触发点只在 `serving` 那次判的话，
      // 那时 `_p2pAvailable` 还是 false，而此后没有新的状态迁移来重试 ——
      // 结果是 P2P 永远不触发（2026-12-08 真机实测就撞在这里：设备行一直 relay、
      // 两端一条日志都没有）。所以能力位到货时再判一次。
      // 见 `.agents/notes/implemented/2026-12-08-p2p-real-device-findings.md`。
      if (_connection == ConnectionStateView.serving) _maybeUpgradeToP2p();
      client.commitSnapshot(reply.key);
      if (!_disposed) notifyListeners();
    } catch (error) {
      _dshVersion = null;
      _hostName = null;
      _recordError('读取电脑侧版本失败', error);
    }
  }

  // ---- 工作区文件（`file.list` / `file.read`，只读）----

  /// 电脑侧有没有文件面（`repo.info.caps.files`）。老连接器 ⇒ false。
  bool get filesAvailable => _filesAvailable;
  bool _filesAvailable = false;

  /// 电脑侧有没有 Agent Teams 服务（`repo.info.caps.team`）。老宿主 / 老连接器 ⇒ false。
  ///
  /// **只决定右抽屉里那枚「任务板」tab 出不出现**，不决定要不要发任何请求：
  /// 任务板走的是已经在读的 `session.projections`（投影 `agentTeam`）。
  bool get teamAvailable => _teamAvailable;
  bool _teamAvailable = false;

  /// 当前会话的共享任务板；`null` = 没读到 / 这台电脑没有这个投影。
  ///
  /// 与 [projections] 同一个生命周期：换会话那一刻**不再返回上一包**
  /// （那会把上一个会话的任务画到新会话里）。
  ///
  /// **子会话也会非 `null`**（一块空板）—— 是否显示看的是 tab 可见性判据，
  /// 不是这里，见 `model/team_board.dart` 文件头。
  TeamBoard? get teamBoard => projections?.team;

  /// 这个会话用过模型没有（`modelSelection.lastUsed != null`）。
  ///
  /// Team 的**停用确认**只在用过模型时才弹（`TeamModeToggle.tsx:47`，理由是缓存复用），
  /// 所以判据必须区分"选了还没用"与"用过"。
  bool get modelEverUsed => projections?.modelEverUsed ?? false;

  /// 开关 Agent Teams（`team.setEnabled`）。**只有根会话能改**（宿主侧
  /// `TEAM_LEAD_REQUIRED`；手机上子会话不显示这个开关）。
  ///
  /// **不做乐观更新**：写成功后重读一次投影，界面照 `agentTeam.enabled` 画 ——
  /// 与 DSH 的 `RootTeamModeToggle` 同一条（它 `checked={mode.enabled}`，
  /// 从不先翻再回滚）。
  ///
  /// @returns `true` = 电脑侧接纳且投影已重读；`false` = 没成功（原因在 [lastError]）。
  Future<bool> setTeamEnabled(bool enabled) async {
    final sid = _currentSid;
    if (sid == null) return false;
    try {
      final accepted = await _writes.setTeamEnabled(
        sid: sid,
        enabled: enabled,
        requestId: newRequestId('team'),
      );
      if (!accepted) {
        _recordError('设置智能体团队协作失败', StateError('电脑侧的 team.setEnabled 应答形状认不出'));
        return false;
      }
      if (_disposed) return false;
      await refreshProjections(sid);
      return true;
    } catch (error) {
      // 与 `switchPermission` 同一条纪律：兜住所有异常，不让它逃逸成未处理的异步错误。
      _recordError('设置智能体团队协作失败', error);
      return false;
    }
  }

  /// 是否**成功读到过** `repo.info`。
  ///
  /// `filesAvailable == false` 有两种含义：电脑说"没有这个面"，或**还没读到**
  /// （没连上 / 刚启动）。界面必须分开说，否则离线会被说成"没有文件服务"。
  bool get repoInfoKnown => _repoInfoKnown;
  bool _repoInfoKnown = false;

  /// 列一个目录（`path` 空串 = 工作区根）。
  ///
  /// 失败**不吞**：原因留在 [lastError]（宿主的原话，例如
  /// `workspace-file/not-directory` / `workspace-file/not-found`），调用方显示它 ——
  /// 翻译一遍就成了两句话。
  Future<FileListing?> listFiles(String path) async {
    // **没有能力位就不发请求**（与 `refreshPlugins` 同一条）：老连接器上这个方法不存在，
    // 发出去只会拿一个 `connector/unsupported`，而它会被画成"读取失败"。
    if (!_filesAvailable) return null;
    final sid = _currentSid;
    if (sid == null) {
      _recordError('读取目录失败', StateError('还没有选中的会话'));
      return null;
    }
    try {
      // 形状（`{listing}` 信封 + 本体）在 `wire/rpc/file.dart`。
      final listing = await _reads.fileListing(sid: sid, path: path);
      if (listing == null) {
        _recordError('读取目录失败', StateError('电脑侧的目录应答形状认不出'));
        return null;
      }
      return listing;
    } catch (error) {
      _recordError('读取目录失败', error);
      return null;
    }
  }

  /// 读一页文本（`offset` / `limit` 不传就用宿主的页默认）。
  ///
  /// 二进制文件由宿主拒（`workspace-file/not-text`），原因同样进 [lastError]。
  Future<FilePage?> readFile(String path, {int? offset, int? limit}) =>
      _preview.readPage(path, offset: offset, limit: limit);

  // ---- 打开一个文件（**唯一动作**，四个入口都走它）----

  late final FilePreview _preview = FilePreview(
    client: client,
    sidOf: () => _currentSid,
    filesAvailable: () => _filesAvailable,
    changesAvailable: () => _changesAvailable,
    repoInfoKnown: () => _repoInfoKnown,
    recordError: _recordError,
    lastErrorMessage: () => _lastError?.message,
    // 文案按**码**换（`model/file_failure.dart`）：四类"读得懂但打不开"的文件
    // 说中文结论，其余码保留宿主原话 —— 与桌面 `failureLine()` 同一条。
    lastErrorCode: () => _lastError?.code,
    onChange: () {
      if (!_disposed) notifyListeners();
    },
  );

  /// 最近一次打开请求（`null` = 当前没有打开文件）。
  FileOpenRequest? get fileOpenRequest => _preview.request;

  /// 请求序号：**每次 `openFile` 都 +1**（同一路径连点两次也要再开一次，
  /// 所以不能拿请求值本身当判据 —— 它按值相等）。
  int get fileOpenTicket => _preview.ticket;

  /// 已读到的那份内容（`null` = 正在读 / 读失败 / 没打开）。
  OpenedFile? get openedFile => _preview.openedFile;

  bool get fileLoading => _preview.loading;

  /// 上一次打开的失败原因（电脑侧原话；`null` = 没失败）。
  String? get fileFailure => _preview.failure;

  /// 逐行差异（`FileOpenMode.diff` 的那一份；`null` = 还没读到 / 电脑侧没有记录）。
  FileDiff? get openedDiff => _preview.diff;

  bool get diffLoading => _preview.diffLoading;

  String? get diffFailure => _preview.diffFailure;

  /// 打开一个文件。**所有入口只走它**（正文提及 / 改动卡行 / 侧栏差异行 / 文件页）。
  ///
  /// 路径**原样**交给 `file.read`：scope 由宿主按会话解析
  /// （见 `model/file_open.dart` 的文件头）。
  ///
  /// Note: 为什么是"模型记状态、界面自己画"而不是在这里 push 路由 —— 见
  /// `.agents/notes/implemented/2026-10-26-file-mentions-and-open-file.md`
  ///
  /// 只读第一页；"加载更多"走 [loadMoreOpenedFile]。
  Future<void> openFile(FileOpenRequest request) => _preview.open(request);

  /// 接着读下一页（`eof` 之后是空操作）。
  Future<void> loadMoreOpenedFile() => _preview.loadMore();

  /// 收起当前打开的文件（侧栏回到改动清单 / 文件页返回列表）。
  void closeFile() => _preview.close();

  /// 某一轮**产出过**的路径 —— 正文提及的词表。
  ///
  /// 与 DSH 同一条：词表是**这一轮**的产出，不是工作区文件清单
  /// （`ui-deliverables/src/client/turn-deliverables.ts:132-160`）。
  /// 判据也照它：**只有成功的变更调用算产出**（`:134-137` 的
  /// "failed results contribute nothing"），读取与未知工具不算。
  List<String> producedPathsOf(int? turn) {
    return _derivations.producedPathsOf(turn);
  }

  /// 某条消息里的**文件提及表**（`token → path`），没有提及就是 `null`。
  ///
  /// 只在**收口那条助手正文**上给：桌面把提及限定在"这一轮收口的那条助手消息"
  /// （`ui-chat/src/client/chat/AssistantNodeView.tsx:19-27`：轮次已收口、且
  /// `tail.closing.finalNode` 就是这条），中间步骤的正文里长出链接会与桌面不一致。
  ///
  /// 解析只有一处（`model/file_mentions.dart`），并按条目缓存 ——
  /// 对话页每帧都会问一次，长会话里重复扫正文会把每帧成本拖长。
  /// 缓存与派生在 `ItemDerivations`（同一份入口）。
  Map<String, String>? fileMentionsOf(ChatItem item) =>
      _derivations.fileMentionsOf(item);

  // ---- 改动记录（`file.changes`，只读；数据是桌面的记录）----

  /// 电脑侧有没有改动面（`repo.info.caps.changes`）。老连接器 / 没装
  /// `workspace-changes` 的部署 ⇒ false（不画改动卡）。
  bool get changesAvailable => _changesAvailable;
  bool _changesAvailable = false;

  /// 已读到的改动记录，键是 `'<sid>:<seq>'`。
  ///
  /// **值 `null` 也是一个结果**（电脑侧没有这条记录），所以用 [containsKey] 区分
  /// "没读过"与"读过但空" —— 不拿 `null` 兼表两件事（`memory.md` 教训 4）。
  final Map<String, ChangesSummary?> _changesBySeq = {};
  final Set<String> _changesLoading = {};
  final Map<String, String> _changesFailures = {};

  String? _changesKey(int seq) {
    final sid = _currentSid;
    return sid == null ? null : '$sid:$seq';
  }

  /// 三态读法：`loaded == false` = 还没读过；`loaded && summary == null` = 电脑侧没有记录。
  ({bool loaded, ChangesSummary? summary}) changesStateOf(int seq) {
    final key = _changesKey(seq);
    if (key == null || !_changesBySeq.containsKey(key)) {
      return (loaded: false, summary: null);
    }
    return (loaded: true, summary: _changesBySeq[key]);
  }

  bool changesLoading(int seq) {
    final key = _changesKey(seq);
    return key != null && _changesLoading.contains(key);
  }

  String? changesFailureOf(int seq) {
    final key = _changesKey(seq);
    return key == null ? null : _changesFailures[key];
  }

  /// 最近一轮有改动记录的 `workspace/changes` 事件 seq。
  ///
  /// 侧栏「差异」画的是**这一轮**的记录（桌面右侧栏也是按轮 review）；没有就 `null`。
  int? get latestChangesSeq {
    final list = items;
    for (var i = list.length - 1; i >= 0; i -= 1) {
      final item = list[i];
      if (item is ChangesItem) return item.seq;
    }
    return null;
  }

  /// 读一条改动记录（`seq` = `workspace/changes` 事件序号）。
  ///
  /// **没有能力位就不发请求**：老连接器上方法不存在，发出去只会拿
  /// `connector/unsupported`，而它会被画成"读取失败"。
  /// 失败照报电脑侧原话（[lastError]），卡片据此显示原因。
  Future<void> loadChangesSummary(int seq) async {
    if (!_changesAvailable) return;
    final key = _changesKey(seq);
    if (key == null || _changesLoading.contains(key)) return;
    _changesLoading.add(key);
    _changesFailures.remove(key);
    if (!_disposed) notifyListeners();
    try {
      final summary = await _reads.changesSummary(sid: _currentSid!, seq: seq);
      if (_disposed) return;
      _changesBySeq[key] = summary;
    } catch (error) {
      if (_disposed) return;
      _recordError('读取改动记录失败', error);
      _changesFailures[key] = _lastError?.message ?? '读取改动记录失败';
    } finally {
      _changesLoading.remove(key);
      if (!_disposed) notifyListeners();
    }
  }

  // ---- 插件（`plugin.list` / `plugin.setEnabled`）----

  /// 电脑侧有没有插件面（`repo.info.caps.plugins`）。老连接器 ⇒ false。
  bool get pluginsAvailable => _pluginsAvailable;

  /// 这台电脑有没有任务面（`caps.jobs`）。**只用来决定要不要发 `job.list`**。
  ///
  /// 默认 `true`（还没读到 `repo.info` 时按"有"处理）：猜错的代价是一次多余的
  /// 成功调用，而不是整块能力消失。与上面四个"缺了就不画"的能力位相反 ——
  /// 那四个决定 **UI 显不显示**，这个决定 **要不要发一次调用**。
  bool get jobsAvailable => _jobsAvailable;
  bool _jobsAvailable = true;
  bool _pluginsAvailable = false;

  /// 电脑侧愿不愿意试跨网打洞（`repo.info.caps.p2p`）。老连接器 ⇒ false。
  ///
  /// 它只决定"要不要发起一次真的打洞"（会绑 UDP socket、发一圈包），
  /// 与 `jobsAvailable` 同一档：缺了不是"少一屏"，而是**根本不该发**。
  bool get p2pAvailable => _p2pAvailable;
  bool _p2pAvailable = false;

  /// 此刻这条链路是不是 **P2P 直连**（传输层报的事实，见 `EndpointTransport.onP2p`）。
  ///
  /// 界面要显示「P2P 直连」只能靠它：P2P 没有 `Endpoint`，`activeEndpoint` 是 `null`。
  bool get onP2p => _onP2p;
  bool _onP2p = false;

  /// 传输层报"这条是不是 P2P"。只在新旧不同时通知（避免每次重连都刷一遍界面）。
  void reportP2p(bool value) {
    if (_onP2p == value) return;
    _onP2p = value;
    if (!_disposed) notifyListeners();
  }

  /// 已经读到的插件行（**顺序就是电脑侧给的顺序**，手机不重排）。
  List<PluginRow> get plugins => _plugins;
  List<PluginRow> _plugins = const <PluginRow>[];

  /// 读到过没有（`false` = 还在读 / 没读过）。
  bool get pluginsLoaded => _pluginsLoaded;
  bool _pluginsLoaded = false;

  bool get pluginsLoading => _pluginsLoading;
  bool _pluginsLoading = false;

  /// 上一次读取失败的原因（`null` = 没失败）。
  String? get pluginsFailure => _pluginsFailure;
  String? _pluginsFailure;

  /// 已经读到的**包**清单（卸载按包名走，见 `PluginBundle`）。
  List<PluginBundle> get pluginBundles => _pluginBundles;
  List<PluginBundle> _pluginBundles = const <PluginBundle>[];

  /// 拉一次插件清单（只读、不落盘）。
  ///
  /// **没有能力位就不发请求**：老连接器上这个方法不存在，发出去只会拿一个
  /// `connector/unsupported` 回来，而那会被画成"读取失败"—— 比"这台电脑没有
  /// 插件服务"更难懂。
  Future<void> refreshPlugins() async {
    if (!_pluginsAvailable) return;
    _pluginsLoading = true;
    if (!_disposed) notifyListeners();
    try {
      // 两个面各一发（并发）：插件行与包是两张表，卸载按包名走。形状在
      // `wire/rpc/plugin.dart`（行本体仍由 `model/plugins.dart` 的 fromWire 解）。
      final inventory = await _reads.plugins();
      if (inventory == null) {
        _recordError('读取插件清单失败', StateError('电脑侧的插件应答形状认不出'));
        _pluginsFailure = '电脑侧的插件应答形状认不出';
        return;
      }
      _plugins = inventory.rows;
      _pluginBundles = inventory.bundles;
      _pluginsLoaded = true;
      _pluginsFailure = null;
    } catch (error) {
      _recordError('读取插件清单失败', error);
      _pluginsFailure = _lastError?.message ?? '$error';
    } finally {
      _pluginsLoading = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// 启停一行（`plugin.setEnabled`）。
  ///
  /// 回执里的 `enabled` 是**宿主回读后的真值**，所以这里用它就地更正那一行 ——
  /// 请求值与终态可能不同（宿主回 `overridden`）。失败原因在 [lastError]。
  Future<PluginToggleOutcome?> setPluginEnabled(String id, bool enabled) async {
    try {
      // 回执的 `enabled` 是**宿主回读后的真值**（`wire/rpc/plugin.dart`）。
      final toggled = await _writes.setPluginEnabled(
        id: id,
        enabled: enabled,
        requestId: newRequestId('plug'),
      );
      if (toggled == null) {
        _recordError('启停插件失败', StateError('电脑侧的回执形状认不出'));
        return null;
      }
      final outcome = PluginToggleOutcome(
        entryId: id,
        enabled: toggled.enabled,
        application: toggled.application,
        restartReason: toggled.restartReason,
      );
      _plugins = [
        for (final row in _plugins)
          row.entryId == id ? row.withEnabled(outcome.enabled) : row,
      ];
      if (!_disposed) notifyListeners();
      return outcome;
    } catch (error) {
      _recordError('启停插件失败', error);
      return null;
    }
  }

  /// 发起一次安装（`plugin.install`）。返回任务 id（**同一个 id 就是幂等键**）。
  ///
  /// **立刻返回**：真实安装跑 pnpm、常超 60 s 请求超时，所以结论靠
  /// [pluginJobStatus] 轮询（与 `session.projections` 同一种节奏）。
  Future<String?> installPlugin(String spec) async {
    if (!_pluginsAvailable) return null;
    try {
      return await _writes.installPlugin(
        spec: spec,
        requestId: newRequestId('plug'),
      );
    } catch (error) {
      _recordError('发起插件任务失败', error);
      return null;
    }
  }

  /// 卸载一个**包**（`plugin.remove`，按包名）。形状与安装相同。
  Future<String?> removePluginBundle(String name) async {
    if (!_pluginsAvailable) return null;
    try {
      return await _writes.removePlugin(
        name: name,
        requestId: newRequestId('plug'),
      );
    } catch (error) {
      _recordError('发起插件任务失败', error);
      return null;
    }
  }

  /// 问一次任务状态（`plugin.installStatus`）。失败原因在 [lastError]。
  Future<PluginJob?> pluginJobStatus(String requestId) async {
    try {
      return await _reads.pluginJobStatus(requestId: requestId);
    } catch (error) {
      _recordError('读取插件任务状态失败', error);
      return null;
    }
  }

  /// 取消一次安装（`plugin.cancelInstall`）。回宿主的三档状态（原样）。
  Future<String?> cancelPluginInstall(String requestId) async {
    try {
      return await _writes.cancelPluginInstall(requestId: requestId);
    } catch (error) {
      _recordError('取消安装失败', error);
      return null;
    }
  }

  // ---- `@` 候选（`refs.files` / `refs.sessions`，只读）----

  /// 查这个会话里的 `@` 候选（文件 / 目录 + 跨会话引用）。
  ///
  /// **两个方法并发发一次**：面板一行里两种候选都要，串行只是多等一个往返。
  /// **不缓存、不预取**：候选随会话工作目录与我打的字变化，落一份本地快照就是
  /// 第二个真值源（而且下一个按键就得作废它）。去抖与"作废在飞请求"在界面层
  /// （`ui/dsh_composer.dart` 的 `_AtSuggestions`），因为它才是那个知道"又按了一个键"的地方。
  ///
  /// 空结果 = 电脑侧说"没有匹配"；失败 = 原因在返回值的 `error` 里
  /// （两种"没有"在界面上是两种形态，见 [MentionQueryResult]）。
  Future<MentionQueryResult> queryMentions(String query) async {
    final sid = _currentSid;
    if (sid == null) {
      return const MentionQueryResult(error: '还没有选中的会话：@ 候选要在一个会话自己的工作目录里找');
    }
    try {
      // 形状（`{files:[…]}` / `{sessions:[…]}`，并发查一次）在 `wire/rpc/refs.dart`；
      // 行本体仍由 `AtCandidate.fromFileRow` / `fromSessionRow` 解析（认不出的行跳过）。
      final answers = await _reads.mentionCandidates(sid: sid, query: query);
      // 任一侧读不出来 ⇒ 那一侧当"没有"（另一侧照常给）—— 两列独立。
      final files = answers.files;
      final sessions = answers.sessions;
      if (files == null || sessions == null) {
        _recordError('读取 @ 候选失败', StateError('电脑侧的候选应答形状认不出'));
      }
      return MentionQueryResult(
        candidates: AtCandidates(
          files: files ?? const [],
          sessions: sessions ?? const [],
        ),
      );
    } catch (error) {
      // **兜住所有异常**（与 `refreshSessionRows` / `refreshUsageSummary` 同一条纪律）：
      // 只接协议错误的话，解析 / 超时都会逃逸成未处理的异步错误，
      // 而界面会停在"还在找"——那正是最难与"电脑没有匹配"区分的形态。
      _recordError('读取 @ 候选失败', error);
      return MentionQueryResult(error: _lastError?.message ?? '$error');
    }
  }

  // ---- 跨会话用量汇总（`usage.summary`，只读）----
  /// 汇总数据；`null` = 还没拉过 / 拉失败。
  UsageSummary? get usageSummary => _usageSummary;
  UsageSummary? _usageSummary;

  /// 总量那次请求是否在途。页面用它区分"正在读"与"电脑侧没有数据"。
  bool get usageSummaryLoading => _usageSummaryLoading;
  bool _usageSummaryLoading = false;

  /// 按天活动（`usage.summary {days}` 的 `byDay`）；空表 = 没拉到 / 这段时间没有活动。
  List<UsageDay> get usageDays => _usageDays;
  List<UsageDay> _usageDays = const [];

  /// 当前按天活动的窗口（天）；`null` = 还没选过。
  int? get usageDaysWindow => _usageDaysWindow;
  int? _usageDaysWindow;

  /// 按天活动那次请求是否在途。
  bool get usageDaysLoading => _usageDaysLoading;
  bool _usageDaysLoading = false;

  /// 按天活动的扫描进度（`scanned / total` 个会话）；`null` = 老连接器没报。
  ({int scanned, int total})? get usageDaysProgress => _usageDaysProgress;
  ({int scanned, int total})? _usageDaysProgress;

  /// **读不出来的会话数**（那些会话的活动没计入 `byDay`）。
  ///
  /// 电脑侧单会话失败**不再**让整页报错（见 `connector/src/handlers.ts` 的
  /// `Promise.allSettled`），代价是这半份账要自己说：`0` = 全都读到了。
  int get usageDaysFailed => _usageDaysFailed;
  int _usageDaysFailed = 0;

  /// 补批的定时器（电脑侧一次只扫几个会话，扫完一批要接着要下一批）。
  Timer? _usageDaysPoll;

  /// 按天活动拉取失败的原因；`null` = 没失败。
  ///
  /// **不写进 [lastError]**：活动区块拉不到不该把整页说成"拉不到用量" ——
  /// 总量已经在屏幕上，那一块自己说原因。
  String? get usageDaysFailure => _usageDaysFailure;
  String? _usageDaysFailure;

  /// 拉一次跨会话用量汇总的**总量**（`usage.summary`，不带 `days`）。
  ///
  /// **只读、不落盘**：它是"此刻的总量"，而总量随时在变（别的客户端也在跑），
  /// 落一份本地快照只会多一个会过期的第二真值源。页面每次进入时拉。
  ///
  /// 拿不到就回 `null` 并把原因留在 [lastError]：手机显示"拉不到"，
  /// 而不是摆一个 `0 tok` —— 那会把"没数据"说成"用了 0"。
  Future<void> refreshUsageSummary() async {
    if (_disposed) return;
    _usageSummaryLoading = true;
    if (!_disposed) notifyListeners();
    try {
      // 形状（`{totals, byProject, bySession, grandTotal}`）在 `wire/rpc/usage.dart`；
      // 聚合规则不在这层（连接器读清单行的投影提示聚出来的）。
      _usageSummary = await _reads.usageSummary();
      _lastError = null;
    } catch (error) {
      // **兜住所有异常，不只 `ProtocolException`**（与 `refreshSessionRows` 同一条纪律）：
      // 只接协议错误的话，解析 / 类型 / 超时都会逃逸成未处理的异步错误 ——
      // 界面停在空态且不报错，而那正是"用量页永远是空的"最容易被误判成
      // "电脑上真没有用量"的形态。
      _usageSummary = null;
      _recordError('拉取用量汇总失败', error);
    } finally {
      _usageSummaryLoading = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// 拉一段**按天活动**（`usage.summary {days}`）。
  ///
  /// 窗口取 `2 × windowDays`：页面要画"这段时间 vs 前一段"的对比，而多要的
  /// 天数只是同一批会话 `trajectory` 里相邻的几格，**不增加会话数**。
  /// 峰值封在 366 天（连接器的上限）。
  ///
  /// 电脑侧**按时间预算分批**扫（`connector/src/handlers.ts` 的 `DAY_SCAN_BUDGET_MS`）：
  /// `daysProgress.scanned < total` 时继续要下一批（[quiet] 让补批不闪"正在读取"），
  /// 直到扫完。**一个会话读不出来不会让整页失败** —— 数量在 [usageDaysFailed]。
  Future<void> refreshUsageDays(int windowDays, {bool quiet = false}) async {
    if (_disposed) return;
    final requestDays = (windowDays * 2).clamp(1, 366);
    final sameWindow = _usageDaysWindow == windowDays;
    _usageDaysWindow = windowDays;
    _usageDaysPoll?.cancel();
    // 换窗口 / 首次进来要显示"正在读取活动…"；同一窗口的补批不闪。
    if (!quiet || !sameWindow) {
      _usageDaysLoading = true;
      if (!_disposed) notifyListeners();
    }
    try {
      final summary = await _reads.usageSummary(days: requestDays);
      _usageDays = summary?.byDay ?? const [];
      _usageDaysProgress = summary?.daysProgress;
      _usageDaysFailed = summary?.daysFailed ?? 0;
      _usageDaysFailure = summary == null ? '电脑侧没有回可读的用量' : null;
      final progress = _usageDaysProgress;
      if (!_disposed &&
          windowDays == _usageDaysWindow &&
          progress != null &&
          progress.scanned < progress.total) {
        _usageDaysPoll = Timer(const Duration(milliseconds: 350), () {
          unawaited(refreshUsageDays(windowDays, quiet: true));
        });
      }
    } catch (error) {
      _usageDays = const [];
      _usageDaysProgress = null;
      _usageDaysFailed = 0;
      _usageDaysFailure = error is ProtocolException ? error.message : '$error';
    } finally {
      _usageDaysLoading = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// 读一个**通用字符串偏好**（`meta` 表的 k/v）。  ///
  /// 存在的理由：主题模式这一类偏好由 `ThemeController` 持真值
  /// （`model/theme_mode.dart`），而它不该认识 `AppModel`；反过来
  /// `AppModel` 也不该认识每一种偏好。所以缝是"读一个字符串 / 写一个字符串"，
  /// 装配点（`main.dart`）把 `ThemeController` 接到这上面。
  Future<String?> readPreference(String key) =>
      _prefs?.read(key) ?? Future.value(null);

  /// 写一个**通用字符串偏好**（upsert）。
  Future<void> writePreference(String key, String value) async {
    await _prefs?.write(key, value);
  }

  void _onConnectionChanged(ConnectionState state) {
    if (_disposed) return;
    _connection = _viewOf(state, client);
    // 拨号提示时钟：只有"正在拨"的那一档在跑（2 s 出阶段、8 s 说慢）。
    if (state == ConnectionState.connecting) {
      _startHintClock();
    } else {
      _stopHintClock();
    }
    // **连上了就清掉上一次的失败**（它可能是好几轮之前那次断开留下的）。
    //
    // 少了这一行，界面会一边显示"拉取会话失败"一边正常收发 ——
    // 而那句话会把排查引向一个**已经不存在**的故障（真机实测：
    // 屏幕写着 `handshake-timeout`，中转侧却显示 hello / confirm / req 三步都正常）。
    if (state == ConnectionState.serving) {
      _lastError = null;
      // 连上了：重置"已呈递终态"标记（下一次真掉线再按需呈递）。
      _connectionTerminatedSurfaced = false;
    } else {
      // **断连期间不排队**（契约 §5.9）：`host` 帧的重取请求在重连那一刻必然过期，
      // 而重连本身由 `landAfterConnect()` → `connectLanding` 整份重取兜底。
      _hostState.dropPending();
      // **换了一个网络周期**：P2P 那一次尝试的"试过了"作废（换 WiFi / 4G 之后
      // 打洞的成功率完全不同，不重置等于永远不再试）。
      if (state == ConnectionState.closed) _p2pAttempted = false;
    }
    // **身份不被认是终态**：连接层确认"不再退避重连"后，把那个终态协议错误
    // 呈递给上层**一次**（`onConnectionTerminated` → `ConnectionRecovery`）。
    // 这里只读连接层的 `lastConnectWasTerminal` 事实，不自己判 `notPaired` ——
    // 真正的"错误码 → 客户端动作 → 副作用"只在装配层那一处。
    if (state == ConnectionState.closed && !_connectionTerminatedSurfaced) {
      final probe = client is SyncClientProbe
          ? client as SyncClientProbe
          : null;
      if (probe != null && probe.lastConnectWasTerminal) {
        final error = probe.lastProtocolError;
        if (error != null) {
          _connectionTerminatedSurfaced = true;
          onConnectionTerminated?.call(error);
        }
      }
    }
    notifyListeners();
    // 连接态变了要重判"还该不该保活"：进服务态才起服务，掉到退避/关闭就该停
    // （停掉之后通知栏那条常驻随之消失 —— 它说的"正在保持连接"不再成立）。
    unawaited(_syncKeepAlive());
    // **一进服务态就拉会话列表**。
    //
    // 少了这一步，界面永远停在「还没有会话」—— 而那不是"电脑上真没有会话"，
    // 是**根本没人去问过**。连上的那一刻是唯一正确的时机：
    // 之前发请求会撞上"还没握手"，之后没有别的事件会再来一次。
    //
    // **每次进服务态都拉一包会话行**：它的 `running` 按原样覆盖（与 DSH 的浏览器同一条，
    // `manager.ts:248-253`），于是断线期间结束的那一轮会在这里被纠正 —— 不再需要
    // "重连按代号重建"那套护栏（那套已随 W4 一起删掉）。
    //
    // 拉完的结果由 `refreshSessionRows` / 各目录自己 `notifyListeners`，这里不等它：
    // 收帧路径上的回调不该被一个网络往返挡住（§2.2 的状态迁移通知是同步派发的）。
    if (state == ConnectionState.serving) {
      // 拉完列表再落会话：落点要用 `updatedAt` / `running`，那是列表里的字段。
      unawaited(landAfterConnect());
      // **一进服务态就问一次"你还在哪些地址"**。
      //
      // 这是"局域网直连"能自愈的唯一时机：连接器只在**连上之后**才说得出自己
      // 绑在哪个 IP 上（`endpoint.describe`），而手机此前可能存着一个过期地址
      // （DHCP 换 IP、切 WiFi）。经中转连上→问到新地址→下次直连就用新的。
      //
      // 失败只留声，不打断主链：拿不到端点表不影响已经建立的这条连接，
      // 而下一次重连会再问一次。
      unawaited(_discoverEndpoints());
      // **P2P 升级**：只在"经中转连上、且这台电脑愿意"时试一次（见 `_maybeUpgradeToP2p`）。
      // 与 `_discoverEndpoints` 同一个时机、同一条纪律：失败只留声，不打断主链。
      _maybeUpgradeToP2p();
    }
  }

  /// 这一次网络环境里试过 P2P 了没有（换网时才作废）。
  bool _p2pAttempted = false;

  /// 跨网时试一次"能不能直连"（阶段 4）。
  ///
  /// **判据在 `data/p2p_trigger.dart`**（纯函数、可逐条单测）：这一层只负责
  /// "记着试过了"与"叫装配层去试"，不重新表达那五条条件。
  void _maybeUpgradeToP2p() {
    final upgrade = onP2pUpgrade;
    if (upgrade == null) return;
    final should = shouldTryP2pUpgrade(
      serving: true,
      onRelay: activeEndpoint?.kind == EndpointKind.relay,
      onP2p: _onP2p,
      hostSupportsP2p: _p2pAvailable,
      policy: routePolicy,
      attemptedThisCycle: _p2pAttempted,
    );
    if (!should) return;
    _p2pAttempted = true;
    debugPrint('[p2p] 触发一次升级尝试（当前走中转）');
    unawaited(upgrade());
  }

  /// 拉一次 `endpoint.describe` 并并进端点表。
  ///
  /// **没有这个方法时静默返回**（老连接器没有它）—— 那时端点表就是配对时那一条，
  /// 行为与这个功能之前完全一致。这不是"猜一个默认值"，而是能力不存在。
  Future<void> _discoverEndpoints() async {
    if (_discovering) return;
    _discovering = true;
    try {
      // 形状（`{endpoints: [{kind, url, label?}]}`）在 `wire/rpc/endpoint.dart`。
      final reply = await _reads.endpoints();
      // 没变 ⇒ 端点表里已经是这一份（每次连上都会问一次，而地址几乎不变）。
      if (reply.notModified) return;
      final discovered = reply.value ?? const <Endpoint>[];
      if (discovered.isNotEmpty) await mergeDiscoveredEndpoints(discovered);
      client.commitSnapshot(reply.key);
    } on ProtocolException catch (error) {
      // 方法不存在 / 能力没开：老连接器的正常形态，不当故障。
      if (error.code != ErrorCode.connectorUnsupported) {
        _lastError = error;
        notifyListeners();
      }
    } finally {
      _discovering = false;
    }
  }

  bool _discovering = false;

  /// 把 `ConnectionState`（协议状态机）翻成界面视图。
  /// 协议状态 → 界面视图。
  ///
  /// **多一个输入：客户端本身**。因为「连接不上」这一档不是协议状态 ——
  /// core 的状态机停在 `backoff`，是界面根据"连接层是否已放弃自动重连"
  /// （`SyncClientProbe.lastConnectGaveUp`）推出来的。事实仍然只有一个来源
  /// （连接层），这里只做映射。
  static ConnectionStateView _viewOf(ConnectionState state, SyncClient client) {
    final probe = client is SyncClientProbe ? client as SyncClientProbe : null;
    // 这一档"已给结论"的状态**先于协议状态**：它说的是"为什么没连上"，
    // 而慢重试期间协议状态会在 connecting / closed / backoff 之间循环 ——
    // 让界面跟着变，等于每次静默重试都往用户眼前跳一次「连接中…」。
    if (state != ConnectionState.serving) {
      if (probe?.lastConnectGaveUp ?? false) return ConnectionStateView.gaveUp;
    }
    return switch (state) {
      ConnectionState.idle => ConnectionStateView.idle,
      ConnectionState.connecting => ConnectionStateView.connecting,
      ConnectionState.handshake => ConnectionStateView.handshaking,
      ConnectionState.serving => ConnectionStateView.serving,
      ConnectionState.backoff => ConnectionStateView.backoff,
      ConnectionState.closed => ConnectionStateView.closed,
    };
  }

  /// 只重读 `session.list` 的行，**不碰**目录 / 工作区 / 模型目录。
  ///
  /// ## 为什么需要它（2026-10-21 真机验收抓到）
  ///
  /// 子智能体面板一行里的标题、`running`、时长、token 全部来自**子会话自己**
  /// 的 `session.list` 行（`projections.values`），而整包行只在
  /// **连上 / 建会话 / 打开会话**这几个时机（登记表的 `connectLanding` /
  /// `openSession` 等）拉过。
  /// 子会话是父会话**回合里**才出现的，于是真机上打开面板看到的是
  /// 「当前未运行 + 没有 token + 没有时长」，要杀掉 App 重连才变对 ——
  /// 而组件树的单测一直是绿的（替身一开始就把行喂给了 `sessionOf`）。
  ///
  /// 调用点是"面板真的被看见"的那一刻（右抽屉落到子智能体页 / 切换 sheet 打开），
  /// 不是定时器：这条数据没有推送面，逐帧拉会把一次会话变成一串 `session.list`。
  /// 代价是**指标是"打开那一刻"的**（在跑的行靠 1 秒时钟继续走秒，但
  /// `running` 变成 false 要再开一次面板才收）。判据见
  /// `app/test/subagent_metrics_refresh_test.dart`。
  Future<void> refreshSessionMetrics() async {
    if (_disposed) return;
    try {
      // **面板要整表**：子会话行可能落在已加载窗口之外（见 [ensureFullSessionRows]）。
      final reply = await _fetchSessionRows(
        limit: _sessionsHasMore ? null : _sessionRowWindow,
      );
      // **没变就什么都不做**：面板已经显示的正是这一包（§5.7 的 notModified）。
      final page = reply.value;
      if (page == null) return;
      _applySessionList(page.sessions, hasMore: page.hasMore);
      client.commitSnapshot(reply.key);
      if (!_disposed) notifyListeners();
    } catch (error) {
      _recordError('拉取会话指标失败', error);
    }
  }

  /// 向电脑侧要一包会话行（**唯一的 `session.list` 出口**）。
  ///
  /// 方法名、参数形状与应答字段**全在 `app/lib/wire/rpc/session.dart`** ——
  /// 这一层只认 `HostRpc` 交回来的那一页（`core/session_list_page.dart`）。
  Future<SnapshotReply<SessionListPage>> _fetchSessionRows({
    int? limit,
    int? offset,
  }) => _reads.sessionRows(limit: limit, offset: offset);

  /// 把一包会话行落到 [sessions]（**唯一的赋值口**）。
  ///
  /// **待处理数本地算**：从每个会话已落地的条目里数未决审批/提问。
  /// 不指望 `session.list` 带它 —— 那是跨请求的汇总，而投影就在手里。
  /// 多会话并行时，用户靠这个数知道该切去哪个会话（DSH 的待处理是
  /// per-session 的，切过去才看得见）。
  ///
  /// **`running` 按这一包原样覆盖**（两个方向都覆盖），与 DSH 的浏览器同一条：
  /// 它拿到 `session.list` 之后就是 `session.handleRunning(summary.running)`
  /// （`packages/api/session-controller/src/client/sessions/manager.ts:248-253`、`:450`）。
  /// 之后的变化由 `status` 帧维护（宿主 `api-session/status` 的转发）。
  void _applySessionList(List<SessionSummary> list, {bool hasMore = false}) {
    _sessions = [
      for (final s in list) s.copyWith(pendingCount: _pendingCountOf(s.sid)),
    ];
    _sessionsHasMore = hasMore;
    // **已加载窗口不缩水**：这一包回来多少行，下次刷新就至少还问这么多行 ——
    // 否则"翻到第 3 页后被一条通知打回第 1 页"，用户得重新滚一遍。
    if (_sessions.length > _sessionRowWindow) {
      _sessionRowWindow = _sessions.length;
    }
    _rows.applyList(_sessions);
    _syncNotices();
    _probeWorkspaceLedger();
  }

  /// 追加一页（`loadMoreSessionRows` 用）：**按 `sid` 去重**，顺序照宿主给的。
  ///
  /// 为什么去重是必须的：宿主的顺序是"按活动"，两次翻页之间若有会话活动变化，
  /// 同一条会跨页出现。出现两遍比少一行更糟 —— 列表里会出现两个一样的标题。
  void _appendSessionList(List<SessionSummary> list, {bool hasMore = false}) {
    final known = {for (final s in _sessions) s.sid};
    final added = [
      for (final s in list)
        if (!known.contains(s.sid))
          s.copyWith(pendingCount: _pendingCountOf(s.sid)),
    ];
    _sessions = [..._sessions, ...added];
    _sessionsHasMore = hasMore;
    if (_sessions.length > _sessionRowWindow) {
      _sessionRowWindow = _sessions.length;
    }
    _rows.applyList(_sessions);
    _syncNotices();
    _probeWorkspaceLedger();
  }

  /// 有没有会话是账本（`workspace.list`）**还不知道**的；有就去补问一次。
  ///
  /// 为什么需要：抽屉的分组只认账本的 `sessionIds`（`bucketSessionsByWorkspace`），
  /// 而"在电脑上新建了一个会话"到我们这边只是清单里**多一行** —— 清单与账本
  /// 是两个包，登记表里账本没有 `notification` 触发点（`host_state.dart` 的口径：
  /// 工作区没有宿主事件）。于是那一行会先落到「未分组」，直到下一次
  /// 回前台 / 重连 / 切会话才归位（2026-11-07 真机：新建的会话在抽屉里先显示未分组）。
  ///
  /// 这不是替宿主决定分组：归哪个工作区仍由宿主的账本说了算，我们只是**去问**。
  /// 每个 sid 只问一次 —— 问过还没归组，说明宿主此刻确实没把它放进任何工作区，
  /// 再问就变成我们自己发明重试了。
  void _probeWorkspaceLedger() {
    // 账本还没到手（空）时界面本来就不分组，无从判断"缺人"。
    if (_workspaces.isEmpty) return;
    final live = <String>{for (final s in _sessions) s.sid};
    _ledgerProbed.retainAll(live);
    final unclaimed = <String>{
      for (final sid in live)
        if (workspaceGroupOf(sid, _workspaces) == null) sid,
    };
    if (!unclaimed.any(_ledgerProbed.add)) return;
    unawaited(refreshWorkspaces());
  }

  /// 已经为哪些会话补问过账本（见 [_probeWorkspaceLedger]）。
  final Set<String> _ledgerProbed = <String>{};

  /// 列表里还有没有更早的会话（`session.list` 的 `hasMore`）。
  bool get hasMoreSessions => _sessionsHasMore;
  bool _sessionsHasMore = false;

  /// **要整表**：分页之后，"只加载了一页"与"整份清单"就不再是同一件事，而有几个动作
  /// 天然要后者 —— 它们不是"浏览列表"，而是"在这份清单里找一个东西"：
  ///
  /// - **会话搜索**（抽屉里输入关键词）：只在已加载的 50 行里搜会把后面的会话判成不存在；
  /// - **落点**：`host.last_session` 记的那个会话可能早就不在窗口里了，找不到就会
  ///   悄悄落到别的会话上（比"找不到"更糟：用户以为记忆坏了）；
  /// - **归档列表**：它按 `archivedSids` 取行，行不在窗口里就整条不见；
  /// - **子智能体面板**：子会话行不在窗口里，面板那一行就没有时长 / token。
  ///
  /// 代价如实记：调用一次，本 App 生命周期内的刷新窗口就变成整表（[_applySessionList]
  /// 只增不减）—— 也就是说"搜过一次"之后，列表重取又回到整表。这是**用户显式要求
  /// 全量**换来的，不是回退：不搜、不落旧会话的人一直只付一页的钱。
  Future<void> ensureFullSessionRows() async {
    if (_disposed) return;
    try {
      final reply = await _fetchSessionRows();
      final page = reply.value;
      // 没变（`notModified`）⇒ 手里那份就是整表，什么都不用做。
      if (page == null) return;
      _applySessionList(page.sessions, hasMore: false);
      client.commitSnapshot(reply.key);
      if (!_disposed) notifyListeners();
    } catch (error) {
      _recordError('拉取完整会话清单失败', error);
    }
  }

  /// 已加载窗口：一次要多少行。**只增不减**（见 [_applySessionList]）。
  int _sessionRowWindow = kSessionRowPageSize;
  int _loadingMore = 0;

  /// 往回翻一页（列表滚到底时调）。**可重入保护**：在飞时再来一次直接忽略，
  /// 否则快速滑动会同时发好几页、把同一段行叠进列表。
  Future<void> loadMoreSessionRows() async {
    if (_disposed || !_sessionsHasMore || _loadingMore > 0) return;
    _loadingMore += 1;
    try {
      final reply = await _fetchSessionRows(
        limit: kSessionRowPageSize,
        offset: _sessions.length,
      );
      // 这一页"没变"（同样的 `offset` 上一次就应用过）⇒ 不追加、不通知。
      final page = reply.value;
      if (page == null) return;
      _appendSessionList(page.sessions, hasMore: page.hasMore);
      client.commitSnapshot(reply.key);
      if (!_disposed) notifyListeners();
    } catch (error) {
      // 与 `refreshSessionRows` 同一条纪律：留声，不把整张表打成"空"。
      _recordError('加载更多会话失败', error);
    } finally {
      _loadingMore -= 1;
    }
  }

  /// 宿主推来的一条运行态（`status` 帧）。
  void _applySessionStatus(SessionStatus status) {
    if (_disposed) return;
    final changed = _rows.applyStatus(status);
    // 只在真的变了的时候通知：这条流跟着宿主的 `agent/status` 走，
    // 相邻两次常常是同一状态（重连后的首条就是），没必要让整页重建。
    if (changed || status.running) notifyListeners();
    _syncNotices();
  }

  // ---- 通知与后台保活（端口在 `core/notify.dart`，实现只在 `platform/`）----
  //
  // 这一段的**全部输入都是既有事实**：运行集 / 未读集 / 本地条目里的
  // `ApprovalItem` 与 `ask_user_question` 的 `ToolCallItem` / 当前会话 / 前后台态。
  // **没有第四份状态机**，也没有落盘 —— "已提醒过哪几条"就记在 [NoticeBoard] 里
  // （派生，杀 App 即丢，与"完成绿点"同一条理由）。
  //
  // 「身份 / 该提醒什么 / 已贴了哪一份」三件事住在 `data/notices.dart`
  // （2026-11-12 搬出：它们原来在本类中段被重新表达了 6 + 4 次）。
  // 这里只留两件跨簇的事：**前后台态**与**通知权限 / 保活**。

  /// 前台还是后台（`AppStateReporter` 翻译 Flutter 生命周期之后调 [setAppForeground]）。
  bool _appForeground = true;

  /// 通知权限（原生报的真值）；`null` = 还没问过。
  bool? _notifyGranted;

  /// 电脑侧此刻允许我们发通知吗（设置页那行用；`null` = 不知道）。
  bool? get notifyGranted => _notifyGranted;

  /// 已经贴上去的那批（提醒簇的唯一所有者，见 `data/notices.dart`）。
  final NoticeBoard _notices = NoticeBoard();

  StreamSubscription<NotifyApproval>? _approvalSub;

  /// 前后台态变化（装配点从 `AppStateReporter` 转过来）。
  ///
  /// 它同时是两件事的输入：**通知**（前台且看着那个会话 ⇒ 不提醒）与
  /// **保活**（退到后台才需要那条前台服务）。
  void setAppForeground(bool foreground) {
    if (_appForeground == foreground) return;
    _appForeground = foreground;
    _syncNotices();
    unawaited(_syncKeepAlive());
  }

  /// **给连接层报哪个态**（`AppStateReporter` 的 `activeFor` 接到这里）。
  ///
  /// 退到后台**不再等于断开**：保活生效时（通知权限开着 **且** 连接在服务态），
  /// 照报 `foreground` —— 连接要活着、心跳要继续，而且这台设备仍然能直接答
  /// （通知上那两个按钮就是答案入口）。
  ///
  /// **判据就这一处**：`AppStateReporter` 只负责问，不自己判。
  /// 没保活时照旧报 `background` ⇒ 连接断开（§2.2 的老行为不变）。
  bool connectionForeground(bool appForeground) =>
      appForeground ||
      (_notifyGranted == true && client.state == ConnectionState.serving);

  /// 问一次通知权限（设置页那一行点下去调它）。
  ///
  /// 返回**问完之后**的真实状态；顺手把保活对齐（刚给了权限就该能起服务）。
  Future<bool> requestNotifyPermission() async {
    final port = _notify;
    if (port == null) return false;
    final granted = await port.requestPermission();
    _notifyGranted = granted;
    if (!_disposed) notifyListeners();
    await _syncKeepAlive();
    return granted;
  }

  /// 跳到系统的通知渠道设置（**声音/震动归系统**，App 不再造一套开关）。
  Future<void> openNotificationSettings() async =>
      _notify?.openChannelSettings();

  /// 通知上的按钮（原生回话）：走**既有的唯一出口** `interaction.respond`。
  ///
  /// 「允许一次」= `selected: ['allowed-once']`（DSH 的 outcome 值，
  /// `user-approval/src/types.ts:32`）；「拒绝」= 空 `selected` 且无 `custom`
  /// （契约 §5.7 那一行）。**没有"总是允许"**，所以通知按不出永久授权。
  Future<void> _answerFromNotification(NotifyApproval action) async {
    // 这条通知的身份只有一处算法（`notices.dart`）：应答失效时要凭它撤掉自己。
    final noticeId = approvalNoticeId(hostId: _hostKey, itemId: action.itemId);
    final sid = _sidOfPendingItem(action.itemId);
    if (sid == null) {
      // 找不到那个待处理项（已答 / 会话不在列表里）：撤掉通知，什么都不答。
      // 不猜一个 sid —— 答错会话比不答更糟。
      _notices.drop(noticeId);
      await _notify?.cancel(noticeId);
      return;
    }
    try {
      await respondInteraction(
        InteractionAnswer(
          sid: sid,
          itemId: action.itemId,
          answers: [
            InteractionAnswerItem(
              id: action.itemId,
              selected: action.allowedOnce ? const ['allowed-once'] : const [],
            ),
          ],
        ),
      );
    } catch (error) {
      // **失败照原样记下来**（`not-pending` 说明卡已经不在待处理里了），
      // 并撤掉那条通知 —— 让用户去 App 里看到真实状态，而不是对着一个
      // 已经无效的按钮反复按。
      _recordError('通知上的答复没能送达', error);
      _notices.drop(noticeId);
      await _notify?.cancel(noticeId);
    }
  }

  /// 某个待处理项属于哪个会话（只查**已订阅**会话的本地条目）。
  ///
  /// 与 `_pendingCountOf` 同一个数据面，所以边界也一样：没访问过的会话在本地
  /// 没有条目（它的事件没订阅）—— 那种会话的审批**在手机上不提醒**
  /// （写在契约 §15）。
  String? _sidOfPendingItem(String itemId) {
    for (final session in _sessions) {
      for (final item in _storeOf(session.sid).items) {
        if (item is ApprovalItem && !item.decided && item.itemId == itemId) {
          return session.sid;
        }
      }
    }
    return null;
  }

  /// 把"该贴的"与"已贴的"对齐：消失的撤、新增的贴、同样的不动。
  ///
  /// 判据（哪四类事值得提醒）与"已贴了哪一份"都住在 `data/notices.dart`；
  /// 这里只把**本类手里的既有事实**交过去，然后去调端口 —— 一个事实一处表达。
  void _syncNotices() {
    final port = _notify;
    if (port == null || _disposed) return;
    final diff = _notices.reconcile(
      desiredNotices(
        hostId: _hostKey,
        appForeground: _appForeground,
        visible: _visible,
        currentSid: _currentSid,
        sessions: _sessions,
        itemsOf: (sid) => _storeOf(sid).items,
        jobsOf: _jobs.jobsOf,
        completionUnreadOf: completionUnreadOf,
        nowMs: DateTime.now().millisecondsSinceEpoch,
        jobNotices: taskNoticePolicy,
      ),
    );
    for (final id in diff.cancel) {
      unawaited(port.cancel(id));
    }
    for (final notice in diff.show) {
      unawaited(port.show(notice));
    }
  }

  /// 前台服务：**退到后台 + 有通知权限 + 连接在服务态** ⇒ 保住它。
  ///
  /// 三条判据都是既有的：前后台态来自 `AppStateReporter`，权限是平台真值，
  /// "连接在服务态"就是 `client.state`。**没有第四条**。
  ///
  /// **起停不在这里**：一条服务、多台电脑各有各的诉求，所以这里只报"我这台
  /// 要不要"，由 `AppServices.syncKeepAlive` 汇总（`data/app_services.dart`）——
  /// 各自读 `status().keepAlive` 再起停的话，A 要、B 不要就会把 A 的保活撤掉。
  Future<void> _syncKeepAlive() async {
    final services = _services;
    if (services == null || _disposed) return;
    final state = await services.syncKeepAlive(_hostKey, want: _wantsKeepAlive);
    _notifyGranted = state.granted;
    // 保活撤了而人还在后台 ⇒ 把连接**真的**断掉（否则服务没了、连接还在，
    // 那是"看不见的长连接"，比断开更糟）。
    if (!state.keepAlive && !_appForeground) {
      unawaited(client.setAppState(AppState.background));
    }
  }

  /// 这台此刻要不要前台服务（三条判据里的前两条；第三条"有权限"由
  /// `AppServices` 读平台真值，那是设备级事实）。
  bool get _wantsKeepAlive =>
      !_appForeground && client.state == ConnectionState.serving;

  /// 把前后台态报给**自己这条连接**（`setAppState` 的产品调用点之一，
  /// 另一处是保活撤掉时的那句）。
  ///
  /// 判据是 [connectionForeground]：保活生效时后台也照报 `foreground`
  /// （连接要活着、心跳要继续，通知上那两个按钮就是答案入口）。
  /// 池化之后**每台各报各的** —— 观察者只有一个（`AppStateReporter`），
  /// 扇出在装配层（`main.dart`），免得"谁先看到"变成没人盯的顺序问题。
  void reportToClient(bool appForeground) {
    if (_disposed) return;
    unawaited(
      client.setAppState(
        connectionForeground(appForeground)
            ? AppState.foreground
            : AppState.background,
      ),
    );
  }

  /// 连上（或冷启动）之后落到哪个会话 —— **只用宿主已有的数据**。
  ///
  /// 桌面的"当前打开哪个会话"是**浏览器本地 UI 状态**
  /// （`ui-chat` 的 `ctx.uiWorkspace.openSession`），宿主没有这个字段；
  /// 手机拿得到的只有 `session.list` 的 `updatedAt` 与 `running`。
  /// 所以落点规则只有四档：
  ///
  /// 1. 上次看的那个还在 → 回到它（它要是正在跑，界面直接显示"运行中"）；
  /// 2. 否则 **在跑的里面最新的**（"电脑那边还在跑"是最该先看见的状态）；
  /// 3. 再否则最新 `updatedAt` 的；
  /// 4. 列表为空 / 只有子会话 → `null`，保持空白屏，**不发明会话**。
  ///
  /// 子会话不参与落点：它属于某个父会话的视图（子智能体页另开一条路）。
  SessionSummary? landingSessionOf({String? remembered}) {
    final list = sessions;
    if (list.isEmpty) return null;
    if (remembered != null) {
      for (final row in list) {
        if (row.sid == remembered) return row;
      }
    }
    SessionSummary? best;
    for (final row in list) {
      if (row.subagent) continue;
      if (best == null) {
        best = row;
        continue;
      }
      final betterRunning = row.running && !best.running;
      final sameRunning = row.running == best.running;
      if (betterRunning || (sameRunning && row.updatedAt > best.updatedAt)) {
        best = row;
      }
    }
    return best;
  }

  /// **有没有在途的落点**（`true` = 还在等清单/落点，界面画加载态）。
  ///
  /// 默认 `true`（没有在途落点）：没连电脑、测试里的空模型都按原样画，
  /// 只有真的"进了服务态且还没落过"那一段才是 `false`。
  ///
  /// 不这么定的话，所有"没会话"的正常场景（未配对、列表空）都会被加载态挡住。
  /// 真机反馈与判据见 `app/test/landing_loading_test.dart` 的文件头。
  bool get landingDone => _landingDone;
  bool _landingDone = true;

  /// 是否已经落过一次（只在**第一次**落点时给界面加载态；重连不再闪）。
  bool _everLanded = false;

  /// 进服务态后的那一串：拉清单 → 落点。
  ///
  /// 界面在 `landingDone == false` 的这段窗口画加载态 —— 那正是"清单还没回来、
  /// 却已经画出没有会话那一屏"的来源（真机"连续跳好几个页面"）。
  Future<void> landAfterConnect() async {
    if (!_everLanded && _currentSid == null) {
      _landingDone = false;
      if (!_disposed) notifyListeners();
    }
    // **落点的快照走登记表**（`connectLanding` 那一列）：九项同时发起，
    // 于是"重连之后手机一定是最新值"只有一处表达（`data/host_state.dart`）；
    // 而且目录不会晚于落点才发起（blank 会话的 hero 会先说"拿不到模型"）。
    //
    // 时序（判据见 `connect-landing.md` §2 与 `app-channel-client.md` §2.3）：
    // 1. 九项并行发起；
    // 2. 只 `await` 行 —— 落点读的就是行里的 `updatedAt` / `running`；
    // 3. 落点（`landOnSession`）不等目录，目录失败也不拦它（批次不抛）；
    // 4. **整批的通知合并成一次**：行 / 投影 / 设置 / 任务表 / 三个目录各自都要
    //    通知，不闸住的话启动那一下整棵树重建六次以上。
    //
    // 闸罩住落点那一次通知（不是只罩"其余八项"）：一次重建把行与目录一起画出来，
    // 这正是 blank 会话的 hero 不会先闪"拿不到模型"的那一帧。上面"加载态"那一次
    // 仍在闸外 —— 它必须立刻画出转圈，否则界面会停在上一屏。
    // Note: `.agents/notes/implemented/2026-11-01-refetch-scope-by-trigger.md`。
    await _coalesced(() async {
      final batch = _hostState.startBatch(
        HostStateTrigger.connectLanding,
        sid: _currentSid,
      );
      await batch.rows;
      await landOnSession();
      await batch.others;
    });
  }

  /// 连上之后落到 [landingSessionOf] 挑出来的那个会话（已经有会话就不动）。
  ///
  /// **任何出口都要置 [landingDone]**（`finally`）：清单为空 / 只有子会话也是
  /// 一次"尝试过了"—— 不置的话界面会一直转圈。
  Future<void> landOnSession() async {
    try {
      await _landOnSessionBody();
    } finally {
      if (!_landingDone) {
        _landingDone = true;
        _everLanded = true;
        if (!_disposed) notifyListeners();
      }
    }
  }

  Future<void> _landOnSessionBody() async {
    if (_disposed || _currentSid != null) return;
    // 唯一缝优先（`host.last_session`）；没装配缝时退到旧键（单测）。
    final remembered = _uiState != null
        ? _uiState!.lastSession
        : await _prefs?.read(kLastSessionKey);
    if (_disposed || _currentSid != null) return;
    // **记得的那个会话可能不在已加载的那一页里**（分页之后）：先要整表再判，
    // 否则 `landingSessionOf` 会按第 2/3 档落到"在跑的"或"最新的"上 ——
    // 用户看到的是"它忘了我上次在哪"，而不是"这一页里没有它"。
    if (remembered != null &&
        sessionOf(remembered) == null &&
        _sessionsHasMore) {
      await ensureFullSessionRows();
      if (_disposed || _currentSid != null) return;
    }
    final target = landingSessionOf(remembered: remembered);
    if (target == null) {
      // 第 4 档：列表空 / 只有子会话 ⇒ 不发明会话。此时若电脑侧还有一个 blank，
      // 落上去仍是"这一屏"（照 DSH 的 `reuseOrCreateBlank`，见该方法注释）——
      // 它是**兜底**，不是第 1 档之前的一步。
      await _openBlankSessionIfUnselected();
      return;
    }
    await openSession(target.sid);
  }

  /// 拉会话清单（`session.list`）的**行**：只做行，不碰任何目录。
  ///
  /// 这是"行"那一半（`connectLanding` / `appResume` / `ownWrite` 三种时机都要它，
  /// 登记表在 `data/host_state.dart`）。**它不是"全套再拉一次"的别名**：目录各有
  /// 各的 key（`session.modelCatalog` / `permission.catalog` / …），要它们请调
  /// [refreshHostCatalogs] 或按 key 走登记表。
  ///
  /// **这里不选会话**：落点是 `landOnSession()` 一个人的事（四档规则见
  /// `docs/subsystems/connect-landing.md` §2）。
  /// Note: 为什么不允许两条落点路径 —— 见
  /// `.agents/notes/implemented/2026-10-27-connect-landing-single-path.md`；
  /// 为什么把"捆"拆成"行 / 目录"两半 —— 见
  /// `.agents/notes/implemented/2026-11-01-refetch-scope-by-trigger.md`。
  ///
  /// **失败不吞**：把错误记进 [lastError] 并让界面能显示。
  /// 吞掉的话界面只会显示"空列表"，而用户无从知道是"真没有会话"还是"请求失败了"。
  @override
  Future<void> refreshSessionRows() async {
    try {
      final reply = await _fetchSessionRows(limit: _sessionRowWindow);
      // **没变 ⇒ 什么都不做**（契约 §5.7 的 `notModified`）：不清数据、不报错、
      // 不 `notifyListeners` —— 这一包与手里那份逐字相同，重建一次界面纯属白做。
      final page = reply.value;
      if (page == null) return;
      _applySessionList(page.sessions, hasMore: page.hasMore);
      client.commitSnapshot(reply.key);
      // **设备本地状态跟着清单失效**：清单里没有的会话，它的页签/草稿没有意义
      // （桌面从不清理 `dsh.conversation.<sid>`，那是 localStorage 的便宜，不是产品要求）。
      //
      // **但只在"手里是整表"时剪**（2026-11-01 分页之后加的闸）：`liveSids` 原本等于整份
      // 清单，分页后它只是"已加载那一段" —— 拿它去剪会把窗口外所有会话的页签 / 草稿
      // **删掉**，而用户并没有删它们。宁可留着死数据，也不能删活草稿。
      final ui = _uiState;
      if (ui != null && !page.hasMore) {
        unawaited(ui.pruneSessions({for (final s in _sessions) s.sid}));
      }
      _lastError = null;
      if (!_disposed) notifyListeners();
    } catch (error) {
      // **兜住所有异常，不只 `ProtocolException`**（契约 §9：失败要留声）。
      // 只接 `ProtocolException` 的话，任何别的错（解析、类型、超时…）
      // 都会逃逸成未处理的异步错误 —— 界面**停在空列表且不报错**，
      // 而那正是"连上了却永远没有会话"最容易被误判成"电脑上真没有"的形态。
      _recordError('拉取会话列表失败', error);
    }
  }

  /// 拉**四个宿主目录**：模型 / 权限预设 / Agent 预设 / `repo.info`。
  ///
  /// 它们是"与会话无关、进程级"的一类（口径与逐列判据见
  /// `app-channel-client.md` §2.3）：产品路径里各自按 key 走登记表
  /// （`connectLanding` 一列就是首屏），这里是"四件一起"那件事的名字 ——
  /// 装配与用例需要一份齐全的目录面时用它，**不是**"整套快照"。
  ///
  /// **四份到达只通知一次**：每个目录的 `onChange` 都会 `notifyListeners`，
  /// 不合并的话这四份到达就是四次重建（[_coalesced] 与首屏是同一个闸）。
  Future<void> refreshHostCatalogs() => _coalesced(() async {
    await Future.wait(<Future<void>>[
      refreshModelCatalog(),
      refreshPermissionCatalog(),
      refreshAgentPresets(),
      refreshRepoInfo(),
    ]);
  });

  /// 模型目录：**与会话清单不同周期** —— 它只在电脑上换模型 / 改密钥时变。
  /// 失败只留声：拿不到目录时 picker 说"拿不到"，而不是弹四个假名字。
  @override
  Future<void> refreshModelCatalog() => _catalogs.refreshModels();

  /// 权限预设目录（进程级，与会话无关）。失败只留声：
  /// 拿不到时权限 sheet 说"拿不到目录"，而不是摆三档手抄的名字。
  @override
  Future<void> refreshPermissionCatalog() => _catalogs.refreshPermissions();

  /// Agent 预设目录（hero 上那枚模式 chip 的名字来源）。同样只留声：
  /// 拿不到时 chip 说"拿不到目录"，而不是摆一份手抄的四个内置预设。
  @override
  Future<void> refreshAgentPresets() => _catalogs.refreshPresets();

  /// 没有选中会话时，落到"那个 blank 会话"上。
  ///
  /// ## 为什么要有这一步
  ///
  /// DSH Web 的首页**不是"没有会话"，是"已有会话但它是 blank"**
  /// （`ui-conversation/src/client/skeleton/ConversationMainPanel.tsx:41-43` 的
  /// `hero` 两个来源，实际走的是后者：`shellPhase === 'blank' && openState === 'open'`），
  /// 而那个 blank 会话是**工作区连上时被急切创建**的
  /// （`ui-workspace/src/client/navigation.ts:195-205` 的 `reuseOrCreateBlank()`）。
  /// 手机这边没有这一步 —— 于是"连上电脑后落到的第一屏"是**列表**，
  /// 而那个 blank 会话因为 `sessionVisible`（`ui-workspace/src/client/tree.ts:245`）
  /// 把"blank 且非当前"藏掉，用户在手机上根本看不到它、也就永远看不到 hero。
  ///
  /// 所以：**选中它**（不新建 —— 电脑侧已经有一个了，`session.create` 只会多造一个）。
  /// 挑不到 blank 时就什么都不做：那时列表是空的或全是跑过的会话，
  /// 主界面照旧显示内联列表 / 空态，与 DSH 的"冷启动没有会话"同一个形态。
  ///
  /// Note: 为什么必须有这一步（blank 会话在列表里是藏起来的）与被否方案 —— 见
  /// `.agents/notes/implemented/2026-10-17-blank-session-hero.md`。
  Future<void> _openBlankSessionIfUnselected() async {
    if (_disposed) return;
    if (_currentSid != null) return;
    // **找不到 blank 就什么都不做**（不是建一个）：建是 `createSession` 的事，
    // 这里只负责"选中"。
    final blank = await findBlankSession();
    if (blank == null) return;
    await openSession(blank);
  }

  /// 现有的 blank 会话（`session.list` 的 `blank` 为真的第一个，非子智能体）。
  ///
  /// `null` = 这台电脑上现在没有 blank 会话（列表空 / 全是跑过的会话）。
  ///
  /// ## 为什么"新建会话"要先问它
  ///
  /// DSH Web 的 `startSession` 是 **reuse-or-create**
  /// （`ui-sidebar/src/client/contract/slots.ts:119-121` 原话：
  /// "with a workspace, reuse-or-create its blank session and open it"）——
  /// 先复用现有的 blank，没有才建。而我们原先的「新建会话」直接
  /// `session.create`，**每点一次就在电脑侧多一个会话**（用户反悔不發消息
  /// 也留着，抽屉里慢慢堆满空会话）。
  ///
  /// ## [workspaceId]：只复用这个工作区里的 blank
  ///
  /// 判据照 DSH 的 `createInWorkspace`
  /// （`ui-workspace/src/client/navigation.ts:220-233`）：
  /// `blank && cwd == workspace.path && workspace.sessionIds.includes(id) && !archived`。
  /// 不筛的话，手机会复用一个属于**别的工作区**的 blank，于是"新建会话"
  /// 落进别的分组（或未分组）—— 与 `session.create` 不带 `workspaceId` 同一个症状。
  Future<String?> findBlankSession({String? workspaceId}) async {
    if (_disposed) return null;
    WorkspaceGroup? group;
    if (workspaceId != null) {
      for (final g in _workspaces) {
        if (g.workspaceId == workspaceId) group = g;
      }
      // 给了工作区但清单里没有它：**一个 blank 都不复用** —— 清单过期时宁可新建，
      // 也不要把别组的 blank 拖进这一组（那正是"新会话落进别的分组"的成因）。
      if (group == null) return null;
    }
    for (final s in _sessions) {
      // **拿得出来西就不算 blank**：见 [sessionBlankOf]（行可能停在旧值）。
      if (!sessionBlankOf(s.sid) || s.subagent) continue;
      if (_archivedSids.contains(s.sid)) continue;
      if (group == null) return s.sid;
      if (!group.sessionIds.contains(s.sid)) continue;
      if (s.cwd != group.path) continue;
      return s.sid;
    }
    return null;
  }

  /// Agent 预设目录（`agentPresets.list`）；没拉过是 `null`。转发给 [HostCatalogs]。
  AgentPresetRoster? get agentPresetRoster => _catalogs.agentPresetRoster;

  /// 当前会话跑的是哪个预设（`agentPreset` 投影的 `string | null`）。
  ///
  /// **`null` 就是"这个会话没记过预设"**（老会话，或这台电脑没有预设服务）——
  /// 界面退回"按目录里的默认项显示"或显示 id，不猜一个档。
  ///
  /// 不另判 `_currentSid == null`：与 [permissionValue] 同一条（getter 已按归属判过）。
  String? get agentPresetValue => projections?.agentPreset;

  /// 当前会话归属的工作区；`null` = 清单里没有它（或清单还没到）。
  WorkspaceGroup? get currentWorkspace {
    final sid = _currentSid;
    if (sid == null) return null;
    // 索引按 `_workspaces` 的**同一性**重建（同 `_sessionIndexMap` 的理由：
    // 逐处记重建 = 会漏）。原来这里是 `workspaceGroupOf`，O(工作区×成员) 且
    // 在 hero / sheet 的 build 里被问三次。
    if (!identical(_indexedWorkspaces, _workspaces)) {
      _indexedWorkspaces = _workspaces;
      _workspaceIndex = <String, WorkspaceGroup>{
        for (final group in _workspaces)
          for (final member in group.sessionIds) member: group,
      };
    }
    return _workspaceIndex[sid];
  }

  List<WorkspaceGroup>? _indexedWorkspaces;
  Map<String, WorkspaceGroup> _workspaceIndex = const {};

  /// 一个会话的 `updatedAt`（毫秒）；**不在清单里回 `-1`**（不知道就是最旧，不猜）。
  ///
  /// 两个读者共用这一个口径：
  /// - 新建会话该落哪个工作区（[defaultNewSessionWorkspaceId] 的 `updatedAtOf`）；
  /// - 抽屉 / 首页的**组内排序**（`model/workspace.dart` 的
  ///   `bucketSessionsByWorkspace` 的 `updatedAtOf`，`updated` 档要它）。
  int updatedAtOf(String sid) => sessionOf(sid)?.updatedAt ?? -1;

  /// 新建会话会落在哪个工作区（`null` = 这台电脑一个工作区都没有）。
  ///
  /// 链照 DSH 的 `startSession`：当前会话所在工作区 → 最近工作区
  /// （`ui-workspace/src/client/navigation.ts:320-334`、`:553-572`），
  /// 实现与偏离见 `model/workspace.dart` 的 `newSessionWorkspaceId`。
  ///
  /// **它决定会话进哪个分组**：`session.create` 不带 `workspaceId` 时宿主不把
  /// 会话记进任何工作区的账本（`session-controller/src/commands.ts:116-148`），
  /// 而分组只认账本（`workspace.list` 的 `sessionIds`）—— 那样的会话在抽屉里
  /// 永远是「未分组」（2026-10-22 真机反馈）。
  String? get defaultNewSessionWorkspaceId => newSessionWorkspaceId(
    currentWorkspaceId: currentWorkspace?.workspaceId,
    groups: _workspaces,
    updatedAtOf: updatedAtOf,
  );

  /// 一个工作区的目录。本地行（刚建的 blank）的 `cwd` 用它 —— DSH 的复用判据
  /// 比的就是 `summary.cwd == workspace.path`（`navigation.ts:238-244`）。
  ///
  /// `null` = 清单里没有这个工作区（或这台电脑一个工作区都没有）：
  /// 那时 `cwd` 留空，复用判据本来也不成立。
  String? _workspacePathOf(String? workspaceId) {
    if (workspaceId == null) return null;
    for (final group in _workspaces) {
      if (group.workspaceId == workspaceId) return group.path;
    }
    return null;
  }

  /// 当前会话是不是 blank（"从没被 agent 跑过"）。
  ///
  /// 用它决定主界面显示 hero 还是空态。**会话不在列表里时是 `false`**
  /// （刚 `session.create` 出来、`session.list` 还没刷到时）—— 那时宁可少显示一次 hero，
  /// 也不要把"不知道"当成"blank"（DSH 对不知道的字段一律不给，同一条纪律）。
  bool get currentIsBlank {
    final sid = _currentSid;
    if (sid == null) return false;
    return sessionBlankOf(sid);
  }

  /// 这条会话"还算不算新会话"：**宿主说 blank，并且手里确实没有可见内容**。
  ///
  /// ## 为什么不能只读 `session.list` 的 `blank`
  ///
  /// `blank` 是宿主的字段（`blank && type !== 'turn/start'`，
  /// `packages/api/session-controller/src/list.ts:51`），手机那一行是它的缓存；
  /// 而缓存**只在重读清单时**更新，重读又依赖 `session/title` 之类的通知
  /// （`connector/src/protocol/host-state.ts` 的 `hostStateForSessionEvent`）。
  /// 那条通知一旦没落地（中转抖动 / 进程被冻结 / 清单重取失败），行就永停在
  /// `blank: true` —— 于是顶栏一直写「新建会话」（`displayTitle` 里 blank 压过 title，
  /// 与 DSH `tree.ts:287` 同形），而正文里明明是同一个会话的对话。
  ///
  /// ## 为什么“有可见条目”是硬证据
  ///
  /// 新会话页的判据本来就是"blank **且** 没有可见内容"
  /// （`ui/chat_page.dart` 的 `isBlank && !hasVisibleItems`）。
  /// 而 `OtherItem` 不算 —— 上下文注入 / 系统事件会出现在从未跑过的会话里，
  /// 它们不能把 hero 顶掉（那正是 `2026-10-17-hero-never-rendered-other-items` 那条）。
  /// 所以这里复用的就是同一条口径，不新增第三种"什么算内容"。
  ///
  /// Note: 为什么不再靠“重读清单”纠正 —— 见
  /// `.agents/notes/implemented/2026-11-10-stale-blank-row-self-heals.md`。
  bool sessionBlankOf(String sid) {
    final row = sessionOf(sid);
    if (row == null || !row.blank) return false;
    return !hasVisibleItemsOf(sid);
  }

  /// 这个会话手里有没有**可见**条目（口径与 `ui/chat_page.dart` 的 hero 判据一致）。
  ///
  /// 读的是 `SessionStore.hasVisibleItems` —— **不是** `items.isNotEmpty`：
  /// 正文可以被 [_compactIdleSessions] 放掉，而"有东西"这个事实不能丢。
  bool hasVisibleItemsOf(String sid) => _storeOf(sid).hasVisibleItems;

  /// 拉一次工作区清单（会话列表按它分组）。
  ///
  /// **拿不到就留空**（`_workspaces` 空列表）：界面退回不分组。按 `cwd` 猜分组
  /// 是第二份真值 —— `cwd` 与工作区不是一对一，猜错比不分组更难查。
  /// 方法不存在（老连接器 / 没装 `workspaceController`）与读取失败都走这条：
  /// 分组是增强，不是正确性前提。
  @override
  Future<void> refreshWorkspaces() async {
    try {
      // 形状（分组 + 两列 id，**同一份应答**）在 `wire/rpc/workspace.dart`。
      final reply = await _reads.workspaces();
      // 没变 ⇒ 分组 / 归档集 / 置顶集都已经是这一份。
      if (reply.notModified) return;
      final snapshot = reply.value;
      if (snapshot == null) return;
      if (_disposed) return;
      client.commitSnapshot(reply.key);
      _workspaces = snapshot.groups;
      // 归档集、置顶集与工作区分组**同一份应答**（`workspace.list` 同时带
      // `archivedSessionIds` 与 `pinnedSessionIds`）—— 分两次解析会让
      // "列表看过一眼、归档/置顶集还是旧的"。
      _archivedSids = snapshot.archivedSessionIds;
      _pinnedSids = snapshot.pinnedSessionIds;
      // 工作区被删 ⇒ 裁掉它的折叠记忆（照桌面 `retainAccountKeys`，
      // `ui-workspace/src/client/stores.ts:100-109`）。
      final ui = _uiState;
      if (ui != null) {
        unawaited(
          ui.pruneWorkspaces({for (final g in snapshot.groups) g.workspaceId}),
        );
      }
      if (!_disposed) notifyListeners();
    } catch (_) {
      // 附属信息：不把"拉不到工作区"升级成"会话列表也失败了"。
    }
  }

  /// 工作区分组（**空列表 = 不分组**）。
  List<WorkspaceGroup> get workspaces => _workspaces;
  List<WorkspaceGroup> _workspaces = const [];

  /// 已归档的会话 sid 集合（`workspace.list` 的 `archivedSessionIds`）。
  ///
  /// 它是**列表可见性的第三个判据**（`sessionVisible`，照 DSH Web 的默认过滤档
  /// `ui-workspace/src/client/tree.ts:247-248`）。归档不是删除：手机在「归档」
  /// 列表里列它们，取消归档就回原位。
  Set<String> get archivedSids => _archivedSids;
  Set<String> _archivedSids = const {};

  /// 已置顶的会话 sid 集合（`workspace.list` 的 `pinnedSessionIds`）。
  ///
  /// **registry 全局集合**（不分工作区），顺序在集合里不重要：显示时只按
  /// "置顶 / 非置顶"分区，区内仍照电脑侧给的会话顺序（DSH Web 的 `sectionMembers`，
  /// `ui-workspace/src/client/tree.ts:273-287`）。
  Set<String> get pinnedSids => _pinnedSids;
  Set<String> _pinnedSids = const {};

  /// 已归档的会话行（顺序照会话列表，不另排）。
  List<SessionSummary> get archivedSessions => [
    for (final s in sessions)
      if (_archivedSids.contains(s.sid)) s,
  ];

  /// 归档一个会话。
  ///
  /// - **不带 `stopActivity`**：有活动在跑的会话会被宿主拒（`workspace/session-active`）——
  ///   那是**信息**不是故障。调用方据此弹「停止并归档」（DSH 的 Web 就是这样：
  ///   `ui-workspace/src/client/index.ts:190-208`），带 `stopActivity: true` 重发。
  /// - 成功时把应答里的**归档全集**落进 [archivedSids]（宿主的应答就是权威值，
  ///   不本地猜）。
  ///
  /// @returns 成功与否；失败原因在 [lastError]（`code` 是 `workspace/session-active`
  /// 时该走"停止并归档"）。
  Future<bool> archiveSession(String sid, {bool stopActivity = false}) async {
    try {
      final archived = await _writes.archiveSession(
        sid: sid,
        stopActivity: stopActivity,
        requestId: newRequestId('arc'),
      );
      // 应答认不出就**不动**：有损地落一个归档集会让"哪条是归档的"错位，
      // 而症状只是"列表里少了一条"。**但归档本身已经成功**（宿主回的 ok），
      // 所以仍返回 true —— 不能对写操作说谎；读不出的那一半已经计过数。
      if (archived != null && !_disposed) {
        _archivedSids = archived;
        notifyListeners();
      }
      return true;
    } catch (error) {
      _recordError('归档失败', error);
      return false;
    }
  }

  /// 取消归档（**宿主侧幂等**：没归档过的 id 也成功）。
  Future<bool> unarchiveSession(String sid) async {
    try {
      final archived = await _writes.unarchiveSession(
        sid: sid,
        requestId: newRequestId('unarc'),
      );
      if (archived != null && !_disposed) {
        _archivedSids = archived;
        notifyListeners();
      }
      return true;
    } catch (error) {
      _recordError('取消归档失败', error);
      return false;
    }
  }

  /// 置顶一个会话（`workspace.pin`）。
  ///
  /// 宿主返回**置顶全集**（最近置顶的在前）；手机不本地猜，照应答落。
  /// 归档与置顶互斥：已归档的会话会被宿主拒成 `gateway/bad-request`
  /// （`workspace-controller/src/commands.ts:209-211`）—— 主列表本来就不列
  /// 已归档行，所以这里不预判，出错照实显示。
  Future<bool> pinSession(String sid) async {
    try {
      final pinned = await _writes.pinSession(
        sid: sid,
        requestId: newRequestId('pin'),
      );
      if (pinned == null) {
        // 置顶**是写操作但应答是"整份真值"**：读不出就没法把本地的集合对齐，
        // 而错位的表现是"某条没置顶"。如实报错，不假装成功（与旧行为一致）。
        _recordError('置顶失败', StateError('应答缺少 pinnedSessionIds'));
        return false;
      }
      if (_disposed) return true;
      _pinnedSids = pinned;
      notifyListeners();
      return true;
    } catch (error) {
      _recordError('置顶失败', error);
      return false;
    }
  }

  /// 取消置顶（宿主侧幂等：没置顶过的 id 也成功）。
  Future<bool> unpinSession(String sid) async {
    try {
      final pinned = await _writes.unpinSession(
        sid: sid,
        requestId: newRequestId('unpin'),
      );
      if (pinned == null) {
        _recordError('取消置顶失败', StateError('应答缺少 pinnedSessionIds'));
        return false;
      }
      if (_disposed) return true;
      _pinnedSids = pinned;
      notifyListeners();
      return true;
    } catch (error) {
      _recordError('取消置顶失败', error);
      return false;
    }
  }

  /// 在同一工作区内把 [sid] 移到 [beforeSid] 之前。
  ///
  /// [beforeSid] 为 `null` 表示**追加到末尾**（DSH 的 `beforeSessionId?` 缺省语义）。
  /// 越界（首条上移 / 末条下移）由调用方先挡掉，不发请求。
  ///
  /// 返回的是该工作区**新的**会话顺序（`{sessionIds}`，已换回手机见的 sid），
  /// 所以落本地时直接替换那一组的 `sessionIds`，不重读整份基线。
  ///
  /// **成功即把排序档切到「手动」**（见方法内那条注释）：用户动了顺序就按他动的来。
  Future<bool> moveSession(String sid, {required String? beforeSid}) async {
    final group = workspaceGroupOf(sid, _workspaces);
    if (group == null) {
      _recordError('移动会话失败', StateError('会话不属于任何工作区'));
      return false;
    }
    try {
      final order = await _writes.moveSession(
        workspaceId: group.workspaceId,
        sid: sid,
        beforeSid: beforeSid,
        requestId: newRequestId('mv'),
      );
      if (order == null) {
        _recordError('移动会话失败', StateError('应答缺少 sessionIds'));
        return false;
      }
      _applyWorkspaceOrder(group.workspaceId, order);
      // **用户一动顺序，档位就切到「手动」**（拖动落点提交与菜单上移/下移都经过
      // 这里 —— `main.dart` 的 `_moveFromDrawer` 是唯一调用方）。
      //
      // 理由：[SessionOrder.updated] 档下**账本序不再是显示序**，所以写完账本
      // 不换档，用户看到的就是"拖完一点变化都没有"（精确移动的那条退路失效）。
      // 他既然亲手排了序，就按他排的来 —— 与桌面的同一条行为（`setSessionOrder`
      // 写完把 `orderBy` 切成 `manual`，`ui-workspace/src/client/stores.ts:114-119`）。
      // 这条规则只在这里表达一次，见
      // `.agents/notes/implemented/2026-11-24-session-order-by-recency.md`。
      await _devicePrefs.setSessionOrder(SessionOrder.manual);
      return true;
    } catch (error) {
      _recordError('移动会话失败', error);
      return false;
    }
  }

  /// 把一个**工作区**挪到 [beforeWorkspaceId] 之前（`null` = 移到末尾）。
  ///
  /// 与 [moveSession] 是两条：那条改**组内会话**顺序，这条改**工作区自己**的顺序
  /// （侧栏项目头的上下位置）。宿主返回**整份** `{workspaceIds}`，照它重排
  /// [_workspaces]；应答里没提到的组留在末尾，不丢。
  Future<bool> moveWorkspace(
    String workspaceId, {
    required String? beforeWorkspaceId,
  }) async {
    try {
      final order = await _writes.moveWorkspace(
        workspaceId: workspaceId,
        beforeWorkspaceId: beforeWorkspaceId,
        requestId: newRequestId('mvw'),
      );
      if (order == null) {
        _recordError('移动工作区失败', StateError('应答缺少 workspaceIds'));
        return false;
      }
      _applyWorkspaceListOrder(order);
      return true;
    } catch (error) {
      _recordError('移动工作区失败', error);
      return false;
    }
  }

  /// 改工作区标题（`workspace.rename`）。
  ///
  /// **只替换那一行**，不重读整份基线：宿主回的就是改后的行。
  /// 标题**原样发出**（不在这里 `trim`）：宿主自己 `trim()` 并判空
  /// （`workspace-controller/src/commands.ts:74-77`），重名回
  /// `workspace/name-conflict`（`:80-87`）—— 两条都由 [lastError] 如实带出，
  /// 界面据此提示，**不吞成一句"保存失败"**。
  ///
  /// [title] 与现有标题**完全相同时直接返回 true 不发请求**：宿主那条路径
  /// 也会跳过落盘（`:80-83`），但白跑一次往返没有意义。
  Future<bool> renameWorkspace(String workspaceId, String title) async {
    final current = _workspaceById(workspaceId);
    if (current == null) {
      _recordError('重命名工作区失败', StateError('没有这个工作区：$workspaceId'));
      return false;
    }
    if (current.title == title) return true;
    try {
      final row = await _writes.renameWorkspace(
        workspaceId: workspaceId,
        title: title,
        requestId: newRequestId('wrn'),
      );
      if (row == null) {
        _recordError('重命名工作区失败', StateError('应答缺少 workspace 行'));
        return false;
      }
      _replaceWorkspaceRow(row);
      return true;
    } catch (error) {
      _recordError('重命名工作区失败', error);
      return false;
    }
  }

  /// 注销一个工作区注册（`workspace.delete`）。
  ///
  /// **只删注册**：目录与会话都留在宿主的磁盘上（宿主
  /// `workspace-controller/src/commands.ts:94` 的原注释）。所以本地只摘掉这一组，
  /// **不碰 [_sessions]** —— 那些会话可能还挂着，界面文案也不能写"删除项目"。
  ///
  /// 应答认不出（`null`）时**不动本地表**：凭空摘掉一组会让用户以为删成功了。
  Future<bool> deleteWorkspace(String workspaceId) async {
    try {
      final deleted = await _writes.deleteWorkspace(
        workspaceId: workspaceId,
        requestId: newRequestId('wdl'),
      );
      if (deleted != true) {
        _recordError('删除工作区失败', StateError('应答不是 {deleted: true}'));
        return false;
      }
      _dropWorkspace(workspaceId);
      return true;
    } catch (error) {
      _recordError('删除工作区失败', error);
      return false;
    }
  }

  WorkspaceGroup? _workspaceById(String workspaceId) {
    for (final group in _workspaces) {
      if (group.workspaceId == workspaceId) return group;
    }
    return null;
  }

  /// 用应答里的那一行替换同 id 的组；顺序不动（改名/改归属都不该跳位）。
  void _replaceWorkspaceRow(WorkspaceGroup row) {
    if (_disposed) return;
    _workspaces = [
      for (final group in _workspaces)
        if (group.workspaceId == row.workspaceId) row else group,
    ];
    notifyListeners();
  }

  /// 摘掉一组。**只动分组表**：会话列表原样保留。
  void _dropWorkspace(String workspaceId) {
    if (_disposed) return;
    _workspaces = [
      for (final group in _workspaces)
        if (group.workspaceId != workspaceId) group,
    ];
    notifyListeners();
  }

  /// 用应答里的**整份**顺序重排 [_workspaces]。
  ///
  /// 只认已知的 workspaceId：应答里多出来的（宿主新增、手机还没读到的）跳过，
  /// 没提到的保留在末尾 —— 排序是增强，**不能因为一次重排把组弄丢**。
  void _applyWorkspaceListOrder(List<String> order) {
    if (_disposed) return;
    final byId = {for (final group in _workspaces) group.workspaceId: group};
    final next = <WorkspaceGroup>[
      // 应答里多出来的 id（宿主新增、手机还没读到）落成 null 被丢掉 ——
      // 排序是增强，不认识的组留在下面那段兜底里。
      for (final id in order) ?byId[id],
    ];
    final seen = {for (final group in next) group.workspaceId};
    for (final group in _workspaces) {
      if (!seen.contains(group.workspaceId)) next.add(group);
    }
    _workspaces = next;
    notifyListeners();
  }

  /// 用应答里的顺序替换那一组的 `sessionIds`。**只动这一组**：别的组没有新真值。
  void _applyWorkspaceOrder(String workspaceId, List<String> sessionIds) {
    if (_disposed) return;
    _workspaces = [
      for (final group in _workspaces)
        if (group.workspaceId == workspaceId)
          WorkspaceGroup(
            workspaceId: group.workspaceId,
            title: group.title,
            path: group.path,
            sessionIds: sessionIds,
          )
        else
          group,
    ];
    notifyListeners();
  }

  /// 记一次失败（与 `switchPermission` 同一条纪律：**兜住所有异常**，
  /// 不只 `ProtocolException`，别让形状不对 / 超时逃逸成未处理的异步错误）。
  void _recordError(String what, Object error) {
    _lastError = error is ProtocolException
        ? error
        : ProtocolException(ErrorCode.internal, '$what：$error');
    if (!_disposed) notifyListeners();
  }

  /// 某个会话此刻有几个**未决**待处理（审批/提问，从本地投影数）。
  ///
  /// 与 UI 层 `TakeoverController` 的桶同源而未连通：那里管"输入栏显示哪个"，
  /// 这里管"列表里告诉用户有几个"。**故意不合成一个** —— 数据层不认识 UI 状态机。
  /// 会话行的待处理计数。
  ///
  /// 直接读 `SessionStore.pendingCount`（**它自己按条目列表同一性缓存**，
  /// `session_store.dart:114-122`），不再每次列表刷新都重扫全部条目：
  /// 原来这条在"会话数 × 条目数"上是 O(n²) 的。
  int _pendingCountOf(String sid) => _storeOf(sid).pendingCount;

  /// 新建会话。
  ///
  /// **会话由电脑侧建**（它才是会话的 owner），所以这里走 `session.create`，
  /// 然后把新 sid 加进列表并打开它。
  ///
  /// ## 同一时刻只发一次（照 DSH Web 的 `connecting` 表）
  ///
  /// `ui-workspace/src/client/navigation.ts:224-231` 的 `connectBlank` 对
  /// "同一个工作区 + 同一个预设"的重复调用**合流到同一个 promise**。
  /// 我们原来没有这一层：`session.create` 往返期间再点几次就发几次，
  /// 每次一个新 `requestId`，于是电脑侧多出几个空会话（2026-11-07 真机：
  /// 1 秒内 3 个只有会话头的文件）。
  ///
  /// 键是"目标工作区 + 预设"而不只是会话：DSH 允许同一工作区里同时开
  /// 不同预设的新会话，那两次点击本来就该各建一个。
  ///
  /// [workspaceId] / [agentPreset] 是 hero 上那两枚 chip 的选择。
  ///
  /// **不给 `workspaceId` 时按 DSH 的链解析**（显式 → 当前会话工作区 →
  /// 最近工作区，见 [defaultNewSessionWorkspaceId]）：不带 `workspaceId` 建的
  /// 会话不会进任何工作区的账本（`session-controller/src/commands.ts:116-148`），
  /// 而分组只认账本 —— 那样的会话在抽屉里**永远是「未分组」**。
  /// 解析不出来（这台电脑一个工作区都没有）时才真的不塞：那时"未分组"是事实。
  ///
  /// Note: 链的来源、被否方案（`cwd` / 本地塞组 / 默认工作区）与代价 ——
  /// 见 `.agents/notes/implemented/2026-10-22-new-session-lands-in-a-workspace.md`；
  /// 在途合并与"本地行不再自称非空"见
  /// `.agents/notes/implemented/2026-11-08-new-session-inflight-guard.md`。
  ///
  /// [agentPreset] 仍然是"不给就不塞"（DSH 有默认预设）。
  ///
  /// 选预设走这里而不是 `agentPresets.select`：后者对**跑过一轮**的会话会拒
  /// （`agent-preset/locked`，`agent-preset-registry/src/index.ts:351`），
  /// 而建会话时带上根本不会碰到那条限制。取舍见
  /// `.agents/notes/implemented/2026-10-17-blank-session-hero.md`。
  Future<void> createSession({String? workspaceId, String? agentPreset}) {
    final targetWorkspaceId = workspaceId ?? defaultNewSessionWorkspaceId;
    final key = '${targetWorkspaceId ?? ''}\u0000${agentPreset ?? ''}';
    final running = _creatingSessions[key];
    if (running != null) return running;
    late final Future<void> attempt;
    attempt =
        _createSession(
          workspaceId: targetWorkspaceId,
          agentPreset: agentPreset,
        ).whenComplete(() {
          // **只清掉自己**：合流的后来者拿到的仍是同一个 future，
          // 而下一轮点击该起一次新请求。
          if (identical(_creatingSessions[key], attempt)) {
            // 表里存的是"那一次请求的 future"：移除时它已经完成，返回值只是同一个
            // future —— `ignore()` 明说"这里不关心它"，否则 lint 会把取返回值当成丢异常。
            _creatingSessions.remove(key)?.ignore();
          }
        });
    _creatingSessions[key] = attempt;
    return attempt;
  }

  /// 在途的"新建会话"（键 = 工作区 + 预设），值 = 那一次请求。
  final Map<String, Future<void>> _creatingSessions = {};

  /// 某个工作区有没有"新建会话"正在路上。界面据此只提示一次，
  /// 而不是每点一下弹一句。
  bool get creatingNewSession => _creatingSessions.isNotEmpty;

  /// [createSession] 的实际执行体（只有一次，由在途表保证）。
  Future<void> _createSession({
    required String? workspaceId,
    required String? agentPreset,
  }) async {
    // 方法名与参数形状（含"两个可选键只发有值的那个"）在
    // `wire/rpc/session.dart` 的 `createSession`；`sid` 缺失会在那边计数并回 null。
    final sid = await _writes.createSession(
      workspaceId: workspaceId,
      agentPreset: agentPreset,
      requestId: newRequestId('new'),
    );
    if (sid == null) {
      throw const ProtocolException(
        ErrorCode.internal,
        '新建会话没有返回 sid（电脑侧实现不对？）',
      );
    }
    // **本地这一行必须自称 blank**：刚从 `session.create` 回来的会话
    // **一定是空会话**（宿主只会复用一个 blank 或造一个新的，两者都还没开轮次，
    // `api/session-controller/src/commands.ts:120-142` 的 `reusable` 判据）。
    //
    // 原来这里写的是 `SessionSummary(sid, title:'', updatedAt:0)` —— `blank`
    // 默认 `false`（`model/chat_item.dart:825`），于是这一行同时撒了两个谎：
    // ① App 把"桌面按 `sessionVisible` 藏起来的空会话"画成了一行正常会话；
    // ② 下一次 `findBlankSession` 看不见它（它说自己是空会话吗？不是），
    //    复用保护形同虚设 —— 连点几次就真的建出几个（2026-11-07 真机）。
    //
    // `cwd` 也必须带上：DSH 的复用判据是
    // `blank && cwd == workspace.path && workspace.sessionIds.includes(id)`
    // （`ui-workspace/src/client/navigation.ts:238-244`）。少了它，清单刷新
    // 失败 / 还没到时这一行**不会被下一次「新建会话」复用**。
    _sessions = [
      SessionSummary(
        sid: sid,
        title: '',
        updatedAt: 0,
        blank: true,
        cwd: _workspacePathOf(workspaceId),
      ),
      ..._sessions.where((s) => s.sid != sid),
    ];
    if (!_disposed) notifyListeners();
    await openSession(sid);
    // **建完立刻重读会话清单**：标题 / 更新时间 / blank 的真值都在电脑侧，
    // 本地那一行只是"先摆上"，不是账本（2026-10-22 那条重读工作区同理）。
    // 失败由 `refreshSessionRows` 自己记进 [lastError]，不影响"会话已经建好"。
    await refreshSessionRows();
    // **建完立刻重读工作区清单**：分组只认 `workspace.list` 的 `sessionIds`
    // （`workspaceGroupOf`），而刚建出来的会话还没进那份快照 ——
    // 不重读的话抽屉会把它摆在「未分组」，直到下一次刷新（实测：杀 App 重开才对）。
    // 失败只留声（`refreshWorkspaces` 自己兜），不影响"会话已经建好"这个事实。
    await refreshWorkspaces();
  }

  /// 在一轮的收口处**分支**（`session.fork`），回子会话别名。
  ///
  /// 成功后**重拉一次会话列表**：子会话要进抽屉（与 `createSession` 同一步）。
  /// 失败把原因留在 [lastError] 并返回 `null` —— 界面如实弹错误，
  /// **不假装成功**（fork 是宿主状态，客户端伪造不了）。
  Future<String?> forkSession(String sid, {int? atSeq}) async {
    try {
      final child = await _writes.forkSession(sid: sid, atSeq: atSeq);
      if (child == null) {
        _recordError('分支失败', StateError('电脑侧的分支应答形状认不出'));
        return null;
      }
      // 与切模型同一条：自己的写走登记表的 `ownWrite` 列（重拉行）。
      await refreshAfterOwnWrite(sid: sid);
      return child;
    } catch (error) {
      _recordError('分支失败', error);
      return null;
    }
  }

  /// 冷启动：把本地库里的条目读回界面，并把水位装回连接层。
  ///
  /// ## 三条判据（任何一条不成立就退回"从零开始"，而不是猜）
  ///
  /// 1. **只在这个会话内存里还没有内容时做**：已经有内容的会话（同一进程里切回来）
  ///    不需要读盘，读了反而会把更新的内存态盖成旧的；
  /// 2. **水位取条目的 `seq` 上界**，不取 `cursors` 表的计数器 —— 计数器在
  ///    "事件因空洞没入库、却照样落了盘"时可能超前于内容；
  /// 3. **一条条目都没有 ⇒ 什么都不做**（不调 `restoreSession`）：
  ///    "声称我有到 N、界面却是空的"是唯一不可接受的方向。
  Future<void> _restoreLocalHistory(String sid) async {
    final read = _readLocalItems;
    if (read == null || _disposed) return;
    final store = _storeOf(sid);
    // **正文在手就不再读盘**；但被 [compact] 放掉过（`isCompacted`）时必须读 ——
    // 否则"放掉之后后台又来了两条"会让这一屏永远只剩那两条。
    if (store.items.isNotEmpty && !store.isCompacted) return;
    try {
      final stored = await read(sid);
      if (_disposed || stored.isEmpty || store.items.isNotEmpty) return;
      final items = <ChatItem>[];
      var highest = 0;
      for (final row in stored) {
        final event = row.toEvent();
        if (event.seq > highest) highest = event.seq;
        try {
          final projection = projectEvent(
            itemId: event.itemId,
            type: event.type,
            seq: event.seq,
            data: event.data,
            fields: _eventFields,
            time: event.time,
            previous: null,
            turn: _turnOfEvent(event, sid),
          );
          items.addAll(projection.items);
        } on StateError catch (error) {
          _projectionFailures[sid] = '${event.type}(seq=${event.seq})：$error';
        }
      }
      if (items.isEmpty) return;
      store.replaceAll(items);
      client.restoreSession(sid, since: highest);
      if (!_disposed) notifyListeners();
    } catch (error) {
      // 读盘失败不是错误：退回"从零开始"，电脑侧会把窗口给回来。
      _recordError('读取本地会话记录失败', error);
    }
  }

  /// 打开一个会话：订阅它，并把条目喂给 store。
  ///
  /// **不传水位**：`since` 由连接层按"手里到哪了"自己带（契约 §5.7）。
  /// 这里传过一个默认 0，于是同一进程里第二次打开同一个会话也要求整窗重放
  /// —— 那正是"没变就别再搬"要消灭的东西。判据见
  /// `.agents/notes/implemented/2026-11-01-resume-from-persisted-watermark.md`。
  Future<void> openSession(String sid) async {
    // **流式尾属于「那一个会话正在生成的内容」，换会话就作废**：
    // 它是页面上的一个虚拟尾条目（`ui/chat_page.dart` 的 `hasLive`），
    // 而 `_liveTail` 是 AppModel 上的单例 —— 不清的话，新会话页会继续
    // 画上一个会话的流式正文，而顶栏已经是新会话（2026-11-10 真机，公网中转）。
    // 与 [_liveTailBelongs] 配套：那一条挡住旧会话后续帧把尾巴重新填上。
    if (_currentSid != sid) _setLiveTail(null);
    _currentSid = sid;
    // 打开它就是"看见了"：未读的完成点当场消失（DSH 的"在主视图里就清"，`:511`）。
    _rows.markSeen(sid);
    if (!_disposed) notifyListeners();

    // 订阅前先把这一路的事件流接上（顺序反了会丢掉开启帧 —— 那是第一帧）。
    _deltaSubs[sid] ??= client.sessionUpdates(sid).listen((delta) {
      _onDelta(sid, delta);
    });

    // 记住"上次看的是哪个"：下次连上（或冷启动）落回它 —— 见 [landingSessionOf]。
    final ui = _uiState;
    if (ui != null) {
      unawaited(ui.setLastSession(sid));
    } else {
      unawaited(_prefs?.write(kLastSessionKey, sid));
    }
    // 页签：**按会话懒读一次**（不在 `build` 里读盘），读到的 id 进内存。
    unawaited(_loadView(sid));

    // **冷启动先把本地库的内容放回界面**（判据见 `core/session_restore.dart`）：
    // 读回条目 → 界面立刻有内容 → 水位取条目的 `seq` 上界 → 订阅带它。
    // 读不到就不调 [restoreSession]（保持水位 0 = 电脑侧给整窗，与今天一致）。
    await _restoreLocalHistory(sid);
    try {
      await client.subscribe(sid);
      _lastError = null;
      // 重新订阅成功 ⇒ 拿到的是一窗新快照，上一次翻页失败（`window-missed`）
      // 已经不成立了。不清的话那条提示会**永远挂在最早那一端**
      // （`ui/history_failure_note.dart` 读的就是它）。
      _historyFailure.remove(sid);
    } on ProtocolException catch (error) {
      _lastError = error;
      if (!_disposed) notifyListeners();
    }

    // 点开会话就拉两个会话级快照：任务表（`job.list`）与投影包
    // （统计条 / 轨迹 / 子智能体 / 交付物 / 权限档）。**走登记表的 `openSession` 列**
    // （`data/host_state.dart`），于是"开会话该重取哪些快照"只有一处。
    // 失败只留声 —— 任务面板空着比整个会话打不开更可接受。
    try {
      await _hostState.triggered(HostStateTrigger.openSession, sid: sid);
    } on ProtocolException catch (error) {
      _lastError = error;
      if (!_disposed) notifyListeners();
    }
    // 换了会话就重判通知：切到的那个会话不该再有一条"等你处理"挂在通知栏里
    // （与"点进去绿点消失"同一条判据）。
    _syncNotices();
    // 切到的这个会话要全量，其余**不在看也不在跑**的只留事实（见那个方法的三条条件）。
    // 放在最后：它不依赖上面任何一次网络往返的结果。
    _compactIdleSessions(keep: sid);
  }

  /// 把**不在看、不在跑、没有待处理**的会话正文放掉（只留计数与"有内容"的事实）。
  ///
  /// ## 为什么需要它
  ///
  /// `_stores` 原来只增不减（整个类里只有 `dispose` 清它），于是"今天点开过多少个会话"
  /// 直接等于"内存里压着多少条正文"。条目是落盘的（`StoreItemPersister`），所以
  /// 正文全部可以重新从本地库读回来 —— 内存里没必要一直留着。
  ///
  /// ## 三条条件都是既有事实，不引入任何上限数字
  ///
  /// - **不在看**：`sid != _currentSid`。看着的那个必须全量（它就是屏幕上的东西）。
  /// - **不在跑**：`_rows.runningOf(sid)` 为假。在跑的会话随时会追加条目，放掉等于刚放就要重建。
  /// - **没有待处理**：`store.pendingCount == 0`。审批卡长在条目里，放掉会丢角标与提醒。
  ///
  /// ## 还有一条能力前提
  ///
  /// `_readLocalItems == null`（单测 / 没有本地库的装配）时**一律不压缩**：
  /// 读不回来就不该放掉。这是能力判据，不是闸门。
  ///
  /// Note: 为什么不删整张表、为什么不退订、四个边角 —— 见
  /// `.agents/notes/implemented/2026-11-11-session-memory-compaction.md`。
  void _compactIdleSessions({required String? keep}) {
    if (_readLocalItems == null) return;
    for (final entry in _stores.entries) {
      final sid = entry.key;
      if (sid == keep || sid == _currentSid) continue;
      if (_rows.runningOf(sid)) continue;
      final store = entry.value;
      if (store.pendingCount > 0) continue;
      store.compact();
      // **同一台会话的附属缓存一起放掉**：改动记录按 `'<sid>:<seq>'` 存
      // （`_changesBySeq`），一个会话看过的每一轮都留一条、永不清理。
      // 重开这一屏时 `_ChangedFilesCard` 会在 `initState` 里重新拉（`loaded == false`），
      // 所以放掉不会让卡片变空 —— 只是不会再替没人看的会话留着。
      final prefix = '$sid:';
      _changesBySeq.removeWhere((key, _) => key.startsWith(prefix));
      _changesFailures.removeWhere((key, _) => key.startsWith(prefix));
      _changesLoading.removeWhere(prefix.startsWith); // 集合里是 key 本身
    }
  }

  /// 关闭当前会话（退订）。
  Future<void> closeSession() async {
    final sid = _currentSid;
    _currentSid = null;
    // 没有当前会话了，流式尾也不该继续画（同 [openSession] 那条）。
    _setLiveTail(null);
    if (!_disposed) notifyListeners();
    if (sid == null) return;
    await _deltaSubs.remove(sid)?.cancel();
    try {
      await client.unsubscribe(sid);
    } on ProtocolException {
      // 退订失败不值得打扰用户：本地已经不再显示它了。
    }
  }

  /// 往前翻一页历史（UI 滚到顶时调）。
  ///
  /// ## 为什么需要它
  ///
  /// 电脑侧只给**一个窗口**（DSH 的 `DEFAULT_MAX_MESSAGES = 50`，
  /// `history.ts:38`），而 `session.subscribe` 的回包一直在说
  /// "还有更早的历史"（`connector/src/session-subscriptions.ts:80-85`）。
  /// 早期手机侧把那个回包丢了、也没有 `session.page`，于是
  /// **"历史上明明有 20 轮，手机上只看到最近 3 轮"**。
  ///
  /// ## 规则照 DSH Web
  ///
  /// `client/sessions/session.ts:405` 的原话："Prepend one Turn-aligned page:
  /// at least 50 messages and two Turn starts, capped at 500 messages."
  /// 窗口参数在 `SyncClient` 的常量里（`kHistoryPage*`）。
  ///
  /// ## 翻到的条目怎么落
  ///
  /// **走与 `_onDelta` 同一条投影路径**（不是另写一份）：这样"翻页拿到的历史"
  /// 与"订阅快照拿到的历史"渲染规则完全一致，不会两套。
  ///
  /// 返回是否真的翻到了新条目（UI 用它决定要不要再翻一次）。
  Future<bool> loadOlderHistory(String sid) async {
    if (_loadingOlder.contains(sid)) return false;
    if (!client.hasOlderHistory(sid)) return false;
    final store = _storeOf(sid);
    // 切点 = 当前最早一条的 seq。**没有条目时不翻**（那说明快照还没到，
    // 此时翻只会拿到同一窗口）。
    final earliest = store.items.isEmpty ? null : store.items.first.seq;
    if (earliest == null) return false;

    _loadingOlder.add(sid);
    try {
      final page = await client.page(sid: sid, beforeSeq: earliest);
      if (page.failure != null) {
        // **失败不当成"没有更多"**：`session/window-missed` 的契约动作是
        // 「重新订阅走快照」（§3.1）。这里只留声，让用户手动重进会话。
        _historyFailure[sid] = page.failure!;
        if (!_disposed) notifyListeners();
        return false;
      }
      // **翻到的页也带 `hasMore`**：电脑侧在每一页都告诉还有没有更早的。
      // 它由连接层收着（`SyncClient.hasOlderHistory`），这里只清失败标记。
      _historyFailure.remove(sid);
      if (page.events.isEmpty) return false;

      // 与 `_onDelta` 同一条路径：逐条投影、逐条隔离、upsert 进 store。
      final items = <ChatItem>[];
      for (final event in page.events) {
        // **状态事件不落条目**（判据见 [_isStateOnlyEvent]）：翻页这条入口
        // 与收帧那条必须同一条规则，否则"往回翻一页"就会把 `goal/change`
        // 变成一行永远不显示的 `OtherItem` 塞进本地库。
        if (_isStateOnlyEvent(event.type)) continue;
        try {
          final projected = projectEvent(
            itemId: event.itemId,
            type: event.type,
            seq: event.seq,
            data: event.data,
            fields: _eventFields,
            time: event.time,
            previous: store.byId(event.itemId),
          );
          items.addAll(projected.items);
        } on StateError catch (error) {
          _projectionFailures[sid] = '${event.type}(seq=${event.seq})：$error';
        }
      }
      store.upsertAll(items);
      if (!_disposed) notifyListeners();
      return true;
    } finally {
      _loadingOlder.remove(sid);
    }
  }

  /// 这个会话还有没有更早的历史（`sync.hello` 的应答）。
  ///
  /// **问连接层**：anchor 的来源是 `sync.hello` 的批量应答
  /// （`connector/src/handlers.ts:767` 起），那里每个 sid 都带 `hasMore`。
  bool get hasOlderHistory {
    final sid = _currentSid;
    return sid != null && client.hasOlderHistory(sid);
  }

  /// 翻页失败的原因（`session/window-missed` 等）；`null` = 没失败。
  String? get historyFailure {
    final sid = _currentSid;
    return sid == null ? null : _historyFailure[sid];
  }

  /// 正在翻页的会话集（同一会话不并发翻 —— 两次并发会拿到同一页）。
  final Set<String> _loadingOlder = <String>{};

  /// `sid → 翻页失败的原因`。
  final Map<String, String> _historyFailure = <String, String>{};

  /// 会话行的运行态事实（在跑 / 子智能体在跑 / 未读完成 / 活时钟 / 轮号）。
  ///
  /// 判据与"为什么不再自建状态机"都在 `data/session_rows.dart` 的文件头。
  late final SessionRows _rows = SessionRows(
    rowOf: sessionOf,
    currentSidOf: () => _currentSid,
  );

  /// 这个会话此刻在跑吗（唯一真值：宿主的 `status` 帧 + `session.list` 覆盖）。
  bool runningOf(String sid) => _rows.runningOf(sid);

  /// 这个会话有几个**直接子智能体**此刻在跑（公式照桌面 `tree.ts:381-386`）。
  int runningChildrenOf(String sid) => _rows.runningChildrenOf(sid);

  /// 这个会话"跑完了、但我没看着"—— DSH 的 `completionUnread`。
  ///
  /// **派生、不落盘**：DSH 的浏览器端也只持有一个 `Set<SessionId>`
  /// （`ui-session/src/client/index.ts:292`），刷新即丢；代价如实记 ——
  /// 杀 App 即丢，与浏览器刷新一致（这是"一个提示"，不是持久事实）。
  bool completionUnreadOf(String sid) => _rows.completionUnreadOf(sid);

  /// 本轮开始的时刻（毫秒 epoch）；`null` = 不知道。
  ///
  /// 兜底读 `trajectory` 投影里那一轮的 `startTime`，但**只对当前会话** ——
  /// 投影是按当前会话读的，别的会话拿它等于张冠李戴。
  int? turnStartedAtOf(String sid) {
    final fromEvents = _rows.startedAtOf(sid);
    if (fromEvents != null) return fromEvents;
    if (sid != _currentSid) return null;
    return trajectory?.runningTurn?.startTime;
  }

  // Note: 逐条错误隔离（一条坏事件不再炸掉整批）+ 插话判定（DSH
  // SteeringHistory 的移植）—— 见
  // .agents/notes/implemented/2026-10-17-conversation-rendering-fills-dsh-gaps.md
  /// 这条事件属于第几轮：事件自带 `data.turn` 就用它，否则退回
  /// "最近一次 `turn/start` 的轮号"（[SessionRows.currentTurnOf]）。
  /// 两边都没有就是 `null` —— 那种条目在轮组里落进"未归属"，不参与折叠（不猜）。
  int? _turnOfEvent(SessionEvent event, String sid) {
    final raw = event.data is Map ? (event.data as Map)['turn'] : null;
    return raw is int ? raw : _rows.currentTurnOf(sid);
  }

  /// **状态事件**：只改投影、没有可渲染的正文，所以两条投影入口（收帧 / 翻页）
  /// 都不落条目。
  ///
  /// 今天只有 `goal/change`（目标条那一格，`goal/src/index.ts:142-155` 的 fold）。
  /// `agent/inbox/spliced` **不在这里**：它还要喂收件箱追踪器，只在收帧路径上
  /// `continue`（见 [_onDelta]）—— 翻页翻到的旧插队不该重算追踪器。
  static bool _isStateOnlyEvent(String type) => type == 'goal/change';

  void _onDelta(String sid, SessionDelta delta) {
    if (_disposed) return;
    final store = _storeOf(sid);

    // **纯流式的 delta 不进通知路径**（P3）。
    //
    // 流式期间一批 delta 只有 `liveMessage`（没有持久事件），而下面那段
    // `_touchSummary` + `_syncNotices` 会 `notifyListeners()` —— 于是**整页重建**
    // 每秒几十次，重建的东西一个字节都没变（列表、抽屉、统计条都读不到流式内容）。
    //
    // 现在：这类 delta 只写 [liveTail]（尾条目自己订阅），页面**一次都不重建**。
    // 尾条目的**存在性**变了（从没有流到有流）仍要通知一次 —— 那是列表格数变了，
    // 而它不是"流式期间"。
    //
    // Note: 判据与计数器证明（"流式期间页面重建 = 0"）见
    // `.agents/notes/implemented/2026-10-31-host-state-sync.md` 与 `test/live_tail_test.dart`。
    if (delta.events.isEmpty) {
      // `_setLiveTail` 的返回值 = "格数变了"，只有那种情况才需要整页通知一次。
      final live = delta.liveMessage;
      if (live != null && _liveTailBelongs(sid) && _setLiveTail(live)) {
        notifyListeners();
      }
      return;
    }

    // **持久事件** → 投影成界面条目 → upsert。
    // 一次恢复可能带一批：`upsertAll` 内部把通知合并成一次。
    if (delta.events.isNotEmpty) {
      final items = <ChatItem>[];
      var inboxChanged = false;
      // 这一批里有没有 `turn/end`（循环末尾据此补一次会话行 —— 见下面那段注释）。
      var turnEnded = false;
      // 这一批里有没有持久的助手消息（决定要不要清掉流式槽位）。
      var assistantPersisted = false;
      // 这一批里有没有 `goal/change`（决定要不要重读投影 —— 见循环之后）。
      var goalChanged = false;
      final tracker = _inboxTrackers.putIfAbsent(sid, () => _InboxTracker());
      // **本批已投影的条目**（itemId → 条目）：`tool/call` 与 `tool/result`
      // 可能在同一个 delta 里先后到达，而 `store.upsertAll` 在循环之后才发生 ——
      // 那时结果要找的"前一个条目"还没落表。所以前一个值按
      // "本批优先、落表兜底"取（DSH 的 `update(context, match)` 同样是
      // 在同一个 Context 里滚动状态，不是回到库里查）。
      final inBatch = <String, ChatItem>{};
      for (final event in delta.events) {
        // **"这一轮在跑吗"不在这里判**：它走宿主的 `status` 帧（见 `_runningSids`）。
        // `turn/start` 的 `time` 仍然是活时钟的起点 —— 那是事件的**时间事实**，
        // 推送里没有它。
        if (event.type == 'turn/start') {
          _rows.noteTurnStart(sid, time: event.time);
          // 唤醒判据要**这一轮从哪个 seq 开始**（DSH 的 `location.turn.start.seq`）。
          tracker.noteTurnStart(event.seq);
          // 这一行不再是「新建会话」占位行（宿主同一条规则，见 [_applySessionStarted]）。
          _applySessionStarted(sid);
        }
        // 唤醒判据还要**这一条消息落在第几步**（DSH 的 `location.step.step`）：
        // 只有"本轮第 1 步"的非人消息才可能是唤醒（见 [_InboxTracker.claimIfWaking]）。
        // 这两类事件照旧投影成 `OtherItem`，只是顺手记一笔状态。
        if (event.type == 'step/start') tracker.noteStepStart(event.data);
        if (event.type == 'step/end') tracker.noteStepEnd();
        // **`session/title` 不是条目，是标题的真值**：DSH 生成/改名时落一条
        // （`session-title/src/index.ts` 的 fold 就认这个 type）。它进条目表
        // 只会渲染出一条莫名其妙的"其它事件"，所以在这里截住并落地成标题。
        if (event.type == 'turn/end') turnEnded = true;
        // 这一批里出现了**持久的助手消息** → 流式槽位该让位（见下面清空那段）。
        if (event.type == 'assistant/message') assistantPersisted = true;
        // **不在 `turn/start` 刷新清单**（试过，是回归）：`session.list` 的快照会
        // 把 `running` 一并覆盖，于是"刚到的 `status: true`"被快照里的旧 `false`
        // 压掉，运行条闪一下就没（`running_reconnect_test` 当场抓到）。
        // 模型同步的落点改到"回到前台"（`main.dart` 的 `didChangeAppLifecycleState`）。
        if (event.type == 'session/title') {
          final title = event.data is Map ? (event.data as Map)['title'] : null;
          if (title is String && title.isNotEmpty) {
            _applySessionTitle(sid, title);
          }
          continue;
        }
        // **`agent/inbox/spliced` 是排队队列的变化**：消息进/出队列时落一条
        // （真日志里常见）。条目表里它是一条不可见的"其它事件"，而**排队条
        // 要跟着变** —— 投影不推这件事（它只在打开会话时读一次），
        // 所以在这里记一笔，循环结束后重读投影。
        if (event.type == 'agent/inbox/spliced') {
          if (event.data is Map) {
            tracker.applySplice(
              Map<String, Object?>.from(event.data as Map),
              event.seq,
            );
          }
          inboxChanged = true;
          continue;
        }
        // **`goal/change` 是目标条那一格的唯一来源**：目标的身份 / 阶段 / 正文
        // 只由它改（`packages/goal/goal/src/index.ts:142-155` 的 fold；
        // 它另外也认 `source.kind === 'goal'` 的用户消息，但那种只推进
        // `roundsStarted`（`fold.ts:326-330`）—— 而条子不画轮次）。
        // 它没有可渲染的正文，所以**不落条目**（与 `agent/inbox/spliced` 同一条：
        // 状态事件不是会话内容）；但投影只在打开会话时读过一次，
        // 不在这里记一笔，电脑上 `/goal` 改了目标、手机上那条要等到下一轮结束才变。
        //
        // Note: 为什么是"事件到了就重读"而不是动作成功后自己重读 —— 见
        // `.agents/notes/implemented/2026-11-04-goal-bar-on-phone.md`。
        if (_isStateOnlyEvent(event.type)) {
          goalChanged = true;
          continue;
        }
        // **`turn/start` 落一条不可见的记账条目**（`OtherItem`）。
        //
        // 它是"这一轮开始了"的边界，而界面上的那一行是 `turn/end` 时的
        // 过程摘要（DSH 的 turn-process 也正是挂在轮次末尾，
        // `TurnProcessNodeView.tsx:18` 要求 `turn.status === 'closed'`）。
        //
        // **但必须落表**：`turn/start` 与 `turn/end` 常常不在同一个 delta
        // 批次里（翻页/快照加载时前者在更早的批次），只靠本批就拿不到这一轮的
        // seq 区间，计数会**永远是 0**。落成 OtherItem 后，`_turnStatsOf`
        // 能从 store 里翻到它。
        //
        // **用时不再从这里来**（2026-10-22）：它由电脑侧折进 `trajectory`
        // 投影、随 `session.projections` 下发（`model/trajectory.dart`）——
        // 手机一个时间减法都不做。
        if (event.type == 'turn/start') {
          final turn = event.data is Map ? (event.data as Map)['turn'] : null;
          if (turn is int) {
            // **轮号要落在条目上**：轮组靠它知道"从这里开始是新的一轮"
            // （`docs/subsystems/turn-groups.md`）。
            _rows.noteTurnStart(sid, time: event.time, turn: turn);
            items.add(
              OtherItem(
                itemId: event.itemId,
                seq: event.seq,
                updatedAt: event.time,
                turn: turn,
                eventType: 'turn/start',
              ),
            );
          }
          continue;
        }
        // **逐条投影，一条不再炸掉整批**：`itemIdOf` 对"已知类型缺身份字段"
        // 是抛 StateError 的（契约 §5.2 的硬规则），而这里若让它逃逸，
        // 整个 delta 的条目全部丢失 —— 症状是"会话打开了但一条消息都不渲染"，
        // 且没有任何报错（流监听里的未处理异步错误）。失败的那条记进
        // [_projectionFailures]，剩下的照常渲染。
        try {
          // **`turn/end` 专用入参**：该轮已收录条目的计数。投影层是纯函数，
          // 不认识"哪些条目属于这一轮"，所以由这一层按 seq 区间数好给进来。
          //
          // **落表兜底**：`turn/start` 与 `turn/end` 常常不在同一个 delta
          // 批次里（翻页 / 快照加载时前者在更早的批次）。只靠 store 里那条
          // `OtherItem`（`turn/start` 落表用的）就能拿到区间。
          final projection = projectEvent(
            itemId: event.itemId,
            type: event.type,
            seq: event.seq,
            data: event.data,
            fields: _eventFields,
            time: event.time,
            steering:
                event.type == 'user/message' &&
                tracker.claimIfSteering(event.data),
            // **唤醒新一轮的非人消息**：DSH 按 `inbox-next-turn` 的 claim 认它
            // （`conversation-nodes/message.ts:96-111`），判成 `turn-trigger` 节点，
            // 标题按 `source.kind` 换词（「子任务状态更新」/「收到任务消息」…，
            // `chat/turn-trigger.ts:29-70` + `locale.ts:53-62`）。
            // 不认这条，界面上就只剩「上下文注入」——用户看不到"是谁触发了这一轮"。
            waking:
                event.type == 'user/message' &&
                tracker.claimIfWaking(event.data),
            // **upsert 的前一个值**：`tool/result` 要靠它把工具名与参数
            // 从 `tool/call` 继承过来（DSH `rootResult(match, previous)`，
            // 真日志里结果消息不带名字）。投影层自己是纯函数，所以
            // "前一个条目是什么"由这一层给。
            previous: inBatch[event.itemId] ?? store.byId(event.itemId),
            turnStats: event.type == 'turn/end'
                ? _turnStatsOf(
                    store,
                    inBatch,
                    _turnStartSeqOf(store, event.data, event.seq),
                    event.seq,
                  )
                : null,
            // **这一条属于第几轮**：事件自带就用它，否则用最近一次
            // `turn/start`（`user/message` / `command/*` / `llm/retry` /
            // `compaction/*` 都不带 `turn`，而真机日志的次序是
            // `turn/start` → `step/start` → `user/message`）。
            turn: _turnOfEvent(event, sid),
          );
          // **`skip` 不是失败**：`turn/end` 的 completed / 用户主动 aborted
          // 这类"没有异常就不占条目"的事件走这支（DSH 同处也是无行）。
          // 早期这里写 `.item!`，于是 skip 会抛 `null check` 错误 ——
          // 而它是 `Error` 不是 `StateError`，下面的 catch 接不住，
          // 直接炸掉整个流监听（症状：会话打开后一条新消息都不进来）。
          if (projection.items.isEmpty) continue;
          // **一个事件可能产出多条**（`turn/end` 同时给过程摘要与异常结局，
          // DSH 同处也是两个独立节点）。`inBatch` 只记单条目事件的前一个值
          // —— 多条那几条的 id 由投影层自己定（`p:$turn` / `e:$turn`），
          // 不参与 upsert 配对。
          for (final projected in projection.items) {
            inBatch[projected.itemId] = projected;
            items.add(projected);
          }
        } on StateError catch (error) {
          _projectionFailures[sid] = '${event.type}(seq=${event.seq})：$error';
        }
        // **交互信号与条目投影同源**：两者读同一个事件，于是"对话流里有一条审批"
        // 与"输入栏上有一张审批卡"不可能对不上。
        final signal = interactionSignalOf(
          type: event.type,
          seq: event.seq,
          data: event.data,
          fields: _eventFields,
        );
        if (signal is InteractionOpened) {
          // 信号要带上 `sid`（投影层不认识会话别名，那是这一层的事）。
          _interactions.add(InteractionOpened(_withSid(signal.item, sid)));
        } else if (signal is InteractionSettled) {
          _interactions.add(signal);
        }
      }
      // **`outcome == snapshot` 是"整份换掉"**（契约 §5.4 规则 4：快照收口时整体替换）。
      // 只有一种情况会走到这里：本地库那段历史与电脑侧对不上（会话日志被改写 /
      // 截断），连接层补不回来 ⇒ 以电脑侧为准，把本地那份换掉（不拼、不合并）。
      if (delta.outcome == RecoveryOutcome.snapshot) {
        store.replaceAll(items);
      } else {
        store.upsertAll(items);
      }
      // **持久形态到了就把流式槽位清掉**（2026-10-31 真机：回复渲染两次）。
      //
      // 原来只赋值不清空，于是持久 `assistant/message` 落库后 UI 会**同时**画
      // "列表里那条"和"流式尾那条虚拟条目"；Web 只画一次，因为它那份 live 状态
      // 随持久帧一起被替换。`turn/end` 也清：这一轮结束了不该还挂着半截流式文本。
      // 清空也只看当前会话：切走的会话收尾时不该把**当前**那句话的半截抹掉
      // （抹了也没人补 —— 那一批已经在别处了；下次 `live` 帧才会回来）。
      if ((assistantPersisted || turnEnded) && _liveTailBelongs(sid)) {
        _setLiveTail(null);
      }
      if (inboxChanged) {
        // 队列变了：重读一次投影拿新队列（`inbox` 段）。不等它 ——
        // 收帧路径上的回调不该被一个网络往返挡住。
        _refreshProjectionsOnce(sid);
      }
      // **一步的助手消息落库 = 统计变了**：`assistant/message` 是 `sessionStats`
      // （llmMs / TTFT / decode）、`tokenUsage`（四桶）与 `contextPressure`
      // （窗口 / 压入量）三份投影**共同**的 fold 事件
      // （`session-stats/src/projection.ts:139-159`、
      // `token-meter/src/usage-projection.ts:116-142,172-201`）。
      //
      // 原来只在 `turn/end` 重读：一个跑二十分钟的轮次里这三项**一直是空的**，
      // 统计行看起来像坏了（真机上就是"长时间无统计"）。宿主那边的投影是每步
      // 都变的（`apply` 里 `assistant/message` 就返回新状态），手机这条通道只有
      // 冷读，所以要在这里补一次读 —— 这是**补通道**，不是替宿主做决定。
      //
      // 合并闸仍是 `_refreshProjectionsOnce`（同一会话在飞不并发、攒一次），
      // 所以一步一次不会打出一串往返；只读当前会话（`_projections` 只装它那一包）。
      if (assistantPersisted && sid == _currentSid) {
        _refreshProjectionsOnce(sid);
      }
      // **回合结束 = 时间轴变了**：`trajectory` 投影的 `endTime` / `durationMs`
      // 正是 `turn/end` 折出来的（连接器 `src/dsh/trajectory.ts`）。不重读的话
      // 这一轮的段会永远停在"还在跑"，用量也就永远没有 —— 真机上是
      // "对话流里那一行说用时未知，轨迹页那一轮没有长度"。
      //
      // 只读当前会话：`_projections` 只装当前会话那一包（`_applyProjectionValues`），
      // 给后台会话补读没有落点；同一次收帧里若已有一次在飞，就并进那次
      // （`turn/end` 可能跟着一串事件到达，一次就够）。
      if (turnEnded && sid == _currentSid) {
        _refreshProjectionsOnce(sid);
      }
      // **目标变了 = 目标条那一格变了**（与上面同一个合并闸：同批两条信号只发一次）。
      //
      // 判据只在"当前会话"：`_projections` 只装当前会话那一包
      // （`_applyProjectionValues`），给后台会话补读没有落点。
      // 这一条同时覆盖"桌面改了目标、手机跟上"—— `goal/change` 是两边共用的
      // 唯一来源（Web 也是读这个投影，`ui-goal/src/client/index.ts:91`）。
      if (goalChanged && sid == _currentSid) {
        _refreshProjectionsOnce(sid);
      }
      // **回合结束 = 子会话那一包行可能变了**（新建 / 跑完 / token 涨）。
      // 顶栏那枚「N 个子智能体，正在运行」读的就是这些行的 `running`，
      // 而它只在 连上 / 建会话 / 打开子智能体面板 时拉过 —— 真机上于是
      // **计数（来自目录）会变、running 永远不亮**（2026-10-21 验收抓到）。
      // 只在当前会话**真有子智能体**时补一次：普通会话多一次 list 没有信息量。
      if (turnEnded && _subagentCatalogs.of(sid).entries.isNotEmpty) {
        unawaited(refreshSessionMetrics());
      }
    }

    // **流式内容** → 单独的槽位（尾条目自己订阅，见 [liveTail]）。
    // 它**不进 store**：没有稳定 itemId，且会被随后的持久 `assistant/message`
    // 整体替换（`app-channel-client.md` §2.2：以持久为准）。
    if (delta.liveMessage != null && _liveTailBelongs(sid)) {
      _setLiveTail(delta.liveMessage);
    }

    // 会话列表里的更新时间与计数跟着动。
    _touchSummary(sid, store);
    // 待处理集合（审批 / 提问）就长在条目里，所以收帧之后对齐一次通知 ——
    // "有人等你"这件事的新增与消失都在这里发生。
    _syncNotices();
  }

  /// `turn/end` 载荷里的轮次号（取不到是 null）。
  static int? _turnOf(Object? data) =>
      data is Map && data['turn'] is int ? data['turn'] as int : null;

  /// 该轮 `turn/start` 的 seq（`turn/end` 前最近的一条）。
  ///
  /// 为什么从落表翻：`turn/start` 与 `turn/end` 常常不在同一个 delta 批次里
  /// （翻页 / 快照加载时前者在更早的批次）。落表的那条是
  /// `OtherItem(eventType: 'turn/start')`，所以这里靠 **seq 小于 `turn/end`
  /// 的最后一条**认它 —— 同轮只可能有一条 `turn/start`（DSH 的格式不变量：
  /// turn 号递增），所以"最后一条"就是它。
  ///
  /// **只取 seq，不取 time**：用时由电脑侧算（`trajectory` 投影），这一层
  /// 拿时间只可能是为了做减法 —— 那正是禁止的（2026-10-22）。
  static int? _turnStartSeqOf(SessionStore store, Object? endData, int endSeq) {
    if (_turnOf(endData) == null) return null;
    int? found;
    for (final item in store.items) {
      if (item is! OtherItem || item.eventType != 'turn/start') continue;
      if (item.seq >= endSeq) continue;
      if (found == null || item.seq > found) found = item.seq;
    }
    return found;
  }

  /// 数一轮的过程统计（DSH 的 `TurnProcessSpec` 那三个计数）。
  ///
  /// ## 为什么在这里数，而不是投影层
  ///
  /// 投影层是**纯函数**（只认识一条事件），而"哪些条目属于这一轮"要读条目表。
  /// DSH 同处由 turn 状态机推（`contract/turn-process.ts`），手机没有那个
  /// 状态机，但有条目表 —— 数它等价。
  ///
  /// ## `turn/start` 从哪儿来
  ///
  /// **本批优先、落表兜底**（`turnStarts` → store 里的 `OtherItem`）。
  /// 只靠本批是不够的：`turn/start` 与 `turn/end` 常常不在同一个 delta
  /// 批次里（翻页 / 快照加载时前者在更早的批次），那时本批那张表是空的，
  /// 而过程摘要的用时与计数会**永远是 0**（2026-10-19 真机复现：
  /// 每条收口都只说"不到 1 秒"）。
  ///
  /// ## 数的是什么
  ///
  /// - **消息** = 带回复的助手消息（`MessageRole.assistant`）；
  /// - **工具** = `ToolCallItem`（不含子智能体委派）；
  /// - **子智能体** = 工具名是 `subagent` 或 `subagent_` 前缀的调用
  ///   （DSH `isSubagentDelegationTool`，`contract/turn-process.ts:44-46`）。
  ///
  /// ## 区间
  ///
  /// `[turn/start.seq, turn/end.seq]`。**`turn/start` 找不到时返回全 0**
  /// （连它都没有，说明这一轮的开始不在已加载的窗口里）——
  /// 区间不明就不数，与"拿不到就不显示"同一条纪律（0 项在
  /// `TurnProcessItem.stats` 里不列，不会摆出"0 条消息 · 0 次工具"）。
  static TurnStats _turnStatsOf(
    SessionStore store,
    Map<String, ChatItem> inBatch,
    int? startSeq,
    int endSeq,
  ) {
    if (startSeq == null) return const TurnStats();
    var messages = 0;
    var tools = 0;
    var subagents = 0;
    // **该轮各条助手消息的用量相加** —— 一个 turn 有多步，每步一条
    // `assistant/message`（真日志：8641 个 step/start 对 8634 条
    // assistant/message）。DSH 的 `aggregateAttempts` 也是把该轮各次尝试的
    // `totalTokens` 相加（`turn-usage.ts:130`），不是取最后一条。
    TurnTokenUsage? usage;
    // 该轮助手回复的正文（多步按 seq 顺序拼）—— 「复制」那一枚要复制它。
    final assistantTexts = <({int seq, String text})>[];
    // **本批优先、落表兜底**：同一条目可能两处都有（`tool/call` 在本批、
    // 更早的 `tool/result` 在表里），按 itemId 去重后各计一次。
    final seen = <String>{};
    for (final item in [...inBatch.values, ...store.items]) {
      if (!seen.add(item.itemId)) continue;
      if (item.seq < startSeq || item.seq > endSeq) continue;
      // **"几条消息"只数带正文的**：DSH 的 `messageCount` 走
      // `hasAssistantReplyContent`（`assistant-content.ts:9-15`，reasoning 与
      // tool-call 都不算回复内容）。一个 turn 里"只有思考 + 调工具"的那一步
      // 现在投影成 [ReasoningItem]，它计入 token 合计、不计入条数。
      if (item is ReasoningItem) {
        final sample = item.usage;
        if (sample != null) usage = usage == null ? sample : usage + sample;
      } else if (item is MessageItem && item.role == MessageRole.assistant) {
        final sample = item.usage;
        if (sample != null) usage = usage == null ? sample : usage + sample;
        if (item.text.trim().isNotEmpty) {
          messages += 1;
          assistantTexts.add((seq: item.seq, text: item.text));
        }
      } else if (item is ToolCallItem) {
        if (_isSubagentDelegation(item.name)) {
          subagents += 1;
        } else {
          tools += 1;
        }
      }
    }
    assistantTexts.sort((a, b) => a.seq.compareTo(b.seq));
    return TurnStats(
      messages: messages,
      tools: tools,
      subagents: subagents,
      usage: usage,
      text: assistantTexts.map((e) => e.text).join('\n\n'),
    );
  }

  /// 这次工具调用是不是**子智能体委派**（DSH 的 `isSubagentDelegationTool`）。
  ///
  /// 判据逐字照 DSH（`contract/turn-process.ts:44-46`）：名字是 `subagent`
  /// 或以 `subagent_` 开头。控制类工具（`send_message` / `list_agents`）
  /// **不算** —— DSH 的原注释把这两类分开列。
  static bool _isSubagentDelegation(String name) =>
      name == 'subagent' || name.startsWith('subagent_');

  /// 当前会话的流式文本（`null` = 没有正在生成的流）。
  ///
  /// ## 为什么它是 `ValueListenable` 而不是 `notifyListeners()` 的一部分
  ///
  /// 流式期间一秒几十批，而**只有尾部那一条**读它。走 [ChangeNotifier] 就是整页
  /// 重建几十次（列表、抽屉、统计条读的东西一个字节都没变）—— P3 的判据是
  /// "流式期间会话列表 widget 的重建次数 = 0"，所以它独立成一条订阅：
  /// 尾条目用 `ValueListenableBuilder` 听它（`ui/chat_page.dart`）。
  ///
  /// **一条通知带着思考与正文两段**（[LiveMessage]）：分成两条订阅会让尾条目
  /// 一帧里重建两次，还可能画出一帧"只有正文、没有思考"的中间态。
  ValueListenable<LiveMessage?> get liveTail => _liveTail;

  final ValueNotifier<LiveMessage?> _liveTail = ValueNotifier<LiveMessage?>(
    null,
  );

  /// 这一批流式内容是不是该上屏：**只有当前会话的才算**。
  ///
  /// 切走的会话，它的订阅仍然活着（`openSession` 不退订，退订是 [closeSession]
  /// 的事），所以旧会话的 `live` 帧还会继续到 —— 那是最直接的“新会话页写着
  /// 旧会话正文”的来路。
  ///
  /// Note: 为什么所有权钉在会话上（而不是退订 / per-sid 表）—— 见
  /// `.agents/notes/implemented/2026-11-10-live-tail-belongs-to-session.md`。
  bool _liveTailBelongs(String sid) => sid == _currentSid;

  /// 写流式内容；**返回"尾条目的存在性变了没有"**（变了才需要整页通知一次）。
  ///
  /// 存在性 = `null` 与非 `null` 的区别：它决定列表多不多一格
  /// （`ui/chat_page.dart` 的 `items.length + (hasLive ? 1 : 0)`）。
  /// 内容的变化不改变格数，所以不通知。
  bool _setLiveTail(LiveMessage? value) {
    final wasEmpty = _liveTail.value == null;
    if (_liveTail.value == value) return false;
    _liveTail.value = value;
    return wasEmpty != (value == null);
  }

  SessionStore _storeOf(String sid) =>
      _stores.putIfAbsent(sid, () => SessionStore(sid));

  /// 把投影出来的待处理项补上 `sid`（投影层不认识会话别名，那是这一层的事）。
  static InteractionItem _withSid(InteractionItem item, String sid) =>
      InteractionItem(
        itemId: item.itemId,
        sid: sid,
        callId: item.callId,
        kind: item.kind,
        title: item.title,
        detail: item.detail,
        toolName: item.toolName,
        header: item.header,
        options: item.options,
        multiSelect: item.multiSelect,
        questions: item.questions,
        approveLabel: item.approveLabel,
      );

  /// 把一次答复发给电脑（契约 §5.7 的 `interaction.respond`）。
  ///
  /// **答案批次原样转发**，一个字段都不翻译：翻译层就是漂移层（契约 §6.3.1）。
  /// 键是**卡自己的 `itemId`**（`i:<approvalId>` / `t:<callId>`）—— 连接器的在途 claim
  /// 也以它为键；幂等键用同一个值（§5.6：键形状由业务定，`i:` / `t:` 带冒号只进信封），
  /// 所以重复点两次不会变成两次授权。
  ///
  /// 失败**照原样抛**：调用方（接管卡）要据此把那一项标成"已过期"，
  /// 而吞掉它会让用户以为答成功了 —— 答案从未进入会话。
  Future<void> respondInteraction(InteractionAnswer answer) async {
    // 形状（`{sid, itemId, answers}` + 幂等键 = itemId）在 `wire/rpc/interaction.dart`；
    // 这一层只负责把答复批次**原样**递过去（一个字段都不翻译）。
    await _writes.respondInteraction(
      sid: answer.sid,
      itemId: answer.itemId,
      answers: <Map<String, Object?>>[
        for (final item in answer.answers)
          <String, Object?>{
            'id': item.id,
            'selected': item.selected,
            if (item.custom != null) 'custom': item.custom,
          },
      ],
    );
  }

  // Note: 标题只有一个真值源（电脑侧），这里只换计数不重建整行 ——
  // 见 .agents/notes/implemented/2026-10-17-session-title-single-source-of-truth.md
  void _touchSummary(String sid, SessionStore store) {
    final index = _sessions.indexWhere((s) => s.sid == sid);
    // **只换计数，不重建整行**：标题 / 模型 / running / blank / subagent / cwd
    // 全部是电脑侧给的身份字段，掉一个就是"点进会话名字变了、模型变未选择"。
    // 会话不在列表里（刚建还没刷新）时给一行空壳——它随后会被
    // `session/title` 事件或下一次 `session.list` 补上真标题。
    final base = index >= 0
        ? _sessions[index]
        : SessionSummary(sid: sid, title: '', updatedAt: 0);
    final updated = base.withCounters(
      updatedAt: store.updatedAt,
      itemCount: store.length,
      pendingCount: store.pendingCount,
    );
    if (index < 0) {
      _sessions = [..._sessions, updated];
    } else {
      final next = [..._sessions];
      next[index] = updated;
      _sessions = next;
    }
    if (!_disposed) notifyListeners();
  }

  /// 把电脑侧给的标题落进列表行。**同一个值不重复通知**。
  ///
  /// 两个来源都通向这里：`session.projections` 的 `title` 投影（打开会话时读）
  /// 与会话事件流里的 `session/title`（DSH 生成/改名时落一条，看着会话也能更新）。
  /// 空串不落——它会把已有标题擦成「未命名」，而投影的 `null` 只表示"还没有标题"。
  void _applySessionTitle(String sid, String title) {
    final index = _sessions.indexWhere((s) => s.sid == sid);
    if (index < 0) return;
    final current = _sessions[index];
    if (current.title == title) return;
    final next = [..._sessions];
    next[index] = current.withTitle(title);
    _sessions = next;
    if (!_disposed) notifyListeners();
  }

  /// 这一轮开始了 ⇒ 这一行不再是「新建会话」占位行（`blank = false`）。
  ///
  /// ## 这不是第二份判据，是宿主的同一条规则
  ///
  /// `blank` 就是 `sessionListMetadata` 这个投影算出来的，它的规则写在
  /// `blank = state.blank && event.type !== 'turn/start'`
  /// （`packages/api/session-controller/src/list.ts:51`）。手机手里那一行是它的**缓存**；
  /// 既然我们已经在收 `turn/start`，让缓存跟着真值走只是把同一条规则用在同一份证据上。
  ///
  /// ## 为什么现在必须补
  ///
  /// 自己发消息**不重读清单**（在 `turn/start` 重读是回归：快照会把刚到的 `running`
  /// 压回旧值，见 [_onDelta] 的那条注释），于是本地那行会一直写着 `blank: true`，
  /// 直到下一次 `session.list`（重连 / 回前台 / 切模型）。后果不只是显示：
  /// 「新建会话」的复用判据 [findBlankSession] 会把**当前这个有内容的会话**
  /// 当成 blank 复用，`openSession(当前)` 什么都不换 ——
  /// 2026-11-10 真机就是「点了新建会话，还是旧会话页面」，而电脑侧一个会话都没多。
  ///
  /// Note: 取舍与被否方案（重读清单 / 排除当前会话 / 只给提示）见
  /// `.agents/notes/implemented/2026-11-10-blank-row-stale-after-turn.md`。
  void _applySessionStarted(String sid) {
    final index = _sessions.indexWhere((s) => s.sid == sid);
    if (index < 0) return;
    final current = _sessions[index];
    if (!current.blank) return;
    final next = [..._sessions];
    next[index] = current.copyWith(blank: false);
    _sessions = next;
    if (!_disposed) notifyListeners();
  }

  /// 释放（**幂等**）。
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    // 提示时钟随宿主一起走（它只是文案，但定时器必须收干净）。
    _hintTicker?.cancel();
    _hintTicker = null;
    // 活动补批也一样：页面都走了，不该再向电脑侧要下一批。
    _usageDaysPoll?.cancel();
    _usageDaysPoll = null;
    unawaited(_stateSub?.cancel());
    unawaited(_jobSub?.cancel());
    unawaited(_statusSub?.cancel());
    unawaited(_hostStateSub?.cancel());
    // 待发的快照重取一并作废：宿主都释放了，那些请求没有落点。
    _hostState.dropPending();
    attachmentImages.dispose();
    _liveTail.dispose();
    for (final sub in _deltaSubs.values) {
      unawaited(sub.cancel());
    }
    _deltaSubs.clear();
    unawaited(_interactions.close());
    // 传输层是**这台电脑**的资源：`close` 才收 transport。不关的话电脑侧会一直
    // 挂着一条没人用的连接（池化之后"移除这台"必须真的断开它）。
    unawaited(client.close());
    // 通知：**只撤自己贴过的那批**。池化之后别的电脑还有自己的通知，而
    // `cancelAll` 会把它们一起撤掉 —— 通知 id 带电脑前缀，所以按 id 撤得准。
    unawaited(_approvalSub?.cancel());
    for (final id in _notices.clear()) {
      unawaited(_notify?.cancel(id));
    }
    // 前台服务同理：只报"我这台不要再要了"，起停由 app 级汇总决定
    // （还有别的电脑在要就留着，见 `data/app_services.dart`）。
    final services = _services;
    if (services != null) {
      unawaited(services.syncKeepAlive(_hostKey, want: false));
    }
    for (final store in _stores.values) {
      unawaited(store.dispose());
    }
    _stores.clear();
    super.dispose();
  }
}

/// 收件箱追踪器：从 `agent/inbox/spliced` 事件流里认出**插话**与**唤醒新一轮**。
///
/// **逐条移植 DSH 的两个 inbox 节点**（`ui-chat` 的
/// `conversation-nodes/inbox.ts`，构建产物 `@deepseek-ai/dsh-client-ui-chat/lib/client.js:9745-9819`）：
///
/// - 每个 inbox（`next-turn` / `next-step`）各存四样东西：
///   **队列内容**（`splice` 依次应用后的 id 列表）、**这次 claim 走了哪几条**
///   （`currentClaimed`）、**claim 发生在哪个 seq**（`claimSeq`）、
///   **被 claim 的这一批里有没有人发的消息**（`claimedHuman`）；
/// - `currentClaimed` 在每次 claim（`removedCount > 0` 且 `outcome !== 'canceled'`）
///   时**整体替换**，插入的 id 会从上一批里摘掉（`withoutInserted`，`:9751-9761`）；
/// - 非人消息的 `waking` 判据（`conversation-nodes/message.js`，`:9857-9866`）：
///   ① id 在 `next-turn.currentClaimed` 里；**或**
///   ② `idleSteer` —— 这一条落在**本轮第 1 步**，`next-step` 的 claim 晚于本轮
///   `turn/start`、`next-turn` 的 claim 早于它，且那批 claim 里**没有人**发的消息，
///   而这条 id 就在 `next-step.currentClaimed` 里；
/// - 人发的消息是**插话**（`:9868`）⇔ id 在 `next-step.currentClaimed` 里。
///
/// 为什么 ② 必须照抄而不是"非人消息一律算唤醒"：真实的子智能体收尾走的就是
/// `next-step` —— 它把消息排进运行中的轮次；**只有"空闲时被 claim 走、随即开了一轮"**
/// 那一种才是唤醒（2026-10-28 真机：只认 `next-turn` 时，桌面上是「收到任务消息」的
/// 那一行，手机上显示成「上下文注入 · agent-message」）。取舍见
/// `.agents/notes/implemented/2026-10-28-turn-trigger-idle-steer.md`。
///
/// 为什么不猜"running 期间的用户消息就是插话"：排队发送的消息也是运行期间
/// 到达的，而它**不是**插话（它排下一个轮次）。判据只有这一个，猜就会把
/// 排队消息标成插话。
class _InboxTracker {
  final Map<String, _InboxState> _states = {
    'next-turn': const _InboxState(),
    'next-step': const _InboxState(),
  };

  /// 最近一次 `turn/start` 的 seq（DSH 的 `location.turn.start.seq`）。
  int? _turnStartSeq;

  /// 当前第几步（`step/start` 设、`step/end` 清；DSH 的 `location.step.step`）。
  int? _step;

  _InboxState _stateOf(String target) => _states[target] ?? const _InboxState();

  void noteTurnStart(int seq) {
    _turnStartSeq = seq;
    _step = null;
  }

  void noteStepStart(Object? data) {
    final step = data is Map ? data['step'] : null;
    _step = step is int ? step : null;
  }

  void noteStepEnd() {
    _step = null;
  }

  /// 用投影里的当前收件箱播种（恢复/打开会话时调一次）。
  ///
  /// **只播队列**：`currentClaimed` / `claimSeq` 是"这次 claim"的事实，投影里没有
  /// （它只给队列），所以按 DSH 的初值留空 —— 于是"打开会话前就已 claim 掉"的
  /// 那一条只能按上下文注入显示。这是记录在案的边界，不是兜底。
  void seed(Map<String, Object?> inbox) {
    for (final target in const ['next-turn', 'next-step']) {
      final rows = inbox[target];
      if (rows is! List) continue;
      final pending = <_InboxEntry>[
        for (final row in rows)
          if (row is Map && row['id'] is String) _InboxEntry.of(row),
      ];
      final previous = _stateOf(target);
      _states[target] = _InboxState(
        pending: pending,
        claimed: previous.claimed,
        claimSeq: previous.claimSeq,
        claimedHuman: previous.claimedHuman,
      );
    }
  }

  /// 应用一条 splice 事件（`agent/inbox/spliced`）。
  void applySplice(Map<String, Object?> data, int seq) {
    final target = data['target'];
    if (target is! String) return;
    if (!_states.containsKey(target)) return;
    final previous = _stateOf(target);
    final start = data['start'] is int ? data['start'] as int : 0;
    final removedCount = data['removedCount'] is int
        ? data['removedCount'] as int
        : 0;
    final inserted = <_InboxEntry>[
      for (final item
          in data['inserted'] is List ? data['inserted'] as List : const [])
        if (item is Map && item['id'] is String) _InboxEntry.of(item),
    ];
    // 与 DSH 同一条算术：从 `start` 处删 `removedCount` 个、插入 `inserted`。
    final pending = List<_InboxEntry>.from(previous.pending);
    final safeStart = start.clamp(0, pending.length);
    final safeEnd = (safeStart + removedCount).clamp(safeStart, pending.length);
    final removed = pending.sublist(safeStart, safeEnd);
    pending.replaceRange(safeStart, safeEnd, inserted);
    // 取消的 splice 不算 claim（消息又回到队列里）—— 与 DSH 的 `outcome !== "canceled"` 同一条。
    if (removedCount > 0 && data['outcome'] != 'canceled') {
      _states[target] = _InboxState(
        pending: pending,
        claimed: {for (final row in removed) row.id},
        claimSeq: seq,
        claimedHuman: removed.any((row) => row.human),
      );
      return;
    }
    // 插入把 id 从**上一次**的 claim 集合里摘掉（`withoutInserted`）。
    final claimed = <String>{...previous.claimed};
    for (final row in inserted) {
      claimed.remove(row.id);
    }
    _states[target] = _InboxState(
      pending: pending,
      claimed: claimed,
      claimSeq: previous.claimSeq,
      claimedHuman: previous.claimedHuman,
    );
  }

  /// 一条**非人**的 `user/message` 是不是唤醒了新一轮。
  ///
  /// 判据逐条照 DSH（`lib/client.js:9857-9866`）：见类注释的 ① / ②。
  bool claimIfWaking(Object? data) {
    if (data is! Map) return false;
    final id = data['id'];
    if (id is! String || id.isEmpty) return false;
    final source = data['source'];
    // `source.kind === 'user'` 的那一支走插话，不走这里（DSH 同一条分叉）。
    if (source is Map && source['kind'] == 'user') return false;
    final nextTurn = _stateOf('next-turn');
    if (nextTurn.claimed.contains(id)) return true;
    // `idleSteer`：空闲时被 `next-step` claim 走、随即开了这一轮。
    final nextStep = _stateOf('next-step');
    final turnStart = _turnStartSeq;
    final step = _step;
    return step == 1 &&
        turnStart != null &&
        nextStep.claimSeq > turnStart &&
        nextTurn.claimSeq < turnStart &&
        !nextStep.claimedHuman &&
        nextStep.claimed.contains(id);
  }

  /// 一条 `user/message` 是不是插话。
  ///
  /// **不消费**（DSH 是状态查询，不是取走）：一次 claim 可以同时 claim 走多条，
  /// 消费掉第一条会让第二条变成普通用户消息。
  bool claimIfSteering(Object? data) {
    if (data is! Map) return false;
    final id = data['id'];
    if (id is! String || id.isEmpty) return false;
    final source = data['source'];
    if (source is! Map || source['kind'] != 'user') return false;
    return _stateOf('next-step').claimed.contains(id);
  }
}

/// 收件箱里的一条：id + **是不是人发的**（`source.kind === 'user'`）。
class _InboxEntry {
  const _InboxEntry(this.id, {required this.human});

  factory _InboxEntry.of(Map<Object?, Object?> row) {
    final source = row['source'];
    return _InboxEntry(
      row['id']! as String,
      human: source is Map && source['kind'] == 'user',
    );
  }

  final String id;
  final bool human;
}

/// 一个 inbox 的快照（DSH `applySplice` 的返回形状）。
class _InboxState {
  const _InboxState({
    this.pending = const <_InboxEntry>[],
    this.claimed = const <String>{},
    this.claimSeq = -1,
    this.claimedHuman = false,
  });

  final List<_InboxEntry> pending;
  final Set<String> claimed;
  final int claimSeq;
  final bool claimedHuman;
}
