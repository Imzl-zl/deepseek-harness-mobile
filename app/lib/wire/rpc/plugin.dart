/// **插件面**（`plugin.*`）的唯一入口。
///
/// 形状出处 `connector/src/handlers.ts`：
///
/// | 方法 | 应答 |
/// |---|---|
/// | `plugin.list` `:1252` | `{plugins: [...]}`（行由 `model/plugins.dart` 的 `PluginRow.fromWire` 解）|
/// | `plugin.listBundles` `:1254` | `{bundles: [...]}`（`PluginBundle.fromWire`）|
/// | `plugin.setEnabled` `:1256-1294` | `{enabled, application?, restartReason?}`（**回读后的真值**）|
/// | `plugin.install` / `plugin.remove` `:1225-1243` | `{requestId}`（发起即返回；`requestId` 既是幂等键也是句柄）|
/// | `plugin.installStatus` `:1247` | 任务状态（`PluginJob.fromWire`）|
/// | `plugin.cancelInstall` `:1244` | `{status}`（宿主的三档之一）|
///
/// ## 两条纪律落在这里
///
/// 1. **`setEnabled` 的 `enabled` 是回读后的真值**，不是我们请求的那个值
///    （宿主在 `overridden` 时给的是终态）。所以解码器只认应答，调用方据此就地更正那一行。
/// 2. **发起即返回**：安装/卸载真实跑 pnpm、常超 60 s 请求超时，所以它们的应答只有 `requestId`；
///    结论靠 `plugin.installStatus` 轮询（与 `session.projections` 同一种节奏）。
///
/// `plugin.install` / `plugin.remove` 的**参数形状不同**（`{spec}` / `{name}`），所以在
/// 这里分成两个函数 —— 旧实现用一个 `_startPluginJob(method, body)` 把方法名当参数传，
/// 那正好是"方法名 + 参数形状各在一处、且都可以被调用方拼错"的形态。
///
/// Note: 布局与批次见 `.agents/notes/implemented/2026-10-25-wire-rpc-layer-layout.md`。
library;

import '../../core/plugin_inventory.dart';
import '../../core/sync_client.dart';
import '../../model/builtin_config.dart'
    show BuiltinConfigGroup, BuiltinConfigOp;
import '../../model/plugins.dart' show PluginBundle, PluginJob, PluginRow;
import '../fields.dart';
import '../reading.dart';

/// 消费方一次拿齐"三态内核 + 字段内核 + 插件面解码"。
export '../fields.dart';
export '../reading.dart';

const String _kList = 'plugin.list';
const String _kBundles = 'plugin.listBundles';
const String _kSetEnabled = 'plugin.setEnabled';
const String _kSetBundleEnabled = 'plugin.setBundleEnabled';
const String _kBuiltinConfigs = 'plugin.builtinConfigs';
const String _kSaveBuiltinConfig = 'plugin.saveBuiltinConfig';
const String _kInstall = 'plugin.install';
const String _kRemove = 'plugin.remove';
const String _kStatus = 'plugin.installStatus';
const String _kCancel = 'plugin.cancelInstall';

// 清单的**值类型**（两张表）在 `core/plugin_inventory.dart`（端口 `HostRpc` 要能返回它）；
// 下面只剩"两发怎么合、坏一侧怎么降级"。

/// 读插件清单与包清单（两发并发）。
///
/// 任一侧读不出来 ⇒ 那一侧空表（另一侧照常给），并计一次数；
/// **两侧都读不出来**才返回 `null`（调用方把插件页画成"读取失败"）。
Future<PluginInventory?> loadPluginInventory(SyncClient client) async {
  final (rowsReading, bundlesReading) = await (
    _loadList(client, _kList, readPluginList),
    _loadList(client, _kBundles, readPluginBundles),
  ).wait;
  final rows = valueOrReport(rowsReading, _kList);
  final bundles = valueOrReport(bundlesReading, _kBundles);
  if (rows == null && bundles == null) return null;
  return PluginInventory(
    rows: rows ?? const <PluginRow>[],
    bundles: bundles ?? const <PluginBundle>[],
  );
}

