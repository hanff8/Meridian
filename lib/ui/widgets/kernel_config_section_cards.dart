import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/meridian_glass.dart';
import '../theme/meridian_theme.dart';
import 'meridian_components.dart';
import 'region_flag_badge.dart';

// ---------------------------------------------------------------------------
// 1. 通用分段卡片外壳
// ---------------------------------------------------------------------------

/// 卡片式内核配置检查器的统一顶层分段容器。
///
/// 始终使用 [MeridianCardSurface.solid] 实色表层，避免在滚动列表中嵌套玻璃着色器。
class KernelConfigSectionCardShell extends StatelessWidget {
  const KernelConfigSectionCardShell({
    super.key,
    required this.icon,
    this.iconColor,
    required this.title,
    required this.jsonKey,
    this.badgeText,
    this.badgeFg,
    this.badgeBg,
    this.extraPills = const [],
    this.actions = const [],
    required this.child,
    this.highlighted = false,
    this.highlightColor,
    this.glassTier = MeridianGlassTier.primary,
  });

  final IconData icon;
  final Color? iconColor;
  final String title;
  final String jsonKey;
  final String? badgeText;
  final Color? badgeFg;
  final Color? badgeBg;
  final List<Widget> extraPills;
  final List<Widget> actions;
  final Widget child;
  final bool highlighted;
  final Color? highlightColor;
  final MeridianGlassTier glassTier;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final compact = MeridianTheme.isCompact(context);
    final resolvedIconColor = iconColor ?? mc.accent;

    return MeridianCard(
      surface: MeridianCardSurface.solid,
      glassTier: glassTier,
      highlighted: highlighted,
      highlightColor: highlightColor,
      radius: MeridianTheme.radiusCard,
      padding: EdgeInsets.all(compact ? 14 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 520;
              final titleCluster = Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: resolvedIconColor.withValues(alpha: 0.13),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(icon, size: 17, color: resolvedIconColor),
                  ),
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: mc.inkPrimary,
                    ),
                  ),
                  MeridianPill(
                    text: jsonKey,
                    mono: true,
                    fg: mc.inkSecondary,
                    bg: mc.surfaceRecessed,
                    borderColor: mc.border,
                  ),
                  if (badgeText != null && badgeText!.isNotEmpty)
                    MeridianPill(
                      text: badgeText!,
                      fg: badgeFg ?? resolvedIconColor,
                      bg: badgeBg ?? resolvedIconColor.withValues(alpha: 0.12),
                    ),
                  ...extraPills,
                ],
              );

              if (actions.isEmpty) {
                return titleCluster;
              }

              final actionCluster = Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actions,
              );

              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    titleCluster,
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: actionCluster,
                    ),
                  ],
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: titleCluster),
                  const SizedBox(width: 10),
                  actionCluster,
                ],
              );
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, thickness: 1, color: mc.borderSubtle),
          ),
          child,
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 2. 日志配置卡片 (log)
// ---------------------------------------------------------------------------

typedef KernelConfigLogChanged = void Function({
  String? level,
  bool? timestamp,
  bool? disabled,
  String? output,
});

class KernelConfigLogCard extends StatelessWidget {
  const KernelConfigLogCard({
    super.key,
    required this.config,
    required this.onChanged,
    this.onDeleteSection,
  });

  static const List<String> logLevels = <String>[
    'trace',
    'debug',
    'info',
    'warn',
    'error',
    'fatal',
  ];

  final Map<String, dynamic> config;
  final KernelConfigLogChanged onChanged;
  final VoidCallback? onDeleteSection;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final currentLevel = _asNonEmptyString(config['level']) ?? 'info';
    final timestamp = config['timestamp'] == true;
    final disabled = config['disabled'] == true;
    final output = _asString(config['output']);

    return KernelConfigSectionCardShell(
      icon: Icons.article_outlined,
      iconColor: mc.accent,
      title: '日志',
      jsonKey: 'log',
      badgeText: disabled ? '已禁用' : currentLevel,
      badgeFg: disabled ? mc.inkMuted : mc.accent,
      badgeBg: disabled ? mc.surfaceRecessed : mc.accentSoft,
      actions: [
        if (onDeleteSection != null)
          _DeleteSectionButton(
            tooltip: '删除 log 字段',
            onPressed: onDeleteSection!,
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _FieldLabel('日志级别'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final level in logLevels)
                ChoiceChip(
                  key: ValueKey('log-level-$level'),
                  label: Text(
                    level,
                    style: MeridianTheme.mono(
                      size: 12,
                      weight: level == currentLevel
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: level == currentLevel
                          ? Theme.of(context).colorScheme.onSecondaryContainer
                          : mc.inkSecondary,
                    ),
                  ),
                  selected: level == currentLevel,
                  onSelected: (selected) {
                    if (selected && level != currentLevel) {
                      onChanged(level: level);
                    }
                  },
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              _SwitchTile(
                key: const ValueKey('log-timestamp-switch'),
                label: '时间戳',
                value: timestamp,
                onChanged: (value) => onChanged(timestamp: value),
              ),
              _SwitchTile(
                key: const ValueKey('log-disabled-switch'),
                label: '禁用日志',
                value: disabled,
                onChanged: (value) => onChanged(disabled: value),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _InlineApplyTextField(
            key: const ValueKey('log-output-field'),
            label: '输出路径',
            hintText: '留空使用默认输出',
            value: output,
            mono: true,
            onApply: (value) => onChanged(output: value),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 3. 入站配置卡片 (inbounds)
// ---------------------------------------------------------------------------

class KernelConfigInboundsCard extends StatelessWidget {
  const KernelConfigInboundsCard({
    super.key,
    required this.inbounds,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
    this.takeoverNote,
    this.onDeleteSection,
  });

  final List<Map<String, dynamic>> inbounds;
  final VoidCallback onAdd;
  final ValueChanged<int> onEdit;
  final ValueChanged<int> onDelete;
  final String? takeoverNote;
  final VoidCallback? onDeleteSection;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;

    return KernelConfigSectionCardShell(
      icon: Icons.input_rounded,
      iconColor: mc.signalUp,
      title: '入站',
      jsonKey: 'inbounds',
      badgeText: '${inbounds.length} 个',
      extraPills: [
        if (takeoverNote != null && takeoverNote!.trim().isNotEmpty)
          MeridianPill(
            text: takeoverNote!.trim(),
            icon: Icons.swap_horiz_rounded,
            fg: mc.warning,
            bg: mc.warningSoft,
            borderColor: mc.warning.withValues(alpha: 0.3),
          ),
      ],
      actions: [
        _AddActionButton(
          key: const ValueKey('inbounds-add-btn'),
          label: '添加入站',
          onPressed: onAdd,
        ),
        if (onDeleteSection != null)
          _DeleteSectionButton(
            tooltip: '删除 inbounds 字段',
            onPressed: onDeleteSection!,
          ),
      ],
      child: inbounds.isEmpty
          ? const _InlineEmptyPlaceholder(
              icon: Icons.input_rounded,
              text: '暂无入站配置',
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < inbounds.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _InboundSubCard(
                    index: i,
                    inbound: inbounds[i],
                    onEdit: () => onEdit(i),
                    onDelete: () => onDelete(i),
                  ),
                ],
              ],
            ),
    );
  }
}

class _InboundSubCard extends StatelessWidget {
  const _InboundSubCard({
    required this.index,
    required this.inbound,
    required this.onEdit,
    required this.onDelete,
  });

  final int index;
  final Map<String, dynamic> inbound;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final tag = _asNonEmptyString(inbound['tag']) ?? 'inbound-${index + 1}';
    final type = _asNonEmptyString(inbound['type']) ?? 'unknown';
    final summary = _formatInboundSummary(inbound, type);
    final typeColor = type == 'tun' ? mc.accent : mc.signalUp;

    return _SubItemCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      tag,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                    MeridianPill(
                      text: type,
                      mono: true,
                      fg: typeColor,
                      bg: typeColor.withValues(alpha: 0.12),
                    ),
                    if (inbound['sniff'] == true)
                      MeridianPill(
                        text: 'sniff',
                        mono: true,
                        fg: mc.inkSecondary,
                        bg: mc.surface,
                        borderColor: mc.border,
                      ),
                  ],
                ),
                if (summary.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MeridianTheme.mono(
                      size: 12,
                      color: mc.inkSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          _SubItemActionGroup(
            editKey: ValueKey('inbound-edit-$index'),
            deleteKey: ValueKey('inbound-delete-$index'),
            onEdit: onEdit,
            onDelete: onDelete,
          ),
        ],
      ),
    );
  }

