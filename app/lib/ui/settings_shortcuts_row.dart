/// 设置页顶部三联捷径卡：用量统计 / 插件管理 / 已归档（Crisp Ocean Craft 卡片规范）。
library;

import 'package:flutter/material.dart';

import '../data/app_model.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import '../theme/dsh_type.dart';

/// 设置页「用量统计 / 插件管理 / 已归档」三联捷径卡。
class SettingsShortcutsRow extends StatelessWidget {
  const SettingsShortcutsRow({
    super.key,
    required this.app,
    this.onOpenUsage,
    this.onOpenPlugins,
    this.onOpenArchive,
  });

  final AppModel app;
  final VoidCallback? onOpenUsage;
  final VoidCallback? onOpenPlugins;
  final VoidCallback? onOpenArchive;

  @override
  Widget build(BuildContext context) {
    if (onOpenUsage == null && onOpenPlugins == null && onOpenArchive == null) {
      return const SizedBox.shrink();
    }
    final usageVal = app.usageSummary?.totalLabel ?? '查看';
    final enabledPlugins = app.plugins.where((p) => p.enabled).length;
    final pluginVal = app.pluginsLoaded ? '$enabledPlugins 已启' : '管理';
    final archivedCount = app.archivedSids.length;
    final archiveVal = archivedCount > 0 ? '$archivedCount 条' : '查看';

    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 12),
      child: Row(
        children: [
          if (onOpenUsage != null)
            Expanded(
              child: _ShortcutCard(
                icon: 'gauge',
                title: '用量统计',
                value: usageVal,
                highlight: true,
                onTap: onOpenUsage!,
              ),
            ),
          if (onOpenUsage != null && onOpenPlugins != null)
            const SizedBox(width: 8),
          if (onOpenPlugins != null)
            Expanded(
              child: _ShortcutCard(
                icon: 'cordisPlugin',
                title: '插件管理',
                value: pluginVal,
                onTap: onOpenPlugins!,
              ),
            ),
          if (onOpenArchive != null &&
              (onOpenUsage != null || onOpenPlugins != null))
            const SizedBox(width: 8),
          if (onOpenArchive != null)
            Expanded(
              child: _ShortcutCard(
                icon: 'archive',
                title: '已归档',
                value: archiveVal,
                onTap: onOpenArchive!,
              ),
            ),
        ],
      ),
    );
  }
}

class _ShortcutCard extends StatelessWidget {
  const _ShortcutCard({
    required this.icon,
    required this.title,
    required this.value,
    required this.onTap,
    this.highlight = false,
  });

  final String icon;
  final String title;
  final String value;
  final VoidCallback onTap;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Material(
      color: c.layer1,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.borderL2, width: 0.7),
            boxShadow: c.cardShadows,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  DshIcon(
                    icon,
                    size: 13,
                    color: highlight ? c.accentBlue : c.labelCaption,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: c.labelCaption),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: highlight ? c.accentBlue : c.labelPrimary,
                        fontFeatures: DshType.tabularFigures,
                      ),
                    ),
                  ),
                  DshIcon('chevronRight', size: 12, color: c.labelCaption),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 设置页圆角分组白卡（参考 iOS Liquid Glass 浅/深分组列表规范）。
class SettingsGroupCard extends StatelessWidget {
  const SettingsGroupCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      decoration: BoxDecoration(
        color: c.layer1,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.borderL1, width: 0.7),
        boxShadow: c.cardShadows,
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 0.5,
                  thickness: 0.5,
                  indent: 44,
                  endIndent: 16,
                  color: c.borderL1,
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}
