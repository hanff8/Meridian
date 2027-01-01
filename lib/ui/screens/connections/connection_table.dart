import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/models/telemetry_snapshot.dart';
import '../../theme/meridian_glass.dart';
import '../../theme/meridian_theme.dart';
import 'connection_badges.dart';
import 'connection_models.dart';

// 列宽 / 弹性比例 / 间距常量：表头与数据行共用 `_ConnectionColumnsRow`，
// 确保宽屏与横向滚动模式下各列对齐轴像素级重合。
const double _kDotSlotWidth = 14;
const double _kTimeWidth = 68;
const int _kFlexProcess = 2;
const int _kFlexDestination = 3;
const int _kFlexRule = 3;
const int _kFlexChain = 2;
const double _kBytesWidth = 72;
const double _kAgeWidth = 54;
const double _kMethodWidth = 62;
const double _kActionsWidth = 54;
const double _kActionIconSize = 24;

const double _kDotGap = 4;
const double _kColGap = 8;
const double _kTrailingGap = 8;
const double _kRowInset = 8;
const double _kMinTableWidth = 980;
const double _kCardBreakpoint = 640;
const double _kDesktopRowExtent = 44.0;

/// 实时连接数据视图：宽屏渲染高密度斑马纹表格，窄屏渲染无横向滚动的紧凑 M3 卡片。
class ConnectionTable extends StatefulWidget {
  const ConnectionTable({
    super.key,
    required this.entries,
    required this.sortColumn,
    required this.sortAsc,
    required this.onSort,
    required this.ageFormatter,
    required this.onClose,
    required this.onAddRule,
    required this.onDetail,
  });

  final List<ConnSortEntry> entries;
  final ConnSortColumn sortColumn;
  final bool sortAsc;
  final ValueChanged<ConnSortColumn> onSort;
  final String Function(DateTime start) ageFormatter;
  final ValueChanged<String> onClose;
  final ValueChanged<ActiveConnection> onAddRule;
  final ValueChanged<ActiveConnection> onDetail;

  @override
  State<ConnectionTable> createState() => _ConnectionTableState();
}

class _ConnectionTableState extends State<ConnectionTable> {
  final ScrollController _horizontalController = ScrollController();
  final ScrollController _verticalController = ScrollController();

  @override
  void dispose() {
    _horizontalController.dispose();
    _verticalController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final hasBoundedHeight = constraints.hasBoundedHeight;
        final entries = widget.entries;

        if (constraints.maxWidth < _kCardBreakpoint) {
          return ListView.separated(
            controller: _verticalController,
            primary: false,
            shrinkWrap: !hasBoundedHeight,
            physics: hasBoundedHeight
                ? null
                : const NeverScrollableScrollPhysics(),
            itemCount: entries.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final entry = entries[index];
              final item = entry.view.item;
              return RepaintBoundary(
                child: _ConnectionCompactCard(
                  entry: entry,
                  ageText: widget.ageFormatter(item.startTime),
                  onClose: () => widget.onClose(item.id),
                  onTap: () => widget.onDetail(item),
                ),
              );
            },
          );
        }

        final tableWidth = math.max(constraints.maxWidth, _kMinTableWidth);
        final needsHorizontalScroll = constraints.maxWidth < _kMinTableWidth;

        final listView = ListView.builder(
          controller: _verticalController,
          primary: false,
          padding: EdgeInsets.only(
            bottom: needsHorizontalScroll ? MeridianSpace.sm : 0,
          ),
          shrinkWrap: !hasBoundedHeight,
          physics: hasBoundedHeight
              ? null
              : const NeverScrollableScrollPhysics(),
          itemExtent: _kDesktopRowExtent,
          itemCount: entries.length,
          itemBuilder: (context, index) {
            final entry = entries[index];
            final item = entry.view.item;
            return RepaintBoundary(
              child: _ConnectionTableRow(
                entry: entry,
                isEven: index.isEven,
                ageText: widget.ageFormatter(item.startTime),
                onClose: () => widget.onClose(item.id),
                onAddRule: () => widget.onAddRule(item),
                onTap: () => widget.onDetail(item),
              ),
            );
          },
        );

