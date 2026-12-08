/// 按有序端点表拨号，失败自动换下一个（契约 §14.6 的直连拓扑 + §2 的中转拓扑）。
///
/// ## 它解决什么
///
/// 手机侧原来只有一个端点（`PairedCredentials.relayUrl`），传输层写死
/// `TicketedWebSocketTransport` —— 于是"直连"这种拨号**无法表达**：
/// 直连不要票、不走 `/ws/device?ticket=`。把端点提成一等公民之后，
/// 这里负责"按偏好顺序试，试到第一个通的"。
///
/// ## 为什么回落住在传输层，而不是连接层
///
/// 连接层只认识**一个** `ChannelTransport`：`connect()` 抛错就进退避重连
/// **同一个** transport（`sync_client_impl.dart` 的 `_deps.transport.connect()`）。
/// 把回落写进连接层，它会"重试同一个死地址"—— 那是错的形状。
///
/// ## 四条刻意的选择
///
/// - **拨号是竞速，不是串联**：按表顺序错开启动，**第一个建立 socket 的赢**，
///   其余立刻关。2026-10-17 真机那三个死 IPv6 地址把冷启动拖成 30 秒，
///   就是串行"一条一条等满超时"的直接后果。竞速只覆盖**连接建立**：
///   赢家才把流交给连接层（握手在那里），输家连一帧都不发。
/// - **一轮里每个端点只试一次**。不重试当前这个：刚失败的重试几乎必然再失败，
///   只会把每次建连的耗时乘以 N。
/// - **不降权、不重排**。失败的端点下一轮仍在原位置 —— 否则"出门一次回落中转"
///   之后就再也回不到直连（降权是永久的，而直连是会恢复的）。
///   顺序即偏好：用户把直连放前面，它就一直是第一选择。
/// - **成功的端点只通过回调报出去，不自己改表**。表的所有权在调用方
///   （装配层 / 设置页），这里不写别人的状态。
/// - **每次 `connect()` 现读端点表**（见 [EndpointSource]）。端点表是**会变的**：
///   连接器在连上之后才自报直连地址，而那之后要立刻能拨到它。
///
/// ## 为什么中转端点不并发（同一时刻只让一条 relay 在飞）
///
/// 中转对**同一个 `(connectorId, deviceId)`** 的新数据通道会先关掉上一条
/// （`relay/src/server.ts:184-185` 的 `replaced` 语义，换网重连靠的就是它）。
/// 两条中转端点同时在飞会各自换一张票、各建一条数据通道，于是**后到的那条把先到的顶掉** ——
/// 如果先到的正是赢家，它会被中转无声关掉。所以 relay 端点用一道闸串行；
/// 直连监听面没有这层"同设备单通道"语义，可以随便并发。
///
/// 取舍与被否方案：`.agents/notes/implemented/2026-10-14-endpoint-switching-lan-direct.md`、
/// `.agents/notes/implemented/2026-10-30-dial-racing-and-buffer-trim.md`
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../model/route_policy.dart';
import 'endpoint.dart';
import 'endpoint_policy.dart';
import 'errors.dart';
import 'transport.dart';

/// 本模块的默认策略（`auto`）。写成静态函数是为了能当可选参数的默认值
/// （闭包字面量不是常量）。
RoutePolicy _autoPolicy() => RoutePolicy.auto;

/// 造一个端点的传输。**由 `platform/` 的装配点注入** ——
/// `core/` 不 import `platform/`（`verify-platform-boundary.mjs` 的
/// `core-no-platform-import` 会拦），而"票从哪来"是平台侧的知识。
typedef TransportFactory = ChannelTransport Function(Endpoint endpoint);

/// 取当前端点表。**每次 `connect()` 调一次。**
///
/// 为什么不是构造时传一份列表：端点表会变 —— 连接器只在**连上之后**才自报
/// 直连地址（`endpoint.describe`），而发现的结果要立刻能拨。
/// 构造时定格会让"发现了直连"必须等下一次重启 App 才生效。
/// 顺序即偏好：调用方（装配层 / 设置页）是这个表唯一的所有者。
typedef EndpointSource = List<Endpoint> Function();

