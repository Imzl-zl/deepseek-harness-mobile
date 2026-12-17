/// 任务行右侧的**停止键**（第一次点变"确认停止"，第二次才真停）。
///
/// 它单独成一个文件是因为右抽屉（`ui/side_pane.dart`）已经贴着尺寸棘轮上限
/// （`app/tools/verify-size.mjs`：982 行，只降不升）。拆出来的是**一个完整的
/// 交互单元**（两段式确认 + 3 秒自动解除），不是"为了凑行数切一刀"。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';

/// "确认停止"这个中间态活多久。
///
/// **照 DSH 的 `KILL_ARM_MS = 3000`**
/// （`packages/client/ui-jobs/src/client/JobListAction.tsx:64`）：
/// armed 是"我正在确认"的意图，而**意图有保质期** ——
/// 第一下点成 armed、然后去做别的事，回来随手一点就杀了一个正在跑的任务。
const Duration kStopArmWindow = Duration(seconds: 3);

/// 停止按钮：第一次点变"确认停止"，第二次才真停。
///
/// 照原型（`.jstop[data-kill="armed"]`）：**两步是刻意的** ——
/// 停止一个正在跑的任务不可逆，误触的代价是丢掉半天的构建。
class SideStopButton extends StatefulWidget {
  const SideStopButton({super.key, required this.onConfirm});

  final VoidCallback onConfirm;

  @override
  State<SideStopButton> createState() => _SideStopButtonState();
}

class _SideStopButtonState extends State<SideStopButton> {
  bool _armed = false;

  /// armed 之后的自动解除定时器。
  ///
  /// **DSH 有这一步**（`ui-jobs/src/client/JobListAction.tsx:64` 的
  /// `KILL_ARM_MS = 3000`）：armed 态 **3 秒后自己解除**。
  ///
  /// 少了它会有一个真危险：第一下点成 armed，然后去做别的事 ——
  /// 回来随手一点（以为在点别的）就把任务杀了。armed 是"我正在确认"，
  /// 而这个意图有保质期。
  Timer? _disarm;

  @override
  void dispose() {
    _disarm?.cancel();
    super.dispose();
  }

  void _arm() {
    setState(() => _armed = true);
    _disarm?.cancel();
    _disarm = Timer(kStopArmWindow, () {
      if (!mounted) return;
      setState(() => _armed = false);
    });
  }

  void _disarmNow() {
    _disarm?.cancel();
    setState(() => _armed = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Tooltip(
      // 有 tooltip 才有稳定的定位点（测试与无障碍都需要它 ——
      // 一个只有图标的按钮没有任何可读文本）。
      message: _armed ? '确认停止' : '停止',
      child: GestureDetector(
        onTap: () {
          if (_armed) {
            widget.onConfirm();
            _disarmNow();
          } else {
            _arm();
          }
        },
        child: _armed
            ? Container(
                constraints: const BoxConstraints(minHeight: 30),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: c.error.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DshIcon('stopFill', size: 12, color: Colors.white),
                    SizedBox(width: 5),
                    Text(
                      '确认停止',
                      style: TextStyle(fontSize: 11, color: Colors.white),
                    ),
                  ],
                ),
              )
            // 未 armed：**一个安静的方块**。DSH 的 `.stop` 是 20×20、无填充、细边
            // （`JobListAction.module.css` 的 `.stop`），字形是 `stopFill` 不是 `close`。
            // 之前这里是填充胶囊 + `close`：看起来像"关闭 / 删除"，还挤在展开箭头旁边
            // —— 2026-11-04 用户原话"后面的×也有一点碍事"。
            : Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  border: Border.all(color: c.layer1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Center(
                  child: DshIcon('stopFill', size: 12, color: c.labelSecondary),
                ),
              ),
      ),
    );
  }
}
