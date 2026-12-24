/// 插件中心（列表 / 详情 / 任务卡）共用的 Crisp Ocean Craft 控件。
///
/// 这一层只负责形状与命中区：**行主体与开关是两个兄弟节点**（ADR-0415 的原型结论），
/// 不把一个按钮嵌进另一个按钮。所有图标都走 [DshIcon]（图标集不允许 Unicode 字形）。
library;

import 'package:flutter/material.dart';

import '../model/plugins.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import '../theme/dsh_theme.dart';
import 'dsh_switch.dart';

/// 一段的标题（可带右侧计数）。
class PluginSectionHeader extends StatelessWidget {
  const PluginSectionHeader({super.key, required this.title, this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: c.labelSecondary,
              ),
            ),
          ),
          if (trailing != null)
            Text(
              trailing!,
              style: TextStyle(fontSize: 11.5, color: c.labelCaption),
            ),
        ],
      ),
    );
  }
}

/// 一张插件卡（与设置页分组同一种表面）。
class PluginCard extends StatelessWidget {
  const PluginCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: c.layer1,
        borderRadius: BorderRadius.circular(DshRadius.lg),
        border: Border.all(color: c.borderL2, width: 0.7),
        boxShadow: c.cardShadows,
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}

/// 状态胶囊（已启用 / 已停用 / 未安装 / 已覆盖）。
class PluginStatusPill extends StatelessWidget {
  const PluginStatusPill({super.key, required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(DshRadius.xs),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: color,
        ),
      ),
    );
  }
}

/// 圆角图标砖（内置配置 / 包列表的左桩）。
class PluginIconTile extends StatelessWidget {
  const PluginIconTile({super.key, required this.icon, this.color});

  final String icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: c.brandSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Center(
        child: DshIcon(icon, size: 17, color: color ?? c.accentBlue),
      ),
    );
  }
}

/// 可导航的一行：整行主体是按钮（打开详情），右侧没有开关。
class PluginNavRow extends StatelessWidget {
  const PluginNavRow({
    super.key,
    required this.title,
    required this.onTap,
    this.icon = 'settings',
    this.subtitle = '',
    this.trailing,
  });

  final String title;
  final String subtitle;
  final String icon;
  final String? trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Semantics(
      button: true,
      label: '打开$title',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 60),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 6, 8),
              child: Row(
                children: [
                  PluginIconTile(icon: icon),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: c.labelPrimary,
                          ),
                        ),
                        if (subtitle.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              subtitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.35,
                                color: c.labelSecondary,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      trailing!,
                      style: TextStyle(fontSize: 11.5, color: c.labelCaption),
                    ),
                  ],
                  const SizedBox(width: 4),
                  DshIcon('chevronRight', size: 15, color: c.labelCaption),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 一个包的列表行：**主体打开详情**，右侧 [DshSwitch] 是另一个命中区。
///
/// 两个点击区是 `Row` 的兄弟节点（不是嵌套），所以不会出现点开关顺带进详情。
/// 开关热区由 [DshSwitch] 保证为 44 高；行主体最小高 60。
class PluginBundleTile extends StatelessWidget {
  const PluginBundleTile({
    super.key,
    required this.bundle,
    required this.onOpen,
    required this.onToggle,
    this.toggling = false,
    this.icon = 'cordisPlugin',
  });

  final PluginBundle bundle;
  final VoidCallback onOpen;
  final ValueChanged<bool> onToggle;
  final bool toggling;
  final String icon;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final (status, color) = bundle.enabled
        ? ('已启用', c.stateSuccess)
        : ('已停用', c.labelCaption);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Semantics(
            button: true,
            label: '打开 ${bundle.displayName} 详情',
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey<String>('plugin-bundle-open-${bundle.name}'),
                onTap: onOpen,
                borderRadius: BorderRadius.circular(12),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 60),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 2, 8),
                    child: Row(
                      children: [
                        PluginIconTile(icon: icon),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      bundle.displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: c.labelPrimary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  PluginStatusPill(text: status, color: color),
                                ],
                              ),
                              if (bundle.summary.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text(
                                    bundle.summary,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      height: 1.35,
                                      color: c.labelSecondary,
                                    ),
                                  ),
                                )
                              else if (bundle.name != bundle.displayName)
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text(
                                    bundle.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: c.labelCaption,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        DshSwitch(
          key: ValueKey<String>('plugin-bundle-switch-${bundle.name}'),
          checked: bundle.enabled,
          label: '启用 ${bundle.displayName}',
          enabled: bundle.canToggle && !toggling,
          onChanged: onToggle,
        ),
        const SizedBox(width: 2),
      ],
    );
  }
}

