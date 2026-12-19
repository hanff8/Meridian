import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../core/models/app_settings.dart';
import 'meridian_theme.dart';

/// 传递当前应用的视觉风格（Material 3 / Liquid Glass）与玻璃背景氛围。
class MeridianThemeStyleScope extends InheritedWidget {
  const MeridianThemeStyleScope({
    super.key,
    required this.visualStyle,
    required this.glassBackdrop,
    required super.child,
  });

  final AppVisualStyle visualStyle;
  final LiquidGlassBackdrop glassBackdrop;

  static MeridianThemeStyleScope? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<MeridianThemeStyleScope>();
  }

  @override
  bool updateShouldNotify(MeridianThemeStyleScope oldWidget) {
    return visualStyle != oldWidget.visualStyle ||
        glassBackdrop != oldWidget.glassBackdrop;
  }
}

extension MeridianGlassContextExt on BuildContext {
  AppVisualStyle get visualStyle =>
      MeridianThemeStyleScope.maybeOf(this)?.visualStyle ??
      AppVisualStyle.material3;

  LiquidGlassBackdrop get glassBackdrop =>
      MeridianThemeStyleScope.maybeOf(this)?.glassBackdrop ??
      LiquidGlassBackdrop.aurora;

  bool get isLiquidGlass => visualStyle == AppVisualStyle.liquidGlass;
}

/// 静态渐变色盘定义，避免任何无限动画占用渲染线程。
@immutable
class MeridianBackdropPalette {
  const MeridianBackdropPalette({
    required this.baseColors,
    required this.primaryGlow,
    required this.secondaryGlow,
    required this.tertiaryGlow,
  });

  final List<Color> baseColors;
  final Color primaryGlow;
  final Color secondaryGlow;
  final Color tertiaryGlow;

  static MeridianBackdropPalette of(
    LiquidGlassBackdrop backdrop, {
    required bool dark,
  }) {
    if (dark) {
      return switch (backdrop) {
        LiquidGlassBackdrop.aurora => const MeridianBackdropPalette(
          baseColors: [
            Color(0xFF07111F),
            Color(0xFF0B1C30),
            Color(0xFF0C1526),
          ],
          primaryGlow: Color(0x4512B8A6),
          secondaryGlow: Color(0x402D6BFF),
          tertiaryGlow: Color(0x305850EC),
        ),
        LiquidGlassBackdrop.ocean => const MeridianBackdropPalette(
          baseColors: [
            Color(0xFF071324),
            Color(0xFF0B2442),
            Color(0xFF0B172B),
          ],
          primaryGlow: Color(0x482B8CFF),
          secondaryGlow: Color(0x4006B6D4),
          tertiaryGlow: Color(0x2E38BDF8),
        ),
        LiquidGlassBackdrop.amethyst => const MeridianBackdropPalette(
          baseColors: [
            Color(0xFF100B21),
            Color(0xFF1B1336),
            Color(0xFF0E1024),
          ],
          primaryGlow: Color(0x448B5CF6),
          secondaryGlow: Color(0x383B82F6),
          tertiaryGlow: Color(0x33D946EF),
        ),
        LiquidGlassBackdrop.slate => const MeridianBackdropPalette(
          baseColors: [
            Color(0xFF0D1117),
            Color(0xFF141B24),
            Color(0xFF0F141C),
          ],
          primaryGlow: Color(0x36475569),
          secondaryGlow: Color(0x2E3B82F6),
          tertiaryGlow: Color(0x2464748B),
        ),
      };
    }

    return switch (backdrop) {
      LiquidGlassBackdrop.aurora => const MeridianBackdropPalette(
        baseColors: [
          Color(0xFFE9F4F7),
          Color(0xFFEDF2FC),
          Color(0xFFF3F6FC),
        ],
        primaryGlow: Color(0x3B2DD4BF),
        secondaryGlow: Color(0x335B8CFF),
        tertiaryGlow: Color(0x29818CF8),
      ),
      LiquidGlassBackdrop.ocean => const MeridianBackdropPalette(
        baseColors: [
          Color(0xFFE4F0FF),
          Color(0xFFE9F6FB),
          Color(0xFFF2F7FD),
        ],
        primaryGlow: Color(0x403B82F6),
        secondaryGlow: Color(0x3822D3EE),
        tertiaryGlow: Color(0x2E60A5FA),
      ),
      LiquidGlassBackdrop.amethyst => const MeridianBackdropPalette(
        baseColors: [
          Color(0xFFF1ECFF),
          Color(0xFFEFF2FD),
          Color(0xFFF7F2FC),
        ],
        primaryGlow: Color(0x38A78BFA),
        secondaryGlow: Color(0x3060A5FA),
        tertiaryGlow: Color(0x2CE879F9),
      ),
      LiquidGlassBackdrop.slate => const MeridianBackdropPalette(
        baseColors: [
          Color(0xFFE6ECF4),
          Color(0xFFECEFF4),
          Color(0xFFF4F6FA),
        ],
        primaryGlow: Color(0x3394A3B8),
        secondaryGlow: Color(0x2860A5FA),
        tertiaryGlow: Color(0x26CBD5E1),
      ),
    };
  }
}

