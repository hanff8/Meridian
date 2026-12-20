import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/meridian_theme.dart';

/// 控制台 Hero 卡片的静谧正射投影子午线地球仪背景。
///
/// 纯 Canvas 静态绘制（无无限动画 ticker），以低饱和柔光、经纬网与
/// 陆地坐标点阵呈现克制的空间感；传入真实出口经纬度时，在对应球面位置
/// 绘制信标光环与右下角紧凑坐标标注。
class MeridianGlobe extends CustomPainter {
  const MeridianGlobe(
    this.colors, {
    this.glass = false,
    this.connected = false,
    this.latitude,
    this.longitude,
    this.locationLabel,
  });

  final MeridianColors colors;
  final bool glass;
  final bool connected;
  final double? latitude;
  final double? longitude;
  final String? locationLabel;

  static const double _defaultLat = 31.2;
  static const double _defaultLon = 121.5;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final rect = Offset.zero & size;
    final isDark = colors.canvas.computeLuminance() < 0.4;
    final compact = size.width < 460;
    final hasBeacon = latitude != null && longitude != null;

    final targetLat = (hasBeacon ? latitude! : _defaultLat).clamp(-75.0, 75.0);
    final targetLon = hasBeacon ? longitude! : _defaultLon;
    final lat0 = targetLat * math.pi / 180.0;
    final lon0 = targetLon * math.pi / 180.0;
    final sinLat0 = math.sin(lat0);
    final cosLat0 = math.cos(lat0);

    final center = Offset(
      size.width * (compact ? 0.84 : 0.78),
      size.height * 0.50,
    );
    final radius = math.min(
      size.height * (compact ? 0.56 : 0.62),
      size.width * (compact ? 0.34 : 0.28),
    );
    if (radius <= 0) return;

    canvas.save();
    canvas.clipRect(rect);