/// 按有序端点表拨号的传输。
class EndpointTransport implements ChannelTransport {
  EndpointTransport({
    required this.endpointsOf,
    required this.factory,
    this.policyOf = _autoPolicy,
    this.onActivated,
    this.onAttempt,
    this.dialStagger = const Duration(milliseconds: 250),
    this.totalBudget = const Duration(seconds: 15),
  });

  /// 用户想走哪条路（`model/route_policy.dart`）。**现取**：设置页改完立刻生效。
  ///
  /// 过滤只有一处（`core/endpoint_policy.dart`）：这里不判"要不要试中转"，
  /// 只按它给出的候选拨号。点名的端点**不受它约束** —— 那是本次覆盖。
  final RoutePolicy Function() policyOf;

  /// **一轮拨号的总预算**（方案决策 7：15 s 是硬上限）。
  ///
  /// 为什么需要它：竞速让总耗时不再随端点条数线性增长，但**单条上限本身**就是 3 s（直连）
  /// / 10 s（中转），再加错开与在飞的输家，"全都拨不通"最坏仍可能超过人在看时的耐心。
  /// 15 s 到点必须有**结论**：这一轮失败照实抛出去，界面给「连不上」+ 手动重试，
  /// 之后的自动重试由连接层的静默慢重试接管（60 s ± 20%，`core/connection.dart`）。
  ///
  /// **不在每请求上加超时**：总预算只在这一层（拨号），请求与心跳照旧各有自己的 60 s。
  final Duration totalBudget;

  /// 相邻两条端点的启动间隔（Happy Eyeballs 的 250ms）。
  ///
  /// 全 0 也能工作（同时拨），但会同时占满 N 条 socket；错开让"首选通常最快"
  /// 这一点先兑现，死地址晚 250ms 才开始，不影响总耗时量级。
  final Duration dialStagger;

  /// 当前端点表。
  final EndpointSource endpointsOf;

  final TransportFactory factory;

  /// 某个端点**拨通了**（WS 已建立，握手还没开始）时回调。
  ///
  /// 只报事实，不改表：表的所有权在调用方。用来让界面显示"当前走哪条"。
  /// **可后设**（装配时 `AppModel` 还没建出来，见 `main.dart` 的 `_assemble`）。
  void Function(Endpoint endpoint)? onActivated;

  /// 某个端点**试过了**（拨通或失败）时回调。只报事实，不改表。  ///
  /// 与 [onActivated] 的分工：那个只报"赢了哪个"，这个报"每个试过的结局" ——
  /// 设置页的"通不通"与"为什么走了中转"都要后者（回落时 active 是中转，
  /// 而用户关心的是"直连怎么没了"）。失败也报：**一次拨不通是下一轮
  /// "通不通"的唯一证据**，连接层退避重连时每一轮都会重报。
  /// **可后设**（同 [onActivated]）。
  void Function(Endpoint endpoint, EndpointAttempt attempt)? onAttempt;

  /// **此刻这条是不是 P2P** 变了就回调（只报事实）。
  ///
  /// 与 [onActivated] 分开：那条报的是"赢了哪个端点"，而 P2P 根本没有端点。
  /// 界面靠这一格显示「P2P 直连」—— 少了它，打通之后界面会显示「未连接」。
  void Function(bool onP2p)? onTransportKind;

  ChannelTransport? _active;

  /// 用户点名的那个端点（`null` = 走自动队列）。
  ///
  /// **只影响下一次 `connect()`**：点名是"这一次就用它"，不是"以后都用它" ——
  /// 后者是顺序（`preferEndpoint`）与顶点（`rememberedEndpointId`）的事。
  /// 拨通或失败后由调用方清掉（失败即回到自动，见 `AppModel.useEndpointNow`）。
  Endpoint? get requestedEndpoint => _requested;
  Endpoint? _requested;

  /// 点名"下一次拨号只用这个"（传 `null` 回到自动队列）。
  void requestEndpoint(Endpoint? endpoint) => _requested = endpoint;

  /// 当前拨通的那个端点（`connect()` 之前是 `null`）。
  Endpoint? get activeEndpoint => _activeEndpoint;
  Endpoint? _activeEndpoint;

