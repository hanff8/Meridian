import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../core/models/app_settings.dart';
import 'meridian_motion.dart';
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
/// 而滚动列表与表单内容卡片使用 [MeridianGlassSolidSurface]，不单独采样背景。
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
    return const GlassThemeData(light: lightVariant, dark: darkVariant);
  }

  /// 在真实设备上启用自适应渲染质量；Web 与 `flutter test` 环境保持关闭。
  static bool get shouldUseAdaptiveQuality =>
      !kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST');

  static int _qualityRank(GlassQuality quality) => switch (quality) {
    GlassQuality.minimal => 0,
    GlassQuality.standard => 1,
    GlassQuality.premium => 2,
  };

  /// 根据最近 [GlassAdaptiveScope] 的实时质量上限收敛 [desired]（只降不升）。
  static GlassQuality resolveAdaptiveQuality(
    BuildContext context, {
    required GlassQuality desired,
  }) {
    final ceiling = GlassAdaptiveScopeData.maybeOf(context)?.effectiveQuality;
    if (ceiling == null) return desired;
    return _qualityRank(ceiling) < _qualityRank(desired) ? ceiling : desired;
  }
}

/// 零着色器磨砂卡片的光学层次分级。
///
/// - [primary]：主操作磁贴与关键入口，更明亮通透、高光边缘更锐利。
/// - [secondary]：指标矩阵、出口信息与实时波形等辅助数据卡，更深邃收敛以突出前景读数。
enum MeridianGlassTier { primary, secondary }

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
          baseColors: [Color(0xFF040D1B), Color(0xFF08223A), Color(0xFF0A1229)],
          primaryGlow: Color(0x7A0FD4BA),
          secondaryGlow: Color(0x702B6BFF),
          tertiaryGlow: Color(0x5A6D4AFF),
        ),
        LiquidGlassBackdrop.ocean => const MeridianBackdropPalette(
          baseColors: [Color(0xFF041022), Color(0xFF072B54), Color(0xFF081A36)],
          primaryGlow: Color(0x7A258BFF),
          secondaryGlow: Color(0x7006C2DE),
          tertiaryGlow: Color(0x5738BDF8),
        ),
        LiquidGlassBackdrop.amethyst => const MeridianBackdropPalette(
          baseColors: [Color(0xFF0E0721), Color(0xFF211044), Color(0xFF0B122E)],
          primaryGlow: Color(0x789353FF),
          secondaryGlow: Color(0x663B82F6),
          tertiaryGlow: Color(0x5CE040FB),
        ),
        LiquidGlassBackdrop.slate => const MeridianBackdropPalette(
          baseColors: [Color(0xFF0A101A), Color(0xFF132033), Color(0xFF0D1522)],
          primaryGlow: Color(0x635B7499),
          secondaryGlow: Color(0x5A3B82F6),
          tertiaryGlow: Color(0x47748BAA),
        ),
      };
    }

    return switch (backdrop) {
      LiquidGlassBackdrop.aurora => const MeridianBackdropPalette(
        baseColors: [Color(0xFFD1EFEF), Color(0xFFDCE7FE), Color(0xFFEAE8FD)],
        primaryGlow: Color(0x6614B8A6),
        secondaryGlow: Color(0x5C3B82F6),
        tertiaryGlow: Color(0x4F7C6FF6),
      ),
      LiquidGlassBackdrop.ocean => const MeridianBackdropPalette(
        baseColors: [Color(0xFFCEE5FF), Color(0xFFD2F0FA), Color(0xFFE1EEFF)],
        primaryGlow: Color(0x662563EB),
        secondaryGlow: Color(0x6106B6D4),
        tertiaryGlow: Color(0x5238BDF8),
      ),
      LiquidGlassBackdrop.amethyst => const MeridianBackdropPalette(
        baseColors: [Color(0xFFE4D8FF), Color(0xFFDDE5FF), Color(0xFFF3DBFA)],
        primaryGlow: Color(0x638B5CF6),
        secondaryGlow: Color(0x544F8CFF),
        tertiaryGlow: Color(0x4DD946EF),
      ),
      LiquidGlassBackdrop.slate => const MeridianBackdropPalette(
        baseColors: [Color(0xFFD5E0EE), Color(0xFFDCE4EF), Color(0xFFE8EEF7)],
        primaryGlow: Color(0x5764748B),
        secondaryGlow: Color(0x4D3B82F6),
        tertiaryGlow: Color(0x4294A3B8),
      ),
    };
  }

  /// 在两个背景色盘之间线性插值，供切换氛围或明暗模式时平滑过渡。
  static MeridianBackdropPalette lerp(
    MeridianBackdropPalette a,
    MeridianBackdropPalette b,
    double t,
  ) {
    if (t <= 0.0) return a;
    if (t >= 1.0) return b;
    final len = math.max(a.baseColors.length, b.baseColors.length);
    final colors = List<Color>.generate(len, (i) {
      final ca = a.baseColors.isEmpty
          ? Colors.transparent
          : (i < a.baseColors.length ? a.baseColors[i] : a.baseColors.last);
      final cb = b.baseColors.isEmpty
          ? Colors.transparent
          : (i < b.baseColors.length ? b.baseColors[i] : b.baseColors.last);
      return Color.lerp(ca, cb, t)!;
    });
    return MeridianBackdropPalette(
      baseColors: colors,
      primaryGlow: Color.lerp(a.primaryGlow, b.primaryGlow, t)!,
      secondaryGlow: Color.lerp(a.secondaryGlow, b.secondaryGlow, t)!,
      tertiaryGlow: Color.lerp(a.tertiaryGlow, b.tertiaryGlow, t)!,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! MeridianBackdropPalette) return false;
    if (baseColors.length != other.baseColors.length) return false;
    for (var i = 0; i < baseColors.length; i++) {
      if (baseColors[i] != other.baseColors[i]) return false;
    }
    return primaryGlow == other.primaryGlow &&
        secondaryGlow == other.secondaryGlow &&
        tertiaryGlow == other.tertiaryGlow;
  }

  @override
  int get hashCode => Object.hash(
    Object.hashAll(baseColors),
    primaryGlow,
    secondaryGlow,
    tertiaryGlow,
  );
}

