/// 一个 bundle 的详情：包级开关、它带来的插件行、只读原因与卸载。
///
/// bundle 级开关走 `plugin.setBundleEnabled`（回读真值）；行级开关沿用
/// `plugin.setEnabled` + `PluginRow.canToggle`（宿主没给 `patchId` 就禁用）。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../data/app_model.dart';
import '../model/plugins.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import 'dsh_center_notice.dart';
import 'dsh_switch.dart';
import 'plugin_center_widgets.dart';
import 'plugin_detail_page.dart';

class PluginBundleDetailPage extends StatefulWidget {
  const PluginBundleDetailPage({
    super.key,
    required this.app,
    required this.bundleName,
    required this.onRemove,
  });

  final AppModel app;
  final String bundleName;

  /// 列表页的卸载入口：它负责确认与起任务；返回 true 表示已发起并应回列表看进度。
  final Future<bool> Function(PluginBundle bundle) onRemove;

  @override
  State<PluginBundleDetailPage> createState() => _PluginBundleDetailPageState();
}

class _PluginBundleDetailPageState extends State<PluginBundleDetailPage> {
  bool _togglingBundle = false;
  final Set<String> _togglingRows = <String>{};

  @override
  void dispose() {
    DshCenterNotice.dismiss();
    super.dispose();
  }

  void _notify(String message, {bool error = false}) {
    if (message.isEmpty) return;
    DshCenterNotice.show(context, message, error: error);
  }

  Future<void> _toggleBundle(bool enabled) async {
    if (_togglingBundle) return;
    setState(() => _togglingBundle = true);
    final center = widget.app.pluginCenter;
    final outcome = await center.setBundleEnabled(widget.bundleName, enabled);
    if (!mounted) return;
    setState(() => _togglingBundle = false);
    if (outcome == null) {
      _notify(center.lastError ?? '启停失败', error: true);
      return;
    }
    if (outcome.notice.isNotEmpty) {
      _notify(outcome.notice, error: outcome.application == 'failed');
    }
  }

  Future<void> _toggleRow(PluginRow row, bool enabled) async {
    if (_togglingRows.contains(row.entryId)) return;
    setState(() => _togglingRows.add(row.entryId));
    final center = widget.app.pluginCenter;
    final outcome = await center.setPluginEnabled(row.entryId, enabled);
    if (!mounted) return;
    setState(() => _togglingRows.remove(row.entryId));
    if (outcome == null) {
      _notify(center.lastError ?? '启停失败', error: true);
      return;
    }
    if (outcome.notice.isNotEmpty) {
      _notify(outcome.notice, error: outcome.application == 'failed');
    }
  }

  Future<void> _remove(PluginBundle bundle) async {
    final started = await widget.onRemove(bundle);
    if (!mounted || !started) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.app,
      builder: (context, _) {
        final center = widget.app.pluginCenter;
        final bundle = center.bundleByName(widget.bundleName);
        if (bundle == null) {
          return PluginDetailScaffold(
            title: '插件包',
            children: const [
              PluginNotice(
                icon: 'warningTriangle',
                title: '这个包已经不在清单里',
                body: '可能已在电脑侧卸载或改名。返回上游重新读取。',
              ),
            ],
          );
        }
        final liveByEntry = <String, PluginRow>{
          for (final row in center.plugins)
            if (row.entryId.isNotEmpty) row.entryId: row,
        };
        final statusColor = bundle.enabled
            ? context.dshColors.stateSuccess
            : context.dshColors.labelCaption;
        return PluginDetailScaffold(
          title: bundle.displayName,
          children: [
            PluginDetailIntro(
              title: bundle.displayName,
              body: [
                if (bundle.summary.isNotEmpty) bundle.summary,
                if (bundle.name != bundle.displayName) bundle.name,
                if (bundle.version.isNotEmpty) '版本 ${bundle.version}',
              ].join('\n'),
              trailing: PluginStatusPill(
                text: bundle.enabled ? '已启用' : '已停用',
                color: statusColor,
              ),
            ),
            PluginDetailSectionCard(
              title: '包级开关',
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 6, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              bundle.enabled ? '这个包已启用' : '这个包已停用',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: context.dshColors.labelPrimary,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              bundle.canToggle
                                  ? '切换的是这个 bundle 的选择状态，不是其中某一行的 id。'
                                  : bundle.readOnlyHint,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.4,
                                color: context.dshColors.labelSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      DshSwitch(
                        key: ValueKey<String>(
                          'plugin-bundle-detail-switch-${bundle.name}',
                        ),
                        checked: bundle.enabled,
                        label: '启用 ${bundle.displayName}',
                        enabled: bundle.canToggle && !_togglingBundle,
                        onChanged: (next) => unawaited(_toggleBundle(next)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            PluginDetailSectionCard(
              title: '包里的插件行',
              description: '行级开关只在宿主给了可写的 profile 行时可用。',
              children: [
                if (bundle.rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                    child: Text(
                      bundle.enabled ? '这个包没有声明插件行。' : '启用这个包之后，它带来的插件行会出现在这里。',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.dshColors.labelTertiary,
                      ),
                    ),
                  )
                else
                  for (final declared in bundle.rows)
                    if (declared.entryId.isNotEmpty &&
                        liveByEntry[declared.entryId] != null)
                      PluginRowToggle(
                        row: liveByEntry[declared.entryId]!,
                        toggling: _togglingRows.contains(declared.entryId),
                        onToggle: (next) => unawaited(
                          _toggleRow(liveByEntry[declared.entryId]!, next),
                        ),
                      )
                    else
                      _DeclaredRow(declared: declared),
              ],
            ),
            if (bundle.installed)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    key: ValueKey<String>('plugin-remove-${bundle.name}'),
                    onPressed: () => unawaited(_remove(bundle)),
                    icon: DshIcon(
                      'trash',
                      size: 16,
                      color: context.dshColors.stateError,
                    ),
                    label: Text(
                      '卸载',
                      style: TextStyle(
                        fontSize: 13,
                        color: context.dshColors.stateError,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _DeclaredRow extends StatelessWidget {
  const _DeclaredRow({required this.declared});

  final PluginBundleRow declared;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    declared.moduleName.isNotEmpty
                        ? declared.moduleName
                        : declared.rowId,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: c.labelSecondary),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '尚未加载（包未启用或这一行被禁用）',
                    style: TextStyle(fontSize: 11, color: c.labelCaption),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
