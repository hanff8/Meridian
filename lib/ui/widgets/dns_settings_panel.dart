import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/config/config_importer.dart';
import '../../core/config/config_policy.dart' show logicalDirectTag;
import '../../core/models/app_settings.dart';
import '../../core/models/dns_route_options.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import 'meridian_components.dart';
import 'meridian_dialog.dart';

/// 「路由与 DNS · DNS 设置」页签。
///
/// 从 [RoutingScreen] 抽离出来的完整 UI：
///   * 覆盖原配置开关、DNS 总控、最终出口；
///   * 远程 / 直连 DNS 地址；
///   * 自定义 DNS 服务器（新增 / 编辑 / 启停 / 删除）。
///
/// 混合模式（未覆盖原配置且当前是导入的原生 JSON）下保持只读：运行时
/// DNS 完全来自配置文件，界面只展示配置里的真实服务器地址。
class DnsSettingsPanel extends StatefulWidget {
  const DnsSettingsPanel({
    super.key,
    required this.controller,
    required this.dnsFinalOptions,
    required this.dnsFinalLabel,
  });

  final AppController controller;

  /// 最终 DNS 出口候选（由页面统一计算，包含自定义服务器 tag）。
  final List<String> Function(AppSettings settings) dnsFinalOptions;

  /// 最终 DNS 出口的展示文案。
  final String Function(AppSettings settings, String tag) dnsFinalLabel;

  @override
  State<DnsSettingsPanel> createState() => _DnsSettingsPanelState();
}

