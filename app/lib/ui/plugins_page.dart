/// 「插件」页：已安装的移动端信息架构（ADR-0415）。
///
/// 三段顺序是原型量测后的选择：
/// 1. **内置插件配置** —— 官方 registry 的 Agent 循环 / 终端 / 子智能体；
/// 2. **官方实验与可选** —— `official && optional` 的 bundle，默认折叠但**已启用项固定露出**；
/// 3. **其他已安装包** —— `installed && !official` 的第三方包。
///
/// 列表只做扫描与进入：行主体是「打开详情」按钮，右侧开关是另一个独立命中区。
/// 安装 / 卸载仍沿用「发起即返回 + 轮询」；进度卡钉在页顶。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../data/app_model.dart';
import '../model/builtin_config.dart';
import '../model/plugins.dart';
import '../theme/dsh_colors.dart';
import 'dsh_app_bar.dart';
import 'dsh_center_notice.dart';
import 'plugin_builtin_detail_page.dart';
import 'plugin_bundle_detail_page.dart';
import 'plugin_center_widgets.dart';

/// 页面入口：进页拉一次清单，之后听 `AppModel`（页面自己不发读请求）。
class PluginsPageHost extends StatefulWidget {
  const PluginsPageHost({super.key, required this.app});

  final AppModel app;

  @override
  State<PluginsPageHost> createState() => _PluginsPageHostState();
}

/// 轮询间隔（通道层参数：问一次「跑到哪了」的节奏）。
const Duration kPluginJobPoll = Duration(seconds: 1);

