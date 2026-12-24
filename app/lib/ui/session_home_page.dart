/// 会话首页：支持「项目 | 动态」双视图、主机状态与快筛、组内直建、全局选项目新建与筛选 Sheet。
///
/// 复用 `AppModel` / `DrawerSection` 数据真值；头部、卡片与 Sheet 分别拆分至
/// `session_home_header.dart`、`session_home_cards.dart`、`session_home_sheets.dart`。
///
/// Note: 首页双视图与交互规格见
/// `.agents/notes/implemented/2026-12-16-ui-redesign-v3-ocean-craft.md`。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../data/app_model.dart';
import '../model/chat_item.dart';
import '../model/session_dot.dart';
import '../theme/dsh_colors.dart';
import 'dsh_toast.dart';
import 'load_more_on_scroll.dart';
import 'session_drawer.dart';
import 'session_home_cards.dart';
import 'session_home_header.dart';
import 'session_home_sheets.dart';

export 'session_home_sheets.dart'
    show SessionArchiveFilter, SessionHomeViewMode;

/// 会话首页（手机「会话」Tab 与平板左侧 `296dp` 常驻栏共用）。
class SessionHomePage extends StatefulWidget {
  const SessionHomePage({
    super.key,
    required this.app,
    required this.paired,
    required this.sections,
    required this.onOpenSession,
    required this.onNewSession,
    required this.onNewSessionInWorkspace,
    required this.onOpenHostSwitcher,
    required this.onPair,
    this.onArchive,
    this.onUnarchive,
    this.onPin,
    this.onUnpin,
    this.onRenameWorkspace,
    this.onDeleteWorkspace,
    this.onSearchChanged,
    this.expandedOf,
    this.onExpandedChanged,
    this.onRevealMore,
    this.hasMore = false,
    this.onLoadMore,
    this.compactSidebar = false,
    this.viewMode,
    this.onViewModeChanged,
  });

  final AppModel app;
  final bool paired;
  final List<DrawerSection> sections;
  final ValueChanged<DrawerSession> onOpenSession;
  final VoidCallback onNewSession;
  final ValueChanged<String> onNewSessionInWorkspace;
  final VoidCallback onOpenHostSwitcher;
  final VoidCallback onPair;
  final ValueChanged<DrawerSession>? onArchive;
  final Future<bool> Function(String sid)? onUnarchive;
  final ValueChanged<DrawerSession>? onPin;
  final ValueChanged<DrawerSession>? onUnpin;
  final Future<bool> Function(String workspaceId, String title)?
  onRenameWorkspace;
  final Future<bool> Function(String workspaceId)? onDeleteWorkspace;
  final ValueChanged<String>? onSearchChanged;
  final bool? Function(String groupKey)? expandedOf;
  final void Function(String groupKey, bool expanded)? onExpandedChanged;
  final ValueChanged<DrawerSection>? onRevealMore;
  final bool hasMore;
  final VoidCallback? onLoadMore;
  final bool compactSidebar;
  final SessionHomeViewMode? viewMode;
  final ValueChanged<SessionHomeViewMode>? onViewModeChanged;

  @override
  State<SessionHomePage> createState() => _SessionHomePageState();
}

class _SessionHomePageState extends State<SessionHomePage> {
  SessionHomeViewMode _localViewMode = SessionHomeViewMode.grouped;
  SessionArchiveFilter _archiveFilter = SessionArchiveFilter.hide;
  SessionQuickFilter _quickFilter = SessionQuickFilter.none;
  bool _searching = false;
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final Map<String, bool> _localExpanded = <String, bool>{};

  SessionHomeViewMode get _viewMode => widget.viewMode ?? _localViewMode;