        final tableContent = SizedBox(
          width: tableWidth,
          height: hasBoundedHeight ? constraints.maxHeight : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConnectionTableHeader(
                sortColumn: widget.sortColumn,
                sortAsc: widget.sortAsc,
                onSort: widget.onSort,
              ),
              if (hasBoundedHeight) Expanded(child: listView) else listView,
            ],
          ),
        );

        // 表头与数据列表共享同一个横向滚动容器，保证横向滚动时列头与数据严格对齐。
        return Scrollbar(
          controller: _horizontalController,
          thumbVisibility: needsHorizontalScroll,
          scrollbarOrientation: ScrollbarOrientation.bottom,
          child: SingleChildScrollView(
            controller: _horizontalController,
            scrollDirection: Axis.horizontal,
            child: tableContent,
          ),
        );
      },
    );
  }
}

/// 宽屏固定表头：柔和底色 + 底部 1px 细分隔线，支持点击列标题切换排序。
class ConnectionTableHeader extends StatelessWidget {
  const ConnectionTableHeader({
    super.key,
    required this.sortColumn,
    required this.sortAsc,
    required this.onSort,
  });

  final ConnSortColumn sortColumn;
  final bool sortAsc;
  final ValueChanged<ConnSortColumn> onSort;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isGlass
            ? colorScheme.surfaceContainerLow.withValues(
                alpha: isDark ? 0.44 : 0.68,
              )
            : colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(
            color: isGlass
                ? (isDark
                      ? Colors.white.withValues(alpha: 0.1)
                      : colorScheme.outlineVariant.withValues(alpha: 0.55))
                : colorScheme.outlineVariant,
            width: 1,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: _kRowInset,
          vertical: 8,
        ),
        child: _ConnectionColumnsRow(
          dot: const SizedBox.shrink(),
          time: _SortHeaderCell(
            label: '时间',
            column: ConnSortColumn.time,
            activeColumn: sortColumn,
            ascending: sortAsc,
            onSort: onSort,
          ),
          process: _SortHeaderCell(
            label: '客户端',
            column: ConnSortColumn.process,
            activeColumn: sortColumn,
            ascending: sortAsc,
            onSort: onSort,
          ),
          destination: _SortHeaderCell(
            label: '目标',
            column: ConnSortColumn.destination,
            activeColumn: sortColumn,
            ascending: sortAsc,
            onSort: onSort,
          ),
          rule: _SortHeaderCell(
            label: '规则',
            column: ConnSortColumn.rule,
            activeColumn: sortColumn,
            ascending: sortAsc,
            onSort: onSort,
          ),
          chain: _SortHeaderCell(
            label: '策略',
            column: ConnSortColumn.chain,
            activeColumn: sortColumn,
            ascending: sortAsc,
            onSort: onSort,
          ),
          upload: _SortHeaderCell(
            label: '上传',
            column: ConnSortColumn.upload,
            activeColumn: sortColumn,
            ascending: sortAsc,
            onSort: onSort,
            textAlign: TextAlign.right,
          ),
          download: _SortHeaderCell(
            label: '下载',
            column: ConnSortColumn.download,
            activeColumn: sortColumn,
            ascending: sortAsc,
            onSort: onSort,
            textAlign: TextAlign.right,
          ),
          age: _SortHeaderCell(
            label: '时长',
            column: ConnSortColumn.age,
            activeColumn: sortColumn,
            ascending: sortAsc,
            onSort: onSort,
            textAlign: TextAlign.right,
          ),
          method: _SortHeaderCell(
            label: '方法',
            column: ConnSortColumn.network,
            activeColumn: sortColumn,
            ascending: sortAsc,
            onSort: onSort,
            textAlign: TextAlign.center,
          ),
          actions: const SizedBox.shrink(),
        ),
      ),
    );
  }
}

/// 表头与斑马纹数据行共用的 11 列骨架。
class _ConnectionColumnsRow extends StatelessWidget {
  const _ConnectionColumnsRow({
    required this.dot,
    required this.time,
    required this.process,
    required this.destination,
    required this.rule,
    required this.chain,
    required this.upload,
    required this.download,
    required this.age,
    required this.method,
    required this.actions,
  });

