import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/models/telemetry_snapshot.dart';
import '../../state/app_controller.dart';
import '../../state/telemetry_notifier.dart';
import '../screens/connections/connection_models.dart';
import '../screens/connections_screen.dart';
import '../screens/dashboard_screen.dart';
import '../screens/dns_query_screen.dart';
import '../screens/kernel_configs_screen.dart';
import '../screens/logs_screen.dart';
import '../screens/mobile_config_hub_screen.dart';
import '../screens/nodes_screen.dart';
import '../screens/profiles_screen.dart';
import '../screens/routing_screen.dart';
import '../screens/rule_set_store_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/subscriptions_screen.dart';
import '../screens/substore_screen.dart';
import '../screens/template_deploy_screen.dart';
import '../screens/tools_screen.dart';
import '../theme/meridian_glass.dart';
import '../theme/meridian_motion.dart';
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
  subscriptions('订阅'),
  kernelConfigs('内核配置'),
  mobileConfigHub('配置'),
  profiles('订阅与配置'),
  connections('请求'),
  logs('内核日志'),
  dnsQuery('DNS 查询'),
  routing('路由与 DNS'),
  ruleSets('规则集'),
  templateDeploy('模板与部署'),
  substore('Sub-Store'),
  settings('设置'),
  tools('工具');

  const MeridianTab(this.label);
  final String label;
}

