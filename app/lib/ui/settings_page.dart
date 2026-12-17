/// 设置页 —— **通用 / 模型 / 关于与连接** 三组 + 顶部一块「当前连接」。
///
/// ## 为什么是这三组
///
/// `docs/settings-porting-notes.md` 的第一版分组有 5 组（账号 / 通用 / 模型 /
/// 内置插件 / Agent 预设 / 关于连接），其余组还没搬。**不摆占位行** ——
/// 一行点下去只弹"还没做"的假入口，比没有这一行更糟（用户会以为功能坏了）。
/// 本版落地的判据是**这一行点了真的有作用**：
///
/// - **通用**：手机本地偏好（DSH 的"纯 UI 偏好"，§7.1 已论证**有意偏离**存手机本地）。
///   其中"工作步骤展示 / 性能与用量"直接影响对话流与统计条的呈现，
///   "繁忙时发送"就是输入区那个二选一（与 DSH 桌面把它放设置页一致）。
/// - **模型**：只读。当前模型与 provider 目录来自电脑侧真值
///   （`session/modelCatalog` + `modelSelection` 投影），拉取失败的 provider
///   **列出来**（静默丢掉 = "key 没配"在手机上毫无痕迹）。
/// - **关于与连接**：检查更新 + App 版本（点按复制）+ 电脑侧版本 + 设备短码。
///
/// ## 连接相关的一切只有一个入口（2026-12-08）
///
/// 页顶那块「当前连接」点进去就是 `ui/connection_mode_page.dart` ——
/// **策略、地址、手动添加都在那一页**。这页曾经还有第二份「连接方式」行、
/// 一整块「可用地址」（拖拽排序 / 设首选 / 已删除回收站）与一行「连接状态」：
/// 三处指向同一件事，且"点一行地址"在两页的后果相反（一边是设首选、一边是直接连）。
///
/// Note: 分组取舍与三项通用偏好为何存手机本地（有意偏离 DSH）——
/// 见 .agents/notes/implemented/2026-10-17-settings-page-v1-four-groups.md；
/// 连接入口收口见 .agents/notes/implemented/2026-12-08-connection-mode-is-the-only-switch.md
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/type_scale.dart';
import '../data/app_model.dart';
import '../model/agent_preset.dart';
import '../model/appearance.dart';
import '../model/chat_item.dart';
import '../model/model_catalog.dart';
import '../model/permission.dart';
import '../model/preferences.dart';
import '../model/send_mode.dart';
import '../model/session_order.dart';
import '../model/task_notice_policy.dart';
import '../model/theme_mode.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import 'app_update_row.dart';
import 'connection_mode_page.dart';
import 'connection_summary_block.dart';
import 'dsh_app_bar.dart';
import 'dsh_sheet.dart';
import 'dsh_switch.dart';
import 'dsh_toast.dart';
import 'settings_row.dart';
import 'settings_shortcuts_row.dart';