class _DnsSettingsPanelState extends State<DnsSettingsPanel> {
  /// 混合模式下回读服务器地址需要合成整份运行配置（遍历全部节点并序列化
  /// JSON）。按 controller 通知失效缓存，避免每次 build / 焦点变化都重算。
  String? _cachedActiveConfigJson;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    _cachedActiveConfigJson = null;
    if (mounted) setState(() {});
  }

  String _activeConfigJson() =>
      _cachedActiveConfigJson ??= widget.controller.buildActiveConfigJson();

  AppSettings get _settings => widget.controller.settings;

  /// 混合模式：没有打开「覆盖原配置的 DNS」，而当前生效配置是一份导入的
  /// 原生 JSON。
  ///
  /// 只受 DNS 开关控制：路由覆盖开关与 DNS 是否只读互不影响。
  bool get _isDnsHybrid =>
      !_settings.overrideProfileDns &&
      (widget.controller.activeProfile?.hasRawJson ?? false);

  Future<void> _persist(AppSettings updated) async {
    await widget.controller.updateSettings(updated, reloadCore: true);
    if (mounted) setState(() {});
  }

  /// 混合模式下从运行配置里按真实 tag 回读服务器地址。
  String _dnsAddressFor(String tag, String fallback) {
    if (!_isDnsHybrid) return fallback;
    final raw = _activeConfigJson();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return '';
      return dnsServerAddressForTag(Map<String, dynamic>.from(decoded), tag) ??
          '';
    } on FormatException {
      return '';
    }
  }

  String _dnsFinalOrDefault(String value) =>
      value.isEmpty ? _settings.effectiveDnsRemoteServerTag : value;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final s = _settings;
    final locked = _isDnsHybrid;
    return ListView(
      padding: MeridianTheme.pagePadding(context),
      children: [
        if (locked) ...[const _HybridNotice(), const SizedBox(height: 10)],
        _SectionCard(
          title: '原配置的 DNS',
          children: [
            _ToggleRow(
              title: '覆盖原配置的 DNS',
              subtitle:
                  '开启后由本页设置生成 DNS 服务器与规则；关闭时保留原配置自带 DNS（仅对 JSON / 模板有效）',
              value: s.overrideProfileDns,
              onChanged: (v) => _persist(s.copyWith(overrideProfileDns: v)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _SectionCard(
          title: 'DNS 解析总控',
          children: [
            _ToggleRow(
              title: '启用自定义 DNS',
              subtitle: '关闭后仅使用系统默认解析，不应用下方任何 DNS 规则',
              value: s.dnsEnabled,
              onChanged: (v) => _persist(s.copyWith(dnsEnabled: v)),
            ),
            const SizedBox(height: 10),
            _ToggleRow(
              title: '独立 DNS 缓存',
              subtitle: '为不同解析路径维护独立缓存，避免本地与远程结果相互污染',
              value: s.dnsIndependentCache,
              onChanged: (v) => _persist(s.copyWith(dnsIndependentCache: v)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _SectionCard(
          title: '最终 DNS 与服务器',
          children: [
            Text(
              '最终 DNS（未命中任何 DNS 规则时使用）',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: locked ? mc.inkSecondary : mc.inkPrimary,
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _dnsFinalOrDefault(s.dnsFinal),
              decoration: const InputDecoration(labelText: '最终 DNS 出口'),
              items: widget
                  .dnsFinalOptions(s)
                  .map(
                    (v) => DropdownMenuItem(
                      value: v,
                      child: Text(widget.dnsFinalLabel(s, v)),
                    ),
                  )
                  .toList(),
              onChanged: locked
                  ? null
                  : (v) {
                      if (v != null) _persist(s.copyWith(dnsFinal: v));
                    },
            ),
            const SizedBox(height: 10),
            if (locked) ...[
              _ReadOnlyField(
                label: '远程代理 DNS（生成配置）',
                value: _dnsAddressFor(
                  s.effectiveDnsRemoteServerTag,
                  s.remoteDns,
                ),
                muted: true,
              ),
              const SizedBox(height: 10),
              _ReadOnlyField(
                label: '国内直连 DNS（生成配置）',
                value: _dnsAddressFor(
                  s.effectiveDnsDirectServerTag,
                  s.directDns,
                ),
                muted: true,
              ),
              const SizedBox(height: 10),
              Text(
                '这两项只影响由 App 生成的配置。导入的 JSON / 模板配置自带 DNS 服务器，'
                '应用时不会覆盖你在这里填的值，运行时以配置文件为准。',
                style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
              ),
            ] else ...[
              _EditableField(
                label: '远程代理 DNS',
                value: s.remoteDns,
                hint: 'https://dns.google/dns-query',
                onPersist: (v) => _persist(s.copyWith(remoteDns: v)),
              ),
              const SizedBox(height: 10),
              _EditableField(
                label: '国内直连 DNS',
                value: s.directDns,
                hint: '119.29.29.29',
                onPersist: (v) => _persist(s.copyWith(directDns: v)),
              ),
              const SizedBox(height: 6),
              Text(
                '修改后点击输入框右侧的对勾或按回车保存。这两项是生成配置的输入，'
                '混合模式下运行时以配置文件为准。',
                style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        _buildCustomServersCard(s, locked),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 自定义 DNS 服务器
  // ---------------------------------------------------------------------------

  Widget _buildCustomServersCard(AppSettings s, bool locked) {
    final mc = context.mc;
    final servers = s.customDnsServers;
    return _SectionCard(
      title: '自定义 DNS 服务器',
      children: [
        Text(
          '追加在内置的远程 / 直连 / 本地服务器之后，可被最终出口和 DNS 规则引用。'
          '混合模式下以配置文件为准，这里只读。',
          style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MeridianPill(
              icon: Icons.dns_outlined,
              text: '共 ${servers.length} 台',
              fg: mc.inkSecondary,
              mono: false,
            ),
            FilledButton.icon(
              onPressed: locked ? null : () => _addCustomServer(),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('新增 DNS 服务器', style: TextStyle(fontSize: 13)),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 32),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (servers.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            decoration: BoxDecoration(
              color: mc.surfaceRecessed,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: mc.border),
            ),
            child: Text(
              '尚无自定义 DNS 服务器',
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            ),
          )
        else
          for (var i = 0; i < servers.length; i++) ...[
            _CustomServerCard(
              server: servers[i],
              locked: locked,
              onToggle: (v) => _toggleCustomServer(servers[i], v),
              onEdit: () => _editCustomServer(servers[i]),
              onDelete: () => _deleteCustomServer(servers[i]),
            ),
            if (i != servers.length - 1) const SizedBox(height: 8),
          ],
      ],
    );
  }

  Future<void> _addCustomServer() async {
    final server = await _showCustomServerDialog();
    if (server == null) return;
    final servers = List<CustomDnsServer>.from(_settings.customDnsServers)
      ..add(server);
    await _persist(_settings.copyWith(customDnsServers: servers));
  }

  Future<void> _editCustomServer(CustomDnsServer server) async {
    final updated = await _showCustomServerDialog(initial: server);
    if (updated == null) return;
    final servers = [
      for (final item in _settings.customDnsServers)
        item.id == server.id ? updated : item,
    ];
    await _persist(_settings.copyWith(customDnsServers: servers));
  }

  Future<void> _toggleCustomServer(CustomDnsServer server, bool enabled) async {
    final servers = [
      for (final item in _settings.customDnsServers)
        item.id == server.id ? item.copyWith(enabled: enabled) : item,
    ];
    await _persist(_settings.copyWith(customDnsServers: servers));
  }

  Future<void> _deleteCustomServer(CustomDnsServer server) async {
    final servers = _settings.customDnsServers
        .where((item) => item.id != server.id)
        .toList(growable: false);
    // 最终出口指向被删服务器时会变成悬空引用，顺手回退到直连。
    var updated = _settings.copyWith(customDnsServers: servers);
    if (updated.dnsFinal == server.tag) {
      updated = updated.copyWith(dnsFinal: updated.effectiveDnsDirectServerTag);
    }
    await _persist(updated);
  }

  /// 编辑对话框。[initial] 为 null 表示新增。
  Future<CustomDnsServer?> _showCustomServerDialog({CustomDnsServer? initial}) {
    final s = _settings;
    final tagCtrl = TextEditingController(text: initial?.tag ?? '');
    final serverCtrl = TextEditingController(text: initial?.server ?? '');
    final portCtrl = TextEditingController(
      text: initial?.serverPort?.toString() ?? '',
    );
    final pathCtrl = TextEditingController(text: initial?.path ?? '');
    final sniCtrl = TextEditingController(text: initial?.tlsServerName ?? '');
    final inet4Ctrl = TextEditingController(
      text: initial?.inet4Range ?? CustomDnsServer.defaultInet4Range,
    );
    final inet6Ctrl = TextEditingController(
      text: initial?.inet6Range ?? CustomDnsServer.defaultInet6Range,
    );
    var type = initial?.type ?? CustomDnsServerType.udp;
    var detour = initial?.detour ?? '';
    var resolver = initial?.domainResolver ?? '';
    String? error;

    final detourOptions = <String>{
      '',
      s.effectiveRouteProxyOutboundTag,
      logicalDirectTag,
      if (detour.isNotEmpty) detour,
    }.toList(growable: false);
    final resolverOptions = <String>{
      '',
      s.effectiveDnsDirectServerTag,
      s.effectiveDnsRemoteServerTag,
      s.effectiveDnsLocalServerTag,
      for (final item in s.customDnsServers)
        if (item.id != initial?.id && item.tag.trim().isNotEmpty)
          item.tag.trim(),
      if (resolver.isNotEmpty) resolver,
    }.toList(growable: false);

    return showDialog<CustomDnsServer>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final mc = ctx.mc;
            return MeridianDialog(
              title: initial == null ? '新增 DNS 服务器' : '编辑 DNS 服务器',
              icon: Icons.dns_outlined,
              maxWidth: 480,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                      DropdownButtonFormField<CustomDnsServerType>(
                        isExpanded: true,
                        initialValue: type,
                        decoration: const InputDecoration(labelText: '协议类型'),
                        items: CustomDnsServerType.values
                            .map(
                              (t) => DropdownMenuItem(
                                value: t,
                                child: Text(t.label),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setDialogState(() => type = v);
                        },
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: tagCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Tag（唯一标识）',
                          hintText: 'dns-google / dns-ali',
                        ),
                      ),
                      if (type.isNetwork) ...[
                        const SizedBox(height: 10),
                        TextField(
                          controller: serverCtrl,
                          decoration: const InputDecoration(
                            labelText: '服务器地址 / 主机名',
                            hintText: '8.8.8.8 / dns.google',
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: portCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: '端口（可选）',
                            hintText: '53 / 443',
                          ),
                        ),
                      ],
                      if (type.usesPath ||
                          type == CustomDnsServerType.hosts) ...[
                        const SizedBox(height: 10),
                        TextField(
                          controller: pathCtrl,
                          decoration: InputDecoration(
                            labelText: type == CustomDnsServerType.hosts
                                ? 'Hosts 文件路径（可选）'
                                : '请求路径',
                            hintText: type == CustomDnsServerType.hosts
                                ? '留空使用系统 hosts'
                                : '/dns-query',
                          ),
                        ),
                      ],
                      if (type.usesTls) ...[
                        const SizedBox(height: 10),
                        TextField(
                          controller: sniCtrl,
                          decoration: const InputDecoration(
                            labelText: 'TLS SNI（可选）',
                            hintText: 'dns.google',
                          ),
                        ),
                      ],
                      if (type == CustomDnsServerType.fakeip) ...[
                        const SizedBox(height: 10),
                        TextField(
                          controller: inet4Ctrl,
                          decoration: const InputDecoration(
                            labelText: 'IPv4 地址池',
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: inet6Ctrl,
                          decoration: const InputDecoration(
                            labelText: 'IPv6 地址池',
                          ),
                        ),
                      ],
                      if (type == CustomDnsServerType.dhcp) ...[
                        const SizedBox(height: 10),
                        TextField(
                          controller: serverCtrl,
                          decoration: const InputDecoration(
                            labelText: '接口名（可选，留空用默认接口）',
                            hintText: 'eth0',
                          ),
                        ),
                      ],
                      if (type != CustomDnsServerType.local &&
                          type != CustomDnsServerType.fakeip) ...[
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: detour,
                          decoration: const InputDecoration(
                            labelText: '拨号出站（detour）',
                          ),
                          items: detourOptions
                              .map(
                                (v) => DropdownMenuItem(
                                  value: v,
                                  child: Text(_detourLabel(s, v)),
                                ),
                              )
                              .toList(),
                          onChanged: (v) =>
                              setDialogState(() => detour = v ?? ''),
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: resolver,
                          decoration: const InputDecoration(
                            labelText: '地址解析服务器（domain_resolver）',
                          ),
                          items: resolverOptions
                              .map(
                                (v) => DropdownMenuItem(
                                  value: v,
                                  child: Text(v.isEmpty ? '不使用' : v),
                                ),
                              )
                              .toList(),
                          onChanged: (v) =>
                              setDialogState(() => resolver = v ?? ''),
                        ),
                      ],
                      if (error != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          error!,
                          style: TextStyle(fontSize: 11.5, color: mc.danger),
                        ),
                      ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () {
                    final tag = tagCtrl.text.trim();
                    if (tag.isEmpty) {
                      setDialogState(() => error = '请填写 tag');
                      return;
                    }
                    final reserved = <String>{
                      s.effectiveDnsDirectServerTag,
                      s.effectiveDnsRemoteServerTag,
                      s.effectiveDnsLocalServerTag,
                    };
                    if (reserved.contains(tag)) {
                      setDialogState(() => error = 'tag 与内置服务器重名');
                      return;
                    }
                    final duplicated = s.customDnsServers.any(
                      (item) =>
                          item.id != initial?.id && item.tag.trim() == tag,
                    );
                    if (duplicated) {
                      setDialogState(() => error = 'tag 已存在');
                      return;
                    }
                    if (type.isNetwork && serverCtrl.text.trim().isEmpty) {
                      setDialogState(() => error = '请填写服务器地址');
                      return;
                    }
                    final portText = portCtrl.text.trim();
                    final port = portText.isEmpty
                        ? null
                        : int.tryParse(portText);
                    if (portText.isNotEmpty && (port == null || port <= 0)) {
                      setDialogState(() => error = '端口必须是正整数');
                      return;
                    }
                    final server = CustomDnsServer(
                      id:
                          initial?.id ??
                          'dns-${DateTime.now().millisecondsSinceEpoch}',
                      tag: tag,
                      type: type,
                      server: serverCtrl.text.trim(),
                      serverPort: port,
                      path: pathCtrl.text.trim(),
                      tlsServerName: sniCtrl.text.trim(),
                      detour: detour,
                      domainResolver: resolver,
                      inet4Range: inet4Ctrl.text.trim(),
                      inet6Range: inet6Ctrl.text.trim(),
                      enabled: initial?.enabled ?? true,
                    );
                    Navigator.of(ctx).pop(server);
                  },
                  child: const Text('保存'),
                ),
              ],
            );
          },
        );
      },
    ).whenComplete(() {
      tagCtrl.dispose();
      serverCtrl.dispose();
      portCtrl.dispose();
      pathCtrl.dispose();
      sniCtrl.dispose();
      inet4Ctrl.dispose();
      inet6Ctrl.dispose();
    });
  }

  String _detourLabel(AppSettings s, String tag) {
    if (tag.isEmpty) return '不使用（直连拨号）';
    if (tag == s.effectiveRouteProxyOutboundTag) return '代理 ($tag)';
    if (tag == logicalDirectTag) return '直连 ($tag)';
    return tag;
  }
}

// -----------------------------------------------------------------------------
// 自定义服务器卡片
// -----------------------------------------------------------------------------

class _CustomServerCard extends StatelessWidget {
  const _CustomServerCard({
    required this.server,
    required this.locked,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  final CustomDnsServer server;
  final bool locked;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final active = server.enabled && !locked;
    final detail = _detailText();
    return MeridianCard(
      radius: 10,
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: active ? mc.accentSoft : mc.surfaceRecessed,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: active
                    ? mc.accent.withValues(alpha: 0.26)
                    : mc.borderSubtle,
              ),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.dns_outlined,
              size: 15,
              color: active ? mc.accent : mc.inkMuted,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        server.tag.isEmpty ? '(无 tag)' : server.tag,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: active ? mc.inkPrimary : mc.inkSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    MeridianPill(
                      text: server.type.id,
                      fg: active ? mc.accent : mc.inkMuted,
                      bg: active ? mc.accentSoft : mc.surfaceRecessed,
                      borderColor: active
                          ? mc.accent.withValues(alpha: 0.3)
                          : mc.borderSubtle,
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeridianTheme.mono(
                    size: 11,
                    color: active ? mc.inkSecondary : mc.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Switch.adaptive(
            value: server.enabled,
            activeTrackColor: mc.accent,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onChanged: locked ? null : onToggle,
          ),
          IconButton(
            tooltip: '编辑',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            onPressed: locked ? null : onEdit,
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: '删除',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            onPressed: locked ? null : onDelete,
            icon: Icon(Icons.delete_outline_rounded, color: mc.danger),
          ),
        ],
      ),
    );
  }

  String _detailText() {
    switch (server.type) {
      case CustomDnsServerType.local:
        return '本地系统解析';
      case CustomDnsServerType.hosts:
        return server.path.isEmpty ? 'Hosts 默认文件' : server.path;
      case CustomDnsServerType.fakeip:
        return '${server.inet4Range} · ${server.inet6Range}';
      case CustomDnsServerType.dhcp:
        return server.server.isEmpty ? '默认接口' : '接口 ${server.server}';
      case CustomDnsServerType.udp:
      case CustomDnsServerType.tcp:
      case CustomDnsServerType.https:
      case CustomDnsServerType.tls:
      case CustomDnsServerType.quic:
      case CustomDnsServerType.h3:
        final port = server.serverPort;
        return port == null ? server.server : '${server.server}:$port';
    }
  }
}

// -----------------------------------------------------------------------------
// 共用小组件（与路由页保持一致的视觉密度）
// -----------------------------------------------------------------------------

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 940),
        child: MeridianCard(
          radius: 12,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.35,
                  color: mc.inkMuted,
                ),
              ),
              const SizedBox(height: 10),
              Divider(height: 1, color: mc.borderSubtle),
              const SizedBox(height: 12),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.5,
                  color: mc.inkSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        Switch.adaptive(
          value: value,
          activeTrackColor: mc.accent,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

/// 可编辑的单行文本字段：失焦、回车或点对勾时持久化。
class _EditableField extends StatefulWidget {
  const _EditableField({
    required this.label,
    required this.value,
    required this.onPersist,
    this.hint,
  });

  final String label;
  final String value;
  final ValueChanged<String> onPersist;
  final String? hint;

  @override
  State<_EditableField> createState() => _EditableFieldState();
}

class _EditableFieldState extends State<_EditableField> {
  late final TextEditingController _controller;
  late final FocusNode _focus;

  /// 已经提交过的值：回车与失焦可能连续触发，避免重复落盘。
  String? _lastCommitted;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value);
    _focus = FocusNode()..addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(_EditableField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 外部（导入 / 其他页面）改了设置时同步显示值；用户正在输入时不打断。
    if (widget.value != _controller.text && !_focus.hasFocus) {
      _controller.text = widget.value;
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!_focus.hasFocus) _commit();
  }

  void _commit() {
    final value = _controller.text.trim();
    // 空值会让生成的 DNS 服务器缺少地址，内核直接拒绝；忽略空输入。
    if (value.isEmpty || value == widget.value || value == _lastCommitted) {
      return;
    }
    _lastCommitted = value;
    widget.onPersist(value);
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      focusNode: _focus,
      onSubmitted: (_) => _commit(),
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
        suffixIcon: IconButton(
          tooltip: '保存',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.check_rounded, size: 18),
          onPressed: _commit,
        ),
      ),
    );
  }
}

class _ReadOnlyField extends StatelessWidget {
  const _ReadOnlyField({
    required this.label,
    required this.value,
    this.muted = false,
  });

  final String label;
  final String value;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            color: muted ? mc.inkMuted : mc.inkSecondary,
          ),
        ),
        const SizedBox(height: 5),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: mc.surfaceRecessed,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: mc.border),
          ),
          child: Text(
            value.isEmpty ? '—' : value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeridianTheme.mono(
              size: 12,
              color: muted ? mc.inkMuted : mc.inkPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

/// 混合模式提示：当前以配置文件为准，本页只读。
class _HybridNotice extends StatelessWidget {
  const _HybridNotice();

  static const String message = '当前以配置文件为准，打开「覆盖原配置的 DNS」后才能编辑';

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
