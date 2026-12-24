/// 插件中心的统一详情页骨架：返回 + 标题（至多两个动作）→ 说明 → 分组字段 → 底部保存条。
///
/// 内置配置详情与 bundle 详情共用这一副骨架（ADR-0415）；具体的字段渲染在
/// `plugin_builtin_detail_page.dart` 与 `plugin_bundle_detail_page.dart`。
library;

import 'package:flutter/material.dart';

import '../theme/dsh_colors.dart';
import '../theme/dsh_theme.dart';
import 'dsh_app_bar.dart';

class PluginDetailScaffold extends StatelessWidget {
  const PluginDetailScaffold({
    super.key,
    required this.title,
    required this.children,
    this.actions = const <Widget>[],
    this.bottomBar,
  }) : assert(actions.length <= 2, '详情页顶部至多两个动作');

  final String title;
  final List<Widget> children;
  final List<Widget> actions;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Scaffold(
      backgroundColor: c.bgBase,
      appBar: AppBar(
        backgroundColor: c.sidebar,
        foregroundColor: c.labelPrimary,
        leading: DshAppBarButton(
          icon: 'chevronLeft',
          tooltip: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w500,
            color: c.labelPrimary,
          ),
        ),
        actions: actions,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: children,
      ),
      bottomNavigationBar: bottomBar,
    );
  }
}

/// 详情里的一张分组字段卡。
class PluginDetailSectionCard extends StatelessWidget {
  const PluginDetailSectionCard({
    super.key,
    required this.title,
    required this.children,
    this.description,
  });

  final String title;
  final String? description;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: c.layer1,
        borderRadius: BorderRadius.circular(DshRadius.lg),
        border: Border.all(color: c.borderL2, width: 0.7),
        boxShadow: c.cardShadows,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: c.labelPrimary,
                  ),
                ),
                if (description != null && description!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      description!,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.45,
                        color: c.labelSecondary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 0.5,
                indent: 14,
                endIndent: 14,
                color: c.borderL1,
              ),
            children[i],
          ],
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

/// 详情顶部说明卡（标题 / 摘要 / 元信息）。
class PluginDetailIntro extends StatelessWidget {
  const PluginDetailIntro({
    super.key,
    required this.title,
    required this.body,
    this.trailing,
  });

  final String title;
  final String body;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: c.layer1,
        borderRadius: BorderRadius.circular(DshRadius.lg),
        border: Border.all(color: c.borderL2, width: 0.7),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: c.labelPrimary,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          if (body.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                body,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: c.labelSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 底部保存条：左弱右强，始终在屏幕下方（字段滚动不把它带走）。
class PluginDetailBottomBar extends StatelessWidget {
  const PluginDetailBottomBar({
    super.key,
    required this.leading,
    required this.trailing,
  });

  final Widget leading;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: BoxDecoration(
          color: c.layer1,
          border: Border(top: BorderSide(color: c.borderL2, width: 0.7)),
        ),
        child: Row(
          children: [
            Expanded(child: leading),
            const SizedBox(width: 10),
            Expanded(flex: 2, child: trailing),
          ],
        ),
      ),
    );
  }
}

/// 详情页底部主按钮（44dp 高，Crisp Ocean 主色）。
class PluginPrimaryButton extends StatelessWidget {
  const PluginPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return SizedBox(
      height: 44,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: c.accentBlue,
          foregroundColor: c.onAccent,
          disabledBackgroundColor: c.layer3,
          disabledForegroundColor: c.labelCaption,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(DshRadius.md),
          ),
        ),
        child: Text(label),
      ),
    );
  }
}

/// 详情页底部次按钮（44dp 高）。
class PluginSecondaryButton extends StatelessWidget {
  const PluginSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return SizedBox(
      height: 44,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: c.labelPrimary,
          side: BorderSide(color: c.borderL3, width: 0.7),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(DshRadius.md),
          ),
        ),
        child: Text(label),
      ),
    );
  }
}

/// 详情里的红字提示（保存失败 / 冲突原话）。
class PluginInlineError extends StatelessWidget {
  const PluginInlineError({super.key, required this.message, this.action});

  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: c.stateErrorSoft,
        borderRadius: BorderRadius.circular(DshRadius.md),
        border: Border.all(color: c.stateError.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12, height: 1.4, color: c.stateError),
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}
