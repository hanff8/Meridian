import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/util/log_level.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';

// 行内栅格常量：时间戳 / 级别 / 来源列宽与间距统一，保证纵向对齐轴一致。
const double _kColGap = 10;
const double _kRowInset = 8;
const double _kTimeWidth = 54;
const double _kLevelWidth = 54;
const double _kSourceMaxWidth = 120;

class LogsScreen extends StatefulWidget {
  const LogsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends State<LogsScreen> {
  String _keyword = '';
  final DateFormat _timeFmt = DateFormat('HH:mm:ss');
  late Listenable _listenable;

  @override
  void initState() {
    super.initState();
    _listenable = Listenable.merge([
      widget.controller.coreLogs,
      widget.controller,
    ]);
  }

  @override
  void didUpdateWidget(covariant LogsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _listenable = Listenable.merge([
        widget.controller.coreLogs,
        widget.controller,
      ]);
    }
  }

  Color _colorForLevel(String level, MeridianColors mc) {
    final l = level.toLowerCase();
    if (l.contains('err') || l.contains('fatal') || l.contains('panic')) {
      return mc.danger;
    }
    if (l.contains('warn')) return mc.warning;
    if (l.contains('debug') || l.contains('trace')) return mc.inkMuted;
    return mc.signalUp;
  }

