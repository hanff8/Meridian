import 'package:flutter/material.dart';

import '../../theme/meridian_glass.dart';
import '../../theme/meridian_motion.dart';
import '../../theme/meridian_theme.dart';
import 'connection_badges.dart';
import 'connection_models.dart';

/// 实时连接左侧分组筛选栏（Master-Detail 布局的 Master 面板）。
///
/// 顶部提供「按客户端 / 按主机名」分段切换，下方依次展示「请求」（全部汇总）
/// 与「本地程序 / 目标主机」高频列表；采用轻量 `Material` + `InkWell`，
/// 不为列表行创建常驻 `AnimationController`。
class ConnectionFacetSidebar extends StatelessWidget {
  const ConnectionFacetSidebar({
    super.key,
    required this.facetMode,
    required this.onFacetModeChanged,
    required this.facets,
    required this.selectedKey,
    required this.onSelectKey,
    this.width = 216,
  });

  final ConnectionFacetMode facetMode;
  final ValueChanged<ConnectionFacetMode> onFacetModeChanged;
  final List<ConnectionFacetItem> facets;
  final String selectedKey;
  final ValueChanged<String> onSelectKey;
  final double width;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final radius = BorderRadius.circular(MeridianTheme.radiusCard);
    final bgColor = isGlass
        ? colorScheme.surfaceContainerLow.withValues(
            alpha: isDark ? 0.56 : 0.72,
          )
        : colorScheme.surfaceContainerLow;
    final borderColor = isGlass
        ? Colors.white.withValues(alpha: isDark ? 0.14 : 0.56)
        : colorScheme.outlineVariant.withValues(alpha: 0.78);

    return SizedBox(
      width: width,
      child: ClipRRect(
        borderRadius: radius,
        child: Container(
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: radius,
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: borderColor, width: 1),
          ),
          child: _ConnectionFacetContent(
            facetMode: facetMode,
            onFacetModeChanged: onFacetModeChanged,
            facets: facets,
            selectedKey: selectedKey,
            onSelectKey: onSelectKey,
          ),
        ),
      ),
    );
  }
}

/// 窄屏 / 移动端底部弹出分组筛选面板。
///
/// 支持在面板内直接切换「按客户端 / 按主机名」；点击任意筛选项后自动收起并回调 [onSelectKey]。
Future<void> showConnectionFacetSheet({
  required BuildContext context,
  required ConnectionFacetMode facetMode,
  required ValueChanged<ConnectionFacetMode> onFacetModeChanged,
  required List<ConnectionFacetItem> facets,
  required String selectedKey,
  required ValueChanged<String> onSelectKey,
  List<ConnectionFacetItem> Function(ConnectionFacetMode mode)? facetsForMode,
}) {
  final colorScheme = Theme.of(context).colorScheme;
  var currentMode = facetMode;
  var currentKey = selectedKey;

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: colorScheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) {
      final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.75;
      return StatefulBuilder(
        builder: (context, setSheetState) {
          final visibleFacets = facetsForMode != null
              ? facetsForMode(currentMode)
              : facets;
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: _ConnectionFacetContent(
                facetMode: currentMode,
                facets: visibleFacets,
                selectedKey: currentKey,
                onFacetModeChanged: (nextMode) {
                  if (nextMode == currentMode) return;
                  setSheetState(() {
                    currentMode = nextMode;
                    currentKey = '';
                  });
                  onFacetModeChanged(nextMode);
                },
                onSelectKey: (nextKey) {
                  Navigator.of(sheetContext).pop();
                  onSelectKey(nextKey);
                },
              ),
            ),
          );
        },
      );
    },
  );
}

class _ConnectionFacetContent extends StatelessWidget {
  const _ConnectionFacetContent({
    required this.facetMode,
    required this.onFacetModeChanged,
    required this.facets,
    required this.selectedKey,
    required this.onSelectKey,
  });

