import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassQuality, GlassSwitch;

import '../../core/models/app_settings.dart';
import '../../core/models/dashboard_layout.dart';
import '../../core/models/telemetry_snapshot.dart';
import '../../core/net/outbound_ip_detector.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_glass.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import '../widgets/active_listenable_builder.dart';
import '../widgets/meridian_components.dart';
import '../widgets/strategy_group_avatar.dart';
import '../widgets/traffic_oscilloscope.dart';
import '../widgets/meridian_globe.dart';
import 'routing_screen.dart';

/// 控制台。宽屏并排显示连接控制和遥测，窄屏优先显示当前出口与常用开关。
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.controller,
    required this.onOpenNodes,
    required this.onOpenProfiles,
    this.onOpenConnections,
    this.onOpenDns,
    this.onOpenRouting,
  });

  final AppController controller;
  final VoidCallback onOpenNodes;
  final VoidCallback onOpenProfiles;

  /// 遥测卡片跳转回调：为 null 时卡片保持纯展示（例如测试或精简外壳）。
  final VoidCallback? onOpenConnections;
  final VoidCallback? onOpenDns;

  /// 移动端「分应用代理」快捷入口。为 null 时自行压栈打开路由页，
  /// 兼容现有调用方与测试。
  final VoidCallback? onOpenRouting;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  bool _editMode = false;

  void _enterEditMode() {
    if (_editMode) return;
    HapticFeedback.mediumImpact();
    setState(() => _editMode = true);
  }

  Widget _wrapLongPressToEdit(Widget child) {
    if (_editMode) return child;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: _enterEditMode,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return _ActiveDashboardListener(
      controller: widget.controller,
      builder: (context) => _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final controller = widget.controller;
    final size = MediaQuery.sizeOf(context);
    final shortDesktop = size.width >= 820 && size.height < 850;
    final padding = MeridianTheme.pagePadding(context);
    final glass = context.isLiquidGlass;
    final mc = context.mc;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SingleChildScrollView(
      padding: shortDesktop
          ? padding.copyWith(top: 14, bottom: 12)
          : glass && size.width < 820
          ? padding.copyWith(
              bottom: padding.bottom + MediaQuery.paddingOf(context).bottom,
            )
          : padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _DashboardAlertBannerSlot(
            message: controller.errorBanner ?? controller.infoBanner,
            isError: controller.errorBanner != null,
            onDismiss: controller.clearBanners,
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              final wide =
                  width >= 960 &&
                  MediaQuery.sizeOf(context).width >= 820 &&
                  scale <= 1.05;
              final medium = !wide && width >= 680;
              final compactHeader = width < 480;
              final gap = width < 600 || shortDesktop ? 12.0 : 14.0;
              final useCustomGrid =
                  _editMode || controller.hasCustomDashboardLayout;
              final controls = _ControlBentoCluster(
                controller: controller,
                onOpenRouting: widget.onOpenRouting,
                tileGap: gap,
                expandToFill: wide && !useCustomGrid,
                tight: shortDesktop && wide,
              );
              final traffic = RepaintBoundary(
                child: ActiveListenableBuilder(
                  listenable: controller.telemetry.trafficTickListenable,
                  builder: (context, _) => TrafficOscilloscope(
                    samples: controller.trafficHistory,
                    revision: controller.telemetry.trafficRevision,
                    currentDownBps: controller.currentDownBps,
                    currentUpBps: controller.currentUpBps,
                    totalDownBytes: controller.sessionDownloadBytes,
                    totalUpBytes: controller.sessionUploadBytes,
                    activeConnectionsCount: controller.activeConnectionsCount,
                    compact: shortDesktop,
                  ),
                ),
              );
              final outlet = _CurrentOutboundBar(
                controller: controller,
                onTap: widget.onOpenNodes,
              );
              final ip = _OutboundIpCard(controller: controller);
              final metrics = _TelemetryMatrix(
                controller: controller,
                gap: gap,
                shortHeight: shortDesktop,
                onOpenConnections: widget.onOpenConnections,
                onOpenDns: widget.onOpenDns,
              );
              final hero = _TrafficHeroCard(controller: controller);
              final heroRowHeight =
                  (shortDesktop
                      ? 246.0
                      : (AppSettings.isMobileHost ? 296.0 : 288.0)) *
                  scale.clamp(1.0, 1.2);
              final customHeroHeight =
                  ((shortDesktop ? 226.0 : 248.0) * scale.clamp(1.0, 1.12))
                      .clamp(220.0, 280.0);
              final actionShape = glass ? const StadiumBorder() : null;
              final actionBorder = BorderSide(
                color: glass
                    ? mc.onOcean.withValues(alpha: dark ? .18 : .8)
                    : mc.border,
              );
              final resetButton = _editMode && controller.hasCustomDashboardLayout
                  ? (compactHeader
                        ? IconButton(
                            key: const ValueKey('dashboard-reset-tiles'),
                            tooltip: '恢复默认',
                            onPressed: controller.resetDashboardTiles,
                            icon: const Icon(Icons.restart_alt_rounded, size: 18),
                            color: mc.inkSecondary,
                            visualDensity: VisualDensity.compact,
                          )
                        : TextButton.icon(
                            key: const ValueKey('dashboard-reset-tiles'),
                            onPressed: controller.resetDashboardTiles,
                            icon: const Icon(Icons.restart_alt_rounded, size: 17),
                            label: const Text('恢复默认'),
                            style: TextButton.styleFrom(
                              foregroundColor: mc.inkSecondary,
                              backgroundColor: glass
                                  ? mc.surface.withValues(alpha: .68)
                                  : mc.surface,
                              shape: actionShape,
                              side: actionBorder,
                              minimumSize: const Size(0, 40),
                            ),
                          ))
                  : null;
              final doneButton = _editMode
                  ? (compactHeader
                        ? IconButton(
                            key: const ValueKey('dashboard-edit-done'),
                            tooltip: '完成',
                            onPressed: () => setState(() => _editMode = false),
                            icon: const Icon(Icons.check_rounded, size: 18),
                            color: mc.accent,
                            style: IconButton.styleFrom(
                              backgroundColor: mc.accentSoft,
                              shape: actionShape,
                              side: BorderSide(
                                color: mc.accent.withValues(alpha: 0.4),
                              ),
                              minimumSize: const Size(38, 38),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          )
                        : TextButton.icon(
                            key: const ValueKey('dashboard-edit-done'),
                            onPressed: () => setState(() => _editMode = false),
                            icon: const Icon(Icons.check_rounded, size: 17),
                            label: const Text('完成'),
                            style: TextButton.styleFrom(
                              foregroundColor: mc.accent,
                              backgroundColor: mc.accentSoft,
                              shape: actionShape,
                              side: BorderSide(
                                color: mc.accent.withValues(alpha: 0.4),
                              ),
                              minimumSize: const Size(0, 40),
                            ),
                          ))
                  : null;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      if (MediaQuery.sizeOf(context).width >= 820)
                        const Expanded(child: MeridianPageHeader(title: '控制台'))
                      else
                        Text(
                          '当前配置',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: context.mc.inkSecondary,
                          ),
                        ),
                      if (resetButton != null) ...[
                        const SizedBox(width: 6),
                        resetButton,
                      ],
                      if (doneButton != null) ...[
                        const SizedBox(width: 6),
                        doneButton,
                      ],
                      const SizedBox(width: 6),
                      Flexible(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: widget.onOpenProfiles,
                            icon: const Icon(Icons.layers_outlined, size: 18),
                            label: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    controller.activeProfile?.name ?? '选择配置',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                const Icon(Icons.expand_more_rounded, size: 17),
                              ],
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: glass
                                  ? mc.inkPrimary
                                  : mc.inkSecondary,
                              backgroundColor: glass
                                  ? mc.surface.withValues(alpha: .68)
                                  : mc.surface,
                              shape: actionShape,
                              side: actionBorder,
                              minimumSize: const Size(0, 40),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: gap),
                  if (useCustomGrid)
                    _CustomizableBentoGrid(
                      tiles: controller.dashboardTiles,
                      editMode: _editMode,
                      wide: wide,
                      medium: medium,
                      gap: gap,
                      builders: <DashboardTileId, Widget>{
                        DashboardTileId.hero: SizedBox(
                          height: customHeroHeight,
                          child: hero,
                        ),
                        DashboardTileId.controls: controls,
                        DashboardTileId.traffic: traffic,
                        DashboardTileId.outlet: outlet,
                        DashboardTileId.ip: ip,
                        DashboardTileId.metrics: metrics,
                      },
                      onEnterEdit: _enterEditMode,
                      onResetTiles: controller.resetDashboardTiles,
                      onUpdate: controller.updateDashboardTiles,
                    )
                  else if (wide) ...[
                    SizedBox(
                      height: heroRowHeight,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(flex: 7, child: _wrapLongPressToEdit(hero)),
                          SizedBox(width: gap),
                          Expanded(
                            flex: 5,
                            child: _wrapLongPressToEdit(controls),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: gap),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 7, child: _wrapLongPressToEdit(traffic)),
                        SizedBox(width: gap),
                        Expanded(
                          flex: 5,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _wrapLongPressToEdit(outlet),
                              SizedBox(height: gap),
                              _wrapLongPressToEdit(ip),
                            ],
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: gap),
                    _wrapLongPressToEdit(metrics),
                  ] else if (medium) ...[
                    SizedBox(
                      height: 226.0 * scale.clamp(1.0, 1.8),
                      child: _wrapLongPressToEdit(hero),
                    ),
                    SizedBox(height: gap),
                    _wrapLongPressToEdit(controls),
                    SizedBox(height: gap),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _wrapLongPressToEdit(outlet)),
                        SizedBox(width: gap),
                        Expanded(child: _wrapLongPressToEdit(ip)),
                      ],
                    ),
                    SizedBox(height: gap),
                    _wrapLongPressToEdit(traffic),
                    SizedBox(height: gap),
                    _wrapLongPressToEdit(metrics),
                  ] else ...[
                    SizedBox(
                      height:
                          (width < 460 ? 198.0 : 220.0) * scale.clamp(1.0, 1.6),
                      child: _wrapLongPressToEdit(hero),
                    ),
                    SizedBox(height: gap),
                    _wrapLongPressToEdit(outlet),
                    SizedBox(height: gap),
                    _wrapLongPressToEdit(controls),
                    SizedBox(height: gap),
                    _wrapLongPressToEdit(metrics),
                    SizedBox(height: gap),
                    _wrapLongPressToEdit(traffic),
                    SizedBox(height: gap),
                    _wrapLongPressToEdit(ip),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 可自定义 Bento 磁贴网格（编辑模式支持拖拽排序、显隐与尺寸切换）
// -----------------------------------------------------------------------------

class _CustomizableBentoGrid extends StatelessWidget {
  const _CustomizableBentoGrid({
    required this.tiles,
    required this.editMode,
    required this.wide,
    required this.medium,
    required this.gap,
    required this.builders,
    required this.onUpdate,
    this.onEnterEdit,
    this.onResetTiles,
  });

  final List<DashboardTileConfig> tiles;
  final bool editMode;
  final bool wide;
  final bool medium;
  final double gap;
  final Map<DashboardTileId, Widget> builders;
  final ValueChanged<List<DashboardTileConfig>> onUpdate;
  final VoidCallback? onEnterEdit;
  final VoidCallback? onResetTiles;

  int _spanFor(DashboardTileConfig tile) {
    if (wide) return tile.size.desktopCols;
    if (medium) return tile.size.mediumCols;
    return 12;
  }

  void _toggleVisible(DashboardTileId id, bool visible) {
    final next = [
      for (final t in tiles) t.id == id ? t.copyWith(visible: visible) : t,
    ];
    onUpdate(next);
  }

  void _cycleSize(DashboardTileId id) {
    final next = [
      for (final t in tiles)
        t.id == id ? t.copyWith(size: t.size.nextSize) : t,
    ];
    onUpdate(next);
  }

  void _reorder(DashboardTileId draggedId, DashboardTileId targetId) {
    if (draggedId == targetId) return;
    final next = List<DashboardTileConfig>.from(tiles);
    final fromIndex = next.indexWhere((t) => t.id == draggedId);
    final toIndex = next.indexWhere((t) => t.id == targetId);
    if (fromIndex < 0 || toIndex < 0 || fromIndex == toIndex) return;
    final moved = next.removeAt(fromIndex);
    next.insert(toIndex, moved);
    onUpdate(next);
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final hiddenTiles = tiles.where((t) => !t.visible).toList();
    final visibleTiles = tiles.where((t) => t.visible).toList();

    final rows = <List<({DashboardTileConfig tile, int span})>>[];
    var currentRow = <({DashboardTileConfig tile, int span})>[];
    var currentCols = 0;

    for (final tile in visibleTiles) {
      final span = _spanFor(tile);
      if (currentRow.isNotEmpty && currentCols + span > 12) {
        rows.add(currentRow);
        currentRow = <({DashboardTileConfig tile, int span})>[];
        currentCols = 0;
      }
      currentRow.add((tile: tile, span: span));
      currentCols += span;
    }
    if (currentRow.isNotEmpty) {
      rows.add(currentRow);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (editMode && hiddenTiles.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: mc.surfaceRecessed,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: mc.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '已隐藏磁贴',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: mc.inkSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tile in hiddenTiles)
                      ActionChip(
                        key: ValueKey('tile-restore-${tile.id.id}'),
                        avatar: Icon(Icons.add_rounded, size: 15, color: mc.accent),
                        label: Text(tile.id.label),
                        onPressed: () => _toggleVisible(tile.id, true),
                      ),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(height: gap),
        ],
        if (visibleTiles.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
            decoration: BoxDecoration(
              color: mc.surfaceRecessed,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: mc.border),
            ),
            alignment: Alignment.center,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  editMode ? '全部磁贴已隐藏，点击上方标签即可恢复显示。' : '当前未显示任何磁贴。',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: mc.inkMuted),
                ),
                if (!editMode && onResetTiles != null) ...[
                  const SizedBox(height: 12),
                  TextButton.icon(
                    key: const ValueKey('dashboard-empty-reset-tiles'),
                    onPressed: onResetTiles,
                    icon: const Icon(Icons.restart_alt_rounded, size: 17),
                    label: const Text('恢复默认'),
                  ),
                ],
              ],
            ),
          )
        else
          for (var r = 0; r < rows.length; r++) ...[
            if (r > 0) SizedBox(height: gap),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var c = 0; c < rows[r].length; c++) ...[
                  if (c > 0) SizedBox(width: gap),
                  Expanded(
                    flex: rows[r][c].span,
                    child: editMode
                        ? _EditableBentoTile(
                            tile: rows[r][c].tile,
                            onCycleSize: () => _cycleSize(rows[r][c].tile.id),
                            onHide: () => _toggleVisible(rows[r][c].tile.id, false),
                            onReorder: _reorder,
                            child: builders[rows[r][c].tile.id]!,
                          )
                        : GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onLongPress: onEnterEdit,
                            child: builders[rows[r][c].tile.id]!,
                          ),
                  ),
                ],
              ],
            ),
          ],
      ],
    );
  }
}

