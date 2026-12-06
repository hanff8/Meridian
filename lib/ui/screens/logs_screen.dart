import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/models/telemetry_snapshot.dart';
import '../../core/storage/storage_service.dart';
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

/// 距离列表顶部多少像素内视为仍停留在「实时边缘」（日志按最新在前排列）。
const double _kLiveEdgeThreshold = 48;

/// 导出目录：`<storage baseDir>/exports`。
///
/// 不依赖任何第三方插件，桌面 / 移动端统一落到应用数据目录下的 `exports/`，
/// 测试可用 [writeLogExportFile] 指向临时目录。
Future<Directory> resolveLogExportDirectory(StorageService storage) async {
  final baseDir = await storage.getBaseDir();
  final dir = Directory('$baseDir${Platform.pathSeparator}exports');
  if (!dir.existsSync()) {
    dir.createSync(recursive: true);
  }
  return dir;
}

/// 带时间戳的导出文件名：`meridian-logs-YYYYMMDD-HHmmss.log`。
String logExportFileName(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return 'meridian-logs-${time.year}${two(time.month)}${two(time.day)}-'
      '${two(time.hour)}${two(time.minute)}${two(time.second)}.log';
}

/// 把日志格式化为文件内容（时间正序：旧日志在上，最新日志在下）。
String buildLogExportText(List<CoreLogEntry> entries, DateFormat fmt) {
  return entries.reversed
      .map(
        (e) =>
            '[${fmt.format(e.timestamp)}] [${e.level.toUpperCase()}] (${e.source}) ${e.message}',
      )
      .join('\n');
}

/// 把导出内容写入指定目录，返回写入后的文件（便于测试与后续打开目录）。
Future<File> writeLogExportFile({
  required Directory directory,
  required String fileName,
  required String content,
}) async {
  final file = File('${directory.path}${Platform.pathSeparator}$fileName');
  await file.writeAsString(content, flush: true);
  return file;
}

class LogsScreen extends StatefulWidget {
  const LogsScreen({
    super.key,
    required this.controller,
    this.logExportOverride,
  });

  final AppController controller;

  /// 测试钩子：接管导出落盘，返回展示给用户的路径，避免读写真实用户目录。
  final Future<String> Function(String content)? logExportOverride;

  @override
  State<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends State<LogsScreen> {
  String _keyword = '';
  final DateFormat _timeFmt = DateFormat('HH:mm:ss');
  late Listenable _listenable;

  _LogLevelFilter _levelFilter = _LogLevelFilter.all;

  final ScrollController _logScroll = ScrollController();
  bool _followLive = true;

  /// 暂停跟随时的冻结快照：用户向上翻阅历史时列表不再被新日志顶动。
  List<CoreLogEntry>? _frozenEntries;
  List<CoreLogEntry> _lastFiltered = const [];

  @override
  void initState() {
    super.initState();
    _listenable = Listenable.merge([
      widget.controller.coreLogs,
      widget.controller,
    ]);
    _logScroll.addListener(_onLogScroll);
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

  @override
  void dispose() {
    _logScroll.removeListener(_onLogScroll);
    _logScroll.dispose();
    super.dispose();
  }

  /// 滚动离开顶部实时边缘即冻结列表；手动滚回顶部则自动恢复跟随。
  void _onLogScroll() {
    if (!mounted || !_logScroll.hasClients) return;
    final awayFromLiveEdge = _logScroll.offset > _kLiveEdgeThreshold;
    if (awayFromLiveEdge && _followLive) {
      setState(() {
        _followLive = false;
        _frozenEntries = List<CoreLogEntry>.of(_lastFiltered);
      });
    } else if (!awayFromLiveEdge && !_followLive) {
      setState(() {
        _followLive = true;
        _frozenEntries = null;
      });
    }
  }

  void _resumeLive() {
    setState(() {
      _followLive = true;
      _frozenEntries = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_logScroll.hasClients) return;
      _logScroll.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  bool _matchesLevelFilter(CoreLogEntry entry) {
    if (_levelFilter == _LogLevelFilter.all) return true;
    final threshold = switch (_levelFilter) {
      _LogLevelFilter.debug => CoreLogLevel.debug,
      _LogLevelFilter.info => CoreLogLevel.info,
      _LogLevelFilter.warn => CoreLogLevel.warn,
      _LogLevelFilter.error => CoreLogLevel.error,
      _LogLevelFilter.all => CoreLogLevel.trace,
    };
    // 芯片是「最低级别」语义：选 Warn 时同时保留 Error / Fatal。
    return CoreLogLevel.parse(entry.level).severity >= threshold.severity;
  }

  /// 导出当前筛选结果；优先走测试注入的 override，否则写 `<baseDir>/exports`。
  Future<void> _exportLogs(List<CoreLogEntry> entries) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final content = buildLogExportText(entries, _timeFmt);
      final override = widget.logExportOverride;
      final String path;
      if (override != null) {
        path = await override(content);
      } else {
        final dir = await resolveLogExportDirectory(widget.controller.storage);
        final file = await writeLogExportFile(
          directory: dir,
          fileName: logExportFileName(DateTime.now()),
          content: content,
        );
        path = file.path;
      }
      if (!mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('已导出 ${entries.length} 条日志：$path'),
            duration: const Duration(seconds: 4),
            behavior: SnackBarBehavior.floating,
            action: SnackBarAction(
              label: '复制路径',
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: path)),
            ),
          ),
        );
    } catch (error) {
      if (!mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('导出日志失败：$error'),
            behavior: SnackBarBehavior.floating,
          ),
        );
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

