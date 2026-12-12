import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/config/dns_route_builder.dart';
import '../../core/models/app_settings.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import '../widgets/dns_rule_editor_dialog.dart';
import '../widgets/dns_settings_panel.dart';
import '../widgets/dynamic_rule_dialog.dart';
import '../widgets/meridian_components.dart';
import '../widgets/route_rule_editor_dialog.dart';
import '../widgets/route_strategy_panel.dart';
import '../widgets/rule_set_panel.dart';

/// DNS 与路由的集中配置页。
///
/// 包含五个 tab：
///   1. DNS 设置   —— 总开关、最终 DNS、独立缓存、远程/直连 DNS
///   2. DNS 规则   —— 结构化规则卡片（启用 / 编辑 / 拖拽或按钮排序 / 恢复默认）
///   3. 路由策略   —— 最终出站、绕过大陆、自动探测出口网卡
///   4. 路由规则   —— 结构化规则卡片（启用 / 编辑 / 拖拽或按钮排序 / 恢复默认）
///   5. 规则集     —— `.srs` / `.json` 定义、缓存状态、下载源与模板
///
/// 这里是 DNS / 绕过大陆唯一的设置入口，全部持久化都通过
/// [AppController.updateSettings] 完成；「路由编辑」草稿已迁到「模板与部署」。
/// 本页设置作为客户端全局覆写（Override）作用于当前激活配置。
///
/// DNS 与路由的覆盖开关互相独立：DNS 规则页签只受「覆盖原配置的 DNS」
/// 控制，路由策略 / 路由规则页签只受「覆盖原配置的路由」控制。
class RoutingScreen extends StatefulWidget {
  const RoutingScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<RoutingScreen> createState() => _RoutingScreenState();
}

