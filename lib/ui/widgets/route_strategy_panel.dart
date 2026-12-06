import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/config/config_policy.dart' show logicalDirectTag;
import '../../core/models/app_settings.dart';
import '../../core/models/dns_route_options.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import 'meridian_components.dart';
import 'per_app_proxy_dialog.dart';

/// 官方 / 社区常用的 sing-box v1.14 `.srs` 规则集预设。
///
/// 只定义 tag 与下载地址，真正的启用状态存在 `settings.routeRuleSets`。
/// UI（路由策略面板与规则编辑器）共用这份列表，避免两处 tag 拼写漂移。
class SingBoxRuleSetPreset {
  const SingBoxRuleSetPreset({
    required this.tag,
    required this.label,
    required this.url,
    required this.description,
  });

  final String tag;
  final String label;
  final String url;
  final String description;
}

const List<SingBoxRuleSetPreset> kSingBoxRuleSetPresets = <SingBoxRuleSetPreset>[
  SingBoxRuleSetPreset(
    tag: 'geosite-cn',
    label: 'geosite-cn',
    url: 'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs',
    description: '国内常见站点域名（含 Google/Apple 中国站等）',
  ),
  SingBoxRuleSetPreset(
    tag: 'geoip-cn',
    label: 'geoip-cn',
    url: 'https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs',
    description: '中国大陆 IP 段',
  ),
  SingBoxRuleSetPreset(
    tag: 'category-ads-all',
    label: 'category-ads-all',
    url: 'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs',
    description: '常见广告 / 跟踪域名，可直接 reject',
  ),
  SingBoxRuleSetPreset(
    tag: 'geosite-geolocation-!cn',
    label: 'geolocation-!cn',
    url: 'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-geolocation-!cn.srs',
    description: '非中国大陆站点（geolocation-!cn）',
  ),
];

/// 按 tag 找预设；找不到返回 null。
SingBoxRuleSetPreset? findRuleSetPreset(String tag) {
  final normalized = tag.trim();
  for (final preset in kSingBoxRuleSetPresets) {
    if (preset.tag == normalized) return preset;
  }
  return null;
}

/// 把预设转换成可直接写入设置的规则集条目。
RouteRuleSetEntry presetRuleSetEntry(
  SingBoxRuleSetPreset preset, {
  String? id,
}) {
  return RouteRuleSetEntry(
    id: id ?? 'rule-set-${preset.tag}-${DateTime.now().millisecondsSinceEpoch}',
    tag: preset.tag,
    type: RouteRuleSetType.remote,
    format: RouteRuleSetFormat.binary,
    url: preset.url,
    updateInterval: '1d',
    enabled: true,
  );
}

/// 「路由与 DNS · 路由策略」页签。
///
/// 覆盖 sing-box v1.14 `route` 的常用顶层配置：
///   * 最终出站；
///   * 进程与系统网络接口（auto_detect_interface / find_process /
///     override_android_vpn / default_interface / default_mark /
///     default_domain_resolver）；
///   * 多网络策略与回退（default_network_strategy / network_type /
///     fallback_network_type / fallback_delay）；
///   * 规则集（route.rule_set）。
///
/// 混合模式下全部只读：运行时路由来自配置文件，界面只做展示。
class RouteStrategyPanel extends StatefulWidget {
  const RouteStrategyPanel({
    super.key,
    required this.controller,
    required this.routeFinalOptions,
    required this.routeFinalLabel,
  });

  final AppController controller;

  /// 最终出站候选（由页面统一计算）。
  final List<String> Function(AppSettings settings) routeFinalOptions;

  /// 最终出站的展示文案。
  final String Function(AppSettings settings, String tag) routeFinalLabel;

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

  /// 本机 runtime 目录里的规则集缓存文件。
  List<_RuleSetCacheFile> _cacheFiles = const [];
  bool _cacheLoaded = false;
  bool _refreshingCache = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    // 异步扫描 runtime 目录；失败只影响状态展示，不影响任何设置。
    unawaited(_scanRuleSetCache());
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