  void _setViewMode(SessionHomeViewMode next) {
    if (widget.onViewModeChanged != null) {
      widget.onViewModeChanged!(next);
    } else {
      setState(() => _localViewMode = next);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        _searchCtrl.clear();
        widget.onSearchChanged?.call('');
      }
    });
    if (_searching) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  Future<void> _openNewSessionSheet() async {
    if (!widget.paired) {
      widget.onPair();
      return;
    }
    final workspaces = widget.app.workspaces;
    if (workspaces.isEmpty) {
      widget.onNewSession();
      return;
    }
    final picked = await pickWorkspaceForNewSession(
      context,
      workspaces: workspaces,
      defaultWorkspaceId: widget.app.defaultNewSessionWorkspaceId,
    );
    if (!mounted || picked == null) return;
    widget.onNewSessionInWorkspace(picked);
  }

  bool _matchesQuickFilter(DrawerSession s) => switch (_quickFilter) {
    SessionQuickFilter.none => true,
    SessionQuickFilter.running =>
      s.dot == SessionDot.ongoing ||
          widget.app.runningOf(s.sid) ||
          widget.app.runningChildrenOf(s.sid) > 0,
    SessionQuickFilter.pending => s.dot == SessionDot.warning,
  };

  (int running, int pending) _counts() {
    var running = 0;
    var pending = 0;
    for (final sec in widget.sections) {
      for (final s in sec.sessions) {
        if (s.dot == SessionDot.ongoing ||
            widget.app.runningOf(s.sid) ||
            widget.app.runningChildrenOf(s.sid) > 0) {
          running++;
        }
        if (s.dot == SessionDot.warning) pending++;
      }
    }
    return (running, pending);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final (runningCount, pendingCount) = _counts();
    final archivedRows = _archiveFilter == SessionArchiveFilter.hide
        ? const <SessionSummary>[]
        : _filteredArchived();
    final filteredSections = <DrawerSection>[
      if (_archiveFilter != SessionArchiveFilter.only)
        for (final sec in widget.sections) _filterSection(sec),
    ];

    return ColoredBox(
      color: c.sidebar,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            SessionHomeTopBar(
              viewMode: _viewMode,
              searching: _searching,
              compact: widget.compactSidebar,
              onViewModeChanged: _setViewMode,
              onToggleSearch: _toggleSearch,
              onOpenFilter: () => unawaited(
                showSessionFilterSheet(
                  context,
                  app: widget.app,
                  viewMode: _viewMode,
                  archiveFilter: _archiveFilter,
                  onViewMode: _setViewMode,
                  onArchiveFilter: (f) => setState(() => _archiveFilter = f),
                ),
              ),
              onNewSession: () => unawaited(_openNewSessionSheet()),
            ),
            if (_searching)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: SessionHomeSearchField(
                  controller: _searchCtrl,
                  focusNode: _searchFocus,
                  onChanged: (v) {
                    setState(() {});
                    widget.onSearchChanged?.call(v);
                  },
                  onClear: () {
                    _searchCtrl.clear();
                    setState(() {});
                    widget.onSearchChanged?.call('');
                  },
                ),
              ),
            SessionHomeHostBar(
              app: widget.app,
              paired: widget.paired,
              runningCount: runningCount,
              pendingCount: pendingCount,
              quickFilter: _quickFilter,
              onTapHost: widget.paired
                  ? widget.onOpenHostSwitcher
                  : widget.onPair,
              onSelectFilter: (f) => setState(
                () => _quickFilter = _quickFilter == f
                    ? SessionQuickFilter.none
                    : f,
              ),
            ),
            Expanded(
              child: LoadMoreOnScroll(
                hasMore: widget.hasMore,
                onLoadMore: widget.onLoadMore,
                child: _buildList(context, filteredSections, archivedRows),
              ),
            ),
          ],
        ),
      ),
    );
  }

  DrawerSection _filterSection(DrawerSection sec) {
    if (_quickFilter == SessionQuickFilter.none) return sec;
    return DrawerSection(
      label: sec.label,
      workspaceId: sec.workspaceId,
      hiddenCount: sec.hiddenCount,
      sessions: [
        for (final s in sec.sessions)
          if (_matchesQuickFilter(s)) s,
      ],
    );
  }

  List<SessionSummary> _filteredArchived() {
    final q = _searchCtrl.text.trim().toLowerCase();
    return [
      for (final s in widget.app.archivedSessions)
        if (q.isEmpty || s.displayTitle.toLowerCase().contains(q)) s,
    ];
  }

  Widget _buildList(
    BuildContext context,
    List<DrawerSection> sections,
    List<SessionSummary> archivedRows,
  ) {
    final pad = widget.compactSidebar
        ? const EdgeInsets.fromLTRB(10, 4, 10, 16)
        : const EdgeInsets.fromLTRB(14, 4, 14, 108);
    // 三个列表都拖动收键盘（ADR-0417）。
    if (!widget.paired) {
      return ListView(
        padding: pad,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [SessionUnpairedPromptCard(onPair: widget.onPair)],
      );
    }

    final hasVisibleActive = sections.any((s) => s.sessions.isNotEmpty);
    if (!hasVisibleActive && archivedRows.isEmpty) {
      return ListView(
        padding: pad,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          SessionEmptyStateCard(
            filtered:
                _quickFilter != SessionQuickFilter.none ||
                _searchCtrl.text.trim().isNotEmpty ||
                _archiveFilter == SessionArchiveFilter.only,
            onClearFilter: () {
              setState(() {
                _quickFilter = SessionQuickFilter.none;
                _archiveFilter = SessionArchiveFilter.hide;
                _searchCtrl.clear();
              });
              widget.onSearchChanged?.call('');
            },
            onNewSession: () => unawaited(_openNewSessionSheet()),
          ),
        ],
      );
    }

    return ListView(
      padding: pad,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (_viewMode == SessionHomeViewMode.grouped) ...[
          for (final sec in sections)
            if (sec.sessions.isNotEmpty || sec.workspaceId != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SessionProjectGroupCard(
                  section: sec,
                  expanded:
                      widget.expandedOf?.call(SessionDrawer.keyOf(sec)) ??
                      _localExpanded[SessionDrawer.keyOf(sec)] ??
                      true,
                  onToggleExpanded: (next) {
                    final key = SessionDrawer.keyOf(sec);
                    if (widget.onExpandedChanged != null) {
                      widget.onExpandedChanged!(key, next);
                    }
                    setState(() => _localExpanded[key] = next);
                  },
                  onTapSession: widget.onOpenSession,
                  onLongPressSession: (s) => unawaited(
                    showSessionActionsSheet(
                      context,
                      session: s,
                      onPin: widget.onPin,
                      onUnpin: widget.onUnpin,
                      onArchive: widget.onArchive,
                    ),
                  ),
                  onNewInWorkspace: sec.workspaceId == null
                      ? null
                      : () => widget.onNewSessionInWorkspace(sec.workspaceId!),
                  onMoreWorkspace: sec.workspaceId == null
                      ? null
                      : () => unawaited(
                          showWorkspaceActionsSheet(
                            context,
                            section: sec,
                            onNewInWorkspace: widget.onNewSessionInWorkspace,
                            onRenameWorkspace: widget.onRenameWorkspace,
                            onArchiveSession: widget.onArchive,
                            onDeleteWorkspace: widget.onDeleteWorkspace,
                          ),
                        ),
                  onRevealMore:
                      sec.hiddenCount > 0 && widget.onRevealMore != null
                      ? () => widget.onRevealMore!(sec)
                      : null,
                ),
              ),
        ] else
          SessionFeedListCard(
            entries: _buildFeedEntries(sections),
            onTapSession: widget.onOpenSession,
            onLongPressSession: (s) => unawaited(
              showSessionActionsSheet(
                context,
                session: s,
                onPin: widget.onPin,
                onUnpin: widget.onUnpin,
                onArchive: widget.onArchive,
              ),
            ),
          ),
        if (archivedRows.isNotEmpty) ...[
          const SizedBox(height: 12),
          SessionArchivedGroupCard(
            rows: archivedRows,
            onUnarchive: (sid) async {
              final ok =
                  await (widget.onUnarchive?.call(sid) ??
                      widget.app.unarchiveSession(sid));
              if (!ok && context.mounted) {
                DshToast.show(context, '取消归档失败', kind: DshToastKind.error);
              }
            },
          ),
        ],
        if (widget.hasMore && widget.onLoadMore != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Center(
              child: TextButton(
                onPressed: widget.onLoadMore,
                child: const Text('加载更多会话'),
              ),
            ),
          ),
      ],
    );
  }

  List<({DrawerSession session, String workspaceLabel})> _buildFeedEntries(
    List<DrawerSection> sections,
  ) {
    final items =
        <({DrawerSession session, String workspaceLabel, int updated})>[];
    for (final sec in sections) {
      for (final s in sec.sessions) {
        items.add((
          session: s,
          workspaceLabel: sec.label,
          updated: widget.app.updatedAtOf(s.sid),
        ));
      }
    }
    items.sort((a, b) => b.updated.compareTo(a.updated));
    return [
      for (final e in items)
        (session: e.session, workspaceLabel: e.workspaceLabel),
    ];
  }
}
