/// Subagent 模型选择的两张选择页：默认模型（含「与父 Agent 相同」）与授权模型多选。
///
/// 模型候选**只来自**既有 `session.modelCatalog`（`AppModel.modelCatalog`），不造第二份目录；
/// 目录里没有的已保存路由仍显示在「已保存但当前不可用」组里，允许移除（与 DSH 的
/// `subagentModelCandidates` 同一意图）。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../data/app_model.dart';
import '../model/builtin_config.dart';
import '../model/model_catalog.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import 'plugin_center_widgets.dart';
import 'plugin_detail_page.dart';

/// 选择结果：`route == null` 表示「与父 Agent 相同」（未设置 defaultModel）。
class ModelRoutePick {
  const ModelRoutePick(this.route);

  final ModelRoute? route;
}

/// 单选默认模型页。取消返回 `null`；选择继承返回 `ModelRoutePick(null)`。
class PluginDefaultModelPage extends StatefulWidget {
  const PluginDefaultModelPage({super.key, required this.app, this.selected});

  final AppModel app;
  final ModelRoute? selected;

  @override
  State<PluginDefaultModelPage> createState() => _PluginDefaultModelPageState();
}

class _PluginDefaultModelPageState extends State<PluginDefaultModelPage> {
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    unawaited(_ensureCatalog());
  }

  Future<void> _ensureCatalog() async {
    if (widget.app.modelCatalog != null) return;
    _loading = true;
    await widget.app.refreshModelCatalog();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _retry() async {
    setState(() => _loading = true);
    await widget.app.refreshModelCatalog();
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.app,
      builder: (context, _) {
        final catalog = widget.app.modelCatalog;
        final extra = catalog == null
            ? const <ModelRoute>[]
            : _unavailable(catalog, widget.selected);
        return PluginDetailScaffold(
          title: '子智能体默认模型',
          children: [
            if (catalog == null)
              PluginNotice(
                icon: 'warningTriangle',
                title: _loading ? '正在读取模型目录…' : '模型目录还没读到',
                body: _loading ? null : '电脑侧没有返回模型目录。',
                loading: _loading,
                action: _loading
                    ? null
                    : TextButton(
                        key: const ValueKey<String>('model-catalog-retry'),
                        onPressed: _retry,
                        child: const Text('重试'),
                      ),
              )
            else ...[
              const PluginSectionHeader(title: '默认行为'),
              PluginCard(
                child: _RouteTile(
                  key: const ValueKey<String>('model-route-inherit'),
                  title: '与父 Agent 相同',
                  subtitle: '未设置默认路由时继承父 Agent 的模型',
                  selected: widget.selected == null,
                  onTap: () =>
                      Navigator.of(context).pop(const ModelRoutePick(null)),
                ),
              ),
              if (extra.isNotEmpty)
                _unavailableGroup(context, extra, widget.selected),
              for (final group in catalog.groups) ...[
                PluginSectionHeader(title: group.name),
                PluginCard(
                  child: Column(
                    children: [
                      for (final entry in group.models)
                        _RouteTile(
                          title: entry.displayName,
                          subtitle: '${group.id} / ${entry.id}',
                          selected: _isSelected(
                            widget.selected,
                            group.id,
                            entry.id,
                          ),
                          onTap: () => Navigator.of(context).pop(
                            ModelRoutePick(
                              ModelRoute(provider: group.id, model: entry.id),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ],
        );
      },
    );
  }

  List<ModelRoute> _unavailable(ModelCatalog catalog, ModelRoute? saved) {
    if (saved == null) return const <ModelRoute>[];
    for (final group in catalog.groups) {
      for (final entry in group.models) {
        if (group.id == saved.provider && entry.id == saved.model) {
          return const <ModelRoute>[];
        }
      }
    }
    return [saved];
  }

  Widget _unavailableGroup(
    BuildContext context,
    List<ModelRoute> routes,
    ModelRoute? selected,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PluginSectionHeader(title: '已保存但当前不可用'),
        PluginCard(
          child: Column(
            children: [
              for (final route in routes)
                _RouteTile(
                  title: route.model,
                  subtitle: '${route.provider} / ${route.model} · 当前不可用',
                  selected: _isSelected(selected, route.provider, route.model),
                  onTap: () => Navigator.of(context).pop(ModelRoutePick(route)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

bool _isSelected(ModelRoute? selected, String provider, String model) =>
    selected != null &&
    selected.provider == provider &&
    selected.model == model;

class _RouteTile extends StatelessWidget {
  const _RouteTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Semantics(
      button: true,
      selected: selected,
      label: title,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: c.labelPrimary,
                          ),
                        ),
                        if (subtitle.isNotEmpty)
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: c.labelCaption,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (selected)
                    DshIcon('check', size: 16, color: c.accentBlue)
                  else
                    const SizedBox(width: 16),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 授权模型多选页：只有点底部「完成」才把选择带回详情草稿。
class PluginAllowedModelsPage extends StatefulWidget {
  const PluginAllowedModelsPage({
    super.key,
    required this.app,
    required this.initial,
  });

  final AppModel app;
  final List<ModelRoute> initial;

  @override
  State<PluginAllowedModelsPage> createState() =>
      _PluginAllowedModelsPageState();
}

class _PluginAllowedModelsPageState extends State<PluginAllowedModelsPage> {
  bool _loading = false;
  late final Map<String, ModelRoute> _selected = {
    for (final route in widget.initial) route.key: route,
  };

  @override
  void initState() {
    super.initState();
    unawaited(_ensureCatalog());
  }

  Future<void> _ensureCatalog() async {
    if (widget.app.modelCatalog != null) return;
    _loading = true;
    await widget.app.refreshModelCatalog();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _retry() async {
    setState(() => _loading = true);
    await widget.app.refreshModelCatalog();
    if (mounted) setState(() => _loading = false);
  }

  void _toggle(ModelRoute route) {
    setState(() {
      if (_selected.containsKey(route.key)) {
        _selected.remove(route.key);
      } else {
        _selected[route.key] = route;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.app,
      builder: (context, _) {
        final catalog = widget.app.modelCatalog;
        final extra = _savedUnavailable(catalog);
        return PluginDetailScaffold(
          title: 'Agent 可选择的模型',
          bottomBar: PluginDetailBottomBar(
            leading: PluginSecondaryButton(
              label: '取消',
              onPressed: () => Navigator.of(context).pop(),
            ),
            trailing: PluginPrimaryButton(
              key: const ValueKey<String>('allowed-models-done'),
              label: '完成（${_selected.length}）',
              onPressed: () {
                final routes = catalog == null
                    ? _selected.values.toList(growable: false)
                    : _orderedRoutes(catalog, _selected.values);
                Navigator.of(context).pop(routes);
              },
            ),
          ),
          children: [
            if (catalog == null)
              PluginNotice(
                icon: 'warningTriangle',
                title: _loading ? '正在读取模型目录…' : '模型目录还没读到',
                body: _loading ? null : '电脑侧没有返回模型目录。',
                loading: _loading,
                action: _loading
                    ? null
                    : TextButton(
                        key: const ValueKey<String>('model-catalog-retry'),
                        onPressed: _retry,
                        child: const Text('重试'),
                      ),
              )
            else ...[
              if (catalog.failures.isNotEmpty)
                PluginNotice(
                  icon: 'warningTriangle',
                  title: '部分模型提供方暂时无法加载',
                  body: catalog.failures
                      .map((failure) => '${failure.name}：${failure.message}')
                      .join('\n'),
                ),
              if (extra.isNotEmpty) ...[
                const PluginSectionHeader(title: '已保存但当前不可用'),
                PluginCard(
                  child: Column(
                    children: [
                      for (final route in extra)
                        _CheckRouteTile(
                          title: route.model,
                          subtitle:
                              '${route.provider} / ${route.model} · 当前不可用',
                          checked: _selected.containsKey(route.key),
                          onTap: () => _toggle(route),
                        ),
                    ],
                  ),
                ),
              ],
              if (catalog.groups.isEmpty && extra.isEmpty)
                const PluginNotice(icon: 'info', title: '当前没有模型提供方公布模型。'),
              for (final group in catalog.groups) ...[
                PluginSectionHeader(title: group.name),
                PluginCard(
                  child: Column(
                    children: [
                      for (final entry in group.models)
                        _CheckRouteTile(
                          title: entry.displayName,
                          subtitle: '${group.id} / ${entry.id}',
                          checked: _selected.containsKey(
                            ModelRoute(provider: group.id, model: entry.id).key,
                          ),
                          onTap: () => _toggle(
                            ModelRoute(provider: group.id, model: entry.id),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ],
        );
      },
    );
  }

  List<ModelRoute> _savedUnavailable(ModelCatalog? catalog) {
    if (catalog == null) return const <ModelRoute>[];
    final known = <String>{
      for (final group in catalog.groups)
        for (final entry in group.models)
          ModelRoute(provider: group.id, model: entry.id).key,
    };
    return [
      for (final route in _selected.values)
        if (!known.contains(route.key)) route,
    ];
  }
}

List<ModelRoute> _orderedRoutes(
  ModelCatalog catalog,
  Iterable<ModelRoute> selected,
) {
  final wanted = {for (final route in selected) route.key: route};
  final out = <ModelRoute>[];
  for (final group in catalog.groups) {
    for (final entry in group.models) {
      final route = ModelRoute(provider: group.id, model: entry.id);
      if (wanted.remove(route.key) != null) out.add(route);
    }
  }
  out.addAll(wanted.values);
  return out;
}

class _CheckRouteTile extends StatelessWidget {
  const _CheckRouteTile({
    required this.title,
    required this.subtitle,
    required this.checked,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool checked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Semantics(
      button: true,
      selected: checked,
      label: title,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: checked ? c.accentBlue : Colors.transparent,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(
                        color: checked ? c.accentBlue : c.borderL4,
                        width: 1.2,
                      ),
                    ),
                    child: checked
                        ? DshIcon('check', size: 14, color: c.onAccent)
                        : null,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: c.labelPrimary,
                          ),
                        ),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: c.labelCaption),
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
    );
  }
}
