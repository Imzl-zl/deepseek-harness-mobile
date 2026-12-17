/// 一级自适应导航壳：手机贴边毛玻璃 3 Tab（`<768dp`）+ 平板 `296dp` 常驻双栏（`≥768dp`）。
///
/// 仅依赖 Flutter 原生 `LayoutBuilder` 宽度判断，零平台分支，严格遵守多端边界。
///
/// Note: 断点与导航壳取舍见
/// `.agents/notes/implemented/2026-12-16-ui-redesign-v3-ocean-craft.md`。
library;

import 'package:flutter/material.dart';

import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import '../theme/dsh_theme.dart';
import 'dsh_glass.dart';
import 'input_focus.dart';

/// 平板分栏断点（`docs/subsystems/adaptive-layout.md` §1）。
const double kTabletBreakpoint = 768;

/// 平板左侧常驻导航列宽度。
const double kTabletSidebarWidth = 296;

/// 平板主画布正文限宽。
const double kTabletReadingMaxWidth = 720;

/// 一级导航 Tab。
enum HomeShellTab { sessions, hosts, settings }

/// 一级自适应壳：
/// - 手机（`<768dp`）：未进入对话时显示 3 Tab 贴边毛玻璃底栏；进入对话时全屏承载 [chatCanvas] 并隐藏底栏；
/// - 平板（`≥768dp`）：左侧常驻 `296dp` 导航列（会话双视图 + 底部电脑/设置入口），右侧圆角浮起主画布。
class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.sessionsView,
    required this.hostsView,
    required this.settingsView,
    required this.chatCanvas,
    this.initialInChat = false,
    this.inChat,
    this.onInChatChanged,
  });

  final Widget sessionsView;
  final Widget hostsView;
  final Widget settingsView;
  final Widget chatCanvas;

  /// 非受控时的初始对话页状态。
  final bool initialInChat;

  /// 受控模式：手机端当前是否在对话页。
  final bool? inChat;
  final ValueChanged<bool>? onInChatChanged;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  HomeShellTab _tab = HomeShellTab.sessions;
  late bool _localInChat = widget.initialInChat;

  bool get _inChat => widget.inChat ?? _localInChat;

  void _setTab(HomeShellTab next) {
    if (_tab == next) return;
    dismissInputFocus();
    setState(() => _tab = next);
  }

  void _setInChat(bool next) {
    if (_inChat == next) return;
    dismissInputFocus();
    if (widget.onInChatChanged != null) {
      widget.onInChatChanged!(next);
    } else {
      setState(() => _localInChat = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= kTabletBreakpoint) {
          return _buildTablet(context);
        }
        return _buildPhone(context);
      },
    );
  }

  Widget _buildPhone(BuildContext context) {
    if (_inChat) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _setInChat(false);
        },
        child: widget.chatCanvas,
      );
    }
    final c = context.dshColors;
    final body = switch (_tab) {
      HomeShellTab.sessions => widget.sessionsView,
      HomeShellTab.hosts => widget.hostsView,
      HomeShellTab.settings => widget.settingsView,
    };
    return Scaffold(
      backgroundColor: c.sidebar,
      extendBody: true,
      body: body,
      bottomNavigationBar: _FrostedBottomNav(current: _tab, onChanged: _setTab),
    );
  }

  Widget _buildTablet(BuildContext context) {
    final c = context.dshColors;
    final mainArea = switch (_tab) {
      HomeShellTab.sessions => widget.chatCanvas,
      HomeShellTab.hosts => widget.hostsView,
      HomeShellTab.settings => widget.settingsView,
    };
    return Scaffold(
      backgroundColor: c.sidebar,
      body: Row(
        children: [
          SizedBox(
            width: kTabletSidebarWidth,
            child: Column(
              children: [
                Expanded(child: widget.sessionsView),
                _TabletSidebarFooter(current: _tab, onSelect: _setTab),
              ],
            ),
          ),
          VerticalDivider(width: 0.5, thickness: 0.5, color: c.borderL2),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(DshRadius.lg),
                child: ColoredBox(
                  color: c.bgBase,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: kTabletReadingMaxWidth + 160,
                      ),
                      child: mainArea,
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

class _FrostedBottomNav extends StatelessWidget {
  const _FrostedBottomNav({required this.current, required this.onChanged});

  final HomeShellTab current;
  final ValueChanged<HomeShellTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final dark = c.brightness == Brightness.dark;
    final activeIndex = switch (current) {
      HomeShellTab.sessions => 0,
      HomeShellTab.hosts => 1,
      HomeShellTab.settings => 2,
    };
    final alignX = -1.0 + activeIndex * 1.0;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 0, 28, 12),
        child: DshLiquidGlass(
          borderRadius: BorderRadius.circular(999),
          sigma: 11,
          child: SizedBox(
            height: 60,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Stack(
                children: [
                  // 中性液态玻璃选中透镜：绝不涂品牌色，平滑滑向当前 Tab。
                  Positioned.fill(
                    child: AnimatedAlign(
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment(alignX, 0),
                      child: FractionallySizedBox(
                        widthFactor: 1 / 3,
                        heightFactor: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            gradient: dark
                                ? LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      c.onAccent.withValues(alpha: 0.18),
                                      c.onAccent.withValues(alpha: 0.11),
                                    ],
                                  )
                                : LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      c.labelPrimary.withValues(alpha: 0.06),
                                      c.labelPrimary.withValues(alpha: 0.095),
                                    ],
                                  ),
                            border: Border.all(
                              color: dark
                                  ? c.onAccent.withValues(alpha: 0.22)
                                  : c.onAccent.withValues(alpha: 0.72),
                              width: 0.7,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      _NavTabItem(
                        icon: 'newChat',
                        label: '会话',
                        active: current == HomeShellTab.sessions,
                        onTap: () => onChanged(HomeShellTab.sessions),
                      ),
                      _NavTabItem(
                        icon: 'workspaceTree',
                        label: '电脑',
                        active: current == HomeShellTab.hosts,
                        onTap: () => onChanged(HomeShellTab.hosts),
                      ),
                      _NavTabItem(
                        icon: 'settings',
                        label: '设置',
                        active: current == HomeShellTab.settings,
                        onTap: () => onChanged(HomeShellTab.settings),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavTabItem extends StatelessWidget {
  const _NavTabItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final dark = c.brightness == Brightness.dark;
    // 选中态只给图标与文字上强调色（中性液态透镜不涂品牌色）；
    // 未选中态保持高对比黑/白，照 Apple Liquid Glass 规范。
    final activeColor = dark ? c.brandInk : c.accentBlue;
    final inactiveColor = c.labelPrimary.withValues(alpha: dark ? 0.90 : 0.86);
    final color = active ? activeColor : inactiveColor;
    return Expanded(
      child: Semantics(
        button: true,
        selected: active,
        label: label,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(999),
            child: SizedBox(
              height: 52,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  DshIcon(icon, size: 20, color: color),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TabletSidebarFooter extends StatelessWidget {
  const _TabletSidebarFooter({required this.current, required this.onSelect});

  final HomeShellTab current;
  final ValueChanged<HomeShellTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    Widget chip(HomeShellTab tab, String icon, String label) {
      final active = current == tab;
      return Expanded(
        child: Material(
          color: active ? c.brandSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(DshRadius.md),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => onSelect(tab),
            child: SizedBox(
              height: 44,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  DshIcon(
                    icon,
                    size: 16,
                    color: active ? c.brandInk : c.labelSecondary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      color: active ? c.brandInk : c.labelSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      decoration: BoxDecoration(
        color: c.sidebar,
        border: Border(top: BorderSide(color: c.borderL1, width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            chip(HomeShellTab.sessions, 'newChat', '对话'),
            const SizedBox(width: 4),
            chip(HomeShellTab.hosts, 'workspaceTree', '电脑'),
            const SizedBox(width: 4),
            chip(HomeShellTab.settings, 'settings', '设置'),
          ],
        ),
      ),
    );
  }
}
