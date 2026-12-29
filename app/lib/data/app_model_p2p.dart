part of 'app_model.dart';

/// P2P 的策略、尝试门闩和换腿反馈。
///
/// 这一段仍属于 [AppModel] 的唯一状态 owner；单独放在同库 part 只是把连接模型
/// 与会话/用量 façade 分开，避免继续把所有职责堆在一个超预算文件里。
/// 换腿期间 `reconnect()` 必然先发一次 `closed`，相关门闩语义见
/// `docs/adr/0421-pairing-ledger-and-p2p-feedback.md`。
mixin AppModelP2pState on ChangeNotifier {
  // 这些成员由 AppModel 提供；显式列出依赖，避免把 mixin 约束成 on AppModel
  //（Dart 会把“类 with 受自身约束的 mixin”判成循环超类型）。
  DevicePrefs get _devicePrefs;
  bool get _disposed;
  ConnectionStateView get _connection;
  Endpoint? get activeEndpoint;
  RoutePolicy get routePolicy;
  Future<String?> Function()? get onP2pUpgrade;

  /// 改手机拨号策略。当前会话不被打断；切到「自动」且当前正走中转时，立刻补做
  /// 本网络周期的 P2P 判定，不必为了启动打洞而先手动断开再重连。
  Future<void> setRoutePolicy(RoutePolicy policy) async {
    await _devicePrefs.setRoutePolicy(policy);
    if (policy == RoutePolicy.auto) _maybeUpgradeToP2p();
  }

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
    if (value) _p2pAdoptReconnect = false;
    if (_onP2p == value) return;
    _onP2p = value;
    if (value) {
      _p2pFailureReason = null;
      _p2pAttempting = false;
      _p2pSwitching = true;
    }
    if (!_disposed) notifyListeners();
  }

  /// P2P 协商 / 打洞正在进行中（此时业务仍走原中转连接）。
  bool get p2pAttempting => _p2pAttempting;
  bool _p2pAttempting = false;

  /// P2P 已打通，正在按既有连接语义换腿 / 重新握手。
  bool get p2pSwitching => _p2pSwitching;
  bool _p2pSwitching = false;

  /// 最近一次打洞失败原因码；只保留给当前屏解释，不作为连接终态。
  String? get p2pFailureReason => _p2pFailureReason;
  String? _p2pFailureReason;

  /// 当前条件允许手动重试 P2P。失败不关闭中转，用户可以留在当前连接上再试。
  bool get canRetryP2p =>
      _connection == ConnectionStateView.serving &&
      activeEndpoint?.kind == EndpointKind.relay &&
      _p2pAvailable &&
      routePolicy == RoutePolicy.auto &&
      !_onP2p &&
      !_p2pAttempting &&
      !_p2pSwitching;

  /// 用户显式重试：只重置这次 P2P 门闩，不断开当前中转业务连接。
  void retryP2p() {
    if (!canRetryP2p) return;
    _p2pAttempted = false;
    _p2pFailureReason = null;
    _maybeUpgradeToP2p();
  }

  /// 协调器已经把成功打洞的传输交给 [EndpointTransport]，下一步会调用
  /// `SyncClient.reconnect()`。先记录这个阶段，避免 reconnect 必然发出的 `closed`
  /// 被当成新网络周期；不能在这里把 [_onP2p] 预报成 true，真实链路仍由传输层确认。
  void markP2pSwitching() {
    if (_disposed) return;
    _p2pAdoptReconnect = true;
    _p2pAttempting = false;
    _p2pSwitching = true;
    _p2pFailureReason = null;
    notifyListeners();
  }

  bool _p2pAttempted = false;

  /// 当前协商期间若连接经历了 closed，新 serving 是一个新拨号周期；等旧协商结束后补试。
  bool _p2pNetworkChangedDuringAttempt = false;

  /// `closed` 是 adopt→reconnect 的必然中间态；它不是新网络周期。
  /// 保持到 adopted 连接进入 serving 或回到 backoff，避免异步状态事件晚到时误清门闩。
  bool _p2pAdoptReconnect = false;

  /// 跨网时试一次"能不能直连"（阶段 4）。
  ///
  /// **判据在 `data/p2p_trigger.dart`**（纯函数、可逐条单测）：这一层只负责
  /// "记着试过了"与"叫装配层去试"，不重新表达那五条条件。
  void _maybeUpgradeToP2p() {
    final upgrade = onP2pUpgrade;
    if (upgrade == null) return;
    final should = shouldTryP2pUpgrade(
      serving: _connection == ConnectionStateView.serving,
      onRelay: activeEndpoint?.kind == EndpointKind.relay,
      onP2p: _onP2p,
      hostSupportsP2p: _p2pAvailable,
      policy: routePolicy,
      attemptedThisCycle: _p2pAttempted || _p2pAttempting || _p2pSwitching,
    );
    if (!should) return;
    _p2pAttempted = true;
    _p2pAttempting = true;
    _p2pNetworkChangedDuringAttempt = false;
    _p2pFailureReason = null;
    notifyListeners();
    debugPrint('[p2p] 触发一次升级尝试（当前走中转）');
    unawaited(_runP2pUpgrade(upgrade));
  }

  Future<void> _runP2pUpgrade(Future<String?> Function() upgrade) async {
    try {
      final failure = await upgrade();
      if (_disposed) return;
      _p2pAttempting = false;
      if (failure != null) {
        _p2pSwitching = false;
        _p2pFailureReason = failure;
        // 协商期间连接本身也断了（例如切 Wi‑Fi / 蜂窝网）：这次失败不能把新网络
        // 锁死在 attempted=true；下一次中转 serving 时应能按新网络再试一次。
        if (_connection != ConnectionStateView.serving) _p2pAttempted = false;
      } else if (_onP2p) {
        // 传输层已经接上；若握手还没回到 serving，状态仍显示"切换中"。
        _p2pSwitching = _connection != ConnectionStateView.serving;
        _p2pFailureReason = null;
      } else if (_connection == ConnectionStateView.serving &&
          activeEndpoint?.kind == EndpointKind.direct) {
        // 换腿重连时 LAN 端点赢了：已是更直接的链路，P2P 不需要再试。
        _p2pSwitching = false;
        _p2pFailureReason = null;
      } else {
        // 打洞成功但 adopted 通道没有成为当前链路（例如数据面连接失败）。
        // 保持 attempted=true，等用户显式重试或真正的新网络周期再试。
        _p2pSwitching = false;
        _p2pFailureReason = 'switch_failed';
      }
      final retryForNewCycle =
          _p2pNetworkChangedDuringAttempt &&
          _connection == ConnectionStateView.serving &&
          !_onP2p &&
          routePolicy == RoutePolicy.auto;
      if (_p2pNetworkChangedDuringAttempt) {
        _p2pNetworkChangedDuringAttempt = false;
        _p2pAttempted = false;
      }
      notifyListeners();
      if (retryForNewCycle) _maybeUpgradeToP2p();
    } catch (error) {
      if (_disposed) return;
      _p2pAttempting = false;
      _p2pSwitching = false;
      _p2pFailureReason = 'failed';
      final retryForNewCycle =
          _p2pNetworkChangedDuringAttempt &&
          _connection == ConnectionStateView.serving &&
          routePolicy == RoutePolicy.auto;
      if (_p2pNetworkChangedDuringAttempt) {
        _p2pNetworkChangedDuringAttempt = false;
        _p2pAttempted = false;
      }
      debugPrint('[p2p] 升级回调失败：$error');
      notifyListeners();
      if (retryForNewCycle) _maybeUpgradeToP2p();
    }
  }
}