    // 1. 右侧克制的氛围柔光雾（alpha <= 0.14），避免厚重实心球体。
    final mistColor = glass
        ? (connected ? colors.signalUp : colors.accent).withValues(
            alpha: connected ? 0.12 : 0.08,
          )
        : (connected ? colors.signalUpEnd : colors.routeLight).withValues(
            alpha: connected ? 0.14 : 0.10,
          );
    final mistRadius = radius * 1.65;
    canvas.drawCircle(
      center,
      mistRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            mistColor,
            mistColor.withValues(alpha: mistColor.a * 0.36),
            mistColor.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.56, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: mistRadius)),
    );

    // 2. 半透明球面基底与纤细边缘环。
    final baseInk = glass ? colors.inkPrimary : colors.onOcean;
    final sphereInk = connected
        ? Color.lerp(baseInk, glass ? colors.signalUp : colors.signalUpEnd, 0.30)!
        : baseInk;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.28, -0.28),
          radius: 1.05,
          colors: [
            sphereInk.withValues(alpha: glass ? (isDark ? 0.06 : 0.05) : 0.08),
            sphereInk.withValues(alpha: glass ? (isDark ? 0.02 : 0.02) : 0.03),
            Colors.transparent,
          ],
          stops: const [0.0, 0.72, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true
      ..strokeWidth = 0.9
      ..color = sphereInk.withValues(alpha: glass ? (isDark ? 0.16 : 0.18) : 0.22);
    canvas.drawCircle(center, radius, rimPaint);

    // 3. 正射投影经纬网（仅绘制正面半球 z > 0）。
    final gridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true
      ..strokeWidth = 0.65
      ..color = sphereInk.withValues(alpha: glass ? (isDark ? 0.10 : 0.12) : 0.14);

    void drawCurve(Iterable<(double, double)> coords) {
      Path? path;
      var drawing = false;
      for (final (latDeg, lonDeg) in coords) {
        final p = _project(latDeg, lonDeg, sinLat0, cosLat0, lon0, center, radius);
        if (p.z > 0.0) {
          if (!drawing) {
            path ??= Path();
            path.moveTo(p.x, p.y);
            drawing = true;
          } else {
            path!.lineTo(p.x, p.y);
          }
        } else {
          drawing = false;
        }
      }
      if (path != null) {
        canvas.drawPath(path, gridPaint);
      }
    }

    // 纬线
    for (final lat in const [-60.0, -30.0, 0.0, 30.0, 60.0]) {
      drawCurve([
        for (var lon = -180.0; lon <= 180.0; lon += 6.0) (lat, lon),
      ]);
    }
    // 经线
    for (var lon = -180.0; lon < 180.0; lon += 30.0) {
      drawCurve([
        for (var lat = -84.0; lat <= 84.0; lat += 6.0) (lat, lon),
      ]);
    }

    // 4. 陆地坐标点阵（深度衰减透明度与点径）。
    final dotScale = (radius / 118.0).clamp(0.72, 1.32);
    final baseDotAlpha = glass ? (isDark ? 0.56 : 0.44) : 0.62;
    final dotPaint = Paint()..isAntiAlias = true;
    for (final (lat, lon) in _kWorldLandDots) {
      final p = _project(lat, lon, sinLat0, cosLat0, lon0, center, radius);
      if (p.z <= 0.02) continue;
      final alpha = (0.12 + 0.58 * p.z) * baseDotAlpha;
      final dotRadius = (0.95 + 0.85 * p.z) * dotScale;
      dotPaint.color = sphereInk.withValues(alpha: alpha.clamp(0.0, 0.78));
      canvas.drawCircle(Offset(p.x, p.y), dotRadius, dotPaint);
    }

    // 5. 出口位置信标（2 层半透明光环 + 亮点 + 右下角克制坐标标注）。
    if (hasBeacon) {
      final beaconColor = connected ? colors.signalUp : colors.accent;
      final bp = _project(
        latitude!.clamp(-85.0, 85.0),
        longitude!,
        sinLat0,
        cosLat0,
        lon0,
        center,
        radius,
      );
      final beaconOffset = Offset(bp.x, bp.y);

      if (bp.z >= -0.05) {
        final outerHaloRadius = (radius * 0.17).clamp(14.0, 26.0);
        final innerHaloRadius = (radius * 0.095).clamp(8.0, 15.0);

        canvas.drawCircle(
          beaconOffset,
          outerHaloRadius,
          Paint()..color = beaconColor.withValues(alpha: 0.14),
        );
        canvas.drawCircle(
          beaconOffset,
          outerHaloRadius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.8
            ..color = beaconColor.withValues(alpha: 0.34),
        );
        canvas.drawCircle(
          beaconOffset,
          innerHaloRadius,
          Paint()..color = beaconColor.withValues(alpha: 0.28),
        );
        canvas.drawCircle(
          beaconOffset,
          3.8,
          Paint()..color = beaconColor,
        );
        canvas.drawCircle(
          beaconOffset,
          1.5,
          Paint()..color = colors.onOcean.withValues(alpha: 0.94),
        );
      }

      // 坐标/地点标签停靠在右下角，避免干扰左侧状态标题与按钮。
      if (size.width >= 260 && size.height >= 160) {
        final coordText = _formatCoords(latitude!, longitude!);
        final trimmedLabel = locationLabel?.trim() ?? '';
        final displayText = trimmedLabel.isNotEmpty
            ? (compact ? trimmedLabel : '$trimmedLabel  $coordText')
            : coordText;

        final textColor = glass
            ? colors.inkSecondary.withValues(alpha: isDark ? 0.86 : 0.80)
            : colors.onOcean.withValues(alpha: 0.84);
        final tp = TextPainter(
          text: TextSpan(
            text: displayText,
            style: MeridianTheme.mono(
              size: compact ? 9.5 : 10.0,
              weight: FontWeight.w500,
              color: textColor,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: size.width * 0.46);

        final rightMargin = compact ? 14.0 : 20.0;
        final bottomMargin = compact ? 12.0 : 14.0;
        final labelTopLeft = Offset(
          size.width - rightMargin - tp.width,
          size.height - bottomMargin - tp.height,
        );

        // 从信标引出极细折线至标注左端。
        if (bp.z >= 0 && labelTopLeft.dx > beaconOffset.dx + 14) {
          final linePaint = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.75
            ..color = beaconColor.withValues(alpha: 0.42);
          final elbowY = labelTopLeft.dy + tp.height * 0.5;
          final elbowX = (labelTopLeft.dx - 10).clamp(
            beaconOffset.dx + 6,
            size.width - rightMargin,
          );
          final callout = Path()
            ..moveTo(beaconOffset.dx + 5, beaconOffset.dy + 4)
            ..lineTo(elbowX - 6, elbowY)
            ..lineTo(labelTopLeft.dx - 6, elbowY);
          canvas.drawPath(callout, linePaint);
        }

        tp.paint(canvas, labelTopLeft);
      }
    }

    canvas.restore();
  }

  static ({double x, double y, double z}) _project(
    double latDeg,
    double lonDeg,
    double sinLat0,
    double cosLat0,
    double lon0,
    Offset center,
    double radius,
  ) {
    final lat = latDeg * math.pi / 180.0;
    final lon = lonDeg * math.pi / 180.0;
    final sinLat = math.sin(lat);
    final cosLat = math.cos(lat);
    final dLon = lon - lon0;
    final cosDLon = math.cos(dLon);
    final sinDLon = math.sin(dLon);

    final x = center.dx + radius * cosLat * sinDLon;
    final y = center.dy - radius * (cosLat0 * sinLat - sinLat0 * cosLat * cosDLon);
    final z = sinLat0 * sinLat + cosLat0 * cosLat * cosDLon;
    return (x: x, y: y, z: z);
  }

  static String _formatCoords(double lat, double lon) {
    final ns = lat >= 0 ? 'N' : 'S';
    final ew = lon >= 0 ? 'E' : 'W';
    return '${lat.abs().toStringAsFixed(1)}°$ns ${lon.abs().toStringAsFixed(1)}°$ew';
  }

  @override
  bool shouldRepaint(MeridianGlobe oldDelegate) =>
      oldDelegate.colors != colors ||
      oldDelegate.glass != glass ||
      oldDelegate.connected != connected ||
      oldDelegate.latitude != latitude ||
      oldDelegate.longitude != longitude ||
      oldDelegate.locationLabel != locationLabel;
}

/// 精简全球陆地坐标点阵（约 390 点），覆盖六大洲与主要代理节点岛屿。
const List<(double, double)> _kWorldLandDots = <(double, double)>[
  // --- 格陵兰 / 北极圈 ---
  (76, -56), (76, -42), (76, -28),
  (72, -52), (72, -40), (72, -26),
  (68, -50), (68, -38), (64, -44),
  (65, -18), (64, -22), // 冰岛

  // --- 北美洲 ---
  (68, -162), (68, -148), (68, -134), (68, -120), (68, -104), (68, -90),
  (64, -164), (64, -152), (64, -140), (64, -126), (64, -112), (64, -98),
  (64, -74), (60, -158), (60, -146), (60, -134), (60, -122), (60, -108),
  (60, -96), (60, -78), (60, -68),
  (55, -130), (55, -122), (55, -112), (55, -102), (55, -92), (55, -80),
  (55, -70), (55, -62),
  (50, -126), (50, -118), (50, -108), (50, -98), (50, -88), (50, -76),
  (50, -66), (48, -56),
  (45, -122), (45, -114), (45, -104), (45, -94), (45, -84), (45, -74),
  (45, -66),
  (40, -122), (40, -114), (40, -106), (40, -96), (40, -88), (40, -80),
  (40, -74),
  (35, -120), (35, -112), (35, -104), (35, -96), (35, -88), (35, -80),
  (30, -114), (30, -106), (30, -98), (30, -90), (30, -82),
  (26, -110), (26, -104), (26, -98), (26, -81),
  (22, -105), (22, -99), (21, -89),
  (18, -100), (16, -92), (14, -87), (10, -84), (9, -79),
  (22, -79), (21, -76), // 古巴

  // --- 南美洲 ---
  (10, -74), (10, -67), (7, -75), (7, -66), (7, -58),
  (3, -76), (3, -68), (3, -60), (3, -52),
  (-1, -79), (-1, -70), (-1, -62), (-1, -54), (-1, -46),
  (-6, -80), (-6, -72), (-6, -64), (-6, -56), (-6, -48), (-6, -38),
  (-11, -76), (-11, -68), (-11, -60), (-11, -52), (-11, -44), (-11, -37),
  (-16, -72), (-16, -64), (-16, -56), (-16, -48), (-16, -40),
  (-22, -70), (-22, -62), (-22, -54), (-22, -46), (-22, -42),
  (-28, -70), (-28, -62), (-28, -54), (-28, -49),
  (-34, -71), (-34, -64), (-34, -57),
  (-40, -72), (-40, -66), (-46, -73), (-46, -68), (-52, -71),

  // --- 欧洲 ---
  (70, 20), (70, 28), (68, 16), (66, 20), (66, 26),
  (62, 7), (62, 14), (62, 22), (62, 28),
  (58, -4), (58, 12), (58, 22), (58, 30),
  (54, -2), (54, 10), (54, 18), (54, 26), (54, 34), (53, -8), // 英国/爱尔兰/北欧
  (51, 0), (50, 4), (50, 12), (50, 20), (50, 28), (50, 36),
  (46, -1), (46, 6), (46, 14), (46, 22), (46, 30), (46, 38),
  (42, -8), (42, -2), (42, 12), (42, 20), (42, 26),
  (39, -9), (39, -4), (38, 15), (38, 23),

  // --- 非洲 ---
  (35, -5), (35, 3), (35, 10), (33, -6), (33, 4), (33, 12),
  (31, 20), (31, 28), (31, 33),
  (27, -11), (27, -3), (27, 5), (27, 13), (27, 21), (27, 29), (27, 34),
  (22, -14), (22, -6), (22, 2), (22, 10), (22, 18), (22, 26), (22, 34),
  (16, -16), (16, -8), (16, 0), (16, 8), (16, 16), (16, 24), (16, 32), (16, 40),
  (10, -14), (10, -6), (10, 2), (10, 10), (10, 18), (10, 26), (10, 34), (10, 42), (10, 48),
  (5, -8), (5, 0), (5, 10), (5, 18), (5, 26), (5, 34), (5, 42), (5, 48),
  (0, 10), (0, 18), (0, 26), (0, 34), (0, 42),
  (-6, 13), (-6, 21), (-6, 29), (-6, 37),
  (-12, 14), (-12, 22), (-12, 30), (-12, 38),
  (-18, 13), (-18, 21), (-18, 29), (-18, 35), (-18, 46),
  (-24, 15), (-24, 23), (-24, 31), (-23, 45), // 马达加斯加
  (-30, 18), (-30, 26), (-33, 22),

  // --- 亚洲（含中东、俄罗斯、南亚、东亚、东南亚） ---
  (68, 40), (68, 56), (68, 72), (68, 88), (68, 104), (68, 120), (68, 136), (68, 152), (68, 168),
  (62, 38), (62, 52), (62, 66), (62, 80), (62, 94), (62, 108), (62, 122), (62, 136), (62, 150), (62, 162),
  (56, 42), (56, 54), (56, 66), (56, 78), (56, 90), (56, 102), (56, 114), (56, 126), (56, 138), (56, 158),
  (50, 44), (50, 56), (50, 68), (50, 80), (50, 92), (50, 104), (50, 116), (50, 128), (50, 138),
  (45, 48), (45, 60), (45, 72), (45, 84), (45, 96), (45, 108), (45, 120), (45, 132),
  (43, 142), // 北海道
  (40, 28), (40, 36), (40, 44), (40, 54), (40, 66), (40, 78), (40, 90), (40, 100), (40, 110), (40, 118), (40, 126),
  (36, 139), (35, 135), (33, 131), // 日本本州/九州
  (36, 127), // 韩国
  (35, 36), (35, 44), (35, 52), (35, 62), (35, 72), (35, 82), (35, 92), (35, 102), (35, 110), (35, 118),
  (31, 46), (31, 56), (31, 66), (31, 74), (31, 84), (31, 94), (31, 104), (31, 112), (31, 121),
  (26, 40), (26, 48), (26, 56), (26, 68), (26, 76), (26, 86), (26, 94), (26, 102), (26, 110), (26, 118),
  (24, 121), // 台湾
  (22, 42), (22, 50), (22, 58), (22, 72), (22, 80), (22, 88), (22, 98), (22, 106), (22, 114),
  (16, 44), (16, 52), (16, 74), (16, 80), (16, 98), (16, 104), (16, 108),
  (15, 121), (11, 124), (8, 125), // 菲律宾
  (12, 76), (12, 79), (8, 77), (7, 81), // 南印度 / 斯里兰卡
  (12, 102), (10, 106), (4, 102), (1, 104), // 中南半岛 / 马来 / 新加坡
  (3, 100), (0, 102), (-4, 104), (-7, 109), (-8, 115), // 苏门答腊 / 爪哇
  (3, 114), (-1, 115), (0, 121), (-3, 129), // 婆罗洲 / 苏拉威西 / 东印尼

  // --- 澳大利亚 & 新西兰 ---
  (-13, 132), (-13, 142),
  (-18, 124), (-18, 132), (-18, 140), (-18, 146),
  (-23, 116), (-23, 124), (-23, 132), (-23, 140), (-23, 148),
  (-28, 116), (-28, 124), (-28, 132), (-28, 140), (-28, 148), (-28, 152),
  (-33, 118), (-33, 128), (-33, 138), (-33, 146), (-33, 151),
  (-37, 142), (-37, 148),
  (-42, 147), // 塔斯马尼亚
  (-37, 175), (-42, 172), (-45, 169), // 新西兰
];