/// 设置页（从抽屉底栏「设置」 push 进来）。
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.app,
    required this.theme,
    required this.onThemeMode,
    required this.onTransparency,
    required this.hasWallpaper,
    required this.onPickWallpaper,
    required this.onClearWallpaper,
    this.embedded = false,
    this.onOpenUsage,
    this.onOpenPlugins,
    this.onOpenArchive,
    this.onScanDirect,
  });

  final AppModel app;

  /// 外观真值（主题三档 + 透明度），**读它就是读活值**。
  ///
  /// 2026-10-31 起由"传当下的值"改成"传控制器"：这一页是 Navigator 栈里的一条
  /// 路由，父层重建不会重建它，于是"改完主题、行右端还是旧值"直到重开设置页。
  final ThemeController theme;

  /// 换主题。真值在 `ThemeController`（落盘 + 通知），这一层只转发。
  ///
  /// 返回 `Future`：切主题要**落盘**（`meta` 表），而 `_pickEnum` 的
  /// `onPicked` 统一收 `Future<void> Function(T)`（其它偏好也都是异步落盘的）。
  /// 用 `ValueSetter` 会让类型不匹配，也会让"落盘失败了"无处可等。
  final Future<void> Function(DshThemeMode) onThemeMode;

  /// 换透明度（`0`..`100` 整数百分数），落盘由装配层负责。
  final Future<void> Function(int) onTransparency;

  /// 有没有壁纸（真值是那张文件在不在，见 `platform/wallpaper_store.dart`）。
  final bool hasWallpaper;

  /// 从相册挑一张（失败由装配层统一弹提示）。
  final Future<void> Function() onPickWallpaper;

  /// 去掉壁纸。
  final Future<void> Function() onClearWallpaper;

  /// 是否嵌在一级 3 Tab / 平板壳内（不显示返回键）。
  final bool embedded;

  /// 三联捷径卡入口（用量统计 / 插件管理 / 已归档）。
  final VoidCallback? onOpenUsage;
  final VoidCallback? onOpenPlugins;
  final VoidCallback? onOpenArchive;
  final VoidCallback? onScanDirect;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    // **外观两件提成局部变量**：下面的 `builder: (context, _) => ListView(...)`
    // 是箭头函数体，而箭头体里 `widget.x` 不总被解析（实测报
    // `Undefined name 'widget'`）。提成本地变量既绕开这点，读起来也短。
    final onThemeMode = this.onThemeMode;
    return Scaffold(
      backgroundColor: c.sidebar,
      appBar: AppBar(
        backgroundColor: c.sidebar,
        foregroundColor: c.labelPrimary,
        surfaceTintColor: Colors.transparent,
        automaticallyImplyLeading: false,
        // 嵌在一级 Tab / 平板内时不画返回键；二级推入仍走 chevronLeft。
        leading: embedded
            ? null
            : DshAppBarButton(
                icon: 'chevronLeft',
                tooltip: '返回',
                onPressed: () => Navigator.of(context).maybePop(),
              ),
        title: Text(
          '设置',
          style: TextStyle(
            fontSize: embedded ? 21 : 16,
            fontWeight: embedded ? FontWeight.w700 : FontWeight.w500,
            color: c.labelPrimary,
          ),
        ),
      ),
      // **整页听 `AppModel`**：端点表、拨号记录、连接状态、偏好都会变，
      // 不监听就等于列表永远停在首帧（与 `main.dart` 听抽屉同一条理由）。
      // 同时听外观控制器：主题/透明度改完，这两行要立刻显示新值。
      body: ListenableBuilder(
        listenable: Listenable.merge([app, theme]),
        builder: (context, _) => ListView(
          padding: EdgeInsets.fromLTRB(16, 10, 16, embedded ? 108 : 32),
          children: [
            ConnectionSummaryBlock(
              connection: connectionSummary(
                state: app.connection,
                active: app.activeEndpoint,
                endpoints: app.endpoints,
                attemptOf: app.attemptOf,
                userDisconnected: app.userDisconnected,
              ),
              onTap: () => unawaited(
                openConnectionModePage(
                  context,
                  app,
                  onScanDirect: onScanDirect,
                ),
              ),
              onReconnect: () => reconnectNow(context, app),
              reconnecting: app.connection == ConnectionStateView.connecting,
            ),
            SettingsShortcutsRow(
              app: app,
              onOpenUsage: onOpenUsage,
              onOpenPlugins: onOpenPlugins,
              onOpenArchive: onOpenArchive,
            ),
            const _SectionTitle('通用'),
            SettingsGroupCard(
              children: [
                _SettingPickerRow(
                  icon: 'shield',
                  label: '新会话默认权限',
                  value: _permissionDefaultLabel(app),
                  onTap: app.permissionCatalog == null
                      ? null
                      : () => unawaited(_pickPermissionDefault(context, app)),
                ),
                SettingsRow(
                  icon: 'dark',
                  label: '主题',
                  value: theme.mode.label,
                  onTap: () => _pickEnum<DshThemeMode>(
                    context: context,
                    title: '主题',
                    values: DshThemeMode.values,
                    labelOf: (v) => v.label,
                    current: theme.mode,
                    onPicked: onThemeMode,
                  ),
                ),
                SettingsRow(
                  icon: 'compareSplit',
                  label: '背景',
                  value: hasWallpaper ? '已设置' : '无',
                  onTap: () => unawaited(_pickBackground(context)),
                ),
                SettingsRow(
                  icon: 'slidersTwo',
                  label: '透明度',
                  value: transparencyLabel(theme.transparency),
                  onTap: () => unawaited(_pickTransparency(context)),
                ),
                SettingsRow(
                  icon: 'personalization',
                  label: '界面字号',
                  value: kUiScaleLabels[app.uiScaleIndex],
                  onTap: () => _pickUiScale(context, app),
                ),
                SettingsRow(
                  icon: 'checklist',
                  label: '工作步骤展示',
                  value: app.transcriptView.label,
                  onTap: () => _pickEnum<TranscriptView>(
                    context: context,
                    title: '工作步骤展示',
                    values: TranscriptView.values,
                    labelOf: (v) => v.label,
                    current: app.transcriptView,
                    onPicked: app.devicePrefs.setTranscriptView,
                  ),
                ),
                SettingsRow(
                  icon: 'compact',
                  label: '工作步骤收起时机',
                  value: app.collapseTiming.label,
                  onTap: () => _pickEnum<CollapseTiming>(
                    context: context,
                    title: '工作步骤收起时机',
                    values: CollapseTiming.values,
                    labelOf: (v) => v.label,
                    current: app.collapseTiming,
                    onPicked: app.devicePrefs.setCollapseTiming,
                  ),
                ),
                SettingsRow(
                  icon: 'gauge',
                  label: '性能与用量',
                  value: app.performanceUsage.label,
                  onTap: () => _pickEnum<PerformanceUsage>(
                    context: context,
                    title: '性能与用量',
                    values: PerformanceUsage.values,
                    labelOf: (v) => v.label,
                    current: app.performanceUsage,
                    onPicked: app.devicePrefs.setPerformanceUsage,
                  ),
                ),
                SettingsRow(
                  icon: 'queue',
                  label: '繁忙时发送',
                  value: app.sendMode.label,
                  onTap: () => _pickEnum<SendMode>(
                    context: context,
                    title: '繁忙时的发送行为',
                    values: SendMode.values,
                    labelOf: (v) => v.label,
                    current: app.sendMode,
                    onPicked: app.setSendMode,
                  ),
                ),
                _SettingPickerRow(
                  icon: 'agentPreset',
                  label: '新任务默认模式',
                  value: _agentPresetDefaultLabel(app),
                  onTap: app.agentPresetRoster == null
                      ? null
                      : () => unawaited(_pickAgentPresetDefault(context, app)),
                ),
                _SettingSwitchRow(
                  icon: 'share',
                  label: '上传 Session Log',
                  note: '帮助改进 DeepSeek 模型与产品；只在使用官方模型 API 时生效',
                  value: app.settingsOf('session-log-deepseek') == null
                      ? null
                      : app.settingsValue('session-log-deepseek', 'enabled') ==
                            true,
                  onChanged: app.settingsOf('session-log-deepseek') == null
                      ? null
                      : (value) =>
                            unawaited(_setSessionLog(context, app, value)),
                ),
                SettingsRow(
                  icon: 'alarmClock',
                  label: '通知与后台保活',
                  value: app.notifyGranted == null
                      ? '未读到'
                      : (app.notifyGranted! ? '已开启' : '点这里开启'),
                  onTap: () => unawaited(_onNotifyTap(context, app)),
                ),
                SettingsRow(
                  icon: 'checklist',
                  label: '后台任务通知',
                  value: app.taskNoticePolicy.label,
                  onTap: () => _pickEnum<TaskNoticePolicy>(
                    context: context,
                    title: '后台任务结束提醒',
                    values: TaskNoticePolicy.values,
                    labelOf: (v) => v.label,
                    current: app.taskNoticePolicy,
                    onPicked: app.setTaskNoticePolicy,
                  ),
                ),
                SettingsRow(
                  icon: 'chevronsUpDown',
                  label: '会话排序',
                  value: app.sessionOrder.label,
                  onTap: () => _pickEnum<SessionOrder>(
                    context: context,
                    title: '会话排序',
                    values: SessionOrder.values,
                    labelOf: (v) => v.label,
                    current: app.sessionOrder,
                    onPicked: app.devicePrefs.setSessionOrder,
                  ),
                ),
              ],
            ),
            const _SectionTitle('模型'),
            _ModelSection(app: app),
            const _SectionTitle('关于与连接'),
            SettingsGroupCard(
              children: [
                AppVersionRow(app: app),
                SettingsRow(
                  icon: 'code',
                  label: '电脑侧 DSH 版本',
                  value: app.dshVersion ?? '未读到',
                  onTap: () {
                    final version = app.dshVersion;
                    if (version != null) unawaited(_copy(context, version));
                  },
                ),
                SettingsRow(
                  icon: 'shield',
                  label: '设备短码（点按复制）',
                  value: app.deviceShortCode.isEmpty
                      ? '未配对'
                      : app.deviceShortCode,
                  onTap: () {
                    if (app.deviceId.isNotEmpty) {
                      unawaited(_copy(context, app.deviceId));
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 背景：从相册选 / 去掉。
  Future<void> _pickBackground(BuildContext context) async {
    final action = await showDshSheet<String>(
      context: context,
      title: '背景',
      body: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DshPickerRow(
            name: '从相册选一张',
            // **另存一份**的理由要写在用户看得见的地方：引用相册路径的话，
            // 权限被收回或原图被删，壁纸某天会忽然变白。
            tags: ['另存到 App 私有目录'],
            selected: false,
            icon: 'plus',
            onTap: () => Navigator.of(context).pop('pick'),
          ),
          if (hasWallpaper)
            DshPickerRow(
              name: '去掉背景',
              tags: const [],
              selected: false,
              icon: 'trash',
              onTap: () => Navigator.of(context).pop('clear'),
            ),
        ],
      ),
    );
    if (action == null || !context.mounted) return;
    if (action == 'pick') {
      await onPickWallpaper();
      return;
    }
    if (action == 'clear') await onClearWallpaper();
  }

  /// 透明度：一张 sheet 里拖滑杆，**拖的时候就生效**（背后整页跟着变）。
  Future<void> _pickTransparency(BuildContext context) => showDshSheet<void>(
    context: context,
    title: '透明度',
    body: _TransparencySlider(
      initial: theme.transparency,
      onChanged: onTransparency,
    ),
  );

  /// 复制到剪贴板（版本号一行）。
  Future<void> _copy(BuildContext context, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    DshToast.show(context, '已复制');
  }
}

/// 选界面字号档位（四档，底部 sheet）。
///
/// 选完**整棵树的文字一起变**（`main.dart` 的 `_uiScaled` 把它乘进
/// `MediaQuery.textScaler`），所以这个 sheet 自己也会跟着变 —— 那是想要的反馈。
Future<void> _pickUiScale(BuildContext context, AppModel app) async {
  final picked = await showDshSheet<int>(
    context: context,
    title: '界面字号',
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < kUiScaleSteps.length; i += 1)
          DshPickerRow(
            name: kUiScaleLabels[i],
            tags: ['${(kUiScaleSteps[i] * 100).round()}%'],
            selected: i == app.uiScaleIndex,
            onTap: () => Navigator.of(context).pop(i),
          ),
      ],
    ),
  );
  if (picked == null) return;
  await app.devicePrefs.setUiScaleIndex(picked);
}

/// 选一个枚举值（底部 sheet，行结构照 §7.9）。
Future<void> _pickEnum<T>({
  required BuildContext context,
  required String title,
  required List<T> values,
  required String Function(T) labelOf,
  required T current,
  required Future<void> Function(T) onPicked,
}) async {
  final picked = await showDshSheet<T>(
    context: context,
    title: title,
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final value in values)
          DshPickerRow(
            name: labelOf(value),
            selected: value == current,
            onTap: () => Navigator.of(context).pop(value),
          ),
      ],
    ),
  );
  if (picked != null) await onPicked(picked);
}