  static String _formatInboundSummary(Map<String, dynamic> map, String type) {
    if (type == 'tun') {
      final parts = <String>[];
      final iface = _asNonEmptyString(map['interface_name']);
      if (iface != null) parts.add(iface);

      final cidrs = <String>[
        ..._asStringList(map['address']),
        ..._asStringList(map['inet4_address']),
      ];
      if (cidrs.isNotEmpty) parts.add(cidrs.join(', '));

      final mtu = map['mtu'];
      if (mtu != null) parts.add('MTU $mtu');

      final stack = _asNonEmptyString(map['stack']);
      if (stack != null) parts.add(stack);

      if (map['auto_route'] == true) parts.add('auto_route');
      if (map['strict_route'] == true) parts.add('strict_route');
      return parts.join(' · ');
    }

    final listen = _asNonEmptyString(map['listen']);
    final port = map['listen_port'];
    if (listen != null && port != null) return '$listen:$port';
    if (listen != null) return listen;
    if (port != null) return ':$port';
    return '';
  }
}

// ---------------------------------------------------------------------------
// 4. DNS 配置卡片 (dns)
// ---------------------------------------------------------------------------

typedef KernelConfigDnsGlobalChanged = void Function({
  String? finalServer,
  String? strategy,
  bool? independentCache,
  bool? disableCache,
  bool? reverseMapping,
});

class KernelConfigDnsCard extends StatefulWidget {
  const KernelConfigDnsCard({
    super.key,
    required this.config,
    required this.dnsServerTags,
    required this.onGlobalChanged,
    required this.onAddServer,
    required this.onEditServer,
    required this.onDeleteServer,
    required this.onAddRule,
    required this.onEditRule,
    required this.onDeleteRule,
    this.onReorderRule,
    this.summarizeRule,
    this.onDeleteSection,
  });

  static const List<String> strategies = <String>[
    'prefer_ipv4',
    'prefer_ipv6',
    'ipv4_only',
    'ipv6_only',
  ];

  static const int initialRuleLimit = 20;

  final Map<String, dynamic> config;
  final List<String> dnsServerTags;
  final KernelConfigDnsGlobalChanged onGlobalChanged;
  final VoidCallback onAddServer;
  final ValueChanged<int> onEditServer;
  final ValueChanged<int> onDeleteServer;
  final VoidCallback onAddRule;
  final ValueChanged<int> onEditRule;
  final ValueChanged<int> onDeleteRule;
  final void Function(int oldIndex, int newIndex)? onReorderRule;
  final String Function(Map<String, dynamic> rule)? summarizeRule;
  final VoidCallback? onDeleteSection;

  @override
  State<KernelConfigDnsCard> createState() => _KernelConfigDnsCardState();
}

class _KernelConfigDnsCardState extends State<KernelConfigDnsCard> {
  bool _rulesExpanded = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final config = widget.config;
    final servers = _asMapList(config['servers']);
    final rules = _asMapList(config['rules']);
    final finalServer = _asNonEmptyString(config['final']);
    final strategy = _asNonEmptyString(config['strategy']);
    final independentCache = config['independent_cache'] == true;
    final disableCache = config['disable_cache'] == true;
    final reverseMapping = config['reverse_mapping'] == true;
    final fakeIpInfo = _resolveFakeIpSummary(config, servers);

    final visibleRuleCount = _rulesExpanded
        ? rules.length
        : rules.length.clamp(0, KernelConfigDnsCard.initialRuleLimit);

    return KernelConfigSectionCardShell(
      icon: Icons.dns_outlined,
      iconColor: mc.accentEnd,
      title: 'DNS',
      jsonKey: 'dns',
      badgeText: '${servers.length} 服务器 · ${rules.length} 规则',
      extraPills: [
        MeridianPill(
          text: fakeIpInfo.label,
          mono: fakeIpInfo.mono,
          dotColor: fakeIpInfo.enabled ? mc.signalUp : mc.inkMuted,
          fg: fakeIpInfo.enabled ? mc.signalUp : mc.inkSecondary,
          bg: fakeIpInfo.enabled ? mc.signalUpSoft : mc.surfaceRecessed,
        ),
      ],
      actions: [
        if (widget.onDeleteSection != null)
          _DeleteSectionButton(
            tooltip: '删除 dns 字段',
            onPressed: widget.onDeleteSection!,
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _ResponsivePairRow(
            first: _CompactDropdownField(
              key: const ValueKey('dns-final-dropdown'),
              label: '默认服务器 (final)',
              value: finalServer,
              options: widget.dnsServerTags,
              emptyLabel: '未指定',
              onChanged: (value) => widget.onGlobalChanged(finalServer: value),
            ),
            second: _CompactDropdownField(
              key: const ValueKey('dns-strategy-dropdown'),
              label: '解析策略 (strategy)',
              value: strategy,
              options: KernelConfigDnsCard.strategies,
              emptyLabel: '默认',
              onChanged: (value) => widget.onGlobalChanged(strategy: value),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              _SwitchTile(
                key: const ValueKey('dns-independent-cache-switch'),
                label: 'independent_cache',
                mono: true,
                value: independentCache,
                onChanged: (value) =>
                    widget.onGlobalChanged(independentCache: value),
              ),
              _SwitchTile(
                key: const ValueKey('dns-disable-cache-switch'),
                label: 'disable_cache',
                mono: true,
                value: disableCache,
                onChanged: (value) =>
                    widget.onGlobalChanged(disableCache: value),
              ),
              _SwitchTile(
                key: const ValueKey('dns-reverse-mapping-switch'),
                label: 'reverse_mapping',
                mono: true,
                value: reverseMapping,
                onChanged: (value) =>
                    widget.onGlobalChanged(reverseMapping: value),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _SubSectionHeader(
            title: 'DNS 服务器',
            count: servers.length,
            trailing: _AddActionButton(
              key: const ValueKey('dns-add-server-btn'),
              label: '添加服务器',
              onPressed: widget.onAddServer,
            ),
          ),
          const SizedBox(height: 8),
          if (servers.isEmpty)
            const _InlineEmptyPlaceholder(
              icon: Icons.dns_outlined,
              text: '暂无 DNS 服务器',
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < servers.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _DnsServerSubCard(
                    index: i,
                    server: servers[i],
                    onEdit: () => widget.onEditServer(i),
                    onDelete: () => widget.onDeleteServer(i),
                  ),
                ],
              ],
            ),
          const SizedBox(height: 16),
          _SubSectionHeader(
            title: 'DNS 规则',
            count: rules.length,
            trailing: _AddActionButton(
              key: const ValueKey('dns-add-rule-btn'),
              label: '添加 DNS 规则',
              onPressed: widget.onAddRule,
            ),
          ),
          const SizedBox(height: 8),
          if (rules.isEmpty)
            const _InlineEmptyPlaceholder(
              icon: Icons.rule_rounded,
              text: '暂无 DNS 规则',
            )
          else ...[
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < visibleRuleCount; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _RuleSubCard(
                    keyPrefix: 'dns-rule',
                    index: i,
                    total: rules.length,
                    rule: rules[i],
                    isDns: true,
                    summary: widget.summarizeRule != null
                        ? widget.summarizeRule!(rules[i])
                        : _defaultSummarizeRule(rules[i], isDns: true),
                    onMoveUp: widget.onReorderRule != null && i > 0
                        ? () => widget.onReorderRule!(i, i - 1)
                        : null,
                    onMoveDown:
                        widget.onReorderRule != null && i < rules.length - 1
                        ? () => widget.onReorderRule!(i, i + 1)
                        : null,
                    onEdit: () => widget.onEditRule(i),
                    onDelete: () => widget.onDeleteRule(i),
                  ),
                ],
              ],
            ),
            if (rules.length > KernelConfigDnsCard.initialRuleLimit) ...[
              const SizedBox(height: 8),
              _ExpandToggleButton(
                key: const ValueKey('dns-rules-expand-toggle'),
                expanded: _rulesExpanded,
                totalCount: rules.length,
                unitLabel: '条',
                onPressed: () =>
                    setState(() => _rulesExpanded = !_rulesExpanded),
              ),
            ],
          ],
        ],
      ),
    );
  }

  static ({bool enabled, String label, bool mono}) _resolveFakeIpSummary(
    Map<String, dynamic> dns,
    List<Map<String, dynamic>> servers,
  ) {
    final legacyFakeIp = dns['fakeip'];
    if (legacyFakeIp is Map) {
      final enabled = legacyFakeIp['enabled'] == true;
      final v4 = _asNonEmptyString(legacyFakeIp['inet4_range']);
      if (enabled && v4 != null) {
        return (enabled: true, label: 'FakeIP $v4', mono: true);
      }
      if (enabled) {
        return (enabled: true, label: 'FakeIP 已启用', mono: false);
      }
    }

    for (final server in servers) {
      if (_asNonEmptyString(server['type']) == 'fakeip') {
        final v4 = _asNonEmptyString(server['inet4_range']);
        final v6 = _asNonEmptyString(server['inet6_range']);
        final range = v4 ?? v6;
        if (range != null) {
          return (enabled: true, label: 'FakeIP $range', mono: true);
        }
        return (enabled: true, label: 'FakeIP 已配置', mono: false);
      }
    }
    return (enabled: false, label: 'FakeIP 未启用', mono: false);
  }
}