class _MeridianBackdropPaletteTween extends Tween<MeridianBackdropPalette> {
  _MeridianBackdropPaletteTween({super.begin, super.end});

  @override
  MeridianBackdropPalette lerp(double t) =>
      MeridianBackdropPalette.lerp(begin!, end!, t);
}

/// Liquid Glass 主题使用的多层环境渐变背景。
///
/// 切换背景氛围或明暗模式时使用有限时长的 [TweenAnimationBuilder] 平滑插值色盘；
/// 不包含任何 `AnimationController.repeat()` 或常驻 Ticker，避免无意义功耗与测试阻塞。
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
    final targetPalette = MeridianBackdropPalette.of(backdrop, dark: dark);
    final duration = MeridianMotion.duration(context, MeridianMotion.medium2);
    return Stack(
      fit: child == null ? StackFit.expand : StackFit.passthrough,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: TweenAnimationBuilder<MeridianBackdropPalette>(
                tween: _MeridianBackdropPaletteTween(
                  begin: targetPalette,
                  end: targetPalette,
                ),
                duration: duration,
                curve: MeridianMotion.standard,
                builder: (context, palette, _) => CustomPaint(
                  painter: _MeridianBackdropPainter(palette, dark),
                ),
              ),
            ),
          ),
        ),
        ?child,
      ],
    );
  }
}

/// 沿经纬弧线铺开色带。曲线跨过面板边缘，玻璃折射才有可辨认的参照物。
/// 背景和遥测分层，只有窗口尺寸、明暗或背景选择变化时才需要重绘。
class _MeridianBackdropPainter extends CustomPainter {
  const _MeridianBackdropPainter(this.palette, this.dark);