/// 权限档的显示名：**目录里查得到就用目录的名字**，查不到照原值显示（不猜、不翻译）。
String _permissionDefaultLabel(AppModel app) {
  final catalog = app.permissionCatalog;
  final value =
      app.settingsValue('permission', 'defaultPreset') as String? ??
      catalog?.defaultPreset;
  if (value == null || value.isEmpty) return '未读到';
  for (final preset in catalog?.defaultOptions ?? const <PermissionPreset>[]) {
    if (preset.value == value) {
      return preset.name.isEmpty ? preset.value : preset.name;
    }
  }
  for (final preset in catalog?.options ?? const <PermissionPreset>[]) {
    if (preset.value == value) {
      return preset.name.isEmpty ? preset.value : preset.name;
    }
  }
  return value;
}

/// 选「新会话默认权限」（写 `permission.defaultPreset`）。
Future<void> _pickPermissionDefault(BuildContext context, AppModel app) async {
  final catalog = app.permissionCatalog;
  if (catalog == null) return;
  // `defaultOptions` 才是"能当默认"的那几档（`Auto review` 只在当前会话门里出现）。
  final options = catalog.defaultOptions;
  if (options.isEmpty) return;
  final current =
      app.settingsValue('permission', 'defaultPreset') as String? ??
      catalog.defaultPreset;
  final picked = await showDshSheet<String>(
    context: context,
    title: '新会话默认权限',
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final preset in options)
          DshPickerRow(
            name: preset.name.isEmpty ? preset.value : preset.name,
            tags: [
              if (preset.description != null) preset.description!,
              preset.value,
            ],
            selected: preset.value == current,
            onTap: () => Navigator.of(context).pop(preset.value),
          ),
      ],
    ),
  );
  if (picked == null || picked == current) return;
  final ok = await app.updateSetting('permission', 'defaultPreset', picked);
  if (!ok && context.mounted) _showSettingFailure(context, app);
}

