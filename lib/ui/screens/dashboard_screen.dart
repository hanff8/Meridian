import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/telemetry_snapshot.dart';
import '../../core/net/outbound_ip_detector.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';
import '../widgets/traffic_oscilloscope.dart';

/// 首页总览：主控双联舱（状态与实时速率 + 快捷开关）、出站节点 IP 检测、
/// 运行遥测指标矩阵，以及实时流量波形。
class DashboardScreen extends StatelessWidget {
  const DashboardScreen({
    super.key,
    required this.controller,
    required this.onOpenNodes,
    required this.onOpenProfiles,
    this.onOpenConnections,
    this.onOpenDns,
  });

  final AppController controller;
  final VoidCallback onOpenNodes;
  final VoidCallback onOpenProfiles;

  /// 遥测卡片跳转回调：为 null 时卡片保持纯展示（例如测试或精简外壳）。
  final VoidCallback? onOpenConnections;
  final VoidCallback? onOpenDns;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (controller.errorBanner != null || controller.infoBanner != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: _AlertBanner(
                message: controller.errorBanner ?? controller.infoBanner!,
                isError: controller.errorBanner != null,
                onDismiss: controller.clearBanners,
              ),
            ),
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 900;
              final hero = _TrafficHeroCard(controller: controller);
              final side = _SideStack(
                controller: controller,
                onOpenProfiles: onOpenProfiles,
              );

              if (wide) {
                return SizedBox(
                  height: 236,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 6, child: hero),
                      const SizedBox(width: 14),
                      Expanded(flex: 5, child: side),
                    ],
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: 236, child: hero),
                  const SizedBox(height: 14),
                  SizedBox(height: 236, child: side),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          // 出站 IP 检测卡上移到 hero 之后、指标矩阵之上，让下半部只剩
          // 占满宽度的实时流量波形。
          _OutboundIpCard(controller: controller),
          const SizedBox(height: 14),
          _TelemetryMatrix(
            controller: controller,
            onOpenConnections: onOpenConnections,
            onOpenDns: onOpenDns,
          ),
          const SizedBox(height: 14),
          // 流量波形只依赖高频遥测；RepaintBoundary 把每秒重绘限制在图表内。
          RepaintBoundary(
            child: ListenableBuilder(
              listenable: controller.telemetry,
              builder: (context, _) => TrafficOscilloscope(
                samples: controller.trafficHistory,
                currentDownBps: controller.currentDownBps,
                currentUpBps: controller.currentUpBps,
                totalDownBytes: controller.sessionDownloadBytes,
                totalUpBytes: controller.sessionUploadBytes,
                activeConnectionsCount: controller.activeConnectionsCount,
              ),
            ),
          ),
          const SizedBox(height: 12),
          _FooterPills(controller: controller),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 运行遥测指标矩阵（7 项核心统计）
// -----------------------------------------------------------------------------

class _TelemetryMatrix extends StatelessWidget {
  const _TelemetryMatrix({
    required this.controller,
    this.onOpenConnections,
    this.onOpenDns,
  });

  final AppController controller;
  final VoidCallback? onOpenConnections;
  final VoidCallback? onOpenDns;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;

