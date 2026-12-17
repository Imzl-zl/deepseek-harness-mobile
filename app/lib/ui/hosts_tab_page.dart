/// 电脑与连接 Tab 页（Crisp Ocean Craft v3）。
///
/// 消费现有 `PairingStore.hosts()` 与 `AppModel` 连接真值，不另存电脑清单。
/// 保证在任意连接状态下 ≤2 步可达「重新配对」与「连接方式」管理页。
///
/// Note: 首页 3 Tab 架构与电脑页规格见
/// `.agents/notes/implemented/2026-12-16-ui-redesign-v3-ocean-craft.md`。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../data/app_model.dart';
import '../model/chat_item.dart';
import '../platform/pairing_store.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import '../theme/dsh_theme.dart';
import '../theme/dsh_type.dart';
import 'connection_mode_page.dart';
import 'connection_summary_block.dart';
import 'dsh_state_dot.dart';

/// 一级「电脑」Tab：展示已配对电脑卡片、当前链路与配对入口。
class HostsTabPage extends StatelessWidget {
  const HostsTabPage({
    super.key,
    required this.app,
    required this.paired,
    required this.hosts,
    required this.currentHostId,
    required this.onAddHost,
    required this.onSwitchHost,
    required this.onRePair,
    required this.onDisconnect,
    this.onScanDirect,
  });

  final AppModel app;
  final bool paired;
  final List<PairedHost> hosts;
  final String? currentHostId;
  final VoidCallback onAddHost;
  final ValueChanged<String> onSwitchHost;
  final VoidCallback onRePair;
  final VoidCallback onDisconnect;

  /// 同机换 WiFi 扫码更新直连（保留配对；`null` = 不摆这一枚）。
  final VoidCallback? onScanDirect;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final currentHost = _findCurrentHost();
    final otherHosts = [
      for (final h in hosts)
        if (h.hostId != currentHostId) h,
    ];

    return ColoredBox(
      color: c.sidebar,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _Header(onAddHost: onAddHost),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 108),
                children: [
                  if (!paired || currentHost == null)
                    _EmptyUnpairedCard(onPair: onAddHost)
                  else ...[
                    const _SectionLabel('当前连接'),
                    _CurrentHostCard(
                      app: app,
                      host: currentHost,
                      onOpenMode: () => unawaited(
                        openConnectionModePage(
                          context,
                          app,
                          onScanDirect: onScanDirect,
                        ),
                      ),
                      onScanDirect: onScanDirect,
                      onReconnect: () => unawaited(reconnectNow(context, app)),
                      onRePair: onRePair,
                      onDisconnect: onDisconnect,
                    ),
                  ],
                  if (otherHosts.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    _SectionLabel('其他已配对电脑（${otherHosts.length}）'),
                    for (final host in otherHosts)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _OtherHostCard(
                          host: host,
                          onTap: () => onSwitchHost(host.hostId),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  PairedHost? _findCurrentHost() {
    final id = currentHostId;
    if (id == null) return null;
    for (final host in hosts) {
      if (host.hostId == id) return host;
    }
    return PairedHost(hostId: id, name: app.hostName);
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.onAddHost});

  final VoidCallback onAddHost;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '电脑',
              style: TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                color: c.labelPrimary,
              ),
            ),
          ),
          Semantics(
            button: true,
            label: '扫码配对电脑',
            child: Tooltip(
              message: '扫码配对电脑',
              child: Material(
                color: c.accentBlue,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onAddHost,
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Center(
                      child: DshIcon('plus', size: 18, color: c.onAccent),
                    ),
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

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: context.dshType.caption,
          fontWeight: FontWeight.w600,
          color: c.labelCaption,
        ),
      ),
    );
  }
}

class _CurrentHostCard extends StatelessWidget {
  const _CurrentHostCard({
    required this.app,
    required this.host,
    required this.onOpenMode,
    required this.onReconnect,
    required this.onRePair,
    required this.onDisconnect,
    this.onScanDirect,
  });

