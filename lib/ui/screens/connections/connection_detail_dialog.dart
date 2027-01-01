import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/config/dns_route_builder.dart';
import '../../../core/config/dynamic_rule_parser.dart';
import '../../../core/models/telemetry_snapshot.dart';
import '../../../state/app_controller.dart';
import '../../theme/meridian_motion.dart';
import '../../theme/meridian_theme.dart';
import '../../widgets/dynamic_rule_dialog.dart';
import '../../widgets/meridian_dialog.dart';
import 'connection_badges.dart';
import 'connection_models.dart';

const double _kDetailLabelWidth = 76;

/// 打开 Material 3 风格的实时连接详情弹窗。
void showConnectionDetailDialog({
  required BuildContext context,
  required AppController controller,
  required ActiveConnection item,
  required String Function(DateTime start) ageFormatter,
  bool closed = false,
}) {
  final mc = context.mc;
  final messenger = ScaffoldMessenger.of(context);
  final entry = ConnSortEntry.fromView(ConnView(item, closed: closed));
  final host = extractConnectionHost(item.destination);
  final processTrimmed = item.processName.trim();
  final typeText = item.type.trim().isEmpty
      ? item.network
      : '${item.network} · ${item.type}';
  final chainRaw = item.chains.isEmpty
      ? entry.chainDisplay
      : item.chains.join(' › ');
  final uploadText =
      '${formatBytes(item.uploadBytes)}  ·  ${formatBytes(item.uploadSpeed, perSecond: true)}';
  final downloadText =
      '${formatBytes(item.downloadBytes)}  ·  ${formatBytes(item.downloadSpeed, perSecond: true)}';

  void copyField(String label, String value) {
    Clipboard.setData(ClipboardData(text: value));
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('已复制 $label'),
          duration: const Duration(seconds: 1),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Tooltip.dismissAllToolTips();
  showMeridianDialog<void>(
    context: context,
    builder: (dialogContext) {
      return MeridianDialog(
        title: '连接详情',
        icon: Icons.hub_rounded,
        maxWidth: 500,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DetailSummaryBar(entry: entry, closed: closed),
            const SizedBox(height: 12),
            _DetailField(
              label: '协议/类型',
              copyValue: typeText,
              onCopy: () => copyField('协议/类型', typeText),
              child: Text(
                typeText,
                style: MeridianTheme.mono(
                  size: 12,
                  color: mc.inkPrimary,
                  height: 1.35,
                ),
              ),
            ),
            _DetailField(
              label: '网络方式',
              copyValue: entry.methodLabel,
              onCopy: () => copyField('网络方式', entry.methodLabel),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ConnectionMethodPill(method: entry.methodLabel),
              ),
            ),
            _DetailField(
              label: '客户端/进程',
              copyValue: entry.processDisplay,
              onCopy: () => copyField('客户端/进程', entry.processDisplay),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  ConnectionProcessBadge(
                    label: entry.processDisplay,
                    processPath: entry.processPath,
                    size: 22,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          entry.processDisplay,
                          style: MeridianTheme.mono(
                            size: 12,
                            color: mc.inkPrimary,
                            height: 1.35,
                          ),
                        ),
                        if (item.processPath.isNotEmpty &&
                            item.processPath != entry.processDisplay)
                          Text(
                            item.processPath,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: MeridianTheme.mono(
                              size: MeridianType.label,
                              color: mc.inkMuted,
                              height: 1.35,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            _DetailField(
              label: '规则',
              copyValue: item.rule,
              onCopy: () => copyField('规则', item.rule),
              child: ConnectionRuleBadge(
                type: entry.ruleType,
                payload: entry.rulePayload,
              ),
            ),
            _DetailField(
              label: '策略链路',
              copyValue: chainRaw,
              onCopy: () => copyField('策略链路', chainRaw),
              child: _PolicyChainHops(
                hops: item.chains,
                fallbackText: entry.chainDisplay,
                policyKind: entry.policyKind,
              ),
            ),
            _DetailField(
              label: '发起时间',
              copyValue: entry.timeFormatted,
              onCopy: () => copyField('发起时间', entry.timeFormatted),
              child: Text(
                entry.timeFormatted,
                style: MeridianTheme.mono(
                  size: 12,
                  color: mc.inkPrimary,
                  height: 1.35,
                ),
              ),
            ),
            _DetailField(
              label: '连接时长',
              copyValue: ageFormatter(item.startTime),
              onCopy: () => copyField('连接时长', ageFormatter(item.startTime)),
              child: Text(
                ageFormatter(item.startTime),
                style: MeridianTheme.mono(
                  size: 12,
                  color: mc.inkPrimary,
                  height: 1.35,
                ),
              ),
            ),
            _DetailField(
              label: '上传字节/速度',
              copyValue: uploadText,
              onCopy: () => copyField('上传字节/速度', uploadText),
              child: Text(
                uploadText,
                style: MeridianTheme.mono(
                  size: 12,
                  color: mc.inkPrimary,
                  height: 1.35,
                ),
              ),
            ),
            _DetailField(
              label: '下载字节/速度',
              copyValue: downloadText,
              onCopy: () => copyField('下载字节/速度', downloadText),
              child: Text(
                downloadText,
                style: MeridianTheme.mono(
                  size: 12,
                  color: mc.inkPrimary,
                  height: 1.35,
                ),
              ),
            ),
            _DetailField(
              label: '连接 ID',
              copyValue: item.id,
              onCopy: () => copyField('连接 ID', item.id),
              child: Text(
                item.id.isEmpty ? '—' : item.id,
                style: MeridianTheme.mono(
                  size: 12,
                  color: mc.inkPrimary,
                  height: 1.35,
                ),
              ),
            ),
            const SizedBox(height: MeridianSpace.sm),
            Text(
              '一键分流',
              style: TextStyle(
                fontSize: MeridianType.label,
                fontWeight: FontWeight.w600,
                color: mc.inkMuted,
              ),
            ),
            const SizedBox(height: MeridianSpace.xs),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _QuickRuleButton(
                  icon: Icons.link_rounded,
                  label: '域名加入直连',
                  onTap: () => _applyConnectionQuickRule(
                    context,
                    controller,
                    type: 'DOMAIN-SUFFIX',
                    value: host,
                    policy: 'DIRECT',
                  ),
                ),
                _QuickRuleButton(
                  icon: Icons.alt_route_rounded,
                  label: '域名加入代理',
                  onTap: () => _applyConnectionQuickRule(
                    context,
                    controller,
                    type: 'DOMAIN-SUFFIX',
                    value: host,
                    policy: 'PROXY',
                  ),
                ),
                if (processTrimmed.isNotEmpty)
                  _QuickRuleButton(
                    icon: Icons.memory_rounded,
                    label: '进程加入直连',
                    onTap: () => _applyConnectionQuickRule(
                      context,
                      controller,
                      type: 'PROCESS-NAME',
                      value: processTrimmed,
                      policy: 'DIRECT',
                    ),
                  ),
              ],
            ),
          ],
        ),
        actions: [
          FilledButton.icon(
            onPressed: () {
              // 先关详情再开规则对话框：两个对话框叠在一起会互相遮挡。
              Navigator.of(dialogContext).pop();
              showDynamicRuleDialog(
                context,
                controller: controller,
                destination: item.destination,
                processName: item.processName,
                connectionId: item.id,
              ).then((result) {
                if (result == null || !context.mounted) return;
                final parts = <String>[
                  if (result.added > 0) '新增 ${result.added} 条',
                  if (result.updated > 0) '更新 ${result.updated} 条',
                  if (result.skipped > 0) '跳过 ${result.skipped} 条',
                ];
                final summary = parts.isEmpty ? '规则未变化' : parts.join('，');
                messenger
                  ..hideCurrentSnackBar()
                  ..showSnackBar(
                    SnackBar(
                      content: Text('$summary，核心已热重载生效'),
                      duration: const Duration(seconds: 2),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
              });
            },
            icon: const Icon(Icons.rule_folder_rounded, size: MeridianIconSize.sm),
            label: const Text('添加分流规则'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
      );
    },
  );
}

class _DetailSummaryBar extends StatelessWidget {
  const _DetailSummaryBar({required this.entry, required this.closed});

  final ConnSortEntry entry;
  final bool closed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final item = entry.view.item;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colorScheme.outlineVariant, width: 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ConnectionStatusDot(
            policyKind: entry.policyKind,
            network: item.network,
            method: entry.methodLabel,
            speed: entry.totalSpeed,
            closed: closed,
            size: 8,
          ),
          const SizedBox(width: 8),
          ConnectionProcessBadge(
            label: entry.processDisplay,
            processPath: entry.processPath,
            size: 28,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.destination,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MeridianTheme.mono(
                    size: MeridianType.body,
                    weight: FontWeight.w700,
                    color: colorScheme.onSurface,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  entry.processDisplay,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: MeridianType.label,
                    color: mc.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.end,
            children: [
              ConnectionMethodPill(method: entry.methodLabel),
              if (closed) const ConnectionClosedPill(),
            ],
          ),
        ],
      ),
    );
  }
}

/// 弹窗内的单个字段行：标签 + 可点击复制的值。
class _DetailField extends StatelessWidget {
  const _DetailField({
    required this.label,
    required this.copyValue,
    required this.child,
    required this.onCopy,
  });

  final String label;
  final String copyValue;
  final Widget child;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final canCopy = copyValue.trim().isNotEmpty && copyValue.trim() != '—';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: MeridianSpace.xxs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: MeridianSpace.xxs),
            child: SizedBox(
              width: _kDetailLabelWidth,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: MeridianType.label,
                  fontWeight: FontWeight.w600,
                  color: mc.inkMuted,
                ),
              ),
            ),
          ),
          const SizedBox(width: MeridianSpace.xs),
          Expanded(
            child: InkWell(
              borderRadius: MeridianRadius.rSm,
              onTap: canCopy ? onCopy : null,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: MeridianSpace.sm,
                  vertical: MeridianSpace.xxs,
                ),
                decoration: BoxDecoration(
                  color: mc.surfaceRecessed,
                  borderRadius: MeridianRadius.rSm,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: child),
                    if (canCopy) ...[
                      const SizedBox(width: MeridianSpace.xs),
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(
                          Icons.copy_rounded,
                          size: MeridianIconSize.xs,
                          color: mc.inkMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PolicyChainHops extends StatelessWidget {
  const _PolicyChainHops({
    required this.hops,
    required this.fallbackText,
    required this.policyKind,
  });

  final List<String> hops;
  final String fallbackText;
  final ConnectionPolicyKind policyKind;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final cleanHops = hops
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    if (cleanHops.isEmpty) {
      final fallbackColor = switch (policyKind) {
        ConnectionPolicyKind.block => mc.danger,
        ConnectionPolicyKind.direct => mc.signalUp,
        ConnectionPolicyKind.proxy => mc.inkPrimary,
      };
      return Text(
        fallbackText,
        softWrap: true,
        style: MeridianTheme.mono(
          size: MeridianType.label,
          weight: FontWeight.w600,
          color: fallbackColor,
          height: 1.4,
        ),
      );
    }
    return Wrap(
      spacing: MeridianSpace.xxs,
      runSpacing: MeridianSpace.xxs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < cleanHops.length; i++) ...[
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: MeridianSpace.xs,
              vertical: 2,
            ),
            decoration: BoxDecoration(
              color: i == cleanHops.length - 1
                  ? mc.accentSoft
                  : mc.surface,
              borderRadius: MeridianRadius.rXs,
              border: Border.all(
                color: i == cleanHops.length - 1
                    ? mc.accent.withValues(alpha: 0.35)
                    : mc.borderSubtle,
              ),
            ),
            child: Text(
              cleanHops[i],
              style: MeridianTheme.mono(
                size: MeridianType.label,
                weight: i == cleanHops.length - 1
                    ? FontWeight.w600
                    : FontWeight.w500,
                color: i == cleanHops.length - 1
                    ? mc.accent
                    : mc.inkPrimary,
                height: 1.35,
              ),
            ),
          ),
          if (i < cleanHops.length - 1)
            Icon(
              Icons.chevron_right_rounded,
              size: MeridianIconSize.xs,
              color: mc.inkMuted,
            ),
        ],
      ],
    );
  }
}