/// 新任务默认模式的显示名（`agent-preset-registry.selectedDefault`）。
String _agentPresetDefaultLabel(AppModel app) {
  final value = app.settingsValue('agent-preset-registry', 'selectedDefault');
  if (value is! String || value.isEmpty) return '未读到';
  for (final option
      in app.agentPresetRoster?.options ?? const <AgentPresetOption>[]) {
    if (option.id == value) return option.displayName;
  }
  return value;
}

/// 选「新任务默认模式」（写 `agent-preset-registry.selectedDefault`）。
Future<void> _pickAgentPresetDefault(BuildContext context, AppModel app) async {
  final roster = app.agentPresetRoster;
  if (roster == null || !roster.available) return;
  final current = app.settingsValue('agent-preset-registry', 'selectedDefault');
  final picked = await showDshSheet<String>(
    context: context,
    title: '新任务默认模式',
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final option in roster.options)
          DshPickerRow(
            name: option.displayName,
            tags: [
              if (option.description != null) option.description!,
              option.id,
            ],
            selected: option.id == current,
            onTap: () => Navigator.of(context).pop(option.id),
          ),
      ],
    ),
  );
  if (picked == null || picked == current) return;
  final ok = await app.updateSetting(
    'agent-preset-registry',
    'selectedDefault',
    picked,
  );
  if (!ok && context.mounted) _showSettingFailure(context, app);
}

