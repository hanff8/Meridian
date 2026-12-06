import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/models/telemetry_snapshot.dart';
import '../../state/app_controller.dart';
import '../screens/connections_screen.dart';
import '../screens/dashboard_screen.dart';
import '../screens/dns_query_screen.dart';
import '../screens/logs_screen.dart';
import '../screens/nodes_screen.dart';
import '../screens/profiles_screen.dart';
import '../screens/routing_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/substore_screen.dart';
import '../screens/template_deploy_screen.dart';
import '../screens/tools_screen.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';
import 'app_title_bar.dart';

/// 全应用唯一的页面枚举。
///
/// 取代旧版的魔法数字：核心管理已并入 [settings]，仅保留 [tools] 作为
/// 移动端的二级功能聚合页。桌面侧边栏与移动底部栏都从这里取值。
enum MeridianTab {
  dashboard('控制台'),
  nodes('策略组'),
  profiles('订阅与配置'),
  connections('实时连接'),
  logs('内核日志'),
  dnsQuery('DNS 查询'),
  routing('路由与 DNS'),
  templateDeploy('模板与部署'),
  substore('Sub-Store'),
  settings('核心设置'),
  tools('工具');

  const MeridianTab(this.label);
  final String label;
}

/// 移动端底部导航的 5 个高频页签，其余页面经「工具」进入。
const List<MeridianTab> _mobilePrimaryTabs = <MeridianTab>[
  MeridianTab.dashboard,
  MeridianTab.nodes,
  MeridianTab.profiles,
  MeridianTab.connections,
  MeridianTab.tools,
];

class MeridianShell extends StatefulWidget {
  const MeridianShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<MeridianShell> createState() => _MeridianShellState();
}

class _MeridianShellState extends State<MeridianShell> {
  MeridianTab _selectedTab = MeridianTab.dashboard;

  bool get _isDesktop => MediaQuery.sizeOf(context).width >= 820;

  /// 统一入口：桌面切侧边栏，移动端主 Tab 直接切换，二级页面压栈。
  ///
  /// 移动端没有侧边栏，把日志 / DNS / 路由 / 设置压成带返回键的普通路由，
  /// 避免出现旧版「越界索引回退到控制台」的问题。
  void _openTab(MeridianTab tab) {
    if (_isDesktop || _mobilePrimaryTabs.contains(tab)) {
      if (_selectedTab != tab) setState(() => _selectedTab = tab);
      return;
    }
    _pushTabPage(tab);
  }

