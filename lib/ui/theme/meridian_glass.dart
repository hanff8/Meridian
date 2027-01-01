import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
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

/// 追踪全局指针/触控光学位置与强度的零重建控制器。
///
/// 由 [MeridianGlassLightHost] 持有并经 [MeridianGlassLightScope] 下发；
/// [MeridianSpecularRim] 的渲染对象直接订阅该控制器，在邻近范围内按需触发 `markNeedsPaint`，
/// 指针移动不会引发任何 Widget 重建。
class MeridianGlassLightController extends ChangeNotifier {
  static const double _pointerDeadzoneSq = 6.25; // 2.5px

  static bool get _isFlutterTest =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  Offset? _pointerPosition;
  bool _isPressed = false;
  double _strength = 0.0;
  bool _pendingNotify = false;
  bool _frameCallbackScheduled = false;
  bool _disposed = false;

  /// 当前指针的全局逻辑坐标；离开或淡出完成后为 `null`。
  Offset? get pointerPosition => _pointerPosition;

  /// 当前是否有指针处于按下状态。
  bool get isPressed => _isPressed;

  /// 光照衰减强度，范围 `0.0..1.0`。
  double get strength => _strength;

  void _notifyNow() {
    _pendingNotify = false;
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _scheduleNotify() {
    if (_disposed) return;
    _pendingNotify = true;
    if (_frameCallbackScheduled) return;
    _frameCallbackScheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _frameCallbackScheduled = false;
      if (_pendingNotify && !_disposed) {
        _pendingNotify = false;
        notifyListeners();
      }
    });
  }

  /// 更新全局指针位置、按压态与光照强度；小于 2.5px 的移动直接忽略，
  /// 悬停通知按帧合并为每帧最多一次；按压变化、端点 0/1 与测试环境立即通知。
  void updatePointer(
    Offset globalPosition, {
    required bool pressed,
    required double strength,
  }) {
    final nextStrength = strength.clamp(0.0, 1.0);
    final prevPos = _pointerPosition;
    final posChanged =
        prevPos == null ||
        (globalPosition - prevPos).distanceSquared >= _pointerDeadzoneSq;
    final pressedChanged = _isPressed != pressed;
    final strengthChanged = (_strength - nextStrength).abs() >= 0.002;
    final hitStrengthBound =
        strengthChanged && (nextStrength == 0.0 || nextStrength == 1.0);
    if (!posChanged && !pressedChanged && !strengthChanged) {
      return;
    }
    if (posChanged) {
      _pointerPosition = globalPosition;
    }
    _isPressed = pressed;
    _strength = nextStrength;
    if (pressedChanged || hitStrengthBound || _isFlutterTest) {
      _notifyNow();
    } else {
      _scheduleNotify();
    }
  }

  /// 仅更新光照强度（用于淡入/淡出动画帧），端点 `0.0`/`1.0` 始终精准送达。
  void updateStrength(double strength) {
    final next = strength.clamp(0.0, 1.0);
    if (next == _strength) return;
    if ((_strength - next).abs() < 0.002 && next != 0.0 && next != 1.0) {
      return;
    }
    _strength = next;
    _notifyNow();
  }

  /// 清空指针坐标与按压态并归零强度。
  void clear() {
    if (_pointerPosition == null && !_isPressed && _strength == 0.0) {
      return;
    }
    _pointerPosition = null;
    _isPressed = false;
    _strength = 0.0;
    _notifyNow();
  }

  @override
  void dispose() {
    _disposed = true;
    _pendingNotify = false;
    super.dispose();
  }
}

/// 将 [MeridianGlassLightController] 向下传递的静态作用域。
///
/// [updateShouldNotify] 固定返回 `false`，确保指针移动永远不会触发子 Widget 重建。
class MeridianGlassLightScope extends InheritedWidget {
  const MeridianGlassLightScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final MeridianGlassLightController controller;

  /// 非订阅式读取最近的光照控制器。
  static MeridianGlassLightController? maybeOf(BuildContext context) {
    return context
        .getInheritedWidgetOfExactType<MeridianGlassLightScope>()
        ?.controller;
  }

  @override
  bool updateShouldNotify(MeridianGlassLightScope oldWidget) => false;
}

