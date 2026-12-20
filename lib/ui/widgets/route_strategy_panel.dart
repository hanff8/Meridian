import 'package:flutter/material.dart';

import '../../core/models/app_settings.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import 'routing_panel_components.dart';

/// 规则集预设目录已下沉到纯 Dart 的 `core/config/rule_set_catalog.dart`。
///
/// 这里保留 `export`，让既有 `import 'route_strategy_panel.dart'` 的调用方
/// （规则编辑器、Phase 2 回归测试）继续看到 `kSingBoxRuleSetPresets` /
/// `findRuleSetPreset` / `presetRuleSetEntry` 等符号，无需逐个改 import。
export '../../core/config/rule_set_catalog.dart';

/// 「路由与 DNS · 路由」页签内的策略配置区块。
///
/// 覆盖 sing-box v1.14 `route` 的常用顶层配置：
///   * 绕过大陆与最终出站；
///   * 进程与系统网络接口（auto_detect_interface / find_process /
///     override_android_vpn / default_interface / default_mark /
///     default_domain_resolver）；
///   * 多网络策略与回退（default_network_strategy / network_type /
///     fallback_network_type / fallback_delay）。
///
/// Android 分应用代理属于 `DeviceRuntimeSettings`，已迁回「设置 → TUN 模式」。
/// 原生直通配置下本面板全部只读：运行时路由来自配置文件，界面只做展示。
class RouteStrategyPanel extends StatefulWidget {
  const RouteStrategyPanel({
    super.key,
    required this.controller,
    required this.routeFinalOptions,
    required this.routeFinalLabel,
    this.embedded = false,
  });

  final AppController controller;

  /// 最终出站候选（由页面统一计算）。
  final List<String> Function(AppSettings settings) routeFinalOptions;

  /// 最终出站的展示文案。
  final String Function(AppSettings settings, String tag) routeFinalLabel;

  /// 为 true 时作为外层 CustomScrollView 的一部分渲染（不创建独立 ListView，也不重复展示锁态提示条）。
  final bool embedded;

  @override
  State<RouteStrategyPanel> createState() => _RouteStrategyPanelState();
}

class _RouteStrategyPanelState extends State<RouteStrategyPanel> {
  static const List<String> _networkStrategies = [
    '',
    'default',
    'hybrid',
    'fallback',
  ];

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  AppSettings get _settings => widget.controller.settings;

  /// 原生直通配置模式下，路由完全按原文运行，本页只读展示。
  bool get _isRouteHybrid =>
      widget.controller.activeKernelConfig?.isRawPassthrough ?? false;

  Future<void> _persist(AppSettings updated) async {
    await widget.controller.updateSettings(updated, reloadCore: true);
    if (mounted) setState(() {});
  }

  String _routeFinalOrDefault(String value) =>
      value.isEmpty ? _settings.effectiveRouteProxyOutboundTag : value;