class _RoutingScreenState extends State<RoutingScreen>
    with SingleTickerProviderStateMixin {
  static const List<String> _tabLabels = [
    'DNS 设置',
    'DNS 规则',
    '路由策略',
    '路由规则',
    '规则集',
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

  bool get _hasRawProfile => widget.controller.activeProfile?.hasRawJson ?? false;

  /// DNS 混合模式：未打开「覆盖原配置的 DNS」，且当前配置是导入的原生 JSON。
  ///
  /// 此时运行时 DNS 完全来自配置文件，DNS 规则页签只读。
  bool get _isDnsHybrid => !_settings.overrideProfileDns && _hasRawProfile;

  /// 路由混合模式：未打开「覆盖原配置的路由」，且当前配置是导入的原生 JSON。
  bool get _isRouteHybrid => !_settings.overrideProfileRoute && _hasRawProfile;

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
    final updated = await _showDnsRuleDialog(
      title: '编辑 DNS 规则',
      initial: rule,
    );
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
    final rules =
        _settings.dnsRules.where((r) => r.id != rule.id).toList(growable: false);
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已恢复默认 DNS 规则')),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // 路由规则操作
  // ---------------------------------------------------------------------------

  Future<void> _addRouteRule() async {
    final rule = await _showRouteRuleDialog(
      title: '新增路由规则',
      initial: RouteRule(
        id: 'route-${DateTime.now().millisecondsSinceEpoch}',
        action: RouteRuleAction.route,
        outbound: 'proxy',
        enabled: true,
      ),
    );
    if (rule == null) return;
    final rules = List<RouteRule>.from(_settings.routeRules)..add(rule);
    await _saveRule(_settings.copyWith(routeRules: rules), rule.ruleSets);
  }

  Future<void> _editRouteRule(RouteRule rule) async {
    final updated = await _showRouteRuleDialog(
      title: '编辑路由规则',
      initial: rule,
    );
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已恢复默认路由规则')),
      );
    }
  }

  /// 动态规则入口：混合模式下也允许使用。
  ///
  /// 动态规则由 [AppController.addDynamicRouteRules] 直接写进设置并热重载，
  /// 混合模式下 `_overlayRoute` 会把它排在配置文件规则之前，因此不需要
  /// 打开「覆盖原配置」。
  Future<void> _openDynamicRuleDialog() async {
    final result = await showDynamicRuleDialog(
      context,
      controller: widget.controller,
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

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(22, 22, 22, 0),
          child: MeridianPageHeader(
            title: 'DNS 与路由',
            subtitle: '分别配置域名解析策略与出站路由规则，未命中的流量由各自的最终出口承接',
          ),
        ),
        const SizedBox(height: 12),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 22),
          child: _GlobalOverrideBanner(),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: _SegmentedTabBar(
              controller: _tabController,
              labels: _tabLabels,
            ),
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _buildDnsSettingsTab(),
              _buildDnsRulesTab(),
              _buildRouteStrategyTab(),
              _buildRouteRulesTab(),
              _buildRuleSetTab(),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 1: DNS 设置
  // ---------------------------------------------------------------------------

  Widget _buildDnsSettingsTab() {
    return DnsSettingsPanel(
      controller: widget.controller,
      dnsFinalOptions: _dnsFinalOptions,
      dnsFinalLabel: _dnsFinalLabel,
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

  // ---------------------------------------------------------------------------
  // Tab 2: DNS 规则
  // ---------------------------------------------------------------------------

  Widget _buildDnsRulesTab() {
    final mc = context.mc;
    final rules = _settings.dnsRules;
    final locked = _isDnsHybrid;
    return _buildRulesTabView(
      locked: locked,
      scope: _HybridScope.dns,
      unsupportedCount: widget.controller.unsupportedDnsRules.length,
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
        onMoveDown:
            i == rules.length - 1 ? null : () => _moveDnsRule(i, i + 1),
        accentColor: mc.accent,
      ),
      onReorder: (oldIndex, newIndex) {
        unawaited(widget.controller.reorderDnsRules(oldIndex, newIndex));
      },
    );
  }

  /// DNS / 路由规则页共用的滚动与拖拽布局。
  ///
  /// 用 `SliverReorderableList` 而不是 `ReorderableListView`：页签外层已经有
  /// `TabBarView` 的滚动语义，用 sliver 可以把提示条、工具栏与可拖拽卡片
  /// 放进同一个滚动视图，窄屏下不会出现嵌套滚动导致的溢出或手势冲突。
  Widget _buildRulesTabView({
    required bool locked,
    required _HybridScope scope,
    required int unsupportedCount,
    required Widget toolbar,
    required String emptyText,
    required int itemCount,
    required Key Function(int index) itemKey,
    required Widget Function(int index) itemBuilder,
    required void Function(int oldIndex, int newIndex) onReorder,
  }) {
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 14),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (locked) ...[
                  _HybridModeNotice(scope: scope),
                  const SizedBox(height: 12),
                ],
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
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
            sliver: SliverToBoxAdapter(child: _EmptyHint(text: emptyText)),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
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
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
            child: Icon(
              Icons.drag_indicator_rounded,
              size: 18,
              color: locked
                  ? mc.inkMuted.withValues(alpha: 0.4)
                  : mc.inkMuted,
            ),
          ),
        ),
      ),
    );
  }

  String _dnsRuleSummary(DnsRule r) => formatDnsRuleSummary(r);

  // ---------------------------------------------------------------------------
  // Tab 3: 路由策略
  // ---------------------------------------------------------------------------

  Widget _buildRouteStrategyTab() {
    // 绕过大陆从「核心设置」归口到这里，与 DNS 设置一起构成唯一真源。
    // 放在面板上方而不是塞进面板内部，面板本身是 ListView，不能嵌套滚动。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 0),
          child: _BypassChinaCard(
            value: _settings.bypassLanAndChina,
            locked: _isRouteHybrid,
            onChanged: (v) async {
              await _persist(_settings.copyWith(bypassLanAndChina: v));
            },
          ),
        ),
        Expanded(
          child: RouteStrategyPanel(
            controller: widget.controller,
            routeFinalOptions: _routeFinalOptions,
            routeFinalLabel: _routeFinalLabel,
          ),
        ),
      ],
    );
  }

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

  // ---------------------------------------------------------------------------
  // Tab 4: 路由规则
  // ---------------------------------------------------------------------------

  Widget _buildRouteRulesTab() {
    final mc = context.mc;
    final rules = _settings.routeRules;
    final locked = _isRouteHybrid;
    return _buildRulesTabView(
      locked: locked,
      scope: _HybridScope.route,
      unsupportedCount: widget.controller.unsupportedRouteRules.length,
      toolbar: _RulesToolbar(
        count: rules.length,
        onAdd: locked ? null : _addRouteRule,
        onRestore: locked ? null : _restoreDefaultRouteRules,
        addLabel: '新增路由规则',
        onDynamic: _openDynamicRuleDialog,
      ),
      emptyText: '尚无路由规则，可新增或恢复默认规则。',
      itemCount: rules.length,
      itemKey: (i) => ValueKey<String>('route-rule-${rules[i].id}'),
      itemBuilder: (i) => _RuleCard(
        index: i,
        summary: _routeRuleSummary(rules[i]),
        enabled: rules[i].enabled,
        locked: locked,
        dragHandle: _dragHandle(i, locked),
        onToggle: (v) => _toggleRouteRule(rules[i], v),
        onEdit: () => _editRouteRule(rules[i]),
        onDelete: () => _deleteRouteRule(rules[i]),
        onMoveUp: i == 0 ? null : () => _moveRouteRule(i, i - 1),
        onMoveDown: i == rules.length - 1
            ? null
            : () => _moveRouteRule(i, i + 1),
        accentColor: mc.signalUp,
      ),
      onReorder: (oldIndex, newIndex) {
        unawaited(widget.controller.reorderRouteRules(oldIndex, newIndex));
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 5: 规则集
  // ---------------------------------------------------------------------------

  Widget _buildRuleSetTab() => RuleSetPanel(controller: widget.controller);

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

  /// 规则集候选：已配置且启用的 tag + 官方 `.srs` 预设。
  ///
  /// 预设即使尚未添加到 `settings.routeRuleSets` 也展示出来；保存规则时由
  /// [AppController.saveRuleWithRuleSets] 自动补上定义并预下载，避免写出
  /// 悬空的 rule_set 引用。
  List<String> get _availableRuleSets {
    final tags = <String>{
      for (final entry in _settings.routeRuleSets)
        if (entry.enabled && entry.tag.trim().isNotEmpty) entry.tag.trim(),
      for (final preset in kSingBoxRuleSetPresets) preset.tag,
    };
    return tags.toList(growable: false);
  }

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
    return showDialog<RouteRule>(
      context: context,
      builder: (_) => RouteRuleEditorDialog(
        title: title,
        initial: initial,
        availableOutbounds: _availableOutbounds,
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

/// 紧凑分段控件：与首页工具栏保持一致的圆角与密度，仅做视觉分页。
class _SegmentedTabBar extends StatefulWidget {
  const _SegmentedTabBar({required this.controller, required this.labels});

  final TabController controller;
  final List<String> labels;

  @override
  State<_SegmentedTabBar> createState() => _SegmentedTabBarState();
}

class _SegmentedTabBarState extends State<_SegmentedTabBar> {
  int? _hovered;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: mc.border),
      ),
      child: AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) {
          final active = widget.controller.index;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < widget.labels.length; i++) ...[
                if (i > 0) const SizedBox(width: 3),
                _tab(mc, i, i == active),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _tab(MeridianColors mc, int index, bool selected) {
    final hovered = _hovered == index;
    return Semantics(
      button: true,
      selected: selected,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = index),
        onExit: (_) {
          if (_hovered == index) setState(() => _hovered = null);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.controller.animateTo(index),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            height: 26,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected
                  ? mc.surface
                  : hovered
                      ? mc.surfaceHover
                      : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: selected ? mc.border : Colors.transparent,
              ),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: mc.cardShadow,
                        blurRadius: 5,
                        offset: const Offset(0, 1),
                      ),
                    ]
                  : null,
            ),
            child: Text(
              widget.labels[index],
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected || hovered ? mc.inkPrimary : mc.inkSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RulesToolbar extends StatelessWidget {
  const _RulesToolbar({
    required this.count,
    required this.onAdd,
    required this.onRestore,
    required this.addLabel,
    this.onDynamic,
  });

  final int count;

  /// 传 null 表示只读（混合模式）：按钮置灰且不响应点击。
  final VoidCallback? onAdd;
  final VoidCallback? onRestore;
  final String addLabel;

  /// 动态规则入口。混合模式下仍可点击（规则会置顶生效）。
  final VoidCallback? onDynamic;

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
            if (onDynamic != null)
              OutlinedButton.icon(
                onPressed: onDynamic,
                icon: const Icon(Icons.rule_folder_outlined, size: 15),
                label: const Text(
                  '动态规则 (Loon/Surge)',
                  style: TextStyle(fontSize: 13),
                ),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 32),
                ),
              ),
            OutlinedButton.icon(
              onPressed: onRestore,
              icon: const Icon(Icons.restore_rounded, size: 15),
              label: const Text('恢复默认', style: TextStyle(fontSize: 13)),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 32),
              ),
            ),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: Text(addLabel, style: const TextStyle(fontSize: 13)),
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