/// 快捷分流：直接写入全局路由规则；内核运行中会立即热重载并提示。
Future<void> _applyConnectionQuickRule(
  BuildContext context,
  AppController controller, {
  required String type,
  required String value,
  required String policy,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final matchValue = value.trim();
  if (matchValue.isEmpty) return;

  final RouteRule rule;
  try {
    rule = buildDynamicRouteRule(
      type: type,
      value: matchValue,
      policy: policy,
      proxyTag: controller.settings.effectiveRouteProxyOutboundTag,
    );
  } catch (error) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('无法生成规则：$error'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    return;
  }

  final result = await controller.addDynamicRouteRules([rule]);
  if (!context.mounted) return;

  final parts = <String>[
    if (result.added > 0) '新增 ${result.added} 条',
    if (result.updated > 0) '更新 ${result.updated} 条',
    if (result.skipped > 0) '跳过 ${result.skipped} 条',
  ];
  final summary = parts.isEmpty ? '规则未变化' : parts.join('，');
  final connected = controller.isConnected;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          connected ? '$summary，配置已更新并热重载生效' : '$summary，将在下次启动内核时生效',
        ),
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
        action: connected
            ? SnackBarAction(
                label: '立即重载',
                onPressed: () {
                  controller.reloadTunnelIfRunning();
                },
              )
            : null,
      ),
    );
}

/// 详情弹窗里的一键规则按钮。
class _QuickRuleButton extends StatelessWidget {
  const _QuickRuleButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 14),
      label: Text(label, style: const TextStyle(fontSize: MeridianType.label)),
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        foregroundColor: colorScheme.primary,
        side: BorderSide(color: colorScheme.outlineVariant),
        padding: const EdgeInsets.symmetric(
          horizontal: MeridianSpace.sm,
          vertical: MeridianSpace.xs,
        ),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }
}
