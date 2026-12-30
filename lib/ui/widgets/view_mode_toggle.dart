import 'package:flutter/material.dart';

import '../theme/meridian_glass.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';

/// 轻量内存布局模式回退缓存，供独立运行或合并前保留视图切换状态。
class LayoutGridModeMemory {
  LayoutGridModeMemory._();

  static final Map<String, bool> _modes = <String, bool>{};

  static bool isGrid(String key, {bool fallback = false}) =>
      _modes[key] ?? fallback;

  static void setGrid(String key, bool value) {
    _modes[key] = value;
  }

  static void clear() {
    _modes.clear();
  }
}

/// 紧凑的列表 / 网格视图切换器（兼容 Material 3 与 Liquid Glass，无嵌套模糊层）。
class MeridianViewModeToggle extends StatelessWidget {
  const MeridianViewModeToggle({
    super.key,
    required this.isGrid,
    required this.onChanged,
  });

  final bool isGrid;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final colorScheme = Theme.of(context).colorScheme;
    final isGlass = context.isLiquidGlass;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final trackBg = isGlass
        ? (isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.white.withValues(alpha: 0.56))
        : colorScheme.surfaceContainerLow;
    final trackBorder = isGlass
        ? (isDark
              ? Colors.white.withValues(alpha: 0.14)
              : Colors.white.withValues(alpha: 0.78))
        : mc.border;

    return Container(
      height: 36,
      padding: MeridianSpace.allXxs,
      decoration: BoxDecoration(
        color: trackBg,
        borderRadius: MeridianRadius.rMd,
        border: Border.all(color: trackBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SegmentButton(
            tooltip: '列表视图',
            icon: Icons.view_list_rounded,
            selected: !isGrid,
            onTap: () {
              if (isGrid) onChanged(false);
            },
          ),
          const SizedBox(width: MeridianSpace.xxs),
          _SegmentButton(
            tooltip: '网格视图',
            icon: Icons.grid_view_rounded,
            selected: isGrid,
            onTap: () {
              if (!isGrid) onChanged(true);
            },
          ),
        ],
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    required this.tooltip,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final isGlass = context.isLiquidGlass;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeBg = isGlass
        ? (isDark
              ? mc.accent.withValues(alpha: 0.28)
              : mc.accent.withValues(alpha: 0.14))
        : mc.accentSoft;

    return Semantics(
      selected: selected,
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: MeridianRadius.rSm,
            onTap: onTap,
            child: AnimatedContainer(
              duration: MeridianMotion.duration(context, MeridianMotion.short2),
              curve: MeridianMotion.standard,
              width: 32,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? activeBg : Colors.transparent,
                borderRadius: MeridianRadius.rSm,
              ),
              child: Icon(
                icon,
                size: MeridianIconSize.sm,
                color: selected ? mc.accent : mc.inkSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
