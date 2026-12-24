/// 插件中心的数据面：清单、bundle 级启停、官方内置配置、安装任务。
///
/// 从 `AppModel` 整簇搬出（ADR-0415）：插件页不再是「一张包卡片清单」，而是
/// 三段信息架构 + 统一详情页；状态继续由 `AppModel` 的 `notifyListeners` 广播，
/// 这里通过 `onChange` 回调通知，和 `HostCatalogs` 同一条边界。
library;

import '../core/errors.dart';
import '../core/host_rpc.dart';
import '../core/sync_client.dart';
import '../model/builtin_config.dart';
import '../model/plugins.dart';
import 'ids.dart';

class PluginCenter {
  PluginCenter({required this.client, required this.onChange});

  final SyncClient client;

  /// 状态变化（AppModel 传的是守卫过的 `notifyListeners`）。
  final void Function() onChange;

  HostReads get _reads => hostRpcOf(client).reads;
  HostWrites get _writes => hostRpcOf(client).writes;

  /// `repo.info.caps.plugins`。
  bool pluginsAvailable = false;

  /// `repo.info.caps.pluginConfigs`（与上面是两个能力位）。
  bool configsAvailable = false;

  List<PluginRow> plugins = const <PluginRow>[];
  List<PluginBundle> bundles = const <PluginBundle>[];
  bool loaded = false;
  bool loading = false;
  String? failure;

  List<BuiltinConfigGroup> builtinConfigs = const <BuiltinConfigGroup>[];
  bool builtinLoaded = false;
  bool builtinLoading = false;
  String? builtinFailure;

  /// 最近一次写操作/显式读取的原话（不翻译）。没有错误就是 null。
  String? lastError;

  /// 最近一次官方配置保存是否是 `settings/conflict`（界面据此丢弃草稿）。
  bool lastConflict = false;

  /// `repo.info` 到达（或失败）时写入两个能力位。同值不通知。
  void configureCapabilities({required bool plugins, required bool configs}) {
    if (pluginsAvailable == plugins && configsAvailable == configs) return;
    pluginsAvailable = plugins;
    configsAvailable = configs;
    onChange();
  }

  PluginBundle? bundleByName(String name) {
    for (final bundle in bundles) {
      if (bundle.name == name) return bundle;
    }
    return null;
  }

  BuiltinConfigGroup? groupById(String id) {
    for (final group in builtinConfigs) {
      if (group.id == id) return group;
    }
    return null;
  }

  /// 拉插件清单 + 包清单（`plugin.list` + `plugin.listBundles`，两发并发）。
  Future<void> refresh() async {
    if (!pluginsAvailable) return;
    loading = true;
    onChange();
    try {
      final inventory = await _reads.plugins();
      if (inventory == null) {
        failure = '电脑侧的插件应答形状认不出';
        onChange();
        return;
      }
      plugins = inventory.rows;
      bundles = inventory.bundles;
      loaded = true;
      failure = null;
    } catch (error) {
      failure = _messageOf(error);
    } finally {
      loading = false;
      onChange();
    }
  }

  /// 拉官方内置配置（显式 registry）。没有能力位就一次请求都不发。
  Future<void> refreshBuiltinConfigs() async {
    if (!configsAvailable) return;
    builtinLoading = true;
    onChange();
    try {
      final groups = await _reads.builtinConfigs();
      if (groups == null) {
        builtinFailure = '电脑侧的官方配置应答形状认不出';
        onChange();
        return;
      }
      builtinConfigs = groups;
      builtinLoaded = true;
      builtinFailure = null;
    } catch (error) {
      builtinFailure = _messageOf(error);
    } finally {
      builtinLoading = false;
      onChange();
    }
  }

  /// 行级启停（`plugin.setEnabled`）：用回读后的真值就地更正那一行。
  Future<PluginToggleOutcome?> setPluginEnabled(String id, bool enabled) async {
    try {
      final toggled = await _writes.setPluginEnabled(
        id: id,
        enabled: enabled,
        requestId: newRequestId('plug'),
      );
      if (toggled == null) {
        lastError = '电脑侧的回执形状认不出';
        onChange();
        return null;
      }
      final outcome = PluginToggleOutcome(
        entryId: id,
        enabled: toggled.enabled,
        application: toggled.application,
        restartReason: toggled.restartReason,
      );
      plugins = [
        for (final row in plugins)
          row.entryId == id ? row.withEnabled(outcome.enabled) : row,
      ];
      lastError = null;
      onChange();
      return outcome;
    } catch (error) {
      lastError = _messageOf(error);
      onChange();
      return null;
    }
  }