class _DnsServerSubCard extends StatelessWidget {
  const _DnsServerSubCard({
    required this.index,
    required this.server,
    required this.onEdit,
    required this.onDelete,
  });

  final int index;
  final Map<String, dynamic> server;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final tag = _asNonEmptyString(server['tag']) ?? 'dns-${index + 1}';
    final type = _asNonEmptyString(server['type']) ?? 'auto';
    final endpoint = _formatDnsEndpoint(server);
    final detour = _asNonEmptyString(server['detour']);
    final resolver = _asNonEmptyString(server['domain_resolver']);

    return _SubItemCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      tag,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                    MeridianPill(
                      text: type,
                      mono: true,
                      fg: mc.accentEnd,
                      bg: mc.accentEnd.withValues(alpha: 0.12),
                    ),
                    if (detour != null)
                      MeridianPill(
                        text: 'detour: $detour',
                        mono: true,
                        fg: mc.inkSecondary,
                        bg: mc.surface,
                        borderColor: mc.border,
                      ),
                    if (resolver != null)
                      MeridianPill(
                        text: 'resolver: $resolver',
                        mono: true,
                        fg: mc.inkSecondary,
                        bg: mc.surface,
                        borderColor: mc.border,
                      ),
                  ],
                ),
                if (endpoint.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    endpoint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeridianTheme.mono(
                      size: 12,
                      color: mc.inkSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          _SubItemActionGroup(
            editKey: ValueKey('dns-server-edit-$index'),
            deleteKey: ValueKey('dns-server-delete-$index'),
            onEdit: onEdit,
            onDelete: onDelete,
          ),
        ],
      ),
    );
  }

  static String _formatDnsEndpoint(Map<String, dynamic> server) {
    final host = _asNonEmptyString(server['server']);
    if (host != null) {
      final port = server['server_port'];
      final path = _asNonEmptyString(server['path']) ?? '';
      return port != null ? '$host:$port$path' : '$host$path';
    }
    final address = _asNonEmptyString(server['address']);
    if (address != null) return address;
    final v4 = _asNonEmptyString(server['inet4_range']);
    final v6 = _asNonEmptyString(server['inet6_range']);
    return [?v4, ?v6].join(' · ');
  }
}

// ---------------------------------------------------------------------------
// 5. 出站与策略组卡片 (outbounds)
// ---------------------------------------------------------------------------

class KernelConfigOutboundsCard extends StatefulWidget {
  const KernelConfigOutboundsCard({
    super.key,
    required this.outbounds,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
    this.onDeleteSection,
  });

  static const int initialOutboundLimit = 12;

  final List<Map<String, dynamic>> outbounds;
  final VoidCallback onAdd;
  final ValueChanged<int> onEdit;
  final ValueChanged<int> onDelete;
  final VoidCallback? onDeleteSection;

  @override
  State<KernelConfigOutboundsCard> createState() =>
      _KernelConfigOutboundsCardState();
}

class _KernelConfigOutboundsCardState extends State<KernelConfigOutboundsCard> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _nodesExpanded = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final groups = <({int index, Map<String, dynamic> map})>[];
    final nodes = <({int index, Map<String, dynamic> map})>[];
    final bases = <({int index, Map<String, dynamic> map})>[];

    for (var i = 0; i < widget.outbounds.length; i++) {
      final map = widget.outbounds[i];
      final type = (_asNonEmptyString(map['type']) ?? '').toLowerCase();
      if (type == 'selector' || type == 'urltest') {
        groups.add((index: i, map: map));
      } else if (type == 'direct' || type == 'block' || type == 'dns') {
        bases.add((index: i, map: map));
      } else {
        nodes.add((index: i, map: map));
      }
    }

    final query = _searchCtrl.text.trim().toLowerCase();
    final combined = <({int index, Map<String, dynamic> map, bool isBase})>[
      for (final entry in nodes) (index: entry.index, map: entry.map, isBase: false),
      for (final entry in bases) (index: entry.index, map: entry.map, isBase: true),
    ];
    final filtered = query.isEmpty
        ? combined
        : combined.where((entry) {
            final tag = _asString(entry.map['tag']).toLowerCase();
            final type = _asString(entry.map['type']).toLowerCase();
            final server = _asString(entry.map['server']).toLowerCase();
            final port = _asString(entry.map['server_port']).toLowerCase();
            return tag.contains(query) ||
                type.contains(query) ||
                server.contains(query) ||
                port.contains(query);
          }).toList();

    final visibleCount = _nodesExpanded
        ? filtered.length
        : filtered.length.clamp(0, KernelConfigOutboundsCard.initialOutboundLimit);

    return KernelConfigSectionCardShell(
      icon: Icons.alt_route_rounded,
      iconColor: mc.accent,
      title: '出站与策略组',
      jsonKey: 'outbounds',
      badgeText: '${groups.length} 组 · ${nodes.length} 节点 · ${bases.length} 基础',
      actions: [
        _AddActionButton(
          key: const ValueKey('outbounds-add-btn'),
          label: '添加出站',
          onPressed: widget.onAdd,
        ),
        if (widget.onDeleteSection != null)
          _DeleteSectionButton(
            tooltip: '删除 outbounds 字段',
            onPressed: widget.onDeleteSection!,
          ),
      ],
      child: widget.outbounds.isEmpty
          ? const _InlineEmptyPlaceholder(
              icon: Icons.alt_route_rounded,
              text: '暂无出站配置',
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (groups.isNotEmpty) ...[
                  _SubSectionHeader(title: '策略组', count: groups.length),
                  const SizedBox(height: 8),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final twoCol = constraints.maxWidth >= 680;
                      if (!twoCol) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var i = 0; i < groups.length; i++) ...[
                              if (i > 0) const SizedBox(height: 8),
                              _OutboundGroupCard(
                                index: groups[i].index,
                                outbound: groups[i].map,
                                onEdit: () => widget.onEdit(groups[i].index),
                                onDelete: () =>
                                    widget.onDelete(groups[i].index),
                              ),
                            ],
                          ],
                        );
                      }

                      final rows = <Widget>[];
                      for (var i = 0; i < groups.length; i += 2) {
                        if (i > 0) rows.add(const SizedBox(height: 8));
                        final first = groups[i];
                        final hasSecond = i + 1 < groups.length;
                        final second = hasSecond ? groups[i + 1] : null;
                        rows.add(
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: _OutboundGroupCard(
                                  index: first.index,
                                  outbound: first.map,
                                  onEdit: () => widget.onEdit(first.index),
                                  onDelete: () => widget.onDelete(first.index),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: second == null
                                    ? const SizedBox.shrink()
                                    : _OutboundGroupCard(
                                        index: second.index,
                                        outbound: second.map,
                                        onEdit: () =>
                                            widget.onEdit(second.index),
                                        onDelete: () =>
                                            widget.onDelete(second.index),
                                      ),
                              ),
                            ],
                          ),
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: rows,
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                ],
                _SubSectionHeader(
                  title: '代理与基础出站',
                  count: combined.length,
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('outbounds-search-field'),
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  style: TextStyle(fontSize: 13.5, color: mc.inkPrimary),
                  decoration: InputDecoration(
                    hintText: '搜索节点名称、协议或服务器',
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: mc.inkMuted,
                    ),
                    suffixIcon: _searchCtrl.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清空搜索',
                            icon: const Icon(Icons.close_rounded, size: 17),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() {});
                            },
                          ),
                  ),
                ),
                const SizedBox(height: 10),
                if (filtered.isEmpty)
                  const _InlineEmptyPlaceholder(
                    icon: Icons.search_off_rounded,
                    text: '未找到匹配的出站',
                  )
                else ...[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < visibleCount; i++) ...[
                        if (i > 0) const SizedBox(height: 6),
                        _OutboundNodeRow(
                          index: filtered[i].index,
                          outbound: filtered[i].map,
                          isBase: filtered[i].isBase,
                          onEdit: () => widget.onEdit(filtered[i].index),
                          onDelete: () => widget.onDelete(filtered[i].index),
                        ),
                      ],
                    ],
                  ),
                  if (filtered.length >
                      KernelConfigOutboundsCard.initialOutboundLimit) ...[
                    const SizedBox(height: 8),
                    _ExpandToggleButton(
                      key: const ValueKey('outbounds-nodes-expand-toggle'),
                      expanded: _nodesExpanded,
                      totalCount: filtered.length,
                      unitLabel: '个节点',
                      onPressed: () =>
                          setState(() => _nodesExpanded = !_nodesExpanded),
                    ),
                  ],
                ],
              ],
            ),
    );
  }
}

