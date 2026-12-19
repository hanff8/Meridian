import 'dart:math' as math;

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

/// 全局 [GlassThemeData] 构建器，为未显式覆盖参数的基础玻璃组件提供一致光学参数。
///
/// 遵循质量分级原则（Rule 5）：[GlassThemeVariant.quality] 保持 `null`，
/// 让导航栏/悬浮控制层/交互指示器保留各自的 [GlassQuality.premium] 默认质量，
/// 而滚动列表与表单内容卡片使用 [MeridianGlassSolidSurface] 零着色器实色卡片。
///
/// 在 `liquid_glass_widgets 0.18.1` 中，[GlassThemeData.variantFor] 仅读取
/// `MediaQuery.platformBrightnessOf`；传入 [dark] 时会将对应变体镜像写入
/// `light` 与 `dark` 两个槽位，确保始终跟随 Meridian 应用内明暗切换。
class MeridianGlassTheme {
  const MeridianGlassTheme._();

  static const GlassThemeVariant lightVariant = GlassThemeVariant(
    borderRadius: MeridianTheme.radiusCard,
    settings: GlassThemeSettings(
      glassColor: Color(0x94FFFFFF),
      thickness: 18.0,
      blur: 16.0,
      refractiveIndex: 1.22,
      saturation: 1.32,
      lightAngle: GlassDefaults.lightAngle,
      lightIntensity: 0.72,
      ambientStrength: 0.24,
      chromaticAberration: 0.02,
      specularSharpness: GlassSpecularSharpness.medium,
    ),
    glowColors: GlassGlowColors.fallback,
  );

  static const GlassThemeVariant darkVariant = GlassThemeVariant(
    borderRadius: MeridianTheme.radiusCard,
    settings: GlassThemeSettings(
      glassColor: Color(0x7A111C30),
      thickness: 18.0,
      blur: 14.0,
      refractiveIndex: 1.22,
      saturation: 1.42,
      lightAngle: GlassDefaults.lightAngle,
      lightIntensity: 0.58,
      ambientStrength: 0.16,
      chromaticAberration: 0.02,
      specularSharpness: GlassSpecularSharpness.medium,
    ),
    glowColors: GlassGlowColors.fallback,
  );

  static GlassThemeData themeData({bool? dark}) {
    if (dark != null) {
      final activeVariant = dark ? darkVariant : lightVariant;
      return GlassThemeData(light: activeVariant, dark: activeVariant);
    }
    return const GlassThemeData(
      light: lightVariant,
      dark: darkVariant,
    );
  }
}