  /// 当前这条链路是不是 **P2P**（[adopt] 塞进来的那一条）。
  ///
  /// 界面要显示「局域网直连 / P2P 直连 / 中转」三档，而 P2P 那档**没有 `Endpoint`**
  /// （候选与 `connId` 随会话生灭，不进端点表）—— 所以这个事实只能由这里报。
  /// 它只描述"此刻这条 socket 是哪来的"，不预测、不推断。
  bool get onP2p => _onP2p;
  bool _onP2p = false;

  /// 下一轮拨号**直接用这条传输**（P2P 打通之后由协调层塞进来）。
  ///
  /// 为什么走这里而不是"在连接层底下换 socket"：连接层的重连语义本来就是
  /// 「关掉旧的 → `transport.connect()` → 重新握手 → `sync.hello` 带已持久化的水位」。
  /// 把 P2P 通道当成"下一轮拨号的结果"复用同一套语义，就**不用在连接状态机里
  /// 开第二个入口** —— 切流间隙的那几帧由恢复语义补齐（`remote-channel.md` §5.4）。
  ///
  /// 一条只够用一次：`connect()` 取走它就清空（下一条要重新打洞、换 `connId`）。
  void adopt(ChannelTransport transport) => _adopted = transport;
  ChannelTransport? _adopted;

