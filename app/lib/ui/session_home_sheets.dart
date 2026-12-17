/// 会话首页的交互 Sheet：选项目新建会话、视图/排序/归档筛选、工作区菜单与会话菜单。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../data/app_model.dart';
import '../model/session_order.dart';
import '../model/workspace.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import '../theme/dsh_theme.dart';
import 'dsh_sheet.dart';
import 'session_drawer.dart';

/// 首页视图模式：按工作区分组（「项目」）或按时间流（「动态」）。
enum SessionHomeViewMode { grouped, feed }

/// 归档筛选档位（与 DSH Web `ArchivedFilter` 一致）。
enum SessionArchiveFilter {
  hide('隐藏归档'),
  all('全部会话'),
  only('仅看归档');

  const SessionArchiveFilter(this.label);
  final String label;
}

/// 弹出「选择项目新建会话」Sheet（带搜索 + 最近使用置顶）。
Future<String?> pickWorkspaceForNewSession(
  BuildContext context, {
  required List<WorkspaceGroup> workspaces,
  required String? defaultWorkspaceId,
}) {
  final ordered = [...workspaces];
  if (defaultWorkspaceId != null) {
    ordered.sort((a, b) {
      if (a.workspaceId == defaultWorkspaceId) return -1;
      if (b.workspaceId == defaultWorkspaceId) return 1;
      return 0;
    });
  }
  var query = '';
  return showDshSheet<String>(
    context: context,
    title: '选择项目新建会话',
    body: StatefulBuilder(
      builder: (inner, setInner) {
        final c = inner.dshColors;
        final q = query.trim().toLowerCase();
        final list = [
          for (final w in ordered)
            if (q.isEmpty ||
                w.title.toLowerCase().contains(q) ||
                w.path.toLowerCase().contains(q))
              w,
        ];
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: c.layer2,
                borderRadius: BorderRadius.circular(DshRadius.md),
              ),
              child: Row(
                children: [
                  DshIcon('search', size: 14, color: c.labelCaption),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      onChanged: (v) => setInner(() => query = v),
                      style: TextStyle(fontSize: 13.5, color: c.labelPrimary),
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        hintText: '搜索工作区名称或路径…',
                        hintStyle: TextStyle(
                          fontSize: 13.5,
                          color: c.labelCaption,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            for (final w in list)
              DshPickerRow(
                name: w.title,
                tags: [if (w.workspaceId == defaultWorkspaceId) '最近使用', w.path],
                selected: w.workspaceId == defaultWorkspaceId,
                onTap: () => Navigator.of(inner).pop(w.workspaceId),
              ),
            if (list.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  '没有匹配的工作区',
                  style: TextStyle(fontSize: 13, color: c.labelCaption),
                ),
              ),
          ],
        );
      },
    ),
  );
}

/// 弹出「视图 / 排序 / 归档筛选」Sheet。
Future<void> showSessionFilterSheet(
  BuildContext context, {
  required AppModel app,
  required SessionHomeViewMode viewMode,
  required SessionArchiveFilter archiveFilter,
  required ValueChanged<SessionHomeViewMode> onViewMode,
  required ValueChanged<SessionArchiveFilter> onArchiveFilter,
}) {
  var currentView = viewMode;
  var currentArchive = archiveFilter;
  var currentOrder = app.sessionOrder;
  return showDshSheet<void>(
    context: context,
    title: '视图、排序与归档',
    body: StatefulBuilder(
      builder: (inner, setInner) {
        final c = inner.dshColors;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const _Subhead('分组视图'),
            const SizedBox(height: 6),
            _ChoiceGroup(
              options: const [
                (SessionHomeViewMode.grouped, '按项目分组'),
                (SessionHomeViewMode.feed, '按时间动态'),
              ],
              selected: currentView,
              onSelected: (mode) {
                currentView = mode;
                onViewMode(mode);
                setInner(() {});
              },
            ),
            const SizedBox(height: 14),
            const _Subhead('会话排序'),
            const SizedBox(height: 6),
            _ChoiceGroup(
              options: const [
                (SessionOrder.updated, '最近更新'),
                (SessionOrder.manual, '手动排序'),
              ],
              selected: currentOrder,
              onSelected: (order) {
                currentOrder = order;
                unawaited(app.devicePrefs.setSessionOrder(order));
                setInner(() {});
              },
            ),
            const SizedBox(height: 14),
            const _Subhead('归档筛选'),
            const SizedBox(height: 6),
            _ChoiceGroup(
              options: [
                for (final f in SessionArchiveFilter.values) (f, f.label),
              ],
              selected: currentArchive,
              onSelected: (f) {
                currentArchive = f;
                if (f != SessionArchiveFilter.hide && app.hasMoreSessions) {
                  unawaited(app.ensureFullSessionRows());
                }
                onArchiveFilter(f);
                setInner(() {});
              },
            ),
            if (currentArchive != SessionArchiveFilter.hide) ...[
              const SizedBox(height: 8),
              Text(
                '已归档会话无法直接打开，可点击行尾「取消归档」恢复原位。',
                style: TextStyle(fontSize: 12, color: c.labelCaption),
              ),
            ],
          ],
        );
      },
    ),
  );
}