    return ListenableBuilder(
      listenable: controller.telemetry,
      builder: (context, _) {
        final settings = controller.settings;
        final cards = <Widget>[
          _MetricCard(
            icon: Icons.memory_rounded,
            title: '内存占用',
            accent: mc.accent,
            value: formatBytes(controller.coreMemoryBytes),
            valueLabel: '内核内存',
            footer: _metricLine(
              context,
              '应用内存 ${formatBytes(controller.appMemoryBytes)}',
            ),
          ),
          _MetricCard(
            icon: Icons.swap_horiz_rounded,
            title: '连接与请求',
            accent: mc.signalUp,
            value: '${controller.activeConnectionsCount}',
            valueLabel: '连接个数',
            onTap: onOpenConnections,
            footer: _metricLine(
              context,
              '总计请求 ${_formatCount(controller.totalRequests)}',
            ),
          ),
          _MetricCard(
            icon: Icons.dns_outlined,
            title: 'DNS 解析',
            accent: mc.warning,
            value: _formatCount(controller.totalDnsQueries),
            valueLabel: 'DNS 查询',
            onTap: onOpenDns,
            footer: _metricLine(
              context,
              settings.dnsEnabled ? '自定义 DNS 已启用' : 'DNS 直连',
            ),
          ),
          _MetricCard(
            icon: Icons.speed_rounded,
            title: '流量统计',
            accent: mc.accentEnd,
            value: formatBytes(controller.totalSessionTrafficBytes),
            valueLabel: '总计流量',
            footer: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _metricLine(
                  context,
                  '↓ ${formatBytes(controller.sessionDownloadBytes)} · ↑ ${formatBytes(controller.sessionUploadBytes)}',
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(
                      '上下行峰值',
                      style: MeridianTheme.tabular(
                        size: 10.5,
                        weight: FontWeight.w500,
                        color: mc.inkMuted,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '↓${_compactRate(controller.peakDownBps)} ↑${_compactRate(controller.peakUpBps)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: MeridianTheme.tabular(
                          size: 10.5,
                          weight: FontWeight.w500,
                          color: mc.inkSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ];

        return LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final columns = width >= 900 ? 4 : 2;
            const gap = 12.0;
            final cardWidth = (width - gap * (columns - 1)) / columns;
            const cardHeight = 108.0;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final card in cards)
                  SizedBox(width: cardWidth, height: cardHeight, child: card),
              ],
            );
          },
        );
      },
    );
  }

  static Widget _metricLine(BuildContext context, String text, {Color? color}) {
    final mc = context.mc;
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: MeridianTheme.tabular(
        size: 10.5,
        weight: FontWeight.w500,
        color: color ?? mc.inkMuted,
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.icon,
    required this.title,
    required this.accent,
    required this.value,
    required this.valueLabel,
    required this.footer,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final Color accent;
  final String value;
  final String valueLabel;
  final Widget footer;

  /// 可选跳转；为 null 时卡片不响应点击，外观保持不变。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      decoration: BoxDecoration(
        color: mc.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: mc.borderSubtle),
        boxShadow: MeridianTheme.cardShadowFor(mc),
      ),
      // 圆角、边框、阴影仍由外层 Container 决定；内层透明 Material 只承载
      // InkWell 的 hover 与水波纹，保证可点与不可点时外观完全一致。
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      alignment: Alignment.center,
                      child: Icon(icon, size: 13, color: accent),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: mc.inkSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      valueLabel,
                      maxLines: 1,
                      style: TextStyle(fontSize: 10, color: mc.inkMuted),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: MeridianTheme.mono(
                          size: 17,
                          weight: FontWeight.w600,
                          color: mc.inkPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                footer,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 出站节点 IP 检测
// -----------------------------------------------------------------------------

class _OutboundIpCard extends StatefulWidget {
  const _OutboundIpCard({required this.controller});

  final AppController controller;

  @override
  State<_OutboundIpCard> createState() => _OutboundIpCardState();
}

class _OutboundIpCardState extends State<_OutboundIpCard> {
  bool _masked = false;

  Future<void> _copyIp() async {
    final info = widget.controller.outboundIpInfo;
    if (info == null) return;
    await Clipboard.setData(ClipboardData(text: info.ip));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('已复制出口 IP')));
  }

  Widget _buildHeader(
    BuildContext context, {
    required bool compact,
    required OutboundIpInfo? info,
    required bool detecting,
  }) {
    final mc = context.mc;
    final controller = widget.controller;
    return Row(
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: mc.accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          child: Icon(Icons.radar_rounded, size: 15, color: mc.accent),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            '出站节点 IP 检测',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: mc.inkPrimary,
            ),
          ),
        ),
        if (compact)
          IconButton(
            tooltip: detecting ? '检测中' : (info == null ? '检测 IP' : '重新检测'),
            visualDensity: VisualDensity.compact,
            onPressed: detecting ? null : controller.detectOutboundIp,
            icon: detecting
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 1.8),
                  )
                : Icon(
                    Icons.travel_explore_rounded,
                    size: 18,
                    color: mc.accent,
                  ),
          )
        else
          OutlinedButton.icon(
            onPressed: detecting ? null : controller.detectOutboundIp,
            icon: detecting
                ? const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(strokeWidth: 1.8),
                  )
                : const Icon(Icons.travel_explore_rounded, size: 15),
            label: Text(
              detecting ? '检测中…' : (info == null ? '检测 IP' : '重新检测'),
              style: const TextStyle(fontSize: 12),
            ),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              minimumSize: const Size(0, 32),
            ),
          ),
        IconButton(
          tooltip: _masked ? '显示完整 IP' : '隐藏 IP',
          visualDensity: VisualDensity.compact,
          onPressed: () => setState(() => _masked = !_masked),
          icon: Icon(
            _masked ? Icons.visibility_off_rounded : Icons.visibility_rounded,
            size: 17,
            color: mc.inkSecondary,
          ),
        ),
        IconButton(
          tooltip: '复制 IP',
          visualDensity: VisualDensity.compact,
          onPressed: info == null ? null : _copyIp,
          icon: Icon(
            Icons.copy_rounded,
            size: 16,
            color: info == null ? mc.inkMuted : mc.inkSecondary,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final controller = widget.controller;
    final info = controller.outboundIpInfo;
    final detecting = controller.isDetectingOutboundIp;
    final connected = controller.isConnected;
    final tag = controller.currentPrimaryOutboundTag;

    final compactHeader = MediaQuery.sizeOf(context).width < 420;
    final header = _buildHeader(
      context,
      compact: compactHeader,
      info: info,
      detecting: detecting,
    );

    final badges = Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        MeridianPill(
          icon: Icons.bolt_rounded,
          text: tag,
          fg: connected ? mc.signalUp : mc.inkMuted,
          bg: connected ? mc.signalUpSoft : mc.surfaceRecessed,
        ),
        if (controller.isOutboundIpStale)
          MeridianPill(
            icon: Icons.sync_problem_rounded,
            text: '节点已切换，建议重新检测',
            fg: mc.warning,
            bg: mc.warningSoft,
          ),
      ],
    );

    final body = info != null
        ? _DetectedIpView(
            info: info,
            masked: _masked,
            mixedPort: controller.settings.mixedPort,
          )
        : _EmptyIpView(
            connected: connected,
            error: controller.outboundIpError,
            mixedPort: controller.settings.mixedPort,
            onDetect: controller.detectOutboundIp,
            showAction: compactHeader,
          );

    return MeridianCard(
      padding: const EdgeInsets.all(18),
      // 该卡已移到 hero 之后全宽展示，高度由内容决定，不再需要按
      // 并排布局切换有界/无界分支。
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 10),
          badges,
          const SizedBox(height: 12),
          body,
        ],
      ),
    );
  }
}