/// 一个插件行的状态 + 开关（详情页里的行级启停 / 无包归属的孤儿行）。
class PluginRowToggle extends StatelessWidget {
  const PluginRowToggle({
    super.key,
    required this.row,
    required this.onToggle,
    this.toggling = false,
  });

  final PluginRow row;
  final ValueChanged<bool> onToggle;
  final bool toggling;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 0, 8),
        child: Row(
          children: [
            _PhaseDot(phase: row.fiberPhase, enabled: row.enabled),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    row.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, color: c.labelPrimary),
                  ),
                  if (row.moduleName.isNotEmpty &&
                      row.moduleName != row.displayName)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        row.moduleName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: c.labelCaption),
                      ),
                    ),
                  if (!row.canToggle && row.readOnlyHint.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        row.readOnlyHint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: c.labelTertiary),
                      ),
                    ),
                ],
              ),
            ),
            DshSwitch(
              key: ValueKey<String>('plugin-switch-${row.entryId}'),
              checked: row.enabled,
              label: row.displayName,
              enabled: row.canToggle && !toggling,
              onChanged: onToggle,
            ),
          ],
        ),
      ),
    );
  }
}

class _PhaseDot extends StatelessWidget {
  const _PhaseDot({required this.phase, required this.enabled});

  final String phase;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final color = !enabled
        ? c.stateIdle
        : switch (phase) {
            'active' => c.stateSuccess,
            'failed' => c.stateError,
            'pending' || 'loading' || 'unloading' => c.stateWarn,
            _ => c.stateIdle,
          };
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// 一句话 + 可选动作（加载 / 空 / 读失败 / 老连接器）。
class PluginNotice extends StatelessWidget {
  const PluginNotice({
    super.key,
    required this.icon,
    required this.title,
    this.body,
    this.color,
    this.action,
    this.loading = false,
  });

  final String icon;
  final String title;
  final String? body;
  final Color? color;
  final Widget? action;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final body = this.body;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: BoxDecoration(
        color: c.layer1,
        borderRadius: BorderRadius.circular(DshRadius.lg),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: loading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : DshIcon(icon, size: 18, color: color ?? c.labelSecondary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(fontSize: 13.5, color: c.labelPrimary),
                ),
                if (body != null && body.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      body,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.45,
                        color: c.labelSecondary,
                      ),
                    ),
                  ),
                if (action != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: action,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 一次安装/卸载的进度卡：一句话结论 + 阶段 + pnpm 输出尾部（可滚动）。
class PluginJobCard extends StatelessWidget {
  const PluginJobCard({
    super.key,
    required this.job,
    required this.onCancel,
    required this.onDismiss,
  });

  final PluginJob job;
  final VoidCallback? onCancel;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final log = job.log.join('\n');
    return Container(
      key: const ValueKey<String>('plugin-job'),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: c.layer2,
        borderRadius: BorderRadius.circular(DshRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (job.running) ...[
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  job.headline,
                  style: TextStyle(fontSize: 12.5, color: c.labelPrimary),
                ),
              ),
              if (job.running && onCancel != null)
                TextButton(onPressed: onCancel, child: const Text('取消'))
              else
                TextButton(onPressed: onDismiss, child: const Text('关闭')),
            ],
          ),
          if (job.bundle.isNotEmpty)
            Text(
              '${job.bundle}${job.version.isEmpty ? '' : ' v${job.version}'}',
              style: TextStyle(fontSize: 11, color: c.labelCaption),
            ),
          if (log.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              constraints: const BoxConstraints(maxHeight: 140),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: c.bgBase,
                borderRadius: BorderRadius.circular(DshRadius.sm),
              ),
              child: SingleChildScrollView(
                child: Text(
                  log,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10.5,
                    height: 15 / 10.5,
                    color: c.labelSecondary,
                  ),
                ),
              ),
            ),
            if (job.logTruncated)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '只显示输出的最后一段（完整日志在电脑上）。',
                  style: TextStyle(fontSize: 10.5, color: c.labelCaption),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