  bool get _isHybrid =>
      !_settings.overrideProfileDnsRoute &&
      (widget.controller.activeProfile?.hasRawJson ?? false);

  Future<void> _persist(AppSettings updated) async {
    await widget.controller.updateSettings(updated, reloadCore: true);
    if (mounted) setState(() {});
    unawaited(_scanRuleSetCache());
  }

  String _routeFinalOrDefault(String value) =>
      value.isEmpty ? _settings.effectiveRouteProxyOutboundTag : value;

  @override
  Widget build(BuildContext context) {
    final s = _settings;
    final locked = _isHybrid;
    return ListView(
      padding: const EdgeInsets.all(22),
      children: [
        if (locked) ...[
          const _HybridNotice(),
          const SizedBox(height: 12),
        ],
        _SectionCard(
          title: '默认出站策略',
          children: [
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
        _SectionCard(
          title: '进程与系统网络接口',
          children: [
            _ToggleRow(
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
            _ToggleRow(
              title: '进程匹配',
              subtitle: '按进程名 / 路径 / Android 包名分流（find_process）',
              value: s.routeFindProcess,
              onChanged: locked
                  ? null
                  : (v) => _persist(s.copyWith(routeFindProcess: v)),
            ),
            const SizedBox(height: 10),
            _ToggleRow(
              title: '覆盖 Android VPN',
              subtitle: '允许在 Android 上覆盖已有 VPN 连接（override_android_vpn）',
              value: s.routeOverrideAndroidVpn,
              onChanged: locked
                  ? null
                  : (v) => _persist(s.copyWith(routeOverrideAndroidVpn: v)),
            ),
            const SizedBox(height: 12),
            _EditableField(
              label: '默认出口网卡（可选）',
              value: s.routeDefaultInterface,
              hint: 'eth0 / en0',
              enabled: !locked,
              onPersist: (v) => _persist(s.copyWith(routeDefaultInterface: v)),
            ),
            const SizedBox(height: 10),
            _EditableField(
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
              onChanged: locked
                  ? null
                  : (v) => _persist(
                        s.copyWith(routeDefaultDomainResolver: v ?? ''),
                      ),
            ),
            const SizedBox(height: 6),
            Text(
              '仅当启用自定义 DNS 时生效；留空或指向不存在的服务器时使用直连 DNS。',
              style: TextStyle(fontSize: 10.5, color: context.mc.inkMuted),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _SectionCard(
          title: '多网络策略与回退',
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
            _EditableField(
              label: '回退延迟（可选）',
              value: s.routeDefaultFallbackDelay,
              hint: '300ms',
              enabled: !locked,
              onPersist: (v) =>
                  _persist(s.copyWith(routeDefaultFallbackDelay: v)),
            ),
          ],
        ),
        if (AppSettings.isMobileHost) ...[
          const SizedBox(height: 12),
          _buildPerAppProxyCard(s),
        ],
        const SizedBox(height: 12),
        _buildRuleSetsCard(s, locked),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Android 分应用代理
  // ---------------------------------------------------------------------------

  Widget _buildPerAppProxyCard(AppSettings s) {
    final mc = context.mc;
    final selectedCount = s.perAppProxyPackages.length;
    return _SectionCard(
      title: '分应用代理（Android）',
      children: [
        Text(
          '控制哪些应用走系统 VPN。白名单 / 黑名单名单变化后需要重载内核。',
          style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final mode in PerAppProxyMode.values)
              ChoiceChip(
                label: Text(
                  switch (mode) {
                    PerAppProxyMode.all => '全部应用代理',
                    PerAppProxyMode.allowlist => '仅选中应用代理（白名单）',
                    PerAppProxyMode.disallowlist => '绕过选中应用（黑名单）',
                  },
                  style: const TextStyle(fontSize: 12),
                ),
                selected: s.perAppProxyMode == mode,
                onSelected: (_) => _persist(
                  s.copyWith(perAppProxyMode: mode),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MeridianPill(
              icon: Icons.apps_rounded,
              text: '已选 $selectedCount 个应用',
              fg: mc.inkSecondary,
              mono: false,
            ),
            OutlinedButton.icon(
              onPressed: s.perAppProxyMode == PerAppProxyMode.all
                  ? null
                  : _pickPerAppPackages,
              icon: const Icon(Icons.playlist_add_check_rounded, size: 16),
              label: const Text('选择应用', style: TextStyle(fontSize: 12.5)),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 32),
              ),
            ),
          ],
        ),
        if (s.perAppProxyMode == PerAppProxyMode.allowlist &&
            selectedCount == 0) ...[
          const SizedBox(height: 6),
          Text(
            '白名单至少需要选择一个已安装应用，否则内核会拒绝启动。',
            style: TextStyle(fontSize: 10.5, color: mc.warning),
          ),
        ],
      ],
    );
  }

  Future<void> _pickPerAppPackages() async {
    await showDialog<List<String>>(
      context: context,
      builder: (_) => PerAppProxyDialog(controller: widget.controller),
    );
    // 弹窗内已通过 updateSettings 落盘并触发热重载，这里只需刷新自身。
    if (mounted) setState(() {});
  }

  // ---------------------------------------------------------------------------
  // 规则集缓存状态
  // ---------------------------------------------------------------------------

  Future<void> _scanRuleSetCache() async {
    try {
      final runtimeDir =
          await widget.controller.storage.getRuntimeWorkDir();
      final files = <_RuleSetCacheFile>[];
      final directory = Directory(runtimeDir);
      if (directory.existsSync()) {
        for (final entity in directory.listSync(followLinks: false)) {
          if (entity is! File) continue;
          final name = entity.uri.pathSegments.last;
          if (name == 'cache.db' || name.endsWith('.srs')) {
            final stat = entity.statSync();
            files.add(
              _RuleSetCacheFile(
                name: name,
                sizeBytes: stat.size,
                modifiedAt: stat.modified,
              ),
            );
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _cacheFiles = files;
        _cacheLoaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _cacheLoaded = true);
    }
  }

  Future<void> _refreshRuleSetCache() async {
    if (_refreshingCache) return;
    setState(() => _refreshingCache = true);
    try {
      final wasConnected = widget.controller.isConnected;
      if (wasConnected) {
        await widget.controller.reloadTunnelIfRunning();
      }
      await _scanRuleSetCache();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            wasConnected
                ? '已重新加载内核，并刷新规则集缓存状态'
                : '核心未运行，已刷新本机缓存文件状态',
          ),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('刷新规则集缓存失败：$error')),
      );
    } finally {
      if (mounted) setState(() => _refreshingCache = false);
    }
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

  // ---------------------------------------------------------------------------
  // 规则集
  // ---------------------------------------------------------------------------

  Widget _buildRuleSetsCard(AppSettings s, bool locked) {
    final mc = context.mc;
    final entries = s.routeRuleSets;
    return _SectionCard(
      title: '规则集 (rule_set)',
      children: [
        Text(
          '为 route / DNS 规则提供远程或本地规则集定义。远程规则集需要下载地址，'
          '本地规则集需要文件路径。',
          style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
        ),
        const SizedBox(height: 10),
        Text(
          '常用 .srs 预设：点一下即可添加并启用（再次点击切换启用状态）',
          style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in kSingBoxRuleSetPresets)
              Tooltip(
                message: preset.description,
                child: FilterChip(
                  label: Text(
                    preset.label,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  selected: entries.any(
                    (entry) => entry.tag == preset.tag && entry.enabled,
                  ),
                  onSelected: locked
                      ? null
                      : (selected) => _togglePreset(preset, selected),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        _buildCacheStatus(mc),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MeridianPill(
              icon: Icons.rule_folder_outlined,
              text: '共 ${entries.length} 个',
              fg: mc.inkSecondary,
              mono: false,
            ),
            FilledButton.icon(
              onPressed: locked ? null : _addRuleSet,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('新增规则集', style: TextStyle(fontSize: 13)),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 32),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (entries.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            decoration: BoxDecoration(
              color: mc.surfaceRecessed,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: mc.border),
            ),
            child: Text(
              '尚无规则集',
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            ),
          )
        else
          for (var i = 0; i < entries.length; i++) ...[
            _RuleSetCard(
              entry: entries[i],
              locked: locked,
              onToggle: (v) => _toggleRuleSet(entries[i], v),
              onEdit: () => _editRuleSet(entries[i]),
              onDelete: () => _deleteRuleSet(entries[i]),
            ),
            if (i != entries.length - 1) const SizedBox(height: 8),
          ],
      ],
    );
  }

  Widget _buildCacheStatus(MeridianColors mc) {
    final entries = _settings.routeRuleSets;
    final totalBytes = _cacheFiles.fold<int>(
      0,
      (sum, file) => sum + file.sizeBytes,
    );
    final latest = _cacheFiles.isEmpty
        ? null
        : _cacheFiles
            .map((file) => file.modifiedAt)
            .reduce((a, b) => a.isAfter(b) ? a : b);
    final detail = !_cacheLoaded
        ? '正在读取 runtime 目录…'
        : _cacheFiles.isEmpty
            ? 'runtime 目录暂无 cache.db / .srs 缓存'
            : '${_cacheFiles.length} 个文件 · ${_formatBytes(totalBytes)}'
                '${latest == null ? '' : ' · 最近更新 ${_formatTime(latest)}'}';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MeridianPill(
                icon: Icons.storage_rounded,
                text: '规则集 ${entries.length} 个',
                fg: mc.inkSecondary,
                mono: false,
              ),
              OutlinedButton.icon(
                onPressed: _refreshingCache ? null : _refreshRuleSetCache,
                icon: _refreshingCache
                    ? const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      )
                    : const Icon(Icons.refresh_rounded, size: 15),
                label: Text(
                  _refreshingCache ? '刷新中' : '手动刷新规则集缓存',
                  style: const TextStyle(fontSize: 12.5),
                ),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 30),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            detail,
            style: MeridianTheme.mono(size: 10.5, color: mc.inkMuted),
          ),
          if (_cacheFiles.isNotEmpty) ...[
            const SizedBox(height: 4),
            for (final file in _cacheFiles.take(4))
              Text(
                '${file.name} · ${_formatBytes(file.sizeBytes)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeridianTheme.mono(size: 10.5, color: mc.inkMuted),
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _togglePreset(
    SingBoxRuleSetPreset preset,
    bool selected,
  ) async {
    final entries = List<RouteRuleSetEntry>.from(_settings.routeRuleSets);
    final index = entries.indexWhere((entry) => entry.tag == preset.tag);
    if (index >= 0) {
      entries[index] = entries[index].copyWith(enabled: selected);
    } else if (selected) {
      entries.add(presetRuleSetEntry(preset));
    }
    await _persist(_settings.copyWith(routeRuleSets: entries));
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB'];
    var value = bytes / 1024.0;
    var i = 0;
    while (value >= 1024 && i < units.length - 1) {
      value /= 1024;
      i++;
    }
    return '${value.toStringAsFixed(1)} ${units[i]}';
  }

  static String _formatTime(DateTime time) {
    final local = time.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  Future<void> _addRuleSet() async {
    final entry = await _showRuleSetDialog();
    if (entry == null) return;
    final entries = List<RouteRuleSetEntry>.from(_settings.routeRuleSets)
      ..add(entry);
    await _persist(_settings.copyWith(routeRuleSets: entries));
  }

  Future<void> _editRuleSet(RouteRuleSetEntry entry) async {
    final updated = await _showRuleSetDialog(initial: entry);
    if (updated == null) return;
    final entries = [
      for (final item in _settings.routeRuleSets)
        item.id == entry.id ? updated : item,
    ];
    await _persist(_settings.copyWith(routeRuleSets: entries));
  }

  Future<void> _toggleRuleSet(RouteRuleSetEntry entry, bool enabled) async {
    final entries = [
      for (final item in _settings.routeRuleSets)
        item.id == entry.id ? item.copyWith(enabled: enabled) : item,
    ];
    await _persist(_settings.copyWith(routeRuleSets: entries));
  }

  Future<void> _deleteRuleSet(RouteRuleSetEntry entry) async {
    final entries = _settings.routeRuleSets
        .where((item) => item.id != entry.id)
        .toList(growable: false);
    await _persist(_settings.copyWith(routeRuleSets: entries));
  }

  Future<RouteRuleSetEntry?> _showRuleSetDialog({
    RouteRuleSetEntry? initial,
  }) {
    final s = _settings;
    final tagCtrl = TextEditingController(text: initial?.tag ?? '');
    final urlCtrl = TextEditingController(text: initial?.url ?? '');
    final pathCtrl = TextEditingController(text: initial?.path ?? '');
    final intervalCtrl = TextEditingController(
      text: initial?.updateInterval ?? '',
    );
    var type = initial?.type ?? RouteRuleSetType.remote;
    var format = initial?.format ?? RouteRuleSetFormat.binary;
    var downloadDetour = initial?.downloadDetour ?? '';
    String? error;

    final detourOptions = <String>{
      '',
      s.effectiveRouteProxyOutboundTag,
      logicalDirectTag,
      if (downloadDetour.isNotEmpty) downloadDetour,
    }.toList(growable: false);

    return showDialog<RouteRuleSetEntry>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final mc = ctx.mc;
            return AlertDialog(
              title: Text(
                initial == null ? '新增规则集' : '编辑规则集',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
              content: SizedBox(
                width: 460,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DropdownButtonFormField<RouteRuleSetType>(
                        isExpanded: true,
                        initialValue: type,
                        decoration: const InputDecoration(labelText: '类型'),
                        items: RouteRuleSetType.values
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
                          hintText: 'geosite-cn / geoip-cn',
                        ),
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<RouteRuleSetFormat>(
                        isExpanded: true,
                        initialValue: format,
                        decoration: const InputDecoration(labelText: '格式'),
                        items: RouteRuleSetFormat.values
                            .map(
                              (f) => DropdownMenuItem(
                                value: f,
                                child: Text(f.label),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setDialogState(() => format = v);
                        },
                      ),
                      const SizedBox(height: 10),
                      if (type == RouteRuleSetType.remote) ...[
                        TextField(
                          controller: urlCtrl,
                          decoration: const InputDecoration(
                            labelText: '下载地址',
                            hintText:
                                'https://example.com/geosite-cn.srs',
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: intervalCtrl,
                          decoration: const InputDecoration(
                            labelText: '更新间隔（可选）',
                            hintText: '1d',
                          ),
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: downloadDetour,
                          decoration: const InputDecoration(
                            labelText: '下载出站（可选）',
                          ),
                          items: detourOptions
                              .map(
                                (v) => DropdownMenuItem(
                                  value: v,
                                  child: Text(
                                    v.isEmpty
                                        ? '默认'
                                        : v ==
                                                s.effectiveRouteProxyOutboundTag
                                            ? '代理 ($v)'
                                            : v == logicalDirectTag
                                                ? '直连 ($v)'
                                                : v,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (v) =>
                              setDialogState(() => downloadDetour = v ?? ''),
                        ),
                      ] else
                        TextField(
                          controller: pathCtrl,
                          decoration: const InputDecoration(
                            labelText: '本地文件路径',
                            hintText: '/path/to/rules.srs',
                          ),
                        ),
                      if (error != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          error!,
                          style: TextStyle(fontSize: 11.5, color: mc.danger),
                        ),
                      ],
                    ],
                  ),
                ),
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
                    final duplicated = s.routeRuleSets.any(
                      (item) => item.id != initial?.id && item.tag.trim() == tag,
                    );
                    if (duplicated) {
                      setDialogState(() => error = 'tag 已存在');
                      return;
                    }
                    if (type == RouteRuleSetType.remote &&
                        urlCtrl.text.trim().isEmpty) {
                      setDialogState(() => error = '请填写下载地址');
                      return;
                    }
                    if (type == RouteRuleSetType.local &&
                        pathCtrl.text.trim().isEmpty) {
                      setDialogState(() => error = '请填写本地文件路径');
                      return;
                    }
                    final entry = RouteRuleSetEntry(
                      id: initial?.id ??
                          'rule-set-${DateTime.now().millisecondsSinceEpoch}',
                      tag: tag,
                      type: type,
                      format: format,
                      url: urlCtrl.text.trim(),
                      path: pathCtrl.text.trim(),
                      downloadDetour: downloadDetour,
                      updateInterval: intervalCtrl.text.trim(),
                      enabled: initial?.enabled ?? true,
                    );
                    Navigator.of(ctx).pop(entry);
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
      urlCtrl.dispose();
      pathCtrl.dispose();
      intervalCtrl.dispose();
    });
  }
}

class _RuleSetCacheFile {
  const _RuleSetCacheFile({
    required this.name,
    required this.sizeBytes,
    required this.modifiedAt,
  });

  final String name;
  final int sizeBytes;
  final DateTime modifiedAt;
}

// -----------------------------------------------------------------------------
// 规则集卡片与网络类型多选
// -----------------------------------------------------------------------------

class _RuleSetCard extends StatelessWidget {
  const _RuleSetCard({
    required this.entry,
    required this.locked,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  final RouteRuleSetEntry entry;
  final bool locked;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final active = entry.enabled && !locked;
    final detail = entry.type == RouteRuleSetType.remote
        ? entry.url
        : entry.path;
    return MeridianCard(
      radius: 10,
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: active ? mc.signalUpSoft : mc.surfaceRecessed,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: active
                    ? mc.signalUp.withValues(alpha: 0.26)
                    : mc.borderSubtle,
              ),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.rule_folder_outlined,
              size: 15,
              color: active ? mc.signalUp : mc.inkMuted,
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
                        entry.tag,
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
                      text: '${entry.type.id} · ${entry.format.id}',
                      fg: active ? mc.signalUp : mc.inkMuted,
                      bg: active ? mc.signalUpSoft : mc.surfaceRecessed,
                      borderColor: active
                          ? mc.signalUp.withValues(alpha: 0.3)
                          : mc.borderSubtle,
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  detail.isEmpty ? '—' : detail,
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
            value: entry.enabled,
            activeTrackColor: mc.signalUp,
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

// -----------------------------------------------------------------------------
// 共用小组件（与路由页保持一致的视觉密度）
// -----------------------------------------------------------------------------

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return MeridianCard(
      radius: 12,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianSectionHeader(title: title),
          const SizedBox(height: 10),
          ...children,
        ],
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

  /// 传 null 表示只读（混合模式）。
  final ValueChanged<bool>? onChanged;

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
    this.enabled = true,
    this.keyboardType,
  });

  final String label;
  final String value;
  final ValueChanged<String> onPersist;
  final String? hint;
  final bool enabled;
  final TextInputType? keyboardType;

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
    if (!widget.enabled) return;
    final value = _controller.text.trim();
    if (value == widget.value || value == _lastCommitted) return;
    _lastCommitted = value;
    widget.onPersist(value);
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      focusNode: _focus,
      enabled: widget.enabled,
      keyboardType: widget.keyboardType,
      onSubmitted: (_) => _commit(),
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
        suffixIcon: widget.enabled
            ? IconButton(
                tooltip: '保存',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.check_rounded, size: 18),
                onPressed: _commit,
              )
            : null,
      ),
    );
  }
}

/// 混合模式提示：当前以配置文件为准，本页只读。
class _HybridNotice extends StatelessWidget {
  const _HybridNotice();

  static const String message = '当前以配置文件为准，打开「覆盖原配置」后才能编辑';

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