  final MeridianBackdropPalette palette;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final w = size.width;
    final h = size.height;
    final white = MeridianColors.light.surface;
    final paint = Paint();
    void fill(Gradient gradient) {
      canvas.drawRect(bounds, paint..shader = gradient.createShader(bounds));
    }

    fill(
      LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: palette.baseColors,
      ),
    );
    void glow(Alignment center, Color color) {
      fill(
        RadialGradient(
          center: center,
          radius: .84,
          colors: [color, color.withValues(alpha: 0)],
        ),
      );
    }

    glow(const Alignment(-1, .35), palette.primaryGlow);
    glow(const Alignment(.96, -.57), palette.secondaryGlow);
    glow(const Alignment(.7, 1), palette.tertiaryGlow);

    // 曲线向右上方收拢，亮边沿曲面衰减。用相对坐标适配竖屏及主题缩略图。
    void arc(double t, Color color, double strength) {
      final path = Path()
        ..moveTo(0, h * (.13 + t * .92))
        ..cubicTo(
          w * .33,
          h * (.95 + t * .48),
          w * .72,
          h * (.52 + t * .27),
          w,
          h * (-.22 + t * .58),
        )
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close();
      final alpha = strength * (dark ? .59 : 1);
      paint.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0, .3, .5, .76, 1],
        colors: [
          color.withValues(alpha: 0),
          color.withValues(alpha: alpha),
          color.withValues(alpha: alpha * .2),
          color.withValues(alpha: alpha * .8),
          color.withValues(alpha: 0),
        ],
      ).createShader(bounds);
      canvas.drawPath(path, paint);
    }

    arc(0, palette.primaryGlow, .25);
    arc(.09, white, .28);
    arc(.10, palette.secondaryGlow, .22);
    arc(.43, palette.tertiaryGlow, .23);
    arc(.59, white, .19);
    arc(.94, palette.secondaryGlow, .21);
  }

  @override
  bool shouldRepaint(_MeridianBackdropPainter oldDelegate) =>
      palette != oldDelegate.palette || dark != oldDelegate.dark;
}