  @override
  Future<Stream<TransportEvent>> connect() async {
    // 上一次的连接先收干净：不的话 `send` 会委托给一条已经断的 socket，
    // 而调用方看到的是"发成功了"（`_inner.send` 回 true 的旧连接）。
    await _disposeActive();

    // **现读**：发现结果（`endpoint.describe`）只在连接器自报之后才有，
    // 而那之后要立刻能拨到它 —— 构造时定格就得重启 App。
    // **点名优先**：用户指定了那一条就只试它，**不顺延** ——
    // 顺延会让"我选了直连"变成"其实又偷偷走了中转"，而用户无从得知。
    // 失败由上层（`AppModel.useEndpointNow`）清掉点名、回到自动并说明原因。
    // 点名**不受策略过滤**：那是本次覆盖，策略是长期意图。
    final requested = _requested;
    final endpoints = requested != null
        ? <Endpoint>[requested]
        : endpointsForPolicy(endpointsOf(), policy: policyOf());
    if (endpoints.isEmpty) {
      throw const TransportException('没有可拨的端点');
    }

    final outcome = Completer<Object>();
    final failures = <_DialFailure>[];
    final relayGate = _RelayGate();
    var pending = endpoints.length;
    var sealed = false;

    void settle(Object value) {
      if (sealed) return;
      sealed = true;
      outcome.complete(value);
    }

    void finishOne() {
      pending -= 1;
      if (pending == 0 && !sealed) {
        settle(_AllFailed(failures));
      }
    }

    // **总预算的表**：到点就给结论。已经在飞的连接收不回来（没有取消缝），
    // 但它们连上后会看到 `sealed` 并立刻关（不握手、不留半开）。
    final budget = Timer(totalBudget, () {
      settle(_AllFailed(failures, timedOut: true));
    });

    // **被塞进来的 P2P 通道优先**（协调层打洞成功后走这条）：它已经建好了，
    // 这里只把它接上 —— 旧那条（中转）已在上面 `_disposeActive()` 里关掉。
    // 换腿复用同一套语义："关旧的 → `connect()` → 重新握手 → `sync.hello` 水位续接"。
    final adopted = _adopted;
    if (adopted != null) {
      // 只在走这条时记一行：每轮重连都打"端点表 N 条"是噪音，而"这一轮用了
      // 已打通的那条"恰恰是真机上最该看清的一件事（换腿到底生效没有）。
      debugPrint('[dial] 走已打通的 P2P 那条');
      _adopted = null;
      try {
        final stream = await adopted.connect();
        _active = adopted;
        _activeEndpoint = null;
        _onP2p = true;
        onTransportKind?.call(true);
        // **不报 `onAttempt`**：P2P 不是端点表里的一条，报它会把"通不通"的统计
        // 混进端点列表（设置页那三档状态是按端点算的）。
        budget.cancel();
        return stream;
      } catch (error) {
        // 塞进来的通道自己坏了（打洞后对端消失）：**如实抛**，让连接层照常退避重连
        // —— 下一轮它走端点表，于是自然回落到中转，不在这里编一条"P2P 专用"重试。
        budget.cancel();
        await _closeQuietly(adopted);
        _onP2p = false;
        debugPrint('[p2p] 已打通的通道建连失败：$error');
        throw error is TransportException
            ? error
            : TransportException('P2P 通道建连失败：$error');
      }
    }

    Future<void> dial(Endpoint endpoint, int index) async {
      // **中转端点串行**：同一时刻只让一条 relay 换票 + 建数据通道，
      // 否则后到的那条会被中转按 `replaced` 顶掉（见文件头）。
      final holdsRelay = endpoint.kind == EndpointKind.relay;
      if (holdsRelay) {
        // **闸空闲时同步拿到**（不为第一条 relay 引入一个多余微任务：
        // 那会让"表里排在前面的 relay"反而比后面的直连晚一拍启动）。
        final wait = relayGate.tryAcquire();
        if (wait != null) {
          await wait;
          if (sealed) {
            relayGate.release();
            finishOne();
            return;
          }
        }
      }
      try {
        final ChannelTransport transport;
        try {
          transport = factory(endpoint);
        } on TransportException catch (error) {
          // 造传输就失败（例如 relay 端点没给票源）：记下，等其余端点。
          failures.add(_DialFailure(index, endpoint, error));
          return;
        } catch (error, stack) {
          // 工厂里的 bug：不吞 —— 否则"代码写错了"会装成"网络不通"。
          settle(_Fatal(error, stack));
          return;
        }

        final attemptStart = DateTime.now();
        try {
          final stream = await transport.connect();
          debugPrint(
            '[dial] ${endpoint.kind.name} ${endpoint.url} 通 '
            '(${DateTime.now().difference(attemptStart).inMilliseconds}ms)',
          );
          if (sealed) {
            // 输家：**连上也不进握手**，立刻关，不留半开。
            await _closeQuietly(transport);
            return;
          }
          _active = transport;
          _activeEndpoint = endpoint;
          onActivated?.call(endpoint);
          onAttempt?.call(
            endpoint,
            EndpointAttempt(
              ok: true,
              atMs: DateTime.now().millisecondsSinceEpoch,
            ),
          );
          settle(_DialWin(stream));
          return;
        } catch (error) {
          // 传输自己抛的东西都算"这条端点没拨通"：`TransportException` 原样用，
          // 其它（例如换票链上漏出来的 `dart:io` 错误）包一层并**带上原文**。
          //
          // 少了这一层，非 TransportException 会从 `unawaited(dial(...))` 里飞出去，
          // 变成一条 unhandled 异步错误 —— 而这一轮**永远收不到"失败"**
          // （真机实测：断网时每轮一次，症状是"列表空、日志里一条网络异常"）。
          final failure = error is TransportException
              ? error
              : TransportException('建连失败：$error');
          debugPrint(
            '[dial] ${endpoint.kind.name} ${endpoint.url} 失败 '
            '(${DateTime.now().difference(attemptStart).inMilliseconds}ms): ${failure.message}',
          );
          await _closeQuietly(transport);
          // 终态也照旧报一次拨号结果：它是事实（这一轮确实没通），
          // 而设置页要能显示"为什么这条连不上"。
          onAttempt?.call(
            endpoint,
            EndpointAttempt(
              ok: false,
              reason: failure.message,
              atMs: DateTime.now().millisecondsSinceEpoch,
            ),
          );
          failures.add(_DialFailure(index, endpoint, failure));
          // **终态错误不再换端点**：身份不被认（换票被拒 → `notPaired`）时，
          // 换端点只会把"为什么连不上"弄丢（直连要到握手处才失败，
          // reason 变成 close 4003，而 401 那个"电脑不认本机"的信号会被掩盖）。
          // 已经在飞的连接收不回来（没有取消缝），但**尚未开始的端点不再拨**。
          if (failure.code?.clientAction == ClientAction.rePair) {
            settle(_Fatal(failure, StackTrace.current));
          }
          return;
        }
      } finally {
        if (holdsRelay) relayGate.release();
        finishOne();
      }
    }

    // **并发拨号，按表顺序错开启动**。赢家一出现就停止启动后面的端点；
    // 已经在飞的由它自己看到 `sealed` 后关闭。
    unawaited(() async {
      for (var index = 0; index < endpoints.length; index += 1) {
        if (index > 0 && dialStagger > Duration.zero) {
          await Future<void>.delayed(dialStagger);
        }
        if (sealed) return;
        unawaited(dial(endpoints[index], index));
      }
    }());

    final result = await outcome.future;
    // 结论已经出来了（赢家 / 致命错 / 全失败 / 预算到点）：这一轮的表收掉。
    budget.cancel();
    if (result is _DialWin) return result.stream;
    if (result is _Fatal) {
      final error = result.error;
      if (error is TransportException) throw error;
      Error.throwWithStackTrace(error, result.stackTrace);
    }
    final all = result as _AllFailed;
    // 全失败：带上**表里最后一条**失败的原因（与串联时代的语义一致）。
    // **code 也一起带**：让连接层在"全是网络类失败"时仍能判出它不是终态。
    final last = all.failures.isEmpty
        ? null
        : all.failures.reduce((a, b) => a.index >= b.index ? a : b);
    // 到点与"全都拨完"分开说：前者是"还有在飞的没回来"，后者是"每条都试完了"。
    // 两者对用户是同一件事（连不上），但对排查是两件事，所以不合并成一句话。
    final head = all.timedOut
        ? '${totalBudget.inSeconds} 秒内没有端点拨通（共 ${endpoints.length} 个）'
        : '所有端点都拨不通（共 ${endpoints.length} 个）';
    throw TransportException(
      '$head：${last?.error.message ?? (all.timedOut ? '还在尝试中，已按总预算收口' : '无')}',
      code: last?.error.code,
    );
  }

