/// P2P 单测的公用替身与泵浦工具（**不是**用例文件，flutter test 不会把它当 test）。
///
/// 两件事：
///
/// 1. [FakeP2pClock]：`core/p2p/p2p_clock.dart` 的假实现。单测里"60 秒无 PONG"
///    与"200ms 重传"都必须**立刻**发生，而不是真等 —— 推进时间即执行到期回调。
/// 2. [runUntil]：把"跑微任务 → 检查 → 必要时推进假时钟"写成一条循环。
///    协议层几乎全是异步链（封包是 AEAD），没有它每个用例都要手写十几次 await。
library;

import 'dart:async';

import 'package:dsh_mobile/core/p2p/p2p_clock.dart';

/// 可手动推进的时钟。
class FakeP2pClock implements P2pClock {
  FakeP2pClock({int startMs = 1000000}) : _nowMs = startMs;

  int _nowMs;
  final List<_FakeTimer> _timers = <_FakeTimer>[];
  var _order = 0;

  /// 还没被取消/触发的定时器数量（断言"没有漏掉的定时器"时有用）。
  int get pendingTimers => _timers.length;

  @override
  int nowMs() => _nowMs;

  @override
  P2pTimer schedule(Duration delay, void Function() action) {
    final ms = delay.inMilliseconds < 0 ? 0 : delay.inMilliseconds;
    final timer = _FakeTimer(_nowMs + ms, action, _order);
    _order += 1;
    _timers.add(timer);
    return timer;
  }

  /// 把时间推进 [delta]，并按到期顺序执行所有到期回调。
  ///
  /// 回调里**又**调度了更早到期的定时器时会继续执行（有步数上限：防止
  /// "0ms 自调度"把测试挂死 —— 那是实现里的 bug，要响，不是要转圈）。
  void advance(Duration delta) {
    final target = _nowMs + delta.inMilliseconds;
    var guard = 0;
    while (true) {
      _timers.removeWhere((timer) => timer.cancelled);
      final due = _timers.where((timer) => timer.atMs <= target).toList()
        ..sort((a, b) {
          final byTime = a.atMs.compareTo(b.atMs);
          return byTime != 0 ? byTime : a.order.compareTo(b.order);
        });
      if (due.isEmpty) break;
      final timer = due.first;
      _timers.remove(timer);
      if (timer.atMs > _nowMs) _nowMs = timer.atMs;
      timer.action();
      guard += 1;
      if (guard > 10000) {
        throw StateError('假时钟在推进中执行了 10000 个定时器：回调里在自调度？');
      }
    }
    _nowMs = target;
  }
}

class _FakeTimer implements P2pTimer {
  _FakeTimer(this.atMs, this.action, this.order);

  final int atMs;
  final void Function() action;
  final int order;
  bool cancelled = false;

  @override
  void cancel() => cancelled = true;
}

/// 让微任务链跑几轮（**不碰真时钟**：`Future.value()` 只排一个微任务）。
Future<void> idle([int turns = 8]) async {
  for (var turn = 0; turn < turns; turn += 1) {
    await Future<void>.value();
  }
}

/// 反复"泵微任务 → 检查 [done]"；连续几轮没有进展就推进假时钟（触发重传/保活）。
///
/// [progress] 是"进展指标"（比如已收到的行数）。没有它时，每三轮就推进一次 ——
/// 用于等"打洞成功""连接建立"这类没有中途指标的事。
Future<void> runUntil(
  bool Function() done,
  FakeP2pClock clock, {
  bool Function()? stop,
  int Function()? progress,
  Duration step = const Duration(milliseconds: 200),
  int maxSteps = 60000,
}) async {
  var last = -1;
  var stalls = 0;
  for (var stepIndex = 0; stepIndex < maxSteps; stepIndex += 1) {
    await idle();
    if (done()) return;
    if (stop != null && stop()) return;
    final value = progress?.call() ?? -1;
    if (value == last) {
      stalls += 1;
    } else {
      last = value;
      stalls = 0;
    }
    if (stalls >= 3) {
      stalls = 0;
      clock.advance(step);
    }
  }
  throw StateError('runUntil 超过 $maxSteps 步仍未完成');
}