/// 混合模式提示：当前以配置文件为准，本页只读。
///
/// 淡色（非警告色）——这不是错误，只是说明编辑入口为什么被锁住。
/// 页面级说明：这里的 DNS / 路由设置是客户端覆写，不是配置文件本体。
class _GlobalOverrideBanner extends StatelessWidget {
  const _GlobalOverrideBanner();

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: mc.accentSoft,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: mc.accent.withValues(alpha: 0.22)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.layers_outlined, size: 15, color: mc.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '以下设置作为客户端全局覆写（Override）作用于当前激活配置；'
              'DNS 与路由可分别打开「覆盖原配置的 DNS」「覆盖原配置的路由」。'
              '两个开关都关闭时，原生配置仍以文件为准。',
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

/// 绕过局域网与中国大陆：唯一的编辑入口（核心设置里已改为跳转说明）。
class _BypassChinaCard extends StatelessWidget {
  const _BypassChinaCard({
    required this.value,
    required this.locked,
    required this.onChanged,
  });

  final bool value;
  final bool locked;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(
        color: mc.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: mc.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '绕过局域网与中国大陆地址 (CN Direct)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: mc.inkPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '自动对私有网段、.cn 域名与常用国内服务启用本地直连与国内 DNS 解析',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.5,
                    color: mc.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Switch.adaptive(
            value: value,
            mouseCursor: locked
                ? SystemMouseCursors.basic
                : SystemMouseCursors.click,
            onChanged: locked ? null : onChanged,
          ),
        ],
      ),
    );
  }
}