/// 玻璃边缘的多层斜切镜面高光。
///
/// 通过 `CustomPaint.foregroundPainter` 零额外布局开销绘制 4 层轻量矢量光学边缘
/// （外框分离细线、双瓣主高光描边、内缘折射斜切光带、顶部焦散高光），
/// 增强折射玻璃与实色磨砂卡片的厚度与立体边界感。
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
    this.intensity = 1.0,
  });

  final Widget child;
  final double radius;
  final bool dark;
  final bool highlighted;
  final Color? accent;
  final Color? borderColor;
  final double? strokeWidth;
  final double intensity;

  @override
  Widget build(BuildContext context) {
    final effectiveStroke = strokeWidth ?? (highlighted ? 1.35 : 1.15);
    final outerHairlineColor = dark
        ? const Color(0x47020612)
        : const Color(0x1A0F294D);
    final sheenColor = Colors.white.withValues(alpha: dark ? 0.09 : 0.32);

    final Color topLeftColor;
    final Color midColor;
    final Color secondaryColor;

    if (borderColor != null) {
      topLeftColor = borderColor!;
      midColor = borderColor!.withValues(alpha: borderColor!.a * 0.30);
      secondaryColor = Color.lerp(
        borderColor!,
        dark ? const Color(0xFFC8E4FF) : Colors.white,
        dark ? 0.25 : 0.35,
      )!.withValues(alpha: borderColor!.a * (dark ? 0.58 : 0.72));
    } else if (highlighted && accent != null) {
      topLeftColor = Color.lerp(
        accent!,
        Colors.white,
        dark ? 0.28 : 0.45,
      )!.withValues(alpha: dark ? 0.80 : 0.92);
      midColor = accent!.withValues(alpha: dark ? 0.16 : 0.24);
      secondaryColor = Color.lerp(
        accent!,
        dark ? const Color(0xFFC8E4FF) : Colors.white,
        dark ? 0.35 : 0.55,
      )!.withValues(alpha: dark ? 0.42 : 0.68);
    } else {
      topLeftColor = Colors.white.withValues(alpha: dark ? 0.62 : 0.98);
      midColor = Colors.white.withValues(alpha: dark ? 0.08 : 0.24);
      secondaryColor = dark
          ? const Color(0xFFC8E4FF).withValues(alpha: 0.30)
          : Colors.white.withValues(alpha: 0.72);
    }

    return CustomPaint(
      foregroundPainter: _MeridianSpecularRimPainter(
        radius: radius,
        strokeWidth: effectiveStroke,
        topLeftColor: topLeftColor,
        midColor: midColor,
        secondaryColor: secondaryColor,
        sheenColor: sheenColor,
        outerHairlineColor: outerHairlineColor,
        intensity: intensity,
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
    required this.secondaryColor,
    required this.sheenColor,
    required this.outerHairlineColor,
    required this.intensity,
  });

  final double radius;
  final double strokeWidth;
  final Color topLeftColor;
  final Color midColor;
  final Color secondaryColor;
  final Color sheenColor;
  final Color outerHairlineColor;
  final double intensity;

  static Color _scaleAlpha(Color color, double factor) =>
      color.withValues(alpha: (color.a * factor).clamp(0.0, 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final k = intensity.clamp(0.0, 1.5);

    // 1. 外框锐利分离细线（0.75px），避免玻璃边缘融入同色背景。
    const outerHairlineWidth = 0.75;
    final outerHalf = outerHairlineWidth / 2;
    final outerRect = Rect.fromLTWH(
      outerHalf,
      outerHalf,
      math.max(0.0, size.width - outerHairlineWidth),
      math.max(0.0, size.height - outerHairlineWidth),
    );
    final outerMaxRadius = math.min(outerRect.width, outerRect.height) / 2;
    final outerRRect = RRect.fromRectAndRadius(
      outerRect,
      Radius.circular(math.min(math.max(0.0, radius - outerHalf), outerMaxRadius)),
    );
    canvas.drawRRect(
      outerRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = outerHairlineWidth
        ..color = _scaleAlpha(outerHairlineColor, math.min(1.0, k + 0.1)),
    );

    // 2. 非均匀方向性周界镜面高光（SweepGradient 锚定左上角）。
    //    左上角锐利受光 → 上/左沿平滑延续 → 右上/左下低谷收敛 → 右下轻盈冷色反光。
    final half = strokeWidth / 2;
    final rect = Rect.fromLTWH(
      half,
      half,
      math.max(0.0, size.width - strokeWidth),
      math.max(0.0, size.height - strokeWidth),
    );
    final maxRadius = math.min(rect.width, rect.height) / 2;
    final effectiveRadius = math.min(math.max(0.0, radius - half), maxRadius);
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(effectiveRadius),
    );
    final peak = _scaleAlpha(topLeftColor, k);
    final shoulder = _scaleAlpha(Color.lerp(topLeftColor, midColor, 0.30)!, k);
    final trough = _scaleAlpha(midColor, k * 0.42);
    final deepTrough = _scaleAlpha(midColor, k * 0.22);
    final counter = _scaleAlpha(secondaryColor, k);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = SweepGradient(
        center: Alignment.center,
        startAngle: 0.0,
        endAngle: math.pi * 2,
        // 旋转 225°（-135°），使 stop 0.0 正对左上角。
        transform: const GradientRotation(-math.pi * 0.75),
        stops: const [
          0.0,
          0.11,
          0.25,
          0.37,
          0.50,
          0.63,
          0.75,
          0.89,
          1.0,
        ],
        colors: [
          peak,
          shoulder,
          trough,
          deepTrough,
          counter,
          deepTrough,
          trough,
          shoulder,
          peak,
        ],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);

    // 3. 1px 内缘斜切反光细线（内缩 strokeWidth），左上亮、右下淡出，营造玻璃唇厚。
    final innerLipRRect = rrect.deflate(strokeWidth);
    if (innerLipRRect.width > 0 && innerLipRRect.height > 0) {
      paint
        ..strokeWidth = 1.0
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0.0, 0.32, 0.68, 1.0],
          colors: [
            _scaleAlpha(topLeftColor, 0.42 * k),
            _scaleAlpha(topLeftColor, 0.12 * k),
            topLeftColor.withValues(alpha: 0.0),
            topLeftColor.withValues(alpha: 0.0),
          ],
        ).createShader(rect);
      canvas.drawRRect(innerLipRRect, paint);
    }

    // 4. 顶部倒角柔光带，按强度缩放并裁切于内缘圆角之内。
    final sheenHeight = math.min(size.height * 0.24, 16.0);
    final scaledSheen = _scaleAlpha(sheenColor, k);
    if (sheenHeight > 0 && scaledSheen.a > 0) {
      final innerClip = rrect.deflate(strokeWidth * 0.5);
      if (innerClip.width > 0 && innerClip.height > 0) {
        final sheenRect = Rect.fromLTWH(0, 0, size.width, sheenHeight);
        canvas.save();
        canvas.clipRRect(innerClip);
        canvas.drawRect(
          sheenRect,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [scaledSheen, scaledSheen.withValues(alpha: 0.0)],
            ).createShader(sheenRect),
        );
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_MeridianSpecularRimPainter oldDelegate) {
    return radius != oldDelegate.radius ||
        strokeWidth != oldDelegate.strokeWidth ||
        topLeftColor != oldDelegate.topLeftColor ||
        midColor != oldDelegate.midColor ||
        secondaryColor != oldDelegate.secondaryColor ||
        sheenColor != oldDelegate.sheenColor ||
        outerHairlineColor != oldDelegate.outerHairlineColor ||
        intensity != oldDelegate.intensity;
  }
}