class _OutboundGroupCard extends StatelessWidget {
  const _OutboundGroupCard({
    required this.index,
    required this.outbound,
    required this.onEdit,
    required this.onDelete,
  });

  final int index;
  final Map<String, dynamic> outbound;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final tag = _asNonEmptyString(outbound['tag']) ?? 'group-${index + 1}';
    final type = _asNonEmptyString(outbound['type']) ?? 'selector';
    final defaultTag = _asNonEmptyString(outbound['default']);
    final members = _asStringList(outbound['outbounds']);
    final regionCode = resolveRegionCodeForGroup(tag);
    final previewMembers = members.take(4).toList();
    final remaining = members.length - previewMembers.length;
    final typeColor = type == 'urltest' ? mc.signalUp : mc.accent;

    return _SubItemCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 7,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (regionCode != null)
                      RegionFlagBadge(
                        regionCode: regionCode,
                        size: 20,
                        borderRadius: 5,
                      ),
                    Text(
                      tag,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                    MeridianPill(
                      text: type,
                      mono: true,
                      fg: typeColor,
                      bg: typeColor.withValues(alpha: 0.12),
                    ),
                    MeridianPill(
                      text: '${members.length} 成员',
                      fg: mc.inkSecondary,
                      bg: mc.surface,
                      borderColor: mc.border,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              _SubItemActionGroup(
                editKey: ValueKey('outbound-edit-$index'),
                deleteKey: ValueKey('outbound-delete-$index'),
                onEdit: onEdit,
                onDelete: onDelete,
              ),
            ],
          ),
          if (defaultTag != null || previewMembers.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (defaultTag != null)
                  MeridianPill(
                    text: 'default: $defaultTag',
                    icon: Icons.star_rounded,
                    fg: mc.accent,
                    bg: mc.accentSoft,
                  ),
                for (final member in previewMembers)
                  MeridianPill(
                    text: member,
                    fg: mc.inkSecondary,
                    bg: mc.surface,
                    borderColor: mc.borderSubtle,
                  ),
                if (remaining > 0)
                  MeridianPill(
                    text: '+$remaining',
                    mono: true,
                    fg: mc.inkMuted,
                    bg: mc.surface,
                    borderColor: mc.borderSubtle,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _OutboundNodeRow extends StatelessWidget {
  const _OutboundNodeRow({
    required this.index,
    required this.outbound,
    required this.isBase,
    required this.onEdit,
    required this.onDelete,
  });

  final int index;
  final Map<String, dynamic> outbound;
  final bool isBase;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final tag = _asNonEmptyString(outbound['tag']) ?? 'outbound-${index + 1}';
    final type = _asNonEmptyString(outbound['type']) ?? 'unknown';
    final server = _asNonEmptyString(outbound['server']);
    final port = outbound['server_port'];
    final detour = _asNonEmptyString(outbound['detour']);
    final endpoint = server != null
        ? (port != null ? '$server:$port' : server)
        : (detour != null ? 'detour: $detour' : (isBase ? '基础出站' : ''));

    final typeColor = isBase ? mc.inkSecondary : mc.signalUp;
    final typeBg = isBase ? mc.surface : mc.signalUpSoft;

    return _SubItemCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      tag,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                    MeridianPill(
                      text: type,
                      mono: true,
                      fg: typeColor,
                      bg: typeBg,
                      borderColor: isBase ? mc.border : null,
                    ),
                  ],
                ),
                if (endpoint.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    endpoint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeridianTheme.mono(
                      size: 12,
                      color: mc.inkSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          _SubItemActionGroup(
            editKey: ValueKey('outbound-edit-$index'),
            deleteKey: ValueKey('outbound-delete-$index'),
            onEdit: onEdit,
            onDelete: onDelete,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 6. 路由配置卡片 (route)
// ---------------------------------------------------------------------------

typedef KernelConfigRouteGlobalChanged = void Function({
  String? finalOutbound,
  String? defaultDomainResolver,
  bool? autoDetectInterface,
  bool? findProcess,
  bool? overrideAndroidVpn,
});

class KernelConfigRouteCard extends StatefulWidget {
  const KernelConfigRouteCard({
    super.key,
    required this.config,
    required this.outboundTags,
    required this.dnsServerTags,
    required this.onGlobalChanged,
    required this.onAddRuleSet,
    required this.onEditRuleSet,
    required this.onDeleteRuleSet,
    required this.onAddRule,
    required this.onEditRule,
    required this.onDeleteRule,
    this.onReorderRule,
    this.summarizeRule,
    this.onDeleteSection,
  });

  static const int initialRuleLimit = 20;

  final Map<String, dynamic> config;
  final List<String> outboundTags;
  final List<String> dnsServerTags;
  final KernelConfigRouteGlobalChanged onGlobalChanged;
  final VoidCallback onAddRuleSet;
  final ValueChanged<int> onEditRuleSet;
  final ValueChanged<int> onDeleteRuleSet;
  final VoidCallback onAddRule;
  final ValueChanged<int> onEditRule;
  final ValueChanged<int> onDeleteRule;
  final void Function(int oldIndex, int newIndex)? onReorderRule;
  final String Function(Map<String, dynamic> rule)? summarizeRule;
  final VoidCallback? onDeleteSection;

  @override
  State<KernelConfigRouteCard> createState() => _KernelConfigRouteCardState();
}

class _KernelConfigRouteCardState extends State<KernelConfigRouteCard> {
  bool _rulesExpanded = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final config = widget.config;
    final ruleSets = _asMapList(config['rule_set']);
    final rules = _asMapList(config['rules']);
    final finalOutbound = _asNonEmptyString(config['final']);
    final defaultResolver = _asNonEmptyString(config['default_domain_resolver']);
    final autoDetect = config['auto_detect_interface'] == true;
    final findProcess = config['find_process'] == true;
    final overrideVpn = config['override_android_vpn'] == true;

    final visibleRuleCount = _rulesExpanded
        ? rules.length
        : rules.length.clamp(0, KernelConfigRouteCard.initialRuleLimit);

    return KernelConfigSectionCardShell(
      icon: Icons.route_rounded,
      iconColor: mc.warning,
      title: '路由',
      jsonKey: 'route',
      badgeText: '${ruleSets.length} 规则集 · ${rules.length} 规则',
      actions: [
        if (widget.onDeleteSection != null)
          _DeleteSectionButton(
            tooltip: '删除 route 字段',
            onPressed: widget.onDeleteSection!,
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _ResponsivePairRow(
            first: _CompactDropdownField(
              key: const ValueKey('route-final-dropdown'),
              label: '默认出站 (final)',
              value: finalOutbound,
              options: widget.outboundTags,
              emptyLabel: '未指定',
              onChanged: (value) =>
                  widget.onGlobalChanged(finalOutbound: value),
            ),
            second: _CompactDropdownField(
              key: const ValueKey('route-resolver-dropdown'),
              label: '默认域名解析 (default_domain_resolver)',
              value: defaultResolver,
              options: widget.dnsServerTags,
              emptyLabel: '未指定',
              onChanged: (value) =>
                  widget.onGlobalChanged(defaultDomainResolver: value),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              _SwitchTile(
                key: const ValueKey('route-auto-detect-switch'),
                label: 'auto_detect_interface',
                mono: true,
                value: autoDetect,
                onChanged: (value) =>
                    widget.onGlobalChanged(autoDetectInterface: value),
              ),
              _SwitchTile(
                key: const ValueKey('route-find-process-switch'),
                label: 'find_process',
                mono: true,
                value: findProcess,
                onChanged: (value) =>
                    widget.onGlobalChanged(findProcess: value),
              ),
              _SwitchTile(
                key: const ValueKey('route-override-vpn-switch'),
                label: 'override_android_vpn',
                mono: true,
                value: overrideVpn,
                onChanged: (value) =>
                    widget.onGlobalChanged(overrideAndroidVpn: value),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _SubSectionHeader(
            title: '规则集',
            count: ruleSets.length,
            trailing: _AddActionButton(
              key: const ValueKey('route-add-ruleset-btn'),
              label: '添加规则集',
              onPressed: widget.onAddRuleSet,
            ),
          ),
          const SizedBox(height: 8),
          if (ruleSets.isEmpty)
            const _InlineEmptyPlaceholder(
              icon: Icons.layers_outlined,
              text: '暂无规则集定义',
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < ruleSets.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _RuleSetSubCard(
                    index: i,
                    ruleSet: ruleSets[i],
                    onEdit: () => widget.onEditRuleSet(i),
                    onDelete: () => widget.onDeleteRuleSet(i),
                  ),
                ],
              ],
            ),
          const SizedBox(height: 16),
          _SubSectionHeader(
            title: '路由规则',
            count: rules.length,
            trailing: _AddActionButton(
              key: const ValueKey('route-add-rule-btn'),
              label: '添加路由规则',
              onPressed: widget.onAddRule,
            ),
          ),
          const SizedBox(height: 8),
          if (rules.isEmpty)
            const _InlineEmptyPlaceholder(
              icon: Icons.rule_folder_outlined,
              text: '暂无路由规则',
            )
          else ...[
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < visibleRuleCount; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _RuleSubCard(
                    keyPrefix: 'route-rule',
                    index: i,
                    total: rules.length,
                    rule: rules[i],
                    isDns: false,
                    summary: widget.summarizeRule != null
                        ? widget.summarizeRule!(rules[i])
                        : _defaultSummarizeRule(rules[i], isDns: false),
                    onMoveUp: widget.onReorderRule != null && i > 0
                        ? () => widget.onReorderRule!(i, i - 1)
                        : null,
                    onMoveDown:
                        widget.onReorderRule != null && i < rules.length - 1
                        ? () => widget.onReorderRule!(i, i + 1)
                        : null,
                    onEdit: () => widget.onEditRule(i),
                    onDelete: () => widget.onDeleteRule(i),
                  ),
                ],
              ],
            ),
            if (rules.length > KernelConfigRouteCard.initialRuleLimit) ...[
              const SizedBox(height: 8),
              _ExpandToggleButton(
                key: const ValueKey('route-rules-expand-toggle'),
                expanded: _rulesExpanded,
                totalCount: rules.length,
                unitLabel: '条',
                onPressed: () =>
                    setState(() => _rulesExpanded = !_rulesExpanded),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _RuleSetSubCard extends StatelessWidget {
  const _RuleSetSubCard({
    required this.index,
    required this.ruleSet,
    required this.onEdit,
    required this.onDelete,
  });

  final int index;
  final Map<String, dynamic> ruleSet;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final tag = _asNonEmptyString(ruleSet['tag']) ?? 'rule-set-${index + 1}';
    final type = _asNonEmptyString(ruleSet['type']) ?? 'remote';
    final format = _asNonEmptyString(ruleSet['format']) ?? 'binary';
    final source = type == 'local'
        ? _asNonEmptyString(ruleSet['path'])
        : _asNonEmptyString(ruleSet['url']);
    final isRemote = type == 'remote';

    return _SubItemCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 7,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      tag,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                    MeridianPill(
                      text: type,
                      mono: true,
                      fg: isRemote ? mc.accent : mc.signalUp,
                      bg: isRemote ? mc.accentSoft : mc.signalUpSoft,
                    ),
                    MeridianPill(
                      text: format,
                      mono: true,
                      fg: mc.inkSecondary,
                      bg: mc.surface,
                      borderColor: mc.border,
                    ),
                  ],
                ),
                if (source != null) ...[
                  const SizedBox(height: 5),
                  Text(
                    source,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeridianTheme.mono(
                      size: 12,
                      color: mc.inkSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          _SubItemActionGroup(
            editKey: ValueKey('ruleset-edit-$index'),
            deleteKey: ValueKey('ruleset-delete-$index'),
            onEdit: onEdit,
            onDelete: onDelete,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 7. 实验性功能卡片 (experimental)
// ---------------------------------------------------------------------------

typedef KernelConfigClashApiChanged = void Function({
  String? externalController,
  String? secret,
  String? defaultMode,
  String? externalUi,
});

typedef KernelConfigCacheFileChanged = void Function({
  bool? enabled,
  String? path,
  bool? storeFakeip,
  bool? storeRdrc,
});

class KernelConfigExperimentalCard extends StatefulWidget {
  const KernelConfigExperimentalCard({
    super.key,
    required this.config,
    required this.onClashApiChanged,
    required this.onCacheFileChanged,
    this.onDeleteSection,
  });

  static const List<String> modes = <String>['rule', 'global', 'direct'];

  final Map<String, dynamic> config;
  final KernelConfigClashApiChanged onClashApiChanged;
  final KernelConfigCacheFileChanged onCacheFileChanged;
  final VoidCallback? onDeleteSection;

  @override
  State<KernelConfigExperimentalCard> createState() =>
      _KernelConfigExperimentalCardState();
}

class _KernelConfigExperimentalCardState
    extends State<KernelConfigExperimentalCard> {
  bool _obscureSecret = true;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final clashApi = _asMap(widget.config['clash_api']);
    final cacheFile = _asMap(widget.config['cache_file']);

    final controllerAddr = _asString(clashApi['external_controller']);
    final secret = _asString(clashApi['secret']);
    final defaultMode = _asNonEmptyString(clashApi['default_mode']) ?? 'rule';
    final externalUi = _asString(clashApi['external_ui']);

    final cacheEnabled = cacheFile['enabled'] == true;
    final cachePath = _asString(cacheFile['path']);
    final storeFakeip = cacheFile['store_fakeip'] == true;
    final storeRdrc = cacheFile['store_rdrc'] == true;

    return KernelConfigSectionCardShell(
      icon: Icons.science_outlined,
      iconColor: mc.accent,
      title: '实验性功能',
      jsonKey: 'experimental',
      actions: [
        if (widget.onDeleteSection != null)
          _DeleteSectionButton(
            tooltip: '删除 experimental 字段',
            onPressed: widget.onDeleteSection!,
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const _SubSectionHeader(title: 'Clash API 控制面'),
          const SizedBox(height: 10),
          _ResponsivePairRow(
            first: _InlineApplyTextField(
              key: const ValueKey('exp-clash-controller-field'),
              label: '监听地址 (external_controller)',
              hintText: '127.0.0.1:19090',
              value: controllerAddr,
              mono: true,
              onApply: (value) =>
                  widget.onClashApiChanged(externalController: value),
            ),
            second: _InlineApplyTextField(
              key: const ValueKey('exp-clash-secret-field'),
              label: '访问密钥 (secret)',
              hintText: '可选密钥',
              value: secret,
              mono: true,
              obscureText: _obscureSecret,
              onToggleObscure: () =>
                  setState(() => _obscureSecret = !_obscureSecret),
              onApply: (value) => widget.onClashApiChanged(secret: value),
            ),
          ),
          const SizedBox(height: 12),
          _FieldLabel('默认模式 (default_mode)'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final mode in KernelConfigExperimentalCard.modes)
                ChoiceChip(
                  key: ValueKey('exp-mode-$mode'),
                  label: Text(
                    mode,
                    style: MeridianTheme.mono(
                      size: 12,
                      weight: mode == defaultMode
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: mode == defaultMode
                          ? Theme.of(context).colorScheme.onSecondaryContainer
                          : mc.inkSecondary,
                    ),
                  ),
                  selected: mode == defaultMode,
                  onSelected: (selected) {
                    if (selected && mode != defaultMode) {
                      widget.onClashApiChanged(defaultMode: mode);
                    }
                  },
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: 12),
          _InlineApplyTextField(
            key: const ValueKey('exp-clash-ui-field'),
            label: '外部面板路径 (external_ui)',
            hintText: '留空不启用内置面板目录',
            value: externalUi,
            mono: true,
            onApply: (value) => widget.onClashApiChanged(externalUi: value),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Divider(height: 1, thickness: 1, color: mc.borderSubtle),
          ),
          const _SubSectionHeader(title: 'Cache File 缓存'),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              _SwitchTile(
                key: const ValueKey('exp-cache-enabled-switch'),
                label: '启用缓存',
                value: cacheEnabled,
                onChanged: (value) =>
                    widget.onCacheFileChanged(enabled: value),
              ),
              _SwitchTile(
                key: const ValueKey('exp-cache-fakeip-switch'),
                label: 'store_fakeip',
                mono: true,
                value: storeFakeip,
                onChanged: (value) =>
                    widget.onCacheFileChanged(storeFakeip: value),
              ),
              _SwitchTile(
                key: const ValueKey('exp-cache-rdrc-switch'),
                label: 'store_rdrc',
                mono: true,
                value: storeRdrc,
                onChanged: (value) =>
                    widget.onCacheFileChanged(storeRdrc: value),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _InlineApplyTextField(
            key: const ValueKey('exp-cache-path-field'),
            label: '缓存文件路径 (path)',
            hintText: 'cache.db',
            value: cachePath,
            mono: true,
            onApply: (value) => widget.onCacheFileChanged(path: value),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 8. NTP 配置卡片 (ntp) 与通用顶级字段卡片
// ---------------------------------------------------------------------------

typedef KernelConfigNtpChanged = void Function({
  bool? enabled,
  String? server,
  int? serverPort,
  String? interval,
  String? detour,
  String? domainResolver,
});

class KernelConfigNtpCard extends StatelessWidget {
  const KernelConfigNtpCard({
    super.key,
    required this.config,
    required this.onChanged,
    this.outboundTags = const [],
    this.dnsServerTags = const [],
    this.onDeleteSection,
  });

  final Map<String, dynamic> config;
  final KernelConfigNtpChanged onChanged;
  final List<String> outboundTags;
  final List<String> dnsServerTags;
  final VoidCallback? onDeleteSection;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final enabled = config['enabled'] == true;
    final server = _asString(config['server']);
    final serverPort = config['server_port']?.toString() ?? '';
    final interval = _asString(config['interval']);
    final detour = _asNonEmptyString(config['detour']);
    final domainResolver = _asNonEmptyString(config['domain_resolver']);

    return KernelConfigSectionCardShell(
      icon: Icons.schedule_rounded,
      iconColor: mc.signalUp,
      title: 'NTP 时间同步',
      jsonKey: 'ntp',
      badgeText: enabled ? '已启用' : '已关闭',
      badgeFg: enabled ? mc.signalUp : mc.inkMuted,
      badgeBg: enabled ? mc.signalUpSoft : mc.surfaceRecessed,
      actions: [
        if (onDeleteSection != null)
          _DeleteSectionButton(
            tooltip: '删除 ntp 字段',
            onPressed: onDeleteSection!,
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              _SwitchTile(
                key: const ValueKey('ntp-enabled-switch'),
                label: '启用 NTP',
                value: enabled,
                onChanged: (value) => onChanged(enabled: value),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _ResponsivePairRow(
            first: _InlineApplyTextField(
              key: const ValueKey('ntp-server-field'),
              label: '服务器 (server)',
              hintText: 'time.apple.com',
              value: server,
              mono: true,
              onApply: (value) => onChanged(server: value),
            ),
            second: _InlineApplyTextField(
              key: const ValueKey('ntp-port-field'),
              label: '端口 (server_port)',
              hintText: '123',
              value: serverPort,
              mono: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onApply: (value) {
                final parsed = int.tryParse(value.trim());
                onChanged(serverPort: parsed ?? 0);
              },
            ),
          ),
          const SizedBox(height: 12),
          _ResponsivePairRow(
            first: _InlineApplyTextField(
              key: const ValueKey('ntp-interval-field'),
              label: '同步间隔 (interval)',
              hintText: '30m',
              value: interval,
              mono: true,
              onApply: (value) => onChanged(interval: value),
            ),
            second: outboundTags.isNotEmpty
                ? _CompactDropdownField(
                    key: const ValueKey('ntp-detour-dropdown'),
                    label: '出站 (detour)',
                    value: detour,
                    options: outboundTags,
                    emptyLabel: '直连默认',
                    onChanged: (value) => onChanged(detour: value),
                  )
                : _InlineApplyTextField(
                    key: const ValueKey('ntp-detour-field'),
                    label: '出站 (detour)',
                    hintText: '留空使用默认',
                    value: detour ?? '',
                    mono: true,
                    onApply: (value) => onChanged(detour: value),
                  ),
          ),
          const SizedBox(height: 12),
          dnsServerTags.isNotEmpty
              ? _CompactDropdownField(
                  key: const ValueKey('ntp-resolver-dropdown'),
                  label: '域名解析 (domain_resolver)',
                  value: domainResolver,
                  options: dnsServerTags,
                  emptyLabel: '默认',
                  onChanged: (value) => onChanged(domainResolver: value),
                )
              : _InlineApplyTextField(
                  key: const ValueKey('ntp-resolver-field'),
                  label: '域名解析 (domain_resolver)',
                  hintText: '留空使用默认',
                  value: domainResolver ?? '',
                  mono: true,
                  onApply: (value) => onChanged(domainResolver: value),
                ),
        ],
      ),
    );
  }
}

class KernelConfigGenericSectionCard extends StatelessWidget {
  const KernelConfigGenericSectionCard({
    super.key,
    required this.jsonKey,
    this.title,
    required this.value,
    required this.onEdit,
    this.onDelete,
    this.icon,
  });

  final String jsonKey;
  final String? title;
  final dynamic value;
  final VoidCallback onEdit;
  final VoidCallback? onDelete;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final resolvedTitle = title ?? _friendlyTitleForKey(jsonKey);
    final resolvedIcon = icon ?? _iconForKey(jsonKey);
    final badge = _badgeForValue(value);

    return KernelConfigSectionCardShell(
      icon: resolvedIcon,
      iconColor: mc.inkSecondary,
      title: resolvedTitle,
      jsonKey: jsonKey,
      badgeText: badge,
      glassTier: MeridianGlassTier.secondary,
      actions: [
        OutlinedButton.icon(
          key: ValueKey('generic-edit-$jsonKey'),
          onPressed: onEdit,
          icon: const Icon(Icons.edit_outlined, size: 15),
          label: const Text('编辑'),
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            minimumSize: const Size(0, 32),
          ),
        ),
        if (onDelete != null)
          _DeleteSectionButton(
            tooltip: '删除 $jsonKey 字段',
            onPressed: onDelete!,
          ),
      ],
      child: _buildSummary(context, mc),
    );
  }

  Widget _buildSummary(BuildContext context, MeridianColors mc) {
    if (value is Map) {
      final map = value as Map;
      if (map.isEmpty) {
        return const _InlineEmptyPlaceholder(
          icon: Icons.data_object_rounded,
          text: '空对象 {}',
        );
      }
      final entries = map.entries.toList();
      final shown = entries.take(12).toList();
      final extra = entries.length - shown.length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            _SubItemCard(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Flexible(
                    flex: 2,
                    child: Text(
                      '${shown[i].key}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeridianTheme.mono(
                        size: 12.5,
                        weight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 3,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: MeridianPill(
                        text: _summarizeAnyValue(shown[i].value),
                        mono: true,
                        fg: mc.inkSecondary,
                        bg: mc.surface,
                        borderColor: mc.borderSubtle,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (extra > 0) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: MeridianPill(
                text: '另有 $extra 个字段',
                fg: mc.inkMuted,
                bg: mc.surfaceRecessed,
              ),
            ),
          ],
        ],
      );
    }

    if (value is List) {
      final list = value as List;
      if (list.isEmpty) {
        return const _InlineEmptyPlaceholder(
          icon: Icons.format_list_bulleted_rounded,
          text: '空数组 []',
        );
      }
      final shown = list.take(10).toList();
      final extra = list.length - shown.length;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (var i = 0; i < shown.length; i++)
            MeridianPill(
              text: '#${i + 1} ${_summarizeListItem(shown[i])}',
              mono: true,
              fg: mc.inkSecondary,
              bg: mc.surfaceRecessed,
              borderColor: mc.border,
            ),
          if (extra > 0)
            MeridianPill(
              text: '+$extra 项',
              mono: true,
              fg: mc.inkMuted,
              bg: mc.surfaceRecessed,
            ),
        ],
      );
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: MeridianPill(
        text: value == null ? 'null' : value.toString(),
        mono: true,
        fg: mc.inkPrimary,
        bg: mc.surfaceRecessed,
        borderColor: mc.border,
      ),
    );
  }

  static String _friendlyTitleForKey(String key) => switch (key) {
    'endpoints' => '端点',
    'certificate' => '证书',
    'services' => '服务',
    '\$schema' => 'Schema',
    _ => key,
  };

  static IconData _iconForKey(String key) => switch (key) {
    'endpoints' => Icons.hub_outlined,
    'certificate' => Icons.verified_user_outlined,
    'services' => Icons.miscellaneous_services_outlined,
    _ => Icons.data_object_rounded,
  };

  static String _badgeForValue(dynamic value) {
    if (value is Map) return '${value.length} 键';
    if (value is List) return '${value.length} 项';
    return value == null ? 'null' : value.runtimeType.toString();
  }

  static String _summarizeAnyValue(dynamic value) {
    if (value == null) return 'null';
    if (value is Map) return 'Object (${value.length} 键)';
    if (value is List) return 'Array (${value.length} 项)';
    final text = value.toString();
    return text.length > 48 ? '${text.substring(0, 48)}…' : text;
  }

  static String _summarizeListItem(dynamic item) {
    if (item is Map) {
      final tag = _asNonEmptyString(item['tag']);
      final type = _asNonEmptyString(item['type']);
      if (tag != null && type != null) return '$tag ($type)';
      if (tag != null) return tag;
      if (type != null) return type;
      return 'Object (${item.length})';
    }
    final text = item?.toString() ?? 'null';
    return text.length > 36 ? '${text.substring(0, 36)}…' : text;
  }
}

// ---------------------------------------------------------------------------
// 内部共享组件与纯函数辅助
// ---------------------------------------------------------------------------

class _RuleSubCard extends StatelessWidget {
  const _RuleSubCard({
    required this.keyPrefix,
    required this.index,
    required this.total,
    required this.rule,
    required this.isDns,
    required this.summary,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onEdit,
    required this.onDelete,
  });

  final String keyPrefix;
  final int index;
  final int total;
  final Map<String, dynamic> rule;
  final bool isDns;
  final String summary;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final target = _resolveRuleTarget(rule, mc, isDns: isDns);

    return _SubItemCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 420;
          final badgeRow = Wrap(
            spacing: 7,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MeridianPill(
                text: '#${index + 1}',
                mono: true,
                fg: mc.inkSecondary,
                bg: mc.surface,
                borderColor: mc.border,
              ),
              MeridianPill(
                text: target.label,
                mono: true,
                fg: target.fg,
                bg: target.bg,
              ),
            ],
          );

          final controls = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _CompactIconButton(
                key: ValueKey('$keyPrefix-up-$index'),
                tooltip: '上移',
                icon: Icons.arrow_upward_rounded,
                onPressed: onMoveUp,
              ),
              _CompactIconButton(
                key: ValueKey('$keyPrefix-down-$index'),
                tooltip: '下移',
                icon: Icons.arrow_downward_rounded,
                onPressed: onMoveDown,
              ),
              _CompactIconButton(
                key: ValueKey('$keyPrefix-edit-$index'),
                tooltip: '编辑',
                icon: Icons.edit_outlined,
                onPressed: onEdit,
              ),
              _CompactIconButton(
                key: ValueKey('$keyPrefix-delete-$index'),
                tooltip: '删除',
                icon: Icons.delete_outline_rounded,
                color: mc.danger,
                onPressed: onDelete,
              ),
            ],
          );

          final summaryWidget = Text(
            summary,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13.5, color: mc.inkPrimary),
          );

          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                badgeRow,
                const SizedBox(height: 6),
                summaryWidget,
                const SizedBox(height: 6),
                Align(alignment: Alignment.centerRight, child: controls),
              ],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    badgeRow,
                    const SizedBox(height: 6),
                    summaryWidget,
                  ],
                ),
              ),
              const SizedBox(width: 6),
              controls,
            ],
          );
        },
      ),
    );
  }

  ({String label, Color fg, Color bg}) _resolveRuleTarget(
    Map<String, dynamic> rule,
    MeridianColors mc, {
    required bool isDns,
  }) {
    final action = _asNonEmptyString(rule['action']);
    final server = _asNonEmptyString(rule['server']);
    final outbound = _asNonEmptyString(rule['outbound']);

    if (isDns) {
      if (server != null) {
        return (label: server, fg: mc.accentEnd, bg: mc.accentEnd.withValues(alpha: 0.12));
      }
      if (action == 'reject') {
        return (label: 'reject', fg: mc.danger, bg: mc.dangerSoft);
      }
      return (label: action ?? 'route', fg: mc.accent, bg: mc.accentSoft);
    }

    if (outbound != null) {
      final isDirect = outbound.toLowerCase() == 'direct';
      final isBlock = outbound.toLowerCase() == 'block';
      if (isDirect) return (label: outbound, fg: mc.signalUp, bg: mc.signalUpSoft);
      if (isBlock) return (label: outbound, fg: mc.danger, bg: mc.dangerSoft);
      return (label: outbound, fg: mc.accent, bg: mc.accentSoft);
    }
    if (action == 'reject') {
      return (label: 'reject', fg: mc.danger, bg: mc.dangerSoft);
    }
    if (action == 'hijack-dns' || action == 'sniff' || action == 'resolve') {
      final text = server != null ? '$action → $server' : action!;
      return (label: text, fg: mc.warning, bg: mc.warningSoft);
    }
    return (label: action ?? 'route', fg: mc.inkSecondary, bg: mc.surface);
  }
}

class _SubItemCard extends StatelessWidget {
  const _SubItemCard({
    required this.child,
    this.padding = const EdgeInsets.all(12),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: mc.borderSubtle),
      ),
      child: child,
    );
  }
}