/// 混合只读提示的作用域：DNS 与路由分别指向各自的覆盖开关。
enum _HybridScope {
  dns(
    '当前以配置文件为准，打开「覆盖原配置的 DNS」后才能编辑；'
    '动态规则仍可添加，并会优先于配置文件里已有的规则',
  ),
  route(
    '当前以配置文件为准，打开「覆盖原配置的路由」后才能编辑；'
    '动态规则仍可添加，并会优先于配置文件里已有的规则',
  );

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
              scope.message,
              style: TextStyle(fontSize: 11.5, height: 1.5, color: mc.inkSecondary),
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: mc.warningSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.warning.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 15, color: mc.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '有 $count 条配置文件自带的规则无法在界面中编辑，运行时仍按原配置生效',
              style: TextStyle(fontSize: 11.5, height: 1.5, color: mc.inkSecondary),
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
      child: MeridianEmptyState(
        icon: Icons.alt_route_rounded,
        title: text,
      ),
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
      padding: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(
        color: active
            ? accentColor.withValues(alpha: 0.12)
            : mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: active
              ? accentColor.withValues(alpha: 0.26)
              : mc.borderSubtle,
        ),
      ),
      alignment: Alignment.center,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          '#${index + 1}',
          style: MeridianTheme.tabular(
            size: 11.5,
            weight: FontWeight.w600,
            color: tint,
          ),
        ),
      ),
    );

    final toggle = Switch.adaptive(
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
        size: 12.5,
        weight: FontWeight.w600,
        color: active ? mc.inkPrimary : mc.inkSecondary,
      ),
    );

    MeridianPill? targetPill() {
      if (target == null) return null;
      return MeridianPill(
        text: target,
        fg: tint,
        bg: active
            ? accentColor.withValues(alpha: 0.12)
            : mc.surfaceRecessed,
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
      const SizedBox(width: 2),
      Container(width: 1, height: 15, color: mc.borderSubtle),
      const SizedBox(width: 2),
      _RuleIconButton(
        tooltip: '编辑',
        icon: Icons.edit_outlined,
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
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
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
                      const SizedBox(width: 2),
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
                const SizedBox(width: 2),
              ],
              badge,
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    criteriaText,
                    if (targetPill() != null) ...[
                      const SizedBox(height: 5),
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
              borderRadius: BorderRadius.circular(7),
            ),
            alignment: Alignment.center,
            child: Icon(widget.icon, size: 18, color: color),
          ),
        ),
      ),
    );
  }
}