class _EditableBentoTile extends StatelessWidget {
  const _EditableBentoTile({
    required this.tile,
    required this.onCycleSize,
    required this.onHide,
    required this.onReorder,
    required this.child,
  });

  final DashboardTileConfig tile;
  final VoidCallback onCycleSize;
  final VoidCallback onHide;
  final void Function(DashboardTileId draggedId, DashboardTileId targetId)
  onReorder;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return DragTarget<DashboardTileId>(
      onWillAcceptWithDetails: (details) => details.data != tile.id,
      onAcceptWithDetails: (details) => onReorder(details.data, tile.id),
      builder: (context, candidateData, rejectedData) {
        final hovering = candidateData.isNotEmpty;
        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: hovering
                  ? mc.accent
                  : mc.accent.withValues(alpha: 0.28),
              width: hovering ? 2.0 : 1.0,
            ),
            color: hovering
                ? mc.accentSoft.withValues(alpha: 0.35)
                : mc.surfaceRecessed.withValues(alpha: 0.45),
          ),
          padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 30,
                child: Row(
                  children: [
                    Draggable<DashboardTileId>(
                      key: ValueKey('tile-drag-${tile.id.id}'),
                      data: tile.id,
                      feedback: Material(
                        color: Colors.transparent,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: mc.surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: mc.accent),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(tile.id.icon, size: 15, color: mc.accent),
                              const SizedBox(width: 6),
                              Text(
                                tile.id.label,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: mc.inkPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      childWhenDragging: Opacity(
                        opacity: 0.4,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Icon(
                            Icons.drag_indicator_rounded,
                            size: 16,
                            color: mc.inkMuted,
                          ),
                        ),
                      ),
                      child: MouseRegion(
                        cursor: SystemMouseCursors.grab,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Icon(
                            Icons.drag_indicator_rounded,
                            size: 16,
                            color: mc.inkSecondary,
                          ),
                        ),
                      ),
                    ),
                    Icon(tile.id.icon, size: 14, color: mc.accent),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        tile.id.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: mc.inkSecondary,
                        ),
                      ),
                    ),
                    Tooltip(
                      message: '调整尺寸（当前：${tile.size.shortLabel}）',
                      child: InkWell(
                        key: ValueKey('tile-size-${tile.id.id}'),
                        borderRadius: BorderRadius.circular(6),
                        onTap: onCycleSize,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: mc.accentSoft,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            tile.size.shortLabel,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: mc.accent,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    IconButton(
                      key: ValueKey('tile-hide-${tile.id.id}'),
                      tooltip: '隐藏磁贴',
                      onPressed: onHide,
                      icon: Icon(
                        Icons.visibility_off_outlined,
                        size: 15,
                        color: mc.inkSecondary,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 26,
                        height: 26,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              child,
            ],
          ),
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// 运行遥测磁贴网格（4 张独立 Bento 卡片 / 7 项核心统计）
// -----------------------------------------------------------------------------

class _TelemetryMatrix extends StatelessWidget {
  const _TelemetryMatrix({
    required this.controller,
    this.gap = 12.0,
    this.shortHeight = false,
    this.onOpenConnections,
    this.onOpenDns,
  });

  final AppController controller;
  final double gap;
  final bool shortHeight;
  final VoidCallback? onOpenConnections;
  final VoidCallback? onOpenDns;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;

    return ActiveListenableBuilder(
      listenable: controller.telemetry.metricsRevisionListenable,
      builder: (context, _) {
        final settings = controller.settings;
        return LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final columns = width >= 790
                ? 4
                : width < 295
                ? 1
                : 2;
            final compactTile = columns == 2 && width < 440;
            final shortTile = shortHeight && columns == 4;
            final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
            final rowHeight = shortTile
                ? 104.0 * scale.clamp(1.0, 2.0)
                : (compactTile ? 124.0 : 128.0) * scale.clamp(1.0, 1.9);
            final cards = <Widget>[
              _MetricCard(
                icon: Icons.memory_rounded,
                title: '内存占用',
                accent: mc.accent,
                compact: compactTile,
                short: shortTile,
                value: formatBytes(controller.coreMemoryBytes),
                valueLabel: '内核内存',
                footer: _metricLine(
                  context,
                  '应用内存 ${formatBytes(controller.appMemoryBytes)}',
                ),
              ),
              _MetricCard(
                icon: Icons.swap_horiz_rounded,
                title: '连接与请求',
                accent: mc.signalUp,
                compact: compactTile,
                short: shortTile,
                value: '${controller.activeConnectionsCount}',
                valueLabel: '连接个数',
                onTap: onOpenConnections,
                footer: _metricLine(
                  context,
                  '总计请求 ${_formatCount(controller.totalRequests)}',
                ),
              ),
              _MetricCard(
                icon: Icons.dns_outlined,
                title: 'DNS 解析',
                accent: mc.warning,
                compact: compactTile,
                short: shortTile,
                value: _formatCount(controller.totalDnsQueries),
                valueLabel: 'DNS 查询',
                onTap: onOpenDns,
                footer: _metricLine(
                  context,
                  settings.dnsEnabled ? '自定义 DNS 已启用' : 'DNS 直连',
                ),
              ),
              _MetricCard(
                icon: Icons.speed_rounded,
                title: '流量统计',
                accent: mc.accentEnd,
                compact: compactTile,
                short: shortTile,
                value: formatBytes(controller.totalSessionTrafficBytes),
                valueLabel: '总计流量',
                footer: Row(
                  children: [
                    Flexible(
                      flex: 0,
                      child: Text(
                        '上下行峰值',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeridianTheme.tabular(
                          size: compactTile ? 10 : 10.5,
                          weight: FontWeight.w500,
                          color: mc.inkMuted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '↓${_compactRate(controller.peakDownBps)} ↑${_compactRate(controller.peakUpBps)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: MeridianTheme.tabular(
                          size: compactTile ? 10.5 : 11,
                          weight: FontWeight.w600,
                          color: mc.inkSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ];

            final glass = context.isLiquidGlass;
            final rows = <Widget>[];
            for (var start = 0; start < cards.length; start += columns) {
              final end = (start + columns).clamp(0, cards.length);
              if (rows.isNotEmpty) {
                rows.add(
                  glass
                      ? Divider(
                          height: 1,
                          indent: 14,
                          endIndent: 14,
                          color: mc.border,
                        )
                      : SizedBox(height: gap),
                );
              }
              rows.add(
                SizedBox(
                  height: rowHeight,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = start; i < end; i++) ...[
                        if (i > start)
                          glass
                              ? Container(
                                  width: 1,
                                  margin: const EdgeInsets.symmetric(
                                    vertical: 18,
                                  ),
                                  color: mc.border,
                                )
                              : SizedBox(width: gap),
                        Expanded(child: cards[i]),
                      ],
                    ],
                  ),
                ),
              );
            }
            final grid = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            );
            if (!glass) return grid;
            return MeridianCard(
              surface: MeridianCardSurface.solid,
              glassTier: MeridianGlassTier.secondary,
              padding: EdgeInsets.zero,
              child: grid,
            );
          },
        );
      },
    );
  }

  static Widget _metricLine(BuildContext context, String text, {Color? color}) {
    final mc = context.mc;
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: MeridianTheme.tabular(
        size: 11.5,
        weight: FontWeight.w500,
        color: color ?? mc.inkMuted,
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.icon,
    required this.title,
    required this.accent,
    required this.value,
    required this.valueLabel,
    required this.footer,
    this.compact = false,
    this.short = false,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final Color accent;
  final String value;
  final String valueLabel;
  final Widget footer;
  final bool compact;
  final bool short;

  /// 可选跳转；为 null 时卡片不响应点击，外观保持不变。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final padH = compact ? 12.0 : 15.0;
    final padV = short ? 10.0 : (compact ? 11.0 : 13.0);
    final badgeSize = (compact || short) ? 26.0 : 30.0;
    final tile = Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        hoverColor: mc.surfaceHover,
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: padH, vertical: padV),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: badgeSize,
                    height: badgeSize,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      icon,
                      size: (compact || short) ? 15 : 16,
                      color: accent,
                    ),
                  ),
                  SizedBox(width: compact ? 6 : 9),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: compact ? 12.5 : 13.5,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (onTap != null)
                    Icon(
                      Icons.chevron_right_rounded,
                      size: compact ? 16 : 18,
                      color: mc.inkMuted,
                    ),
                ],
              ),
              const Spacer(),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeridianTheme.tabular(
                        size: short ? 21 : (compact ? 20 : 24),
                        weight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    flex: 0,
                    child: Text(
                      valueLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: compact ? 10.5 : 11.5,
                        color: mc.inkMuted,
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: short ? 4 : 6),
              footer,
            ],
          ),
        ),
      ),
    );
    if (context.isLiquidGlass) return tile;
    return MeridianCard(radius: 16, padding: EdgeInsets.zero, child: tile);
  }
}