  final Widget dot;
  final Widget time;
  final Widget process;
  final Widget destination;
  final Widget rule;
  final Widget chain;
  final Widget upload;
  final Widget download;
  final Widget age;
  final Widget method;
  final Widget actions;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(width: _kDotSlotWidth, child: ClipRect(child: dot)),
        const SizedBox(width: _kDotGap),
        SizedBox(width: _kTimeWidth, child: ClipRect(child: time)),
        const SizedBox(width: _kColGap),
        Expanded(flex: _kFlexProcess, child: ClipRect(child: process)),
        const SizedBox(width: _kColGap),
        Expanded(flex: _kFlexDestination, child: ClipRect(child: destination)),
        const SizedBox(width: _kColGap),
        Expanded(flex: _kFlexRule, child: ClipRect(child: rule)),
        const SizedBox(width: _kColGap),
        Expanded(flex: _kFlexChain, child: ClipRect(child: chain)),
        const SizedBox(width: _kColGap),
        SizedBox(width: _kBytesWidth, child: ClipRect(child: upload)),
        const SizedBox(width: _kColGap),
        SizedBox(width: _kBytesWidth, child: ClipRect(child: download)),
        const SizedBox(width: _kColGap),
        SizedBox(width: _kAgeWidth, child: ClipRect(child: age)),
        const SizedBox(width: _kColGap),
        SizedBox(width: _kMethodWidth, child: ClipRect(child: method)),
        const SizedBox(width: _kTrailingGap),
        SizedBox(width: _kActionsWidth, child: ClipRect(child: actions)),
      ],
    );
  }
}

class _SortHeaderCell extends StatelessWidget {
  const _SortHeaderCell({
    required this.label,
    required this.column,
    required this.activeColumn,
    required this.ascending,
    required this.onSort,
    this.textAlign = TextAlign.left,
  });

  final String label;
  final ConnSortColumn column;
  final ConnSortColumn activeColumn;
  final bool ascending;
  final ValueChanged<ConnSortColumn> onSort;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final active = column == activeColumn;
    final arrow = active ? (ascending ? ' ▲' : ' ▼') : '';
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onSort(column),
        child: Text(
          '$label$arrow',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: textAlign,
          style: TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w700 : FontWeight.w600,
            letterSpacing: 0.2,
            color: active ? mc.accent : mc.inkMuted,
          ),
        ),
      ),
    );
  }
}

/// 轻量高密度斑马纹数据行：无状态组件，零行内动画器。
class _ConnectionTableRow extends StatelessWidget {
  const _ConnectionTableRow({
    required this.entry,
    required this.isEven,
    required this.ageText,
    required this.onClose,
    required this.onAddRule,
    required this.onTap,
  });

  final ConnSortEntry entry;
  final bool isEven;
  final String ageText;
  final VoidCallback onClose;
  final VoidCallback onAddRule;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final colorScheme = theme.colorScheme;
    final item = entry.view.item;
    final closed = entry.view.closed;

    final rowBg = isEven
        ? Colors.transparent
        : colorScheme.surfaceContainerLow.withValues(
            alpha: isGlass ? (isDark ? 0.24 : 0.38) : (isDark ? 0.45 : 0.65),
          );