class _DetectedIpView extends StatelessWidget {
  const _DetectedIpView({
    required this.info,
    required this.masked,
    required this.mixedPort,
  });

  final OutboundIpInfo info;
  final bool masked;
  final int mixedPort;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final latency = info.latencyMs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                info.displayIp(masked: masked),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeridianTheme.mono(
                  size: 24,
                  weight: FontWeight.w700,
                  color: mc.inkPrimary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: mc.latencyBg(latency),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                latency > 0 ? '$latency ms' : '-- ms',
                style: MeridianTheme.mono(
                  size: 11,
                  weight: FontWeight.w600,
                  color: mc.latencyColor(latency),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            // 全宽展示（≥900）时排成四列，避免两个格子被拉得过宽；
            // 常规宽度两列，360dp 窄屏退化为单列。
            const spacing = 10.0;
            final columns = constraints.maxWidth >= 900
                ? 4
                : constraints.maxWidth >= 240
                ? 2
                : 1;
            final cellWidth =
                (constraints.maxWidth - spacing * (columns - 1)) / columns;
            return Wrap(
              spacing: spacing,
              runSpacing: 10,
              children: [
                SizedBox(
                  width: cellWidth,
                  child: _InfoCell(label: '国家 / 地区', value: info.locationLabel),
                ),
                SizedBox(
                  width: cellWidth,
                  child: _InfoCell(label: 'ASN / 运营商', value: info.ispLabel),
                ),
                SizedBox(
                  width: cellWidth,
                  child: _InfoCell(
                    label: '经由出站',
                    value: info.outboundTag.isEmpty
                        ? '当前主出站'
                        : info.outboundTag,
                  ),
                ),
                SizedBox(
                  width: cellWidth,
                  child: _InfoCell(
                    label: '检测时间',
                    value: _formatClock(info.checkedAt),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 10),
        Text(
          '经本地 Mixed :$mixedPort 探测 · 结果反映当前出口节点',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
        ),
      ],
    );
  }
}

class _InfoCell extends StatelessWidget {
  const _InfoCell({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: mc.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10, color: mc.inkMuted),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeridianTheme.mono(
              size: 12,
              weight: FontWeight.w600,
              color: mc.inkPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyIpView extends StatelessWidget {
  const _EmptyIpView({
    required this.connected,
    required this.error,
    required this.mixedPort,
    required this.onDetect,
    required this.showAction,
  });

  final bool connected;
  final String? error;
  final int mixedPort;
  final Future<void> Function() onDetect;

  /// 窄屏顶栏折叠成图标按钮，空态里补一个带文字的入口。
  final bool showAction;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final hasError = error != null && error!.isNotEmpty;
    final tint = hasError ? mc.danger : (connected ? mc.accent : mc.inkMuted);
    final title = hasError
        ? '检测未完成'
        : connected
        ? '尚未检测出站节点 IP'
        : '启动代理后可探测出站节点 IP';
    final subtitle = hasError
        ? error!
        : connected
        ? '点击「检测 IP」，经当前出站节点访问公共 IP 服务。'
        : '检测会经本地 Mixed 端口 :$mixedPort 请求公共 IP 服务，真实反映当前出口。';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 22),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: mc.borderSubtle),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: tint.withValues(alpha: 0.22)),
            ),
            alignment: Alignment.center,
            child: Icon(
              hasError ? Icons.error_outline_rounded : Icons.public_rounded,
              size: 21,
              color: tint,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: mc.inkPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              height: 1.4,
              color: hasError ? mc.danger : mc.inkMuted,
            ),
          ),
          if (showAction && !hasError) ...[
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: () => onDetect(),
              icon: const Icon(Icons.play_arrow_rounded, size: 15),
              label: const Text('检测 IP', style: TextStyle(fontSize: 12)),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            ),
          ],
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 主卡：环形吞吐 + 主开关
// -----------------------------------------------------------------------------