// -----------------------------------------------------------------------------
// 出站节点 IP 检测
// -----------------------------------------------------------------------------

class _OutboundIpCard extends StatefulWidget {
  const _OutboundIpCard({required this.controller});

  final AppController controller;

  @override
  State<_OutboundIpCard> createState() => _OutboundIpCardState();
}

class _OutboundIpCardState extends State<_OutboundIpCard> {
  bool _masked = false;

  /// 自动探测只跟随「连接状态变化 / 主出站切换」这两个事件；页面重建
  /// （切回控制台 Tab）不算事件，已探测过同一出站时绝不重复请求外部 IP。
  bool _lastAutoConnected = false;
  String? _lastAutoTag;

  @override
  void initState() {
    super.initState();
    // 记录挂载时的基线，但不在这里探测：测试和「切回控制台」都只应看到
    // 手动触发的行为。
    final controller = widget.controller;
    _lastAutoConnected = controller.isConnected;
    _lastAutoTag = controller.currentPrimaryOutboundTag;
  }

  @override
  void didUpdateWidget(covariant _OutboundIpCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _maybeAutoDetect();
  }

  /// 仅在「刚连接到内核」或「主出站 tag 变化」且当前 tag 还没有检测结果时
  /// 自动探测一次。探测本身会 notifyListeners，因此调度到帧后执行。
  void _maybeAutoDetect() {
    final controller = widget.controller;
    final connected = controller.isConnected;
    final tag = controller.currentPrimaryOutboundTag;
    final info = controller.outboundIpInfo;
    final detectedForTag = info != null && info.outboundTag == tag;

    final newlyConnected = connected && !_lastAutoConnected;
    final tagChanged =
        connected &&
        _lastAutoTag != null &&
        _lastAutoTag != tag &&
        !detectedForTag;

    _lastAutoConnected = connected;
    _lastAutoTag = tag;

    if (!connected || controller.isDetectingOutboundIp) return;
    if (!newlyConnected && !tagChanged) return;
    if (detectedForTag) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final current = widget.controller;
      if (!current.isConnected || current.isDetectingOutboundIp) return;
      final currentInfo = current.outboundIpInfo;
      if (currentInfo != null &&
          currentInfo.outboundTag == current.currentPrimaryOutboundTag) {
        return;
      }
      current.detectOutboundIp();
    });
  }

  Future<void> _copyIp() async {
    final info = widget.controller.outboundIpInfo;
    if (info == null) return;
    await Clipboard.setData(ClipboardData(text: info.ip));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('已复制出口 IP')));
  }

  Widget _buildHeader(
    BuildContext context, {
    required bool compact,
    required OutboundIpInfo? info,
    required bool detecting,
  }) {
    final mc = context.mc;
    final controller = widget.controller;
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: mc.accentSoft,
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Icon(Icons.radar_rounded, size: 16, color: mc.accent),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            '出站节点 IP 检测',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: mc.inkPrimary,
            ),
          ),
        ),
        if (compact)
          IconButton(
            tooltip: detecting ? '检测中' : (info == null ? '检测 IP' : '重新检测'),
            visualDensity: VisualDensity.compact,
            onPressed: detecting ? null : controller.detectOutboundIp,
            icon: detecting
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 1.8),
                  )
                : Icon(
                    Icons.travel_explore_rounded,
                    size: 18,
                    color: mc.accent,
                  ),
          )
        else
          OutlinedButton.icon(
            onPressed: detecting ? null : controller.detectOutboundIp,
            icon: detecting
                ? const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(strokeWidth: 1.8),
                  )
                : const Icon(Icons.travel_explore_rounded, size: 15),
            label: Text(
              detecting ? '检测中…' : (info == null ? '检测 IP' : '重新检测'),
              style: const TextStyle(fontSize: 12.5),
            ),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              minimumSize: const Size(0, 32),
            ),
          ),
        IconButton(
          tooltip: _masked ? '显示完整 IP' : '隐藏 IP',
          visualDensity: VisualDensity.compact,
          onPressed: () => setState(() => _masked = !_masked),
          icon: Icon(
            _masked ? Icons.visibility_off_rounded : Icons.visibility_rounded,
            size: 17,
            color: mc.inkSecondary,
          ),
        ),
        IconButton(
          tooltip: '复制 IP',
          visualDensity: VisualDensity.compact,
          onPressed: info == null ? null : _copyIp,
          icon: Icon(
            Icons.copy_rounded,
            size: 16,
            color: info == null ? mc.inkMuted : mc.inkSecondary,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final controller = widget.controller;
    final info = controller.outboundIpInfo;
    final detecting = controller.isDetectingOutboundIp;
    final connected = controller.isConnected;
    final tag = controller.currentPrimaryOutboundTag;

    return LayoutBuilder(
      builder: (context, constraints) {
        final compactHeader = constraints.maxWidth < 400;
        final header = _buildHeader(
          context,
          compact: compactHeader,
          info: info,
          detecting: detecting,
        );

        // 明确标注探测走的是代理出口还是直连出口，避免「全局直连」模式下
        // 把本机公网 IP 误认为节点 IP。
        final directEgress =
            controller.settings.routingMode == RoutingMode.direct ||
            tag.trim().toLowerCase() == 'direct';
        final egressFg = directEgress ? mc.warning : mc.accent;
        final egressBg = directEgress ? mc.warningSoft : mc.accentSoft;

        final badges = Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MeridianPill(
              icon: directEgress ? Icons.link_rounded : Icons.shield_outlined,
              text: directEgress ? '直连出口' : '代理出口',
              fg: egressFg,
              bg: egressBg,
            ),
            MeridianPill(
              icon: Icons.bolt_rounded,
              text: tag,
              fg: connected ? mc.signalUp : mc.inkMuted,
              bg: connected ? mc.signalUpSoft : mc.surfaceRecessed,
            ),
            if (controller.isOutboundIpStale)
              MeridianPill(
                icon: Icons.sync_problem_rounded,
                text: '节点已切换，建议重新检测',
                fg: mc.warning,
                bg: mc.warningSoft,
              ),
          ],
        );

        final body = info != null
            ? _DetectedIpView(
                info: info,
                masked: _masked,
                mixedPort: controller.effectiveMixedPort,
              )
            : _EmptyIpView(
                connected: connected,
                error: controller.outboundIpError,
                mixedPort: controller.effectiveMixedPort,
                onDetect: controller.detectOutboundIp,
                showAction: compactHeader,
              );

        return MeridianCard(
          surface: MeridianCardSurface.solid,
          glassTier: MeridianGlassTier.secondary,
          radius: 16,
          padding: EdgeInsets.all(MeridianTheme.isCompact(context) ? 14 : 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              const SizedBox(height: 10),
              badges,
              const SizedBox(height: 10),
              body,
            ],
          ),
        );
      },
    );
  }
}

