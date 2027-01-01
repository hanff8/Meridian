import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/util/structured_log_parser.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import 'meridian_dialog.dart';

/// 结构化日志模块的语义配色：入站 / 出站 / 路由 / DNS 各自有稳定的色相。
///
/// 前景与底色均取自 [MeridianColors] 的成对令牌，明暗主题与 Liquid Glass 下
/// 对比度一致（日志行使用实色表面，不依赖背景采样）。
({Color fg, Color bg}) logModuleColors(String module, MeridianColors mc) {
  switch (module.toLowerCase()) {
    case 'inbound':
      return (fg: mc.accent, bg: mc.accentSoft);
    case 'outbound':
      return (fg: mc.signalUp, bg: mc.signalUpSoft);
    case 'router':
    case 'route':
      return (fg: mc.accentEnd, bg: mc.accentSoft);
    case 'dns':
      return (fg: mc.warning, bg: mc.warningSoft);
    default:
      return (fg: mc.inkSecondary, bg: mc.surfaceRecessed);
  }
}

/// 日志级别的前景色与底色。
({Color fg, Color bg}) logLevelColors(String level, MeridianColors mc) {
  final l = level.toLowerCase();
  if (l.contains('err') || l.contains('fatal') || l.contains('panic')) {
    return (fg: mc.danger, bg: mc.dangerSoft);
  }
  if (l.contains('warn')) return (fg: mc.warning, bg: mc.warningSoft);
  if (l.contains('debug') || l.contains('trace')) {
    return (fg: mc.inkMuted, bg: mc.surface);
  }
  return (fg: mc.signalUp, bg: mc.signalUpSoft);
}

/// 路由去向胶囊配色：直连偏绿、拦截偏红、其余（代理/策略组）使用强调色。
({Color fg, Color bg}) logRouteTargetColors(String target, MeridianColors mc) {
  final t = target.toLowerCase();
  if (t == 'direct' || t.startsWith('direct')) {
    return (fg: mc.signalUp, bg: mc.signalUpSoft);
  }
  if (t.contains('block') || t.contains('reject')) {
    return (fg: mc.danger, bg: mc.dangerSoft);
  }
  return (fg: mc.accent, bg: mc.accentSoft);
}

/// 日志行内的紧凑结构化字段胶囊，可点击以按该字段筛选。
///
/// 纯实色 [Material] + [InkWell]：无 Opacity 离屏层、无玻璃模糊、无动画控制器。
/// 过长文本在 [maxWidth] 内以省略号截断。
class LogFieldPill extends StatelessWidget {
  const LogFieldPill({
    super.key,
    required this.label,
    required this.fg,
    required this.bg,
    this.icon,
    this.borderColor,
    this.onTap,
    this.tooltip,
    this.pillKey,
    this.maxWidth = 220,
    this.mono = true,
  });

  final String label;
  final IconData? icon;
  final Color fg;
  final Color bg;
  final Color? borderColor;
  final VoidCallback? onTap;
  final String? tooltip;
  final Key? pillKey;
  final double maxWidth;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final style = mono
        ? MeridianTheme.mono(
            size: 12,
            weight: FontWeight.w600,
            color: fg,
            height: 1.3,
          )
        : TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: fg,
            height: 1.3,
          );
    Widget pill = Material(
      key: pillKey,
      color: bg,
      shape: StadiumBorder(
        side: BorderSide(color: borderColor ?? fg.withValues(alpha: 0.28)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        mouseCursor: onTap == null
            ? SystemMouseCursors.text
            : SystemMouseCursors.click,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 14, color: fg),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    softWrap: false,
                    style: style,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (tooltip != null && tooltip!.isNotEmpty) {
      pill = Tooltip(message: tooltip!, child: pill);
    }
    return pill;
  }
}

String _copyRawLine(StructuredCoreLog log, String formattedTime) {
  final e = log.entry;
  return '[$formattedTime] [${e.level.toUpperCase()}] (${e.source}) ${e.message}';
}

