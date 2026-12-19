import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../theme/meridian_theme.dart';

/// 连接区的品牌插画。线条只表示网络连接，不表示真实节点位置。
class MeridianGlobe extends CustomPainter {
  const MeridianGlobe(this.colors, {this.glass = false});

  final MeridianColors colors;
  final bool glass;

  // 简化的欧亚大陆与周边海岸。在单位球面上采样，边缘自然收窄。
  static final _land = _sampleLand();

  static List<Offset> _sampleLand() {
    final coast = Path();
    void island(List<double> coordinates) {
      coast.addPolygon([
        for (int i = 0; i < coordinates.length; i += 2)
          Offset(coordinates[i], coordinates[i + 1]),
      ], true);
    }

    island([
      -10,
      36,
      -9,
      44,
      -1,
      44,
      -6,
      49,
      4,
      51,
      10,
      55,
      13,
      54,
      20,
      55,
      28,
      60,
      20,
      66,
      13,
      57,
      5,
      59,
      14,
      68,
      25,
      71,
      41,
      67,
      41,
      63,
      60,
      69,
      70,
      72,
      75,
      67,
      87,
      74,
      109,
      77,
      114,
      72,
      138,
      71,
      139,
      67,
      161,
      70,
      179,
      65,
      176,
      60,
      160,
      60,
      157,
      51,
      153,
      59,
      142,
      58,
      139,
      54,
      141,
      48,
      133,
      42,
      129,
      41,
      130,
      36,
      126,
      34,
      125,
      40,
      119,
      39,
      123,
      36,
      120,
      33,
      122,
      30,
      120,
      25,
      109,
      20,
      106,
      21,
      109,
      14,
      105,
      9,
      100,
      14,
      104,
      2,
      100,
      5,
      96,
      16,
      91,
      22,
      87,
      21,
      81,
      16,
      77,
      7,
      73,
      13,
      69,
      22,
      66,
      25,
      57,
      26,
      50,
      30,
      56,
      22,
      51,
      17,
      43,
      13,
      39,
      22,
      35,
      28,
      30,
      31,
      34,
      36,
      27,
      36,
      23,
      40,
      23,
      36,
      19,
      42,
      13,
      45,
      17,
      39,
      12,
      42,
      8,
      44,
      4,
      43,
      1,
      40,
    ]);
    island([
      -17,
      15,
      -12,
      28,
      -4,
      36,
      11,
      37,
      13,
      33,
      22,
      32,
      28,
      31,
      34,
      30,
      44,
      12,
      51,
      11,
      42,
      -2,
      39,
      -11,
      35,
      -25,
      23,
      -35,
      17,
      -34,
      12,
      -16,
      9,
      -4,
      7,
      5,
      -6,
      5,
    ]);
    island([
      113,
      -22,
      117,
      -16,
      130,
      -12,
      136,
      -15,
      143,
      -10,
      153,
      -26,
      149,
      -36,
      135,
      -34,
      130,
      -31,
      115,
      -35,
    ]);
    island([95, 6, 105, -3, 105, -6, 113, -7, 108, -8, 99, -3]);
    island([109, 1, 118, 7, 119, -3, 114, -4, 109, -3]);
    island([131, -2, 139, -1, 153, -7, 145, -9, 134, -5]);
    island([130, 31, 140, 38, 142, 45, 146, 43, 140, 35, 132, 32]);
    island([120, 19, 124, 17, 126, 6, 122, 10]);
    island([45, -25, 44, -19, 50, -13, 49, -22]);
    island([-6, 50, -5, 59, 1, 52]);
    final points = <Offset>[];
    for (var y = -88.0; y <= 88; y += 1.65) {
      final lat = y * math.pi / 180;
      final scale = math.cos(lat);
      for (var x = -20.0; x < 180; x += 1.65 / scale) {
        final lon = (x - 78) * math.pi / 180;
        if (math.cos(lon) <= 0 || !coast.contains(Offset(x, y))) continue;
        points.add(Offset(scale * math.sin(lon), -math.sin(lat)));
      }
    }
    return points;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final ink = colors.onOcean;
    final glow = colors.routeLight;
    final radius = glass
        ? math.min(size.width * .263, size.height * .55)
        : math.min(size.width * 0.33, size.height * 0.72);
    if (radius <= 0) return;
    final centerX = glass
        ? size.width - radius * .98
        : size.width < 600
        ? size.width * 0.865
        : size.width * 0.82;
    final center = Offset(centerX, size.height * (glass ? .56 : .71));
    final r = radius;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-.22);
    final bounds = Rect.fromCircle(center: Offset.zero, radius: r);
    if (glass) {
      final halo = Rect.fromCircle(center: Offset.zero, radius: r * 1.42);
      canvas.drawCircle(
        Offset.zero,
        r * 1.42,
        Paint()
          ..shader = RadialGradient(
            colors: [
              colors.sky.withValues(alpha: .55),
              colors.sky.withValues(alpha: 0),
            ],
            stops: const [.58, 1],
          ).createShader(halo),
      );
    }
    final orb = Paint()
      ..shader = glass
          ? RadialGradient(
              center: const Alignment(-.39, -.61),
              radius: .86,
              colors: [
                glow.withValues(alpha: .92),
                colors.sky.withValues(alpha: .86),
                colors.ocean.withValues(alpha: .94),
                colors.sky.withValues(alpha: .72),
              ],
              stops: const [0, .42, .84, 1],
            ).createShader(bounds)
          : RadialGradient(
              center: const Alignment(-.22, .25),
              radius: .66,
              colors: [
                colors.ocean.withValues(alpha: .08),
                glow.withValues(alpha: .15),
                ink.withValues(alpha: .33),
              ],
              stops: const [0, .91, 1],
            ).createShader(bounds);
    canvas.drawCircle(Offset.zero, r, orb);
    if (glass) {
      final sheen = Paint()
        ..shader = RadialGradient(
          radius: .5,
          colors: [
            ink.withValues(alpha: 0),
            glow.withValues(alpha: .32),
            ink.withValues(alpha: .95),
          ],
          stops: const [.82, .97, 1],
        ).createShader(bounds);
      canvas.drawCircle(Offset.zero, r, sheen);
    }
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .75;
    for (final ring in [1.0, 1.09, 1.25]) {
      line.color = glass
          ? colors.accent.withValues(alpha: .22)
          : ink.withValues(alpha: ring == 1 ? .4 : .14);
      canvas.drawCircle(Offset.zero, r * ring, line);
    }
    line.color = glow.withValues(alpha: .23);
    for (int i = 1; i <= 5; i++) {
      final width = r * math.sin(i * math.pi / 12);
      canvas.drawOval(Rect.fromLTRB(-width, -r, width, r), line);
    }
    for (int i = -5; i <= 5; i++) {
      final y = r * math.sin(i * math.pi / 12);
      final x = r * math.cos(i * math.pi / 12);
      canvas.drawLine(Offset(-x, y), Offset(x, y), line);
    }
    final dot = Paint()..color = ink.withValues(alpha: glass ? .69 : .48);
    for (final point in _land) {
      canvas.drawCircle(point * r, r * .0065, dot);
    }

