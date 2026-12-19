import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/models/telemetry_snapshot.dart';
import '../../state/app_controller.dart';
import '../../state/telemetry_notifier.dart';
import '../screens/connections_screen.dart';
import '../screens/dashboard_screen.dart';
import '../screens/dns_query_screen.dart';
import '../screens/kernel_configs_screen.dart';
import '../screens/logs_screen.dart';
import '../screens/mobile_config_hub_screen.dart';
import '../screens/nodes_screen.dart';
import '../screens/profiles_screen.dart';
import '../screens/routing_screen.dart';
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
  connections('实时连接'),
  logs('内核日志'),
  dnsQuery('DNS 查询'),
  routing('路由与 DNS'),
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
  bool _sidebarCollapsed = false;

  bool get _isDesktop => MediaQuery.sizeOf(context).width >= 820;

  void _toggleSidebarCollapsed() {
    setState(() => _sidebarCollapsed = !_sidebarCollapsed);
  }

  /// 统一入口：桌面切侧边栏，移动端主 Tab 直接切换，二级页面压栈。
  ///
  /// 移动端没有侧边栏，把日志 / DNS / 路由 / 设置压成带返回键的普通路由，
  /// 避免出现旧版「越界索引回退到控制台」的问题。
  void _openTab(MeridianTab tab) {
    if (_isDesktop || _mobilePrimaryTabs.contains(tab)) {
      if (_selectedTab != tab) {
        setState(() {
          _visitedTabs.add(tab);
          _selectedTab = tab;
        });
      }
      return;
    }
    _pushTabPage(tab);
  }

  void _pushTabPage(MeridianTab tab) {
    final mc = context.mc;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final backdrop = context.glassBackdrop;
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
                  fontSize: 16,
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
    );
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
        onOpenConnections: () => _openTab(MeridianTab.connections),
        onOpenDns: () => _openTab(MeridianTab.dnsQuery),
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
                      _DesktopSidebar(
                        controller: ctrl,
                        selectedTab: _selectedTab,
                        collapsed: _sidebarCollapsed,
                        onSelect: _openTab,
                        onToggleCollapse: _toggleSidebarCollapsed,
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(0, 4, 12, 12),
                          child: ClipRRect(
                            borderRadius: stageRadius,
                            child: Container(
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
                                    const SizedBox(height: 10),
                                  Expanded(
                                    child: _TabStage(
                                      controller: ctrl,
                                      activeTab: _selectedTab,
                                      visitedTabs: _visitedTabs,
                                      alignTopCenter: true,
                                      pageBuilder: (tab) => _pageFor(tab),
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
            child: isGlass
                ? Stack(
                    children: [
                      Positioned.fill(
                        child: MeridianGlassBackground(
                          backdrop: context.glassBackdrop,
                          dark: isDark,
                        ),
                      ),
                      shellColumn,
                    ],
                  )
                : ColoredBox(color: windowFrameBg, child: shellColumn),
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
            titleSpacing: 14,
            // 360dp 窄屏下「品牌名 + 状态胶囊」会撑破 AppBar title，
            // 因此两者都可收缩，状态胶囊在极窄时省略文字。
            title: Row(
              children: [
                const MeridianBrandMark(size: 30),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Meridian',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 19,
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
                          ? Icons.light_mode_outlined
                          : Icons.dark_mode_outlined,
                      key: ValueKey<bool>(darkMode),
                      size: 21,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
            ],
          ),
          body: _TabStage(
            controller: ctrl,
            activeTab: _selectedTab,
            visitedTabs: _visitedTabs,
            pageBuilder: (tab) => _pageFor(tab),
          ),
          bottomNavigationBar: isGlass
              ? _MobileGlassNavBar(
                  selectedIndex: selectedIndex,
                  onSelected: (idx) => _openTab(_mobilePrimaryTabs[idx]),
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
                        icon: Icon(Icons.grid_view_outlined),
                        selectedIcon: Icon(Icons.grid_view_rounded),
                        label: '控制台',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.hub_outlined),
                        selectedIcon: Icon(Icons.hub_rounded),
                        label: '策略组',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.layers_outlined),
                        selectedIcon: Icon(Icons.layers_rounded),
                        label: '配置',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.widgets_outlined),
                        selectedIcon: Icon(Icons.widgets_rounded),
                        label: '工具',
                      ),
                    ],
                  ),
                ),
        );

        if (isGlass) {
          return MeridianGlassBackground(
            backdrop: context.glassBackdrop,
            dark: isDark,
            child: mobileScaffold,
          );
        }
        return mobileScaffold;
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
  _MobileNavSpec(Icons.grid_view_outlined, Icons.grid_view_rounded, '控制台'),
  _MobileNavSpec(Icons.hub_outlined, Icons.hub_rounded, '策略组'),
  _MobileNavSpec(Icons.layers_outlined, Icons.layers_rounded, '配置'),
  _MobileNavSpec(Icons.widgets_outlined, Icons.widgets_rounded, '工具'),
];