  @override
  Widget build(BuildContext context) {
    final s = _settings;
    final locked = _isRouteHybrid;
    final items = <Widget>[
      if (locked && !widget.embedded) ...[
        const _HybridNotice(),
        const SizedBox(height: 12),
      ],
      RoutingSectionCard(
        title: '默认出站策略',
        icon: Icons.alt_route_rounded,
        children: [
          RoutingToggleRow(
            title: '绕过局域网与中国大陆地址 (CN Direct)',
            subtitle: '自动对私有网段、.cn 域名与常用国内服务启用本地直连与国内 DNS 解析',
            value: s.bypassLanAndChina,
            onChanged: locked
                ? null
                : (v) => _persist(s.copyWith(bypassLanAndChina: v)),
          ),
          const SizedBox(height: 12),
          Text(
            '最终出站（未命中任何路由规则时使用）',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: locked ? context.mc.inkSecondary : context.mc.inkPrimary,
            ),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: _routeFinalOrDefault(s.routeFinal),
            decoration: const InputDecoration(labelText: '最终出站'),
            items: widget
                .routeFinalOptions(s)
                .map(
                  (v) => DropdownMenuItem(
                    value: v,
                    child: Text(widget.routeFinalLabel(s, v)),
                  ),
                )
                .toList(),
            onChanged: locked
                ? null
                : (v) {
                    if (v != null) _persist(s.copyWith(routeFinal: v));
                  },
          ),
        ],
      ),
      const SizedBox(height: 12),
      RoutingSectionCard(
        title: '进程与系统网络接口',
        icon: Icons.lan_outlined,
        children: [
          RoutingToggleRow(
            title: '自动探测出口网络接口',
            subtitle: '自动绑定默认网卡，避免多网卡环境下流量从错误接口发出',
            value: s.routeAutoDetectInterface,
            onChanged: locked
                ? null
                : (v) => _persist(
                      s.copyWith(routeAutoDetectInterface: v),
                    ),
          ),
          const SizedBox(height: 10),
          RoutingToggleRow(
            title: '进程匹配',
            subtitle: '按进程名 / 路径 / Android 包名分流（find_process）',
            value: s.routeFindProcess,
            onChanged: locked
                ? null
                : (v) => _persist(s.copyWith(routeFindProcess: v)),
          ),
          if (AppSettings.isMobileHost) ...[
            const SizedBox(height: 10),
            RoutingToggleRow(
              title: '覆盖 Android VPN',
              subtitle: '允许在 Android 上覆盖已有 VPN 连接（override_android_vpn）',
              value: s.routeOverrideAndroidVpn,
              onChanged: locked
                  ? null
                  : (v) => _persist(s.copyWith(routeOverrideAndroidVpn: v)),
            ),
          ],
          const SizedBox(height: 12),
          RoutingEditableField(
            label: '默认出口网卡（可选）',
            value: s.routeDefaultInterface,
            hint: 'eth0 / en0',
            enabled: !locked,
            onPersist: (v) => _persist(s.copyWith(routeDefaultInterface: v)),
          ),
          const SizedBox(height: 10),
          RoutingEditableField(
            label: '默认路由标记（0 表示不设置）',
            value: s.routeDefaultMark > 0 ? '${s.routeDefaultMark}' : '',
            hint: '0',
            enabled: !locked,
            keyboardType: TextInputType.number,
            onPersist: (v) {
              final parsed = int.tryParse(v);
              if (parsed == null || parsed < 0) return;
              _persist(s.copyWith(routeDefaultMark: parsed));
            },
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: s.routeDefaultDomainResolver.trim(),
            decoration: const InputDecoration(
              labelText: '默认域名解析服务器',
            ),
            items: _resolverOptions(s)
                .map(
                  (v) => DropdownMenuItem(
                    value: v,
                    child: Text(v.isEmpty ? '跟随直连 DNS' : v),
                  ),
                )
                .toList(),
            onChanged: (locked || !s.dnsEnabled)
                ? null
                : (v) => _persist(
                      s.copyWith(routeDefaultDomainResolver: v ?? ''),
                    ),
          ),
          const SizedBox(height: 6),
          Text(
            s.dnsEnabled
                ? '留空或指向不存在的服务器时使用直连 DNS。'
                : '自定义 DNS 未启用，当前此项不可编辑。',
            style: TextStyle(fontSize: 10.5, color: context.mc.inkMuted),
          ),
        ],
      ),
      const SizedBox(height: 12),
      RoutingSectionCard(
        title: '多网络策略与回退',
        icon: Icons.hub_outlined,
        children: [
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: s.routeDefaultNetworkStrategy,
            decoration: const InputDecoration(labelText: '网络策略'),
            items: _strategyOptions(s)
                .map(
                  (v) => DropdownMenuItem(
                    value: v,
                    child: Text(_networkStrategyLabel(v)),
                  ),
                )
                .toList(),
            onChanged: locked
                ? null
                : (v) => _persist(
                      s.copyWith(routeDefaultNetworkStrategy: v ?? ''),
                    ),
          ),
          const SizedBox(height: 12),
          _NetworkTypeChips(
            title: '网络类型',
            values: s.routeDefaultNetworkType,
            locked: locked,
            onChanged: (values) =>
                _persist(s.copyWith(routeDefaultNetworkType: values)),
          ),
          const SizedBox(height: 12),
          _NetworkTypeChips(
            title: '回退网络类型',
            values: s.routeDefaultFallbackNetworkType,
            locked: locked,
            onChanged: (values) => _persist(
              s.copyWith(routeDefaultFallbackNetworkType: values),
            ),
          ),
          const SizedBox(height: 12),
          RoutingEditableField(
            label: '回退延迟（可选）',
            value: s.routeDefaultFallbackDelay,
            hint: '300ms',
            enabled: !locked,
            onPersist: (v) =>
                _persist(s.copyWith(routeDefaultFallbackDelay: v)),
          ),
        ],
      ),
    ];
    if (widget.embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: items,
      );
    }
    return ListView(
      padding: MeridianTheme.pagePadding(context),
      children: items,
    );
  }

  // ---------------------------------------------------------------------------
  // 默认域名解析服务器
  // ---------------------------------------------------------------------------

  /// 候选值：空（跟随直连 DNS）、三个角色 tag、启用的自定义服务器 tag。
  ///
  /// 导入配置里的当前值可能不在上述集合里（例如指向一个已被丢弃的服务器），
  /// 必须把它也放进候选项，否则 Dropdown 找不到匹配项会直接断言失败。
  List<String> _resolverOptions(AppSettings s) {
    final current = s.routeDefaultDomainResolver.trim();
    return <String>{
      '',
      s.effectiveDnsDirectServerTag,
      s.effectiveDnsRemoteServerTag,
      s.effectiveDnsLocalServerTag,
      for (final server in s.customDnsServers)
        if (server.enabled && server.tag.trim().isNotEmpty) server.tag.trim(),
      if (current.isNotEmpty) current,
    }.toList(growable: false);
  }

  /// 网络策略候选：内置枚举 + 导入配置里的当前值（防止断言失败）。
  List<String> _strategyOptions(AppSettings s) {
    final current = s.routeDefaultNetworkStrategy.trim();
    return <String>{
      ..._networkStrategies,
      if (current.isNotEmpty) current,
    }.toList(growable: false);
  }

  String _networkStrategyLabel(String value) {
    return switch (value) {
      'default' => 'default（默认）',
      'hybrid' => 'hybrid（并发混合）',
      'fallback' => 'fallback（按顺序回退）',
      _ => '不设置',
    };
  }

}