/// 静态渐变色盘定义，避免任何无限动画占用渲染线程。
///
/// 采用更深邃且富有宝石光泽的色阶与辉光，使通透玻璃在亮/暗双模式下都能呈现清晰的折光层次，
/// 同时维持前景文字的高对比可读性。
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
            Color(0xFF040D1B),
            Color(0xFF08223A),
            Color(0xFF0A1229),
          ],
          primaryGlow: Color(0x7A0FD4BA),
          secondaryGlow: Color(0x702B6BFF),
          tertiaryGlow: Color(0x5A6D4AFF),
        ),
        LiquidGlassBackdrop.ocean => const MeridianBackdropPalette(
          baseColors: [
            Color(0xFF041022),
            Color(0xFF072B54),
            Color(0xFF081A36),
          ],
          primaryGlow: Color(0x7A258BFF),
          secondaryGlow: Color(0x7006C2DE),
          tertiaryGlow: Color(0x5738BDF8),
        ),
        LiquidGlassBackdrop.amethyst => const MeridianBackdropPalette(
          baseColors: [
            Color(0xFF0E0721),
            Color(0xFF211044),
            Color(0xFF0B122E),
          ],
          primaryGlow: Color(0x789353FF),
          secondaryGlow: Color(0x663B82F6),
          tertiaryGlow: Color(0x5CE040FB),
        ),
        LiquidGlassBackdrop.slate => const MeridianBackdropPalette(
          baseColors: [
            Color(0xFF0A101A),
            Color(0xFF132033),
            Color(0xFF0D1522),
          ],
          primaryGlow: Color(0x635B7499),
          secondaryGlow: Color(0x5A3B82F6),
          tertiaryGlow: Color(0x47748BAA),
        ),
      };
    }

    return switch (backdrop) {
      LiquidGlassBackdrop.aurora => const MeridianBackdropPalette(
        baseColors: [
          Color(0xFFD1EFEF),
          Color(0xFFDCE7FE),
          Color(0xFFEAE8FD),
        ],
        primaryGlow: Color(0x6614B8A6),
        secondaryGlow: Color(0x5C3B82F6),
        tertiaryGlow: Color(0x4F7C6FF6),
      ),
      LiquidGlassBackdrop.ocean => const MeridianBackdropPalette(
        baseColors: [
          Color(0xFFCEE5FF),
          Color(0xFFD2F0FA),
          Color(0xFFE1EEFF),
        ],
        primaryGlow: Color(0x662563EB),
        secondaryGlow: Color(0x6106B6D4),
        tertiaryGlow: Color(0x5238BDF8),
      ),
      LiquidGlassBackdrop.amethyst => const MeridianBackdropPalette(
        baseColors: [
          Color(0xFFE4D8FF),
          Color(0xFFDDE5FF),
          Color(0xFFF3DBFA),
        ],
        primaryGlow: Color(0x638B5CF6),
        secondaryGlow: Color(0x544F8CFF),
        tertiaryGlow: Color(0x4DD946EF),
      ),
      LiquidGlassBackdrop.slate => const MeridianBackdropPalette(
        baseColors: [
          Color(0xFFD5E0EE),
          Color(0xFFDCE4EF),
          Color(0xFFE8EEF7),
        ],
        primaryGlow: Color(0x5764748B),
        secondaryGlow: Color(0x4D3B82F6),
        tertiaryGlow: Color(0x4294A3B8),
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
                    radius: 0.98,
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
                    center: const Alignment(0.12, 0.92),
                    radius: 1.12,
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

/// 轻量级方向性镜面高光描边（左上受光高光 → 右下柔和衰减）。
///
/// 通过 `CustomPaint.foregroundPainter` 零额外布局开销绘制在玻璃外缘，
/// 增强折光玻璃的厚度与立体边界感。
class MeridianSpecularRim extends StatelessWidget {
  const MeridianSpecularRim({
    super.key,
    required this.child,
    this.radius = MeridianTheme.radiusCard,
    this.dark = false,
    this.highlighted = false,
    this.accent,
    this.borderColor,
    this.strokeWidth,
  });

  final Widget child;
  final double radius;
  final bool dark;
  final bool highlighted;
  final Color? accent;
  final Color? borderColor;
  final double? strokeWidth;

  @override
  Widget build(BuildContext context) {
    final effectiveStroke = strokeWidth ?? (highlighted ? 1.25 : 1.0);
    final Color topLeftColor;
    final Color midColor;
    final Color bottomRightColor;

    if (borderColor != null) {
      topLeftColor = borderColor!;
      midColor = borderColor!.withValues(alpha: borderColor!.a * 0.55);
      bottomRightColor = borderColor!.withValues(alpha: borderColor!.a * 0.28);
    } else if (highlighted && accent != null) {
      topLeftColor = accent!.withValues(alpha: dark ? 0.72 : 0.62);
      midColor = Color.lerp(
        accent!,
        Colors.white,
        dark ? 0.18 : 0.45,
      )!.withValues(alpha: dark ? 0.34 : 0.42);
      bottomRightColor = accent!.withValues(alpha: dark ? 0.18 : 0.16);
    } else {
      topLeftColor = dark
          ? Colors.white.withValues(alpha: 0.34)
          : Colors.white.withValues(alpha: 0.92);
      midColor = dark
          ? Colors.white.withValues(alpha: 0.10)
          : Colors.white.withValues(alpha: 0.46);
      bottomRightColor = dark
          ? Colors.white.withValues(alpha: 0.04)
          : Colors.white.withValues(alpha: 0.24);
    }

    return CustomPaint(
      foregroundPainter: _MeridianSpecularRimPainter(
        radius: radius,
        strokeWidth: effectiveStroke,
        topLeftColor: topLeftColor,
        midColor: midColor,
        bottomRightColor: bottomRightColor,
      ),
      child: child,
    );
  }
}

class _MeridianSpecularRimPainter extends CustomPainter {
  const _MeridianSpecularRimPainter({
    required this.radius,
    required this.strokeWidth,
    required this.topLeftColor,
    required this.midColor,
    required this.bottomRightColor,
  });

  final double radius;
  final double strokeWidth;
  final Color topLeftColor;
  final Color midColor;
  final Color bottomRightColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final half = strokeWidth / 2;
    final rect = Rect.fromLTWH(
      half,
      half,
      math.max(0.0, size.width - strokeWidth),
      math.max(0.0, size.height - strokeWidth),
    );
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(math.max(0.0, radius - half)),
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.45, 1.0],
        colors: [topLeftColor, midColor, bottomRightColor],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(_MeridianSpecularRimPainter oldDelegate) {
    return radius != oldDelegate.radius ||
        strokeWidth != oldDelegate.strokeWidth ||
        topLeftColor != oldDelegate.topLeftColor ||
        midColor != oldDelegate.midColor ||
        bottomRightColor != oldDelegate.bottomRightColor;
  }
}

/// 统一的 Liquid Glass 内容卡片封装，基于 `liquid_glass_widgets` 0.18.1 的 [GlassContainer]。
///
/// 默认使用 [GlassQuality.standard]（轻量片元着色器，Skia/Impeller/Web 通用），
/// 并在缺少着色器预热的测试环境中自动降级到毛玻璃渲染。
/// 密集滚动列表与表单请改用零着色器的 [MeridianGlassSolidSurface]。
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

  /// 滚动内容卡片的轻量光学参数（搭配 [GlassQuality.standard]）。
  ///
  /// 模糊半径保持高于 5.8px Impeller 降采样阈值，同时控制着色透明度以凸显背景折光。
  static LiquidGlassSettings settingsFor({
    required bool dark,
    required Color accent,
    bool highlighted = false,
    Color? tintColor,
  }) {
    final baseTint = tintColor ??
        (dark
            ? Color.alphaBlend(
                accent.withValues(alpha: highlighted ? 0.10 : 0.02),
                const Color(0x7A111C30),
              )
            : Color.alphaBlend(
                accent.withValues(alpha: highlighted ? 0.08 : 0.0),
                const Color(0x94FFFFFF),
              ));
    return LiquidGlassSettings(
      blur: dark ? 14 : 16,
      thickness: highlighted ? 24 : 18,
      refractiveIndex: 1.22,
      saturation: dark ? 1.42 : 1.32,
      lightIntensity: dark ? 0.58 : 0.72,
      ambientStrength: dark ? 0.16 : 0.24,
      glowIntensity: highlighted ? 0.90 : 0.62,
      shadowElevation: dark ? 0.0 : (highlighted ? 0.9 : 0.5),
      chromaticAberration: 0.02,
      specularSharpness: GlassSpecularSharpness.medium,
      whitenStrength: dark ? 0.02 : 0.06,
      whitenGated: !dark,
      glassColor: baseTint,
    );
  }

  /// 静态悬浮工具栏 / 侧边栏的高透折光参数（搭配 [AdaptiveLiquidGlassLayer] + [GlassQuality.premium]）。
  static LiquidGlassSettings chromeSettingsFor({
    required bool dark,
    required Color accent,
    bool highlighted = false,
    Color? tintColor,
  }) {
    final baseTint = tintColor ??
        (dark
            ? Color.alphaBlend(
                accent.withValues(alpha: highlighted ? 0.10 : 0.02),
                const Color(0x5E0F1B30),
              )
            : Color.alphaBlend(
                accent.withValues(alpha: highlighted ? 0.08 : 0.0),
                const Color(0x78FFFFFF),
              ));
    return LiquidGlassSettings(
      blur: dark ? 18 : 20,
      thickness: 28,
      refractiveIndex: 1.28,
      saturation: dark ? 1.52 : 1.40,
      lightIntensity: dark ? 0.68 : 0.82,
      ambientStrength: dark ? 0.20 : 0.28,
      glowIntensity: 0.75,
      shadowElevation: 0.0,
      chromaticAberration: 0.02,
      specularSharpness: GlassSpecularSharpness.sharp,
      whitenStrength: dark ? 0.01 : 0.04,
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
    final tint = backgroundColor?.withValues(alpha: dark ? 0.58 : 0.68);

    return MeridianSpecularRim(
      radius: radius,
      dark: dark,
      highlighted: highlighted,
      accent: accent,
      borderColor: borderColor,
      child: GlassContainer(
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
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// 密集滚动列表与表单专用的零着色器实色卡片（Rule 1）。
///
/// 对齐 iOS 26/27 inset-grouped 实色内容层：不创建任何 [GlassContainer] 或着色器层，
/// 仅使用高不透明度底色与 1px 清晰边缘描边，保证高对比可读性与 60/120fps 滚动流畅度。
class MeridianGlassSolidSurface extends StatelessWidget {
  const MeridianGlassSolidSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = MeridianTheme.radiusCard,
    this.highlighted = false,
    this.highlightColor,
    this.backgroundColor,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool highlighted;
  final Color? highlightColor;
  final Color? backgroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mc = context.mc;
    final accent = highlightColor ?? mc.accent;
    final baseColor =
        backgroundColor ??
        (dark ? const Color(0xE8121B2E) : const Color(0xF2FFFFFF));
    final resolvedColor = highlighted
        ? Color.alphaBlend(
            accent.withValues(alpha: dark ? 0.12 : 0.07),
            baseColor,
          )
        : baseColor;
    final rimColor =
        borderColor ??
        (highlighted
            ? accent.withValues(alpha: dark ? 0.50 : 0.42)
            : (dark
                  ? Colors.white.withValues(alpha: 0.12)
                  : Colors.white.withValues(alpha: 0.85)));

    return DecoratedBox(
      decoration: BoxDecoration(
        color: resolvedColor,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: rimColor, width: 1.0),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// 交互式玻璃控件分组容器（Rule 2 — 零嵌套折射）。
///
/// 将一组同级交互式玻璃控件（如 [GlassIconButton]、[GlassButton]、
/// [GlassSegmentedControl]、[GlassSwitch]）直接包裹在**单一**
/// [AdaptiveLiquidGlassLayer]（[GlassQuality.premium]）中，**不包含**外层
/// [GlassContainer]，让兄弟控件共享一次背景纹理拷贝，避免双重折射与
/// `avoidsRefraction: false` hack。
class MeridianGlassControlGroup extends StatelessWidget {
  const MeridianGlassControlGroup({
    super.key,
    required this.child,
    this.padding,
    this.radius = MeridianTheme.radiusFloatingRail,
    this.highlighted = false,
    this.highlightColor,
    this.showShadow = false,
    this.blendAmount = 10.0,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double radius;
  final bool highlighted;
  final Color? highlightColor;
  final bool showShadow;
  final double blendAmount;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mc = context.mc;
    final accent = highlightColor ?? mc.accent;
    final superellipse = LiquidRoundedSuperellipse(borderRadius: radius);
    final settings = MeridianGlassSurface.chromeSettingsFor(
      dark: dark,
      accent: accent,
      highlighted: highlighted,
    );

    final content = padding == null
        ? child
        : Padding(padding: padding!, child: child);

    final layer = AdaptiveLiquidGlassLayer(
      shape: superellipse,
      quality: GlassQuality.premium,
      settings: settings,
      blendAmount: blendAmount,
      child: content,
    );

    if (!showShadow) return layer;

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: dark ? const Color(0x40020612) : const Color(0x180D285F),
            blurRadius: dark ? 18 : 14,
            spreadRadius: 0,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: layer,
    );
  }
}

/// 静态悬浮栏 / 侧边栏 / 工具条专用的分组液态玻璃容器。
///
/// 将同组子控件包裹在**单一** [AdaptiveLiquidGlassLayer]（[GlassQuality.premium]）中，
/// 共享一次背景纹理拷贝；内部使用 [GlassContainer]（`useOwnLayer: false`）绘制玻璃本体，
/// 并叠加 [MeridianSpecularRim] 高光描边。
class MeridianGlassChromePanel extends StatelessWidget {
  const MeridianGlassChromePanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(12),
    this.radius = MeridianTheme.radiusFloatingRail,
    this.borderColor,
    this.highlighted = false,
    this.highlightColor,
    this.showShadow = true,
    this.blendAmount = 10.0,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? borderColor;
  final bool highlighted;
  final Color? highlightColor;
  final bool showShadow;
  final double blendAmount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final mc = context.mc;
    final accent = highlightColor ?? mc.accent;
    final superellipse = LiquidRoundedSuperellipse(borderRadius: radius);
    final settings = MeridianGlassSurface.chromeSettingsFor(
      dark: dark,
      accent: accent,
      highlighted: highlighted,
    );

    final Widget panel = MeridianSpecularRim(
      radius: radius,
      dark: dark,
      highlighted: highlighted,
      accent: accent,
      borderColor: borderColor,
      child: AdaptiveLiquidGlassLayer(
        shape: superellipse,
        quality: GlassQuality.premium,
        settings: settings,
        blendAmount: blendAmount,
        child: GlassContainer(
          useOwnLayer: false,
          padding: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          shape: superellipse,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );

    if (!showShadow) return panel;

    // 仅保留一层轻量环境投影，避免多层阴影开销。
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: dark ? const Color(0x40020612) : const Color(0x180D285F),
            blurRadius: dark ? 18 : 14,
            spreadRadius: 0,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: panel,
    );
  }
}
