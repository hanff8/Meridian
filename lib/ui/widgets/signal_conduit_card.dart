import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models/telemetry_snapshot.dart';
import '../../core/net/port_inspector.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import 'meridian_components.dart';
import 'port_conflict_dialog.dart';

class SignalConduitCard extends StatefulWidget {
  const SignalConduitCard({
    super.key,
    required this.controller,
    required this.onOpenNodes,
  });

  final AppController controller;
  final VoidCallback onOpenNodes;

  @override
  State<SignalConduitCard> createState() => _SignalConduitCardState();
}

class _SignalConduitCardState extends State<SignalConduitCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );
  Timer? _uptimeTicker;

  @override
  void initState() {
    super.initState();
    _syncAnimations();
    widget.controller.addListener(_syncAnimations);
  }

  void _syncAnimations() {
    if (!mounted) return;
    if (widget.controller.isConnected) {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat();
      }
      _uptimeTicker ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      if (_pulseController.isAnimating) {
        _pulseController.stop();
      }
      _uptimeTicker?.cancel();
      _uptimeTicker = null;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncAnimations);
    _uptimeTicker?.cancel();
    _pulseController.dispose();
    super.dispose();
  }

  final PortInspector _portInspector = PortInspector();
  bool _checkingPorts = false;

  Future<void> _handlePowerPressed() async {
    final ctrl = widget.controller;
    if (ctrl.isConnected || ctrl.lifecycleState.isBusy || _checkingPorts) {
      if (!ctrl.lifecycleState.isBusy && !_checkingPorts) {
        await ctrl.toggleTunnel();
      }
      return;
    }

    setState(() => _checkingPorts = true);
    try {
      final settings = ctrl.settings;
      final portsToCheck = <(int, String)>[
        (settings.mixedPort, 'Mixed 代理入站'),
        if (settings.clashApiPort != settings.mixedPort)
          (settings.clashApiPort, 'Clash API 控制端口'),
      ];

      for (final (port, label) in portsToCheck) {
        final occupant = await _portInspector.inspectPort(port);
        if (occupant == null) continue;
        if (!mounted) return;

        final choice = await showPortConflictDialog(
          context,
          occupant: occupant,
          serviceName: label,
        );
        if (!mounted) return;
        if (choice != PortConflictChoice.killAndStart || !occupant.canKill) {
          return;
        }
        final killed = await _portInspector.killProcess(occupant.pid!);
        final freed =
            killed && await _portInspector.waitPortFree(occupant.port);
        if (!freed) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  '无法释放端口 ${occupant.port}，请手动关闭占用进程或以管理员权限重试',
                ),
              ),
            );
          }
          return;
        }
      }
    } finally {
      if (mounted) setState(() => _checkingPorts = false);
    }

    if (mounted) {
      await ctrl.toggleTunnel();
    }
  }

  String _formatUptime() {
    final started = widget.controller.engineStatus.startedAt;
    if (!widget.controller.isConnected || started == null) {
      return '00:00:00';
    }
    final diff = DateTime.now().difference(started);
    final h = diff.inHours.toString().padLeft(2, '0');
    final m = (diff.inMinutes % 60).toString().padLeft(2, '0');
    final s = (diff.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final ctrl = widget.controller;
    final state = ctrl.lifecycleState;
    final connected = ctrl.isConnected;
    final settings = ctrl.settings;
    final primaryTag = ctrl.currentPrimaryOutboundTag;
    final primaryNode = ctrl.currentPrimaryNode;
    final delay = ctrl.latencyForTag(primaryTag);
    final version = ctrl.engineStatus.coreVersion;

    final statusColor = switch (state) {
      TunnelLifecycleState.connected => mc.signalUp,
      TunnelLifecycleState.starting ||
      TunnelLifecycleState.stopping =>
        mc.warning,
      TunnelLifecycleState.error => mc.danger,
      TunnelLifecycleState.disconnected => mc.inkMuted,
    };

    final washColor = switch (state) {
      TunnelLifecycleState.connected => mc.signalUp,
      TunnelLifecycleState.error => mc.danger,
      _ => mc.accent,
    };

    final backgroundGradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Color.alphaBlend(
          washColor.withValues(alpha: connected ? 0.065 : 0.035),
          mc.surface,
        ),
        mc.surface,
      ],
    );

    return MeridianCard(
      highlighted: connected,
      highlightColor: mc.signalUp,
      backgroundGradient: backgroundGradient,
      padding: const EdgeInsets.all(18),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 740;

          final headerRow = Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                  boxShadow: connected
                      ? [
                          BoxShadow(
                            color: mc.signalUp.withValues(alpha: 0.55),
                            blurRadius: 8,
                            spreadRadius: 1,
                          ),
                        ]
                      : null,
                ),
              ),
              const SizedBox(width: 9),
              Text(
                connected ? '实时信号链路已建立' : '信号链路待命',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
              const SizedBox(width: 10),
              MeridianPill(
                text: '${ctrl.engineStatus.driverName}'
                    '${version.isNotEmpty ? " · v$version" : ""}',
              ),
              const Spacer(),
              MeridianPill(
                icon: Icons.schedule_rounded,
                text: '会话 ${_formatUptime()}',
                fg: connected ? mc.inkPrimary : mc.inkMuted,
              ),
            ],
          );

          final stageInbound = _ConduitStageBox(
            icon: Icons.login_rounded,
            label: '本地入站',
            title: 'Mixed :${settings.mixedPort}',
            subtitle: [
              if (settings.systemProxyEnabled) '系统代理已接管' else '仅监听端口',
              if (settings.tunEnabled || settings.isMobilePlatform) 'TUN 已挂载',
            ].join(' · '),
            badgeText: settings.allowLan ? 'LAN 开放' : '127.0.0.1',
            active: connected,
          );

          final stageRouter = _ConduitStageBox(
            icon: Icons.alt_route_rounded,
            label: '分流引擎',
            title: settings.routingMode.label,
            subtitle: settings.bypassLanAndChina ? '国内与局域网直连' : '全量规则匹配',
            badgeText: 'DNS 防污染',
            active: connected,
          );

          final stageOutbound = _ConduitStageBox(
            icon: Icons.public_rounded,
            label: '当前出站 (点击切换)',
            title: primaryTag,
            subtitle: primaryNode != null
                ? '${primaryNode.displayProtocol} · ${primaryNode.endpointLabel}'
                : '策略转发',
            badgeText: delay != null ? '$delay ms' : '测速待命',
            badgeColor: delay != null ? mc.latencyColor(delay) : null,
            badgeBg: delay != null ? mc.latencyBg(delay) : null,
            active: connected,
            onTap: widget.onOpenNodes,
          );

          final powerControl = _PowerEngageControl(
            state: state,
            onPressed: _handlePowerPressed,
            fullWidth: !isWide,
          );

          if (isWide) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                headerRow,
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(flex: 3, child: stageInbound),
                    SizedBox(
                      width: 36,
                      height: 44,
                      child: AnimatedBuilder(
                        animation: _pulseController,
                        builder: (context, _) => CustomPaint(
                          painter: _SignalLinkPainter(
                            progress: _pulseController.value,
                            active: connected,
                            lineColor: mc.borderStrong,
                            pulseColor: mc.accent,
                          ),
                        ),
                      ),
                    ),
                    Expanded(flex: 3, child: stageRouter),
                    SizedBox(
                      width: 36,
                      height: 44,
                      child: AnimatedBuilder(
                        animation: _pulseController,
                        builder: (context, _) => CustomPaint(
                          painter: _SignalLinkPainter(
                            progress: (_pulseController.value + 0.45) % 1.0,
                            active: connected,
                            lineColor: mc.borderStrong,
                            pulseColor: mc.signalUp,
                          ),
                        ),
                      ),
                    ),
                    Expanded(flex: 4, child: stageOutbound),
                    const SizedBox(width: 18),
                    powerControl,
                  ],
                ),
              ],
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              headerRow,
              const SizedBox(height: 14),
              stageInbound,
              const SizedBox(height: 8),
              stageRouter,
              const SizedBox(height: 8),
              stageOutbound,
              const SizedBox(height: 14),
              powerControl,
            ],
          );
        },
      ),
    );
  }
}

