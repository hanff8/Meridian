import 'package:flutter/material.dart';

import '../../core/models/app_settings.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import 'meridian_components.dart';
import 'per_app_proxy_dialog.dart';

/// 规则集预设目录已下沉到纯 Dart 的 `core/config/rule_set_catalog.dart`。
///
/// 这里保留 `export`，让既有 `import 'route_strategy_panel.dart'` 的调用方
/// （规则编辑器、Phase 2 回归测试）继续看到 `kSingBoxRuleSetPresets` /
/// `findRuleSetPreset` / `presetRuleSetEntry` 等符号，无需逐个改 import。
export '../../core/config/rule_set_catalog.dart';

/// 「路由与 DNS · 路由策略」页签。
///
/// 覆盖 sing-box v1.14 `route` 的常用顶层配置：
///   * 最终出站；
///   * 进程与系统网络接口（auto_detect_interface / find_process /
///     override_android_vpn / default_interface / default_mark /
///     default_domain_resolver）；
///   * 多网络策略与回退（default_network_strategy / network_type /
///     fallback_network_type / fallback_delay）。
///
/// 规则集（route.rule_set）的定义、下载与缓存状态集中在「规则集」页签，
/// 这里只保留入口说明，避免同一份配置两处维护。
///
/// 路由混合模式（未覆盖原配置的路由 + 当前配置是导入的原生 JSON）下全部
/// 只读：运行时路由来自配置文件，界面只做展示。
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

  /// 路由混合模式只受「覆盖原配置的路由」开关控制，DNS 覆盖开关不影响它。
  bool get _isRouteHybrid =>
      !_settings.overrideProfileRoute &&
      (widget.controller.activeProfile?.hasRawJson ?? false);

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
    return ListView(
      padding: const EdgeInsets.all(22),
      children: [
        _SectionCard(
          title: '原配置的路由',
          children: [
            // 这个开关自身永远可点：它就是解锁本页其余路由设置的那把钥匙。
            _ToggleRow(
              title: '覆盖原配置的路由',
              subtitle:
                  '开启后运行时配置的路由规则与最终出站完全由本页设置生成，忽略导入配置文件中的对应部分；'
                  '关闭时在本页规则之外保留原配置自带的路由。仅对导入的 JSON / 模板配置有效',
              value: s.overrideProfileRoute,
              onChanged: (v) =>
                  _persist(s.copyWith(overrideProfileRoute: v)),
            ),
          ],
        ),
        if (locked) ...[
          const SizedBox(height: 12),
          const _HybridNotice(),
        ],
        const SizedBox(height: 12),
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
        _buildRuleSetsHintCard(s),
      ],
    );
  }

  /// 规则集入口说明。
  ///
  /// 规则集定义与缓存的完整管理已迁到「规则集」页签（[RuleSetPanel]），
  /// 这里只保留计数与跳转说明，避免两个页面各维护一套编辑逻辑。
  Widget _buildRuleSetsHintCard(AppSettings s) {
    final mc = context.mc;
    return _SectionCard(
      title: '规则集 (rule_set)',
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.rule_folder_outlined, size: 16, color: mc.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '规则集的定义、下载与缓存状态已移至顶部「规则集」页签集中管理；'
                '这里只为路由 / DNS 规则提供引用来源。',
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.5,
                  color: mc.inkSecondary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            MeridianPill(
              icon: Icons.rule_folder_outlined,
              text: '已配置 ${s.routeRuleSets.length} 个',
              fg: mc.inkSecondary,
              mono: false,
            ),
          ],
        ),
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

  static const String message = '当前以配置文件为准，打开「覆盖原配置的路由」后才能编辑';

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