class _DetectedIpView extends StatelessWidget {
  const _DetectedIpView({
    required this.info,
    required this.masked,
    required this.mixedPort,
  });

  final OutboundIpInfo info;
  final bool masked;
  final int mixedPort;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final latency = info.latencyMs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                info.displayIp(masked: masked),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeridianTheme.mono(
                  size: 20,
                  weight: FontWeight.w700,
                  color: mc.inkPrimary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: mc.latencyBg(latency),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                latency > 0 ? '$latency ms' : '-- ms',
                style: MeridianTheme.mono(
                  size: 11,
                  weight: FontWeight.w600,
                  color: mc.latencyColor(latency),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            // 全宽展示（≥900）时排成四列，避免两个格子被拉得过宽；
            // 常规宽度两列，360dp 窄屏退化为单列。
            const spacing = 10.0;
            final columns = constraints.maxWidth >= 900
                ? 4
                : constraints.maxWidth >= 240
                ? 2
                : 1;
            final cellWidth =
                (constraints.maxWidth - spacing * (columns - 1)) / columns;
            return Wrap(
              spacing: spacing,
              runSpacing: 10,
              children: [
                SizedBox(
                  width: cellWidth,
                  child: _InfoCell(label: '国家 / 地区', value: info.locationLabel),
                ),
                SizedBox(
                  width: cellWidth,
                  child: _InfoCell(label: 'ASN / 运营商', value: info.ispLabel),
                ),
                SizedBox(
                  width: cellWidth,
                  child: _InfoCell(
                    label: '经由出站',
                    value: info.outboundTag.isEmpty
                        ? '当前主出站'
                        : info.outboundTag,
                  ),
                ),
                SizedBox(
                  width: cellWidth,
                  child: _InfoCell(
                    label: '检测时间',
                    value: _formatClock(info.checkedAt),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 10),
        Text(
          '经本地 Mixed :$mixedPort 探测 · 结果反映当前出口节点',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
        ),
      ],
    );
  }
}

class _InfoCell extends StatelessWidget {
  const _InfoCell({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: mc.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10, color: mc.inkMuted),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeridianTheme.mono(
              size: 12,
              weight: FontWeight.w600,
              color: mc.inkPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyIpView extends StatelessWidget {
  const _EmptyIpView({
    required this.connected,
    required this.error,
    required this.mixedPort,
    required this.onDetect,
    required this.showAction,
  });

  final bool connected;
  final String? error;
  final int mixedPort;
  final Future<void> Function() onDetect;

  /// 窄屏顶栏折叠成图标按钮，空态里补一个带文字的入口。
  final bool showAction;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final hasError = error != null && error!.isNotEmpty;
    final tint = hasError ? mc.danger : (connected ? mc.accent : mc.inkMuted);
    final title = hasError
        ? '检测未完成'
        : connected
        ? '尚未检测出站节点 IP'
        : '启动代理后可探测出站节点 IP';
    final subtitle = hasError
        ? error!
        : connected
        ? '点击「检测 IP」，经当前出站节点访问公共 IP 服务。'
        : '通过本地 Mixed 端口 :$mixedPort 查询出口地址。';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: Icon(
              hasError ? Icons.error_outline_rounded : Icons.public_rounded,
              size: 17,
              color: tint,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: mc.inkPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: hasError ? mc.danger : mc.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          if (connected && showAction && !hasError) ...[
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: () => onDetect(),
              icon: const Icon(Icons.play_arrow_rounded, size: 15),
              label: const Text('检测 IP', style: TextStyle(fontSize: 12)),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            ),
          ],
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 连接状态与主开关
// -----------------------------------------------------------------------------

class _TrafficHeroCard extends StatelessWidget {
  const _TrafficHeroCard({required this.controller});
  final AppController controller;

  String _uptime() {
    final started = controller.engineStatus.startedAt;
    if (!controller.isConnected || started == null) return '--:--:--';
    final d = DateTime.now().difference(started);
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final glass = context.isLiquidGlass;
    final foreground = glass ? mc.inkPrimary : mc.onOcean;
    final state = controller.lifecycleState;
    final connected = controller.isConnected;
    final busy = state.isBusy;
    final statusColor = switch (state) {
      TunnelLifecycleState.connected => mc.signalUpEnd,
      TunnelLifecycleState.starting ||
      TunnelLifecycleState.stopping => mc.warning,
      TunnelLifecycleState.error => mc.danger,
      TunnelLifecycleState.disconnected => glass ? mc.inkMuted : mc.onOcean,
    };
    final version = controller.engineStatus.coreVersion;
    final driver = controller.settings.isMobilePlatform
        ? 'sing-box'
        : controller.engineStatus.driverName;
    final radius = glass ? 24.0 : MeridianTheme.radiusCard;
    final info = controller.outboundIpInfo;
    final globeLabel = info == null
        ? null
        : () {
            final code = info.countryCode.trim().toUpperCase();
            final place = info.city.trim().isNotEmpty
                ? info.city.trim()
                : info.country.trim();
            if (code.isNotEmpty && place.isNotEmpty && place != code) {
              return '$code · $place';
            }
            if (code.isNotEmpty) return code;
            if (place.isNotEmpty) return place;
            return null;
          }();
    final card = MeridianCard(
      surface: MeridianCardSurface.glass,
      radius: radius,
      padding: EdgeInsets.zero,
      backgroundGradient: glass
          ? null
          : LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [mc.ocean, mc.sky],
            ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(glass ? radius : radius - 1),
        child: Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: MeridianGlobe(
                    mc,
                    glass: glass,
                    connected: connected,
                    latitude: info?.resolvedLatitude,
                    longitude: info?.resolvedLongitude,
                    locationLabel: globeLabel,
                  ),
                ),
              ),
            ),
            if (!glass)
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        mc.ocean.withValues(alpha: 0.86),
                        mc.ocean.withValues(alpha: 0.48),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.54, 0.82],
                    ),
                  ),
                ),
              ),
            LayoutBuilder(
              builder: (context, box) {
                final compact = box.maxWidth < 460;
                final inset = compact ? 20.0 : 28.0;
                final switchDuration = MeridianMotion.duration(
                  context,
                  MeridianMotion.short2,
                );
                return Padding(
                  padding: EdgeInsets.all(inset),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          AnimatedSwitcher(
                            duration: switchDuration,
                            transitionBuilder: (child, anim) =>
                                FadeTransition(opacity: anim, child: child),
                            child: Icon(
                              connected
                                  ? Icons.shield_outlined
                                  : Icons.shield_moon_outlined,
                              key: ValueKey<bool>(connected),
                              size: 17,
                              color: foreground,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Flexible(
                            child: Text(
                              controller.settings.isMobilePlatform
                                  ? 'VPN 隧道'
                                  : 'Mixed :${controller.effectiveMixedPort}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MeridianTheme.tabular(
                                size: 13,
                                weight: FontWeight.w600,
                                color: foreground,
                              ),
                            ),
                          ),
                          if (connected &&
                              controller.engineStatus.startedAt != null) ...[
                            const SizedBox(width: 12),
                            Flexible(
                              child: ActiveListenableBuilder(
                                listenable:
                                    controller.telemetry.trafficTickListenable,
                                builder: (context, _) => Text(
                                  _uptime(),
                                  style: MeridianTheme.tabular(
                                    size: 13,
                                    color: foreground,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const Spacer(),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          children: [
                            AnimatedSwitcher(
                              duration: switchDuration,
                              switchInCurve:
                                  MeridianMotion.emphasizedDecelerate,
                              switchOutCurve:
                                  MeridianMotion.emphasizedAccelerate,
                              transitionBuilder: (child, anim) =>
                                  FadeTransition(
                                    opacity: anim,
                                    child: SlideTransition(
                                      position: Tween<Offset>(
                                        begin: const Offset(0, 0.14),
                                        end: Offset.zero,
                                      ).animate(anim),
                                      child: child,
                                    ),
                                  ),
                              child: Text(
                                state.label,
                                key: ValueKey<TunnelLifecycleState>(state),
                                style: TextStyle(
                                  color: foreground,
                                  fontSize: compact ? 28 : 35,
                                  fontWeight: FontWeight.w700,
                                  height: 1.15,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            AnimatedContainer(
                              duration: MeridianMotion.duration(
                                context,
                                MeridianMotion.medium1,
                              ),
                              curve: MeridianMotion.standard,
                              width: 9,
                              height: 9,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: statusColor,
                                boxShadow: [
                                  BoxShadow(
                                    color: statusColor.withValues(alpha: .22),
                                    spreadRadius: 5,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: box.maxWidth * .58,
                        ),
                        child: Text(
                          '$driver${version.isNotEmpty ? ' · v$version' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: foreground.withValues(alpha: .86),
                            fontSize: compact ? 12 : 13.5,
                          ),
                        ),
                      ),
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: busy ? null : controller.toggleTunnel,
                        style: FilledButton.styleFrom(
                          backgroundColor: glass
                              ? (connected
                                    ? MeridianColors.light.danger
                                    : mc.brand)
                              : mc.onOcean,
                          disabledBackgroundColor:
                              (glass ? mc.brand : mc.onOcean).withValues(
                                alpha: .8,
                              ),
                          foregroundColor: glass
                              ? mc.onOcean
                              : connected
                              ? MeridianColors.light.danger
                              : mc.brand,
                          disabledForegroundColor: glass
                              ? mc.onOcean
                              : mc.brand,
                          side: glass
                              ? BorderSide(
                                  color: mc.onOcean.withValues(alpha: .42),
                                )
                              : null,
                          elevation: glass ? 4 : null,
                          shadowColor: glass
                              ? mc.brand.withValues(alpha: .36)
                              : null,
                          minimumSize: Size(
                            compact ? 132 : 156,
                            compact ? 44 : 48,
                          ),
                          shape: const StadiumBorder(),
                        ),
                        icon: AnimatedSwitcher(
                          duration: switchDuration,
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: ScaleTransition(
                              scale: Tween<double>(
                                begin: 0.85,
                                end: 1.0,
                              ).animate(anim),
                              child: child,
                            ),
                          ),
                          child: busy
                              ? SizedBox.square(
                                  key: const ValueKey<String>('busy'),
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: glass ? mc.onOcean : mc.brand,
                                  ),
                                )
                              : Icon(
                                  Icons.power_settings_new_rounded,
                                  key: ValueKey<String>(
                                    connected ? 'disconnect' : 'connect',
                                  ),
                                  size: 20,
                                ),
                        ),
                        label: AnimatedSwitcher(
                          duration: switchDuration,
                          transitionBuilder: (child, anim) =>
                              FadeTransition(opacity: anim, child: child),
                          child: Text(
                            busy
                                ? '处理中…'
                                : connected
                                ? '断开连接'
                                : '启动代理',
                            key: ValueKey<String>(
                              busy
                                  ? 'label-busy'
                                  : connected
                                  ? 'label-disconnect'
                                  : 'label-connect',
                            ),
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
    return card;
  }
}

// -----------------------------------------------------------------------------
// 控制中心磁贴集群（每项控制为独立圆角 Bento 磁贴）
// -----------------------------------------------------------------------------

class _ControlBentoCluster extends StatelessWidget {
  const _ControlBentoCluster({
    required this.controller,
    required this.tileGap,
    this.expandToFill = false,
    this.tight = false,
    this.onOpenRouting,
  });

  final AppController controller;
  final double tileGap;
  final bool expandToFill;
  final bool tight;
  final VoidCallback? onOpenRouting;

  /// 移动端没有「系统代理」概念，分应用代理入口统一落到路由页。
  void _openRouting(BuildContext context) {
    final callback = onOpenRouting;
    if (callback != null) {
      callback();
      return;
    }
    final mc = context.mc;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          backgroundColor: mc.canvas,
          appBar: AppBar(
            backgroundColor: mc.surface,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            toolbarHeight: 52,
            title: Text(
              '路由与 DNS',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: mc.inkPrimary,
              ),
            ),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Divider(height: 1, color: mc.border),
            ),
          ),
          body: MeridianPushedRouteScope(
            child: SafeArea(child: RoutingScreen(controller: controller)),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = controller.settings;
    // 移动端的宿主能力由 VPN 服务接管：系统代理开关完全不渲染，替换为
    // 「VPN 保活」与「分应用代理」两个移动端专属独立磁贴。
    final mobile = AppSettings.isMobileHost;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final innerGap = tileGap;

    final routingTile = _RoutingModeBentoTile(
      value: settings.routingMode,
      onChanged: controller.setRoutingMode,
      compact: tight,
    );

    if (mobile) {
      final tunTile = _BentoStatusTile(
        icon: Icons.vpn_lock_outlined,
        title: 'TUN 网卡',
        caption: '三层隧道接管',
        pillText: '系统管理',
        highlighted: true,
      );
      final bottomRow = SizedBox(
        height: 92 * scale.clamp(1.0, 1.7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _MobileKeepAliveTile(controller: controller)),
            SizedBox(width: innerGap),
            Expanded(
              child: _MobilePerAppTile(
                mode: settings.perAppProxyMode,
                packageCount: settings.perAppProxyPackages.length,
                onTap: () => _openRouting(context),
              ),
            ),
          ],
        ),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: expandToFill ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (expandToFill) Expanded(child: tunTile) else tunTile,
          SizedBox(height: innerGap),
          routingTile,
          SizedBox(height: innerGap),
          bottomRow,
        ],
      );
    }

    final primaryRow = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _BentoToggleTile(
            icon: Icons.language_rounded,
            title: '系统代理',
            caption: 'HTTP / SOCKS5 :${controller.effectiveMixedPort}',
            value: settings.systemProxyEnabled,
            compact: tight,
            onChanged: controller.toggleSystemProxy,
          ),
        ),
        SizedBox(width: innerGap),
        Expanded(
          child: _BentoToggleTile(
            icon: Icons.vpn_lock_outlined,
            title: 'TUN 网卡',
            caption: '${settings.tunStack.label} · MTU ${settings.tunMtu}',
            value: settings.tunEnabled,
            compact: tight,
            onChanged: controller.toggleTunMode,
          ),
        ),
      ],
    );

    final miniRow = LayoutBuilder(
      builder: (context, box) {
        final tray = _BentoMiniToggleTile(
          icon: Icons.vertical_align_bottom_rounded,
          title: '最小化到托盘',
          value: settings.minimizeToTrayOnClose,
          compact: tight,
          onChanged: (v) => controller.updateSettings(
            settings.copyWith(minimizeToTrayOnClose: v),
          ),
        );
        final startup = _BentoMiniToggleTile(
          icon: Icons.rocket_launch_outlined,
          title: '开机自启',
          value: settings.launchAtStartup,
          compact: tight,
          onChanged: (v) =>
              controller.updateSettings(settings.copyWith(launchAtStartup: v)),
        );
        if (box.maxWidth < 310 * scale) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              tray,
              SizedBox(height: innerGap),
              startup,
            ],
          );
        }
        return Row(
          children: [
            Expanded(flex: 11, child: tray),
            SizedBox(width: innerGap),
            Expanded(flex: 10, child: startup),
          ],
        );
      },
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: expandToFill ? MainAxisSize.max : MainAxisSize.min,
      children: [
        if (expandToFill)
          Expanded(child: primaryRow)
        else
          SizedBox(height: 104 * scale.clamp(1.0, 1.6), child: primaryRow),
        SizedBox(height: innerGap),
        routingTile,
        SizedBox(height: innerGap),
        miniRow,
      ],
    );
  }
}

class _DashboardSwitch extends StatelessWidget {
  const _DashboardSwitch({
    required this.label,
    required this.height,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final double height;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      child: SizedBox(
        height: height,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: context.isLiquidGlass
              ? GlassSwitch(
                  width: 48,
                  height: 24,
                  useOwnLayer: true,
                  quality: GlassQuality.standard,
                  activeColor: context.mc.brand,
                  value: value,
                  onChanged: onChanged,
                )
              : Switch(value: value, onChanged: onChanged),
        ),
      ),
    );
  }
}

/// 独立可切换 Bento 磁贴（用于桌面「系统代理」「TUN 网卡」）。
class _BentoToggleTile extends StatelessWidget {
  const _BentoToggleTile({
    required this.icon,
    required this.title,
    required this.caption,
    required this.value,
    required this.onChanged,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String caption;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final colorScheme = Theme.of(context).colorScheme;
    final badgeSize = compact ? 28.0 : 30.0;
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      radius: 16,
      highlighted: value,
      highlightColor: mc.accent,
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          hoverColor: mc.surfaceHover,
          onTap: () => onChanged(!value),
          child: Padding(
            padding: compact
                ? const EdgeInsets.fromLTRB(13, 8, 10, 8)
                : const EdgeInsets.fromLTRB(13, 10, 10, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      width: badgeSize,
                      height: badgeSize,
                      decoration: BoxDecoration(
                        color: value
                            ? mc.accentSoft
                            : colorScheme.surfaceContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        icon,
                        size: compact ? 16 : 17,
                        color: value ? mc.accent : mc.inkSecondary,
                      ),
                    ),
                    const Spacer(),
                    _DashboardSwitch(
                      label: title,
                      height: badgeSize,
                      value: value,
                      onChanged: onChanged,
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                    SizedBox(height: compact ? 1 : 2),
                    Text(
                      caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeridianTheme.tabular(
                        size: 11,
                        weight: FontWeight.w500,
                        color: mc.inkMuted,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 紧凑 Mini 开关磁贴（用于桌面「最小化到托盘」「开机自启」）。
class _BentoMiniToggleTile extends StatelessWidget {
  const _BentoMiniToggleTile({
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      radius: 16,
      highlighted: value,
      highlightColor: mc.accent,
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          hoverColor: mc.surfaceHover,
          onTap: () => onChanged(!value),
          child: Container(
            constraints: BoxConstraints(minHeight: compact ? 42 : 48),
            padding: compact
                ? const EdgeInsets.fromLTRB(12, 5, 8, 5)
                : const EdgeInsets.fromLTRB(12, 6, 8, 6),
            child: Row(
              children: [
                Icon(icon, size: 15, color: value ? mc.accent : mc.inkMuted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: value ? mc.inkPrimary : mc.inkSecondary,
                    ),
                  ),
                ),
                _DashboardSwitch(
                  label: title,
                  height: 28,
                  value: value,
                  onChanged: onChanged,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 移动端 TUN 状态磁贴（只读 + 系统管理胶囊）。
class _BentoStatusTile extends StatelessWidget {
  const _BentoStatusTile({
    required this.icon,
    required this.title,
    required this.caption,
    required this.pillText,
    this.highlighted = false,
  });

  final IconData icon;
  final String title;
  final String caption;
  final String pillText;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      radius: 16,
      highlighted: highlighted,
      highlightColor: mc.accent,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: mc.accentSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 18, color: mc.accent),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: mc.inkPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          MeridianPill(text: pillText, fg: mc.accent, bg: mc.accentSoft),
        ],
      ),
    );
  }
}

/// 独立「路由模式」Bento 磁贴：图标徽章、标题、摘要与分段切换器。
class _RoutingModeBentoTile extends StatelessWidget {
  const _RoutingModeBentoTile({
    required this.value,
    required this.onChanged,
    this.compact = false,
  });

  final RoutingMode value;
  final ValueChanged<RoutingMode> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final active = value != RoutingMode.direct;
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      radius: 16,
      padding: compact
          ? const EdgeInsets.fromLTRB(13, 8, 13, 9)
          : const EdgeInsets.fromLTRB(13, 10, 13, 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: compact ? 26 : 28,
                height: compact ? 26 : 28,
                decoration: BoxDecoration(
                  color: active
                      ? mc.accentSoft
                      : Theme.of(context).colorScheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.alt_route_rounded,
                  size: compact ? 15 : 16,
                  color: active ? mc.accent : mc.inkSecondary,
                ),
              ),
              const SizedBox(width: 9),
              Text(
                '路由模式',
                maxLines: 1,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  value.summary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: TextStyle(fontSize: 11, color: mc.inkMuted),
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 7 : 9),
          _RoutingModeSelector(
            value: value,
            onChanged: onChanged,
            compact: compact,
          ),
        ],
      ),
    );
  }
}

/// 移动端「VPN 权限 / 保活状态」独立磁贴：展示连接与电池优化状态，点击可申请
/// 忽略电池优化（原生桥接在不支持的平台上安全降级）。
class _MobileKeepAliveTile extends StatefulWidget {
  const _MobileKeepAliveTile({required this.controller});

  final AppController controller;

  @override
  State<_MobileKeepAliveTile> createState() => _MobileKeepAliveTileState();
}

class _MobileKeepAliveTileState extends State<_MobileKeepAliveTile> {
  bool _ignoringBatteryOptimizations = false;
  bool _requesting = false;

  @override
  void initState() {
    super.initState();
    _refreshBatteryStatus();
  }

  Future<void> _refreshBatteryStatus() async {
    final ignoring = await widget.controller.mobileEngine
        .getBatteryOptimizationStatus();
    if (!mounted) return;
    setState(() => _ignoringBatteryOptimizations = ignoring);
  }

  Future<void> _requestIgnoreBatteryOptimizations() async {
    if (_requesting) return;
    setState(() => _requesting = true);
    await widget.controller.mobileEngine.requestIgnoreBatteryOptimizations();
    await _refreshBatteryStatus();
    if (!mounted) return;
    setState(() => _requesting = false);
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final connected = widget.controller.isConnected;
    final accent = connected || _ignoringBatteryOptimizations
        ? mc.signalUp
        : mc.inkSecondary;

    return MeridianCard(
      surface: MeridianCardSurface.solid,
      radius: 16,
      highlighted: _ignoringBatteryOptimizations,
      highlightColor: mc.signalUp,
      padding: EdgeInsets.zero,
      child: Tooltip(
        message: _ignoringBatteryOptimizations
            ? '已忽略电池优化，后台保活更稳定'
            : '点击申请忽略电池优化，避免后台被系统回收',
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            hoverColor: mc.surfaceHover,
            onTap: _requesting ? null : _requestIgnoreBatteryOptimizations,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: (connected || _ignoringBatteryOptimizations)
                              ? mc.signalUpSoft
                              : Theme.of(context).colorScheme.surfaceContainer,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.battery_saver_rounded,
                          size: 15,
                          color: accent,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'VPN 保活',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: mc.inkPrimary,
                          ),
                        ),
                      ),
                      if (_requesting)
                        SizedBox(
                          width: 11,
                          height: 11,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.5,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              mc.accent,
                            ),
                          ),
                        )
                      else
                        Icon(
                          _ignoringBatteryOptimizations
                              ? Icons.verified_rounded
                              : Icons.touch_app_rounded,
                          size: 13,
                          color: _ignoringBatteryOptimizations
                              ? mc.signalUp
                              : mc.inkMuted,
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'VPN 自动注入\n${_ignoringBatteryOptimizations ? '已忽略电池优化' : '建议忽略电池优化'}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.25,
                      color: mc.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 移动端「分应用代理」独立磁贴：显示当前模式摘要，点击进入路由页。
class _MobilePerAppTile extends StatelessWidget {
  const _MobilePerAppTile({
    required this.mode,
    required this.packageCount,
    required this.onTap,
  });

  final PerAppProxyMode mode;
  final int packageCount;
  final VoidCallback onTap;

  String get _summary => switch (mode) {
    PerAppProxyMode.all => '全部应用',
    PerAppProxyMode.allowlist => '白名单 $packageCount',
    PerAppProxyMode.disallowlist => '黑名单 $packageCount',
  };

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      radius: 16,
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          hoverColor: mc.surfaceHover,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: mc.accentSoft,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.apps_rounded,
                        size: 15,
                        color: mc.accent,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '分应用代理',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: mc.inkPrimary,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: mc.inkMuted,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  _summary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: mc.inkMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RoutingModeSelector extends StatelessWidget {
  const _RoutingModeSelector({
    required this.value,
    required this.onChanged,
    this.compact = false,
  });

  final RoutingMode value;
  final ValueChanged<RoutingMode> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final duration = MeridianMotion.duration(context, MeridianMotion.short2);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: mc.borderSubtle),
      ),
      child: Row(
        children: [
          for (final mode in RoutingMode.values)
            Expanded(
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: mode == value ? null : () => onChanged(mode),
                  child: AnimatedContainer(
                    duration: duration,
                    curve: MeridianMotion.standard,
                    height: compact ? 28 : 30,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: mode == value
                          ? (dark ? mc.accentSoft : mc.surface)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      border: mode == value
                          ? Border.all(
                              color: mc.accent.withValues(
                                alpha: dark ? 0.36 : 0.24,
                              ),
                            )
                          : null,
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        mode.label,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: mode == value
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: mode == value ? mc.accent : mc.inkSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CurrentOutboundBar extends StatelessWidget {
  const _CurrentOutboundBar({required this.controller, required this.onTap});

  final AppController controller;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final tag = controller.currentPrimaryOutboundTag;
    final node = controller.currentPrimaryNode;
    final connected = controller.isConnected;
    final matchedGroup = controller.findDisplayGroupByTag(tag);
    final customIconKey = controller.strategyGroupIconKey(tag);

    return MeridianCard(
      surface: MeridianCardSurface.glass,
      radius: 16,
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 15),
            child: Row(
              children: [
                StrategyGroupAvatar(
                  tag: tag,
                  customIconKey: customIconKey,
                  groupType: matchedGroup?.type,
                  size: 38,
                  borderRadius: 12,
                  backgroundColor: connected ? mc.signalUpSoft : mc.accentSoft,
                  iconColor: connected ? mc.signalUp : mc.accent,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '当前出口',
                        style: TextStyle(fontSize: 12, color: mc.inkMuted),
                      ),
                      const SizedBox(height: 3),
                      Tooltip(
                        message: node?.endpointLabel ?? tag,
                        child: Text(
                          tag,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: mc.inkPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                // 延迟只跟随 NodeLatencyNotifier，测速高频刷新不会牵动整张卡片。
                ListenableBuilder(
                  listenable: controller.nodeLatency,
                  builder: (context, _) => _ActiveLatencyChip(
                    controller: controller,
                    tag: tag,
                    delay: controller.latencyForTag(tag),
                    testing: controller.isTestingTag(tag),
                  ),
                ),
                const SizedBox(width: 2),
                Icon(Icons.chevron_right_rounded, size: 20, color: mc.inkMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 当前主出站的真实 HTTP 连通性延迟胶囊，点击用设置里的测速 URL 重测。
class _ActiveLatencyChip extends StatelessWidget {
  const _ActiveLatencyChip({
    required this.controller,
    required this.tag,
    required this.delay,
    required this.testing,
  });

  final AppController controller;
  final String tag;
  final int? delay;
  final bool testing;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final hasDelay = delay != null && delay! > 0;

    return Tooltip(
      message: '使用 ${controller.settings.latencyTestUrl} 重测当前出口 HTTP 延迟',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: testing ? null : () => controller.testNodeDelay(tag),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          decoration: BoxDecoration(
            color: mc.latencyBg(delay),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: hasDelay
                  ? mc.latencyColor(delay).withValues(alpha: 0.32)
                  : mc.borderSubtle,
            ),
          ),
          child: testing
              ? SizedBox(
                  width: 11,
                  height: 11,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    valueColor: AlwaysStoppedAnimation<Color>(mc.accent),
                  ),
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.speed_rounded,
                      size: 15,
                      color: mc.latencyColor(delay),
                    ),
                    const SizedBox(width: 3),
                    Text(
                      hasDelay ? 'HTTP $delay ms' : '测速',
                      style: MeridianTheme.tabular(
                        size: 12,
                        weight: FontWeight.w600,
                        color: mc.latencyColor(delay),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 活跃态局部监听（适配壳层保活舞台）
// -----------------------------------------------------------------------------

class _ActiveDashboardListener extends StatefulWidget {
  const _ActiveDashboardListener({
    required this.controller,
    required this.builder,
  });

  final AppController controller;
  final WidgetBuilder builder;

  @override
  State<_ActiveDashboardListener> createState() =>
      _ActiveDashboardListenerState();
}

class _ActiveDashboardListenerState extends State<_ActiveDashboardListener> {
  bool _listening = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncListener(TickerMode.of(context));
  }

  @override
  void didUpdateWidget(covariant _ActiveDashboardListener oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (_listening) {
        oldWidget.controller.removeListener(_onChanged);
        _listening = false;
      }
      _syncListener(TickerMode.of(context));
    }
  }

  void _syncListener(bool active) {
    if (active && !_listening) {
      widget.controller.addListener(_onChanged);
      _listening = true;
    } else if (!active && _listening) {
      widget.controller.removeListener(_onChanged);
      _listening = false;
    }
  }

  void _onChanged() {
    if (mounted && _listening) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    if (_listening) {
      widget.controller.removeListener(_onChanged);
      _listening = false;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

// -----------------------------------------------------------------------------
// 提示条
// -----------------------------------------------------------------------------

class _DashboardAlertBannerSlot extends StatefulWidget {
  const _DashboardAlertBannerSlot({
    required this.message,
    required this.isError,
    required this.onDismiss,
  });

  final String? message;
  final bool isError;
  final VoidCallback onDismiss;

  @override
  State<_DashboardAlertBannerSlot> createState() =>
      _DashboardAlertBannerSlotState();
}

class _DashboardAlertBannerSlotState extends State<_DashboardAlertBannerSlot> {
  String _lastMessage = '';
  bool _lastIsError = false;

  @override
  void initState() {
    super.initState();
    if (widget.message != null) {
      _lastMessage = widget.message!;
      _lastIsError = widget.isError;
    }
  }

  @override
  void didUpdateWidget(covariant _DashboardAlertBannerSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.message != null) {
      _lastMessage = widget.message!;
      _lastIsError = widget.isError;
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = widget.message != null;
    return MeridianAnimatedVisibility(
      visible: visible,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: _AlertBanner(
          message: widget.message ?? _lastMessage,
          isError: visible ? widget.isError : _lastIsError,
          onDismiss: widget.onDismiss,
        ),
      ),
    );
  }
}

class _AlertBanner extends StatelessWidget {
  const _AlertBanner({
    required this.message,
    required this.isError,
    required this.onDismiss,
  });

  final String message;
  final bool isError;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final fg = isError ? mc.danger : mc.accent;
    final bg = isError ? mc.dangerSoft : mc.accentSoft;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: fg.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline_rounded : Icons.info_outline_rounded,
            size: 18,
            color: fg,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: mc.inkPrimary,
              ),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: Icon(Icons.close_rounded, size: 16, color: mc.inkSecondary),
            visualDensity: VisualDensity.compact,
            tooltip: '关闭提示',
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 格式化工具
// -----------------------------------------------------------------------------

String _formatCount(int value) {
  final digits = value.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

String _compactRate(int bps) {
  if (bps <= 0) return '0/s';
  return formatBytes(
    bps,
    perSecond: true,
  ).replaceAll(' ', '').replaceAll('B/s', '/s');
}

String _formatClock(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}
