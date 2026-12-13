import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models/telemetry_snapshot.dart';
import '../theme/meridian_theme.dart';
import 'meridian_components.dart';

class TrafficOscilloscope extends StatelessWidget {
  const TrafficOscilloscope({
    super.key,
    required this.samples,
    required this.currentDownBps,
    required this.currentUpBps,
    required this.totalDownBytes,
    required this.totalUpBytes,
    required this.activeConnectionsCount,
  });

  final List<TrafficSample> samples;
  final int currentDownBps;
  final int currentUpBps;
  final int totalDownBytes;
  final int totalUpBytes;
  final int activeConnectionsCount;

  int _computeCeilingBps() {
    var peak = 64 * 1024; // 64 KB/s minimum floor scale
    for (final s in samples) {
      if (s.downlinkBps > peak) peak = s.downlinkBps;
      if (s.uplinkBps > peak) peak = s.uplinkBps;
    }
    // Round up to a clean instrument step
    final steps = <int>[
      64 * 1024,
      256 * 1024,
      512 * 1024,
      1024 * 1024,
      2 * 1024 * 1024,
      5 * 1024 * 1024,
      10 * 1024 * 1024,
      25 * 1024 * 1024,
      50 * 1024 * 1024,
      100 * 1024 * 1024,
    ];
    for (final step in steps) {
      if (peak <= step) return step;
    }
    return ((peak / (50 * 1024 * 1024)).ceil()) * 50 * 1024 * 1024;
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final ceilingBps = _computeCeilingBps();
    final compact = MeridianTheme.isCompact(context);
    final chartHeight = compact ? 125.0 : 110.0;
    Widget rate(String label, int bps, Color color, IconData icon) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: mc.inkSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              formatBytes(bps, perSecond: true),
              style: MeridianTheme.tabular(
                size: compact ? 21 : 25,
                weight: FontWeight.w700,
                color: mc.inkPrimary,
              ),
            ),
          ),
        ],
      ),
    );

    return MeridianCard(
      padding: EdgeInsets.all(compact ? 16 : 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianSectionHeader(
            title: '实时流量',
            badge: Text(
              '最近 60 秒',
              style: TextStyle(fontSize: 12, color: mc.inkMuted),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              rate('下行', currentDownBps, mc.accent, Icons.south_west_rounded),
              rate('上行', currentUpBps, mc.signalUp, Icons.north_east_rounded),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CustomPaint(
                      size: Size.fromHeight(chartHeight),
                      painter: _OscilloscopePainter(
                        samples: samples,
                        ceilingBps: ceilingBps,
                        downColor: mc.accent,
                        upColor: mc.signalUp,
                        gridColor: mc.border,
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const _ScaleLabel(text: '−60 s'),
                        if (!compact) const _ScaleLabel(text: '−45 s'),
                        const _ScaleLabel(text: '−30 s'),
                        if (!compact) const _ScaleLabel(text: '−15 s'),
                        const _ScaleLabel(text: '0 s'),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                height: chartHeight,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _ScaleLabel(text: formatBytes(ceilingBps, perSecond: true)),
                    _ScaleLabel(
                      text: formatBytes(ceilingBps ~/ 2, perSecond: true),
                    ),
                    const _ScaleLabel(text: '0 B/s'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ScaleLabel extends StatelessWidget {
  const _ScaleLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Text(
      text,
      style: MeridianTheme.tabular(
        size: 11,
        weight: FontWeight.w500,
        color: mc.inkMuted,
      ),
    );
  }
}

class _OscilloscopePainter extends CustomPainter {
  const _OscilloscopePainter({
    required this.samples,
    required this.ceilingBps,
    required this.downColor,
    required this.upColor,
    required this.gridColor,
  });

  final List<TrafficSample> samples;
  final int ceilingBps;
  final Color downColor;
  final Color upColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final hGridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.8;
    final vGridPaint = Paint()
      ..color = gridColor.withValues(alpha: .6)
      ..strokeWidth = 0.8;

    // 4 horizontal reticle lines
    for (var i = 1; i < 4; i++) {
      final y = size.height * (i / 4.0);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), hGridPaint);
    }

    // 6 vertical 10-second reticle lines
    for (var i = 1; i < 4; i++) {
      final x = size.width * (i / 4.0);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), vGridPaint);
    }

    if (samples.length < 2 || ceilingBps <= 0) return;
    if (samples.every((s) => s.downlinkBps == 0 && s.uplinkBps == 0)) {
      canvas.drawLine(
        Offset(0, size.height - 6),
        Offset(size.width, size.height - 6),
        hGridPaint,
      );
      return;
    }

    _drawTrace(
      canvas: canvas,
      size: size,
      values: samples.map((s) => s.downlinkBps).toList(),
      strokeColor: downColor,
      fillAlphaTop: 0.26,
    );
    _drawTrace(
      canvas: canvas,
      size: size,
      values: samples.map((s) => s.uplinkBps).toList(),
      strokeColor: upColor,
      fillAlphaTop: 0.16,
    );
  }

  void _drawTrace({
    required Canvas canvas,
    required Size size,
    required List<int> values,
    required Color strokeColor,
    required double fillAlphaTop,
  }) {
    final count = values.length;
    final dx = size.width / (count - 1);
    const topPad = 4.0;
    const bottomPad = 6.0;
    final baselineY = size.height - bottomPad;
    final usableHeight = math.max(1.0, baselineY - topPad);
    final points = <Offset>[];
    for (var i = 0; i < count; i++) {
      final x = i * dx;
      final normalized = math.min(1.0, math.max(0.0, values[i] / ceilingBps));
      final y = baselineY - (normalized * usableHeight);
      points.add(Offset(x, y));
    }

    final linePath = Path()..moveTo(points.first.dx, points.first.dy);
    final fillPath = Path()
      ..moveTo(points.first.dx, baselineY)
      ..lineTo(points.first.dx, points.first.dy);

    for (var i = 0; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];
      final midX = (p0.dx + p1.dx) / 2;
      linePath.cubicTo(midX, p0.dy, midX, p1.dy, p1.dx, p1.dy);
      fillPath.cubicTo(midX, p0.dy, midX, p1.dy, p1.dx, p1.dy);
    }

    fillPath
      ..lineTo(size.width, baselineY)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          strokeColor.withValues(alpha: fillAlphaTop),
          strokeColor.withValues(alpha: 0.0),
        ],
      ).createShader(Offset.zero & size)
      ..style = PaintingStyle.fill;

    final strokePaint = Paint()
      ..color = strokeColor
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    canvas.drawPath(fillPath, fillPaint);
    canvas.drawPath(linePath, strokePaint);

    // Live endpoint beacon when throughput is active
    if (values.last > 0) {
      final last = points.last;
      canvas.drawCircle(
        last,
        5.0,
        Paint()..color = strokeColor.withValues(alpha: 0.25),
      );
      canvas.drawCircle(last, 2.6, Paint()..color = strokeColor);
    }
  }

  @override
  bool shouldRepaint(covariant _OscilloscopePainter oldDelegate) {
    return oldDelegate.samples != samples ||
        oldDelegate.ceilingBps != ceilingBps ||
        oldDelegate.downColor != downColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.upColor != upColor;
  }
}