class _TrafficHeroCard extends StatelessWidget {
  const _TrafficHeroCard({required this.controller});

  final AppController controller;

  String _uptime() {
    final started = controller.engineStatus.startedAt;
    if (!controller.isConnected || started == null) return '--:--:--';
    final d = DateTime.now().difference(started);
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final state = controller.lifecycleState;
    final connected = controller.isConnected;
    final busy = state.isBusy;
    final settings = controller.settings;
    final version = controller.engineStatus.coreVersion;
    final driver = controller.engineStatus.driverName;

    final statusColor = switch (state) {
      TunnelLifecycleState.connected => mc.signalUp,
      TunnelLifecycleState.starting ||
      TunnelLifecycleState.stopping => mc.warning,
      TunnelLifecycleState.error => mc.danger,
      TunnelLifecycleState.disconnected => mc.inkMuted,
    };

    final wash = statusColor.withValues(alpha: connected ? 0.07 : 0.03);

    return MeridianCard(
      highlighted: connected,
      highlightColor: mc.signalUp,
      backgroundGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color.alphaBlend(wash, mc.surface), mc.surface],
      ),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                  boxShadow: connected
                      ? [
                          BoxShadow(
                            color: mc.signalUp.withValues(alpha: 0.5),
                            blurRadius: 7,
                          ),
                        ]
                      : null,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                state.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '$driver${version.isNotEmpty ? ' · v$version' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
                ),
              ),
              const Spacer(),
              // 运行时长按轮询节奏刷新；只重绘这枚胶囊，不牵动整张 hero 卡。
              ListenableBuilder(
                listenable: controller.telemetry,
                builder: (context, _) => MeridianPill(
                  icon: Icons.schedule_rounded,
                  text: _uptime(),
                  fg: connected ? mc.inkSecondary : mc.inkMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // 环形吞吐圈已移除：实时速率改为并排读数块，底部用 Spacer 把
          // 累计信息与主开关压到底部，宽/窄屏都不会留出空洞。
          Expanded(child: _LiveTrafficReadout(controller: controller)),
          const SizedBox(height: 10),
          _PrimaryPowerButton(
            connected: connected,
            busy: busy,
            onPressed: () => controller.toggleTunnel(),
            fullWidth: true,
            hint: settings.isMobilePlatform
                ? 'VPN 隧道'
                : 'Mixed :${controller.effectiveMixedPort}',
          ),
        ],
      ),
    );
  }
}

