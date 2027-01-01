import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/config/dns_route_builder.dart';
import '../../core/models/app_settings.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_glass.dart';
import '../theme/meridian_theme.dart';
import '../widgets/categorized_outbound_picker.dart';
import '../widgets/dns_rule_editor_dialog.dart';
import '../widgets/dns_settings_panel.dart';
import '../widgets/dynamic_rule_dialog.dart';
import '../widgets/meridian_components.dart';
import '../widgets/route_rule_editor_dialog.dart';
import '../widgets/route_strategy_panel.dart';

/// DNS 与路由的集中配置页。
///
/// 包含两个 tab：
///   1. DNS  —— DNS 基础设置（可折叠）+ DNS 规则（结构化规则卡片与拖拽排序）
///   2. 路由 —— 路由策略（可折叠）+ 路由规则（结构化规则卡片与拖拽排序）
///
/// 规则集管理与商店已拆分为一级「规则集」页面；当提供 [onOpenRuleSets] 时，
/// 顶部会显示快捷入口按钮「规则集商店」。
/// 这里是 DNS / 绕过大陆唯一的设置入口，全部持久化都通过
/// [AppController.updateSettings] 完成；「路由编辑」草稿已迁到「模板与部署」。
/// 本页设置作为客户端全局覆写（Override）作用于当前激活配置。
class RoutingScreen extends StatefulWidget {
  const RoutingScreen({
    super.key,
    required this.controller,
    this.onOpenRuleSets,
  });

  final AppController controller;
  final VoidCallback? onOpenRuleSets;

  @override
  State<RoutingScreen> createState() => _RoutingScreenState();
}

