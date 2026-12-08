/// P2P 升级的触发判据（`data/p2p_trigger.dart`）。
///
/// 五条条件逐条钉：**每一条都单独能挡住这次尝试**。把它们写成"一个 if 里的与"
/// 而不是五个用例，正是那种"少一条也没人发现"的写法 —— 而少一条的代价分别是：
/// 对着还没连上的电脑打洞、把已经更直的局域网换掉、对老连接器发一个 unsupported、
/// 违背用户"只走这条"的意图、以及每次重连都白发一圈 UDP。
library;

import 'package:dsh_mobile/data/p2p_trigger.dart';
import 'package:dsh_mobile/model/route_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  bool should({
    bool serving = true,
    bool onRelay = true,
    bool onP2p = false,
    bool hostSupportsP2p = true,
    RoutePolicy policy = RoutePolicy.auto,
    bool attemptedThisCycle = false,
  }) => shouldTryP2pUpgrade(
    serving: serving,
    onRelay: onRelay,
    onP2p: onP2p,
    hostSupportsP2p: hostSupportsP2p,
    policy: policy,
    attemptedThisCycle: attemptedThisCycle,
  );

  test('五条都成立 ⇒ 试（这也是唯一会试的那一格）', () {
    expect(should(), isTrue);
  });

  test('不在服务态 ⇒ 不试（还没连上，打洞的协调对象都不存在）', () {
    expect(should(serving: false), isFalse);
  });

  test('此刻**不是**中转 ⇒ 不试（局域网已经更直，P2P 只是另一条直连）', () {
    expect(should(onRelay: false), isFalse);
  });

  test('电脑没报 `caps.p2p` ⇒ 不试（发过去只会拿 unsupported）', () {
    expect(should(hostSupportsP2p: false), isFalse);
  });

  test('策略不是 auto ⇒ 不试（用户说了只走这条，不许偷偷开第三条）', () {
    expect(should(policy: RoutePolicy.directOnly), isFalse);
    expect(should(policy: RoutePolicy.relayOnly), isFalse);
  });

  test('这一网络周期试过 ⇒ 不试（反复打洞只是白发 UDP 包）', () {
    expect(should(attemptedThisCycle: true), isFalse);
  });

  test('此刻**已经在 P2P 上** ⇒ 不试（换腿之后别再打一轮）', () {
    // 真机上 `activeEndpoint` 是界面层自己那份端点副本，换腿后它可能还停在旧的
    // 中转端点上（P2P 没有端点），于是"已经直连"会被判成"要走中转" ——
    // 结果就是每打洞一次再触发一次，3.2 秒一轮的循环（2026-12-08 实测）。
    expect(should(onP2p: true), isFalse);
    expect(should(onP2p: true, onRelay: true), isFalse);
  });
}
