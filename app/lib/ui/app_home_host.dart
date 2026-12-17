/// 主界面组装宿：把 `HomeShell`、`SessionHomePage`、`HostsTabPage`、`SettingsPage` 与 `ChatPage` 接到同一份状态真值。
///
/// 独立成文件避免 `main.dart` 与 `_DshMobileAppState` 突破尺寸预算棘轮。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../data/app_model.dart';
import '../model/chat_item.dart';
import '../model/theme_mode.dart';
import '../platform/pairing_store.dart';
import '../theme/dsh_colors.dart';
import 'chat_page.dart';
import 'connection_actions_sheet.dart';
import 'home_shell.dart';
import 'hosts_tab_page.dart';
import 'session_drawer.dart';
import 'session_home_page.dart';
import 'settings_page.dart';

/// 将 `AppModel` 与 `main.dart` 回调组装进 `HomeShell`（手机 3 Tab / 平板 296dp 双栏）。
class AppHomeHost extends StatefulWidget {
  const AppHomeHost({
    super.key,
    required this.chatKey,
    required this.app,
    required this.paired,
    required this.hosts,
    required this.currentHostId,
    required this.sections,
    required this.connection,
    required this.footItems,
    required this.theme,
    required this.hasWallpaper,
    required this.hostSwitch,
    required this.onConnect,
    required this.onRePair,
    required this.onDisconnect,
    this.onScanDirect,
    required this.onSwitchHost,
    required this.onOpenHostPicker,
    required this.onNewSession,
    required this.onNewSessionInWorkspace,
    required this.onOpenSession,
    required this.onArchive,
    required this.onPin,
    required this.onUnpin,
    required this.onMove,
    required this.onMoveWorkspace,
    required this.onRenameWorkspace,
    required this.onDeleteWorkspace,
    required this.onSearch,
    required this.expandedOf,
    required this.onExpandedChanged,
    required this.onRevealMore,
    required this.onLoadMore,
    required this.onDrawerCloseTap,
    required this.onThemeMode,
    required this.onTransparency,
    required this.onPickWallpaper,
    required this.onClearWallpaper,
    required this.onOpenUsage,
    required this.onOpenPlugins,
    required this.onOpenArchive,
  });

  final GlobalKey<ChatPageState> chatKey;
  final AppModel app;
  final bool paired;
  final List<PairedHost> hosts;
  final String? currentHostId;
  final List<DrawerSection> sections;
  final DrawerConnection connection;
  final List<DrawerFootItem> footItems;
  final ThemeController theme;
  final bool hasWallpaper;
  final HostSwitchSeam? hostSwitch;
  final VoidCallback onConnect;
  final VoidCallback onRePair;
  final VoidCallback onDisconnect;
  final VoidCallback? onScanDirect;
  final ValueChanged<String> onSwitchHost;
  final VoidCallback onOpenHostPicker;
  final VoidCallback onNewSession;
  final ValueChanged<String> onNewSessionInWorkspace;
  final ValueChanged<String> onOpenSession;
  final ValueChanged<DrawerSession> onArchive;
  final ValueChanged<DrawerSession> onPin;
  final ValueChanged<DrawerSession> onUnpin;
  final void Function(DrawerSession session, String? beforeSid) onMove;
  final void Function(String workspaceId, String? beforeWorkspaceId)
  onMoveWorkspace;
  final Future<bool> Function(String workspaceId, String title)
  onRenameWorkspace;
  final Future<bool> Function(String workspaceId) onDeleteWorkspace;
  final ValueChanged<String> onSearch;
  final bool? Function(String groupKey) expandedOf;
  final void Function(String groupKey, bool expanded) onExpandedChanged;
  final ValueChanged<DrawerSection> onRevealMore;
  final VoidCallback? onLoadMore;
  final VoidCallback onDrawerCloseTap;
  final Future<void> Function(DshThemeMode) onThemeMode;
  final Future<void> Function(int) onTransparency;
  final Future<void> Function() onPickWallpaper;
  final Future<void> Function() onClearWallpaper;
  final VoidCallback onOpenUsage;
  final VoidCallback onOpenPlugins;
  final VoidCallback onOpenArchive;

  @override
  State<AppHomeHost> createState() => _AppHomeHostState();
}

class _AppHomeHostState extends State<AppHomeHost> {
  bool _inChat = false;
  SessionHomeViewMode _homeViewMode = SessionHomeViewMode.grouped;