class _RoutingScreenState extends State<RoutingScreen>
    with SingleTickerProviderStateMixin {
  static const List<String> _tabLabels = [
    'DNS',
    '路由',
  ];

  /// 精简合成里「直连」出站的固定 tag；导入配置里的直连出站也统一映射成它。
  static const String _directOutboundTag = 'direct';

  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _tabLabels.length, vsync: this);
    // 设置可能在别的页面（核心设置、模板与部署）被改；本页的只读判定与
    // 规则集状态都要跟随刷新，按 AGENTS.md 的跨页同步规范注册监听。
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _tabController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  AppSettings get _settings => widget.controller.settings;

  bool get _hasRawProfile =>
      widget.controller.activeKernelConfig?.isRawPassthrough ?? false;

  /// 原生直通配置模式下，DNS 与路由完全按原文运行，不做混合覆盖。
  bool get _isDnsHybrid => _hasRawProfile;

  bool get _isRouteHybrid => _hasRawProfile;

  Future<void> _persist(AppSettings updated) async {
    await widget.controller.updateSettings(updated, reloadCore: true);
    if (!mounted) return;
    setState(() {});
  }

  /// 保存引用了规则集的规则：由 [AppController.saveRuleWithRuleSets] 先补齐
  /// 预设规则集定义、预下载本地 `.srs`，成功后才热重载；失败用 SnackBar 反馈，
  /// 不把未缓存的远端规则集直接推给运行中的内核。
  Future<void> _saveRule(
    AppSettings updated,
    Iterable<String> referencedRuleSets,
  ) async {
    final result = await widget.controller.saveRuleWithRuleSets(
      updated: updated,
      referencedRuleSetTags: referencedRuleSets,
    );
    if (!mounted) return;
    if (!result.ok) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(result.error ?? '保存规则失败'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }
    setState(() {});
  }

  // ---------------------------------------------------------------------------
  // DNS 规则操作
  // ---------------------------------------------------------------------------

  Future<void> _addDnsRule() async {
    final rule = await _showDnsRuleDialog(
      title: '新增 DNS 规则',
      initial: DnsRule(
        id: 'dns-${DateTime.now().millisecondsSinceEpoch}',
        server: _settings.dnsFinal,
        enabled: true,
      ),
    );
    if (rule == null) return;
    final rules = List<DnsRule>.from(_settings.dnsRules)..add(rule);
    await _saveRule(_settings.copyWith(dnsRules: rules), rule.ruleSets);
  }

  Future<void> _editDnsRule(DnsRule rule) async {
    final updated = await _showDnsRuleDialog(title: '编辑 DNS 规则', initial: rule);
    if (updated == null) return;
    final rules = [
      for (final r in _settings.dnsRules) r.id == rule.id ? updated : r,
    ];
    await _saveRule(_settings.copyWith(dnsRules: rules), updated.ruleSets);
  }

  Future<void> _toggleDnsRule(DnsRule rule, bool enabled) async {
    final rules = [
      for (final r in _settings.dnsRules)
        r.id == rule.id ? r.copyWith(enabled: enabled) : r,
    ];
    await _persist(_settings.copyWith(dnsRules: rules));
  }

  Future<void> _deleteDnsRule(DnsRule rule) async {
    final rules = _settings.dnsRules
        .where((r) => r.id != rule.id)
        .toList(growable: false);
    await _persist(_settings.copyWith(dnsRules: rules));
  }

  Future<void> _moveDnsRule(int from, int to) async {
    final rules = List<DnsRule>.from(_settings.dnsRules);
    if (to < 0 || to >= rules.length) return;
    final item = rules.removeAt(from);
    rules.insert(to, item);
    await _persist(_settings.copyWith(dnsRules: rules));
  }

  Future<void> _restoreDefaultDnsRules() async {
    final rules = DnsRouteDefaults.dnsRules();
    await _persist(_settings.copyWith(dnsRules: rules));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已恢复默认 DNS 规则')));
    }
  }

  // ---------------------------------------------------------------------------
  // 路由规则操作
  // ---------------------------------------------------------------------------

  /// 统一新增路由规则入口：整合快速规则、Loon/Surge 语法与 sing-box 高级规则，
  /// 混合模式下同样可用（新增规则将自动置顶优先于原配置规则）。
  Future<void> _addRouteRule() async {
    final result = await showAddRouteRuleDialog(
      context,
      controller: widget.controller,
      hybridMode: _isRouteHybrid,
    );
    if (result == null || !mounted) return;
    setState(() {});
    final parts = <String>[
      if (result.added > 0) '新增 ${result.added} 条',
      if (result.updated > 0) '更新 ${result.updated} 条',
      if (result.skipped > 0) '跳过 ${result.skipped} 条',
    ];
    final summary = parts.isEmpty ? '规则未变化' : parts.join('，');
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('$summary，核心已热重载生效'),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _editRouteRule(RouteRule rule) async {
    final updated = await _showRouteRuleDialog(title: '编辑路由规则', initial: rule);
    if (updated == null) return;
    final rules = [
      for (final r in _settings.routeRules) r.id == rule.id ? updated : r,
    ];
    await _saveRule(_settings.copyWith(routeRules: rules), updated.ruleSets);
  }

  Future<void> _toggleRouteRule(RouteRule rule, bool enabled) async {
    final rules = [
      for (final r in _settings.routeRules)
        r.id == rule.id ? r.copyWith(enabled: enabled) : r,
    ];
    await _persist(_settings.copyWith(routeRules: rules));
  }

  Future<void> _deleteRouteRule(RouteRule rule) async {
    final rules = _settings.routeRules
        .where((r) => r.id != rule.id)
        .toList(growable: false);
    await _persist(_settings.copyWith(routeRules: rules));
  }

  Future<void> _moveRouteRule(int from, int to) async {
    final rules = List<RouteRule>.from(_settings.routeRules);
    if (to < 0 || to >= rules.length) return;
    final item = rules.removeAt(from);
    rules.insert(to, item);
    await _persist(_settings.copyWith(routeRules: rules));
  }

  Future<void> _restoreDefaultRouteRules() async {
    final rules = DnsRouteDefaults.routeRules();
    await _persist(_settings.copyWith(routeRules: rules));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已恢复默认路由规则')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final hPad = MeridianTheme.isCompact(context) ? 14.0 : 20.0;
    final isGlass = context.isLiquidGlass;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final tabRadius = BorderRadius.circular(MeridianTheme.radiusControl);
    final activeName = widget.controller.activeKernelConfig?.name ?? '';
    final nameLabel = activeName.isEmpty ? '' : '「$activeName」';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, hPad, hPad, 0),
          child: MeridianPageHeader(
            title: '路由与 DNS',
            badge: MeridianPill(
              text: _hasRawProfile ? '原配置只读' : '托管配置',
              dotColor: _hasRawProfile ? mc.warning : mc.signalUp,
              fg: _hasRawProfile ? mc.warning : mc.signalUp,
              bg: _hasRawProfile ? mc.warningSoft : mc.signalUpSoft,
            ),
            subtitle: _hasRawProfile
                ? '查看当前原生直通配置$nameLabel的实时规则，支持新增置顶动态规则'
                : '管理当前托管配置$nameLabel实时生效的 DNS 与路由规则',
            actions: [
              if (widget.onOpenRuleSets != null)
                OutlinedButton.icon(
                  key: const ValueKey('routing-open-ruleset-store'),
                  onPressed: widget.onOpenRuleSets,
                  icon: const Icon(Icons.storefront_rounded, size: 16),
                  label: const Text('规则集商店', style: TextStyle(fontSize: 14)),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 34),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: isGlass
                  ? (isDark
                        ? const Color(0x660D1628)
                        : Colors.white.withValues(alpha: 0.56))
                  : colorScheme.surfaceContainerLow,
              borderRadius: tabRadius,
              border: Border.all(
                color: isGlass
                    ? (isDark
                          ? Colors.white.withValues(alpha: 0.14)
                          : Colors.white.withValues(alpha: 0.72))
                    : colorScheme.outlineVariant,
                width: 1,
              ),
            ),
            child: ClipRRect(
              borderRadius: tabRadius,
              child: Material(
                type: MaterialType.transparency,
                child: TabBar(
                  controller: _tabController,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  dividerColor: Colors.transparent,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 16),
                  tabs: [for (final label in _tabLabels) Tab(text: label)],
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _buildDnsTab(),
              _buildRouteTab(),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 1: DNS（基础设置 + DNS 规则）
  // ---------------------------------------------------------------------------

  Widget _buildDnsTab() {
    final mc = context.mc;
    final rules = _settings.dnsRules;
    final locked = _isDnsHybrid;
    return _buildRulesTabView(
      locked: locked,
      scope: _HybridScope.dns,
      unsupportedCount: widget.controller.unsupportedDnsRules.length,
      settingsSection: DnsSettingsPanel(
        controller: widget.controller,
        dnsFinalOptions: _dnsFinalOptions,
        dnsFinalLabel: _dnsFinalLabel,
        embedded: true,
      ),
      rulesSectionTitle: 'DNS 规则',
      toolbar: _RulesToolbar(
        count: rules.length,
        onAdd: locked ? null : _addDnsRule,
        onRestore: locked ? null : _restoreDefaultDnsRules,
        addLabel: '新增 DNS 规则',
      ),
      emptyText: '尚无 DNS 规则，可新增或恢复默认规则。',
      itemCount: rules.length,
      itemKey: (i) => ValueKey<String>('dns-rule-${rules[i].id}'),
      itemBuilder: (i) => _RuleCard(
        index: i,
        summary: _dnsRuleSummary(rules[i]),
        enabled: rules[i].enabled,
        locked: locked,
        dragHandle: _dragHandle(i, locked),
        onToggle: (v) => _toggleDnsRule(rules[i], v),
        onEdit: () => _editDnsRule(rules[i]),
        onDelete: () => _deleteDnsRule(rules[i]),
        onMoveUp: i == 0 ? null : () => _moveDnsRule(i, i - 1),
        onMoveDown: i == rules.length - 1 ? null : () => _moveDnsRule(i, i + 1),
        accentColor: mc.accent,
      ),
      onReorder: (oldIndex, newIndex) {
        unawaited(widget.controller.reorderDnsRules(oldIndex, newIndex));
      },
    );
  }

  /// 最终 DNS 出口的候选值：三个角色真实生效的 tag、启用的自定义服务器
  /// tag，外加当前值本身。
  ///
  /// 当前值可能来自导入配置（例如 `final: 'dns-hk'`），不在候选里，
  /// 必须保留它，否则下拉框会显示空白并把设置悄悄改掉。
  List<String> _dnsFinalOptions(AppSettings s) {
    final base = <String>{
      s.effectiveDnsRemoteServerTag,
      s.effectiveDnsDirectServerTag,
      s.effectiveDnsLocalServerTag,
      for (final server in s.customDnsServers)
        if (server.enabled && server.tag.trim().isNotEmpty) server.tag.trim(),
    }.toList(growable: false);
    final current = s.dnsFinal;
    if (current.isEmpty || base.contains(current)) return base;
    return [current, ...base];
  }

  /// `远程 (dns-remote)` 这种带角色名的文案；非角色 tag 原样显示。
  String _dnsFinalLabel(AppSettings s, String tag) {
    final role = switch (tag) {
      final v when v == s.effectiveDnsRemoteServerTag => '远程',
      final v when v == s.effectiveDnsDirectServerTag => '直连',
      final v when v == s.effectiveDnsLocalServerTag => '本地',
      _ => null,
    };
    return role == null ? tag : '$role ($tag)';
  }

  /// DNS / 路由页共用的滚动与拖拽布局（上方可折叠设置 + 下方规则列表）。
  ///
  /// 用 `SliverReorderableList` 而不是 `ReorderableListView`：页签外层已经有
  /// `TabBarView` 的滚动语义，用 sliver 可以把提示条、设置卡片、工具栏与可拖拽卡片
  /// 放进同一个滚动视图，窄屏下不会出现嵌套滚动导致的溢出或手势冲突。
  Widget _buildRulesTabView({
    required bool locked,
    required _HybridScope scope,
    required int unsupportedCount,
    required Widget settingsSection,
    required String rulesSectionTitle,
    required Widget toolbar,
    required String emptyText,
    required int itemCount,
    required Key Function(int index) itemKey,
    required Widget Function(int index) itemBuilder,
    required void Function(int oldIndex, int newIndex) onReorder,
  }) {
    final pad = MeridianTheme.isCompact(context) ? 14.0 : 20.0;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, pad, pad, 12),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (locked) ...[
                  _HybridModeNotice(scope: scope),
                  const SizedBox(height: 12),
                  _CollapsibleReadOnlySection(
                    title: scope == _HybridScope.dns
                        ? 'DNS 基础设置 · 原生直通只读'
                        : '路由策略 · 原生直通只读',
                    icon: scope == _HybridScope.dns
                        ? Icons.dns_rounded
                        : Icons.alt_route_rounded,
                    child: settingsSection,
                  ),
                ] else
                  settingsSection,
                const SizedBox(height: 16),
                MeridianSectionHeader(
                  title: rulesSectionTitle,
                  icon: Icons.format_list_bulleted_rounded,
                ),
                const SizedBox(height: 12),
                if (unsupportedCount > 0) ...[
                  _UnsupportedRulesNotice(count: unsupportedCount),
                  const SizedBox(height: 12),
                ],
                toolbar,
              ],
            ),
          ),
        ),
        if (itemCount == 0)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, pad),
            sliver: SliverToBoxAdapter(child: _EmptyHint(text: emptyText)),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, pad),
            sliver: SliverReorderableList(
              itemCount: itemCount,
              // SliverReorderableList 不自动加拖拽手势，只认卡片左侧手柄，
              // 避免在开关/按钮上误触发拖拽。
              onReorder: onReorder,
              proxyDecorator: _ruleProxyDecorator,
              itemBuilder: (context, index) => Padding(
                key: itemKey(index),
                padding: EdgeInsets.only(
                  bottom: index == itemCount - 1 ? 0 : 12,
                ),
                child: itemBuilder(index),
              ),
            ),
          ),
      ],
    );
  }

  /// 拖拽中的卡片抬升效果：边框与阴影都取自主题 token，亮暗一致。
  Widget _ruleProxyDecorator(
    Widget child,
    int index,
    Animation<double> animation,
  ) {
    final mc = context.mc;
    return AnimatedBuilder(
      animation: animation,
      // 拖拽时卡片被移出原来的 Material 上下文，Switch 等 Material 组件
      // 会报「No Material widget found」；代理层必须自带透明 Material。
      child: child,
      builder: (context, child) {
        final lift = Curves.easeOut.transform(animation.value);
        return Material(
          type: MaterialType.transparency,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: mc.accent.withValues(alpha: 0.35 + 0.3 * lift),
              ),
              boxShadow: [
                BoxShadow(
                  color: mc.cardShadow,
                  blurRadius: 10 + 12 * lift,
                  offset: Offset(0, 3 + 5 * lift),
                ),
              ],
            ),
            child: child,
          ),
        );
      },
    );
  }

  /// 拖拽手柄：锁定态置灰且不可拖，未锁定时显示抓取光标。
  Widget _dragHandle(int index, bool locked) {
    final mc = context.mc;
    return ReorderableDragStartListener(
      index: index,
      enabled: !locked,
      child: MouseRegion(
        cursor: locked ? SystemMouseCursors.basic : SystemMouseCursors.grab,
        child: Semantics(
          button: !locked,
          label: '拖拽调整顺序',
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Icon(
              Icons.drag_indicator_rounded,
              size: 20,
              color: locked ? mc.inkMuted.withValues(alpha: 0.4) : mc.inkMuted,
            ),
          ),
        ),
      ),
    );
  }

  String _dnsRuleSummary(DnsRule r) => formatDnsRuleSummary(r);

  // ---------------------------------------------------------------------------
  // Tab 2: 路由（路由策略 + 路由规则）
  // ---------------------------------------------------------------------------

  /// 最终出站的候选值：代理 / 直连两个逻辑出口、当前配置里的策略组（含
  /// 界面新增的自定义策略组），外加当前值本身。
  List<String> _routeFinalOptions(AppSettings s) {
    final base = <String>[
      s.effectiveRouteProxyOutboundTag,
      _directOutboundTag,
      ..._strategyGroupTags,
    ];
    final current = s.routeFinal;
    if (current.isEmpty || base.contains(current)) {
      return base.toSet().toList(growable: false);
    }
    return [current, ...base.toSet()];
  }

  String _routeFinalLabel(AppSettings s, String tag) {
    if (widget.controller.isCustomStrategyGroup(tag)) {
      return '自定义策略组 ($tag)';
    }
    if (_strategyGroupTags.contains(tag)) return '策略组 ($tag)';
    if (tag == s.effectiveRouteProxyOutboundTag) return '代理 ($tag)';
    if (tag == _directOutboundTag) return '直连 ($tag)';
    return tag;
  }

  /// 当前生效配置里的策略组 tag（displayGroups 已过滤 GLOBAL）。
  List<String> get _strategyGroupTags => [
    for (final group in widget.controller.displayGroups)
      if (group.name.trim().isNotEmpty) group.name.trim(),
  ];

  Widget _buildRouteTab() {
    final mc = context.mc;
    final rules = _settings.routeRules;
    final locked = _isRouteHybrid;
    return _buildRulesTabView(
      locked: locked,
      scope: _HybridScope.route,
      unsupportedCount: widget.controller.unsupportedRouteRules.length,
      settingsSection: RouteStrategyPanel(
        controller: widget.controller,
        routeFinalOptions: _routeFinalOptions,
        routeFinalLabel: _routeFinalLabel,
        embedded: true,
      ),
      rulesSectionTitle: '路由规则',
      toolbar: _RulesToolbar(
        count: rules.length,
        onAdd: _addRouteRule,
        onRestore: locked ? null : _restoreDefaultRouteRules,
        addLabel: '新增路由规则',
      ),
      emptyText: '尚无路由规则，可新增或恢复默认规则。',
      itemCount: rules.length,
      itemKey: (i) => ValueKey<String>('route-rule-${rules[i].id}'),
      itemBuilder: (i) {
        final ruleLocked = locked && !rules[i].id.startsWith('dyn-');
        return _RuleCard(
          index: i,
          summary: _routeRuleSummary(rules[i]),
          enabled: rules[i].enabled,
          locked: ruleLocked,
          dragHandle: _dragHandle(i, locked),
          onToggle: (v) => _toggleRouteRule(rules[i], v),
          onEdit: () => _editRouteRule(rules[i]),
          onDelete: () => _deleteRouteRule(rules[i]),
          onMoveUp: i == 0 ? null : () => _moveRouteRule(i, i - 1),
          onMoveDown: i == rules.length - 1
              ? null
              : () => _moveRouteRule(i, i + 1),
          accentColor: mc.signalUp,
        );
      },
      onReorder: (oldIndex, newIndex) {
        unawaited(widget.controller.reorderRouteRules(oldIndex, newIndex));
      },
    );
  }

  String _routeRuleSummary(RouteRule r) => formatRouteRuleSummary(r);

  // ---------------------------------------------------------------------------
  // 规则编辑对话框
  // ---------------------------------------------------------------------------

  /// DNS server 候选：三个角色真实生效的 tag + 自定义 DNS 服务器 + 当前最终出口。
  List<String> get _availableDnsServers {
    final tags = <String>{
      _settings.effectiveDnsRemoteServerTag,
      _settings.effectiveDnsDirectServerTag,
      _settings.effectiveDnsLocalServerTag,
      for (final server in _settings.customDnsServers)
        if (server.enabled && server.tag.trim().isNotEmpty) server.tag.trim(),
      _settings.dnsFinal,
    }..removeWhere((tag) => tag.trim().isEmpty);
    return tags.toList(growable: false);
  }

  /// 规则集候选：仅基于当前已有的规则集（启用的自定义规则集 + 生效配置自带）。
  List<String> get _availableRuleSets => widget.controller.availableRuleSetTags;

  /// 出站候选：逻辑出口 proxy / direct、当前配置里真实的出站 tag，以及
  /// displayGroups 暴露的策略组（含自定义策略组），让路由规则可以直接分流到组。
  List<String> get _availableOutbounds {
    final tags = <String>{
      'proxy',
      _directOutboundTag,
      _settings.effectiveRouteProxyOutboundTag,
      ..._strategyGroupTags,
    };
    for (final node in widget.controller.activeProfile?.nodes ?? const []) {
      if (node.tag.isNotEmpty) tags.add(node.tag);
    }
    tags.removeWhere((tag) => tag.trim().isEmpty);
    return tags.toList(growable: false);
  }

  Future<DnsRule?> _showDnsRuleDialog({
    required String title,
    required DnsRule initial,
  }) {
    final servers = <String>{
      ..._availableDnsServers,
      if (initial.server.trim().isNotEmpty) initial.server,
    }.toList(growable: false);
    return showDialog<DnsRule>(
      context: context,
      builder: (_) => DnsRuleEditorDialog(
        title: title,
        initial: initial,
        availableServers: servers,
        availableInbounds: const ['mixed-in', 'tun-in'],
        availableRuleSets: _availableRuleSets,
      ),
    );
  }

  Future<RouteRule?> _showRouteRuleDialog({
    required String title,
    required RouteRule initial,
  }) {
    final partitions = partitionOutboundsFromController(widget.controller);
    return showDialog<RouteRule>(
      context: context,
      builder: (_) => RouteRuleEditorDialog(
        title: title,
        initial: initial,
        availableOutbounds: _availableOutbounds,
        strategyGroupOutbounds: partitions.strategyGroups,
        nodeOutbounds: partitions.proxyNodes,
        availableDnsServers: _availableDnsServers,
        availableInbounds: const ['mixed-in', 'tun-in'],
        availableRuleSets: _availableRuleSets,
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 共用小组件
// -----------------------------------------------------------------------------

class _RulesToolbar extends StatelessWidget {
  const _RulesToolbar({
    required this.count,
    required this.onAdd,
    required this.onRestore,
    required this.addLabel,
  });

  final int count;

  /// 传 null 表示只读（混合模式）：按钮置灰且不响应点击。
  final VoidCallback? onAdd;
  final VoidCallback? onRestore;
  final String addLabel;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        MeridianPill(
          icon: Icons.format_list_bulleted_rounded,
          text: '共 $count 条规则',
          fg: mc.inkSecondary,
          mono: false,
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: onRestore,
              icon: const Icon(Icons.restore_rounded, size: 16),
              label: const Text('恢复默认', style: TextStyle(fontSize: 14)),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 32),
              ),
            ),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: Text(addLabel, style: const TextStyle(fontSize: 14)),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 32),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 原生直通配置只读提示的作用域。
enum _HybridScope {
  dns('当前为原生直通配置，DNS 规则完全按原文运行；如需在此编辑，请前往「内核配置」切换至托管配置'),
  route('当前为原生直通配置，原配置路由只读；可新增动态路由规则（将自动置顶生效），如需编辑完整路由请前往「内核配置」切换至托管配置');

  const _HybridScope(this.message);

  final String message;
}

class _HybridModeNotice extends StatelessWidget {
  const _HybridModeNotice({required this.scope});

  final _HybridScope scope;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.lock_outline_rounded, size: 16, color: mc.inkMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              scope.message,
              style: TextStyle(
                fontSize: 12,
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

/// 配置文件自带、但界面无法编辑的规则提示。
///
/// 这些规则运行时仍然按原配置生效（不会因为界面上看不到就消失），
/// 所以必须显式告诉用户，避免「界面上没有 = 不生效」的误解。
class _UnsupportedRulesNotice extends StatelessWidget {
  const _UnsupportedRulesNotice({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: mc.warningSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.warning.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 16, color: mc.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '有 $count 条配置文件自带的规则无法在界面中编辑，运行时仍按原配置生效',
              style: TextStyle(
                fontSize: 12,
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

class _CollapsibleReadOnlySection extends StatefulWidget {
  const _CollapsibleReadOnlySection({
    required this.title,
    required this.icon,
    required this.child,
  });

  final String title;
  final IconData icon;
  final Widget child;

  @override
  State<_CollapsibleReadOnlySection> createState() =>
      _CollapsibleReadOnlySectionState();
}

class _CollapsibleReadOnlySectionState
    extends State<_CollapsibleReadOnlySection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      radius: 12,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Icon(widget.icon, size: 16, color: mc.inkMuted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: mc.inkSecondary,
                      ),
                    ),
                  ),
                  Text(
                    _expanded ? '收起' : '展开查看',
                    style: TextStyle(fontSize: 12, color: mc.inkMuted),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: mc.inkMuted,
                  ),
                ],
              ),
            ),
          ),
          ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: _expanded ? 1.0 : 0.0,
              child: IgnorePointer(
                ignoring: !_expanded,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Divider(height: 1, color: mc.border),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: widget.child,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return MeridianCard(
      radius: 12,
      padding: const EdgeInsets.all(16),
      child: MeridianEmptyState(icon: Icons.alt_route_rounded, title: text),
    );
  }
}

