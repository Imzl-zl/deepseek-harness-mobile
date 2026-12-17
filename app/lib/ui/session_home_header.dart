/// 会话首页头部组件：顶栏（鲸鱼标 + 原生分段 + 搜索/筛选/+）、搜索条与主机状态快筛条。
library;

import 'package:flutter/material.dart';

import '../data/app_model.dart';
import '../model/chat_item.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import '../theme/dsh_theme.dart';
import '../theme/dsh_type.dart';
import 'dsh_glass.dart';
import 'dsh_state_dot.dart';
import 'session_home_sheets.dart';

/// 快筛胶囊状态。
enum SessionQuickFilter { none, running, pending }

/// 会话首页顶栏：`鲸鱼标 + [项目 | 动态] + 搜索 / 筛选 / 实心深海蓝 +`。
class SessionHomeTopBar extends StatelessWidget {
  const SessionHomeTopBar({
    super.key,
    required this.viewMode,
    required this.searching,
    required this.compact,
    required this.onViewModeChanged,
    required this.onToggleSearch,
    required this.onOpenFilter,
    required this.onNewSession,
  });

  final SessionHomeViewMode viewMode;
  final bool searching;
  final bool compact;
  final ValueChanged<SessionHomeViewMode> onViewModeChanged;
  final VoidCallback onToggleSearch;
  final VoidCallback onOpenFilter;
  final VoidCallback onNewSession;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      height: 56,
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 14),
      child: Row(
        children: [
          DshIcon(
            'fishLogo',
            size: compact ? 22 : 24,
            color: c.accentBlue,
            scalesWithText: false,
          ),
          const SizedBox(width: 8),
          _ViewSegment(value: viewMode, onChanged: onViewModeChanged),
          const Spacer(),
          DshLiquidGlass(
            borderRadius: BorderRadius.circular(999),
            sigma: 10,
            child: SizedBox(
              height: 36,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _TopIconBtn(
                      icon: 'search',
                      tooltip: '搜索会话',
                      active: searching,
                      onTap: onToggleSearch,
                    ),
                    _TopIconBtn(
                      icon: 'slidersTwo',
                      tooltip: '筛选与排序',
                      onTap: onOpenFilter,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            button: true,
            label: '新建会话',
            child: Tooltip(
              message: '新建会话',
              child: Material(
                color: c.accentBlue,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                elevation: 0,
                child: InkWell(
                  onTap: onNewSession,
                  child: SizedBox(
                    width: 36,
                    height: 36,
                    child: Center(
                      child: DshIcon('plus', size: 17, color: c.onAccent),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 首页搜索输入框。
class SessionHomeSearchField extends StatelessWidget {
  const SessionHomeSearchField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: c.layer1,
        borderRadius: BorderRadius.circular(DshRadius.md),
        border: Border.all(color: c.borderL2, width: 0.7),
      ),
      child: Row(
        children: [
          DshIcon('search', size: 15, color: c.labelCaption),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              onChanged: onChanged,
              style: TextStyle(fontSize: 13.5, color: c.labelPrimary),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: '搜索会话标题…',
                hintStyle: TextStyle(fontSize: 13.5, color: c.labelCaption),
              ),
            ),
          ),
          if (controller.text.isNotEmpty)
            GestureDetector(
              onTap: onClear,
              child: DshIcon('close', size: 14, color: c.labelCaption),
            ),
        ],
      ),
    );
  }
}

/// 顶栏下方「当前主机状态条」+ `运行中` / `待审批` 快筛胶囊。
class SessionHomeHostBar extends StatelessWidget {
  const SessionHomeHostBar({
    super.key,
    required this.app,
    required this.paired,
    required this.runningCount,
    required this.pendingCount,
    required this.quickFilter,
    required this.onTapHost,
    required this.onSelectFilter,
  });

  final AppModel app;
  final bool paired;
  final int runningCount;
  final int pendingCount;
  final SessionQuickFilter quickFilter;
  final VoidCallback onTapHost;
  final ValueChanged<SessionQuickFilter> onSelectFilter;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final dotState = !paired
        ? DshStateDotState.idle
        : dotStateOf(app.connection);
    final hostLabel = !paired
        ? '未配对电脑'
        : (app.hostName?.isNotEmpty == true ? app.hostName! : '已配对电脑');
    final routeText = !paired
        ? '点此配对'
        : (app.onP2p
              ? 'P2P 直连'
              : (app.activeEndpoint == null
                    ? connectionLabel(app.connection)
                    : endpointKindLabel(app.activeEndpoint!.kind)));

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: onTapHost,
              borderRadius: BorderRadius.circular(999),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DshStateDot(dotState),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        hostLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: c.labelPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '· $routeText',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: c.labelCaption,
                        fontFeatures: DshType.tabularFigures,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (runningCount > 0) ...[
            const SizedBox(width: 6),
            _QuickPill(
              label: '运行中 $runningCount',
              active: quickFilter == SessionQuickFilter.running,
              alert: false,
              onTap: () => onSelectFilter(SessionQuickFilter.running),
            ),
          ],
          if (pendingCount > 0) ...[
            const SizedBox(width: 6),
            _QuickPill(
              label: '待审批 $pendingCount',
              active: quickFilter == SessionQuickFilter.pending,
              alert: true,
              onTap: () => onSelectFilter(SessionQuickFilter.pending),
            ),
          ],
        ],
      ),
    );
  }
}

class _ViewSegment extends StatelessWidget {
  const _ViewSegment({required this.value, required this.onChanged});

  final SessionHomeViewMode value;
  final ValueChanged<SessionHomeViewMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    Widget item(SessionHomeViewMode mode, String label) {
      final active = value == mode;
      return GestureDetector(
        onTap: () => onChanged(mode),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: active ? c.layer1 : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            boxShadow: active ? c.cardShadows : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              color: active ? c.labelPrimary : c.labelTertiary,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: c.layer2,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          item(SessionHomeViewMode.grouped, '项目'),
          item(SessionHomeViewMode.feed, '动态'),
        ],
      ),
    );
  }
}

class _TopIconBtn extends StatelessWidget {
  const _TopIconBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  final String icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: active ? c.brandSoft : Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              width: 34,
              height: 32,
              child: Center(
                child: DshIcon(
                  icon,
                  size: 16,
                  color: active ? c.brandInk : c.labelSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickPill extends StatelessWidget {
  const _QuickPill({
    required this.label,
    required this.active,
    required this.alert,
    required this.onTap,
  });

  final String label;
  final bool active;
  final bool alert;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final bg = active
        ? (alert ? c.stateWarn : c.accentBlue)
        : (alert ? c.stateWarnSoft : c.brandSoft);
    final fg = active ? c.onAccent : (alert ? c.stateWarn : c.brandInk);
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: fg,
              fontFeatures: DshType.tabularFigures,
            ),
          ),
        ),
      ),
    );
  }
}