/// 把结构化字段、时间与级别编码为缩进 JSON（空字段省略）。
String buildStructuredLogJson(StructuredCoreLog log, String formattedTime) {
  final e = log.entry;
  final map = <String, Object?>{
    'time': formattedTime,
    'timestamp': e.timestamp.toIso8601String(),
    'level': e.level.toLowerCase(),
    'source': e.source,
    'contextId': log.contextId,
    'elapsed': log.elapsed,
    'module': log.module,
    'protocol': log.protocol,
    'tag': log.tag,
    'action': log.action,
    'target': log.target,
    'ruleMatch': log.ruleMatch,
    'routeTarget': log.routeTarget,
    'body': log.body,
    'message': e.message,
  }..removeWhere((_, v) => v == null || (v is String && v.isEmpty));
  return const JsonEncoder.withIndent('  ').convert(map);
}

void _copyToClipboard(BuildContext context, String text, String what) {
  Clipboard.setData(ClipboardData(text: text));
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text('已复制$what'),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
}

/// 打开结构化日志详情弹窗：时间 + 级别 + 全部字段（可逐项复制）+ 原始消息。
///
/// 仅当对应字段非空且回调非空时才展示快捷筛选按钮；点击后先关闭弹窗再回调。
Future<void> showStructuredLogDetailDialog(
  BuildContext context, {
  required StructuredCoreLog log,
  required String formattedTime,
  ValueChanged<String>? onFilterModule,
  ValueChanged<String>? onFilterTag,
  ValueChanged<String>? onFilterContextId,
}) {
  return showMeridianDialog<void>(
    context: context,
    builder: (dialogContext) => _StructuredLogDetailDialog(
      log: log,
      formattedTime: formattedTime,
      onFilterModule: onFilterModule,
      onFilterTag: onFilterTag,
      onFilterContextId: onFilterContextId,
    ),
  );
}

class _StructuredLogDetailDialog extends StatelessWidget {
  const _StructuredLogDetailDialog({
    required this.log,
    required this.formattedTime,
    this.onFilterModule,
    this.onFilterTag,
    this.onFilterContextId,
  });

  final StructuredCoreLog log;
  final String formattedTime;
  final ValueChanged<String>? onFilterModule;
  final ValueChanged<String>? onFilterTag;
  final ValueChanged<String>? onFilterContextId;

  static const String _rawLabel = '原始消息';

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final cs = Theme.of(context).colorScheme;
    final level = logLevelColors(log.entry.level, mc);
    final fields = log.displayFields;
    final tableEntries = fields.entries
        .where((e) => e.key != _rawLabel && e.value.trim().isNotEmpty && e.value.trim() != '—')
        .toList(growable: false);

    void closeThen(VoidCallback action) {
      Navigator.of(context).pop();
      action();
    }

    final module = log.module;
    final tag = log.tag;
    final contextId = log.contextId;

    final secondaryActions = <Widget>[
      if (onFilterModule != null && module != null && module.isNotEmpty)
        OutlinedButton.icon(
          key: const ValueKey<String>('log-detail-filter-module'),
          icon: const Icon(Icons.dns_rounded, size: 16),
          label: const Text('按此模块筛选'),
          onPressed: () => closeThen(() => onFilterModule!(module)),
        ),
      if (onFilterTag != null && tag != null && tag.isNotEmpty)
        OutlinedButton.icon(
          key: const ValueKey<String>('log-detail-filter-tag'),
          icon: const Icon(Icons.sell_rounded, size: 16),
          label: const Text('按此标签筛选'),
          onPressed: () => closeThen(() => onFilterTag!(tag)),
        ),
      if (onFilterContextId != null &&
          contextId != null &&
          contextId.isNotEmpty)
        OutlinedButton.icon(
          key: const ValueKey<String>('log-detail-filter-context'),
          icon: const Icon(Icons.account_tree_rounded, size: 16),
          label: const Text('追踪此会话 ID'),
          onPressed: () => closeThen(() => onFilterContextId!(contextId)),
        ),
    ];

