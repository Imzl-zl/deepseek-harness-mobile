/// 决定"这一刻要不要试一次 P2P 升级"（阶段 4）。
///
/// 规范 `docs/subsystems/p2p-direct.md` §7。判定**纯函数**：输入全是已成立的事实，
/// 不碰网络、不改状态 —— 于是"什么时候不该试"能在单测里逐条钉，而不必搭一张假连接。
///
/// ## 五个条件，少一个都不该试
///
/// | 条件 | 为什么不试 |
/// |---|---|
/// | 不在服务态 | 还没连上电脑，打洞的协调对象都不存在 |
/// | 此刻**不是**中转 | 局域网直连已经更直（P2P 再好也只是"另一条直连"） |
/// | 电脑没报 `caps.p2p` | 老连接器 / 模式不是 auto / 被 `enableP2p` 关掉 —— 发过去只会拿 `unsupported` |
/// | 策略不是 `auto` | 用户说了只要某一条；偷偷再开第三条路正是要消除的那种混乱 |
/// | 这一网络周期试过 | 反复打洞只是白发 UDP 包，每次还会绑一张新 socket |
///
/// 前三条是"能不能"，后两条是"该不该" —— 分开写是因为它们的重置时机不同：
/// 「试过」只在**真断开**（换网）时作废。
library;

import '../model/route_policy.dart';

/// 判定。**只读事实**，不产生副作用。
bool shouldTryP2pUpgrade({
  required bool serving,
  required bool onRelay,
  required bool onP2p,
  required bool hostSupportsP2p,
  required RoutePolicy policy,
  required bool attemptedThisCycle,
}) {
  if (!serving) return false;
  // **已经在这条腿上了就别再打**：`activeEndpoint` 是界面层自己那份端点副本，
  // 换腿之后它可能还停在旧的中转端点上（P2P 没有端点，这里是 `null`）。
  // 只判 `onRelay` 会让"已经直连"被判成"要走中转"，于是每打洞一次就再触发一次
  // —— 2026-12-08 真机上是每 3.2 秒一轮的循环。`onP2p` 是传输层报的事实，用它收口。
  if (onP2p) return false;
  if (!onRelay) return false;
  if (!hostSupportsP2p) return false;
  if (policy != RoutePolicy.auto) return false;
  if (attemptedThisCycle) return false;
  return true;
}