/// 监听全局指针悬停/按压/移动并驱动有限时长光学衰减动画的宿主组件。
///
/// 使用单个有限时长的 [AnimationController]（无 `repeat()`），确保 `pumpAndSettle()` 正常结束，
/// 并遵守 [MeridianMotion.duration] 的「减少动态效果」设置。
class MeridianGlassLightHost extends StatefulWidget {
  const MeridianGlassLightHost({super.key, required this.child});

  final Widget child;

  @override
  State<MeridianGlassLightHost> createState() => _MeridianGlassLightHostState();
}

class _MeridianGlassLightHostState extends State<MeridianGlassLightHost>
    with SingleTickerProviderStateMixin {
  late final MeridianGlassLightController _controller;
  late final AnimationController _strengthAnim;
  final Set<int> _pressedPointers = <int>{};
  bool _mouseInside = false;
  bool _isLiquidGlass = false;

  @override
  void initState() {
    super.initState();
    _controller = MeridianGlassLightController();
    _strengthAnim =
        AnimationController(
            vsync: this,
            duration: MeridianMotion.medium1,
            reverseDuration: MeridianMotion.medium2,
          )
          ..addListener(_syncStrength)
          ..addStatusListener(_handleStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context.isLiquidGlass;
    if (next == _isLiquidGlass) return;
    _isLiquidGlass = next;
    if (!next) {
      _pressedPointers.clear();
      _mouseInside = false;
      _strengthAnim.stop();
      _strengthAnim.value = 0.0;
      _controller.clear();
    }
  }

  @override
  void dispose() {
    _strengthAnim
      ..removeListener(_syncStrength)
      ..removeStatusListener(_handleStatus)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }

  void _syncStrength() {
    _controller.updateStrength(_strengthAnim.value);
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        !_mouseInside &&
        _pressedPointers.isEmpty) {
      _controller.clear();
    }
  }

  Duration _effectiveDuration(Duration base) =>
      MeridianMotion.duration(context, base);

  void _activate(Offset globalPosition, {required bool pressed}) {
    final forwardDur = _effectiveDuration(MeridianMotion.medium1);
    final reverseDur = _effectiveDuration(MeridianMotion.medium2);
    _strengthAnim.duration = forwardDur;
    _strengthAnim.reverseDuration = reverseDur;

    if (forwardDur == Duration.zero) {
      _strengthAnim.stop();
      _strengthAnim.value = 1.0;
      _controller.updatePointer(globalPosition, pressed: pressed, strength: 1.0);
      return;
    }

    _controller.updatePointer(
      globalPosition,
      pressed: pressed,
      strength: _strengthAnim.value,
    );
    if (_strengthAnim.status != AnimationStatus.completed &&
        _strengthAnim.status != AnimationStatus.forward) {
      _strengthAnim.forward();
    }
  }

  void _fadeOut() {
    final reverseDur = _effectiveDuration(MeridianMotion.medium2);
    _strengthAnim.reverseDuration = reverseDur;

    if (reverseDur == Duration.zero) {
      _strengthAnim.stop();
      _strengthAnim.value = 0.0;
      _controller.clear();
      return;
    }

    if (_strengthAnim.value > 0.0) {
      if (_strengthAnim.status != AnimationStatus.reverse) {
        _strengthAnim.reverse();
      }
    } else {
      _controller.clear();
    }
  }

  void _handlePointerHover(PointerHoverEvent event) {
    _mouseInside = true;
    _activate(event.position, pressed: _pressedPointers.isNotEmpty);
  }

  void _handlePointerDown(PointerDownEvent event) {
    _pressedPointers.add(event.pointer);
    if (event.kind == PointerDeviceKind.mouse) {
      _mouseInside = true;
    }
    _activate(event.position, pressed: true);
  }

  void _handlePointerMove(PointerMoveEvent event) {
    _activate(event.position, pressed: _pressedPointers.isNotEmpty);
  }

  void _handlePointerRelease(PointerEvent event) {
    _pressedPointers.remove(event.pointer);
    final isPressed = _pressedPointers.isNotEmpty;
    if (event.kind == PointerDeviceKind.mouse) {
      _controller.updatePointer(
        event.position,
        pressed: isPressed,
        strength: _strengthAnim.value,
      );
      if (!_mouseInside && !isPressed) {
        _fadeOut();
      }
      return;
    }

    if (!isPressed) {
      _controller.updatePointer(
        event.position,
        pressed: false,
        strength: _strengthAnim.value,
      );
      _fadeOut();
    } else {
      _controller.updatePointer(
        event.position,
        pressed: true,
        strength: _strengthAnim.value,
      );
    }
  }

  void _handleMouseExit(PointerExitEvent event) {
    _mouseInside = false;
    if (_pressedPointers.isEmpty) {
      _fadeOut();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_isLiquidGlass) {
      return widget.child;
    }
    return MeridianGlassLightScope(
      controller: _controller,
      child: MouseRegion(
        opaque: false,
        onEnter: (_) => _mouseInside = true,
        onExit: _handleMouseExit,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerHover: _handlePointerHover,
          onPointerDown: _handlePointerDown,
          onPointerMove: _handlePointerMove,
          onPointerUp: _handlePointerRelease,
          onPointerCancel: _handlePointerRelease,
          child: widget.child,
        ),
      ),
    );
  }
}