  final ConnectionFacetMode facetMode;
  final ValueChanged<ConnectionFacetMode> onFacetModeChanged;
  final List<ConnectionFacetItem> facets;
  final String selectedKey;
  final ValueChanged<String> onSelectKey;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final allItems = <ConnectionFacetItem>[];
    final detailItems = <ConnectionFacetItem>[];
    for (final item in facets) {
      if (item.isAll) {
        allItems.add(item);
      } else {
        detailItems.add(item);
      }
    }

    final isHost = facetMode == ConnectionFacetMode.host;
    final groupTitle = isHost ? '目标主机' : '本地程序';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
          child: _FacetModeToggle(
            mode: facetMode,
            onChanged: onFacetModeChanged,
          ),
        ),
        if (allItems.isNotEmpty) ...[
          _SectionHeader(title: '请求', color: mc.inkMuted),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in allItems)
                  _FacetRow(
                    item: item,
                    selected: selectedKey == item.key,
                    isHost: isHost,
                    onTap: () => onSelectKey(item.key),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        _SectionHeader(title: groupTitle, color: mc.inkMuted),
        Expanded(
          child: detailItems.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 16,
                  ),
                  child: Text(
                    isHost ? '暂无主机记录' : '暂无客户端记录',
                    style: TextStyle(fontSize: 12, color: mc.inkMuted),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                  itemExtent: 38,
                  itemCount: detailItems.length,
                  itemBuilder: (context, index) {
                    final item = detailItems[index];
                    return _FacetRow(
                      item: item,
                      selected: selectedKey == item.key,
                      isHost: isHost,
                      onTap: () => onSelectKey(item.key),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _FacetModeToggle extends StatelessWidget {
  const _FacetModeToggle({required this.mode, required this.onChanged});

  final ConnectionFacetMode mode;
  final ValueChanged<ConnectionFacetMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final duration = MeridianMotion.duration(context, MeridianMotion.short2);

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: isGlass
            ? colorScheme.surfaceContainerHighest.withValues(
                alpha: isDark ? 0.48 : 0.68,
              )
            : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(MeridianTheme.radiusControl),
      ),
      child: Row(
        children: [
          for (final option in ConnectionFacetMode.values)
            Expanded(
              child: _ToggleSegment(
                label: option.label,
                selected: option == mode,
                duration: duration,
                onTap: () => onChanged(option),
              ),
            ),
        ],
      ),
    );
  }
}

class _ToggleSegment extends StatelessWidget {
  const _ToggleSegment({
    required this.label,
    required this.selected,
    required this.duration,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;

    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: duration,
          curve: MeridianMotion.standardDecelerate,
          height: 28,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: selected ? colorScheme.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(MeridianTheme.radiusBadge),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? colorScheme.onPrimary : mc.inkSecondary,
              height: 1.15,
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.color});

  final String title;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
      child: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

class _FacetRow extends StatelessWidget {
  const _FacetRow({
    required this.item,
    required this.selected,
    required this.isHost,
    required this.onTap,
  });

  final ConnectionFacetItem item;
  final bool selected;
  final bool isHost;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final bgColor = selected
        ? colorScheme.secondaryContainer
        : Colors.transparent;
    final fgColor = selected ? colorScheme.onSecondaryContainer : mc.inkPrimary;
    final countColor = selected
        ? colorScheme.onSecondaryContainer.withValues(alpha: 0.8)
        : mc.inkMuted;

    final Widget leading;
    if (item.isAll) {
      leading = Container(
        width: 20,
        height: 20,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? colorScheme.onSecondaryContainer.withValues(alpha: 0.12)
              : colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Icon(
          isHost ? Icons.public_rounded : Icons.layers_rounded,
          size: 13,
          color: selected ? colorScheme.onSecondaryContainer : mc.inkSecondary,
        ),
      );
    } else {
      leading = ConnectionProcessBadge(
        label: item.label,
        size: 20,
        isHost: isHost && !item.isUnknown,
        processPath: item.processPath,
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Material(
        color: bgColor,
        borderRadius: BorderRadius.circular(MeridianTheme.radiusBadge),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(MeridianTheme.radiusBadge),
          child: SizedBox(
            height: 36,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  leading,
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: fgColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${item.count}',
                    style: MeridianTheme.mono(
                      size: 11,
                      weight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: countColor,
                      height: 1.1,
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