/// hero 卡内的实时读数：只监听遥测 Notifier，生命周期 / 主题变化仍由外层
/// 页面重建，互不牵动。
class _LiveTrafficReadout extends StatelessWidget {
  const _LiveTrafficReadout({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return ListenableBuilder(
      listenable: controller.telemetry,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _RateStat(
                  label: '下行',
                  value: formatBytes(
                    controller.currentDownBps,
                    perSecond: true,
                  ),
                  color: mc.accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _RateStat(
                  label: '上行',
                  value: formatBytes(controller.currentUpBps, perSecond: true),
                  color: mc.signalUp,
                ),
              ),
            ],
          ),
          const Spacer(),
          Text(
            '累计 ↓ ${formatBytes(controller.sessionDownloadBytes)}'
            '   ↑ ${formatBytes(controller.sessionUploadBytes)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
          ),
        ],
      ),
    );
  }
}

class _RateStat extends StatelessWidget {
  const _RateStat({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: mc.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 3,
                height: 12,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                maxLines: 1,
                style: TextStyle(fontSize: 11, color: mc.inkMuted),
              ),
            ],
          ),
          const SizedBox(height: 5),
          // 数值过长时按可用宽度等比缩小，避免窄屏溢出。
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: MeridianTheme.mono(
                size: 20,
                weight: FontWeight.w600,
                color: mc.inkPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PrimaryPowerButton extends StatelessWidget {
  const _PrimaryPowerButton({
    required this.connected,
    required this.busy,
    required this.onPressed,
    required this.hint,
    this.fullWidth = false,
  });

  final bool connected;
  final bool busy;
  final VoidCallback onPressed;
  final String hint;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final fg = connected ? mc.danger : mc.accent;
    final bg = connected ? mc.dangerSoft : mc.accent;
    final label = busy
        ? '处理中…'
        : connected
        ? '断开连接'
        : '启动代理';

    return MouseRegion(
      cursor: busy ? SystemMouseCursors.basic : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: busy ? null : onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: fullWidth ? double.infinity : null,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: connected ? bg : mc.accent,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: connected ? fg.withValues(alpha: 0.4) : Colors.transparent,
            ),
            boxShadow: connected
                ? null
                : [
                    BoxShadow(
                      color: mc.accent.withValues(alpha: 0.28),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: fullWidth ? MainAxisSize.max : MainAxisSize.min,
            children: [
              if (busy)
                SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    valueColor: AlwaysStoppedAnimation(
                      connected ? fg : Colors.white,
                    ),
                  ),
                )
              else
                Icon(
                  connected
                      ? Icons.power_settings_new_rounded
                      : Icons.play_arrow_rounded,
                  size: 16,
                  color: connected ? fg : Colors.white,
                ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: connected ? fg : Colors.white,
                  ),
                ),
              ),
              if (!connected && !busy) ...[
                const SizedBox(width: 8),
                // 窄屏（360dp 安卓）下提示徽章可能放不下，允许它收缩。
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      hint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 右侧：快捷开关 + 当前出站
// -----------------------------------------------------------------------------

class _SideStack extends StatelessWidget {
  const _SideStack({required this.controller, required this.onOpenProfiles});

  final AppController controller;
  final VoidCallback onOpenProfiles;

  @override
  Widget build(BuildContext context) {
    final settings = controller.settings;
    final mobile = settings.isMobilePlatform;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _QuickToggleTile(
                  icon: Icons.public_rounded,
                  title: '系统代理',
                  caption: mobile
                      ? 'VPN 自动注入'
                      : 'HTTP / SOCKS5 :${controller.effectiveMixedPort}',
                  value: mobile
                      ? controller.isConnected
                      : settings.systemProxyEnabled,
                  readOnly: mobile,
                  onChanged: (v) => controller.toggleSystemProxy(v),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _QuickToggleTile(
                  icon: Icons.vpn_lock_rounded,
                  title: 'TUN 网卡',
                  caption: mobile
                      ? '三层隧道接管'
                      : '${settings.tunStack.label} · MTU ${settings.tunMtu}',
                  value: mobile ? true : settings.tunEnabled,
                  readOnly: mobile,
                  onChanged: (v) => controller.toggleTunMode(v),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _QuickToggleTile(
            icon: Icons.alt_route_rounded,
            title: '路由模式',
            caption: settings.routingMode.summary,
            value: settings.routingMode != RoutingMode.direct,
            onChanged: null,
            trailing: _RoutingModeSelector(
              value: settings.routingMode,
              onChanged: controller.setRoutingMode,
            ),
          ),
        ),
        const SizedBox(height: 10),
        _CurrentOutboundBar(controller: controller, onTap: onOpenProfiles),
      ],
    );
  }
}

class _QuickToggleTile extends StatelessWidget {
  const _QuickToggleTile({
    required this.icon,
    required this.title,
    required this.caption,
    required this.value,
    required this.onChanged,
    this.readOnly = false,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String caption;
  final bool value;

  /// 只读状态：移动端由 VPN 接管，开关不可点，但仍应展示真实的
  /// 移动端说明文案，而不是笼统的「当前平台不适用」。
  final bool readOnly;
  final ValueChanged<bool>? onChanged;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final on = value;
    final interactive = !readOnly && onChanged != null;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: on
            ? Color.alphaBlend(mc.accent.withValues(alpha: 0.06), mc.surface)
            : mc.surface,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: on ? mc.accent.withValues(alpha: 0.38) : mc.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: on ? mc.accentSoft : mc.surfaceRecessed,
                  borderRadius: BorderRadius.circular(7),
                ),
                alignment: Alignment.center,
                child: Icon(
                  icon,
                  size: 14,
                  color: on ? mc.accent : mc.inkSecondary,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: readOnly ? mc.inkSecondary : mc.inkPrimary,
                  ),
                ),
              ),
              if (trailing != null)
                trailing!
              else
                _CompactSwitch(
                  value: on,
                  enabled: interactive,
                  onChanged: onChanged,
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
          ),
        ],
      ),
    );
  }
}

