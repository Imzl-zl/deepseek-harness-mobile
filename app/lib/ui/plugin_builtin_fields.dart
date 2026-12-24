/// 内置配置详情里的两类大控件：字段头（标签 / 已覆盖 / 恢复默认）与授权模型行。
///
/// 拆出来是尺寸棘轮逼出来的：详情页状态与保存逻辑留在 `plugin_builtin_detail_page.dart`，
/// 这两个含较多版式的控件单独成文件，不是新的一层抽象。
library;

import 'package:flutter/material.dart';

import '../model/builtin_config.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import '../theme/dsh_theme.dart';
import 'plugin_center_widgets.dart';

class BuiltinFieldHeader extends StatelessWidget {
  const BuiltinFieldHeader({
    super.key,
    required this.field,
    required this.onReset,
  });

  final BuiltinConfigField field;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Row(
      children: [
        Expanded(
          child: Text(
            field.label,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: c.labelPrimary,
            ),
          ),
        ),
        if (field.overridden) ...[
          PluginStatusPill(text: '已覆盖', color: c.stateWarn),
          const SizedBox(width: 4),
        ],
        if (onReset != null)
          TextButton(
            key: ValueKey<String>('builtin-reset-${field.path.join('-')}'),
            onPressed: onReset,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(44, 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('恢复默认'),
          ),
      ],
    );
  }
}

class BuiltinRoutesField extends StatelessWidget {
  const BuiltinRoutesField({
    super.key,
    required this.field,
    required this.routes,
    required this.enabled,
    required this.onTap,
    required this.onReset,
  });

  final BuiltinConfigField field;
  final List<ModelRoute> routes;
  final bool enabled;
  final VoidCallback onTap;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final summary = routes.isEmpty
        ? '未选择模型'
        : routes.map((route) => route.model).join('、');
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BuiltinFieldHeader(field: field, onReset: onReset),
          if (field.help.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                field.help,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: c.labelSecondary,
                ),
              ),
            ),
          const SizedBox(height: 8),
          Semantics(
            button: true,
            label: '${field.label}：已授权 ${routes.length} 个',
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey<String>('builtin-models-${field.key}'),
                onTap: enabled ? onTap : null,
                borderRadius: BorderRadius.circular(DshRadius.md),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 46),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: c.bgBase,
                    borderRadius: BorderRadius.circular(DshRadius.md),
                    border: Border.all(color: c.borderL3, width: 0.7),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '已授权 ${routes.length} 个 · $summary',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: c.labelPrimary,
                          ),
                        ),
                      ),
                      DshIcon('chevronRight', size: 15, color: c.labelCaption),
                    ],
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