/// 启停一行：回**宿主回读后的真值**（不是我们请求的那个值）。
Future<({bool enabled, String application, String restartReason})?>
setPluginEnabled(
  SyncClient client, {
  required String id,
  required bool enabled,
  required String requestId,
}) async {
  final result = await client.call<Object?>(_kSetEnabled, {
    'id': id,
    'enabled': enabled,
  }, requestId: requestId);
  return valueOrReport(readPluginToggle(result), _kSetEnabled);
}

/// bundle 级启停：回**宿主重读后的真值**（`name` 是包名）。
Future<({String name, bool enabled, String application, String restartReason})?>
setPluginBundleEnabled(
  SyncClient client, {
  required String name,
  required bool enabled,
  required String requestId,
}) async {
  final result = await client.call<Object?>(_kSetBundleEnabled, {
    'name': name,
    'enabled': enabled,
  }, requestId: requestId);
  return valueOrReport(readPluginBundleToggle(result), _kSetBundleEnabled);
}

/// 读官方内置插件配置（显式 registry；`null` = 应答读不出）。
Future<List<BuiltinConfigGroup>?> loadBuiltinConfigs(SyncClient client) async {
  final result = await client.call<Object?>(_kBuiltinConfigs, const {});
  return valueOrReport(readBuiltinConfigs(result), _kBuiltinConfigs);
}

/// 写一个官方内置配置段：ops 只含 registry 登记的字段路径。
Future<BuiltinConfigGroup?> saveBuiltinConfig(
  SyncClient client, {
  required String groupId,
  required String sectionId,
  required List<BuiltinConfigOp> ops,
  required int expectedRevision,
  required String requestId,
}) async {
  final result = await client.call<Object?>(_kSaveBuiltinConfig, {
    'groupId': groupId,
    'sectionId': sectionId,
    'ops': [for (final op in ops) op.toWire()],
    'expectedRevision': expectedRevision,
  }, requestId: requestId);
  return valueOrReport(readBuiltinConfigSaved(result), _kSaveBuiltinConfig);
}

/// 发起一次安装（`{spec}`）。回任务 id（**同一个 id 就是幂等键**）。
Future<String?> startPluginInstall(
  SyncClient client, {
  required String spec,
  required String requestId,
}) => _startJob(client, _kInstall, {'spec': spec}, requestId);

/// 卸载一个**包**（`{name}`，不是包内的插件 id）。
Future<String?> removePluginBundle(
  SyncClient client, {
  required String name,
  required String requestId,
}) => _startJob(client, _kRemove, {'name': name}, requestId);

/// 问一次任务状态（轮询用）。
Future<PluginJob?> pluginJobStatus(
  SyncClient client, {
  required String requestId,
}) async {
  final result = await client.call<Object?>(_kStatus, {'requestId': requestId});
  return valueOrReport(readPluginJob(result), _kStatus);
}

/// 取消一次安装：回宿主的三档状态（原样）。
Future<String?> cancelPluginInstall(
  SyncClient client, {
  required String requestId,
}) async {
  final result = await client.call<Object?>(_kCancel, {'requestId': requestId});
  return valueOrReport(readPluginCancelStatus(result), _kCancel);
}

// ---------------------------------------------------------------------------
// 纯解码
// ---------------------------------------------------------------------------

/// `plugin.list` 的应答 `{plugins: [...]}`（行由 `model/plugins.dart` 解）。
///
/// 行解码收进 [readObjectList]：认不出的行**丢那一条 + 计数**。
/// 此前在 loader 里 `?PluginRow.fromWire(row)` 静默丢弃，计数为 0
/// （2026-10-26 评审的第 6 批）。
WireReading<List<PluginRow>> readPluginList(Object? result) => readObjectList(
  result,
  method: _kList,
  key: 'plugins',
  build: (fields) {
    final row = PluginRow.fromWire(fields.map);
    if (row == null) throw const WireFieldError('插件行认不出');
    return row;
  },
);

