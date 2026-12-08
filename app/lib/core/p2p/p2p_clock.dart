/// P2P 内核的**时钟与定时器缝**（规范 §5：RTO、保活都要能被单测精确驱动）。
///
/// 为什么单独一条缝：ARQ 的每一次重传、每一个 20s 保活都由定时器触发，
/// 而"丢包 / 乱序 / 重复 / 半开"这些最难在真机上复现的场景，只有在
/// **时间可注入**时才测得准 —— 单测里 `sleep(60s)` 既慢又不可靠。
///
/// 生产实现是 [SystemP2pClock]（`DateTime` + `Timer`）；单测注入自己的假时钟，
/// `nowMs()` 与 `schedule()` 都由测试推动。**本文件不 import `dart:io` 或 Flutter**。
library;

import 'dart:async';

/// 一个可取消的定时器句柄。
abstract interface class P2pTimer {
  /// 取消；已触发或已取消时无副作用（幂等）。
  void cancel();
}

/// 时钟缝：取毫秒时间戳 + 起一次性定时器。
abstract interface class P2pClock {
  /// 当前时间（毫秒）。PUNCH 的 `ts` 与 RTO 的测量都用它，所以是**墙钟**而不是
  /// 单调计数：两端的时间戳要能互相看懂（虽然协议不依赖它对时）。
  int nowMs();

  /// 在 [delay] 之后执行 [action]，返回可取消的句柄。
  P2pTimer schedule(Duration delay, void Function() action);
}

/// 真实时钟（`DateTime` + `Timer`）。
class SystemP2pClock implements P2pClock {
  const SystemP2pClock();

  @override
  int nowMs() => DateTime.now().millisecondsSinceEpoch;

  @override
  P2pTimer schedule(Duration delay, void Function() action) {
    // `Timer` 对负时长会当成 0，这里显式收一下，免得依赖实现细节。
    final wait = delay.isNegative ? Duration.zero : delay;
    return _SystemP2pTimer(Timer(wait, action));
  }
}

class _SystemP2pTimer implements P2pTimer {
  _SystemP2pTimer(this._timer);

  final Timer _timer;

  @override
  void cancel() => _timer.cancel();
}