    final columns = _ConnectionColumnsRow(
      dot: Center(
        child: ConnectionStatusDot(
          policyKind: entry.policyKind,
          network: item.network,
          method: entry.methodLabel,
          speed: entry.totalSpeed,
          closed: closed,
        ),
      ),
      time: Text(
        entry.timeFormatted,
        maxLines: 1,
        overflow: TextOverflow.clip,
        style: MeridianTheme.mono(
          size: 12,
          color: closed ? mc.inkMuted.withValues(alpha: 0.72) : mc.inkMuted,
          height: 1.2,
        ),
      ),
      process: Row(
        children: [
          ConnectionProcessBadge(
            label: entry.processDisplay,
            processPath: entry.processPath,
            size: 20,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              entry.processDisplay,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: closed
                    ? mc.inkMuted.withValues(alpha: 0.72)
                    : (entry.processKey.isEmpty ? mc.inkMuted : mc.inkPrimary),
                height: 1.25,
              ),
            ),
          ),
        ],
      ),
      destination: Row(
        children: [
          Expanded(
            child: Text(
              item.destination,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeridianTheme.mono(
                size: 12,
                weight: FontWeight.w500,
                color: closed
                    ? mc.inkMuted.withValues(alpha: 0.72)
                    : mc.inkPrimary,
                height: 1.25,
              ),
            ),
          ),
          if (closed) ...[
            const SizedBox(width: 8),
            const ConnectionClosedPill(),
          ],
        ],
      ),
      rule: Align(
        alignment: Alignment.centerLeft,
        child: ConnectionRuleBadge(
          type: entry.ruleType,
          payload: entry.rulePayload,
        ),
      ),
      chain: ConnectionPolicyText(
        text: entry.chainDisplay,
        policyKind: entry.policyKind,
        fontSize: 12,
      ),
      upload: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: Text(
          formatBytes(item.uploadBytes),
          maxLines: 1,
          style: MeridianTheme.mono(
            size: 12,
            color: closed
                ? mc.inkMuted.withValues(alpha: 0.72)
                : (item.uploadBytes == 0 ? mc.inkMuted : mc.inkSecondary),
            height: 1.2,
          ),
        ),
      ),
      download: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: Text(
          formatBytes(item.downloadBytes),
          maxLines: 1,
          style: MeridianTheme.mono(
            size: 12,
            color: closed
                ? mc.inkMuted.withValues(alpha: 0.72)
                : (item.downloadBytes == 0 ? mc.inkMuted : mc.inkSecondary),
            height: 1.2,
          ),
        ),
      ),
      age: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: Text(
          ageText,
          maxLines: 1,
          style: MeridianTheme.mono(
            size: 12,
            color: closed ? mc.inkMuted.withValues(alpha: 0.72) : mc.inkMuted,
            height: 1.2,
          ),
        ),
      ),
      method: Center(child: ConnectionMethodPill(method: entry.methodLabel)),
      actions: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          _CompactActionIcon(
            icon: Icons.add_moderator_rounded,
            tooltip: '快速添加分流规则',
            hoverColor: mc.accentSoft,
            iconColor: closed ? mc.inkMuted.withValues(alpha: 0.72) : null,
            onTap: onAddRule,
          ),
          const SizedBox(width: 4),
          _CompactActionIcon(
            icon: Icons.close_rounded,
            tooltip: '终止此连接',
            hoverColor: mc.dangerSoft,
            iconColor: closed ? mc.inkMuted.withValues(alpha: 0.45) : null,
            onTap: closed ? null : onClose,
          ),
        ],
      ),
    );

    return ColoredBox(
      color: rowBg,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          hoverColor: mc.surfaceHover,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: _kRowInset,
              vertical: 8,
            ),
            // 直接使用降饱和 alpha 前景色表达已关闭态，避免每行额外 saveLayer。
            child: columns,
          ),
        ),
      ),
    );
  }
}

/// 窄屏（<640px）无横向滚动的紧凑 M3 连接卡片。
class _ConnectionCompactCard extends StatelessWidget {
  const _ConnectionCompactCard({
    required this.entry,
    required this.ageText,
    required this.onClose,
    required this.onTap,
  });

  final ConnSortEntry entry;
  final String ageText;
  final VoidCallback onClose;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final colorScheme = theme.colorScheme;
    final item = entry.view.item;
    final closed = entry.view.closed;
    final hasProcess = entry.processKey.isNotEmpty;

    final cardBg = closed
        ? colorScheme.surfaceContainerLow.withValues(
            alpha: isGlass ? (isDark ? 0.34 : 0.5) : (isDark ? 0.55 : 0.7),
          )
        : (isGlass
              ? colorScheme.surface.withValues(alpha: isDark ? 0.48 : 0.72)
              : colorScheme.surface);

