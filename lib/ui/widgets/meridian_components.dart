import 'package:flutter/material.dart';

import '../theme/meridian_theme.dart';

/// 标记当前子树是否位于移动端压栈的二级页面内（外层已有 AppBar 标题）。
///
/// [MeridianPageHeader] 读取该标记后自动省略重复的主标题，只保留计数胶囊与
/// 操作按钮，避免移动端出现「AppBar 标题 + 页面大标题」双层堆叠。
class MeridianPushedRouteScope extends InheritedWidget {
  const MeridianPushedRouteScope({super.key, required super.child});

  static bool isPushed(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MeridianPushedRouteScope>() !=
      null;

  @override
  bool updateShouldNotify(MeridianPushedRouteScope oldWidget) => false;
}

/// Meridian 品牌标识：纯色圆角方块配合路由图标。
class MeridianBrandMark extends StatelessWidget {
  const MeridianBrandMark({super.key, this.size = 24});

  final double size;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: mc.accent,
        borderRadius: BorderRadius.circular(size * 0.26),
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.alt_route_rounded,
        size: size * 0.62,
        color: Colors.white,
      ),
    );
  }
}

/// 统一卡片容器：扁平表层、1px 发丝描边与克制圆角。
class MeridianCard extends StatelessWidget {
  const MeridianCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = 10,
    this.highlighted = false,
    this.highlightColor,
    this.backgroundGradient,
    this.backgroundColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool highlighted;
  final Color? highlightColor;
  final Gradient? backgroundGradient;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final activeBorderColor = (highlightColor ?? mc.accent).withValues(alpha: 0.45);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: backgroundGradient == null ? (backgroundColor ?? mc.surface) : null,
        gradient: backgroundGradient,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: highlighted ? activeBorderColor : mc.border,
          width: 1.0,
        ),
      ),
      child: child,
    );
  }
}

/// 统一页面顶部标题栏：标题、可选状态徽章、简洁说明与操作区。
///
/// 当页面被移动端压入带 AppBar 的二级路由（[MeridianPushedRouteScope]）时，
/// 省略与 AppBar 重复的大标题，仅保留徽章、说明或操作按钮。
class MeridianPageHeader extends StatelessWidget {
  const MeridianPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.badge,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final Widget? badge;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final pushed = MeridianPushedRouteScope.isPushed(context);
    if (pushed && badge == null && subtitle == null && actions.isEmpty) {
      return const SizedBox.shrink();
    }

    return Semantics(
      header: !pushed,
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (!pushed || badge != null || subtitle != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!pushed || badge != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!pushed)
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                              color: mc.inkPrimary,
                            ),
                          ),
                        ),
                      if (!pushed && badge != null) const SizedBox(width: 8),
                      ?badge,
                    ],
                  ),
                if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                  if (!pushed || badge != null) const SizedBox(height: 3),
                  Text(
                    subtitle!,
                    style: TextStyle(fontSize: 12, color: mc.inkMuted),
                  ),
                ],
              ],
            ),
          if (actions.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: actions,
            ),
        ],
      ),
    );
  }
}

/// 卡片内部区块标题：克制图标、标题、标签与右侧控件。
class MeridianSectionHeader extends StatelessWidget {
  const MeridianSectionHeader({
    super.key,
    required this.title,
    this.icon,
    this.iconColor,
    this.badge,
    this.trailing,
  });

  final String title;
  final IconData? icon;
  final Color? iconColor;
  final Widget? badge;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: 15, color: iconColor ?? mc.inkSecondary),
          const SizedBox(width: 7),
        ],
        // 窄屏（手机竖屏）下标题必须可收缩，否则 Row 会横向溢出。
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: mc.inkPrimary,
            ),
          ),
        ),
        if (badge != null) ...[
          const SizedBox(width: 8),
          Flexible(flex: 0, child: badge!),
        ],
        const Spacer(),
        if (trailing != null) Flexible(flex: 0, child: trailing!),
      ],
    );
  }
}

/// 紧凑胶囊徽章：用于端口、协议、计数、状态或延迟显示。
class MeridianPill extends StatelessWidget {
  const MeridianPill({
    super.key,
    required this.text,
    this.fg,
    this.bg,
    this.borderColor,
    this.icon,
    this.dotColor,
    this.mono = true,
  });

  final String text;
  final Color? fg;
  final Color? bg;
  final Color? borderColor;
  final IconData? icon;
  final Color? dotColor;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final resolvedFg = fg ?? mc.inkSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg ?? mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: borderColor ?? mc.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dotColor != null) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
          ] else if (icon != null) ...[
            Icon(icon, size: 12, color: resolvedFg),
            const SizedBox(width: 5),
          ],
          // 胶囊在窄屏里可能被挤，文字允许省略而不是撑破父级 Row。
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: mono
                  ? MeridianTheme.mono(
                      size: 11,
                      weight: FontWeight.w600,
                      color: resolvedFg,
                    )
                  : TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: resolvedFg,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 统一空状态视图：克制图标 + 标题 + 辅助说明 + 可选操作。
class MeridianEmptyState extends StatelessWidget {
  const MeridianEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.tone,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Color? tone;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 30, color: tone ?? mc.inkMuted),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 5),
                Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: mc.inkMuted,
                  ),
                ),
              ],
              if (action != null) ...[
                const SizedBox(height: 16),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
