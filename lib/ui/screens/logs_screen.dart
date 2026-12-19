import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/models/telemetry_snapshot.dart';
import '../../core/storage/storage_service.dart';
import '../../core/util/log_level.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_motion.dart';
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
  bool _backBtnMounted = false;

  /// 暂停跟随时的冻结快照：用户向上翻阅历史时列表不再被新日志顶动。
  List<CoreLogEntry>? _frozenEntries;
  List<CoreLogEntry> _lastFiltered = const [];

  // 活跃态过滤缓存：仅在日志条数/首尾序列/筛选条件变化时重算。
  int _cacheLogsLength = -1;
  int? _cacheFirstSeq;
  int? _cacheLastSeq;
  String? _cacheKeyword;
  _LogLevelFilter? _cacheLevelFilter;
  String? _cacheMinLevel;
  List<CoreLogEntry> _cachedLiveEntries = const [];
  Widget? _lastBuiltContent;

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
        _backBtnMounted = true;
        _frozenEntries = List<CoreLogEntry>.of(_lastFiltered);
      });
    } else if (!awayFromLiveEdge && !_followLive) {
      final zeroDuration =
          MeridianMotion.duration(context, MeridianMotion.medium1) ==
          Duration.zero;
      setState(() {
        _followLive = true;
        if (zeroDuration) _backBtnMounted = false;
        _frozenEntries = null;
      });
    }
  }

  void _resumeLive() {
    final motionDuration = MeridianMotion.duration(
      context,
      MeridianMotion.medium1,
    );
    setState(() {
      _followLive = true;
      if (motionDuration == Duration.zero) _backBtnMounted = false;
      _frozenEntries = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_logScroll.hasClients) return;
      if (motionDuration == Duration.zero) {
        _logScroll.jumpTo(0);
        return;
      }
      _logScroll.animateTo(
        0,
        duration: motionDuration,
        curve: MeridianMotion.emphasizedDecelerate,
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
              onPressed: () => Clipboard.setData(ClipboardData(text: path)),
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
    if (!TickerMode.of(context)) {
      return _lastBuiltContent ?? const SizedBox.shrink();
    }

    final mc = context.mc;
    final ctrl = widget.controller;
    // 监听日志流与低频控制器设置：日志高频追加只由 coreLogs 触发，
    // 在「核心设置」调整 logLevel 时也能立即同步级别提示与展示过滤。
    final body = ListenableBuilder(
      listenable: _listenable,
      builder: (context, _) {
        final minLevel = ctrl.settings.logLevel;
        final q = _keyword.trim().toLowerCase();
        final isFrozen = !_followLive && _frozenEntries != null;
        final logs = ctrl.logs;

        final List<CoreLogEntry> entries;
        if (isFrozen) {
          entries = _frozenEntries!;
        } else {
          final logsLength = logs.length;
          final firstSeq = logs.isEmpty ? null : logs.first.sequence;
          final lastSeq = logs.isEmpty ? null : logs.last.sequence;
          final needsFilter =
              logsLength != _cacheLogsLength ||
              firstSeq != _cacheFirstSeq ||
              lastSeq != _cacheLastSeq ||
              q != _cacheKeyword ||
              _levelFilter != _cacheLevelFilter ||
              minLevel != _cacheMinLevel;
          if (needsFilter) {
            _cachedLiveEntries = logs.reversed.where((item) {
              if (!shouldIncludeLogLevel(item.level, minLevel: minLevel)) {
                return false;
              }
              if (!_matchesLevelFilter(item)) return false;
              if (q.isEmpty) return true;
              return item.message.toLowerCase().contains(q) ||
                  item.source.toLowerCase().contains(q);
            }).toList();
            _cacheLogsLength = logsLength;
            _cacheFirstSeq = firstSeq;
            _cacheLastSeq = lastSeq;
            _cacheKeyword = q;
            _cacheLevelFilter = _levelFilter;
            _cacheMinLevel = minLevel;
          }
          entries = _cachedLiveEntries;
          _lastFiltered = entries;
        }

        final kernelLevelRaw = normalizeLogLevel(ctrl.settings.logLevel);
        final kernelLevel = _kernelLevels.contains(kernelLevelRaw)
            ? kernelLevelRaw
            : 'info';
        final motionDuration = MeridianMotion.duration(
          context,
          MeridianMotion.medium1,
        );

        return Padding(
          padding: MeridianTheme.pagePadding(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MeridianPageHeader(
                title: '内核日志',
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
                    onPressed: logs.isEmpty ? null : ctrl.clearLogs,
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
                                    child: SelectionArea(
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
                                  ),
                                  Positioned(
                                    right: 8,
                                    bottom: 8,
                                    child: IgnorePointer(
                                      ignoring: _followLive,
                                      child: AnimatedSlide(
                                        offset: _followLive
                                            ? const Offset(0, 0.35)
                                            : Offset.zero,
                                        duration: motionDuration,
                                        curve: _followLive
                                            ? MeridianMotion
                                                  .emphasizedAccelerate
                                            : MeridianMotion
                                                  .emphasizedDecelerate,
                                        child: AnimatedOpacity(
                                          opacity: _followLive ? 0.0 : 1.0,
                                          duration: motionDuration,
                                          curve: _followLive
                                              ? MeridianMotion
                                                    .emphasizedAccelerate
                                              : MeridianMotion
                                                    .emphasizedDecelerate,
                                          onEnd: () {
                                            if (_followLive &&
                                                _backBtnMounted &&
                                                mounted) {
                                              setState(
                                                () => _backBtnMounted = false,
                                              );
                                            }
                                          },
                                          child:
                                              (!_followLive || _backBtnMounted)
                                              ? _BackToLatestButton(
                                                  onTap: _resumeLive,
                                                )
                                              : const SizedBox.shrink(),
                                        ),
                                      ),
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
    _lastBuiltContent = body;
    return body;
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
          MeridianFilterChip(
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
        Text('内核日志级别', style: TextStyle(fontSize: 11.5, color: mc.inkMuted)),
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
                fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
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
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: mc.surface,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: mc.border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 780) {
            return Row(
              children: [
                Expanded(
                  child: Align(alignment: Alignment.centerLeft, child: filters),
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

/// 右下角「回到最新」M3 药丸悬浮按钮：恢复实时跟随并滚回顶部。
class _BackToLatestButton extends StatelessWidget {
  const _BackToLatestButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.primaryContainer,
      elevation: 2,
      shadowColor: colorScheme.shadow.withValues(alpha: 0.25),
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.vertical_align_bottom_rounded,
                size: 16,
                color: colorScheme.onPrimaryContainer,
              ),
              const SizedBox(width: 6),
              Text(
                '回到最新（恢复实时跟随）',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onPrimaryContainer,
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
// 日志流：轻量无状态行（外层 SelectionArea 统一支持划选复制）
// -----------------------------------------------------------------------------

class _LogLine extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final mc = context.mc;

    return Material(
      color: striped ? mc.surface.withValues(alpha: 0.5) : Colors.transparent,
      borderRadius: BorderRadius.circular(7),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        hoverColor: mc.surfaceHover,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        mouseCursor: SystemMouseCursors.text,
        onTap: () {},
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: _kRowInset,
            vertical: 5,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: _kTimeWidth,
                child: Text(
                  time,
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
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: levelBg,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      child: Text(
                        level,
                        maxLines: 1,
                        style: MeridianTheme.mono(
                          size: 10.5,
                          weight: FontWeight.w700,
                          color: levelColor,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: _kColGap),
              Expanded(
                child: Text(
                  message,
                  style: MeridianTheme.mono(
                    size: 13,
                    weight: FontWeight.w400,
                    color: mc.inkPrimary,
                    height: 1.45,
                  ),
                ),
              ),
              if (showSource) ...[
                const SizedBox(width: _kColGap),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _kSourceMaxWidth),
                  child: Text(
                    source,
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
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 页头操作按钮：轻量 M3 Material + InkWell
// -----------------------------------------------------------------------------

class _HeaderAction extends StatelessWidget {
  const _HeaderAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final colorScheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    final fg = enabled ? mc.inkSecondary : mc.inkMuted;
    final bg = enabled ? colorScheme.surfaceContainerLow : mc.surfaceRecessed;

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        hoverColor: enabled ? mc.surfaceHover : Colors.transparent,
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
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