  void _enterChat(String sid) {
    widget.onOpenSession(sid);
    if (!_inChat) setState(() => _inChat = true);
  }

  void _startNewSession() {
    widget.onNewSession();
    if (widget.paired && !_inChat) setState(() => _inChat = true);
  }

  void _startNewSessionIn(String workspaceId) {
    widget.onNewSessionInWorkspace(workspaceId);
    if (widget.paired && !_inChat) setState(() => _inChat = true);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isTablet = width >= kTabletBreakpoint;
    return HomeShell(
      inChat: _inChat,
      onInChatChanged: (v) => setState(() => _inChat = v),
      sessionsView: SessionHomePage(
        app: widget.app,
        paired: widget.paired,
        sections: widget.sections,
        compactSidebar: isTablet,
        viewMode: _homeViewMode,
        onViewModeChanged: (m) => setState(() => _homeViewMode = m),
        onOpenSession: (s) => _enterChat(s.sid),
        onNewSession: _startNewSession,
        onNewSessionInWorkspace: _startNewSessionIn,
        onOpenHostSwitcher: widget.onOpenHostPicker,
        onPair: widget.onConnect,
        onArchive: widget.onArchive,
        onUnarchive: (sid) => widget.app.unarchiveSession(sid),
        onPin: widget.onPin,
        onUnpin: widget.onUnpin,
        onRenameWorkspace: widget.onRenameWorkspace,
        onDeleteWorkspace: widget.onDeleteWorkspace,
        onSearchChanged: widget.onSearch,
        expandedOf: widget.expandedOf,
        onExpandedChanged: widget.onExpandedChanged,
        onRevealMore: widget.onRevealMore,
        hasMore: widget.app.hasMoreSessions,
        onLoadMore: widget.onLoadMore,
      ),
      hostsView: HostsTabPage(
        app: widget.app,
        paired: widget.paired,
        hosts: widget.hosts,
        currentHostId: widget.currentHostId,
        onAddHost: widget.onConnect,
        onSwitchHost: widget.onSwitchHost,
        onRePair: widget.onRePair,
        onDisconnect: widget.onDisconnect,
        onScanDirect: widget.onScanDirect,
      ),
      settingsView: SettingsPage(
        app: widget.app,
        theme: widget.theme,
        onThemeMode: widget.onThemeMode,
        onTransparency: widget.onTransparency,
        hasWallpaper: widget.hasWallpaper,
        onPickWallpaper: widget.onPickWallpaper,
        onClearWallpaper: widget.onClearWallpaper,
        embedded: true,
        onOpenUsage: widget.onOpenUsage,
        onOpenPlugins: widget.onOpenPlugins,
        onOpenArchive: widget.onOpenArchive,
        onScanDirect: widget.onScanDirect,
      ),
      chatCanvas: ChatPage(
        key: widget.chatKey,
        app: widget.app,
        paired: widget.paired,
        onConnect: widget.onConnect,
        onRePair: widget.onRePair,
        onDisconnect: widget.onDisconnect,
        onScanDirect: widget.onScanDirect,
        hostSwitch: widget.hostSwitch,
        onOpenDrawer: () => widget.chatKey.currentState?.openDrawer(),
        onBackToHome: isTablet ? null : () => setState(() => _inChat = false),
        onNewSession: _startNewSession,
        onOpenSession: (SessionSummary s) => _enterChat(s.sid),
        drawer: SessionDrawer(
          sections: widget.sections,
          connection: widget.connection,
          footItems: widget.footItems,
          onNewSession: _startNewSession,
          expandedOf: widget.expandedOf,
          onExpandedChanged: widget.onExpandedChanged,
          onSearch: widget.onSearch,
          onRevealMore: widget.onRevealMore,
          hasMore: widget.app.hasMoreSessions,
          onLoadMore: widget.onLoadMore,
          onOpenSession: (s) {
            widget.chatKey.currentState?.closeDrawer();
            _enterChat(s.sid);
          },
          onArchive: widget.onArchive,
          onPin: widget.onPin,
          onUnpin: widget.onUnpin,
          onMove: widget.onMove,
          onMoveWorkspace: widget.onMoveWorkspace,
          onNewSessionInWorkspace: _startNewSessionIn,
          onRenameWorkspace: widget.onRenameWorkspace,
          onDeleteWorkspace: widget.onDeleteWorkspace,
          onClose: widget.onDrawerCloseTap,
        ),
      ),
    );
  }
}
