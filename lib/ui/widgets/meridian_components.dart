import 'package:flutter/material.dart';

import '../theme/meridian_theme.dart';

/// Meridian 品牌标识：渐变圆角方块配合路由图标与柔和环境阴影。
class MeridianBrandMark extends StatelessWidget {
  const MeridianBrandMark({super.key, this.size = 26});

  final double size;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [mc.accent, mc.accentEnd],
        ),
        borderRadius: BorderRadius.circular(size * 0.27),
        boxShadow: [
          BoxShadow(
            color: mc.accent.withValues(alpha: 0.32),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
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

/// 统一卡片容器：柔和投影、精细发丝描边、可选高亮状态与环境渐变。
class MeridianCard extends StatelessWidget {
  const MeridianCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.radius = 14,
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
          width: highlighted ? 1.2 : 1.0,
        ),
        boxShadow: MeridianTheme.cardShadowFor(mc),
      ),
      child: child,
    );
  }
}

/// 统一页面顶部标题栏：标题、可选状态徽章、副标题与操作区。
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
    return Semantics(
      header: true,
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                      color: mc.inkPrimary,
                    ),
                  ),
                  if (badge != null) ...[
                    const SizedBox(width: 10),
                    badge!,
                  ],
                ],
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 3),
                Text(
                  subtitle!,
                  style: TextStyle(fontSize: 12.5, color: mc.inkSecondary),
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

/// 卡片内部区块标题：可选图标徽章、标题、标签与右侧控件。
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
    final tint = iconColor ?? mc.accent;
    return Row(
      children: [
        if (icon != null) ...[
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(7),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 15, color: tint),
          ),
          const SizedBox(width: 9),
        ],
        // 窄屏（手机竖屏）下标题必须可收缩，否则 Row 会横向溢出。
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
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

/// 统一空状态视图：圆角图标徽章 + 标题 + 辅助说明 + 可选操作。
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
    final tint = tone ?? mc.accent;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: tint.withValues(alpha: 0.22)),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 26, color: tint),
              ),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: mc.inkPrimary,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 6),
                Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: mc.inkSecondary,
                  ),
                ),
              ],
              if (action != null) ...[
                const SizedBox(height: 18),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