class _CompactSwitch extends StatelessWidget {
  const _CompactSwitch({
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final bool value;
  final bool enabled;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final trackColor = !enabled
        ? mc.surfaceRecessed
        : value
        ? mc.accent
        : mc.borderStrong;

    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        onTap: enabled && onChanged != null ? () => onChanged!(!value) : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 34,
          height: 19,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: trackColor,
            borderRadius: BorderRadius.circular(999),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 15,
              height: 15,
              decoration: BoxDecoration(
                color: enabled ? Colors.white : mc.inkMuted,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RoutingModeSelector extends StatelessWidget {
  const _RoutingModeSelector({required this.value, required this.onChanged});

  final RoutingMode value;
  final ValueChanged<RoutingMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return PopupMenuButton<RoutingMode>(
      tooltip: '切换路由模式',
      initialValue: value,
      onSelected: onChanged,
      position: PopupMenuPosition.under,
      itemBuilder: (context) => [
        for (final mode in RoutingMode.values)
          PopupMenuItem<RoutingMode>(
            value: mode,
            child: Row(
              children: [
                Icon(
                  mode == value
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 15,
                  color: mode == value ? mc.accent : mc.inkMuted,
                ),
                const SizedBox(width: 8),
                Text(mode.label, style: const TextStyle(fontSize: 12.5)),
              ],
            ),
          ),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value.label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: mc.accent,
            ),
          ),
          const SizedBox(width: 1),
          Icon(Icons.expand_more_rounded, size: 15, color: mc.accent),
        ],
      ),
    );
  }
}