class _ConduitStageBox extends StatefulWidget {
  const _ConduitStageBox({
    required this.icon,
    required this.label,
    required this.title,
    required this.subtitle,
    required this.badgeText,
    required this.active,
    this.badgeColor,
    this.badgeBg,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String title;
  final String subtitle;
  final String badgeText;
  final bool active;
  final Color? badgeColor;
  final Color? badgeBg;
  final VoidCallback? onTap;

  @override
  State<_ConduitStageBox> createState() => _ConduitStageBoxState();
}

class _ConduitStageBoxState extends State<_ConduitStageBox> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final interactive = widget.onTap != null;
    final borderColor = _hovered && interactive
        ? mc.accent.withValues(alpha: 0.55)
        : (widget.active ? mc.border : mc.borderSubtle);

    final box = AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: _hovered && interactive ? mc.surfaceHover : mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                widget.icon,
                size: 13,
                color: widget.active ? mc.accent : mc.inkMuted,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: mc.inkMuted,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: widget.badgeBg ?? mc.surface,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: mc.borderSubtle),
                ),
                child: Text(
                  widget.badgeText,
                  style: MeridianTheme.mono(
                    size: 10.5,
                    weight: FontWeight.w600,
                    color: widget.badgeColor ?? mc.inkSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeridianTheme.tabular(
                    size: 14.5,
                    weight: FontWeight.w700,
                    color: mc.inkPrimary,
                  ),
                ),
              ),
              if (interactive)
                Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: _hovered ? mc.accent : mc.inkMuted,
                ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            widget.subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: mc.inkSecondary),
          ),
        ],
      ),
    );

    if (!interactive) return box;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: widget.onTap,
          child: box,
        ),
      ),
    );
  }
}