class _PluginsPageHostState extends State<PluginsPageHost> {
  PluginJob? _job;
  Timer? _poll;
  bool _officialExpanded = false;
  final Set<String> _togglingBundles = <String>{};
  final Set<String> _togglingRows = <String>{};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _poll?.cancel();
    DshCenterNotice.dismiss();
    super.dispose();
  }

  void _reload() {
    final center = widget.app.pluginCenter;
    unawaited(center.refresh());
    if (center.configsAvailable) unawaited(center.refreshBuiltinConfigs());
  }

  Future<bool> _startJob(Future<String?> Function() start) async {
    final requestId = await start();
    if (!mounted) return false;
    if (requestId == null) {
      _notify(widget.app.pluginCenter.lastError ?? '发起失败', error: true);
      return false;
    }
    setState(() => _job = null);
    unawaited(_pollJob(requestId));
    return true;
  }

  Future<void> _pollJob(String requestId) async {
    final center = widget.app.pluginCenter;
    final job = await center.pluginJobStatus(requestId);
    if (!mounted) return;
    setState(() => _job = job);
    if (job == null || !job.running) {
      _poll?.cancel();
      if (job != null && job.done) _reload();
      return;
    }
    _poll?.cancel();
    _poll = Timer(kPluginJobPoll, () => unawaited(_pollJob(requestId)));
  }

  Future<void> _askInstall() async {
    final spec = await showDialog<String>(
      context: context,
      builder: (_) => const _InstallDialog(),
    );
    final value = (spec ?? '').trim();
    if (value.isEmpty) return;
    await _startJob(() => widget.app.pluginCenter.installPlugin(value));
  }

  Future<bool> _askRemove(PluginBundle bundle) async {
    final c = context.dshColors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: c.layer1,
        title: const Text('卸载这个包？'),
        content: Text(
          '${bundle.name}\n\n'
          '电脑侧会跑 pnpm remove 并重载 profile。卸载不可逆（要装回来得重新安装）。'
          '${bundle.removable ? '' : '\n\n电脑侧把这一包标成不可卸载 —— 点了会回它的原话。'}',
          style: const TextStyle(fontSize: 12, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey<String>('plugin-remove-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('卸载', style: TextStyle(color: c.stateError)),
          ),
        ],
      ),
    );
    if (confirmed != true) return false;
    return _startJob(
      () => widget.app.pluginCenter.removePluginBundle(bundle.name),
    );
  }

  Future<void> _cancelJob(String requestId) async {
    final center = widget.app.pluginCenter;
    final status = await center.cancelPluginInstall(requestId);
    if (!mounted) return;
    _notify(switch (status) {
      'cancelled' => '已取消（文件已还原）',
      'too-late' => '太晚了：电脑侧已经进入应用阶段',
      'not-running' => '这次任务已经不在跑了',
      null => center.lastError ?? '取消失败',
      _ => '电脑侧回了未知状态：$status',
    }, error: status != 'cancelled');
  }

  Future<void> _toggleBundle(PluginBundle bundle, bool enabled) async {
    if (_togglingBundles.contains(bundle.name)) return;
    setState(() => _togglingBundles.add(bundle.name));
    final center = widget.app.pluginCenter;
    final outcome = await center.setBundleEnabled(bundle.name, enabled);
    if (!mounted) return;
    setState(() => _togglingBundles.remove(bundle.name));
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

  Future<void> _openBuiltin(BuiltinConfigGroup group) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PluginBuiltinDetailPage(
          app: widget.app,
          groupId: group.id,
          title: group.title,
        ),
      ),
    );
    if (!mounted) return;
    unawaited(widget.app.pluginCenter.refreshBuiltinConfigs());
  }

  Future<void> _openBundle(PluginBundle bundle) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PluginBundleDetailPage(
          app: widget.app,
          bundleName: bundle.name,
          onRemove: _askRemove,
        ),
      ),
    );
    if (!mounted) return;
    unawaited(widget.app.pluginCenter.refresh());
  }

  void _notify(String message, {bool error = false}) =>
      DshCenterNotice.show(context, message, error: error);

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
          '插件',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w500,
            color: c.labelPrimary,
          ),
        ),
        actions: [
          if (widget.app.pluginsAvailable) ...[
            DshAppBarButton(
              icon: 'plus',
              tooltip: '安装插件',
              onPressed: () => unawaited(_askInstall()),
            ),
            DshAppBarButton(
              icon: 'refresh',
              tooltip: '重新读取',
              onPressed: _reload,
            ),
          ],
        ],
      ),
      body: ListenableBuilder(
        listenable: widget.app,
        builder: (context, _) {
          final job = _job;
          return Column(
            children: [
              if (job != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: PluginJobCard(
                    job: job,
                    onCancel: job.running
                        ? () => unawaited(_cancelJob(job.requestId))
                        : null,
                    onDismiss: () => setState(() => _job = null),
                  ),
                ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
                  children: _body(context, widget.app),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _body(BuildContext context, AppModel app) {
    final c = context.dshColors;
    final center = app.pluginCenter;
    if (!app.pluginsAvailable) {
      return const [
        PluginNotice(
          icon: 'pluginPinwheel',
          title: '这台电脑没有插件服务',
          body: '连接器版本较旧，或者这台电脑没装 plugin-manager。',
        ),
      ];
    }
    if (center.failure != null) {
      return [
        PluginNotice(
          icon: 'warningTriangle',
          title: '读取失败',
          body: center.failure,
          color: c.stateError,
          action: TextButton(onPressed: _reload, child: const Text('重试')),
        ),
      ];
    }
    if (!center.loaded) {
      return [
        PluginNotice(
          icon: 'pluginPinwheel',
          title: center.loading ? '正在读取…' : '还没有读到插件清单',
          body: '点右上角刷新重试。',
          loading: center.loading,
        ),
      ];
    }

    final builtin = center.builtinConfigs;
    final official = center.bundles
        .where((bundle) => bundle.official && bundle.optional)
        .toList(growable: false);
    final otherInstalled = center.bundles
        .where((bundle) => bundle.installed && !bundle.official)
        .toList(growable: false);
    final ownedEntryIds = <String>{
      for (final bundle in center.bundles)
        for (final row in bundle.rows)
          if (row.entryId.isNotEmpty) row.entryId,
    };
    final orphans = center.plugins
        .where((row) => !ownedEntryIds.contains(row.entryId))
        .toList(growable: false);
    final enabledCount = official.where((bundle) => bundle.enabled).length;
    final officialVisible = _officialExpanded
        ? official
        : official.where((bundle) => bundle.enabled).toList(growable: false);
    final hasAnything =
        builtin.isNotEmpty ||
        center.builtinLoading ||
        center.builtinFailure != null ||
        official.isNotEmpty ||
        otherInstalled.isNotEmpty ||
        orphans.isNotEmpty;
    if (!hasAnything) {
      return const [
        PluginNotice(
          icon: 'pluginPinwheel',
          title: '这台电脑没有可管理的插件。',
          body: '装上插件后，这里按包列出它们；官方配置会单独成段。',
        ),
      ];
    }

    return [
      if (app.pluginConfigsAvailable) ...[
        const PluginSectionHeader(title: '内置插件配置'),
        if (center.builtinFailure != null && builtin.isEmpty)
          PluginNotice(
            icon: 'warningTriangle',
            title: '官方配置读取失败',
            body: center.builtinFailure,
            color: c.stateError,
            action: TextButton(
              onPressed: () => unawaited(center.refreshBuiltinConfigs()),
              child: const Text('重试'),
            ),
          )
        else if (!center.builtinLoaded && center.builtinLoading)
          const PluginNotice(
            icon: 'settings',
            title: '正在读取官方配置…',
            loading: true,
          )
        else if (builtin.isNotEmpty)
          PluginCard(
            child: Column(
              children: [
                for (var i = 0; i < builtin.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 0.5,
                      indent: 54,
                      endIndent: 8,
                      color: c.borderL1,
                    ),
                  PluginNavRow(
                    key: ValueKey<String>(
                      'plugin-config-open-${builtin[i].id}',
                    ),
                    icon: _groupIcon(builtin[i].id),
                    title: builtin[i].title,
                    subtitle: builtin[i].summary,
                    trailing: '${builtin[i].fieldCount} 项',
                    onTap: () => unawaited(_openBuiltin(builtin[i])),
                  ),
                ],
              ],
            ),
          ),
      ],
      if (official.isNotEmpty) ...[
        PluginSectionHeader(
          title: '官方实验与可选',
          trailing: '已启用 $enabledCount / ${official.length}',
        ),
        PluginCard(
          child: Column(
            children: [
              for (var i = 0; i < officialVisible.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    thickness: 0.5,
                    indent: 54,
                    endIndent: 8,
                    color: c.borderL1,
                  ),
                _bundleRow(officialVisible[i], icon: 'sparkle'),
              ],
              if (!_officialExpanded && enabledCount == 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                  child: Text(
                    '还没有启用官方实验或可选功能。',
                    style: TextStyle(fontSize: 12, color: c.labelTertiary),
                  ),
                ),
            ],
          ),
        ),
        if (official.length > enabledCount)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey<String>('plugin-official-toggle'),
              onPressed: () =>
                  setState(() => _officialExpanded = !_officialExpanded),
              child: Text(
                _officialExpanded
                    ? '收起（保留已启用项可见）'
                    : '展开全部 ${official.length} 个',
              ),
            ),
          ),
      ],
      if (otherInstalled.isNotEmpty || orphans.isNotEmpty) ...[
        PluginSectionHeader(
          title: '其他已安装包',
          trailing: otherInstalled.isEmpty
              ? null
              : '${otherInstalled.length} 个',
        ),
        if (otherInstalled.isNotEmpty)
          PluginCard(
            child: Column(
              children: [
                for (var i = 0; i < otherInstalled.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 0.5,
                      indent: 54,
                      endIndent: 8,
                      color: c.borderL1,
                    ),
                  _bundleRow(otherInstalled[i], icon: 'cordisPlugin'),
                ],
              ],
            ),
          ),
        if (orphans.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
            child: Text(
              '未归属任何包的插件行（${orphans.length}）',
              style: TextStyle(fontSize: 11.5, color: c.labelCaption),
            ),
          ),
          PluginCard(
            child: Column(
              children: [
                for (var i = 0; i < orphans.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 0.5,
                      indent: 18,
                      endIndent: 8,
                      color: c.borderL1,
                    ),
                  PluginRowToggle(
                    row: orphans[i],
                    toggling: _togglingRows.contains(orphans[i].entryId),
                    onToggle: (next) => unawaited(_toggleRow(orphans[i], next)),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    ];
  }

  Widget _bundleRow(PluginBundle bundle, {required String icon}) {
    return PluginBundleTile(
      bundle: bundle,
      icon: icon,
      toggling: _togglingBundles.contains(bundle.name),
      onOpen: () => unawaited(_openBundle(bundle)),
      onToggle: (next) => unawaited(_toggleBundle(bundle, next)),
    );
  }
}

String _groupIcon(String id) => switch (id) {
  'agent-loop' => 'slidersTwo',
  'shell' => 'code',
  'subagent' => 'users',
  _ => 'settings',
};

/// 安装对话框（自己持有输入框 controller，自己释放）。
class _InstallDialog extends StatefulWidget {
  const _InstallDialog();

  @override
  State<_InstallDialog> createState() => _InstallDialogState();
}

class _InstallDialogState extends State<_InstallDialog> {
  final TextEditingController _spec = TextEditingController();

  @override
  void dispose() {
    _spec.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return AlertDialog(
      backgroundColor: c.layer1,
      title: const Text('安装插件'),
      // 键盘 + 大字号时标题与说明可滚，不溢出（ADR-0417）。
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _spec,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '包名或来源',
              hintText: '@scope/pkg 或 包名@1.2.3',
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            '只收包名 / 版本 / git 地址；不能是电脑上的本地路径（那条只能在电脑上做）。\n'
            '电脑侧会跑 pnpm（可能要几分钟）。装不上时电脑侧的原话会显示出来。',
            style: TextStyle(fontSize: 12, height: 1.5),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          key: const ValueKey<String>('plugin-install-confirm'),
          onPressed: () => Navigator.of(context).pop(_spec.text),
          child: const Text('安装'),
        ),
      ],
    );
  }
}