  @override
  bool send(String line) => _active?.send(line) ?? false;

  @override
  Future<void> close() => _disposeActive();

  Future<void> _disposeActive() async {
    final active = _active;
    final wasP2p = _onP2p;
    _active = null;
    _activeEndpoint = null;
    _onP2p = false;
    if (wasP2p) onTransportKind?.call(false);
    if (active == null) return;
    await _closeQuietly(active);
  }

  /// 收尾失败不抛：调用方关心的是"已经关了"，而这条路本来就要弃了。
  Future<void> _closeQuietly(ChannelTransport transport) async {
    try {
      await transport.close();
    } on TransportException {
      // 同上。
    }
  }
}

/// 竞速的结果：赢家的流。
class _DialWin {
  const _DialWin(this.stream);

  final Stream<TransportEvent> stream;
}

/// 全部端点都没拨通（`failures` 按表下标带位置，聚合原因用最后一条）。
class _AllFailed {
  const _AllFailed(this.failures, {this.timedOut = false});

  final List<_DialFailure> failures;

  /// 是不是**总预算到点**收口的（而不是每条都试完了）。
  final bool timedOut;
}

class _DialFailure {
  const _DialFailure(this.index, this.endpoint, this.error);

  final int index;
  final Endpoint endpoint;
  final TransportException error;
}

/// 不该被吞掉的错误（工厂的 bug / 终态身份拒绝）—— 整轮失败用它。
class _Fatal {
  const _Fatal(this.error, this.stackTrace);

  final Object error;
  final StackTrace stackTrace;
}

/// 容量为 1 的闸：中转端点在飞时，下一条 relay 端点排队等它结束。
class _RelayGate {
  bool _busy = false;
  final List<Completer<void>> _waiters = <Completer<void>>[];

  /// 拿到返回 `null`（同步持有）；被占用则返回要等的 future。
  Future<void>? tryAcquire() {
    if (!_busy) {
      _busy = true;
      return null;
    }
    final waiter = Completer<void>();
    _waiters.add(waiter);
    return waiter.future;
  }

  void release() {
    if (_waiters.isNotEmpty) {
      // 直接把持有权交给下一个等的人（`_busy` 保持 true）。
      _waiters.removeAt(0).complete();
      return;
    }
    _busy = false;
  }
}