class _PowerEngageControl extends StatelessWidget {
  const _PowerEngageControl({
    required this.state,
    required this.onPressed,
    required this.fullWidth,
  });

  final TunnelLifecycleState state;
  final VoidCallback onPressed;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final connected = state == TunnelLifecycleState.connected;
    final busy = state.isBusy;

    final startColor = connected ? mc.signalUp : mc.accent;
    final endColor = connected ? mc.signalUpEnd : mc.accentEnd;
    final label = switch (state) {
      TunnelLifecycleState.connected => '断开隧道',
      TunnelLifecycleState.starting => '正在启动',
      TunnelLifecycleState.stopping => '正在断开',
      TunnelLifecycleState.error => '重新启动',
      TunnelLifecycleState.disconnected => '启动隧道',
    };

    return Container(
      width: fullWidth ? double.infinity : 146,
      height: fullWidth ? 46 : 76,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: busy
              ? [
                  startColor.withValues(alpha: 0.65),
                  endColor.withValues(alpha: 0.65),
                ]
              : [startColor, endColor],
        ),
        borderRadius: BorderRadius.circular(11),
        boxShadow: busy
            ? null
            : [
                BoxShadow(
                  color: startColor.withValues(alpha: 0.34),
                  blurRadius: 16,
                  offset: const Offset(0, 5),
                  spreadRadius: -2,
                ),
              ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(11),
        child: InkWell(
          borderRadius: BorderRadius.circular(11),
          onTap: busy ? null : onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: fullWidth
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (busy)
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      else
                        Icon(
                          connected
                              ? Icons.power_settings_new_rounded
                              : Icons.bolt_rounded,
                          size: 19,
                          color: Colors.white,
                        ),
                      const SizedBox(width: 8),
                      Text(
                        label,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (busy)
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: Colors.white,
                          ),
                        )
                      else
                        Icon(
                          connected
                              ? Icons.power_settings_new_rounded
                              : Icons.bolt_rounded,
                          size: 22,
                          color: Colors.white,
                        ),
                      const SizedBox(height: 6),
                      Text(
                        label,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _SignalLinkPainter extends CustomPainter {
  const _SignalLinkPainter({
    required this.progress,
    required this.active,
    required this.lineColor,
    required this.pulseColor,
  });

  final double progress;
  final bool active;
  final Color lineColor;
  final Color pulseColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final start = Offset(2, cy);
    final end = Offset(size.width - 2, cy);

    final basePaint = Paint()
      ..strokeWidth = active ? 2.0 : 1.5
      ..style = PaintingStyle.stroke;

    if (active) {
      basePaint.shader = LinearGradient(
        colors: [
          pulseColor.withValues(alpha: 0.15),
          pulseColor.withValues(alpha: 0.55),
          pulseColor.withValues(alpha: 0.15),
        ],
      ).createShader(Rect.fromPoints(start, end));
    } else {
      basePaint.color = lineColor.withValues(alpha: 0.75);
    }

    canvas.drawLine(start, end, basePaint);

    // Draw chevron arrowhead in the center
    final midX = size.width / 2 + 2;
    final arrowPaint = Paint()
      ..color = active ? pulseColor : lineColor
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final chevron = Path()
      ..moveTo(midX - 4, cy - 4)
      ..lineTo(midX + 1, cy)
      ..lineTo(midX - 4, cy + 4);
    canvas.drawPath(chevron, arrowPaint);

    if (active) {
      final px = 2 + (size.width - 4) * progress;
      final haloPaint = Paint()
        ..color = pulseColor.withValues(alpha: 0.24)
        ..style = PaintingStyle.fill;
      final dotPaint = Paint()
        ..color = pulseColor
        ..style = PaintingStyle.fill;
      canvas.drawCircle(Offset(px, cy), 5.5, haloPaint);
      canvas.drawCircle(Offset(px, cy), 2.5, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SignalLinkPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.active != active ||
        oldDelegate.lineColor != lineColor ||
        oldDelegate.pulseColor != pulseColor;
  }
}