/// 网络类型多选（wifi / cellular / ethernet / other）。
class _NetworkTypeChips extends StatelessWidget {
  const _NetworkTypeChips({
    required this.title,
    required this.values,
    required this.locked,
    required this.onChanged,
  });

  final String title;
  final List<String> values;
  final bool locked;
  final ValueChanged<List<String>> onChanged;

  static const Map<String, String> _labels = {
    'wifi': 'Wi-Fi',
    'cellular': '蜂窝',
    'ethernet': '以太网',
    'other': '其他',
  };

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: locked ? mc.inkSecondary : mc.inkPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final entry in _labels.entries)
              FilterChip(
                label: Text(entry.value, style: const TextStyle(fontSize: 12)),
                selected: values.contains(entry.key),
                onSelected: locked
                    ? null
                    : (selected) {
                        final next = List<String>.from(values);
                        if (selected) {
                          if (!next.contains(entry.key)) next.add(entry.key);
                        } else {
                          next.remove(entry.key);
                        }
                        onChanged(next);
                      },
              ),
          ],
        ),
      ],
    );
  }
}

/// 原生直通配置提示：当前以配置文件为准，本页只读。
class _HybridNotice extends StatelessWidget {
  const _HybridNotice();

  static const String message =
      '当前为原生直通配置，原配置路由只读；可新增动态路由规则（将自动置顶生效），如需编辑完整路由请前往「内核配置」切换至托管配置';

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.lock_outline_rounded, size: 15, color: mc.inkMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.5,
                color: mc.inkSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