  /// bundle 级启停（`plugin.setBundleEnabled`）。回读后的 `enabled` 才是真值。
  Future<PluginToggleOutcome?> setBundleEnabled(
    String name,
    bool enabled,
  ) async {
    try {
      final toggled = await _writes.setBundleEnabled(
        name: name,
        enabled: enabled,
        requestId: newRequestId('plug'),
      );
      if (toggled == null) {
        lastError = '电脑侧的回执形状认不出';
        onChange();
        return null;
      }
      final outcome = PluginToggleOutcome(
        entryId: name,
        enabled: toggled.enabled,
        application: toggled.application,
        restartReason: toggled.restartReason,
      );
      bundles = [
        for (final bundle in bundles)
          bundle.name == name ? bundle.withEnabled(outcome.enabled) : bundle,
      ];
      lastError = null;
      onChange();
      // 包里带来的 plugin rows 会随启停出现/消失：重读清单是闭环的一部分。
      await refresh();
      return outcome;
    } catch (error) {
      lastError = _messageOf(error);
      onChange();
      return null;
    }
  }

  /// 发起安装（`plugin.install`，立刻返回任务 id）。
  Future<String?> installPlugin(String spec) async {
    if (!pluginsAvailable) return null;
    try {
      lastError = null;
      return await _writes.installPlugin(
        spec: spec,
        requestId: newRequestId('plug'),
      );
    } catch (error) {
      lastError = _messageOf(error);
      onChange();
      return null;
    }
  }

  /// 卸载一个包（`plugin.remove`，按包名）。
  Future<String?> removePluginBundle(String name) async {
    if (!pluginsAvailable) return null;
    try {
      lastError = null;
      return await _writes.removePlugin(
        name: name,
        requestId: newRequestId('plug'),
      );
    } catch (error) {
      lastError = _messageOf(error);
      onChange();
      return null;
    }
  }

  /// 问一次安装/卸载任务状态（`plugin.installStatus`）。
  Future<PluginJob?> pluginJobStatus(String requestId) async {
    try {
      return await _reads.pluginJobStatus(requestId: requestId);
    } catch (error) {
      lastError = _messageOf(error);
      onChange();
      return null;
    }
  }

  /// 取消一次安装（`plugin.cancelInstall`），回宿主的原样三档。
  Future<String?> cancelPluginInstall(String requestId) async {
    try {
      return await _writes.cancelPluginInstall(requestId: requestId);
    } catch (error) {
      lastError = _messageOf(error);
      onChange();
      return null;
    }
  }

  /// 保存一个官方内置配置段。`settings/conflict` 时重读（不重试写）并保留原话。
  Future<BuiltinConfigGroup?> saveBuiltinConfig({
    required String groupId,
    required String sectionId,
    required List<BuiltinConfigOp> ops,
    required int expectedRevision,
  }) async {
    try {
      final saved = await _writes.saveBuiltinConfig(
        groupId: groupId,
        sectionId: sectionId,
        ops: ops,
        expectedRevision: expectedRevision,
        requestId: newRequestId('plugcfg'),
      );
      if (saved == null) {
        lastError = '电脑侧的官方配置应答形状认不出';
        lastConflict = false;
        onChange();
        return null;
      }
      builtinConfigs = [
        for (final group in builtinConfigs)
          group.id == saved.id ? saved : group,
      ];
      lastError = null;
      lastConflict = false;
      onChange();
      return saved;
    } on ProtocolException catch (error) {
      lastConflict = error.code == ErrorCode.settingsConflict;
      if (lastConflict) {
        await refreshBuiltinConfigs();
      }
      lastError = error.message;
      onChange();
      return null;
    } catch (error) {
      lastError = _messageOf(error);
      lastConflict = false;
      onChange();
      return null;
    }
  }
}

String _messageOf(Object error) =>
    error is ProtocolException ? error.message : '$error';