    final primaryActions = <Widget>[
      TextButton.icon(
        key: const ValueKey<String>('log-detail-copy-line'),
        icon: const Icon(Icons.copy_rounded, size: 16),
        label: const Text('复制原始行'),
        onPressed: () => _copyToClipboard(
          context,
          _copyRawLine(log, formattedTime),
          '原始日志行',
        ),
      ),
      FilledButton.icon(
        key: const ValueKey<String>('log-detail-copy-json'),
        icon: const Icon(Icons.data_object_rounded, size: 16),
        label: const Text('复制 JSON'),
        onPressed: () => _copyToClipboard(
          context,
          buildStructuredLogJson(log, formattedTime),
          'JSON',
        ),
      ),
      TextButton(
        key: const ValueKey<String>('log-detail-close'),
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('关闭'),
      ),
    ];

    final footer = SizedBox(
      width: 580,
      child: Wrap(
        spacing: MeridianSpace.xs,
        runSpacing: MeridianSpace.xs,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (secondaryActions.isNotEmpty)
            Wrap(
              spacing: MeridianSpace.xs,
              runSpacing: MeridianSpace.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: secondaryActions,
            ),
          Wrap(
            spacing: MeridianSpace.xs,
            runSpacing: MeridianSpace.xs,
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: primaryActions,
          ),
        ],
      ),
    );

    return MeridianDialog(
      title: '日志详情',
      icon: Icons.data_object_rounded,
      maxWidth: 620,
      actions: [footer],
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                formattedTime,
                key: const ValueKey<String>('log-detail-time'),
                style: MeridianTheme.mono(
                  size: 14,
                  weight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
              const SizedBox(width: 8),
              LogFieldPill(
                pillKey: const ValueKey<String>('log-detail-level'),
                label: log.entry.level.toUpperCase(),
                fg: level.fg,
                bg: level.bg,
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (final field in tableEntries)
            _DetailFieldRow(label: field.key, value: field.value),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  _rawLabel,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: mc.inkSecondary,
                  ),
                ),
              ),
              _CopyIconButton(
                buttonKey: const ValueKey<String>('log-detail-copy-raw'),
                tooltip: '复制原始消息',
                onPressed: () =>
                    _copyToClipboard(context, log.entry.message, '原始消息'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            key: const ValueKey<String>('log-detail-raw'),
            width: double.infinity,
            constraints: const BoxConstraints(maxHeight: 200),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: mc.surfaceRecessed,
              borderRadius: MeridianRadius.rSm,
              border: Border.all(color: cs.outlineVariant),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                log.entry.message,
                style: MeridianTheme.mono(
                  size: 14,
                  weight: FontWeight.w400,
                  color: mc.inkPrimary,
                  height: 1.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailFieldRow extends StatefulWidget {
  const _DetailFieldRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  State<_DetailFieldRow> createState() => _DetailFieldRowState();
}

class _DetailFieldRowState extends State<_DetailFieldRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final trimmed = widget.value.trim();
    final canCopy = trimmed.isNotEmpty && trimmed != '—';
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: 88,
              child: Text(
                widget.label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: mc.inkSecondary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: mc.surfaceRecessed,
                  borderRadius: MeridianRadius.rSm,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        widget.value,
                        style: MeridianTheme.mono(
                          size: 14,
                          weight: FontWeight.w500,
                          color: mc.inkPrimary,
                          height: 1.4,
                        ),
                      ),
                    ),
                    if (canCopy)
                      _CopyIconButton(
                        buttonKey: ValueKey<String>(
                          'log-detail-copy-${widget.label}',
                        ),
                        tooltip: '复制${widget.label}',
                        subtle: !_hovered,
                        onPressed: () => _copyToClipboard(
                          context,
                          widget.value,
                          widget.label,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CopyIconButton extends StatelessWidget {
  const _CopyIconButton({
    required this.buttonKey,
    required this.tooltip,
    required this.onPressed,
    this.subtle = false,
  });

  final Key buttonKey;
  final String tooltip;
  final VoidCallback onPressed;
  final bool subtle;

  @override
  Widget build(BuildContext context) {
    final color = subtle
        ? context.mc.inkMuted.withValues(alpha: 0.45)
        : context.mc.inkSecondary;
    return IconButton(
      key: buttonKey,
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 28, height: 28),
      icon: Icon(Icons.copy_rounded, size: 14, color: color),
      onPressed: onPressed,
    );
  }
}