/// `plugin.listBundles` 的应答 `{bundles: [...]}`（同上：坏行计数）。
WireReading<List<PluginBundle>> readPluginBundles(Object? result) =>
    readObjectList(
      result,
      method: _kBundles,
      key: 'bundles',
      build: (fields) {
        final bundle = PluginBundle.fromWire(fields.map);
        if (bundle == null) throw const WireFieldError('插件包行认不出');
        return bundle;
      },
    );

/// `plugin.setEnabled` 的应答。
///
/// `enabled` 必须**是布尔**：它是"回读后的真值"，读不出来就不能假装切成功了。
/// `application` / `restartReason` 可选（宿主只在需要时给）。
WireReading<({bool enabled, String application, String restartReason})>
readPluginToggle(Object? result) => readObject(_kSetEnabled, result, (fields) {
  final enabled = fields.requireBool('enabled');
  return (
    enabled: enabled,
    application: fields.optionalString('application') ?? '',
    restartReason: fields.optionalString('restartReason') ?? '',
  );
});

/// `plugin.setBundleEnabled` 的应答。`enabled` 是重读后的真值，缺了不能装成功。
WireReading<
  ({String name, bool enabled, String application, String restartReason})
>
readPluginBundleToggle(Object? result) =>
    readObject(_kSetBundleEnabled, result, (fields) {
      return (
        name: fields.requireNonEmptyString('name'),
        enabled: fields.requireBool('enabled'),
        application: fields.optionalString('application') ?? '',
        restartReason: fields.optionalString('restartReason') ?? '',
      );
    });

/// `plugin.builtinConfigs` 的应答 `{groups: [...]}`。
WireReading<List<BuiltinConfigGroup>> readBuiltinConfigs(Object? result) =>
    readObjectList(
      result,
      method: _kBuiltinConfigs,
      key: 'groups',
      build: (fields) {
        final group = BuiltinConfigGroup.fromWire(fields.map);
        if (group == null) throw const WireFieldError('官方内置配置组认不出');
        return group;
      },
    );

/// `plugin.saveBuiltinConfig` 的应答 `{group}`。
WireReading<BuiltinConfigGroup> readBuiltinConfigSaved(Object? result) =>
    readObject(_kSaveBuiltinConfig, result, (fields) {
      final group = BuiltinConfigGroup.fromWire(fields.requireMap('group'));
      if (group == null) throw const WireFieldError('官方内置配置组认不出');
      return group;
    });

/// `plugin.install` / `plugin.remove` 的应答 `{requestId}`（发起即返回）。
WireReading<String> readPluginJobStart(
  Object? result, {
  required String method,
}) => readObject(
  method,
  result,
  (fields) => fields.requireNonEmptyString('requestId'),
);

/// `plugin.installStatus` 的应答（本体由 `model/plugins.dart` 的 `PluginJob.fromWire` 解）。
WireReading<PluginJob> readPluginJob(Object? result) =>
    readObject(_kStatus, result, (fields) {
      final job = PluginJob.fromWire(fields.map);
      if (job == null) {
        throw const WireFieldError('任务状态认不出（plugin.installStatus）');
      }
      return job;
    });

/// `plugin.cancelInstall` 的应答 `{status}`。
WireReading<String> readPluginCancelStatus(Object? result) => readObject(
  _kCancel,
  result,
  (fields) => fields.requireNonEmptyString('status'),
);

// ---------------------------------------------------------------------------

Future<String?> _startJob(
  SyncClient client,
  String method,
  Map<String, Object?> body,
  String requestId,
) async {
  final result = await client.call<Object?>(method, body, requestId: requestId);
  // 电脑侧回的是它自己记下的那个 id（正常等于我们发的）；读不出来就**回我们发的那个**，
  // 因为那个 id 已经作为幂等键发出去了，轮询必须用同一个。
  return valueOrReport(readPluginJobStart(result, method: method), method) ??
      requestId;
}

Future<WireReading<T>> _loadList<T>(
  SyncClient client,
  String method,
  WireReading<T> Function(Object?) decode,
) async => decode(await client.call<Object?>(method, const {}));