/// 移动端底部导航的 4 个高频页签，其余页面经「工具」进入。
const List<MeridianTab> _mobilePrimaryTabs = <MeridianTab>[
  MeridianTab.dashboard,
  MeridianTab.nodes,
  MeridianTab.mobileConfigHub,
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
  final Set<MeridianTab> _visitedTabs = <MeridianTab>{MeridianTab.dashboard};
  final ValueNotifier<RequestsPrimaryTab> _requestsTabNotifier =
      ValueNotifier<RequestsPrimaryTab>(RequestsPrimaryTab.connections);
  bool _sidebarCollapsed = false;

  @override
  void initState() {
    super.initState();
    widget.controller.setActiveTabName(_selectedTab.name);
  }

  @override
  void didUpdateWidget(covariant MeridianShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      widget.controller.setActiveTabName(_selectedTab.name);
    }
  }

  @override
  void dispose() {
    _requestsTabNotifier.dispose();
    super.dispose();
  }

  bool get _isDesktop => MediaQuery.sizeOf(context).width >= 820;

  void _toggleSidebarCollapsed() {
    setState(() => _sidebarCollapsed = !_sidebarCollapsed);
  }

  /// 统一入口：桌面切侧边栏，移动端主 Tab 直接切换，二级页面压栈。
  ///
  /// 移动端没有侧边栏，把日志 / DNS / 路由 / 设置压成带返回键的普通路由，
  /// 避免出现旧版「越界索引回退到控制台」的问题。
  void _openTab(MeridianTab tab) {
    Tooltip.dismissAllToolTips();
    if (tab == MeridianTab.dnsQuery) {
      _requestsTabNotifier.value = RequestsPrimaryTab.dns;
    }
    final targetTab =
        tab == MeridianTab.dnsQuery ? MeridianTab.connections : tab;
    if (_isDesktop || _mobilePrimaryTabs.contains(targetTab)) {
      if (_selectedTab != targetTab) {
        setState(() {
          _visitedTabs.add(targetTab);
          _selectedTab = targetTab;
        });
        widget.controller.setActiveTabName(targetTab.name);
      }
      return;
    }
    _pushTabPage(targetTab);
  }

  void _pushTabPage(MeridianTab tab) {
    final mc = context.mc;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final backdrop = context.glassBackdrop;
    widget.controller.setActiveTabName(tab.name);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeContext) {
          final scaffold = Scaffold(
            backgroundColor: isGlass ? Colors.transparent : mc.canvas,
            appBar: AppBar(
              backgroundColor: isGlass
                  ? Colors.transparent
                  : colorScheme.surfaceContainerLow,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              toolbarHeight: 52,
              title: Text(
                tab.label,
                style: TextStyle(
                  fontSize: MeridianType.title,
                  fontWeight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(1),
                child: Divider(
                  height: 1,
                  color: isGlass
                      ? Colors.white.withValues(alpha: isDark ? 0.1 : 0.45)
                      : colorScheme.outlineVariant.withValues(alpha: 0.55),
                ),
              ),
            ),
            body: MeridianPushedRouteScope(
              child: SafeArea(child: _pageFor(tab, pushed: true)),
            ),
          );
          if (isGlass) {
            return MeridianGlassBackground(
              backdrop: backdrop,
              dark: isDark,
              child: scaffold,
            );
          }
          return scaffold;
        },
      ),
    ).whenComplete(() {
      if (mounted) {
        widget.controller.setActiveTabName(_selectedTab.name);
      }
    });
  }

  Widget _pageFor(MeridianTab tab, {bool pushed = false}) {
    final ctrl = widget.controller;
    return switch (tab) {
      MeridianTab.dashboard => DashboardScreen(
        controller: ctrl,
        onOpenNodes: () => _openTab(MeridianTab.nodes),
        onOpenProfiles: () => _openTab(
          _isDesktop ? MeridianTab.kernelConfigs : MeridianTab.mobileConfigHub,
        ),
        onOpenConnections: () {
          _requestsTabNotifier.value = RequestsPrimaryTab.connections;
          _openTab(MeridianTab.connections);
        },
        onOpenDns: () {
          _requestsTabNotifier.value = RequestsPrimaryTab.dns;
          _openTab(MeridianTab.connections);
        },
        onOpenRouting: () => _openTab(MeridianTab.routing),
      ),
      MeridianTab.nodes => NodesScreen(controller: ctrl),
      MeridianTab.subscriptions => SubscriptionsScreen(controller: ctrl),
      MeridianTab.kernelConfigs => KernelConfigsScreen(
        controller: ctrl,
        onOpenRouting: () => _openTab(MeridianTab.routing),
        onOpenDeploy: () => _openTab(MeridianTab.templateDeploy),
      ),
      MeridianTab.mobileConfigHub => MobileConfigHubScreen(
        controller: ctrl,
        onOpenRouting: () => _openTab(MeridianTab.routing),
        onOpenDeploy: () => _openTab(MeridianTab.templateDeploy),
      ),
      MeridianTab.profiles => ProfilesScreen(controller: ctrl),
      MeridianTab.connections => ConnectionsScreen(
        controller: ctrl,
        tabSelector: _requestsTabNotifier,
      ),
      MeridianTab.logs => LogsScreen(controller: ctrl),
      MeridianTab.dnsQuery => DnsQueryScreen(controller: ctrl),
      MeridianTab.routing => RoutingScreen(
        controller: ctrl,
        onOpenRuleSets: () => _openTab(MeridianTab.ruleSets),
      ),
      MeridianTab.ruleSets => RuleSetStoreScreen(controller: ctrl),
      MeridianTab.templateDeploy => TemplateDeployScreen(controller: ctrl),
      MeridianTab.substore => SubStoreScreen(controller: ctrl),
      MeridianTab.settings => SettingsScreen(
        controller: ctrl,
        // 统一由壳层切页签（桌面）或压带玻璃背景的标准路由（移动端）。
        onOpenRouting: () => _openTab(MeridianTab.routing),
      ),
      MeridianTab.tools => ToolsScreen(controller: ctrl, onOpenTab: _openTab),
    };
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final ctrl = widget.controller;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 820;

        if (isDesktop) {
          final stageRadius = BorderRadius.circular(MeridianTheme.radiusStage);
          final openDashboard =
              isGlass && _selectedTab == MeridianTab.dashboard;
          final stageBg = openDashboard
              ? Colors.transparent
              : isGlass
              ? colorScheme.surface.withValues(alpha: isDark ? 0.24 : 0.30)
              : mc.canvas;
          final stageBorderColor = openDashboard
              ? Colors.transparent
              : isGlass
              ? Colors.white.withValues(alpha: isDark ? 0.14 : 0.48)
              : colorScheme.outlineVariant.withValues(alpha: 0.72);
          final windowFrameBg = isDark
              ? colorScheme.surfaceContainerLowest
              : mc.canvas;

          final shellColumn = Column(
            children: [
              AppTitleBar(title: 'Meridian', controller: ctrl),
              Expanded(
                child: Scaffold(
                  backgroundColor: Colors.transparent,
                  body: Row(
                    children: [
                      RepaintBoundary(
                        child: _DesktopSidebar(
                          controller: ctrl,
                          selectedTab: _selectedTab,
                          collapsed: _sidebarCollapsed,
                          onSelect: _openTab,
                          onToggleCollapse: _toggleSidebarCollapsed,
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(0, 4, 12, 12),
                          child: ClipRRect(
                            borderRadius: stageRadius,
                            child: AnimatedContainer(
                              duration: MeridianMotion.duration(
                                context,
                                MeridianMotion.medium2,
                              ),
                              curve: MeridianMotion.standard,
                              decoration: BoxDecoration(
                                color: stageBg,
                                borderRadius: stageRadius,
                              ),
                              foregroundDecoration: BoxDecoration(
                                borderRadius: stageRadius,
                                border: Border.all(
                                  color: stageBorderColor,
                                  width: 1,
                                ),
                              ),
                              child: Column(
                                children: [
                                  if (!kIsWeb && Platform.isMacOS)
                                    const SizedBox(height: MeridianSpace.sm),
                                  Expanded(
                                    child: RepaintBoundary(
                                      child: _TabStage(
                                        controller: ctrl,
                                        activeTab: _selectedTab,
                                        visitedTabs: _visitedTabs,
                                        alignTopCenter: true,
                                        pageBuilder: (tab) => _pageFor(tab),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );

          return DragToResizeArea(
            child: Stack(
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: ColoredBox(
                      color: windowFrameBg,
                      child: AnimatedSwitcher(
                        duration: MeridianMotion.duration(
                          context,
                          MeridianMotion.medium2,
                        ),
                        layoutBuilder: (currentChild, previousChildren) =>
                            Stack(
                              fit: StackFit.expand,
                              children: [...previousChildren, ?currentChild],
                            ),
                        child: isGlass
                            ? MeridianGlassBackground(
                                key: const ValueKey('glass-bg'),
                                backdrop: context.glassBackdrop,
                                dark: isDark,
                              )
                            : const SizedBox.shrink(key: ValueKey('m3-bg')),
                      ),
                    ),
                  ),
                ),
                shellColumn,
              ],
            ),
          );
        }

        final selectedIndex = _mobilePrimaryTabs.contains(_selectedTab)
            ? _mobilePrimaryTabs.indexOf(_selectedTab)
            : 0;

        final mobileScaffold = Scaffold(
          backgroundColor: isGlass ? Colors.transparent : mc.canvas,
          // Liquid Glass：悬浮玻璃底栏下方让内容延伸，折射真实页面内容。
          extendBody: isGlass,
          appBar: AppBar(
            backgroundColor: isGlass ? Colors.transparent : mc.canvas,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            toolbarHeight: 56,
            titleSpacing: MeridianSpace.md,
            // 360dp 窄屏下「品牌名 + 状态胶囊」会撑破 AppBar title，
            // 因此两者都可收缩，状态胶囊在极窄时省略文字。
            title: Row(
              children: [
                const MeridianBrandMark(size: 28),
                const SizedBox(width: MeridianSpace.xs),
                Flexible(
                  child: Text(
                    'Meridian',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: MeridianType.headline,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                      color: mc.inkPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: MeridianSpace.xs),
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
                          : (isGlass
                                ? colorScheme.surface.withValues(
                                    alpha: isDark ? 0.36 : 0.62,
                                  )
                                : mc.surfaceRecessed),
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              ValueListenableBuilder<bool>(
                valueListenable: ctrl.darkModeListenable,
                builder: (context, darkMode, _) => IconButton(
                  tooltip: darkMode ? '切换浅色主题' : '切换暗色主题',
                  onPressed: ctrl.toggleDarkMode,
                  icon: AnimatedSwitcher(
                    duration: MeridianMotion.duration(
                      context,
                      MeridianMotion.short2,
                    ),
                    switchInCurve: MeridianMotion.emphasizedDecelerate,
                    switchOutCurve: MeridianMotion.emphasizedAccelerate,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: RotationTransition(
                        turns: Tween<double>(
                          begin: 0.85,
                          end: 1.0,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    child: Icon(
                      darkMode
                          ? Icons.light_mode_rounded
                          : Icons.dark_mode_rounded,
                      key: ValueKey<bool>(darkMode),
                      size: MeridianIconSize.md,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
            ],
          ),
          body: RepaintBoundary(
            child: _TabStage(
              controller: ctrl,
              activeTab: _selectedTab,
              visitedTabs: _visitedTabs,
              pageBuilder: (tab) => _pageFor(tab),
            ),
          ),
          bottomNavigationBar: isGlass
              ? RepaintBoundary(
                  child: _MobileGlassNavBar(
                    selectedIndex: selectedIndex,
                    onSelected: (idx) => _openTab(_mobilePrimaryTabs[idx]),
                  ),
                )
              : DecoratedBox(
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainer,
                    border: Border(
                      top: BorderSide(
                        color: colorScheme.outlineVariant.withValues(
                          alpha: 0.6,
                        ),
                        width: 1,
                      ),
                    ),
                  ),
                  child: NavigationBar(
                    selectedIndex: selectedIndex,
                    backgroundColor: Colors.transparent,
                    surfaceTintColor: Colors.transparent,
                    indicatorColor: colorScheme.secondaryContainer,
                    height: 68,
                    onDestinationSelected: (idx) =>
                        _openTab(_mobilePrimaryTabs[idx]),
                    destinations: const [
                      NavigationDestination(
                        icon: Icon(Icons.grid_view_rounded),
                        selectedIcon: Icon(Icons.grid_view_rounded),
                        label: '控制台',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.hub_rounded),
                        selectedIcon: Icon(Icons.hub_rounded),
                        label: '策略组',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.layers_rounded),
                        selectedIcon: Icon(Icons.layers_rounded),
                        label: '配置',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.widgets_rounded),
                        selectedIcon: Icon(Icons.widgets_rounded),
                        label: '工具',
                      ),
                    ],
                  ),
                ),
        );

        return Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: ColoredBox(
                  color: mc.canvas,
                  child: AnimatedSwitcher(
                    duration: MeridianMotion.duration(
                      context,
                      MeridianMotion.medium2,
                    ),
                    layoutBuilder: (currentChild, previousChildren) => Stack(
                      fit: StackFit.expand,
                      children: [...previousChildren, ?currentChild],
                    ),
                    child: isGlass
                        ? MeridianGlassBackground(
                            key: const ValueKey('glass-bg'),
                            backdrop: context.glassBackdrop,
                            dark: isDark,
                          )
                        : const SizedBox.shrink(key: ValueKey('m3-bg')),
                  ),
                ),
              ),
            ),
            mobileScaffold,
          ],
        );
      },
    );
  }
}

class _MobileNavSpec {
  const _MobileNavSpec(this.icon, this.selectedIcon, this.label);

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

const List<_MobileNavSpec> _mobileNavSpecs = <_MobileNavSpec>[
  _MobileNavSpec(Icons.grid_view_rounded, Icons.grid_view_rounded, '控制台'),
  _MobileNavSpec(Icons.hub_rounded, Icons.hub_rounded, '策略组'),
  _MobileNavSpec(Icons.layers_rounded, Icons.layers_rounded, '配置'),
  _MobileNavSpec(Icons.widgets_rounded, Icons.widgets_rounded, '工具'),
];

/// Liquid Glass 移动端悬浮圆角玻璃底栏：单个 [MeridianGlassChromePanel]
/// 内承载 4 个主页签，选中项使用物理弹簧驱动的半透明发光胶囊指示器
/// （随速度横向拉伸与高光位移，落定后静止，无无限动画）。
class _MobileGlassNavBar extends StatefulWidget {
  const _MobileGlassNavBar({
    required this.selectedIndex,
    required this.onSelected,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  State<_MobileGlassNavBar> createState() => _MobileGlassNavBarState();
}

class _MobileGlassNavBarState extends State<_MobileGlassNavBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _springController;

  @override
  void initState() {
    super.initState();
    _springController = AnimationController.unbounded(
      vsync: this,
      value: widget.selectedIndex.toDouble(),
    );
  }

  @override
  void didUpdateWidget(covariant _MobileGlassNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      final target = widget.selectedIndex.toDouble();
      if (MeridianMotion.duration(context, MeridianMotion.medium2) ==
          Duration.zero) {
        _springController.stop();
        _springController.value = target;
      } else {
        final simulation = SpringSimulation(
          MeridianMotion.liquidSpring,
          _springController.value,
          target,
          _springController.velocity.clamp(-8.0, 8.0),
          tolerance: const Tolerance(distance: 0.002, velocity: 0.002),
        );
        _springController.animateWith(simulation);
      }
    }
  }

  @override
  void dispose() {
    _springController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mc = context.mc;
    final count = _mobileNavSpecs.length;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          MeridianSpace.md,
          0,
          MeridianSpace.md,
          MeridianSpace.sm,
        ),
        child: MeridianGlassChromePanel(
          radius: MeridianRadius.xl,
          padding: MeridianSpace.allXxs,
          child: Stack(
            children: [
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: _springController,
                  builder: (context, _) {
                    final pos = _springController.value.clamp(
                      -0.12,
                      count - 1 + 0.12,
                    );
                    final alignmentX = 2 * pos / (count - 1) - 1;
                    final velocity = _springController.isAnimating
                        ? _springController.velocity
                        : 0.0;
                    final speed = velocity.abs();
                    final stretchX = 1.0 + (speed * 0.022).clamp(0.0, 0.20);
                    final squashY = 1.0 - (speed * 0.004).clamp(0.0, 0.06);
                    final shift = (velocity * 0.06).clamp(-0.55, 0.55);

                    return Align(
                      key: const ValueKey<String>('mobile-glass-nav-indicator'),
                      alignment: AlignmentDirectional(alignmentX, 0),
                      child: FractionallySizedBox(
                        widthFactor: 1 / count,
                        heightFactor: 1,
                        child: Transform.scale(
                          scaleX: stretchX,
                          scaleY: squashY,
                          alignment: Alignment.center,
                          child: MeridianSpecularRim(
                            radius: MeridianRadius.xl,
                            dark: dark,
                            highlighted: true,
                            accent: mc.accent,
                            child: DecoratedBox(
                              decoration: ShapeDecoration(
                                shape: const StadiumBorder(),
                                gradient: LinearGradient(
                                  begin: Alignment(-1.0 + shift, -1.0),
                                  end: Alignment(1.0 + shift, 1.0),
                                  colors: [
                                    mc.onOcean.withValues(
                                      alpha: dark ? .20 : .86,
                                    ),
                                    mc.accent.withValues(
                                      alpha: dark ? .24 : .14,
                                    ),
                                  ],
                                ),
                                shadows: [
                                  BoxShadow(
                                    blurRadius: 16,
                                    spreadRadius: -3,
                                    offset: const Offset(0, 4),
                                    color: mc.accent.withValues(
                                      alpha: dark ? .26 : .18,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < _mobileNavSpecs.length; i++)
                    Expanded(
                      child: _MobileGlassNavItem(
                        spec: _mobileNavSpecs[i],
                        selected: i == widget.selectedIndex,
                        onTap: () => widget.onSelected(i),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileGlassNavItem extends StatefulWidget {
  const _MobileGlassNavItem({
    required this.spec,
    required this.selected,
    required this.onTap,
  });

  final _MobileNavSpec spec;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_MobileGlassNavItem> createState() => _MobileGlassNavItemState();
}

class _MobileGlassNavItemState extends State<_MobileGlassNavItem> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value && mounted) {
      setState(() => _pressed = value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final fg = widget.selected ? mc.accent : mc.inkSecondary;
    final shortDuration = MeridianMotion.duration(
      context,
      MeridianMotion.short1,
    );
    final emphasisDuration = MeridianMotion.duration(
      context,
      MeridianMotion.medium1,
    );

    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.spec.label,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? 0.94 : 1.0,
          duration: shortDuration,
          curve: MeridianMotion.standard,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              vertical: MeridianSpace.xs,
              horizontal: MeridianSpace.xxs,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedScale(
                  scale: widget.selected ? 1.08 : 1.0,
                  duration: emphasisDuration,
                  curve: MeridianMotion.liquidGlide,
                  child: TweenAnimationBuilder<Color?>(
                    tween: ColorTween(end: fg),
                    duration: emphasisDuration,
                    curve: MeridianMotion.standard,
                    builder: (context, color, _) => Icon(
                      widget.selected
                          ? widget.spec.selectedIcon
                          : widget.spec.icon,
                      size: MeridianIconSize.md,
                      color: color ?? fg,
                    ),
                  ),
                ),
                const SizedBox(height: MeridianSpace.xxs),
                AnimatedDefaultTextStyle(
                  duration: emphasisDuration,
                  curve: MeridianMotion.standard,
                  style:
                      (Theme.of(context).textTheme.bodyMedium ??
                              DefaultTextStyle.of(context).style)
                          .copyWith(
                            fontSize: MeridianType.label,
                            height: 1.1,
                            fontWeight: widget.selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: fg,
                          ),
                  child: Text(
                    widget.spec.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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

/// 懒加载保活舞台：仅构建已访问过的页面，非激活页通过 [Offstage] 与
/// [TickerMode] 完全停用布局、绘制与 ticker；激活页切换时播放轻量 M3
/// Fade-Through 过渡（有限时长，尊重系统减少动态效果）。
class _TabStage extends StatefulWidget {
  const _TabStage({
    required this.controller,
    required this.activeTab,
    required this.visitedTabs,
    required this.pageBuilder,
    this.alignTopCenter = false,
  });

  final AppController controller;
  final MeridianTab activeTab;
  final Set<MeridianTab> visitedTabs;
  final Widget Function(MeridianTab tab) pageBuilder;
  final bool alignTopCenter;

  @override
  State<_TabStage> createState() => _TabStageState();
}

class _TabStageState extends State<_TabStage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _transitionController;
  MeridianTab? _previousTab;
  int _direction = 1;

  @override
  void initState() {
    super.initState();
    _transitionController = AnimationController(
      vsync: this,
      duration: MeridianMotion.medium2,
      value: 1.0,
    )..addStatusListener(_handleTransitionStatus);
  }

  void _handleTransitionStatus(AnimationStatus status) {
    // 仅在 forward 到达 completed 时回收退场页；forward(from: 0.0) 重置时
    // Flutter 会先同步派发 dismissed，绝不能在此清空刚记录的 _previousTab。
    if (status == AnimationStatus.completed &&
        _previousTab != null &&
        mounted) {
      setState(() => _previousTab = null);
    }
  }

  @override
  void didUpdateWidget(covariant _TabStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeTab != widget.activeTab) {
      _direction = widget.activeTab.index >= oldWidget.activeTab.index ? 1 : -1;
      final duration = MeridianMotion.duration(context, MeridianMotion.medium2);
      if (duration == Duration.zero) {
        _previousTab = null;
        _transitionController.value = 1.0;
      } else {
        _previousTab = oldWidget.activeTab;
        _transitionController.duration = duration;
        _transitionController.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _transitionController
      ..removeStatusListener(_handleTransitionStatus)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isTransitioning =
        _previousTab != null && _transitionController.isAnimating;
    final outgoingTab = isTransitioning ? _previousTab : null;
    final isGlass = context.isLiquidGlass;

    final orderedTabs = <MeridianTab>[
      for (final tab in MeridianTab.values)
        if ((widget.visitedTabs.contains(tab) || tab == widget.activeTab) &&
            tab != outgoingTab &&
            tab != widget.activeTab)
          tab,
      ?outgoingTab,
      widget.activeTab,
    ];

    return ClipRect(
      clipBehavior: isTransitioning ? Clip.hardEdge : Clip.none,
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (final tab in orderedTabs)
            _buildTabSlot(
              tab,
              isActive: tab == widget.activeTab,
              isOutgoing: tab == outgoingTab,
              isGlass: isGlass,
            ),
        ],
      ),
    );
  }

  Widget _buildTabSlot(
    MeridianTab tab, {
    required bool isActive,
    required bool isOutgoing,
    required bool isGlass,
  }) {
    final isVisible = isActive || isOutgoing;
    // DashboardScreen 已自行按 TickerMode 监听 AppController，避免重复监听。
    final selfListening = tab == MeridianTab.dashboard;

    Widget content = selfListening
        ? widget.pageBuilder(tab)
        : _ActiveControllerListener(
            controller: widget.controller,
            isActive: isActive,
            builder: (_) => widget.pageBuilder(tab),
          );

    if (widget.alignTopCenter) {
      content = Align(alignment: Alignment.topCenter, child: content);
    } else if (isGlass && tab != MeridianTab.dashboard) {
      // 控制台在滚动内容末尾留白；其余页的固定工具和操作按钮需避开悬浮栏。
      content = SafeArea(top: false, left: false, right: false, child: content);
    }

    return Offstage(
      key: ValueKey<MeridianTab>(tab),
      offstage: !isVisible,
      child: TickerMode(
        enabled: isActive,
        child: IgnorePointer(
          ignoring: !isActive,
          child: _TabTransitionShell(
            animation: isVisible
                ? _transitionController
                : const AlwaysStoppedAnimation<double>(1.0),
            isOutgoing: isOutgoing,
            isGlass: isGlass,
            isDesktop: widget.alignTopCenter,
            direction: _direction,
            child: content,
          ),
        ),
      ),
    );
  }
}

/// 在「静止直出 child」与「过渡态 Opacity/Transform」之间通过 [GlobalKey] 安全重挂，
/// 既保留子树全部 State，又避免落定后常驻 Opacity / Transform 引发 BackdropFilter 闪烁。
class _TabTransitionShell extends StatefulWidget {
  const _TabTransitionShell({
    required this.animation,
    required this.isOutgoing,
    required this.isGlass,
    required this.isDesktop,
    required this.direction,
    required this.child,
  });

  final Animation<double> animation;
  final bool isOutgoing;
  final bool isGlass;
  final bool isDesktop;
  final int direction;
  final Widget child;

  @override
  State<_TabTransitionShell> createState() => _TabTransitionShellState();
}

class _TabTransitionShellState extends State<_TabTransitionShell> {
  final GlobalKey _contentKey = GlobalKey();

  static const Curve _desktopOutgoingOpacityCurve = Interval(
    0.15,
    0.70,
    curve: Curves.easeInOutCubic,
  );
  static const Curve _outgoingOpacityCurve = Interval(
    0.12,
    0.72,
    curve: Curves.easeInOutCubic,
  );
  static const Curve _glassIncomingOpacityCurve = Interval(
    0.0,
    0.55,
    curve: Curves.easeOutCubic,
  );
  static const Curve _m3IncomingOpacityCurve = Interval(
    0.10,
    1.0,
    curve: MeridianMotion.emphasizedDecelerate,
  );

  @override
  Widget build(BuildContext context) {
    final keyedChild = KeyedSubtree(key: _contentKey, child: widget.child);
    return AnimatedBuilder(
      animation: widget.animation,
      child: keyedChild,
      builder: (context, child) {
        final rawT = widget.animation.value.clamp(0.0, 1.0);
        // 落定后直接返回 child，避免常驻 Opacity / Transform 引发 BackdropFilter
        // 在最后一帧撤销 saveLayer 时产生闪烁。
        if (!widget.isOutgoing && rawT >= 0.999) {
          return child!;
        }

        final double opacity;
        final double scale;
        final double dx;
        final double dy;

        if (widget.isDesktop) {
          // 桌面舞台有圆角裁剪与 1px 描边：横向滑入或缩放会在边缘露出闪烁缝隙，
          // 改用纯叠化过渡并仅在入场时施加极轻纵向落位。
          if (widget.isOutgoing) {
            final fadeT = _desktopOutgoingOpacityCurve.transform(rawT);
            opacity = (1.0 - fadeT).clamp(0.0, 1.0);
            scale = 1.0;
            dx = 0.0;
            dy = 0.0;
          } else {
            final fadeT = _glassIncomingOpacityCurve.transform(rawT);
            final moveT = MeridianMotion.liquidGlide.transform(rawT);
            opacity = fadeT.clamp(0.0, 1.0);
            scale = 1.0;
            dx = 0.0;
            dy = 4.0 * (1.0 - moveT);
          }
        } else if (widget.isOutgoing) {
          final fadeT = _outgoingOpacityCurve.transform(rawT);
          final moveT = MeridianMotion.standardDecelerate.transform(rawT);
          opacity = (1.0 - fadeT).clamp(0.0, 1.0);
          scale = 1.0 - 0.01 * moveT;
          dx = -widget.direction * 12.0 * moveT;
          dy = 0.0;
        } else if (widget.isGlass) {
          final fadeT = _glassIncomingOpacityCurve.transform(rawT);
          final moveT = MeridianMotion.liquidGlide.transform(rawT);
          opacity = fadeT.clamp(0.0, 1.0);
          scale = 0.988 + 0.012 * moveT;
          dx = widget.direction * 16.0 * (1.0 - moveT);
          dy = 4.0 * (1.0 - moveT);
        } else {
          final fadeT = _m3IncomingOpacityCurve.transform(rawT);
          final moveT = MeridianMotion.emphasizedDecelerate.transform(rawT);
          opacity = fadeT.clamp(0.0, 1.0);
          scale = 0.985 + 0.015 * moveT;
          dx = 0.0;
          dy = 6.0 * (1.0 - moveT);
        }

        Widget transformed = child!;
        if (scale != 1.0) {
          transformed = Transform.scale(
            scale: scale,
            alignment: Alignment.center,
            child: transformed,
          );
        }
        if (dx != 0.0 || dy != 0.0) {
          transformed = Transform.translate(
            offset: Offset(dx, dy),
            child: transformed,
          );
        }

        if (opacity >= 0.999) {
          return transformed;
        }
        return Opacity(opacity: opacity, child: transformed);
      },
    );
  }
}

/// 仅在页签处于激活态时订阅 [controller]，离屏页签不随全局通知空转重建；
/// 切回激活态时父级重建会自动刷新到最新状态。
class _ActiveControllerListener extends StatefulWidget {
  const _ActiveControllerListener({
    required this.controller,
    required this.isActive,
    required this.builder,
  });

  final Listenable controller;
  final bool isActive;
  final WidgetBuilder builder;

  @override
  State<_ActiveControllerListener> createState() =>
      _ActiveControllerListenerState();
}

class _ActiveControllerListenerState extends State<_ActiveControllerListener> {
  @override
  void initState() {
    super.initState();
    if (widget.isActive) {
      widget.controller.addListener(_onChanged);
    }
  }

  @override
  void didUpdateWidget(covariant _ActiveControllerListener oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (oldWidget.isActive) {
        oldWidget.controller.removeListener(_onChanged);
      }
      if (widget.isActive) {
        widget.controller.addListener(_onChanged);
      }
    } else if (oldWidget.isActive != widget.isActive) {
      if (widget.isActive) {
        widget.controller.addListener(_onChanged);
      } else {
        widget.controller.removeListener(_onChanged);
      }
    }
  }

  void _onChanged() {
    if (mounted && widget.isActive) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    if (widget.isActive) {
      widget.controller.removeListener(_onChanged);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

class _NavItemSpec {
  const _NavItemSpec({
    required this.tab,
    required this.icon,
    required this.label,
    this.selectedIcon,
    this.badge,
    this.badgeWidget,
    this.compactBadgeDot,
  });

  final MeridianTab tab;
  final IconData icon;
  final IconData? selectedIcon;
  final String label;
  final String? badge;
  final Widget? badgeWidget;
  final Widget? compactBadgeDot;
}

class _DesktopSidebar extends StatefulWidget {
  const _DesktopSidebar({
    required this.controller,
    required this.selectedTab,
    required this.collapsed,
    required this.onSelect,
    required this.onToggleCollapse,
  });

  final AppController controller;
  final MeridianTab selectedTab;
  final bool collapsed;
  final ValueChanged<MeridianTab> onSelect;
  final VoidCallback onToggleCollapse;

  @override
  State<_DesktopSidebar> createState() => _DesktopSidebarState();
}

class _DesktopSidebarState extends State<_DesktopSidebar>
    with SingleTickerProviderStateMixin {
  final GlobalKey _navStackKey = GlobalKey();
  final Map<MeridianTab, GlobalKey> _itemKeys = <MeridianTab, GlobalKey>{};

  late final AnimationController _indicatorController;
  late final CurvedAnimation _indicatorCurve;

  Rect? _fromRect;
  Rect? _toRect;
  double? _stackHeight;
  bool _measureScheduled = false;
  bool _snapNextMeasure = true;
  bool? _lastCompact;
  double? _lastLayoutWidth;

  GlobalKey _keyFor(MeridianTab tab) =>
      _itemKeys.putIfAbsent(tab, GlobalKey.new);

  @override
  void initState() {
    super.initState();
    _indicatorController = AnimationController(
      vsync: this,
      duration: MeridianMotion.medium2,
      value: 1.0,
    );
    _indicatorCurve = CurvedAnimation(
      parent: _indicatorController,
      curve: MeridianMotion.liquidGlide,
    );
    _scheduleMeasure(snap: true);
  }

  @override
  void didUpdateWidget(covariant _DesktopSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.collapsed != widget.collapsed) {
      _scheduleMeasure(snap: true);
    } else if (oldWidget.selectedTab != widget.selectedTab) {
      if (!_measureSelectedRect(fromBuild: true)) {
        _scheduleMeasure();
      }
    }
  }

  @override
  void dispose() {
    _indicatorCurve.dispose();
    _indicatorController.dispose();
    super.dispose();
  }

  void _scheduleMeasure({bool snap = false}) {
    if (snap) {
      _snapNextMeasure = true;
    }
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      _measureSelectedRect();
    });
  }

  bool _rectDiffers(Rect? a, Rect b) {
    if (a == null) return true;
    return (a.left - b.left).abs() > 0.5 ||
        (a.top - b.top).abs() > 0.5 ||
        (a.width - b.width).abs() > 0.5 ||
        (a.height - b.height).abs() > 0.5;
  }

  bool _measureSelectedRect({bool fromBuild = false}) {
    final stackBox =
        _navStackKey.currentContext?.findRenderObject() as RenderBox?;
    final itemBox =
        _itemKeys[widget.selectedTab]?.currentContext?.findRenderObject()
            as RenderBox?;
    if (stackBox == null ||
        itemBox == null ||
        !stackBox.attached ||
        !itemBox.attached ||
        !stackBox.hasSize ||
        !itemBox.hasSize ||
        stackBox.size.isEmpty ||
        itemBox.size.isEmpty) {
      return false;
    }

    final stackHeight = stackBox.size.height;
    final target =
        itemBox.localToGlobal(Offset.zero, ancestor: stackBox) & itemBox.size;
    final snap = _snapNextMeasure;
    _snapNextMeasure = false;
    _stackHeight = stackHeight;

    if (!_rectDiffers(_toRect, target)) {
      return true;
    }

    final duration = MeridianMotion.duration(context, MeridianMotion.medium2);
    if (snap || _toRect == null || duration == Duration.zero) {
      void applySnap() {
        _fromRect = target;
        _toRect = target;
        _indicatorController.value = 1.0;
      }

      if (fromBuild) {
        applySnap();
      } else {
        setState(applySnap);
      }
      return true;
    }

    final current = _indicatorController.isAnimating
        ? (Rect.lerp(_fromRect ?? _toRect!, _toRect!, _indicatorCurve.value) ??
              _toRect!)
        : _toRect!;
    void applyAnimate() {
      _fromRect = current;
      _toRect = target;
      _indicatorController.duration = duration;
      _indicatorController.forward(from: 0.0);
    }

    if (fromBuild) {
      applyAnimate();
    } else {
      setState(applyAnimate);
    }
    return true;
  }

  Widget _buildGlidingPill({
    required bool isGlass,
    required bool isDark,
    required ColorScheme colorScheme,
    required MeridianColors mc,
  }) {
    final to = _toRect!;
    return AnimatedBuilder(
      animation: _indicatorCurve,
      builder: (context, _) {
        final from = _fromRect ?? to;
        final t = _indicatorCurve.value;
        final Rect displayRect;
        if (!_indicatorController.isAnimating || t <= 0.0 || t >= 1.0) {
          displayRect = to;
        } else {
          final base = Rect.lerp(from, to, t) ?? to;
          final travel = (to.center.dy - from.center.dy).abs();
          final stretch = math.sin(math.pi * t) * math.min(travel * 0.08, 6.0);
          final maxBottom =
              _stackHeight != null && _stackHeight! >= to.bottom
                  ? _stackHeight!
                  : math.max(from.bottom, to.bottom);
          final top = math.max(0.0, base.top - stretch * 0.5);
          final bottom = math.min(
            maxBottom,
            math.max(top, base.bottom + stretch * 0.5),
          );
          displayRect = Rect.fromLTRB(base.left, top, base.right, bottom);
        }

        final Widget pillSurface = isGlass
            ? MeridianSpecularRim(
                radius: MeridianRadius.md,
                dark: isDark,
                highlighted: true,
                accent: colorScheme.primary,
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    shape: const RoundedRectangleBorder(
                      borderRadius: MeridianRadius.rMd,
                    ),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        mc.onOcean.withValues(alpha: isDark ? 0.18 : 0.78),
                        colorScheme.primary.withValues(
                          alpha: isDark ? 0.20 : 0.12,
                        ),
                      ],
                    ),
                    shadows: [
                      BoxShadow(
                        blurRadius: 14,
                        spreadRadius: -3,
                        offset: const Offset(0, 4),
                        color: colorScheme.primary.withValues(
                          alpha: isDark ? 0.24 : 0.16,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : DecoratedBox(
                decoration: ShapeDecoration(
                  color: colorScheme.secondaryContainer,
                  shape: const RoundedRectangleBorder(
                    borderRadius: MeridianRadius.rMd,
                  ),
                ),
              );

        return Positioned(
          left: displayRect.left,
          top: displayRect.top,
          width: displayRect.width,
          height: displayRect.height,
          child: IgnorePointer(ignoring: true, child: pillSurface),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final mc = context.mc;
    final controller = widget.controller;
    final selectedTab = widget.selectedTab;
    final collapsed = widget.collapsed;
    final expandedWidth = MediaQuery.sizeOf(context).width >= 1200
        ? 216.0
        : 198.0;
    final targetWidth = collapsed ? 70.0 : expandedWidth;
    final railRadius = BorderRadius.circular(MeridianTheme.radiusFloatingRail);
    final hasMeasuredIndicator = _toRect != null;

    final panelContent = LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = collapsed || constraints.maxWidth < 132;
        if (_lastCompact != isCompact ||
            _lastLayoutWidth == null ||
            (constraints.maxWidth - _lastLayoutWidth!).abs() > 0.5) {
          _lastCompact = isCompact;
          _lastLayoutWidth = constraints.maxWidth;
          _scheduleMeasure(snap: true);
        }
        final dividerColor = isGlass
            ? Colors.white.withValues(alpha: isDark ? 0.14 : 0.42)
            : colorScheme.outlineVariant.withValues(alpha: 0.55);

        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isCompact ? MeridianSpace.xs : MeridianSpace.sm,
            vertical: MeridianSpace.sm,
          ),
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final connected = controller.isConnected;

              final monitorItems = <_NavItemSpec>[
                const _NavItemSpec(
                  tab: MeridianTab.dashboard,
                  icon: Icons.grid_view_rounded,
                  selectedIcon: Icons.grid_view_rounded,
                  label: '控制台',
                ),
                _NavItemSpec(
                  tab: MeridianTab.nodes,
                  icon: Icons.hub_rounded,
                  selectedIcon: Icons.hub_rounded,
                  label: '策略组',
                  badge: '${controller.displayGroups.length}',
                ),
                _NavItemSpec(
                  tab: MeridianTab.connections,
                  icon: Icons.swap_vert_rounded,
                  selectedIcon: Icons.swap_vert_rounded,
                  label: '请求',
                  badgeWidget: RepaintBoundary(
                    child: _LiveConnectionCountBadge(
                      telemetry: controller.telemetry,
                      selected: selectedTab == MeridianTab.connections,
                    ),
                  ),
                  compactBadgeDot: RepaintBoundary(
                    child: _LiveConnectionBadgeDot(
                      telemetry: controller.telemetry,
                    ),
                  ),
                ),
                const _NavItemSpec(
                  tab: MeridianTab.logs,
                  icon: Icons.terminal_rounded,
                  selectedIcon: Icons.terminal_rounded,
                  label: '内核日志',
                ),
              ];

              final configItems = <_NavItemSpec>[
                _NavItemSpec(
                  tab: MeridianTab.subscriptions,
                  icon: Icons.rss_feed_rounded,
                  selectedIcon: Icons.rss_feed_rounded,
                  label: '订阅',
                  badge: '${controller.subscriptions.length}',
                ),
                _NavItemSpec(
                  tab: MeridianTab.kernelConfigs,
                  icon: Icons.layers_rounded,
                  selectedIcon: Icons.layers_rounded,
                  label: '内核配置',
                  badge: '${controller.kernelConfigs.length}',
                ),
                const _NavItemSpec(
                  tab: MeridianTab.routing,
                  icon: Icons.alt_route_rounded,
                  selectedIcon: Icons.alt_route_rounded,
                  label: '路由与 DNS',
                ),
                _NavItemSpec(
                  tab: MeridianTab.ruleSets,
                  icon: Icons.rule_folder_rounded,
                  selectedIcon: Icons.rule_folder_rounded,
                  label: '规则集',
                  badge: '${controller.settings.routeRuleSets.length}',
                ),
                const _NavItemSpec(
                  tab: MeridianTab.templateDeploy,
                  icon: Icons.cloud_upload_rounded,
                  selectedIcon: Icons.cloud_upload_rounded,
                  label: '模板与部署',
                ),
                const _NavItemSpec(
                  tab: MeridianTab.substore,
                  icon: Icons.dns_rounded,
                  selectedIcon: Icons.dns_rounded,
                  label: 'Sub-Store',
                ),
              ];

              const systemItems = <_NavItemSpec>[
                _NavItemSpec(
                  tab: MeridianTab.settings,
                  icon: Icons.settings_rounded,
                  selectedIcon: Icons.settings_rounded,
                  label: '设置',
                ),
              ];

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header row with subtle label and collapse/expand button
                  if (isCompact)
                    Padding(
                      padding: const EdgeInsets.only(bottom: MeridianSpace.xs),
                      child: Center(
                        child: IconButton(
                          tooltip: '展开侧边栏',
                          onPressed: widget.onToggleCollapse,
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints.tightFor(
                            width: 32,
                            height: 32,
                          ),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.keyboard_double_arrow_right_rounded,
                            size: MeridianIconSize.md,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        MeridianSpace.sm,
                        0,
                        MeridianSpace.xxs,
                        MeridianSpace.xs,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '导航',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: MeridianType.label,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.4,
                                color: colorScheme.onSurfaceVariant.withValues(
                                  alpha: 0.85,
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '收起侧边栏',
                            onPressed: widget.onToggleCollapse,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints.tightFor(
                              width: 32,
                              height: 32,
                            ),
                            padding: EdgeInsets.zero,
                            icon: Icon(
                              Icons.keyboard_double_arrow_left_rounded,
                              size: MeridianIconSize.md,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: isGlass
                          ? const EdgeInsets.symmetric(
                              vertical: MeridianSpace.xxs,
                            )
                          : EdgeInsets.zero,
                      child: Stack(
                        key: _navStackKey,
                        children: [
                          if (hasMeasuredIndicator)
                            _buildGlidingPill(
                              isGlass: isGlass,
                              isDark: isDark,
                              colorScheme: colorScheme,
                              mc: mc,
                            ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (!isCompact) ...[
                                const _SidebarSectionLabel(label: '运行监控'),
                                const SizedBox(height: MeridianSpace.xs),
                              ],
                              for (final item in monitorItems) ...[
                                _SidebarNavButton(
                                  indicatorKey: _keyFor(item.tab),
                                  hasMeasuredIndicator: hasMeasuredIndicator,
                                  icon: item.icon,
                                  selectedIcon: item.selectedIcon,
                                  label: item.label,
                                  badge: item.badge,
                                  badgeWidget: item.badgeWidget,
                                  compactBadgeDot: item.compactBadgeDot,
                                  selected: selectedTab == item.tab,
                                  compact: isCompact,
                                  onTap: () => widget.onSelect(item.tab),
                                ),
                                const SizedBox(height: MeridianSpace.xxs),
                              ],
                              if (isCompact)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: MeridianSpace.xs,
                                  ),
                                  child: Center(
                                    child: Container(
                                      width: 24,
                                      height: 1,
                                      color: dividerColor,
                                    ),
                                  ),
                                )
                              else ...[
                                const SizedBox(height: MeridianSpace.md),
                                const _SidebarSectionLabel(label: '配置与工具'),
                                const SizedBox(height: MeridianSpace.xs),
                              ],
                              for (final item in configItems) ...[
                                _SidebarNavButton(
                                  indicatorKey: _keyFor(item.tab),
                                  hasMeasuredIndicator: hasMeasuredIndicator,
                                  icon: item.icon,
                                  selectedIcon: item.selectedIcon,
                                  label: item.label,
                                  badge: item.badge,
                                  badgeWidget: item.badgeWidget,
                                  compactBadgeDot: item.compactBadgeDot,
                                  selected: selectedTab == item.tab,
                                  compact: isCompact,
                                  onTap: () => widget.onSelect(item.tab),
                                ),
                                const SizedBox(height: MeridianSpace.xxs),
                              ],
                              if (isCompact)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: MeridianSpace.xs,
                                  ),
                                  child: Center(
                                    child: Container(
                                      width: 24,
                                      height: 1,
                                      color: dividerColor,
                                    ),
                                  ),
                                )
                              else ...[
                                const SizedBox(height: MeridianSpace.md),
                                const _SidebarSectionLabel(label: '系统'),
                                const SizedBox(height: MeridianSpace.xs),
                              ],
                              for (final item in systemItems) ...[
                                _SidebarNavButton(
                                  indicatorKey: _keyFor(item.tab),
                                  hasMeasuredIndicator: hasMeasuredIndicator,
                                  icon: item.icon,
                                  selectedIcon: item.selectedIcon,
                                  label: item.label,
                                  badge: item.badge,
                                  badgeWidget: item.badgeWidget,
                                  compactBadgeDot: item.compactBadgeDot,
                                  selected: selectedTab == item.tab,
                                  compact: isCompact,
                                  onTap: () => widget.onSelect(item.tab),
                                ),
                                const SizedBox(height: MeridianSpace.xxs),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: MeridianSpace.sm),
                  // Bottom Live Telemetry Status Dock
                  RepaintBoundary(
                    child: _SidebarStatusDock(
                      controller: controller,
                      connected: connected,
                      compact: isCompact,
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );

    final Widget floatingPanel = isGlass
        ? MeridianGlassChromePanel(
            radius: MeridianTheme.radiusFloatingRail,
            padding: EdgeInsets.zero,
            showShadow: true,
            child: panelContent,
          )
        : Container(
            decoration: BoxDecoration(
              color: isDark
                  ? colorScheme.surfaceContainerLow
                  : colorScheme.surface,
              borderRadius: railRadius,
              border: Border.all(
                color: colorScheme.outlineVariant.withValues(alpha: 0.72),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  blurRadius: 18,
                  spreadRadius: -4,
                  offset: const Offset(0, 6),
                  color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.07),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: panelContent,
          );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: AnimatedContainer(
        duration: MeridianMotion.duration(context, MeridianMotion.medium1),
        curve: MeridianMotion.emphasizedDecelerate,
        width: targetWidth,
        child: floatingPanel,
      ),
    );
  }
}

/// 折叠态仅显示连接活动微点，监听规则与 [_LiveConnectionCountBadge] 一致。
class _LiveConnectionBadgeDot extends StatefulWidget {
  const _LiveConnectionBadgeDot({required this.telemetry});

  final TelemetryNotifier telemetry;

  @override
  State<_LiveConnectionBadgeDot> createState() =>
      _LiveConnectionBadgeDotState();
}

class _LiveConnectionBadgeDotState extends State<_LiveConnectionBadgeDot> {
  late bool _hasActive;

  @override
  void initState() {
    super.initState();
    _hasActive = widget.telemetry.activeConnectionsCount > 0;
    widget.telemetry.connectionsRevisionListenable.addListener(_onTelemetry);
  }

  @override
  void didUpdateWidget(covariant _LiveConnectionBadgeDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.telemetry != widget.telemetry) {
      oldWidget.telemetry.connectionsRevisionListenable.removeListener(
        _onTelemetry,
      );
      _hasActive = widget.telemetry.activeConnectionsCount > 0;
      widget.telemetry.connectionsRevisionListenable.addListener(_onTelemetry);
    }
  }

  void _onTelemetry() {
    final next = widget.telemetry.activeConnectionsCount > 0;
    if (next != _hasActive && mounted) {
      setState(() => _hasActive = next);
    }
  }

  @override
  void dispose() {
    widget.telemetry.connectionsRevisionListenable.removeListener(_onTelemetry);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasActive) return const SizedBox.shrink();
    return const _CompactBadgeDot();
  }
}

class _CompactBadgeDot extends StatelessWidget {
  const _CompactBadgeDot();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: 6.5,
      height: 6.5,
      decoration: BoxDecoration(
        color: colorScheme.primary,
        shape: BoxShape.circle,
      ),
    );
  }
}

/// 仅监听连接数量变化，避免每秒流量采样重建整个监控导航组。
class _LiveConnectionCountBadge extends StatefulWidget {
  const _LiveConnectionCountBadge({
    required this.telemetry,
    required this.selected,
  });

  final TelemetryNotifier telemetry;
  final bool selected;

  @override
  State<_LiveConnectionCountBadge> createState() =>
      _LiveConnectionCountBadgeState();
}

class _LiveConnectionCountBadgeState extends State<_LiveConnectionCountBadge> {
  late int _count;

  @override
  void initState() {
    super.initState();
    _count = widget.telemetry.activeConnectionsCount;
    widget.telemetry.connectionsRevisionListenable.addListener(_onTelemetry);
  }

  @override
  void didUpdateWidget(covariant _LiveConnectionCountBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.telemetry != widget.telemetry) {
      oldWidget.telemetry.connectionsRevisionListenable.removeListener(
        _onTelemetry,
      );
      _count = widget.telemetry.activeConnectionsCount;
      widget.telemetry.connectionsRevisionListenable.addListener(_onTelemetry);
    }
  }

  void _onTelemetry() {
    final next = widget.telemetry.activeConnectionsCount;
    if (next != _count && mounted) {
      setState(() => _count = next);
    }
  }

  @override
  void dispose() {
    widget.telemetry.connectionsRevisionListenable.removeListener(_onTelemetry);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_count <= 0) return const SizedBox.shrink();
    return _NavBadgePill(text: '$_count', selected: widget.selected);
  }
}

class _NavBadgePill extends StatelessWidget {
  const _NavBadgePill({required this.text, required this.selected});

  final String text;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: MeridianSpace.xs,
        vertical: MeridianSpace.xxs,
      ),
      decoration: ShapeDecoration(
        color: selected
            ? colorScheme.primary.withValues(alpha: 0.14)
            : colorScheme.surfaceContainerHighest,
        shape: const RoundedRectangleBorder(borderRadius: MeridianRadius.rSm),
      ),
      child: Text(
        text,
        style: MeridianTheme.tabular(
          size: MeridianType.label,
          weight: selected ? FontWeight.w700 : FontWeight.w600,
          color: selected
              ? colorScheme.onSecondaryContainer
              : colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// 侧边栏底部的运行状态坞：状态与端口跟随 AppController，速率读数单独监听
/// 遥测 Notifier 且仅在上下行速率变动时重建。
///
/// 在 Liquid Glass 模式下使用轻量半透明渐变内嵌容器配合 [MeridianSpecularRim]
/// 镜面边缘，绝不嵌套第二层 [MeridianGlassSurface] / [BackdropFilter]，
/// 确保悬浮侧边栏只消耗一次背景拷贝。
class _SidebarStatusDock extends StatelessWidget {
  const _SidebarStatusDock({
    required this.controller,
    required this.connected,
    this.compact = false,
  });

  final AppController controller;
  final bool connected;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final mc = context.mc;
    final dockAccent = connected ? mc.signalUp : colorScheme.primary;

    final decoration = isGlass
        ? BoxDecoration(
            borderRadius: MeridianRadius.rMd,
            gradient: isDark
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.white.withValues(alpha: connected ? 0.16 : 0.13),
                      dockAccent.withValues(alpha: connected ? 0.10 : 0.06),
                      Colors.white.withValues(alpha: 0.04),
                    ],
                    stops: const [0.0, 0.55, 1.0],
                  )
                : LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.white.withValues(alpha: 0.72),
                      dockAccent.withValues(alpha: connected ? 0.12 : 0.07),
                      Colors.white.withValues(alpha: 0.42),
                    ],
                    stops: const [0.0, 0.58, 1.0],
                  ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.06),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          )
        : BoxDecoration(
            color: isDark
                ? colorScheme.surfaceContainer
                : colorScheme.surfaceContainerLow,
            borderRadius: MeridianRadius.rMd,
            border: Border.all(
              color: colorScheme.outlineVariant.withValues(alpha: 0.72),
            ),
          );

    final statusDotShadows = isGlass && connected
        ? [
            BoxShadow(
              color: mc.signalUp.withValues(alpha: 0.55),
              blurRadius: 8,
              spreadRadius: 1,
            ),
          ]
        : null;

    Widget wrapGlassRim(Widget card) {
      if (!isGlass) return card;
      return MeridianSpecularRim(
        radius: MeridianRadius.md,
        dark: isDark,
        highlighted: connected,
        accent: dockAccent,
        child: card,
      );
    }

    if (compact) {
      return Tooltip(
        message:
            '${controller.lifecycleState.label} · :${controller.effectiveMixedPort}',
        child: wrapGlassRim(
          Container(
            padding: const EdgeInsets.symmetric(vertical: MeridianSpace.sm),
            decoration: decoration,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: MeridianMotion.duration(
                    context,
                    MeridianMotion.medium1,
                  ),
                  curve: MeridianMotion.standard,
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: connected ? mc.signalUp : mc.inkMuted,
                    shape: BoxShape.circle,
                    boxShadow: statusDotShadows,
                  ),
                ),
                const SizedBox(height: MeridianSpace.xs),
                Icon(
                  Icons.speed_rounded,
                  size: MeridianIconSize.sm,
                  color: connected ? mc.accent : colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      );
    }

    final portText = Text(
      ': ${controller.effectiveMixedPort}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: isGlass
          ? MeridianTheme.tabular(
              size: MeridianType.label,
              weight: FontWeight.w600,
              color: isDark
                  ? Colors.white.withValues(alpha: 0.86)
                  : colorScheme.onSurface.withValues(alpha: 0.82),
            )
          : MeridianTheme.tabular(
              size: MeridianType.label,
              color: colorScheme.onSurfaceVariant,
            ),
    );

    final Widget portBadge = isGlass
        ? Container(
            padding: const EdgeInsets.symmetric(
              horizontal: MeridianSpace.xs,
              vertical: MeridianSpace.xxs,
            ),
            decoration: ShapeDecoration(
              shape: RoundedRectangleBorder(
                borderRadius: MeridianRadius.rSm,
                side: BorderSide(
                  color: Colors.white.withValues(alpha: isDark ? 0.18 : 0.68),
                  width: 0.75,
                ),
              ),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withValues(alpha: isDark ? 0.14 : 0.68),
                  Colors.white.withValues(alpha: isDark ? 0.05 : 0.34),
                ],
              ),
            ),
            child: portText,
          )
        : portText;

    return wrapGlassRim(
      Container(
        padding: MeridianSpace.allSm,
        decoration: decoration,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AnimatedContainer(
                  duration: MeridianMotion.duration(
                    context,
                    MeridianMotion.medium1,
                  ),
                  curve: MeridianMotion.standard,
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: connected ? mc.signalUp : mc.inkMuted,
                    shape: BoxShape.circle,
                    boxShadow: statusDotShadows,
                  ),
                ),
                const SizedBox(width: MeridianSpace.xs),
                Expanded(
                  child: Text(
                    controller.lifecycleState.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: MeridianType.label,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: MeridianSpace.xxs),
                Flexible(flex: 0, child: portBadge),
              ],
            ),
            const SizedBox(height: MeridianSpace.xs),
            Divider(
              height: 1,
              color: isGlass
                  ? (isDark
                        ? Colors.white.withValues(alpha: 0.12)
                        : Colors.black.withValues(alpha: 0.08))
                  : colorScheme.outlineVariant,
            ),
            const SizedBox(height: MeridianSpace.xs),
            RepaintBoundary(
              child: _SidebarThroughputRow(telemetry: controller.telemetry),
            ),
          ],
        ),
      ),
    );
  }
}

class _SidebarThroughputRow extends StatefulWidget {
  const _SidebarThroughputRow({required this.telemetry});

  final TelemetryNotifier telemetry;

  @override
  State<_SidebarThroughputRow> createState() => _SidebarThroughputRowState();
}

class _SidebarThroughputRowState extends State<_SidebarThroughputRow> {
  late int _downBps;
  late int _upBps;

  @override
  void initState() {
    super.initState();
    _downBps = widget.telemetry.currentDownBps;
    _upBps = widget.telemetry.currentUpBps;
    widget.telemetry.trafficTickListenable.addListener(_onTelemetry);
  }

  @override
  void didUpdateWidget(covariant _SidebarThroughputRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.telemetry != widget.telemetry) {
      oldWidget.telemetry.trafficTickListenable.removeListener(_onTelemetry);
      _downBps = widget.telemetry.currentDownBps;
      _upBps = widget.telemetry.currentUpBps;
      widget.telemetry.trafficTickListenable.addListener(_onTelemetry);
    }
  }

  void _onTelemetry() {
    final nextDown = widget.telemetry.currentDownBps;
    final nextUp = widget.telemetry.currentUpBps;
    if ((nextDown != _downBps || nextUp != _upBps) && mounted) {
      setState(() {
        _downBps = nextDown;
        _upBps = nextUp;
      });
    }
  }

  @override
  void dispose() {
    widget.telemetry.trafficTickListenable.removeListener(_onTelemetry);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.south_rounded,
                size: MeridianIconSize.xs,
                color: mc.accent,
              ),
              const SizedBox(width: MeridianSpace.xxs),
              Text(
                formatBytes(_downBps, perSecond: true),
                style: MeridianTheme.mono(
                  size: MeridianType.caption,
                  weight: FontWeight.w600,
                  color: mc.accent,
                ),
              ),
            ],
          ),
          const SizedBox(width: MeridianSpace.sm),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.north_rounded,
                size: MeridianIconSize.xs,
                color: mc.signalUp,
              ),
              const SizedBox(width: MeridianSpace.xxs),
              Text(
                formatBytes(_upBps, perSecond: true),
                style: MeridianTheme.mono(
                  size: MeridianType.caption,
                  weight: FontWeight.w600,
                  color: mc.signalUp,
                ),
              ),
            ],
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
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: MeridianSpace.sm),
      child: Text(
        label,
        style: TextStyle(
          fontSize: MeridianType.label,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
          color: colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
        ),
      ),
    );
  }
}

class _SidebarNavButton extends StatefulWidget {
  const _SidebarNavButton({
    this.indicatorKey,
    this.hasMeasuredIndicator = false,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.selectedIcon,
    this.badge,
    this.badgeWidget,
    this.compactBadgeDot,
    this.compact = false,
  });

  final GlobalKey? indicatorKey;
  final bool hasMeasuredIndicator;
  final IconData icon;
  final IconData? selectedIcon;
  final String label;
  final String? badge;
  final Widget? badgeWidget;
  final Widget? compactBadgeDot;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  State<_SidebarNavButton> createState() => _SidebarNavButtonState();
}

class _SidebarNavButtonState extends State<_SidebarNavButton> {
  bool _pressed = false;

  bool get _hasPositiveBadge {
    final badge = widget.badge;
    if (badge == null) return false;
    final parsed = int.tryParse(badge);
    return parsed != null ? parsed > 0 : badge.isNotEmpty;
  }

  void _setPressed(bool value) {
    if (_pressed != value && mounted) {
      setState(() => _pressed = value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final mc = context.mc;
    final selected = widget.selected;
    final ink = selected
        ? (isGlass ? colorScheme.primary : colorScheme.onSecondaryContainer)
        : colorScheme.onSurfaceVariant;
    final showFallbackBg = selected && !widget.hasMeasuredIndicator;
    final selectedBg = isGlass
        ? mc.onOcean.withValues(alpha: isDark ? .13 : .64)
        : colorScheme.secondaryContainer;
    final selectedBorderSide = (showFallbackBg && isGlass)
        ? BorderSide(
            color: mc.onOcean.withValues(alpha: isDark ? .24 : .82),
            width: 1,
          )
        : BorderSide.none;
    final hoverColor = isGlass
        ? Colors.white.withValues(alpha: isDark ? 0.08 : 0.34)
        : mc.surfaceHover;
    final duration = MeridianMotion.duration(context, MeridianMotion.short2);
    final pressDuration = MeridianMotion.duration(
      context,
      MeridianMotion.short1,
    );

    if (widget.compact) {
      final Widget iconWidget = Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedScale(
            scale: (isGlass && selected) ? 1.06 : 1.0,
            duration: duration,
            curve: MeridianMotion.liquidGlide,
            child: Icon(
              selected ? (widget.selectedIcon ?? widget.icon) : widget.icon,
              size: 20,
              color: ink,
            ),
          ),
          if (widget.compactBadgeDot != null)
            Positioned(top: -2, right: -3, child: widget.compactBadgeDot!)
          else if (_hasPositiveBadge)
            const Positioned(top: -2, right: -3, child: _CompactBadgeDot()),
        ],
      );

      return Semantics(
        selected: selected,
        button: true,
        label: widget.label,
        child: Tooltip(
          message: widget.label,
          child: Center(
            child: AnimatedContainer(
              key: widget.indicatorKey,
              duration: duration,
              curve: MeridianMotion.standard,
              width: 44,
              height: 40,
              decoration: ShapeDecoration(
                color: showFallbackBg ? selectedBg : Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: MeridianRadius.rMd,
                  side: selectedBorderSide,
                ),
              ),
              child: AnimatedScale(
                scale: _pressed ? 0.97 : 1.0,
                duration: pressDuration,
                curve: MeridianMotion.standard,
                child: Material(
                  color: Colors.transparent,
                  shape: const RoundedRectangleBorder(
                    borderRadius: MeridianRadius.rMd,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: widget.onTap,
                    onHighlightChanged: _setPressed,
                    hoverColor: hoverColor,
                    customBorder: const RoundedRectangleBorder(
                      borderRadius: MeridianRadius.rMd,
                    ),
                    child: Center(child: iconWidget),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Semantics(
      selected: selected,
      button: true,
      child: AnimatedContainer(
        key: widget.indicatorKey,
        duration: duration,
        curve: MeridianMotion.standard,
        decoration: ShapeDecoration(
          color: showFallbackBg ? selectedBg : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: MeridianRadius.rMd,
            side: selectedBorderSide,
          ),
        ),
        child: AnimatedScale(
          scale: _pressed ? 0.97 : 1.0,
          duration: pressDuration,
          curve: MeridianMotion.standard,
          child: Material(
            color: Colors.transparent,
            shape: const RoundedRectangleBorder(
              borderRadius: MeridianRadius.rMd,
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onTap,
              onHighlightChanged: _setPressed,
              hoverColor: hoverColor,
              customBorder: const RoundedRectangleBorder(
                borderRadius: MeridianRadius.rMd,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: MeridianSpace.sm,
                  vertical: MeridianSpace.xs,
                ),
                child: Row(
                  children: [
                    AnimatedScale(
                      scale: (isGlass && selected) ? 1.06 : 1.0,
                      duration: duration,
                      curve: MeridianMotion.liquidGlide,
                      child: Icon(
                        selected
                            ? (widget.selectedIcon ?? widget.icon)
                            : widget.icon,
                        size: MeridianIconSize.md,
                        color: ink,
                      ),
                    ),
                    const SizedBox(width: MeridianSpace.sm),
                    Expanded(
                      child: AnimatedDefaultTextStyle(
                        duration: duration,
                        curve: MeridianMotion.standard,
                        // 必须继承主题字体：裸 TextStyle 会丢掉 MeridianSans，
                        // Windows 会回退到系统混合字体，导致汉字粗细、清晰度不一。
                        style:
                            (Theme.of(context).textTheme.bodyMedium ??
                                    DefaultTextStyle.of(context).style)
                                .copyWith(
                                  fontSize: MeridianType.body,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w400,
                                  color: ink,
                                ),
                        child: Text(
                          widget.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    if (widget.badgeWidget != null)
                      widget.badgeWidget!
                    else if (widget.badge != null)
                      _NavBadgePill(text: widget.badge!, selected: selected),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