  final AppModel app;
  final PairedHost host;
  final VoidCallback onOpenMode;
  final VoidCallback onReconnect;
  final VoidCallback onRePair;
  final VoidCallback onDisconnect;
  final VoidCallback? onScanDirect;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final online = app.connection == ConnectionStateView.serving;
    final dotState = dotStateOf(app.connection);
    final routeLabel = app.onP2p
        ? 'P2P 直连'
        : (app.activeEndpoint == null
              ? connectionLabel(app.connection)
              : endpointKindLabel(app.activeEndpoint!.kind));
    final version = app.dshVersion;
    final metaParts = <String>[
      routeLabel,
      if (version != null && version.isNotEmpty) 'DSH $version',
      host.shortCode,
    ];
    final summary = connectionSummary(
      state: app.connection,
      active: app.activeEndpoint,
      endpoints: app.endpoints,
      attemptOf: app.attemptOf,
      hint: app.connectionHint,
      userDisconnected: app.userDisconnected,
    );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.layer1,
        borderRadius: BorderRadius.circular(DshRadius.lg),
        border: Border.all(
          color: online ? c.accentBlue.withValues(alpha: 0.45) : c.borderL2,
          width: online ? 1.2 : 0.8,
        ),
        boxShadow: c.cardShadows,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              DshStateDot(dotState),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  app.hostName?.isNotEmpty == true ? app.hostName! : host.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: c.labelPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: online ? c.brandSoft : c.layer2,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  online ? '使用中' : connectionLabel(app.connection),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: online ? c.brandInk : c.labelSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            metaParts.join(' · '),
            style: TextStyle(
              fontSize: context.dshType.caption,
              color: c.labelTertiary,
              fontFeatures: DshType.tabularFigures,
            ),
          ),
          if (summary.note case final note?) ...[
            const SizedBox(height: 6),
            Text(
              note,
              style: TextStyle(
                fontSize: context.dshType.caption,
                color: c.labelSecondary,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _ActionPill(
                icon: 'slidersTwo',
                label: '连接方式 · ${app.routePolicy.label}',
                onTap: onOpenMode,
                emphasized: true,
              ),
              if (onScanDirect != null)
                _ActionPill(icon: 'globe', label: '扫码直连', onTap: onScanDirect!),
              _ActionPill(icon: 'refresh', label: '重新连接', onTap: onReconnect),
              _ActionPill(icon: 'link', label: '重新配对', onTap: onRePair),
              if (online)
                _ActionPill(
                  icon: 'close',
                  label: '断开连接',
                  onTap: onDisconnect,
                  danger: true,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OtherHostCard extends StatelessWidget {
  const _OtherHostCard({required this.host, required this.onTap});

  final PairedHost host;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Material(
      color: c.layer1,
      borderRadius: BorderRadius.circular(DshRadius.lg),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(DshRadius.lg),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(DshRadius.lg),
            border: Border.all(color: c.borderL2, width: 0.7),
            boxShadow: c.cardShadows,
          ),
          child: Row(
            children: [
              const DshStateDot(DshStateDotState.idle),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      host.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: c.labelPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${host.shortCode} · 点击切换',
                      style: TextStyle(
                        fontSize: context.dshType.caption,
                        color: c.labelCaption,
                        fontFeatures: DshType.tabularFigures,
                      ),
                    ),
                  ],
                ),
              ),
              DshIcon('chevronRight', size: 15, color: c.labelCaption),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyUnpairedCard extends StatelessWidget {
  const _EmptyUnpairedCard({required this.onPair});

  final VoidCallback onPair;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: c.layer1,
        borderRadius: BorderRadius.circular(DshRadius.lg),
        border: Border.all(color: c.borderL2, width: 0.8),
        boxShadow: c.cardShadows,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              DshIcon('link', size: 18, color: c.accentBlue),
              const SizedBox(width: 8),
              Text(
                '尚未配对电脑',
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                  color: c.labelPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '在电脑端 DeepSeek Harness 侧栏打开「手机」面板出示二维码，扫码完成端到端加密配对。',
            style: TextStyle(
              fontSize: context.dshType.secondary,
              color: c.labelSecondary,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: onPair,
            style: FilledButton.styleFrom(
              backgroundColor: c.accentBlue,
              foregroundColor: c.onAccent,
              minimumSize: const Size(double.infinity, 44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(DshRadius.md),
              ),
            ),
            child: const Text('扫码配对电脑'),
          ),
        ],
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.emphasized = false,
    this.danger = false,
  });

  final String icon;
  final String label;
  final VoidCallback onTap;
  final bool emphasized;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final bg = danger
        ? c.stateErrorSoft
        : (emphasized ? c.brandSoft : c.layer2);
    final fg = danger ? c.error : (emphasized ? c.brandInk : c.labelSecondary);
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 36),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DshIcon(icon, size: 13, color: fg),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