class _SubSectionHeader extends StatelessWidget {
  const _SubSectionHeader({
    required this.title,
    this.count,
    this.trailing,
  });

  final String title;
  final int? count;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: mc.inkPrimary,
              ),
            ),
            if (count != null) ...[
              const SizedBox(width: 8),
              MeridianPill(
                text: '$count',
                mono: true,
                fg: mc.inkSecondary,
                bg: mc.surfaceRecessed,
                borderColor: mc.border,
              ),
            ],
          ],
        ),
        ?trailing,
      ],
    );
  }
}

class _SubItemActionGroup extends StatelessWidget {
  const _SubItemActionGroup({
    this.editKey,
    this.deleteKey,
    required this.onEdit,
    required this.onDelete,
  });

  final Key? editKey;
  final Key? deleteKey;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _CompactIconButton(
          key: editKey,
          tooltip: '编辑',
          icon: Icons.edit_outlined,
          onPressed: onEdit,
        ),
        _CompactIconButton(
          key: deleteKey,
          tooltip: '删除',
          icon: Icons.delete_outline_rounded,
          color: mc.danger,
          onPressed: onDelete,
        ),
      ],
    );
  }
}

class _CompactIconButton extends StatelessWidget {
  const _CompactIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.color,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 17),
      color: color ?? mc.inkSecondary,
      disabledColor: mc.inkMuted.withValues(alpha: 0.4),
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.all(6),
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
    );
  }
}