        final liveEntries = ctrl.logs.reversed.where((item) {
          if (!shouldIncludeLogLevel(item.level, minLevel: minLevel)) {
            return false;
          }
          if (!_matchesLevelFilter(item)) return false;
          if (q.isEmpty) return true;
          return item.message.toLowerCase().contains(q) ||
              item.source.toLowerCase().contains(q);
        }).toList();
        // 脱离实时边缘时渲染冻结快照，避免新日志插入顶部导致阅读位置跳动。
        final entries = (!_followLive && _frozenEntries != null)
            ? _frozenEntries!
            : liveEntries;
        if (_followLive) _lastFiltered = liveEntries;
        final kernelLevelRaw = normalizeLogLevel(ctrl.settings.logLevel);
        final kernelLevel = _kernelLevels.contains(kernelLevelRaw)
            ? kernelLevelRaw
            : 'info';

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
                    icon: Icons.file_download_outlined,
                    label: '导出 .log',
                    onPressed: entries.isEmpty
                        ? null
                        : () => _exportLogs(entries),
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
                levelFilter: _levelFilter,
                onLevelFilterChanged: (value) =>
                    setState(() => _levelFilter = value),
                kernelLevel: kernelLevel,
                onKernelLevelChanged: (value) => ctrl.setLogLevel(value),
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
                              return Stack(
                                children: [
                                  Positioned.fill(
                                    child: ListView.builder(
                                      controller: _logScroll,
                                      primary: false,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                      ),
                                      itemCount: entries.length,
                                      itemBuilder: (context, index) {
                                        final log = entries[index];
                                        return _LogLine(
                                          time: _timeFmt.format(
                                            log.timestamp,
                                          ),
                                          level: log.level.toUpperCase(),
                                          levelColor: _colorForLevel(
                                            log.level,
                                            mc,
                                          ),
                                          levelBg: _bgForLevel(log.level, mc),
                                          message: log.message,
                                          source: log.source,
                                          showSource: showSource,
                                          striped: index.isOdd,
                                        );
                                      },
                                    ),
                                  ),
                                  if (!_followLive)
                                    Positioned(
                                      right: 8,
                                      bottom: 8,
                                      child: _BackToLatestButton(
                                        onTap: _resumeLive,
                                      ),
                                    ),
                                ],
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
// 紧凑工具条：级别筛选芯片 + 内核级别下拉 + 关键字搜索
// -----------------------------------------------------------------------------

/// 日志页可在内核设置的四个常规级别之间直接切换。
const List<String> _kernelLevels = ['debug', 'info', 'warn', 'error'];

class _LogToolbar extends StatelessWidget {
  const _LogToolbar({
    required this.levelFilter,
    required this.onLevelFilterChanged,
    required this.kernelLevel,
    required this.onKernelLevelChanged,
    required this.onKeywordChanged,
  });

  final _LogLevelFilter levelFilter;
  final ValueChanged<_LogLevelFilter> onLevelFilterChanged;
  final String kernelLevel;
  final ValueChanged<String> onKernelLevelChanged;
  final ValueChanged<String> onKeywordChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;

    final filters = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final option in _LogLevelFilter.values)
          _FilterPill(
            label: option.label,
            selected: levelFilter == option,
            onSelected: () => onLevelFilterChanged(option),
          ),
      ],
    );

    final levelSwitcher = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.tune_rounded, size: 13, color: mc.inkMuted),
        const SizedBox(width: 6),
        Text(
          '内核日志级别',
          style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
        ),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: mc.surfaceRecessed,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: mc.border),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: kernelLevel,
              isDense: true,
              borderRadius: BorderRadius.circular(8),
              dropdownColor: mc.surfaceElevated,
              icon: Icon(
                Icons.expand_more_rounded,
                size: 16,
                color: mc.inkMuted,
              ),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: mc.inkPrimary,
              ),
              items: [
                for (final level in _kernelLevels)
                  DropdownMenuItem<String>(
                    value: level,
                    child: Text(formatLogLevelLabel(level)),
                  ),
              ],
              onChanged: (value) {
                if (value != null) onKernelLevelChanged(value);
              },
            ),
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
          if (constraints.maxWidth >= 780) {
            return Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: filters,
                  ),
                ),
                const SizedBox(width: _kColGap),
                levelSwitcher,
                const SizedBox(width: _kColGap),
                SizedBox(width: 240, child: search),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(alignment: Alignment.centerLeft, child: filters),
              const SizedBox(height: _kColGap),
              Align(alignment: Alignment.centerLeft, child: levelSwitcher),
              const SizedBox(height: _kColGap),
              search,
            ],
          );
        },
      ),
    );
  }
}

/// 级别筛选胶囊。
class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: ChoiceChip(
        label: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: selected ? mc.accent : mc.inkSecondary,
          ),
        ),
        selected: selected,
        onSelected: (_) => onSelected(),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        mouseCursor: SystemMouseCursors.click,
        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        color: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return mc.surfaceRecessed;
          if (states.contains(WidgetState.selected)) return mc.accentSoft;
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.focused)) {
            return mc.surfaceHover;
          }
          return mc.surfaceRecessed;
        }),
      ),
    );
  }
}

/// 右下角「回到最新」悬浮胶囊：恢复实时跟随并滚回顶部。
class _BackToLatestButton extends StatelessWidget {
  const _BackToLatestButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: mc.accentSoft,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: mc.accent.withValues(alpha: 0.5)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.12),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.vertical_align_bottom_rounded, size: 15, color: mc.accent),
              const SizedBox(width: 6),
              Text(
                '回到最新（恢复实时跟随）',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: mc.accent,
                ),
              ),
            ],
          ),
        ),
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

/// 页内级别过滤：在内核已配置级别之上再做一层展示过滤。
enum _LogLevelFilter {
  all('All'),
  debug('Debug'),
  info('Info'),
  warn('Warn'),
  error('Error');

  const _LogLevelFilter(this.label);

  final String label;
}
