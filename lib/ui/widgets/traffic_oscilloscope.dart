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

    final metricTiles = [
      _MetricReadoutTile(
        label: '实时下行',
        value: formatBytes(currentDownBps, perSecond: true),
        accentColor: mc.accent,
        dotColor: mc.accent,
      ),
      _MetricReadoutTile(
        label: '实时上行',
        value: formatBytes(currentUpBps, perSecond: true),
        accentColor: mc.signalUp,
        dotColor: mc.signalUp,
      ),
      _MetricReadoutTile(
        label: '累计接收',
        value: formatBytes(totalDownBytes),
      ),
      _MetricReadoutTile(
        label: '累计发送',
        value: formatBytes(totalUpBytes),
      ),
      _MetricReadoutTile(
        label: '并发连接',
        value: '$activeConnectionsCount',
      ),
    ];

    return MeridianCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianSectionHeader(
            icon: Icons.show_chart_rounded,
            iconColor: mc.accent,
            title: '实时流量',
            badge: const MeridianPill(text: '最近 60 秒'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _TraceLegendDot(color: mc.accent, label: '下行'),
                const SizedBox(width: 12),
                _TraceLegendDot(color: mc.signalUp, label: '上行'),
              ],
            ),
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= 500) {
                return Row(
                  children: [
                    for (var i = 0; i < metricTiles.length; i++) ...[
                      Expanded(child: metricTiles[i]),
                      if (i != metricTiles.length - 1)
                        const SizedBox(width: 10),
                    ],
                  ],
                );
              }
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: metricTiles,
              );
            },
          ),
          const SizedBox(height: 16),
          Container(
            height: 210,
            decoration: BoxDecoration(
              color: mc.surfaceRecessed,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: mc.borderSubtle),
            ),
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _OscilloscopePainter(
                      samples: samples,
                      ceilingBps: ceilingBps,
                      downColor: mc.accent,
                      upColor: mc.signalUp,
                      gridColor: mc.border,
                    ),
                  ),
                ),
                Positioned(
                  right: 4,
                  top: 2,
                  child: _ScaleLabelPill(
                    text: formatBytes(ceilingBps, perSecond: true),
                  ),
                ),
                Positioned(
                  right: 4,
                  top: 91,
                  child: _ScaleLabelPill(
                    text: formatBytes(ceilingBps ~/ 2, perSecond: true),
                  ),
                ),
                const Positioned(
                  right: 4,
                  bottom: 2,
                  child: _ScaleLabelPill(text: '0 B/s'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ScaleLabelPill extends StatelessWidget {
  const _ScaleLabelPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: mc.surface.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: MeridianTheme.mono(size: 10, color: mc.inkMuted),
      ),
    );
  }
}

class _TraceLegendDot extends StatelessWidget {
  const _TraceLegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2.5),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: mc.inkSecondary,
          ),
        ),
      ],
    );
  }
}

class _MetricReadoutTile extends StatelessWidget {
  const _MetricReadoutTile({
    required this.label,
    required this.value,
    this.accentColor,
    this.dotColor,
  });

  final String label;
  final String value;
  final Color? accentColor;
  final Color? dotColor;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      constraints: const BoxConstraints(minWidth: 96),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: mc.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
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
                const SizedBox(width: 5),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: mc.inkMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeridianTheme.mono(
              size: 13.5,
              weight: FontWeight.w600,
              color: accentColor ?? mc.inkPrimary,
            ),
          ),
        ],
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
      ..color = gridColor.withValues(alpha: 0.42)
      ..strokeWidth = 0.8;
    final vGridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.26)
      ..strokeWidth = 0.8;

    // 4 horizontal reticle lines
    for (var i = 1; i < 4; i++) {
      final y = size.height * (i / 4.0);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), hGridPaint);
    }

    // 6 vertical 10-second reticle lines
    for (var i = 1; i < 6; i++) {
      final x = size.width * (i / 6.0);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), vGridPaint);
    }

    if (samples.length < 2 || ceilingBps <= 0) return;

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
    final points = <Offset>[];
    for (var i = 0; i < count; i++) {
      final x = i * dx;
      final normalized = math.min(1.0, math.max(0.0, values[i] / ceilingBps));
      final y = size.height - (normalized * (size.height - 6)) - 2;
      points.add(Offset(x, y));
    }

    final linePath = Path()..moveTo(points.first.dx, points.first.dy);
    final fillPath = Path()
      ..moveTo(points.first.dx, size.height)
      ..lineTo(points.first.dx, points.first.dy);

    for (var i = 0; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];
      final midX = (p0.dx + p1.dx) / 2;
      linePath.cubicTo(midX, p0.dy, midX, p1.dy, p1.dx, p1.dy);
      fillPath.cubicTo(midX, p0.dy, midX, p1.dy, p1.dx, p1.dy);
    }

    fillPath
      ..lineTo(size.width, size.height)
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
      canvas.drawCircle(
        last,
        2.6,
        Paint()..color = strokeColor,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _OscilloscopePainter oldDelegate) {
    return oldDelegate.samples != samples ||
        oldDelegate.ceilingBps != ceilingBps ||
        oldDelegate.downColor != downColor ||
        oldDelegate.upColor != upColor;
  }
}