class _AddActionButton extends StatelessWidget {
  const _AddActionButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.add_rounded, size: 16),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: const Size(0, 32),
      ),
    );
  }
}

class _DeleteSectionButton extends StatelessWidget {
  const _DeleteSectionButton({
    required this.tooltip,
    required this.onPressed,
  });

  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return TextButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.delete_outline_rounded, size: 15),
      label: const Text('删除字段'),
      style: TextButton.styleFrom(
        foregroundColor: mc.danger,
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        minimumSize: const Size(0, 32),
      ),
    );
  }
}

class _ExpandToggleButton extends StatelessWidget {
  const _ExpandToggleButton({
    super.key,
    required this.expanded,
    required this.totalCount,
    required this.unitLabel,
    required this.onPressed,
  });

  final bool expanded;
  final int totalCount;
  final String unitLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.center,
      child: TextButton.icon(
        onPressed: onPressed,
        icon: Icon(
          expanded
              ? Icons.keyboard_arrow_up_rounded
              : Icons.keyboard_arrow_down_rounded,
          size: 18,
        ),
        label: Text(expanded ? '收起列表' : '展开全部 $totalCount $unitLabel'),
      ),
    );
  }
}

class _InlineEmptyPlaceholder extends StatelessWidget {
  const _InlineEmptyPlaceholder({
    required this.icon,
    required this.text,
  });

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: mc.borderSubtle),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 16, color: mc.inkMuted),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, color: mc.inkMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        color: mc.inkSecondary,
      ),
    );
  }
}