  void _pushTabPage(MeridianTab tab) {
    final mc = context.mc;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeContext) => Scaffold(
          backgroundColor: mc.canvas,
          appBar: AppBar(
            backgroundColor: mc.surface,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            title: Text(
              tab.label,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: mc.inkPrimary,
              ),
            ),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Divider(height: 1, color: mc.border),
            ),
          ),
          body: SafeArea(child: _pageFor(tab, pushed: true)),
        ),
      ),
    );
  }

  Widget _pageFor(MeridianTab tab, {bool pushed = false}) {
    final ctrl = widget.controller;
    return switch (tab) {
      MeridianTab.dashboard => DashboardScreen(
        controller: ctrl,
        onOpenNodes: () => _openTab(MeridianTab.nodes),
        onOpenProfiles: () => _openTab(MeridianTab.profiles),
        onOpenConnections: () => _openTab(MeridianTab.connections),
        onOpenDns: () => _openTab(MeridianTab.dnsQuery),
        onOpenRouting: () => _openTab(MeridianTab.routing),
      ),
      MeridianTab.nodes => NodesScreen(controller: ctrl),
      MeridianTab.profiles => ProfilesScreen(controller: ctrl),
      MeridianTab.connections => ConnectionsScreen(controller: ctrl),
      MeridianTab.logs => LogsScreen(controller: ctrl),
      MeridianTab.dnsQuery => DnsQueryScreen(controller: ctrl),
      MeridianTab.routing => RoutingScreen(controller: ctrl),
      MeridianTab.templateDeploy => TemplateDeployScreen(controller: ctrl),
      MeridianTab.substore => SubStoreScreen(controller: ctrl),
      MeridianTab.settings => SettingsScreen(
        controller: ctrl,
        // 桌面在壳内切页签；移动端设置页自身负责压栈，传 null 即可。
        onOpenRouting: _isDesktop && !pushed
            ? () => _openTab(MeridianTab.routing)
            : null,
      ),
      MeridianTab.tools => ToolsScreen(
        controller: ctrl,
        onOpenTab: _openTab,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final ctrl = widget.controller;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 820;

        if (isDesktop) {
          return DragToResizeArea(
            child: Column(
              children: [
                AppTitleBar(title: 'Meridian', controller: ctrl),
                Expanded(
                  child: Scaffold(
                    backgroundColor: mc.canvas,
                    body: Row(
                      children: [
                        _DesktopSidebar(
                          controller: ctrl,
                          selectedTab: _selectedTab,
                          onSelect: _openTab,
                        ),
                        VerticalDivider(
                          width: 1,
                          thickness: 1,
                          color: mc.border,
                        ),
                        Expanded(
                          child: Column(
                            children: [
                              if (!kIsWeb && Platform.isMacOS)
                                const SizedBox(height: 10),
                              Expanded(
                                // 根节点已不再监听 AppController；当前页面
                                // 仍需要跟随设置 / 配置文件 / 生命周期变化，
                                // 因此把监听收窄到页面这一层。
                                child: ListenableBuilder(
                                  listenable: ctrl,
                                  builder: (context, _) => AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 140),
                                    switchInCurve: Curves.easeOutCubic,
                                    switchOutCurve: Curves.easeInCubic,
                                    child: KeyedSubtree(
                                      key: ValueKey<MeridianTab>(_selectedTab),
                                      child: _pageFor(_selectedTab),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        final selectedIndex = _mobilePrimaryTabs.contains(_selectedTab)
            ? _mobilePrimaryTabs.indexOf(_selectedTab)
            : 0;

        return Scaffold(
          backgroundColor: mc.canvas,
          appBar: AppBar(
            backgroundColor: mc.surface,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            titleSpacing: 16,
            // 360dp 窄屏下「品牌名 + 状态胶囊」会撑破 AppBar title，
            // 因此两者都可收缩，状态胶囊在极窄时省略文字。
            title: Row(
              children: [
                const MeridianBrandMark(size: 26),
                const SizedBox(width: 9),
                Flexible(
                  child: Text(
                    'Meridian',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                      color: mc.inkPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  flex: 0,
                  child: ListenableBuilder(
                    listenable: ctrl,
                    builder: (context, _) => MeridianPill(
                      text: ctrl.lifecycleState.label,
                      dotColor: ctrl.isConnected ? mc.signalUp : mc.inkMuted,
                      fg: ctrl.isConnected ? mc.signalUp : mc.inkMuted,
                      bg: ctrl.isConnected
                          ? mc.signalUpSoft
                          : mc.surfaceRecessed,
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: '切换亮暗主题',
                onPressed: ctrl.toggleDarkMode,
                icon: Icon(
                  ctrl.settings.darkMode
                      ? Icons.light_mode_outlined
                      : Icons.dark_mode_outlined,
                  size: 19,
                ),
              ),
              const SizedBox(width: 6),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Divider(height: 1, color: mc.border),
            ),
          ),
          body: ListenableBuilder(
            listenable: ctrl,
            builder: (context, _) => KeyedSubtree(
              key: ValueKey<MeridianTab>(_selectedTab),
              child: _pageFor(_selectedTab),
            ),
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: selectedIndex,
            backgroundColor: mc.surface,
            indicatorColor: mc.accentSoft,
            height: 64,
            onDestinationSelected: (idx) =>
                _openTab(_mobilePrimaryTabs[idx]),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.tune_rounded),
                label: '控制台',
              ),
              NavigationDestination(
                icon: Icon(Icons.hub_outlined),
                label: '节点',
              ),
              NavigationDestination(
                icon: Icon(Icons.layers_outlined),
                label: '订阅',
              ),
              NavigationDestination(
                icon: Icon(Icons.swap_horiz_rounded),
                label: '连接',
              ),
              NavigationDestination(
                icon: Icon(Icons.widgets_outlined),
                label: '工具',
              ),
            ],
          ),
        );
      },
    );
  }
}

class _NavItemSpec {
  const _NavItemSpec({
    required this.tab,
    required this.icon,
    required this.label,
    this.badge,
  });

  final MeridianTab tab;
  final IconData icon;
  final String label;
  final String? badge;
}

class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.controller,
    required this.selectedTab,
    required this.onSelect,
  });

  final AppController controller;
  final MeridianTab selectedTab;
  final ValueChanged<MeridianTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final topInset = (!kIsWeb && Platform.isMacOS) ? 28.0 : 18.0;

    return Container(
      width: 232,
      color: mc.sidebarBg,
      padding: EdgeInsets.fromLTRB(12, topInset, 12, 14),
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final connected = controller.isConnected;

          final configItems = <_NavItemSpec>[
            _NavItemSpec(
              tab: MeridianTab.profiles,
              icon: Icons.layers_outlined,
              label: '订阅与配置',
              badge: '${controller.profiles.length}',
            ),
            const _NavItemSpec(
              tab: MeridianTab.routing,
              icon: Icons.alt_route_rounded,
              label: '路由与 DNS',
            ),
            const _NavItemSpec(
              tab: MeridianTab.templateDeploy,
              icon: Icons.cloud_upload_outlined,
              label: '模板与部署',
            ),
            const _NavItemSpec(
              tab: MeridianTab.substore,
              icon: Icons.dns_outlined,
              label: 'Sub-Store',
            ),
          ];

          const systemItems = <_NavItemSpec>[
            _NavItemSpec(
              tab: MeridianTab.settings,
              icon: Icons.settings_outlined,
              label: '核心设置',
            ),
          ];

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const _SidebarSectionLabel(label: '运行监控'),
                      const SizedBox(height: 6),
                      // 连接数徽章来自高频遥测，单独收窄通知范围。
                      ListenableBuilder(
                        listenable: controller.telemetry,
                        builder: (context, _) {
                          final monitorItems = <_NavItemSpec>[
                            const _NavItemSpec(
                              tab: MeridianTab.dashboard,
                              icon: Icons.tune_rounded,
                              label: '控制台',
                            ),
                            _NavItemSpec(
                              tab: MeridianTab.nodes,
                              icon: Icons.hub_outlined,
                              label: '策略组',
                              badge: '${controller.activeNodes.length}',
                            ),
                            _NavItemSpec(
                              tab: MeridianTab.connections,
                              icon: Icons.swap_horiz_rounded,
                              label: '实时连接',
                              badge: controller.connections.isNotEmpty
                                  ? '${controller.connections.length}'
                                  : null,
                            ),
                            const _NavItemSpec(
                              tab: MeridianTab.logs,
                              icon: Icons.terminal_rounded,
                              label: '内核日志',
                            ),
                            const _NavItemSpec(
                              tab: MeridianTab.dnsQuery,
                              icon: Icons.travel_explore_rounded,
                              label: 'DNS 查询',
                            ),
                          ];
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final item in monitorItems) ...[
                                _SidebarNavButton(
                                  icon: item.icon,
                                  label: item.label,
                                  badge: item.badge,
                                  selected: selectedTab == item.tab,
                                  onTap: () => onSelect(item.tab),
                                ),
                                const SizedBox(height: 3),
                              ],
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 14),
                      const _SidebarSectionLabel(label: '配置与工具'),
                      const SizedBox(height: 6),
                      for (final item in configItems) ...[
                        _SidebarNavButton(
                          icon: item.icon,
                          label: item.label,
                          badge: item.badge,
                          selected: selectedTab == item.tab,
                          onTap: () => onSelect(item.tab),
                        ),
                        const SizedBox(height: 3),
                      ],
                      const SizedBox(height: 14),
                      const _SidebarSectionLabel(label: '系统'),
                      const SizedBox(height: 6),
                      for (final item in systemItems) ...[
                        _SidebarNavButton(
                          icon: item.icon,
                          label: item.label,
                          badge: item.badge,
                          selected: selectedTab == item.tab,
                          onTap: () => onSelect(item.tab),
                        ),
                        const SizedBox(height: 3),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // Bottom Live Telemetry Status Dock
              _SidebarStatusDock(controller: controller, connected: connected),
            ],
          );
        },
      ),
    );
  }
}

/// 侧边栏底部的运行状态坞：状态与端口跟随 AppController，速率读数单独监听
/// 遥测 Notifier，避免每秒重绘整个导航栏。
class _SidebarStatusDock extends StatelessWidget {
  const _SidebarStatusDock({required this.controller, required this.connected});

  final AppController controller;
  final bool connected;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: mc.surface,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: connected ? mc.signalUp.withValues(alpha: 0.35) : mc.border,
        ),
        boxShadow: MeridianTheme.cardShadowFor(mc),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: connected ? mc.signalUp : mc.inkMuted,
                  shape: BoxShape.circle,
                  boxShadow: connected
                      ? [
                          BoxShadow(
                            color: mc.signalUp.withValues(alpha: 0.55),
                            blurRadius: 6,
                          ),
                        ]
                      : null,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  controller.lifecycleState.label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: mc.inkPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: mc.surfaceRecessed,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: mc.borderSubtle),
                ),
                child: Text(
                  ':${controller.effectiveMixedPort}',
                  style: MeridianTheme.mono(size: 10.5, color: mc.inkMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Divider(height: 1, color: mc.borderSubtle),
          const SizedBox(height: 9),
          ListenableBuilder(
            listenable: controller.telemetry,
            builder: (context, _) => Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.south_rounded, size: 12, color: mc.accent),
                    const SizedBox(width: 4),
                    Text(
                      formatBytes(controller.currentDownBps, perSecond: true),
                      style: MeridianTheme.mono(
                        size: 11,
                        weight: FontWeight.w600,
                        color: mc.accent,
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.north_rounded, size: 12, color: mc.signalUp),
                    const SizedBox(width: 4),
                    Text(
                      formatBytes(controller.currentUpBps, perSecond: true),
                      style: MeridianTheme.mono(
                        size: 11,
                        weight: FontWeight.w600,
                        color: mc.signalUp,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarSectionLabel extends StatelessWidget {
  const _SidebarSectionLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: mc.inkMuted,
        ),
      ),
    );
  }
}

class _SidebarNavButton extends StatefulWidget {
  const _SidebarNavButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  final IconData icon;
  final String label;
  final String? badge;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SidebarNavButton> createState() => _SidebarNavButtonState();
}

class _SidebarNavButtonState extends State<_SidebarNavButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final selected = widget.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          padding: const EdgeInsets.fromLTRB(4, 8, 10, 8),
          decoration: BoxDecoration(
            color: selected
                ? mc.surface
                : (_hovered ? mc.surfaceHover : Colors.transparent),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: selected ? mc.border : Colors.transparent,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: mc.cardShadow,
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                width: 3,
                height: 16,
                decoration: BoxDecoration(
                  color: selected ? mc.accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                widget.icon,
                size: 17,
                color: selected
                    ? mc.accent
                    : (_hovered ? mc.inkPrimary : mc.inkSecondary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected
                        ? mc.inkPrimary
                        : (_hovered ? mc.inkPrimary : mc.inkSecondary),
                  ),
                ),
              ),
              if (widget.badge != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: selected ? mc.accentSoft : mc.surfaceRecessed,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                      color: selected
                          ? mc.accent.withValues(alpha: 0.25)
                          : mc.borderSubtle,
                    ),
                  ),
                  child: Text(
                    widget.badge!,
                    style: MeridianTheme.mono(
                      size: 10.5,
                      weight: FontWeight.w600,
                      color: selected ? mc.accent : mc.inkMuted,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