    void link(Offset from, Offset control, Offset to) {
      final path = Path()
        ..moveTo(from.dx * r, from.dy * r)
        ..quadraticBezierTo(
          control.dx * r,
          control.dy * r,
          to.dx * r,
          to.dy * r,
        );
      line
        ..strokeWidth = 1.25
        ..shader = LinearGradient(
          colors: [glow.withValues(alpha: .3), ink, glow],
        ).createShader(path.getBounds());
      canvas.drawPath(path, line);
    }

    const hub = Offset(.38, -.42);
    const west = Offset(-.69, -.62);
    const south = Offset(-.31, .12);
    const east = Offset(.81, -.1);
    link(west, const Offset(-.1, -1.27), hub);
    link(west, const Offset(-.22, -.53), south);
    link(south, const Offset(-.04, -.46), hub);
    link(hub, const Offset(.94, -.79), east);
    link(south, const Offset(.2, -.25), east);
    for (final point in [west, south, hub, east]) {
      final p = point * r;
      canvas.drawCircle(p, 11, Paint()..color = ink.withValues(alpha: .17));
      canvas.drawCircle(p, 6, Paint()..color = colors.sky);
      canvas.drawCircle(p, 4, Paint()..color = ink);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(MeridianGlobe oldDelegate) =>
      oldDelegate.colors != colors || oldDelegate.glass != glass;
}