class _SwitchTile extends StatelessWidget {
  const _SwitchTile({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.mono = false,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.only(left: 11, right: 6, top: 4, bottom: 4),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: value ? mc.accent.withValues(alpha: 0.35) : mc.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: mono
                  ? MeridianTheme.mono(
                      size: 12.5,
                      weight: FontWeight.w600,
                      color: mc.inkPrimary,
                    )
                  : TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: mc.inkPrimary,
                    ),
            ),
          ),
          const SizedBox(width: 8),
          Transform.scale(
            scale: 0.85,
            child: Switch(value: value, onChanged: onChanged),
          ),
        ],
      ),
    );
  }
}

class _ResponsivePairRow extends StatelessWidget {
  const _ResponsivePairRow({
    required this.first,
    required this.second,
  });

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 520) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [first, const SizedBox(height: 10), second],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: first),
            const SizedBox(width: 12),
            Expanded(child: second),
          ],
        );
      },
    );
  }
}

class _CompactDropdownField extends StatelessWidget {
  const _CompactDropdownField({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.emptyLabel,
    required this.onChanged,
  });

  final String label;
  final String? value;
  final List<String> options;
  final String emptyLabel;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final current = value ?? '';
    final uniqueOptions = <String>[
      ...options.where((o) => o.trim().isNotEmpty).toSet(),
    ];
    if (current.isNotEmpty && !uniqueOptions.contains(current)) {
      uniqueOptions.insert(0, current);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _FieldLabel(label),
        const SizedBox(height: 6),
        DropdownButtonFormField<String>(
          key: ValueKey('dropdown-$label-$current-${uniqueOptions.length}'),
          initialValue: current,
          isExpanded: true,
          style: MeridianTheme.mono(size: 13, color: mc.inkPrimary),
          items: [
            DropdownMenuItem<String>(
              value: '',
              child: Text(
                emptyLabel,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13.5, color: mc.inkMuted),
              ),
            ),
            for (final opt in uniqueOptions)
              DropdownMenuItem<String>(
                value: opt,
                child: Text(opt, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (next) {
            if (next != null) {
              onChanged(next);
            }
          },
        ),
      ],
    );
  }
}

