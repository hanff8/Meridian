import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/models/telemetry_snapshot.dart';
import '../../state/app_controller.dart';
import '../screens/connections_screen.dart';
import '../screens/core_download_screen.dart';
import '../screens/dashboard_screen.dart';
import '../screens/dns_query_screen.dart';
import '../screens/logs_screen.dart';
import '../screens/nodes_screen.dart';
import '../screens/profiles_screen.dart';
import '../screens/routing_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/substore_screen.dart';
import '../screens/template_deploy_screen.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';
import 'app_title_bar.dart';

class MeridianShell extends StatefulWidget {
  const MeridianShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<MeridianShell> createState() => _MeridianShellState();
}

class _MeridianShellState extends State<MeridianShell> {
  int _selectedIndex = 0;

  Widget _buildActivePage() {
    final ctrl = widget.controller;
    return switch (_selectedIndex) {
      0 => DashboardScreen(
        controller: ctrl,
        onOpenNodes: () => setState(() => _selectedIndex = 1),
        onOpenProfiles: () => setState(() => _selectedIndex = 2),
        onOpenConnections: () => setState(() => _selectedIndex = 3),
        onOpenDns: () => setState(() => _selectedIndex = 10),
      ),
      1 => NodesScreen(controller: ctrl),
      2 => ProfilesScreen(controller: ctrl),
      3 => ConnectionsScreen(controller: ctrl),
      4 => LogsScreen(controller: ctrl),
      5 => RoutingScreen(controller: ctrl),
      6 => SettingsScreen(controller: ctrl),
      7 => TemplateDeployScreen(controller: ctrl),
      8 => SubStoreScreen(controller: ctrl),
      9 => CoreDownloadScreen(controller: ctrl),
      10 => DnsQueryScreen(controller: ctrl),
      _ => DashboardScreen(
        controller: ctrl,
        onOpenNodes: () => setState(() => _selectedIndex = 1),
        onOpenProfiles: () => setState(() => _selectedIndex = 2),
        onOpenConnections: () => setState(() => _selectedIndex = 3),
        onOpenDns: () => setState(() => _selectedIndex = 10),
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
                          selectedIndex: _selectedIndex,
                          onSelect: (idx) =>
                              setState(() => _selectedIndex = idx),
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
                                      key: ValueKey<int>(_selectedIndex),
                                      child: _buildActivePage(),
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

        // Mobile / Compact Adaptive Layout
        final navIndex = _selectedIndex == 7
            ? 6
            : (_selectedIndex > 5 ? 0 : _selectedIndex);
        // 移动端无 Sub-Store destination（index 8），归 0 避免越界。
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
              // 移动端没有侧边栏，核心管理从这里进入（index 9）。
              IconButton(
                tooltip: '核心管理',
                onPressed: () => setState(() => _selectedIndex = 9),
                icon: Icon(
                  Icons.memory_rounded,
                  size: 19,
                  color: _selectedIndex == 9 ? mc.accent : mc.inkSecondary,
                ),
              ),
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
              IconButton(
                tooltip: '核心设置',
                onPressed: () => setState(() => _selectedIndex = 6),
                icon: Icon(
                  Icons.settings_outlined,
                  size: 19,
                  color: _selectedIndex == 6 ? mc.accent : mc.inkSecondary,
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
            builder: (context, _) => _buildActivePage(),
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: navIndex,
            backgroundColor: mc.surface,
            indicatorColor: mc.accentSoft,
            height: 64,
            onDestinationSelected: (idx) =>
                setState(() => _selectedIndex = idx == 6 ? 7 : idx),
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
                icon: Icon(Icons.terminal_rounded),
                label: '日志',
              ),
              NavigationDestination(
                icon: Icon(Icons.alt_route_rounded),
                label: '路由',
              ),
              NavigationDestination(
                icon: Icon(Icons.cloud_upload_outlined),
                label: '模板与部署',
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
    required this.index,
    required this.icon,
    required this.label,
    this.badge,
  });

  final int index;
  final IconData icon;
  final String label;
  final String? badge;
}

class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.controller,
    required this.selectedIndex,
    required this.onSelect,
  });

  final AppController controller;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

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
              index: 2,
              icon: Icons.layers_outlined,
              label: '订阅与配置',
              badge: '${controller.profiles.length}',
            ),
            const _NavItemSpec(
              index: 5,
              icon: Icons.alt_route_rounded,
              label: '路由与 DNS',
            ),
            const _NavItemSpec(
              index: 7,
              icon: Icons.cloud_upload_outlined,
              label: '模板与部署',
            ),
            const _NavItemSpec(
              index: 8,
              icon: Icons.dns_outlined,
              label: 'Sub-Store',
            ),
          ];

          final systemItems = <_NavItemSpec>[
            const _NavItemSpec(
              index: 9,
              icon: Icons.memory_rounded,
              label: '核心管理',
            ),
            const _NavItemSpec(
              index: 6,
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
                              index: 0,
                              icon: Icons.tune_rounded,
                              label: '控制台',
                            ),
                            _NavItemSpec(
                              index: 1,
                              icon: Icons.hub_outlined,
                              label: '策略组',
                              badge: '${controller.activeNodes.length}',
                            ),
                            _NavItemSpec(
                              index: 3,
                              icon: Icons.swap_horiz_rounded,
                              label: '实时连接',
                              badge: controller.connections.isNotEmpty
                                  ? '${controller.connections.length}'
                                  : null,
                            ),
                            const _NavItemSpec(
                              index: 4,
                              icon: Icons.terminal_rounded,
                              label: '内核日志',
                            ),
                            const _NavItemSpec(
                              index: 10,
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
                                  selected: selectedIndex == item.index,
                                  onTap: () => onSelect(item.index),
                                ),
                                const SizedBox(height: 3),
                              ],
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 14),
                      const _SidebarSectionLabel(label: '配置与路由'),
                      const SizedBox(height: 6),
                      for (final item in configItems) ...[
                        _SidebarNavButton(
                          icon: item.icon,
                          label: item.label,
                          badge: item.badge,
                          selected: selectedIndex == item.index,
                          onTap: () => onSelect(item.index),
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
                          selected: selectedIndex == item.index,
                          onTap: () => onSelect(item.index),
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