/// Liquid Glass 主题使用的静态多层环境渐变背景。
///
/// 不包含任何 `AnimationController.repeat()` 或 Ticker，避免无意义功耗与测试阻塞。
class MeridianGlassBackground extends StatelessWidget {
  const MeridianGlassBackground({
    super.key,
    required this.backdrop,
    required this.dark,
    this.child,
  });

  final LiquidGlassBackdrop backdrop;
  final bool dark;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final palette = MeridianBackdropPalette.of(backdrop, dark: dark);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: palette.baseColors,
        ),
      ),
      child: Stack(
        fit: child == null ? StackFit.expand : StackFit.passthrough,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.82, -0.78),
                    radius: 1.05,
                    colors: [
                      palette.primaryGlow,
                      palette.primaryGlow.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.88, -0.35),
                    radius: 0.95,
                    colors: [
                      palette.secondaryGlow,
                      palette.secondaryGlow.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.15, 0.92),
                    radius: 1.1,
                    colors: [
                      palette.tertiaryGlow,
                      palette.tertiaryGlow.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          ?child,
        ],
      ),
    );
  }
}

/// 统一的 Liquid Glass 表面封装，基于 `liquid_glass_widgets` 0.18.1 的 [GlassCard]。
///
/// 默认使用 [GlassQuality.standard]（轻量片元着色器，Skia/Impeller/Web 通用），
/// 并在缺少着色器预热的测试环境中自动降级到毛玻璃渲染。
class MeridianGlassSurface extends StatelessWidget {
  const MeridianGlassSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = MeridianTheme.radiusCard,
    this.highlighted = false,
    this.highlightColor,
    this.backgroundColor,
    this.borderColor,
    this.quality = GlassQuality.standard,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool highlighted;
  final Color? highlightColor;
  final Color? backgroundColor;
  final Color? borderColor;
  final GlassQuality quality;

  static LiquidGlassSettings settingsFor({
    required bool dark,
    required Color accent,
    bool highlighted = false,
    Color? tintColor,
  }) {
    final baseTint = tintColor ??
        (dark
            ? Color.alphaBlend(
                accent.withValues(alpha: highlighted ? 0.09 : 0.02),
                const Color(0x9E131D30),
              )
            : Color.alphaBlend(
                accent.withValues(alpha: highlighted ? 0.07 : 0.0),
                const Color(0xB8FFFFFF),
              ));
    return LiquidGlassSettings(
      blur: dark ? 14 : 16,
      thickness: highlighted ? 22 : 16,
      refractiveIndex: 1.18,
      saturation: dark ? 1.35 : 1.22,
      lightIntensity: dark ? 0.42 : 0.55,
      ambientStrength: dark ? 0.12 : 0.18,
      glowIntensity: highlighted ? 0.85 : 0.55,
      shadowElevation: dark ? 0.0 : (highlighted ? 1.1 : 0.7),
      whitenStrength: dark ? 0.02 : 0.08,
      whitenGated: !dark,
      glassColor: baseTint,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final mc = context.mc;
    final accent = highlightColor ?? mc.accent;
    final rimColor = borderColor ??
        (highlighted
            ? accent.withValues(alpha: dark ? 0.58 : 0.48)
            : (dark
                  ? Colors.white.withValues(alpha: 0.14)
                  : Colors.white.withValues(alpha: 0.76)));

    final tint = backgroundColor?.withValues(alpha: dark ? 0.68 : 0.76);

    return GlassCard(
      padding: EdgeInsets.zero,
      useOwnLayer: true,
      quality: quality,
      clipBehavior: Clip.antiAlias,
      shape: LiquidRoundedSuperellipse(borderRadius: radius),
      settings: settingsFor(
        dark: dark,
        accent: accent,
        highlighted: highlighted,
        tintColor: tint,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: rimColor, width: 1.0),
        ),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}