/// 弹出工作区组头 `···` 菜单。
Future<void> showWorkspaceActionsSheet(
  BuildContext context, {
  required DrawerSection section,
  required ValueChanged<String> onNewInWorkspace,
  Future<bool> Function(String workspaceId, String title)? onRenameWorkspace,
  ValueChanged<DrawerSession>? onArchiveSession,
  Future<bool> Function(String workspaceId)? onDeleteWorkspace,
}) {
  final wsId = section.workspaceId;
  if (wsId == null) return Future.value();
  final c = context.dshColors;
  return showDshSheet<void>(
    context: context,
    title: section.label,
    body: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: DshIcon('plus', size: 18, color: c.accentBlue),
          title: const Text('在此项目新建会话'),
          onTap: () {
            Navigator.of(context).pop();
            onNewInWorkspace(wsId);
          },
        ),
        if (onRenameWorkspace != null)
          ListTile(
            leading: DshIcon('edit', size: 18, color: c.labelSecondary),
            title: const Text('重命名项目'),
            onTap: () {
              Navigator.of(context).pop();
              unawaited(
                _promptRename(
                  context,
                  current: section.label,
                  onSubmit: (title) => onRenameWorkspace(wsId, title),
                ),
              );
            },
          ),
        if (onArchiveSession != null && section.sessions.isNotEmpty)
          ListTile(
            leading: DshIcon('archive', size: 18, color: c.labelSecondary),
            title: Text('归档本组 ${section.sessions.length} 条会话'),
            onTap: () {
              Navigator.of(context).pop();
              for (final s in section.sessions) {
                if (!s.isBlank) onArchiveSession(s);
              }
            },
          ),
        if (onDeleteWorkspace != null)
          ListTile(
            leading: DshIcon('trash', size: 18, color: c.error),
            title: Text('移除项目', style: TextStyle(color: c.error)),
            onTap: () {
              Navigator.of(context).pop();
              unawaited(
                _confirmDelete(
                  context,
                  label: section.label,
                  onConfirm: () => onDeleteWorkspace(wsId),
                ),
              );
            },
          ),
      ],
    ),
  );
}

/// 弹出单条会话长按动作 Sheet。
Future<void> showSessionActionsSheet(
  BuildContext context, {
  required DrawerSession session,
  ValueChanged<DrawerSession>? onPin,
  ValueChanged<DrawerSession>? onUnpin,
  ValueChanged<DrawerSession>? onArchive,
}) {
  final c = context.dshColors;
  return showDshSheet<void>(
    context: context,
    title: session.title,
    body: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onPin != null && !session.isPinned)
          ListTile(
            leading: DshIcon('pin', size: 18, color: c.labelSecondary),
            title: const Text('置顶会话'),
            onTap: () {
              Navigator.of(context).pop();
              onPin(session);
            },
          ),
        if (onUnpin != null && session.isPinned)
          ListTile(
            leading: DshIcon('pinFill', size: 18, color: c.accentBlue),
            title: const Text('取消置顶'),
            onTap: () {
              Navigator.of(context).pop();
              onUnpin(session);
            },
          ),
        if (onArchive != null)
          ListTile(
            leading: DshIcon('archive', size: 18, color: c.labelSecondary),
            title: const Text('归档会话'),
            onTap: () {
              Navigator.of(context).pop();
              onArchive(session);
            },
          ),
      ],
    ),
  );
}

Future<void> _promptRename(
  BuildContext context, {
  required String current,
  required Future<bool> Function(String title) onSubmit,
}) async {
  final ctrl = TextEditingController(text: current);
  final next = await showDshSheet<String>(
    context: context,
    title: '重命名项目',
    body: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入新的项目名称'),
          onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
        ),
        const SizedBox(height: 12),
        DshSheetAction(
          label: '保存名称',
          filled: true,
          onPressed: () => Navigator.of(context).pop(ctrl.text.trim()),
        ),
      ],
    ),
  );
  ctrl.dispose();
  if (next == null || next.isEmpty || next == current) return;
  await onSubmit(next);
}

Future<void> _confirmDelete(
  BuildContext context, {
  required String label,
  required Future<bool> Function() onConfirm,
}) async {
  final confirmed = await showDshSheet<bool>(
    context: context,
    title: '移除项目「$label」？',
    body: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '只会从 DSH 工作区清单中移除项目分组，不会删除电脑硬盘上的代码文件。',
          style: TextStyle(
            fontSize: 13.5,
            color: context.dshColors.labelSecondary,
          ),
        ),
        const SizedBox(height: 14),
        DshSheetAction(
          label: '确认移除',
          filled: true,
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    ),
  );
  if (confirmed == true) await onConfirm();
}

class _Subhead extends StatelessWidget {
  const _Subhead(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Text(
    label,
    style: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: context.dshColors.labelCaption,
    ),
  );
}

class _ChoiceGroup<T> extends StatelessWidget {
  const _ChoiceGroup({
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (val, label) in options)
          ChoiceChip(
            label: Text(label),
            selected: val == selected,
            selectedColor: c.brandSoft,
            backgroundColor: c.layer2,
            side: BorderSide(
              color: val == selected ? c.accentBlue : c.borderL2,
              width: 0.8,
            ),
            labelStyle: TextStyle(
              fontSize: 13,
              fontWeight: val == selected ? FontWeight.w600 : FontWeight.w500,
              color: val == selected ? c.brandInk : c.labelSecondary,
            ),
            onSelected: (_) => onSelected(val),
          ),
      ],
    );
  }
}
