import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models/telemetry_snapshot.dart';
import '../theme/meridian_glass.dart';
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
    this.revision,
    this.compact = false,
  });

  final List<TrafficSample> samples;
  final int currentDownBps;
  final int currentUpBps;
  final int totalDownBytes;
  final int totalUpBytes;
  final int activeConnectionsCount;
  final int? revision;
  final bool compact;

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
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final mc = context.mc;
    final ceilingBps = _computeCeilingBps();
    final isMobileCompact = MeridianTheme.isCompact(context);
    final isTight = compact || isMobileCompact;
    final cardPadding = compact
        ? MeridianSpace.allSm
        : MeridianSpace.allMd;
    final chartHeight = isMobileCompact ? 128.0 : (compact ? 120.0 : 112.0);

    Widget rate(
      String label,
      int bps,
      Color color,
      Color badgeBg,
      IconData icon,
    ) => Expanded(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: MeridianSpace.xl,
            height: MeridianSpace.xl,
            decoration: BoxDecoration(
              color: badgeBg,
              borderRadius: MeridianRadius.rSm,
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              size: isTight ? MeridianIconSize.sm : MeridianIconSize.md,
              color: color,
            ),
          ),
          const SizedBox(width: MeridianSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: MeridianSpace.xxs),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    formatBytes(bps, perSecond: true),
                    style: MeridianTheme.tabular(
                      size: isTight
                          ? MeridianType.headline
                          : MeridianType.display,
                      weight: FontWeight.w700,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return MeridianCard(
      surface: MeridianCardSurface.solid,
      glassTier: MeridianGlassTier.secondary,
      padding: cardPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianSectionHeader(
            title: '实时流量',
            badge: MeridianPill(
              text: '最近 60 秒',
              fg: colorScheme.onSurfaceVariant,
              bg: colorScheme.surfaceContainerHighest,
            ),
          ),
          SizedBox(height: compact ? MeridianSpace.sm : MeridianSpace.md),
          Row(
            children: [
              rate(
                '下行',
                currentDownBps,
                mc.accent,
                mc.accentSoft,
                Icons.south_west_rounded,
              ),
              const SizedBox(width: MeridianSpace.sm),
              rate(
                '上行',
                currentUpBps,
                mc.signalUp,
                mc.signalUpSoft,
                Icons.north_east_rounded,
              ),
            ],
          ),
          SizedBox(height: compact ? MeridianSpace.sm : MeridianSpace.md),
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
                        revision: revision,
                        ceilingBps: ceilingBps,
                        downColor: mc.accent,
                        upColor: mc.signalUp,
                        gridColor: colorScheme.outlineVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const _ScaleLabel(text: '−60 s'),
                        if (!isMobileCompact) const _ScaleLabel(text: '−45 s'),
                        const _ScaleLabel(text: '−30 s'),
                        if (!isMobileCompact) const _ScaleLabel(text: '−15 s'),
                        const _ScaleLabel(text: '0 s'),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: MeridianSpace.sm),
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
        size: MeridianType.caption,
        weight: FontWeight.w500,
        color: mc.inkMuted,
      ),
    );
  }
}

class _OscilloscopePainter extends CustomPainter {
  _OscilloscopePainter({
    required this.samples,
    required this.ceilingBps,
    required this.downColor,
    required this.upColor,
    required this.gridColor,
    this.revision,
  }) : _sampleCount = samples.length,
       _firstTimestamp = samples.isNotEmpty ? samples.first.timestamp : null,
       _lastTimestamp = samples.isNotEmpty ? samples.last.timestamp : null,
       _lastDownBps = samples.isNotEmpty ? samples.last.downlinkBps : 0,
       _lastUpBps = samples.isNotEmpty ? samples.last.uplinkBps : 0;

  final List<TrafficSample> samples;
  final int? revision;
  final int ceilingBps;
  final Color downColor;
  final Color upColor;
  final Color gridColor;

  final int _sampleCount;
  final DateTime? _firstTimestamp;
  final DateTime? _lastTimestamp;
  final int _lastDownBps;
  final int _lastUpBps;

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

    // 4 vertical reticle lines
    for (var i = 1; i < 4; i++) {
      final x = size.width * (i / 4.0);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), vGridPaint);
    }

    if (samples.length < 2 || ceilingBps <= 0) return;
    var allZero = true;
    for (var i = 0; i < samples.length; i++) {
      final sample = samples[i];
      if (sample.downlinkBps != 0 || sample.uplinkBps != 0) {
        allZero = false;
        break;
      }
    }
    if (allZero) {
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
      isDownlink: true,
      strokeColor: downColor,
      fillAlphaTop: 0.26,
    );
    _drawTrace(
      canvas: canvas,
      size: size,
      isDownlink: false,
      strokeColor: upColor,
      fillAlphaTop: 0.16,
    );
  }

  void _drawTrace({
    required Canvas canvas,
    required Size size,
    required bool isDownlink,
    required Color strokeColor,
    required double fillAlphaTop,
  }) {
    final count = samples.length;
    final dx = size.width / (count - 1);
    const topPad = 4.0;
    const bottomPad = 6.0;
    final baselineY = size.height - bottomPad;
    final usableHeight = math.max(1.0, baselineY - topPad);

    double yAt(int index) {
      final value = isDownlink
          ? samples[index].downlinkBps
          : samples[index].uplinkBps;
      final normalized = math.min(1.0, math.max(0.0, value / ceilingBps));
      return baselineY - (normalized * usableHeight);
    }

    var prevX = 0.0;
    var prevY = yAt(0);
    final linePath = Path()..moveTo(prevX, prevY);
    final fillPath = Path()
      ..moveTo(prevX, baselineY)
      ..lineTo(prevX, prevY);

    for (var i = 1; i < count; i++) {
      final x = i * dx;
      final y = yAt(i);
      final midX = (prevX + x) / 2;
      linePath.cubicTo(midX, prevY, midX, y, x, y);
      fillPath.cubicTo(midX, prevY, midX, y, x, y);
      prevX = x;
      prevY = y;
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
    final lastVal = isDownlink
        ? samples.last.downlinkBps
        : samples.last.uplinkBps;
    if (lastVal > 0) {
      final last = Offset(prevX, prevY);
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
    if (oldDelegate.ceilingBps != ceilingBps ||
        oldDelegate.downColor != downColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.upColor != upColor) {
      return true;
    }
    if (revision != null || oldDelegate.revision != null) {
      return oldDelegate.revision != revision;
    }
    return oldDelegate._sampleCount != _sampleCount ||
        oldDelegate._firstTimestamp != _firstTimestamp ||
        oldDelegate._lastTimestamp != _lastTimestamp ||
        oldDelegate._lastDownBps != _lastDownBps ||
        oldDelegate._lastUpBps != _lastUpBps;
  }
}