/// 统一的 Liquid Glass 内容卡片封装，基于 `liquid_glass_widgets` 0.18.1 的 [GlassContainer]。
///
/// 默认使用 [GlassQuality.standard]（轻量片元着色器，Skia/Impeller/Web 通用），
/// 并在缺少着色器预热的测试环境中自动降级到毛玻璃渲染。
/// 密集滚动列表与表单请改用不折射的 [MeridianGlassSolidSurface]。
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
    final baseTint =
        tintColor ??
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
      blur: dark ? 15 : 17,
      thickness: highlighted ? 22 : 18,
      refractiveIndex: 1.18,
      saturation: dark ? 1.42 : 1.32,
      lightIntensity: dark ? 0.72 : 0.86,
      ambientStrength: dark ? 0.22 : 0.30,
      glowIntensity: highlighted ? 0.90 : 0.62,
      shadowElevation: dark ? 0.0 : (highlighted ? 0.9 : 0.5),
      chromaticAberration: 0.025,
      specularSharpness: GlassSpecularSharpness.sharp,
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
    final baseTint =
        tintColor ??
        (dark
            ? Color.alphaBlend(
                accent.withValues(alpha: highlighted ? 0.10 : 0.02),
                const Color(0x470B1526),
              )
            : Color.alphaBlend(
                accent.withValues(alpha: highlighted ? 0.08 : 0.0),
                const Color(0x5CEFF6FF),
              ));
    return LiquidGlassSettings(
      blur: dark ? 11 : 13,
      thickness: 34,
      refractiveIndex: 1.32,
      saturation: dark ? 1.58 : 1.44,
      lightIntensity: dark ? 0.84 : 0.94,
      ambientStrength: dark ? 0.18 : 0.24,
      glowIntensity: 0.75,
      shadowElevation: 0.0,
      chromaticAberration: 0.038,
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
    final effectiveQuality = MeridianGlassTheme.resolveAdaptiveQuality(
      context,
      desired: quality,
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: mc.cardShadow.withValues(alpha: dark ? 0.28 : 0.12),
            blurRadius: dark ? 20 : 16,
            spreadRadius: -6,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: MeridianSpecularRim(
        radius: radius,
        dark: dark,
        highlighted: highlighted,
        accent: accent,
        borderColor: borderColor,
        child: GlassContainer(
          padding: EdgeInsets.zero,
          useOwnLayer: true,
          quality: effectiveQuality,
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
      ),
    );
  }
}

