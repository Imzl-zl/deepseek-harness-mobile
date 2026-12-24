/// 官方内置配置的统一详情页：Agent 循环 / 终端 / 子智能体的 registry 字段。
///
/// 字段种类只有 `number` / `boolean` / `modelRoute` / `modelRouteList` 四档；
/// 没有 schema 猜字段。写入走 `plugin.saveBuiltinConfig`（带 `expectedRevision`），
/// 失败与冲突原文显示，不翻译。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/app_model.dart';
import '../model/builtin_config.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import '../theme/dsh_theme.dart';
import 'dsh_switch.dart';
import 'plugin_builtin_fields.dart';
import 'plugin_center_widgets.dart';
import 'plugin_detail_page.dart';
import 'plugin_model_picker.dart';

class PluginBuiltinDetailPage extends StatefulWidget {
  const PluginBuiltinDetailPage({
    super.key,
    required this.app,
    required this.groupId,
    required this.title,
  });

  final AppModel app;
  final String groupId;
  final String title;

  @override
  State<PluginBuiltinDetailPage> createState() =>
      _PluginBuiltinDetailPageState();
}

class _PluginBuiltinDetailPageState extends State<PluginBuiltinDetailPage> {
  bool _saving = false;
  bool _dirty = false;
  String? _error;

