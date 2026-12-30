import 'package:flutter/material.dart';

import '../theme/meridian_glass.dart';
import '../theme/meridian_motion.dart';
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

/// Meridian × sing-box 品牌标识：极简 M-Box 矢量绘制。
///
/// 融合 sing-box 等距立方体双盖+斜向封带与 Meridian 立体 M 字标及子午轴，
/// 24px~64px 下均保持像素级清晰度，零位图资源依赖。
class MeridianBrandMark extends StatelessWidget {
  const MeridianBrandMark({super.key, this.size = 24});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _MeridianBrandMarkPainter()),
    );
  }
}

class _MeridianBrandMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 512.0;
    canvas.save();
    canvas.scale(s, size.height / 512.0);

    final bgRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(0, 0, 512, 512),
      const Radius.circular(114),
    );
    final bgPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[Color(0xFF181A20), Color(0xFF0B0C0F)],
      ).createShader(const Rect.fromLTWH(0, 0, 512, 512));
    canvas.drawRRect(bgRect, bgPaint);

    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..color = const Color(0x26FFFFFF);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(6, 6, 500, 500),
        const Radius.circular(108),
      ),
      borderPaint,
    );

    void fillPoly(List<Offset> pts, Paint paint) {
      final path = Path()..addPolygon(pts, true);
      canvas.drawPath(path, paint);
    }

    // 外圈六边形骨架（sing-box 轮廓）
    final hexPath = Path()
      ..addPolygon(const <Offset>[
        Offset(256, 82),
        Offset(406, 169),
        Offset(406, 343),
        Offset(256, 430),
        Offset(106, 343),
        Offset(106, 169),
      ], true);
    canvas.drawPath(
      hexPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0x423B82F6),
    );

    // 顶面双半盒盖
    fillPoly(const <Offset>[
      Offset(256, 112),
      Offset(378, 182),
      Offset(342, 203),
      Offset(220, 133),
    ], Paint()..color = const Color(0xFFF8FAFC));
    fillPoly(const <Offset>[
      Offset(168, 163),
      Offset(290, 233),
      Offset(256, 253),
      Offset(134, 182),
    ], Paint()..color = const Color(0xFFCBD5E1));

    // sing-box 标志性斜向封带与右侧折角
    fillPoly(
      const <Offset>[
        Offset(184, 154),
        Offset(206, 141),
        Offset(328, 211),
        Offset(306, 224),
      ],
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFF60A5FA), Color(0xFF2563EB)],
        ).createShader(const Rect.fromLTRB(170, 130, 345, 275)),
    );
    fillPoly(const <Offset>[
      Offset(306, 224),
      Offset(328, 211),
      Offset(328, 274),
      Offset(306, 287),
    ], Paint()..color = const Color(0xFF1D4ED8));

    // 负空间等距立体 M 前两面
    fillPoly(const <Offset>[
      Offset(134, 196),
      Offset(174, 219),
      Offset(174, 352),
      Offset(134, 329),
    ], Paint()..color = const Color(0xFF94A3B8));
    fillPoly(const <Offset>[
      Offset(174, 219),
      Offset(256, 267),
      Offset(256, 315),
      Offset(174, 267),
    ], Paint()..color = const Color(0xFFE2E8F0));
    fillPoly(const <Offset>[
      Offset(378, 196),
      Offset(378, 329),
      Offset(338, 352),
      Offset(338, 219),
    ], Paint()..color = const Color(0xFFF1F5F9));
    fillPoly(const <Offset>[
      Offset(338, 219),
      Offset(338, 267),
      Offset(256, 315),
      Offset(256, 267),
    ], Paint()..color = const Color(0xFFFFFFFF));

    // 中央子午轴与南北极点
    canvas.drawLine(
      const Offset(256, 315),
      const Offset(256, 396),
      Paint()
        ..color = const Color(0xFF3B82F6)
        ..strokeWidth = 12
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      const Offset(256, 396),
      12,
      Paint()..color = const Color(0xFF60A5FA),
    );
    canvas.drawCircle(
      const Offset(256, 82),
      10,
      Paint()..color = const Color(0xFF38BDF8),
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Liquid Glass 模式下 [MeridianCard] 使用的表层类型。
///
/// - [solid]（默认）：零着色器实色卡片（[MeridianGlassSolidSurface]），适合密集滚动列表、表单与终端（Rule 1）。
/// - [glass]：折光玻璃卡片（[MeridianGlassSurface]），仅用于少量独立悬浮展示卡片，需显式指定。
enum MeridianCardSurface { glass, solid }

/// 统一卡片容器：M3 tonal surface 表层、1px 细描边与平滑高亮过渡。
/// Liquid Glass 模式下默认使用 [MeridianCardSurface.solid] 避免意外分配独立 BackdropFilterLayer。
class MeridianCard extends StatelessWidget {
  const MeridianCard({
    super.key,
    required this.child,
    this.padding = MeridianSpace.cardPadding,
    this.radius = MeridianRadius.lg,
    this.highlighted = false,
    this.highlightColor,
    this.backgroundGradient,
    this.backgroundColor,
    this.surface = MeridianCardSurface.solid,
    this.glassTier = MeridianGlassTier.primary,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool highlighted;
  final Color? highlightColor;
  final Gradient? backgroundGradient;
  final Color? backgroundColor;
  final MeridianCardSurface surface;
  final MeridianGlassTier glassTier;

  @override
  Widget build(BuildContext context) {
    if (context.isLiquidGlass && backgroundGradient == null) {
      if (surface == MeridianCardSurface.solid) {
        return MeridianGlassSolidSurface(
          padding: padding,
          radius: radius,
          highlighted: highlighted,
          highlightColor: highlightColor,
          backgroundColor: backgroundColor,
          tier: glassTier,
          child: child,
        );
      }
      return MeridianGlassSurface(
        padding: padding,
        radius: radius,
        highlighted: highlighted,
        highlightColor: highlightColor,
        backgroundColor: backgroundColor,
        child: child,
      );
    }
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final mc = context.mc;
    final accent = highlightColor ?? mc.accent;
    final activeBorderColor = accent.withValues(alpha: 0.48);
    final baseSurface = backgroundColor ?? colorScheme.surfaceContainerLow;
    final resolvedBg = backgroundGradient != null
        ? null
        : (highlighted && backgroundColor == null
              ? Color.alphaBlend(accent.withValues(alpha: 0.03), baseSurface)
              : baseSurface);
    return AnimatedContainer(
      duration: MeridianMotion.duration(context, MeridianMotion.short2),
      curve: MeridianMotion.standard,
      padding: padding,
      decoration: BoxDecoration(
        color: resolvedBg,
        gradient: backgroundGradient,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: highlighted ? activeBorderColor : colorScheme.outlineVariant,
          width: MeridianElevation.cardBorderWidth,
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
        spacing: MeridianSpace.sm,
        runSpacing: MeridianSpace.xs,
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
                              fontSize: MeridianTheme.isCompact(context)
                                  ? MeridianType.headline
                                  : MeridianType.display,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.55,
                              color: mc.inkPrimary,
                            ),
                          ),
                        ),
                      if (!pushed && badge != null) const SizedBox(width: 8),
                      ?badge,
                    ],
                  ),
                if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                  if (!pushed || badge != null)
                    const SizedBox(height: MeridianSpace.xxs),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      fontSize: MeridianType.body,
                      color: mc.inkMuted,
                    ),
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
        Expanded(
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: MeridianIconSize.md,
                  color: iconColor ?? mc.inkSecondary,
                ),
                const SizedBox(width: MeridianSpace.xs),
              ],
              // 窄屏（手机竖屏）下标题必须可收缩，且不与 Spacer 抢占 flex，
              // 确保右侧 trailing 始终贴齐卡片右缘。
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: MeridianType.title,
                    fontWeight: FontWeight.w600,
                    color: mc.inkPrimary,
                  ),
                ),
              ),
              if (badge != null) ...[
                const SizedBox(width: 8),
                Flexible(flex: 0, child: badge!),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 8), trailing!],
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
    this.mono = false,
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
      padding: const EdgeInsets.symmetric(
        horizontal: MeridianSpace.xs,
        vertical: MeridianSpace.xxs,
      ),
      decoration: BoxDecoration(
        color: bg ?? mc.surfaceRecessed,
        borderRadius: MeridianRadius.rFull,
        border: borderColor == null ? null : Border.all(color: borderColor!),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dotColor != null) ...[
            Container(
              width: MeridianSpace.xs,
              height: MeridianSpace.xs,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: MeridianSpace.xxs),
          ] else if (icon != null) ...[
            Icon(icon, size: MeridianIconSize.xs, color: resolvedFg),
            const SizedBox(width: MeridianSpace.xxs),
          ],
          // 胶囊在窄屏里可能被挤，文字允许省略而不是撑破父级 Row。
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: mono
                  ? MeridianTheme.mono(
                      size: MeridianType.label,
                      weight: FontWeight.w600,
                      color: resolvedFg,
                    )
                  : TextStyle(
                      fontSize: MeridianType.label,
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
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final badgeColor = tone == null
        ? colorScheme.primaryContainer
        : tone!.withValues(alpha: 0.12);
    final iconColor = tone ?? colorScheme.onPrimaryContainer;
    final body = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: MeridianSpace.allLg,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: badgeColor,
                ),
                child: Icon(
                  icon,
                  size: MeridianIconSize.hero,
                  color: iconColor,
                ),
              ),
              const SizedBox(height: MeridianSpace.md),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: MeridianType.title,
                  fontWeight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: MeridianSpace.xxs),
                Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: MeridianType.body,
                    height: 1.5,
                    color: mc.inkMuted,
                  ),
                ),
              ],
              if (action != null) ...[
                const SizedBox(height: MeridianSpace.md),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
    final duration = MeridianMotion.duration(context, MeridianMotion.medium1);
    if (duration == Duration.zero) {
      return body;
    }
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: duration,
      curve: MeridianMotion.emphasizedDecelerate,
      child: body,
      builder: (context, value, child) => Opacity(
        opacity: value.clamp(0.0, 1.0),
        child: child,
      ),
    );
  }
}

class MeridianFilterChip extends StatelessWidget {
  const MeridianFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
  });
  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: MeridianType.label,
          fontWeight: FontWeight.w600,
          color: selected
              ? colorScheme.onSecondaryContainer
              : colorScheme.onSurfaceVariant,
        ),
      ),
      selected: selected,
      onSelected: (_) => onSelected(),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      mouseCursor: SystemMouseCursors.click,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(
        horizontal: MeridianSpace.xs,
        vertical: MeridianSpace.xxs,
      ),
      shape: const RoundedRectangleBorder(borderRadius: MeridianRadius.rSm),
      side: selected
          ? BorderSide(color: colorScheme.primary.withValues(alpha: 0.25))
          : BorderSide(color: colorScheme.outlineVariant),
      color: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return colorScheme.secondaryContainer;
        }
        if (states.contains(WidgetState.hovered) ||
            states.contains(WidgetState.focused)) {
          return mc.surfaceHover;
        }
        return mc.surfaceRecessed;
      }),
    );
  }
}