class _CurrentOutboundBar extends StatelessWidget {
  const _CurrentOutboundBar({required this.controller, required this.onTap});

  final AppController controller;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final tag = controller.currentPrimaryOutboundTag;
    final node = controller.currentPrimaryNode;
    final delay = controller.latencyForTag(tag);
    final connected = controller.isConnected;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
          decoration: BoxDecoration(
            color: mc.surfaceRecessed,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: mc.borderSubtle),
          ),
          child: Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: connected ? mc.signalUpSoft : mc.surface,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: connected
                        ? mc.signalUp.withValues(alpha: 0.3)
                        : mc.borderSubtle,
                  ),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.bolt_rounded,
                  size: 14,
                  color: connected ? mc.signalUp : mc.inkMuted,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tag,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      node != null
                          ? '${node.displayProtocol} · ${node.endpointLabel}'
                          : '策略自动转发',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (delay != null && delay > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: mc.latencyBg(delay),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    '$delay ms',
                    style: MeridianTheme.mono(
                      size: 10,
                      weight: FontWeight.w600,
                      color: mc.latencyColor(delay),
                    ),
                  ),
                )
              else
                Text(
                  '未测速',
                  style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
                ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, size: 16, color: mc.inkMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _FooterPills extends StatelessWidget {
  const _FooterPills({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final settings = controller.settings;
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        MeridianPill(
          icon: Icons.lan_outlined,
          text: 'Mixed 127.0.0.1:${controller.effectiveMixedPort}',
          fg: mc.inkMuted,
        ),
        MeridianPill(
          icon: Icons.api_rounded,
          text: 'Clash API ${settings.clashApiAddress}',
          fg: mc.inkMuted,
        ),
        MeridianPill(
          icon: Icons.hub_outlined,
          text: '${controller.activeNodes.length} 个节点',
          fg: mc.inkMuted,
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 提示条
// -----------------------------------------------------------------------------

class _AlertBanner extends StatelessWidget {
  const _AlertBanner({
    required this.message,
    required this.isError,
    required this.onDismiss,
  });

  final String message;
  final bool isError;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final fg = isError ? mc.danger : mc.accent;
    final bg = isError ? mc.dangerSoft : mc.accentSoft;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: fg.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline_rounded : Icons.info_outline_rounded,
            size: 18,
            color: fg,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: mc.inkPrimary,
              ),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: Icon(Icons.close_rounded, size: 16, color: mc.inkSecondary),
            visualDensity: VisualDensity.compact,
            tooltip: '关闭提示',
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 格式化工具
// -----------------------------------------------------------------------------

String _formatCount(int value) {
  final digits = value.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

String _compactRate(int bps) {
  if (bps <= 0) return '0/s';
  return formatBytes(
    bps,
    perSecond: true,
  ).replaceAll(' ', '').replaceAll('B/s', '/s');
}

String _formatClock(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}