  final Map<String, String> _numberEdits = <String, String>{};
  final Map<String, bool> _boolEdits = <String, bool>{};
  final Map<String, ModelRoute?> _routeEdits = <String, ModelRoute?>{};
  final Map<String, List<ModelRoute>> _listEdits = <String, List<ModelRoute>>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.app.pluginCenter.refreshBuiltinConfigs());
    });
  }

  String _keyOf(String sectionId, String fieldKey) => '$sectionId/$fieldKey';

  String _numberText(BuiltinConfigSection section, BuiltinConfigField field) {
    return _numberEdits[_keyOf(section.id, field.key)] ??
        configNumberText(field.value);
  }

  bool _boolValue(BuiltinConfigSection section, BuiltinConfigField field) {
    return _boolEdits[_keyOf(section.id, field.key)] ?? field.booleanValue;
  }

  ModelRoute? _routeValue(
    BuiltinConfigSection section,
    BuiltinConfigField field,
  ) {
    final key = _keyOf(section.id, field.key);
    return _routeEdits.containsKey(key) ? _routeEdits[key] : field.modelRoute;
  }

  List<ModelRoute> _listValue(
    BuiltinConfigSection section,
    BuiltinConfigField field,
  ) {
    return _listEdits[_keyOf(section.id, field.key)] ?? field.modelRoutes;
  }

  bool get _hasEdits =>
      _numberEdits.isNotEmpty ||
      _boolEdits.isNotEmpty ||
      _routeEdits.isNotEmpty ||
      _listEdits.isNotEmpty;

  void _clearFieldEdits(String sectionId, String fieldKey) {
    final key = _keyOf(sectionId, fieldKey);
    _numberEdits.remove(key);
    _boolEdits.remove(key);
    _routeEdits.remove(key);
    _listEdits.remove(key);
  }

  void _clearAllEdits() {
    _numberEdits.clear();
    _boolEdits.clear();
    _routeEdits.clear();
    _listEdits.clear();
    _dirty = false;
  }

  void _discardEdits() {
    setState(() {
      _clearAllEdits();
      _error = null;
    });
  }

  List<BuiltinConfigOp>? _opsFor(BuiltinConfigSection section) {
    final ops = <BuiltinConfigOp>[];
    for (final field in section.fields) {
      final key = _keyOf(section.id, field.key);
      switch (field.kind) {
        case BuiltinFieldKind.number:
          if (!_numberEdits.containsKey(key)) continue;
          final parsed = num.tryParse(_numberEdits[key]!.trim());
          if (parsed == null || parsed.isNaN) {
            _error = '${field.label}：请输入数字';
            return null;
          }
          if (field.step == 1 && parsed % 1 != 0) {
            _error = '${field.label}：请输入整数';
            return null;
          }
          if (field.min != null && parsed < field.min!) {
            _error = '${field.label}：不能小于 ${configNumberText(field.min)}';
            return null;
          }
          if (field.max != null && parsed > field.max!) {
            _error = '${field.label}：不能大于 ${configNumberText(field.max)}';
            return null;
          }
          if (field.numericValue == parsed) continue;
          ops.add(BuiltinConfigOp.set(path: field.path, value: parsed));
        case BuiltinFieldKind.boolean:
          if (!_boolEdits.containsKey(key)) continue;
          final next = _boolEdits[key]!;
          if (next == field.booleanValue) continue;
          ops.add(BuiltinConfigOp.set(path: field.path, value: next));
        case BuiltinFieldKind.modelRoute:
          if (!_routeEdits.containsKey(key)) continue;
          final next = _routeEdits[key];
          if (_sameRoute(next, field.modelRoute)) continue;
          ops.add(
            next == null
                ? BuiltinConfigOp.reset(path: field.path)
                : BuiltinConfigOp.set(path: field.path, value: next.toWire()),
          );
        case BuiltinFieldKind.modelRouteList:
          if (!_listEdits.containsKey(key)) continue;
          final next = _listEdits[key]!;
          if (_sameRoutes(next, field.modelRoutes)) continue;
          ops.add(
            BuiltinConfigOp.set(
              path: field.path,
              value: [for (final route in next) route.toWire()],
            ),
          );
      }
    }
    final enabled = section.fields
        .where(
          (field) =>
              field.kind == BuiltinFieldKind.boolean && field.key == 'enabled',
        )
        .firstOrNull;
    final allowed = section.fields
        .where(
          (field) =>
              field.kind == BuiltinFieldKind.modelRouteList &&
              field.key == 'allowedModels',
        )
        .firstOrNull;
    if (enabled != null && allowed != null) {
      if (_boolValue(section, enabled) &&
          _listValue(section, allowed).isEmpty) {
        _error = '开启前请至少选择一个模型';
        return null;
      }
    }
    return ops;
  }

  Future<void> _saveAll() async {
    if (_saving) return;
    final center = widget.app.pluginCenter;
    final group = center.groupById(widget.groupId);
    if (group == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final plan =
        <({String sectionId, int revision, List<BuiltinConfigOp> ops})>[];
    for (final section in group.sections) {
      final ops = _opsFor(section);
      if (ops == null) {
        setState(() => _saving = false);
        return;
      }
      if (ops.isNotEmpty) {
        plan.add((sectionId: section.id, revision: section.revision, ops: ops));
      }
    }
    if (plan.isEmpty) {
      setState(() => _saving = false);
      return;
    }
    for (final step in plan) {
      final saved = await center.saveBuiltinConfig(
        groupId: widget.groupId,
        sectionId: step.sectionId,
        ops: step.ops,
        expectedRevision: step.revision,
      );
      if (!mounted) return;
      if (saved == null) {
        setState(() {
          _saving = false;
          _error = center.lastError ?? '保存失败';
          if (center.lastConflict) _clearAllEdits();
          _dirty = _hasEdits;
        });
        return;
      }
    }
    setState(() {
      _saving = false;
      _clearAllEdits();
    });
  }

  Future<void> _resetField(
    BuiltinConfigSection section,
    BuiltinConfigField field,
  ) async {
    if (_saving) return;
    final center = widget.app.pluginCenter;
    setState(() {
      _saving = true;
      _error = null;
    });
    final saved = await center.saveBuiltinConfig(
      groupId: widget.groupId,
      sectionId: section.id,
      ops: [BuiltinConfigOp.reset(path: field.path)],
      expectedRevision: section.revision,
    );
    if (!mounted) return;
    if (saved == null) {
      setState(() {
        _saving = false;
        _error = center.lastError ?? '重置失败';
      });
      return;
    }
    setState(() {
      _clearFieldEdits(section.id, field.key);
      _saving = false;
      _dirty = _hasEdits;
    });
  }

  Future<void> _pickDefaultModel(
    BuiltinConfigSection section,
    BuiltinConfigField field,
  ) async {
    final picked = await Navigator.of(context).push<ModelRoutePick>(
      MaterialPageRoute<ModelRoutePick>(
        builder: (_) => PluginDefaultModelPage(
          app: widget.app,
          selected: _routeValue(section, field),
        ),
      ),
    );
    if (!mounted || picked == null) return;
    setState(() {
      _routeEdits[_keyOf(section.id, field.key)] = picked.route;
      _dirty = true;
      _error = null;
    });
  }

  Future<void> _pickAllowedModels(
    BuiltinConfigSection section,
    BuiltinConfigField field,
  ) async {
    final picked = await Navigator.of(context).push<List<ModelRoute>>(
      MaterialPageRoute<List<ModelRoute>>(
        builder: (_) => PluginAllowedModelsPage(
          app: widget.app,
          initial: _listValue(section, field),
        ),
      ),
    );
    if (!mounted || picked == null) return;
    setState(() {
      _listEdits[_keyOf(section.id, field.key)] = picked;
      _dirty = true;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.app,
      builder: (context, _) {
        final center = widget.app.pluginCenter;
        final group = center.groupById(widget.groupId);
        if (group == null) {
          return PluginDetailScaffold(
            title: widget.title,
            children: [
              if (center.builtinLoading)
                const PluginNotice(
                  icon: 'pluginPinwheel',
                  title: '正在读取官方配置…',
                  loading: true,
                )
              else
                PluginNotice(
                  icon: 'warningTriangle',
                  title: '这份官方配置当前不可用',
                  body: center.builtinFailure ?? '电脑侧没有返回这个配置组。',
                  color: context.dshColors.stateError,
                  action: TextButton(
                    onPressed: () => unawaited(center.refreshBuiltinConfigs()),
                    child: const Text('重试'),
                  ),
                ),
            ],
          );
        }
        final message = _error ?? center.builtinFailure;
        return PluginDetailScaffold(
          title: group.title,
          bottomBar: PluginDetailBottomBar(
            leading: PluginSecondaryButton(
              key: const ValueKey<String>('builtin-discard'),
              label: '放弃修改',
              onPressed: _dirty && !_saving ? _discardEdits : null,
            ),
            trailing: PluginPrimaryButton(
              key: const ValueKey<String>('builtin-save'),
              label: _saving ? '保存中…' : '保存',
              onPressed: _saving ? null : _saveAll,
            ),
          ),
          children: [
            PluginDetailIntro(title: group.title, body: group.summary),
            if (_dirty && !_saving)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Text(
                  '有未保存的更改',
                  style: TextStyle(
                    fontSize: 12,
                    color: context.dshColors.accentBlue,
                  ),
                ),
              ),
            if (message != null && message.isNotEmpty)
              PluginInlineError(
                message: message,
                action: TextButton(
                  key: const ValueKey<String>('builtin-reload'),
                  onPressed: () {
                    _discardEdits();
                    unawaited(center.refreshBuiltinConfigs());
                  },
                  child: const Text('重新读取'),
                ),
              ),
            for (final section in group.sections)
              PluginDetailSectionCard(
                title: section.title,
                description: section.description,
                children: [
                  for (final field in section.fields)
                    _fieldWidget(section, field),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _fieldWidget(BuiltinConfigSection section, BuiltinConfigField field) {
    final overriddenReset = field.overridden
        ? () => unawaited(_resetField(section, field))
        : null;
    switch (field.kind) {
      case BuiltinFieldKind.number:
        return _BuiltinNumberField(
          sectionId: section.id,
          field: field,
          text: _numberText(section, field),
          revision: section.revision,
          enabled: !_saving,
          onChanged: (value) => setState(() {
            _numberEdits[_keyOf(section.id, field.key)] = value;
            _dirty = true;
            _error = null;
          }),
          onReset: overriddenReset,
        );
      case BuiltinFieldKind.boolean:
        return _BuiltinBooleanField(
          sectionId: section.id,
          field: field,
          value: _boolValue(section, field),
          enabled: !_saving,
          onChanged: (value) => setState(() {
            _boolEdits[_keyOf(section.id, field.key)] = value;
            _dirty = true;
            _error = null;
          }),
          onReset: overriddenReset,
        );
      case BuiltinFieldKind.modelRoute:
        final route = _routeValue(section, field);
        return _BuiltinRouteField(
          field: field,
          valueLabel: route == null
              ? '与父 Agent 相同'
              : '${route.model} · ${route.provider}',
          enabled: !_saving,
          onTap: () => unawaited(_pickDefaultModel(section, field)),
          onReset: overriddenReset,
        );
      case BuiltinFieldKind.modelRouteList:
        final routes = _listValue(section, field);
        return BuiltinRoutesField(
          field: field,
          routes: routes,
          enabled: !_saving,
          onTap: () => unawaited(_pickAllowedModels(section, field)),
          onReset: overriddenReset,
        );
    }
  }
}

bool _sameRoute(ModelRoute? left, ModelRoute? right) {
  if (left == null || right == null) return left == right;
  return left.provider == right.provider && left.model == right.model;
}

bool _sameRoutes(List<ModelRoute> left, List<ModelRoute> right) {
  if (left.length != right.length) return false;
  final rightKeys = {for (final route in right) route.key};
  return left.every((route) => rightKeys.contains(route.key));
}

String _numericMeta(BuiltinConfigField field) {
  final parts = <String>[];
  if (field.defaultValue is num) {
    parts.add('默认 ${configNumberText(field.defaultValue)}');
  }
  if (field.min != null) parts.add('最小 ${configNumberText(field.min)}');
  if (field.max != null) parts.add('最大 ${configNumberText(field.max)}');
  if (field.unit != null) parts.add(field.unit!);
  return parts.join(' · ');
}

class _BuiltinNumberField extends StatelessWidget {
  const _BuiltinNumberField({
    required this.sectionId,
    required this.field,
    required this.text,
    required this.revision,
    required this.enabled,
    required this.onChanged,
    required this.onReset,
  });

  final String sectionId;
  final BuiltinConfigField field;
  final String text;
  final int revision;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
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
          TextFormField(
            key: ValueKey<String>(
              'builtin-number-$sectionId-${field.key}-$revision-${field.value}',
            ),
            initialValue: text,
            enabled: enabled,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.\-]')),
            ],
            onChanged: onChanged,
            style: TextStyle(fontSize: 15, color: c.labelPrimary),
            decoration: InputDecoration(
              isDense: true,
              suffixText: field.unit,
              helperText: _numericMeta(field),
              helperStyle: TextStyle(fontSize: 11, color: c.labelCaption),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 12,
              ),
              filled: true,
              fillColor: c.bgBase,
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(DshRadius.md),
                borderSide: BorderSide(color: c.borderL3, width: 0.7),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(DshRadius.md),
                borderSide: BorderSide(color: c.accentBlue, width: 1.2),
              ),
              disabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(DshRadius.md),
                borderSide: BorderSide(color: c.borderL1, width: 0.7),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BuiltinBooleanField extends StatelessWidget {
  const _BuiltinBooleanField({
    required this.sectionId,
    required this.field,
    required this.value,
    required this.enabled,
    required this.onChanged,
    required this.onReset,
  });

  final String sectionId;
  final BuiltinConfigField field;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: BuiltinFieldHeader(field: field, onReset: onReset),
              ),
              DshSwitch(
                key: ValueKey<String>('builtin-toggle-$sectionId-${field.key}'),
                checked: value,
                label: field.label,
                enabled: enabled,
                onChanged: onChanged,
              ),
            ],
          ),
          if (field.help.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 8),
              child: Text(
                field.help,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: c.labelSecondary,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '默认：${field.defaultValue == true ? '开启' : '关闭'}',
              style: TextStyle(fontSize: 11, color: c.labelCaption),
            ),
          ),
        ],
      ),
    );
  }
}

class _BuiltinRouteField extends StatelessWidget {
  const _BuiltinRouteField({
    required this.field,
    required this.valueLabel,
    required this.enabled,
    required this.onTap,
    required this.onReset,
  });

  final BuiltinConfigField field;
  final String valueLabel;
  final bool enabled;
  final VoidCallback onTap;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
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
            label: '${field.label}：$valueLabel',
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey<String>('builtin-model-${field.key}'),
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
                          valueLabel,
                          maxLines: 1,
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