/// 数据、列表与表单使用的低反光底板。通过三段式磨砂渐变与多层矢量斜切高光呈现玻璃层次，
/// 避免为每个列表项或实时读数创建 [GlassContainer] 或着色器。显式指定底色时保留原色。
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
    this.tier = MeridianGlassTier.primary,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool highlighted;
  final Color? highlightColor;
  final Color? backgroundColor;
  final Color? borderColor;
  final MeridianGlassTier tier;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mc = context.mc;
    final accent = highlightColor ?? mc.accent;
    final baseColor = backgroundColor ?? mc.surface;
    final isSecondary = tier == MeridianGlassTier.secondary;
    final resolvedColor = highlighted
        ? Color.alphaBlend(
            accent.withValues(alpha: dark ? 0.12 : 0.07),
            baseColor,
          )
        : baseColor;
    final topFrost = Color.lerp(
      resolvedColor,
      Colors.white,
      dark ? (isSecondary ? 0.05 : 0.08) : (isSecondary ? 0.22 : 0.34),
    )!;
    final bottomTint = Color.lerp(
      resolvedColor,
      dark ? const Color(0xFF040914) : const Color(0xFFD8E6F7),
      dark ? (isSecondary ? 0.18 : 0.14) : (isSecondary ? 0.16 : 0.12),
    )!;
    final alphas = isSecondary
        ? (dark ? const (0.68, 0.58, 0.50) : const (0.72, 0.60, 0.50))
        : (dark ? const (0.86, 0.76, 0.66) : const (0.89, 0.78, 0.66));

    return MeridianSpecularRim(
      radius: radius,
      dark: dark,
      highlighted: highlighted,
      accent: accent,
      borderColor: borderColor,
      strokeWidth: isSecondary ? 1.0 : null,
      intensity: isSecondary ? 0.78 : 1.0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: backgroundColor == null ? null : resolvedColor,
          gradient: backgroundColor != null
              ? null
              : LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  stops: const [0.0, 0.48, 1.0],
                  colors: [
                    topFrost.withValues(alpha: alphas.$1),
                    resolvedColor.withValues(alpha: alphas.$2),
                    bottomTint.withValues(alpha: alphas.$3),
                  ],
                ),
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [
            BoxShadow(
              color: mc.cardShadow.withValues(
                alpha: dark
                    ? (isSecondary ? 0.20 : 0.26)
                    : (isSecondary ? 0.08 : 0.11),
              ),
              blurRadius: isSecondary ? 12 : 16,
              spreadRadius: -6,
              offset: Offset(0, isSecondary ? 4 : 5),
            ),
          ],
        ),
        child: Padding(padding: padding, child: child),
      ),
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
      quality: MeridianGlassTheme.resolveAdaptiveQuality(
        context,
        desired: GlassQuality.premium,
      ),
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
        quality: MeridianGlassTheme.resolveAdaptiveQuality(
          context,
          desired: GlassQuality.premium,
        ),
        settings: settings,
        blendAmount: blendAmount,
        child: GlassContainer(
          useOwnLayer: false,
          padding: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          shape: superellipse,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  mc.onOcean.withValues(alpha: dark ? 0.04 : 0.14),
                  mc.surface.withValues(alpha: dark ? 0.05 : 0.06),
                ],
              ),
            ),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );

    if (!showShadow) return panel;

    // 避免投影在玻璃背后形成第二块不透明的底板。
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: mc.cardShadow.withValues(alpha: dark ? .30 : .15),
            blurRadius: 22,
            spreadRadius: -6,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: panel,
    );
  }
}