class _InlineApplyTextField extends StatefulWidget {
  const _InlineApplyTextField({
    super.key,
    required this.label,
    required this.hintText,
    required this.value,
    required this.onApply,
    this.mono = false,
    this.obscureText = false,
    this.onToggleObscure,
    this.keyboardType,
    this.inputFormatters,
  });

  final String label;
  final String hintText;
  final String value;
  final ValueChanged<String> onApply;
  final bool mono;
  final bool obscureText;
  final VoidCallback? onToggleObscure;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;

  @override
  State<_InlineApplyTextField> createState() => _InlineApplyTextFieldState();
}

class _InlineApplyTextFieldState extends State<_InlineApplyTextField> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value);
    _focusNode = FocusNode();
    _controller.addListener(_updateDirty);
  }

  @override
  void didUpdateWidget(covariant _InlineApplyTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && !_focusNode.hasFocus) {
      _controller.text = widget.value;
      _dirty = false;
    }
  }

  void _updateDirty() {
    final nextDirty = _controller.text != widget.value;
    if (nextDirty != _dirty && mounted) {
      setState(() => _dirty = nextDirty);
    }
  }

  void _submit() {
    final text = _controller.text.trim();
    widget.onApply(text);
    _focusNode.unfocus();
  }

  @override
  void dispose() {
    _controller.removeListener(_updateDirty);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final hasSuffix = widget.onToggleObscure != null || _dirty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _FieldLabel(widget.label),
        const SizedBox(height: 6),
        TextField(
          controller: _controller,
          focusNode: _focusNode,
          obscureText: widget.obscureText,
          keyboardType: widget.keyboardType,
          inputFormatters: widget.inputFormatters,
          onSubmitted: (_) => _submit(),
          style: widget.mono
              ? MeridianTheme.mono(size: 13, color: mc.inkPrimary)
              : TextStyle(fontSize: 13.5, color: mc.inkPrimary),
          decoration: InputDecoration(
            hintText: widget.hintText,
            suffixIcon: !hasSuffix
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.onToggleObscure != null)
                        IconButton(
                          tooltip: widget.obscureText ? '显示密钥' : '隐藏密钥',
                          icon: Icon(
                            widget.obscureText
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 17,
                          ),
                          onPressed: widget.onToggleObscure,
                        ),
                      if (_dirty)
                        IconButton(
                          tooltip: '应用修改',
                          icon: Icon(
                            Icons.check_rounded,
                            size: 18,
                            color: mc.signalUp,
                          ),
                          onPressed: _submit,
                        ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

String _asString(dynamic value) => value == null ? '' : value.toString();

String? _asNonEmptyString(dynamic value) {
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

Map<String, dynamic> _asMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return const <String, dynamic>{};
}

List<Map<String, dynamic>> _asMapList(dynamic value) {
  if (value is! List) return const <Map<String, dynamic>>[];
  return [
    for (final item in value)
      if (item is Map<String, dynamic>)
        item
      else if (item is Map)
        Map<String, dynamic>.from(item),
  ];
}

List<String> _asStringList(dynamic value) {
  if (value is String) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? const <String>[] : <String>[trimmed];
  }
  if (value is! List) return const <String>[];
  return [
    for (final item in value)
      if (item != null && item.toString().trim().isNotEmpty)
        item.toString().trim(),
  ];
}

String _defaultSummarizeRule(Map<String, dynamic> rule, {required bool isDns}) {
  if (_asNonEmptyString(rule['type']) == 'logical') {
    final mode = _asNonEmptyString(rule['mode']) ?? 'and';
    final subRules = rule['rules'];
    final count = subRules is List ? subRules.length : 0;
    return '逻辑规则 ($mode, $count 项)';
  }

  final parts = <String>[];
  void addList(String key) {
    final items = _asStringList(rule[key]);
    if (items.isEmpty) return;
    final preview = items.take(2).join(', ');
    final suffix = items.length > 2 ? ' +${items.length - 2}' : '';
    parts.add('$key: $preview$suffix');
  }

  addList('clash_mode');
  addList('rule_set');
  addList('domain');
  addList('domain_suffix');
  addList('domain_keyword');
  addList('domain_regex');
  addList('ip_cidr');
  addList('port');
  addList('protocol');
  addList('process_name');
  addList('inbound');

  if (rule['ip_is_private'] == true) parts.add('ip_is_private');
  if (rule['invert'] == true) parts.add('invert');
  if (isDns && rule['disable_cache'] == true) parts.add('disable_cache');

  if (parts.isEmpty) {
    final action = _asNonEmptyString(rule['action']);
    if (action != null) return 'action: $action';
    return '全部匹配';
  }
  return parts.join(' · ');
}