class _RuleCard extends StatelessWidget {
  const _RuleCard({
    required this.index,
    required this.summary,
    required this.enabled,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.accentColor,
    this.dragHandle,
    this.locked = false,
  });

  final int index;
  final String summary;
  final bool enabled;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final Color accentColor;

  /// 拖拽手柄（由页面包一层 [ReorderableDragStartListener] 传入）。
  final Widget? dragHandle;

  /// 混合模式：规则仍然展示，但开关与行内操作全部置灰不可点。
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final sep = summary.lastIndexOf(' → ');
    final criteria = sep >= 0 ? summary.substring(0, sep) : summary;
    final target = sep >= 0 ? summary.substring(sep + 3) : null;

    // 只读态整卡压暗：规则内容照常可读，但一眼看出这里不能改。
    final active = enabled && !locked;
    final tint = active ? accentColor : mc.inkMuted;

    final badge = Container(
      width: 30,
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: active
            ? accentColor.withValues(alpha: 0.12)
            : mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: active ? accentColor.withValues(alpha: 0.26) : mc.borderSubtle,
        ),
      ),
      alignment: Alignment.center,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          '#${index + 1}',
          style: MeridianTheme.tabular(
            size: 12,
            weight: FontWeight.w600,
            color: tint,
          ),
        ),
      ),
    );

    final toggle = Switch(
      value: enabled,
      activeTrackColor: accentColor,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      onChanged: locked ? null : onToggle,
    );

    final criteriaText = Text(
      criteria,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: MeridianTheme.mono(
        size: 12,
        weight: FontWeight.w600,
        color: active ? mc.inkPrimary : mc.inkSecondary,
      ),
    );

    MeridianPill? targetPill() {
      if (target == null) return null;
      return MeridianPill(
        text: target,
        fg: tint,
        bg: active ? accentColor.withValues(alpha: 0.12) : mc.surfaceRecessed,
        borderColor: active
            ? accentColor.withValues(alpha: 0.3)
            : mc.borderSubtle,
      );
    }

    final actions = <Widget>[
      _RuleIconButton(
        tooltip: '上移',
        icon: Icons.keyboard_arrow_up_rounded,
        onPressed: locked ? null : onMoveUp,
      ),
      _RuleIconButton(
        tooltip: '下移',
        icon: Icons.keyboard_arrow_down_rounded,
        onPressed: locked ? null : onMoveDown,
      ),
      const SizedBox(width: 4),
      Container(width: 1, height: 15, color: mc.borderSubtle),
      const SizedBox(width: 4),
      _RuleIconButton(
        tooltip: '编辑',
        icon: Icons.edit_rounded,
        onPressed: locked ? null : onEdit,
      ),
      _RuleIconButton(
        tooltip: '删除',
        icon: Icons.delete_outline_rounded,
        onPressed: locked ? null : onDelete,
        tone: mc.danger,
      ),
    ];

    return MeridianCard(
      radius: 12,
      padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 360 宽的手机上单行放不下「手柄 + 序号 + 条件 + 开关 + 4 个按钮」，
          // 切成两行；>460 保持原有单行布局。
          final compact = constraints.maxWidth < 460;
          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (dragHandle != null) ...[
                      dragHandle!,
                      const SizedBox(width: 4),
                    ],
                    badge,
                    const SizedBox(width: 8),
                    Expanded(child: criteriaText),
                    const SizedBox(width: 4),
                    toggle,
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (targetPill() != null)
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: targetPill(),
                        ),
                      )
                    else
                      const Spacer(),
                    ...actions,
                  ],
                ),
              ],
            );
          }
          return Row(
            children: [
              if (dragHandle != null) ...[
                dragHandle!,
                const SizedBox(width: 4),
              ],
              badge,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    criteriaText,
                    if (targetPill() != null) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          // 窄屏（360 宽）里内容列只剩几十像素，胶囊必须能一起
                          // 省略，否则它按固有宽度撑破这一行。
                          Flexible(child: targetPill()!),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              toggle,
              const SizedBox(width: 4),
              ...actions,
            ],
          );
        },
      ),
    );
  }
}

/// 规则卡片行内操作按钮：统一尺寸、悬停底色与点击手势。
class _RuleIconButton extends StatefulWidget {
  const _RuleIconButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.tone,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final Color? tone;

  @override
  State<_RuleIconButton> createState() => _RuleIconButtonState();
}

class _RuleIconButtonState extends State<_RuleIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final enabled = widget.onPressed != null;
    final baseColor = widget.tone ?? mc.inkSecondary;
    final color = enabled
        ? (_hovered ? (widget.tone ?? mc.inkPrimary) : baseColor)
        : mc.inkMuted.withValues(alpha: 0.4);

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: enabled && _hovered
                  ? (widget.tone ?? mc.inkSecondary).withValues(alpha: 0.12)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: Icon(widget.icon, size: 20, color: color),
          ),
        ),
      ),
    );
  }
}