/// 上传 Session Log 的开关（写 `session-log-deepseek.enabled`）。
Future<void> _setSessionLog(
  BuildContext context,
  AppModel app,
  bool value,
) async {
  final ok = await app.updateSetting('session-log-deepseek', 'enabled', value);
  if (!ok && context.mounted) _showSettingFailure(context, app);
}

/// 「通知与后台保活」那一行：没权限就去要，有了就带用户去系统渠道设置。
///
/// **不在这里造"震动/声音"开关**：那些归系统渠道（平台明文：渠道一经创建，
/// 声音/震动/重要级由用户完全控制）。我们能做的只有"要权限"和"把用户送到
/// 那个页面"，两件都不是第二份真值。
Future<void> _onNotifyTap(BuildContext context, AppModel app) async {
  final granted = app.notifyGranted;
  if (granted == true) {
    await app.openNotificationSettings();
    return;
  }
  final ok = await app.requestNotifyPermission();
  if (ok || !context.mounted) return;
  // 被拒（或系统不再弹窗）：**明说后果**，不假装开着。
  DshToast.show(
    context,
    '没有通知权限：退到后台不会提醒（点这里可在系统设置里打开）',
    kind: DshToastKind.error,
  );
}

/// 改电脑侧设置失败时的一句话（**说清是哪条错误**，不吞掉）。
void _showSettingFailure(BuildContext context, AppModel app) {
  final error = app.lastError;
  DshToast.show(
    context,
    error == null ? '改设置失败' : '改设置失败：${error.code.wire}',
    kind: DshToastKind.error,
  );
}

