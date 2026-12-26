import 'package:flutter/material.dart';

import '../theme/meridian_theme.dart';
import 'region_flag_badge.dart';
import 'strategy_group_icons.dart';

final Map<String, IconData> _customIconByKey = <String, IconData>{
  for (final option in kStrategyGroupIcons) option.key: option.icon,
};

/// 统一的策略组 / 出站头像组件，按以下优先级解析展示内容：
/// 1. 用户设置的自定义图标 key（命中内置图标目录）
/// 2. 地区矢量国旗徽章（[resolveRegionCodeForGroup]，可选回退 [resolveRegionCodeForTag]）
/// 3. 默认策略组图标（[resolveStrategyGroupIcon]）
class StrategyGroupAvatar extends StatelessWidget {
  const StrategyGroupAvatar({
    super.key,
    required this.tag,
    this.customIconKey,
    this.groupType,
    this.size = 38,
    this.borderRadius = 12,
    this.backgroundColor,
    this.iconColor,
    this.borderColor,
    this.useTagFallback = true,
  });

  final String tag;
  final String? customIconKey;
  final String? groupType;
  final double size;
  final double borderRadius;
  final Color? backgroundColor;
  final Color? iconColor;
  final Color? borderColor;
  final bool useTagFallback;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final trimmedKey = customIconKey?.trim() ?? '';
    final customIcon = trimmedKey.isNotEmpty
        ? _customIconByKey[trimmedKey]
        : null;
    final iconSize = (size * 0.5).clamp(14.0, 24.0);
    final bg = backgroundColor ?? mc.accentSoft;
    final fg = iconColor ?? mc.accent;

    Widget iconBox(IconData icon) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(borderRadius),
          border: borderColor == null ? null : Border.all(color: borderColor!),
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: iconSize, color: fg),
      );
    }

    if (customIcon != null) {
      return iconBox(customIcon);
    }

    final regionCode =
        resolveRegionCodeForGroup(tag) ??
        (useTagFallback ? resolveRegionCodeForTag(tag) : null);
    if (regionCode != null) {
      return RegionFlagBadge(
        regionCode: regionCode,
        size: size,
        borderRadius: borderRadius,
      );
    }

    final lowerType = groupType?.trim().toLowerCase() ?? '';
    final isSelectable =
        lowerType.isEmpty || lowerType == 'selector' || lowerType == 'select';
    return iconBox(
      resolveStrategyGroupIcon(
        groupName: tag,
        isSelectable: isSelectable,
        customIconKey: null,
      ),
    );
  }
}