  Color _bgForLevel(String level, MeridianColors mc) {
    final l = level.toLowerCase();
    if (l.contains('err') || l.contains('fatal') || l.contains('panic')) {
      return mc.dangerSoft;
    }
    if (l.contains('warn')) return mc.warningSoft;
    if (l.contains('debug') || l.contains('trace')) return mc.surface;
    return mc.signalUpSoft;
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final ctrl = widget.controller;
    // 监听日志流与低频控制器设置：日志高频追加只由 coreLogs 触发，
    // 在「核心设置」调整 logLevel 时也能立即同步级别提示与展示过滤。
    return ListenableBuilder(
      listenable: _listenable,
      builder: (context, _) {
        final minLevel = ctrl.settings.logLevel;
        final q = _keyword.trim().toLowerCase();

        final entries = ctrl.logs.reversed.where((item) {
          if (!shouldIncludeLogLevel(item.level, minLevel: minLevel)) {
            return false;
          }
          if (q.isEmpty) return true;
          return item.message.toLowerCase().contains(q) ||
              item.source.toLowerCase().contains(q);
        }).toList();

        return Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MeridianPageHeader(
                title: '内核日志',
                subtitle: '实时接收 sing-box 内核运行事件、连接告警与调度日志',
                badge: MeridianPill(text: '${entries.length} 条记录'),
                actions: [
                  _HeaderAction(
                    icon: Icons.copy_rounded,
                    label: '复制',
                    onPressed: entries.isEmpty
                        ? null
                        : () {
                            final text = entries
                                .map(
                                  (e) =>
                                      '[${_timeFmt.format(e.timestamp)}] [${e.level.toUpperCase()}] (${e.source}) ${e.message}',
                                )
                                .join('\n');
                            Clipboard.setData(ClipboardData(text: text));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('已复制筛选日志到剪贴板')),
                            );
                          },
                  ),
                  _HeaderAction(
                    icon: Icons.delete_sweep_outlined,
                    label: '清空',
                    onPressed: ctrl.logs.isEmpty ? null : ctrl.clearLogs,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _LogToolbar(
                logLevelLabel: formatLogLevelLabel(minLevel),
                onKeywordChanged: (value) => setState(() => _keyword = value),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: RepaintBoundary(
                  child: MeridianCard(
                    radius: 12,
                    padding: const EdgeInsets.all(16),
                    backgroundColor: mc.surfaceRecessed,
                    child: entries.isEmpty
                        ? const MeridianEmptyState(
                            icon: Icons.terminal_rounded,
                            title: '暂无匹配的内核日志记录',
                            subtitle: '调整搜索关键字或等待核心输出新日志',
                          )
                        : LayoutBuilder(
                            builder: (context, constraints) {
                              // 窄窗口隐藏次要的来源列，保证日志正文不被挤压。
                              final showSource = constraints.maxWidth >= 520;
                              return ListView.builder(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                itemCount: entries.length,
                                itemBuilder: (context, index) {
                                  final log = entries[index];
                                  return _LogLine(
                                    time: _timeFmt.format(log.timestamp),
                                    level: log.level.toUpperCase(),
                                    levelColor: _colorForLevel(log.level, mc),
                                    levelBg: _bgForLevel(log.level, mc),
                                    message: log.message,
                                    source: log.source,
                                    showSource: showSource,
                                    striped: index.isOdd,
                                  );
                                },
                              );
                            },
                          ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// 紧凑工具条：关键字搜索 + 当前级别提示（只读）
// -----------------------------------------------------------------------------

class _LogToolbar extends StatelessWidget {
  const _LogToolbar({
    required this.logLevelLabel,
    required this.onKeywordChanged,
  });

  final String logLevelLabel;
  final ValueChanged<String> onKeywordChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;

    // 级别不再在日志页切换：内核已按 settings.logLevel 过滤，这里只读展示。
    final levelHint = Row(
      children: [
        Icon(Icons.tune_rounded, size: 13, color: mc.inkMuted),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            '当前内核日志级别：$logLevelLabel（可在「核心设置」中调整）',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
          ),
        ),
      ],
    );

    final search = TextField(
      onChanged: onKeywordChanged,
      style: TextStyle(fontSize: 13, color: mc.inkPrimary),
      cursorHeight: 14,
      decoration: InputDecoration(
        hintText: '搜索日志内容或来源...',
        hintStyle: TextStyle(fontSize: 11.5, color: mc.inkMuted),
        prefixIcon: Icon(Icons.search_rounded, size: 15, color: mc.inkMuted),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 30,
          minHeight: 30,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      ),
    );

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: mc.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: mc.border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 620) {
            return Row(
              children: [
                Expanded(child: levelHint),
                const SizedBox(width: _kColGap),
                SizedBox(width: 260, child: search),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              levelHint,
              const SizedBox(height: _kColGap),
              search,
            ],
          );
        },
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 日志流：等宽字体、弱化时间戳、斑马纹
// -----------------------------------------------------------------------------

class _LogLine extends StatefulWidget {
  const _LogLine({
    required this.time,
    required this.level,
    required this.levelColor,
    required this.levelBg,
    required this.message,
    required this.source,
    required this.showSource,
    required this.striped,
  });

  final String time;
  final String level;
  final Color levelColor;
  final Color levelBg;
  final String message;
  final String source;
  final bool showSource;
  final bool striped;

  @override
  State<_LogLine> createState() => _LogLineState();
}

class _LogLineState extends State<_LogLine> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(
          horizontal: _kRowInset,
          vertical: 5,
        ),
        decoration: BoxDecoration(
          color: _hovered
              ? mc.surfaceHover
              : widget.striped
              ? mc.surface.withValues(alpha: 0.5)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: _kTimeWidth,
              child: Text(
                widget.time,
                style: MeridianTheme.mono(
                  size: 10.5,
                  weight: FontWeight.w400,
                  color: mc.inkMuted.withValues(alpha: 0.85),
                  height: 1.45,
                ),
              ),
            ),
            const SizedBox(width: _kColGap),
            SizedBox(
              width: _kLevelWidth,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: widget.levelBg,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    widget.level,
                    maxLines: 1,
                    style: MeridianTheme.mono(
                      size: 10.5,
                      weight: FontWeight.w700,
                      color: widget.levelColor,
                      height: 1.45,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: _kColGap),
            Expanded(
              child: SelectableText(
                widget.message,
                style: MeridianTheme.mono(
                  size: 13,
                  weight: FontWeight.w400,
                  color: mc.inkPrimary,
                  height: 1.45,
                ),
              ),
            ),
            if (widget.showSource) ...[
              const SizedBox(width: _kColGap),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _kSourceMaxWidth),
                child: Text(
                  widget.source,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: MeridianTheme.mono(
                    size: 10.5,
                    color: mc.inkMuted,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 页头操作按钮：紧凑高度 + 悬停态
// -----------------------------------------------------------------------------

class _HeaderAction extends StatefulWidget {
  const _HeaderAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  State<_HeaderAction> createState() => _HeaderActionState();
}

class _HeaderActionState extends State<_HeaderAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final enabled = widget.onPressed != null;
    final fg = enabled ? mc.inkSecondary : mc.inkMuted;
    final bg = !enabled
        ? mc.surfaceRecessed
        : _hovered
        ? mc.surfaceHover
        : mc.surface;
    final borderColor = enabled && _hovered ? mc.borderStrong : mc.border;

    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 15, color: fg),
              const SizedBox(width: 6),
              Text(
                widget.label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