/// 一行「电脑侧设置」：值来自 `settings.describe`，点开是选择器。
///
/// 与 [_PrefRow] 的区别是**它写电脑侧**（`settings.update`），而且拿不到值时
/// `onTap` 为 `null` —— 行还在（用户知道有这个设置），但点不动（不摆假入口）。
class _SettingPickerRow extends StatelessWidget {
  const _SettingPickerRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String icon;
  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return ListTile(
      dense: true,
      enabled: onTap != null,
      leading: DshIcon(icon, size: 18, color: c.labelSecondary),
      title: Text(label, style: TextStyle(fontSize: 14, color: c.labelPrimary)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(value, style: TextStyle(fontSize: 13, color: c.labelCaption)),
          // **`onTap == null` 时不画箭头**：目录还没读到（如 `permissionCatalog`
          // 没回来）时这一行点不动，箭头却是"会带你去选"的承诺 —— 那是假入口。
          // 判据与设置行的两种形态见 `test/settings_row_affordance_test.dart`。
          if (onTap != null) ...[
            const SizedBox(width: 4),
            DshIcon('chevronRight', size: 14, color: c.labelTertiary),
          ],
        ],
      ),
      onTap: onTap,
    );
  }
}

/// 一行「电脑侧开关」（Session Log）。
class _SettingSwitchRow extends StatelessWidget {
  const _SettingSwitchRow({
    required this.icon,
    required this.label,
    required this.note,
    required this.value,
    required this.onChanged,
  });

  final String icon;
  final String label;
  final String note;