    final statsRow = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '↑ ${formatBytes(item.uploadBytes)}',
            maxLines: 1,
            style: MeridianTheme.mono(
              size: 12,
              color: closed ? mc.inkMuted.withValues(alpha: 0.76) : mc.signalUp,
              height: 1.2,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '↓ ${formatBytes(item.downloadBytes)}',
            maxLines: 1,
            style: MeridianTheme.mono(
              size: 12,
              color: closed ? mc.inkMuted.withValues(alpha: 0.76) : mc.accent,
              height: 1.2,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            ageText,
            maxLines: 1,
            style: MeridianTheme.mono(
              size: 12,
              color: closed ? mc.inkMuted.withValues(alpha: 0.76) : mc.inkMuted,
              height: 1.2,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            entry.timeFormatted,
            maxLines: 1,
            style: MeridianTheme.mono(
              size: 12,
              color: closed ? mc.inkMuted.withValues(alpha: 0.76) : mc.inkMuted,
              height: 1.2,
            ),
          ),
        ],
      ),
    );

    final cardContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ConnectionStatusDot(
                policyKind: entry.policyKind,
                network: item.network,
                method: entry.methodLabel,
                speed: entry.totalSpeed,
                closed: closed,
              ),
              const SizedBox(width: 8),
              ConnectionProcessBadge(
            label: entry.processDisplay,
            processPath: entry.processPath,
            size: 20,
          ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.destination,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeridianTheme.mono(
                    size: 12,
                    weight: FontWeight.w600,
                    color: closed
                        ? mc.inkMuted.withValues(alpha: 0.76)
                        : mc.inkPrimary,
                    height: 1.25,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ConnectionMethodPill(method: entry.methodLabel),
              const SizedBox(width: 4),
              _CompactActionIcon(
                icon: Icons.close_rounded,
                tooltip: '终止此连接',
                hoverColor: mc.dangerSoft,
                iconColor: closed ? mc.inkMuted.withValues(alpha: 0.45) : null,
                onTap: closed ? null : onClose,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Flexible(
                flex: 3,
                child: ConnectionRuleBadge(
                  type: entry.ruleType,
                  payload: entry.rulePayload,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 2,
                child: ConnectionPolicyText(
                  text: entry.chainDisplay,
                  policyKind: entry.policyKind,
                  fontSize: 12,
                ),
              ),
              if (closed) ...[
                const SizedBox(width: 8),
                const ConnectionClosedPill(),
              ],
            ],
          ),
          const SizedBox(height: 4),
          if (hasProcess)
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: Text(
                    entry.processKey,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: closed
                          ? mc.inkMuted.withValues(alpha: 0.76)
                          : mc.inkMuted,
                      height: 1.2,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 5,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: statsRow,
                  ),
                ),
              ],
            )
          else
            Align(
              alignment: Alignment.centerRight,
              child: statsRow,
            ),
        ],
      ),
    );

    final radius = BorderRadius.circular(MeridianTheme.radiusControl);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: radius,
        border: Border.all(
          color: isGlass
              ? Colors.white.withValues(alpha: isDark ? 0.14 : 0.55)
              : colorScheme.outlineVariant,
          width: isGlass ? 1.0 : 0.75,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: radius,
          hoverColor: mc.surfaceHover,
          onTap: onTap,
          child: cardContent,
        ),
      ),
    );
  }
}

/// 轻量行内小图标按钮（24×24），无每行动画器开销。
class _CompactActionIcon extends StatelessWidget {
  const _CompactActionIcon({
    required this.icon,
    required this.tooltip,
    required this.hoverColor,
    required this.onTap,
    this.iconColor,
  });

  final IconData icon;
  final String tooltip;
  final Color hoverColor;
  final VoidCallback? onTap;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(MeridianTheme.radiusBadge),
          hoverColor: onTap == null ? Colors.transparent : hoverColor,
          onTap: onTap,
          child: SizedBox(
            width: _kActionIconSize,
            height: _kActionIconSize,
            child: Center(
              child: Icon(
                icon,
                size: 14,
                color: iconColor ?? mc.inkMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
