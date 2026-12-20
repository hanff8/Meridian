import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/meridian_theme.dart';

/// 控制台 Hero 卡片的静谧子午线地平线背景。
///
/// 使用纯 Canvas 绘制状态感知柔光雾晕与渐隐的同心子午线弧，
/// 避免厚重球体与高饱和装饰分散左侧主状态文案的注意力。
class MeridianGlobe extends CustomPainter {
  const MeridianGlobe(
    this.colors, {
    this.glass = false,
    this.connected = false,
  });

  final MeridianColors colors;
  final bool glass;
  final bool connected;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final rect = Offset.zero & size;
    final isDark = colors.canvas.computeLuminance() < 0.4;
    final maxExtent = math.max(size.width, size.height);

    canvas.save();
    canvas.clipRect(rect);

    // 右上角主氛围柔光雾：在到达左侧文字栏前平滑衰减至完全透明。
    final mistCenter = Offset(size.width * 0.84, size.height * 0.24);
    final mistRadius = maxExtent * 0.56;
    final mistColor = glass
        ? (connected
              ? colors.signalUp.withValues(alpha: 0.14)
              : colors.accent.withValues(alpha: 0.08))
        : (connected
              ? colors.signalUp.withValues(alpha: 0.18)
              : colors.routeLight.withValues(alpha: 0.15));
    canvas.drawCircle(
      mistCenter,
      mistRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            mistColor,
            mistColor.withValues(alpha: mistColor.a * 0.34),
            mistColor.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.52, 1.0],
        ).createShader(Rect.fromCircle(center: mistCenter, radius: mistRadius)),
    );

    // 右下角克制的次级边缘柔光，赋予卡片微妙的景深层次。
    final rimCenter = Offset(size.width * 0.96, size.height * 0.92);
    final rimRadius = maxExtent * 0.42;
    final rimColor = glass
        ? (connected ? colors.accentEnd : colors.sky).withValues(
            alpha: isDark ? 0.08 : 0.06,
          )
        : (connected ? colors.routeLight : colors.onOcean).withValues(
            alpha: connected ? 0.10 : 0.07,
          );
    canvas.drawCircle(
      rimCenter,
      rimRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [rimColor, rimColor.withValues(alpha: 0)],
          stops: const [0.0, 1.0],
        ).createShader(Rect.fromCircle(center: rimCenter, radius: rimRadius)),
    );

    // 偏右边缘的 3 条同心子午线细弧与 1 条微倾椭圆。
    final arcCenter = Offset(size.width * 0.92, size.height * 0.56);
    final baseRadius = math.min(size.width * 0.32, size.height * 0.78);
    if (baseRadius > 0) {
      final strokeAlpha = glass ? (isDark ? 0.14 : 0.22) : 0.18;
      final baseInk = glass ? colors.inkPrimary : colors.onOcean;
      final lineColor = connected
          ? Color.lerp(baseInk, colors.signalUp, glass ? 0.38 : 0.28)!
          : baseInk;

      final linePaint = Paint()
        ..style = PaintingStyle.stroke
        ..isAntiAlias = true
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            lineColor.withValues(alpha: 0),
            lineColor.withValues(alpha: 0),
            lineColor.withValues(alpha: strokeAlpha * 0.42),
            lineColor.withValues(alpha: strokeAlpha),
          ],
          stops: const [0.0, 0.34, 0.72, 1.0],
        ).createShader(rect);

      const arcs = <(double scale, double width)>[
        (0.72, 1.0),
        (1.08, 0.85),
        (1.48, 0.8),
      ];
      for (final (scale, width) in arcs) {
        linePaint.strokeWidth = width;
        canvas.drawCircle(arcCenter, baseRadius * scale, linePaint);
      }

      final tiltedEllipse = Path()
        ..addOval(
          Rect.fromCenter(
            center: Offset.zero,
            width: baseRadius * 0.88,
            height: baseRadius * 2.48,
          ),
        );
      final ellipseTransform =
          Matrix4.translationValues(arcCenter.dx, arcCenter.dy, 0)
            ..rotateZ(-0.28);
      linePaint.strokeWidth = 0.8;
      canvas.drawPath(
        tiltedEllipse.transform(ellipseTransform.storage),
        linePaint,
      );
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(MeridianGlobe oldDelegate) =>
      oldDelegate.colors != colors ||
      oldDelegate.glass != glass ||
      oldDelegate.connected != connected;
}