  /// `null` = **没读到**（电脑侧没回这个 ns / 连不上）。
  ///
  /// 不许把"不知道"画成"关"：`null == true` 是 `false`，界面于是给出一个
  /// 从未读到过的具体状态（memory.md 第八条教训"生产路径上的假数据"）。
  /// 未读到时**不画开关**，trailing 写"未读到" —— 与旁边三项同一个口径。
  final bool? value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final known = value;
    if (known == null) {
      return ListTile(
        dense: true,
        leading: DshIcon(icon, size: 18, color: c.labelSecondary),
        title: Text(
          label,
          style: TextStyle(fontSize: 14, color: c.labelPrimary),
        ),
        subtitle: Text(
          note,
          style: TextStyle(fontSize: 11, color: c.labelTertiary),
        ),
        trailing: Text(
          '未读到',
          style: TextStyle(fontSize: 13, color: c.labelCaption),
        ),
      );
    }
    // 开关用项目基线那一枚（`ui/dsh_switch.dart`，原型 `.settings-toggle`）：
    // `SwitchListTile.adaptive` 按 M3 画 52×32，与本页 14px 标题 / 11px 说明不同比例。
    return ListTile(
      dense: true,
      leading: DshIcon(icon, size: 18, color: c.labelSecondary),
      title: Text(label, style: TextStyle(fontSize: 14, color: c.labelPrimary)),
      subtitle: Text(
        note,
        style: TextStyle(fontSize: 11, color: c.labelTertiary),
      ),
      trailing: DshSwitch(
        checked: known,
        label: label,
        enabled: onChanged != null,
        onChanged: (next) => onChanged?.call(next),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 16, 6, 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: c.labelCaption,
        ),
      ),
    );
  }
}

/// 偏好组下方的一行小字（说清这一组的边界）。
class _PrefNote extends StatelessWidget {
  const _PrefNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, height: 17 / 11, color: c.labelTertiary),
      ),
    );
  }
}

/// 透明度的滑杆（在 sheet 里，**拖动即生效**）。
///
/// 没有下限、没有说明文字：`0%`（表面实心）到 `100%`（只剩壁纸）都可用。
/// 为什么自己存一份 `_value`：滑杆跟手要靠本地状态，而真值在
/// `ThemeController`（经 `onChanged` 写回）。两者同步的代价只是一次 `setState`，
/// 换来拖动时不掉帧、不跳。
class _TransparencySlider extends StatefulWidget {
  const _TransparencySlider({required this.initial, required this.onChanged});

  final int initial;
  final Future<void> Function(int) onChanged;

  @override
  State<_TransparencySlider> createState() => _TransparencySliderState();
}

class _TransparencySliderState extends State<_TransparencySlider> {
  late double _value = widget.initial.toDouble();

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            transparencyLabel(_value.round()),
            style: TextStyle(fontSize: 13, color: c.labelCaption),
          ),
        ),
        Slider(
          value: _value,
          // 区间与档位都来自 `model/appearance.dart`，不在这里写第二份数。
          min: kTransparencyOpaque.toDouble(),
          max: kTransparencyMax.toDouble(),
          // 1% 一格：拖到哪儿就是哪儿，落盘的整数百分数不会与显示打架。
          divisions: kTransparencyMax - kTransparencyOpaque,
          label: transparencyLabel(_value.round()),
          activeColor: c.accentBlue,
          inactiveColor: c.layer3,
          onChanged: (value) {
            setState(() => _value = value);
            unawaited(widget.onChanged(value.round()));
          },
        ),
      ],
    );
  }
}

/// 模型组：只读展示电脑侧真值 + 拉取失败的 provider。
class _ModelSection extends StatelessWidget {
  const _ModelSection({required this.app});

  final AppModel app;

  @override
  Widget build(BuildContext context) {
    final catalog = app.modelCatalog;
    final current = app.currentModel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroupCard(
          children: [
            SettingsRow(
              icon: 'sparkle',
              label: '当前模型',
              value: current == null
                  ? '未选择'
                  : '${catalog?.displayNameOf(provider: current.provider, model: current.model) ?? current.label} · ${current.provider}',
            ),
            if (catalog != null)
              SettingsRow(
                icon: 'listPen',
                label: '可用模型',
                value:
                    '${catalog.allEntries.length} 个 · '
                    '${catalog.groups.length} 个 provider',
              ),
            for (final failure
                in catalog?.failures ?? const <ModelCatalogFailure>[])
              SettingsRow(
                icon: 'warningTriangle',
                label: '${failure.name} 拉取失败',
                value: failure.message,
              ),
          ],
        ),
        const _PrefNote('提供商与密钥在电脑上改。'),
      ],
    );
  }
}