/// Liquid Glass 移动端悬浮圆角玻璃底栏：单个 [MeridianGlassChromePanel]
/// 内承载 4 个主页签，选中项使用半透明发光胶囊指示器（有限时长动画，无无限动画）。
class _MobileGlassNavBar extends StatelessWidget {
  const _MobileGlassNavBar({
    required this.selectedIndex,
    required this.onSelected,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mc = context.mc;
    final count = _mobileNavSpecs.length;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: MeridianGlassChromePanel(
          radius: 34,
          padding: const EdgeInsets.all(5),
          child: Stack(
            children: [
              Positioned.fill(
                child: AnimatedAlign(
                  alignment: AlignmentDirectional(
                    2 * selectedIndex / (count - 1) - 1,
                    0,
                  ),
                  duration: MeridianMotion.duration(
                    context,
                    MeridianMotion.medium1,
                  ),
                  curve: MeridianMotion.emphasizedDecelerate,
                  child: FractionallySizedBox(
                    widthFactor: 1 / count,
                    heightFactor: 1,
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        shape: StadiumBorder(
                          side: BorderSide(
                            color: mc.onOcean.withValues(
                              alpha: dark ? .24 : .86,
                            ),
                          ),
                        ),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            mc.onOcean.withValues(alpha: dark ? .18 : .82),
                            mc.accent.withValues(alpha: dark ? .22 : .13),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < _mobileNavSpecs.length; i++)
                    Expanded(
                      child: _MobileGlassNavItem(
                        spec: _mobileNavSpecs[i],
                        selected: i == selectedIndex,
                        onTap: () => onSelected(i),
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

class _MobileGlassNavItem extends StatelessWidget {
  const _MobileGlassNavItem({
    required this.spec,
    required this.selected,
    required this.onTap,
  });

  final _MobileNavSpec spec;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final fg = selected ? mc.accent : mc.inkSecondary;

    return Semantics(
      button: true,
      selected: selected,
      label: spec.label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 5),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                selected ? spec.selectedIcon : spec.icon,
                size: 22,
                color: fg,
              ),
              const SizedBox(height: 3),
              Text(
                spec.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.1,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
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
  late final CurvedAnimation _transitionCurve;

  @override
  void initState() {
    super.initState();
    _transitionController = AnimationController(
      vsync: this,
      duration: MeridianMotion.medium1,
      value: 1.0,
    );
    _transitionCurve = CurvedAnimation(
      parent: _transitionController,
      curve: MeridianMotion.emphasizedDecelerate,
    );
  }

  @override
  void didUpdateWidget(covariant _TabStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeTab != widget.activeTab) {
      final duration = MeridianMotion.duration(context, MeridianMotion.medium1);
      if (duration == Duration.zero) {
        _transitionController.value = 1.0;
      } else {
        _transitionController.duration = duration;
        _transitionController.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _transitionCurve.dispose();
    _transitionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final tab in MeridianTab.values)
          if (widget.visitedTabs.contains(tab) || tab == widget.activeTab)
            _buildTabSlot(tab),
      ],
    );
  }

  Widget _buildTabSlot(MeridianTab tab) {
    final isActive = tab == widget.activeTab;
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
    } else if (context.isLiquidGlass && tab != MeridianTab.dashboard) {
      // 控制台在滚动内容末尾留白；其余页的固定工具和操作按钮需避开悬浮栏。
      content = SafeArea(top: false, left: false, right: false, child: content);
    }

    return Offstage(
      key: ValueKey<MeridianTab>(tab),
      offstage: !isActive,
      child: TickerMode(
        enabled: isActive,
        child: _TabTransitionShell(
          animation: isActive
              ? _transitionCurve
              : const AlwaysStoppedAnimation<double>(1.0),
          child: content,
        ),
      ),
    );
  }
}

/// 保持活跃态与离屏态的元素树结构完全一致，防止切换 Tab 时丢失子树状态。
class _TabTransitionShell extends StatelessWidget {
  const _TabTransitionShell({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final t = animation.value.clamp(0.0, 1.0);
        final scale = 0.985 + 0.015 * t;
        final dy = 6.0 * (1.0 - t);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, dy),
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.center,
              child: child,
            ),
          ),
        );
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

class _DesktopSidebar extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final expandedWidth = MediaQuery.sizeOf(context).width >= 1200
        ? 216.0
        : 198.0;
    final targetWidth = collapsed ? 70.0 : expandedWidth;
    final railRadius = BorderRadius.circular(MeridianTheme.radiusFloatingRail);

    final panelContent = LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = collapsed || constraints.maxWidth < 132;
        final dividerColor = isGlass
            ? Colors.white.withValues(alpha: isDark ? 0.14 : 0.42)
            : colorScheme.outlineVariant.withValues(alpha: 0.55);

        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isCompact ? 8 : 10,
            vertical: 10,
          ),
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final connected = controller.isConnected;

              final monitorItems = <_NavItemSpec>[
                const _NavItemSpec(
                  tab: MeridianTab.dashboard,
                  icon: Icons.grid_view_outlined,
                  selectedIcon: Icons.grid_view_rounded,
                  label: '控制台',
                ),
                _NavItemSpec(
                  tab: MeridianTab.nodes,
                  icon: Icons.account_tree_outlined,
                  selectedIcon: Icons.account_tree_rounded,
                  label: '策略组',
                  badge: '${controller.displayGroups.length}',
                ),
                _NavItemSpec(
                  tab: MeridianTab.connections,
                  icon: Icons.swap_vert_rounded,
                  selectedIcon: Icons.swap_vert_rounded,
                  label: '实时连接',
                  badgeWidget: _LiveConnectionCountBadge(
                    telemetry: controller.telemetry,
                    selected: selectedTab == MeridianTab.connections,
                  ),
                  compactBadgeDot: _LiveConnectionBadgeDot(
                    telemetry: controller.telemetry,
                  ),
                ),
                const _NavItemSpec(
                  tab: MeridianTab.logs,
                  icon: Icons.terminal_rounded,
                  selectedIcon: Icons.terminal_rounded,
                  label: '内核日志',
                ),
                const _NavItemSpec(
                  tab: MeridianTab.dnsQuery,
                  icon: Icons.travel_explore_outlined,
                  selectedIcon: Icons.travel_explore_rounded,
                  label: 'DNS 查询',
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
                  icon: Icons.layers_outlined,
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
                const _NavItemSpec(
                  tab: MeridianTab.templateDeploy,
                  icon: Icons.cloud_upload_outlined,
                  selectedIcon: Icons.cloud_upload_rounded,
                  label: '模板与部署',
                ),
                const _NavItemSpec(
                  tab: MeridianTab.substore,
                  icon: Icons.dns_outlined,
                  selectedIcon: Icons.dns_rounded,
                  label: 'Sub-Store',
                ),
              ];

              const systemItems = <_NavItemSpec>[
                _NavItemSpec(
                  tab: MeridianTab.settings,
                  icon: Icons.settings_outlined,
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
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Center(
                        child: IconButton(
                          tooltip: '展开侧边栏',
                          onPressed: onToggleCollapse,
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints.tightFor(
                            width: 36,
                            height: 34,
                          ),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.keyboard_double_arrow_right_rounded,
                            size: 18,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 2, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '导航',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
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
                            onPressed: onToggleCollapse,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints.tightFor(
                              width: 32,
                              height: 32,
                            ),
                            padding: EdgeInsets.zero,
                            icon: Icon(
                              Icons.keyboard_double_arrow_left_rounded,
                              size: 18,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!isCompact) ...[
                            const _SidebarSectionLabel(label: '运行监控'),
                            const SizedBox(height: 6),
                          ],
                          for (final item in monitorItems) ...[
                            _SidebarNavButton(
                              icon: item.icon,
                              selectedIcon: item.selectedIcon,
                              label: item.label,
                              badge: item.badge,
                              badgeWidget: item.badgeWidget,
                              compactBadgeDot: item.compactBadgeDot,
                              selected: selectedTab == item.tab,
                              compact: isCompact,
                              onTap: () => onSelect(item.tab),
                            ),
                            const SizedBox(height: 3),
                          ],
                          if (isCompact)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Center(
                                child: Container(
                                  width: 24,
                                  height: 1,
                                  color: dividerColor,
                                ),
                              ),
                            )
                          else ...[
                            const SizedBox(height: 18),
                            const _SidebarSectionLabel(label: '配置与工具'),
                            const SizedBox(height: 6),
                          ],
                          for (final item in configItems) ...[
                            _SidebarNavButton(
                              icon: item.icon,
                              selectedIcon: item.selectedIcon,
                              label: item.label,
                              badge: item.badge,
                              badgeWidget: item.badgeWidget,
                              compactBadgeDot: item.compactBadgeDot,
                              selected: selectedTab == item.tab,
                              compact: isCompact,
                              onTap: () => onSelect(item.tab),
                            ),
                            const SizedBox(height: 3),
                          ],
                          if (isCompact)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Center(
                                child: Container(
                                  width: 24,
                                  height: 1,
                                  color: dividerColor,
                                ),
                              ),
                            )
                          else ...[
                            const SizedBox(height: 18),
                            const _SidebarSectionLabel(label: '系统'),
                            const SizedBox(height: 6),
                          ],
                          for (final item in systemItems) ...[
                            _SidebarNavButton(
                              icon: item.icon,
                              selectedIcon: item.selectedIcon,
                              label: item.label,
                              badge: item.badge,
                              badgeWidget: item.badgeWidget,
                              compactBadgeDot: item.compactBadgeDot,
                              selected: selectedTab == item.tab,
                              compact: isCompact,
                              onTap: () => onSelect(item.tab),
                            ),
                            const SizedBox(height: 3),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  // Bottom Live Telemetry Status Dock
                  _SidebarStatusDock(
                    controller: controller,
                    connected: connected,
                    compact: isCompact,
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
    widget.telemetry.addListener(_onTelemetry);
  }

  @override
  void didUpdateWidget(covariant _LiveConnectionBadgeDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.telemetry != widget.telemetry) {
      oldWidget.telemetry.removeListener(_onTelemetry);
      _hasActive = widget.telemetry.activeConnectionsCount > 0;
      widget.telemetry.addListener(_onTelemetry);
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
    widget.telemetry.removeListener(_onTelemetry);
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
    widget.telemetry.addListener(_onTelemetry);
  }

  @override
  void didUpdateWidget(covariant _LiveConnectionCountBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.telemetry != widget.telemetry) {
      oldWidget.telemetry.removeListener(_onTelemetry);
      _count = widget.telemetry.activeConnectionsCount;
      widget.telemetry.addListener(_onTelemetry);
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
    widget.telemetry.removeListener(_onTelemetry);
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
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: ShapeDecoration(
        color: selected
            ? colorScheme.primary.withValues(alpha: 0.14)
            : colorScheme.surfaceContainerHighest,
        shape: const StadiumBorder(),
      ),
      child: Text(
        text,
        style: MeridianTheme.tabular(
          size: 11.5,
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
/// 在 Liquid Glass 模式下直接使用轻量半透明内嵌容器，绝不嵌套第二层
/// [MeridianGlassSurface] / [BackdropFilter]，确保悬浮侧边栏只消耗一次背景拷贝。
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

    final decoration = isGlass
        ? BoxDecoration(
            color: Colors.white.withValues(alpha: isDark ? 0.06 : 0.34),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.50),
              width: 1,
            ),
          )
        : BoxDecoration(
            color: isDark
                ? colorScheme.surfaceContainer
                : colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: colorScheme.outlineVariant.withValues(alpha: 0.72),
            ),
          );

    if (compact) {
      return Tooltip(
        message:
            '${controller.lifecycleState.label} · :${controller.effectiveMixedPort}',
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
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
                ),
              ),
              const SizedBox(height: 6),
              Icon(
                Icons.speed_rounded,
                size: 15,
                color: connected ? mc.accent : colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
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
                width: 7.5,
                height: 7.5,
                decoration: BoxDecoration(
                  color: connected ? mc.signalUp : mc.inkMuted,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  controller.lifecycleState.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Flexible(
                flex: 0,
                child: Text(
                  ': ${controller.effectiveMixedPort}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeridianTheme.tabular(
                    size: 12,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Divider(
            height: 1,
            color: isGlass
                ? (isDark
                      ? Colors.white.withValues(alpha: 0.12)
                      : Colors.black.withValues(alpha: 0.08))
                : colorScheme.outlineVariant,
          ),
          const SizedBox(height: 9),
          _SidebarThroughputRow(telemetry: controller.telemetry),
        ],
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
    widget.telemetry.addListener(_onTelemetry);
  }

  @override
  void didUpdateWidget(covariant _SidebarThroughputRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.telemetry != widget.telemetry) {
      oldWidget.telemetry.removeListener(_onTelemetry);
      _downBps = widget.telemetry.currentDownBps;
      _upBps = widget.telemetry.currentUpBps;
      widget.telemetry.addListener(_onTelemetry);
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
    widget.telemetry.removeListener(_onTelemetry);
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
              Icon(Icons.south_rounded, size: 12, color: mc.accent),
              const SizedBox(width: 4),
              Text(
                formatBytes(_downBps, perSecond: true),
                style: MeridianTheme.mono(
                  size: 11,
                  weight: FontWeight.w600,
                  color: mc.accent,
                ),
              ),
            ],
          ),
          const SizedBox(width: 14),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.north_rounded, size: 12, color: mc.signalUp),
              const SizedBox(width: 4),
              Text(
                formatBytes(_upBps, perSecond: true),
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
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
          color: colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
        ),
      ),
    );
  }
}

class _SidebarNavButton extends StatelessWidget {
  const _SidebarNavButton({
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

  final IconData icon;
  final IconData? selectedIcon;
  final String label;
  final String? badge;
  final Widget? badgeWidget;
  final Widget? compactBadgeDot;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  bool get _hasPositiveBadge {
    if (badge == null) return false;
    final parsed = int.tryParse(badge!);
    return parsed != null ? parsed > 0 : badge!.isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final mc = context.mc;
    final ink = selected
        ? (isGlass ? colorScheme.primary : colorScheme.onSecondaryContainer)
        : colorScheme.onSurfaceVariant;
    final selectedBg = isGlass
        ? mc.onOcean.withValues(alpha: isDark ? .13 : .64)
        : colorScheme.secondaryContainer;
    final selectedBorderSide = (selected && isGlass)
        ? BorderSide(
            color: mc.onOcean.withValues(alpha: isDark ? .24 : .82),
            width: 1,
          )
        : BorderSide.none;
    final duration = MeridianMotion.duration(context, MeridianMotion.short2);

    if (compact) {
      final Widget iconWidget = Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(selected ? (selectedIcon ?? icon) : icon, size: 20, color: ink),
          if (compactBadgeDot != null)
            Positioned(top: -2, right: -3, child: compactBadgeDot!)
          else if (_hasPositiveBadge)
            const Positioned(top: -2, right: -3, child: _CompactBadgeDot()),
        ],
      );

      return Semantics(
        selected: selected,
        button: true,
        label: label,
        child: Tooltip(
          message: label,
          child: Center(
            child: AnimatedContainer(
              duration: duration,
              curve: MeridianMotion.standard,
              width: 44,
              height: 40,
              decoration: ShapeDecoration(
                color: selected ? selectedBg : Colors.transparent,
                shape: StadiumBorder(side: selectedBorderSide),
              ),
              child: Material(
                color: Colors.transparent,
                shape: const StadiumBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onTap,
                  hoverColor: mc.surfaceHover,
                  customBorder: const StadiumBorder(),
                  child: Center(child: iconWidget),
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
        duration: duration,
        curve: MeridianMotion.standard,
        decoration: ShapeDecoration(
          color: selected ? selectedBg : Colors.transparent,
          shape: StadiumBorder(side: selectedBorderSide),
        ),
        child: Material(
          color: Colors.transparent,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            hoverColor: mc.surfaceHover,
            customBorder: const StadiumBorder(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    selected ? (selectedIcon ?? icon) : icon,
                    size: 19,
                    color: ink,
                  ),
                  const SizedBox(width: 12),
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
                                fontSize: 13.5,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                                color: ink,
                              ),
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  if (badgeWidget != null)
                    badgeWidget!
                  else if (badge != null)
                    _NavBadgePill(text: badge!, selected: selected),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