/// 玻璃边缘的多层动态斜切镜面高光。
///
/// 通过独立的顶层零子组件覆盖层（[RepaintBoundary] + `isRepaintBoundary: true`）
/// 直接订阅 [MeridianGlassLightScope]，指针移动仅重绘高光描边，绝不重绘子内容或背景玻璃；
/// 静止态缓存 `RRect` / `Paint` / `SweepGradient` 着色器，避免每帧分配对象。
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

    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: _MeridianSpecularRimOverlay(
                radius: radius,
                strokeWidth: effectiveStroke,
                topLeftColor: topLeftColor,
                midColor: midColor,
                secondaryColor: secondaryColor,
                sheenColor: sheenColor,
                outerHairlineColor: outerHairlineColor,
                intensity: intensity,
                dark: dark,
                light: MeridianGlassLightScope.maybeOf(context),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _MeridianSpecularRimOverlay extends LeafRenderObjectWidget {
  const _MeridianSpecularRimOverlay({
    required this.radius,
    required this.strokeWidth,
    required this.topLeftColor,
    required this.midColor,
    required this.secondaryColor,
    required this.sheenColor,
    required this.outerHairlineColor,
    required this.intensity,
    required this.dark,
    required this.light,
  });

  final double radius;
  final double strokeWidth;
  final Color topLeftColor;
  final Color midColor;
  final Color secondaryColor;
  final Color sheenColor;
  final Color outerHairlineColor;
  final double intensity;
  final bool dark;
  final MeridianGlassLightController? light;

  @override
  _RenderMeridianSpecularRimOverlay createRenderObject(BuildContext context) {
    return _RenderMeridianSpecularRimOverlay(
      radius: radius,
      strokeWidth: strokeWidth,
      topLeftColor: topLeftColor,
      midColor: midColor,
      secondaryColor: secondaryColor,
      sheenColor: sheenColor,
      outerHairlineColor: outerHairlineColor,
      intensity: intensity,
      dark: dark,
      light: light,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderMeridianSpecularRimOverlay renderObject,
  ) {
    renderObject
      ..radius = radius
      ..strokeWidth = strokeWidth
      ..topLeftColor = topLeftColor
      ..midColor = midColor
      ..secondaryColor = secondaryColor
      ..sheenColor = sheenColor
      ..outerHairlineColor = outerHairlineColor
      ..intensity = intensity
      ..dark = dark
      ..light = light;
  }
}

class _RenderMeridianSpecularRimOverlay extends RenderBox {
  _RenderMeridianSpecularRimOverlay({
    required double radius,
    required double strokeWidth,
    required Color topLeftColor,
    required Color midColor,
    required Color secondaryColor,
    required Color sheenColor,
    required Color outerHairlineColor,
    required double intensity,
    required bool dark,
    required MeridianGlassLightController? light,
  }) : _radius = radius,
       _strokeWidth = strokeWidth,
       _topLeftColor = topLeftColor,
       _midColor = midColor,
       _secondaryColor = secondaryColor,
       _sheenColor = sheenColor,
       _outerHairlineColor = outerHairlineColor,
       _intensity = intensity,
       _dark = dark,
       _light = light;

  static const double _proximityRadius = 260.0;
  static const double _falloffDistance = 240.0;
  static const double _restAngle = -math.pi * 0.75;
  static const double _pressedBoost = 1.35;
  static const double _activeThreshold = 0.004;
  static const Color _prismaticCyan = Color(0xFF9BE7FF);
  static const Color _prismaticViolet = Color(0xFFD6B4FF);

  double _radius;
  double _strokeWidth;
  Color _topLeftColor;
  Color _midColor;
  Color _secondaryColor;
  Color _sheenColor;
  Color _outerHairlineColor;
  double _intensity;
  bool _dark;
  MeridianGlassLightController? _light;

  Rect? _lastGlobalRect;
  bool _wasIlluminated = false;

  // 静止态缓存，避免 resting 卡片每帧重复分配 RRect / Paint / Shader。
  bool _cacheValid = false;
  Size _cachedSize = Size.zero;
  double _cachedK = 0.0;
  RRect? _cachedOuterRRect;
  Paint? _cachedOuterPaint;
  Rect? _cachedRect;
  RRect? _cachedRRect;
  Paint? _cachedRestSweepPaint;
  RRect? _cachedInnerLipRRect;
  Paint? _cachedInnerLipPaint;
  RRect? _cachedInnerClip;
  Rect? _cachedSheenRect;
  Paint? _cachedSheenPaint;

  @override
  bool get isRepaintBoundary => true;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool hitTestSelf(Offset position) => false;

  void _invalidateCache() {
    _cacheValid = false;
  }

  set radius(double value) {
    if (_radius == value) return;
    _radius = value;
    _invalidateCache();
    markNeedsPaint();
  }

  set strokeWidth(double value) {
    if (_strokeWidth == value) return;
    _strokeWidth = value;
    _invalidateCache();
    markNeedsPaint();
  }

  set topLeftColor(Color value) {
    if (_topLeftColor == value) return;
    _topLeftColor = value;
    _invalidateCache();
    markNeedsPaint();
  }

  set midColor(Color value) {
    if (_midColor == value) return;
    _midColor = value;
    _invalidateCache();
    markNeedsPaint();
  }

  set secondaryColor(Color value) {
    if (_secondaryColor == value) return;
    _secondaryColor = value;
    _invalidateCache();
    markNeedsPaint();
  }

  set sheenColor(Color value) {
    if (_sheenColor == value) return;
    _sheenColor = value;
    _invalidateCache();
    markNeedsPaint();
  }

  set outerHairlineColor(Color value) {
    if (_outerHairlineColor == value) return;
    _outerHairlineColor = value;
    _invalidateCache();
    markNeedsPaint();
  }

  set intensity(double value) {
    if (_intensity == value) return;
    _intensity = value;
    _invalidateCache();
    markNeedsPaint();
  }

  set dark(bool value) {
    if (_dark == value) return;
    _dark = value;
    markNeedsPaint();
  }

  set light(MeridianGlassLightController? value) {
    if (identical(_light, value)) return;
    if (attached) _light?.removeListener(_handleLightChanged);
    _light = value;
    if (attached) _light?.addListener(_handleLightChanged);
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _light?.addListener(_handleLightChanged);
  }

  @override
  void detach() {
    _light?.removeListener(_handleLightChanged);
    super.detach();
  }

  void _handleLightChanged() {
    final pointerGlobal = _light?.pointerPosition;
    final globalRect = _lastGlobalRect;
    final inRange =
        pointerGlobal != null &&
        globalRect != null &&
        globalRect.inflate(_proximityRadius).contains(pointerGlobal);
    if (inRange || _wasIlluminated) {
      markNeedsPaint();
    }
  }

  static Color _scaleAlpha(Color color, double factor) =>
      color.withValues(alpha: (color.a * factor).clamp(0.0, 1.0));

  void _ensureRestingCache() {
    final k = _intensity.clamp(0.0, 1.5);
    if (_cacheValid && _cachedSize == size && _cachedK == k) {
      return;
    }
    _cachedSize = size;
    _cachedK = k;

    // 1. 外框锐利分离细线（0.75px）
    const outerHairlineWidth = 0.75;
    final outerHalf = outerHairlineWidth / 2;
    final outerRect = Rect.fromLTWH(
      outerHalf,
      outerHalf,
      math.max(0.0, size.width - outerHairlineWidth),
      math.max(0.0, size.height - outerHairlineWidth),
    );
    final outerMaxRadius = math.min(outerRect.width, outerRect.height) / 2;
    _cachedOuterRRect = RRect.fromRectAndRadius(
      outerRect,
      Radius.circular(
        math.min(math.max(0.0, _radius - outerHalf), outerMaxRadius),
      ),
    );
    _cachedOuterPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = outerHairlineWidth
      ..color = _scaleAlpha(_outerHairlineColor, math.min(1.0, k + 0.1));

    // 2. 周界镜面高光几何与静止态 SweepGradient
    final half = _strokeWidth / 2;
    final rect = Rect.fromLTWH(
      half,
      half,
      math.max(0.0, size.width - _strokeWidth),
      math.max(0.0, size.height - _strokeWidth),
    );
    final maxRadius = math.min(rect.width, rect.height) / 2;
    final effectiveRadius = math.min(math.max(0.0, _radius - half), maxRadius);
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(effectiveRadius),
    );
    _cachedRect = rect;
    _cachedRRect = rrect;

    final peak = _scaleAlpha(_topLeftColor, k);
    final shoulder = _scaleAlpha(
      Color.lerp(_topLeftColor, _midColor, 0.30)!,
      k,
    );
    final trough = _scaleAlpha(_midColor, k * 0.42);
    final deepTrough = _scaleAlpha(_midColor, k * 0.22);
    final counter = _scaleAlpha(_secondaryColor, k);
    _cachedRestSweepPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth
      ..shader = SweepGradient(
        center: Alignment.center,
        startAngle: 0.0,
        endAngle: math.pi * 2,
        transform: const GradientRotation(_restAngle),
        stops: const [0.0, 0.11, 0.25, 0.37, 0.50, 0.63, 0.75, 0.89, 1.0],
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

    // 4a. 1px 内缘斜切反光细线
    final innerLipRRect = rrect.deflate(_strokeWidth);
    if (innerLipRRect.width > 0 && innerLipRRect.height > 0) {
      _cachedInnerLipRRect = innerLipRRect;
      _cachedInnerLipPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0.0, 0.32, 0.68, 1.0],
          colors: [
            _scaleAlpha(_topLeftColor, 0.42 * k),
            _scaleAlpha(_topLeftColor, 0.12 * k),
            _topLeftColor.withValues(alpha: 0.0),
            _topLeftColor.withValues(alpha: 0.0),
          ],
        ).createShader(rect);
    } else {
      _cachedInnerLipRRect = null;
      _cachedInnerLipPaint = null;
    }

    // 4b. 顶部倒角柔光带
    final innerClip = rrect.deflate(_strokeWidth * 0.5);
    final sheenHeight = math.min(size.height * 0.24, 16.0);
    final scaledSheen = _scaleAlpha(_sheenColor, k);
    if (innerClip.width > 0 &&
        innerClip.height > 0 &&
        sheenHeight > 0 &&
        scaledSheen.a > 0) {
      final sheenRect = Rect.fromLTWH(0, 0, size.width, sheenHeight);
      _cachedInnerClip = innerClip;
      _cachedSheenRect = sheenRect;
      _cachedSheenPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [scaledSheen, scaledSheen.withValues(alpha: 0.0)],
        ).createShader(sheenRect);
    } else {
      _cachedInnerClip = null;
      _cachedSheenRect = null;
      _cachedSheenPaint = null;
    }

    _cacheValid = true;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) {
      _wasIlluminated = false;
      return;
    }

    final globalRect = (attached && hasSize && !size.isEmpty)
        ? (localToGlobal(Offset.zero) & size)
        : null;
    _lastGlobalRect = globalRect;

    _ensureRestingCache();

    final light = _light;
    final pointerGlobal = light?.pointerPosition;
    final strength = light?.strength ?? 0.0;
    final isPressed = light?.isPressed ?? false;

    Offset? localPointer;
    double effectiveLight = 0.0;
    if (pointerGlobal != null &&
        attached &&
        hasSize &&
        !size.isEmpty &&
        strength > 0.001) {
      localPointer = globalToLocal(pointerGlobal);
      final nearestX = localPointer.dx.clamp(0.0, size.width);
      final nearestY = localPointer.dy.clamp(0.0, size.height);
      final distance = (localPointer - Offset(nearestX, nearestY)).distance;
      if (distance < _falloffDistance) {
        final t = 1.0 - (distance / _falloffDistance);
        final smoothFalloff = t * t * (3.0 - 2.0 * t);
        effectiveLight =
            smoothFalloff * strength * (isPressed ? _pressedBoost : 1.0);
      }
    }

    final activePointer =
        (localPointer != null && effectiveLight > _activeThreshold)
        ? localPointer
        : null;
    _wasIlluminated = activePointer != null;

    final canvas = context.canvas;
    if (offset != Offset.zero) {
      canvas.save();
      canvas.translate(offset.dx, offset.dy);
    }

    // 1. 外框锐利分离细线（0.75px）
    canvas.drawRRect(_cachedOuterRRect!, _cachedOuterPaint!);

    // 2. 周界镜面高光（静止态复用缓存 SweepGradient，零分配）
    final rrect = _cachedRRect!;
    final rect = _cachedRect!;
    if (activePointer == null) {
      canvas.drawRRect(rrect, _cachedRestSweepPaint!);
    } else {
      final clampedLight = effectiveLight.clamp(0.0, 1.0);
      final k = _cachedK;
      final center = rect.center;
      final pointerAngle = math.atan2(
        activePointer.dy - center.dy,
        activePointer.dx - center.dx,
      );
      final delta = math.atan2(
        math.sin(pointerAngle - _restAngle),
        math.cos(pointerAngle - _restAngle),
      );
      final sweepAngle = _restAngle + delta * clampedLight;

      final peak = _scaleAlpha(_topLeftColor, k * (1.0 + 0.15 * clampedLight));
      final shoulder = _scaleAlpha(
        Color.lerp(_topLeftColor, _midColor, 0.30)!,
        k,
      );
      final trough = _scaleAlpha(_midColor, k * 0.42);
      final deepTrough = _scaleAlpha(_midColor, k * 0.22);
      final counter = _scaleAlpha(_secondaryColor, k);
      final activeSweepPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _strokeWidth
        ..shader = SweepGradient(
          center: Alignment.center,
          startAngle: 0.0,
          endAngle: math.pi * 2,
          transform: GradientRotation(sweepAngle),
          stops: const [0.0, 0.11, 0.25, 0.37, 0.50, 0.63, 0.75, 0.89, 1.0],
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
      canvas.drawRRect(rrect, activeSweepPaint);

      // 3. 磁吸追光热斑与冰青/淡紫色散肩部（仅指针在作用半径内绘制）
      final hotspotRadius = math.min(
        math.max(size.longestSide * 0.55, 130.0),
        220.0,
      );
      final hotspotRect = Rect.fromCircle(
        center: activePointer,
        radius: hotspotRadius,
      );
      final coreAlpha =
          ((_dark ? 0.88 : 0.96) * k * effectiveLight).clamp(0.0, 1.0);
      final cyanAlpha =
          ((_dark ? 0.48 : 0.54) * k * effectiveLight).clamp(0.0, 1.0);
      final violetAlpha =
          ((_dark ? 0.34 : 0.36) * k * effectiveLight).clamp(0.0, 1.0);

      final hotspotPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _strokeWidth * 1.45
        ..shader = RadialGradient(
          stops: const [0.0, 0.24, 0.52, 0.78, 1.0],
          colors: [
            Colors.white.withValues(alpha: coreAlpha),
            Color.lerp(Colors.white, _prismaticCyan, 0.45)!
                .withValues(alpha: coreAlpha * 0.72),
            _prismaticCyan.withValues(alpha: cyanAlpha),
            _prismaticViolet.withValues(alpha: violetAlpha),
            _prismaticViolet.withValues(alpha: 0.0),
          ],
        ).createShader(hotspotRect);
      canvas.drawRRect(rrect, hotspotPaint);

      final innerBevelRRect = rrect.deflate(1.6);
      if (innerBevelRRect.width > 0 && innerBevelRRect.height > 0) {
        final innerBevelPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..shader = RadialGradient(
            stops: const [0.0, 0.38, 0.75, 1.0],
            colors: [
              Colors.white.withValues(
                alpha: (coreAlpha * (_dark ? 0.42 : 0.58)).clamp(0.0, 1.0),
              ),
              _prismaticCyan.withValues(
                alpha: (cyanAlpha * 0.40).clamp(0.0, 1.0),
              ),
              _prismaticViolet.withValues(
                alpha: (violetAlpha * 0.25).clamp(0.0, 1.0),
              ),
              Colors.transparent,
            ],
          ).createShader(hotspotRect);
        canvas.drawRRect(innerBevelRRect, innerBevelPaint);
      }
    }

    // 4. 1px 内缘斜切反光细线 + 顶部倒角柔光带（全部复用静止态缓存）
    if (_cachedInnerLipRRect != null && _cachedInnerLipPaint != null) {
      canvas.drawRRect(_cachedInnerLipRRect!, _cachedInnerLipPaint!);
    }
    if (_cachedInnerClip != null &&
        _cachedSheenRect != null &&
        _cachedSheenPaint != null) {
      canvas.save();
      canvas.clipRRect(_cachedInnerClip!);
      canvas.drawRect(_cachedSheenRect!, _cachedSheenPaint!);
      canvas.restore();
    }

    if (offset != Offset.zero) {
      canvas.restore();
    }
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
  ///
  /// 传入 [modal] 为 `true` 时切换为高模糊、高不透明度模态衬底，避免弹窗背后
  /// 的高饱和度进度条或按钮穿透影响表单文字可读性。
  static LiquidGlassSettings chromeSettingsFor({
    required bool dark,
    required Color accent,
    bool highlighted = false,
    Color? tintColor,
    bool modal = false,
  }) {
    final baseTint =
        tintColor ??
        (modal
            ? (dark
                  ? Color.alphaBlend(
                      accent.withValues(alpha: highlighted ? 0.08 : 0.0),
                      const Color(0xBD0B1322),
                    )
                  : Color.alphaBlend(
                      accent.withValues(alpha: highlighted ? 0.06 : 0.0),
                      const Color(0xC9F4F8FF),
                    ))
            : (dark
                  ? Color.alphaBlend(
                      accent.withValues(alpha: highlighted ? 0.10 : 0.02),
                      const Color(0x470B1526),
                    )
                  : Color.alphaBlend(
                      accent.withValues(alpha: highlighted ? 0.08 : 0.0),
                      const Color(0x5CEFF6FF),
                    )));
    return LiquidGlassSettings(
      blur: modal ? (dark ? 22 : 24) : (dark ? 11 : 13),
      thickness: modal ? 24 : 34,
      refractiveIndex: modal ? 1.16 : 1.32,
      saturation: modal ? (dark ? 1.14 : 1.12) : (dark ? 1.58 : 1.44),
      lightIntensity: modal ? (dark ? 0.56 : 0.72) : (dark ? 0.84 : 0.94),
      ambientStrength: dark ? 0.18 : 0.24,
      glowIntensity: modal ? 0.35 : 0.75,
      shadowElevation: 0.0,
      chromaticAberration: modal ? 0.012 : 0.038,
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
/// 将静态 [AdaptiveLiquidGlassLayer] + [GlassContainer]（`useOwnLayer: false`）
/// 与前景内容拆分为独立 [RepaintBoundary]：背景玻璃固定在 `Positioned.fill` 后层，
/// 前景内容决定容器尺寸且变化时不会触发背景玻璃重绘，顶层叠加 [MeridianSpecularRim] 高光描边。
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
    this.modal = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? borderColor;
  final bool highlighted;
  final Color? highlightColor;
  final bool showShadow;
  final double blendAmount;

  /// 为模态弹窗启用更高的底色不透明度与模糊半径，保障表单文字可读性。
  final bool modal;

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
      modal: modal,
    );

    final Widget panel = MeridianSpecularRim(
      radius: radius,
      dark: dark,
      highlighted: highlighted,
      accent: accent,
      borderColor: borderColor,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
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
                          colors: modal
                              ? [
                                  mc.surfaceElevated.withValues(
                                    alpha: dark ? 0.72 : 0.78,
                                  ),
                                  mc.surface.withValues(
                                    alpha: dark ? 0.78 : 0.84,
                                  ),
                                ]
                              : [
                                  mc.onOcean.withValues(
                                    alpha: dark ? 0.04 : 0.14,
                                  ),
                                  mc.surface.withValues(
                                    alpha: dark ? 0.05 : 0.06,
                                  ),
                                ],
                        ),
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            ),
          ),
          RepaintBoundary(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: Padding(padding: padding, child: child),
            ),
          ),
        ],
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
