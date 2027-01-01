import 'dart:collection';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/models/telemetry_snapshot.dart';
import '../../core/storage/storage_service.dart';
import '../../core/util/log_level.dart';
import '../../core/util/structured_log_parser.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_glass.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import '../widgets/active_listenable_builder.dart';
import '../widgets/meridian_components.dart';
import '../widgets/structured_log_widgets.dart';

// 行内栅格常量：时间戳 / 级别 / 来源列宽与间距统一，保证纵向对齐轴一致。
const double _kColGap = 8;
const double _kRowInset = 8;
const double _kTimeWidth = 72;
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
  final TextEditingController _searchCtrl = TextEditingController();
  String _keyword = '';
  final DateFormat _timeFmt = DateFormat('HH:mm:ss');
  late Listenable _listenable;

  _LogLevelFilter _levelFilter = _LogLevelFilter.all;
  String _sourceFilter = 'ALL';
  String _moduleFilter = 'ALL';
  String _tagFilter = 'ALL';
  String _contextIdFilter = '';

  final ScrollController _logScroll = ScrollController();
  bool _followLive = true;
  bool _backBtnMounted = false;

  /// 暂停跟随时的冻结快照：用户向上翻阅历史时列表不再被新日志顶动。
  List<CoreLogEntry>? _frozenEntries;
  List<CoreLogEntry> _lastFiltered = const [];

  // 活跃态过滤与来源/模块/标签列表缓存：仅在 coreLogs.revision / 筛选条件变化时重算。
  int _cacheSourcesRevision = -1;
  Set<String> _cachedSourceSet = const {};
  List<String> _cachedAvailableSources = const [];
  Set<String> _cachedModuleSet = const {};
  List<String> _cachedAvailableModules = const [];
  Set<String> _cachedTagSet = const {};
  List<String> _cachedAvailableTags = const [];

  /// 结构化解析结果按条目身份记忆：每次 revision 变化只解析新增条目，
  /// 已被裁剪出日志窗口的条目同步淘汰。
  HashMap<CoreLogEntry, StructuredCoreLog> _parsedByEntry =
      HashMap<CoreLogEntry, StructuredCoreLog>.identity();
  int _cacheLogsRevision = -1;
  String? _cacheKeyword;
  _LogLevelFilter? _cacheLevelFilter;
  String? _cacheSourceFilter;
  String? _cacheModuleFilter;
  String? _cacheTagFilter;
  String? _cacheContextIdFilter;
  String? _cacheMinLevel;
  List<CoreLogEntry> _cachedLiveEntries = const [];

  @override
  void initState() {
    super.initState();
    _listenable = Listenable.merge([
      widget.controller.coreLogs.revisionListenable,
      widget.controller,
    ]);
    _logScroll.addListener(_onLogScroll);
  }

  @override
  void didUpdateWidget(covariant LogsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _listenable = Listenable.merge([
        widget.controller.coreLogs.revisionListenable,
        widget.controller,
      ]);
      _cacheSourcesRevision = -1;
      _cacheLogsRevision = -1;
      _parsedByEntry = HashMap<CoreLogEntry, StructuredCoreLog>.identity();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _logScroll.removeListener(_onLogScroll);
    _logScroll.dispose();
    super.dispose();
  }

  void _resetFilters() {
    _searchCtrl.clear();
    setState(() {
      _levelFilter = _LogLevelFilter.all;
      _sourceFilter = 'ALL';
      _moduleFilter = 'ALL';
      _tagFilter = 'ALL';
      _contextIdFilter = '';
      _keyword = '';
    });
  }

  StructuredCoreLog _parsedFor(CoreLogEntry entry) {
    return _parsedByEntry[entry] ??= StructuredLogParser.parse(entry);
  }

  /// 仅在日志 revision 变化时执行一次：同步解析缓存并汇总来源 / 模块 / 标签。
  void _syncStructuredCache(List<CoreLogEntry> logs) {
    final next = HashMap<CoreLogEntry, StructuredCoreLog>.identity();
    final sources = <String>{};
    final modules = <String>{};
    final tags = <String>{};
    for (final item in logs) {
      final parsed = _parsedByEntry[item] ?? StructuredLogParser.parse(item);
      next[item] = parsed;
      final source = item.source.trim();
      if (source.isNotEmpty) sources.add(source);
      final module = parsed.module;
      if (module != null && module.isNotEmpty) modules.add(module);
      final tag = parsed.tag;
      if (tag != null && tag.isNotEmpty) tags.add(tag);
    }
    _parsedByEntry = next;
    _cachedSourceSet = sources;
    _cachedAvailableSources = sources.toList()..sort();
    _cachedModuleSet = modules;
    _cachedAvailableModules = modules.toList()..sort();
    _cachedTagSet = tags;
    _cachedAvailableTags = tags.toList()..sort();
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

  Color _colorForLevel(String level, MeridianColors mc) =>
      logLevelColors(level, mc).fg;

  Color _bgForLevel(String level, MeridianColors mc) =>
      logLevelColors(level, mc).bg;

  void _openDetail(StructuredCoreLog parsed) {
    Tooltip.dismissAllToolTips();
    showStructuredLogDetailDialog(
      context,
      log: parsed,
      formattedTime: _timeFmt.format(parsed.entry.timestamp),
      onFilterModule: (value) => setState(() => _moduleFilter = value),
      onFilterTag: (value) => setState(() => _tagFilter = value),
      onFilterContextId: (value) => setState(() => _contextIdFilter = value),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final ctrl = widget.controller;
    // 仅在激活页签订阅日志修订号与低频控制器设置：日志高频追加由 coreLogs
    // 合并通知触发，调整 logLevel 时也能立即同步级别提示与展示过滤。
    return ActiveListenableBuilder(
      listenable: _listenable,
      builder: (context, _) {
        final minLevel = ctrl.settings.logLevel;
        final q = _keyword.trim().toLowerCase();
        final query = StructuredLogQuery.parse(_keyword);
        final isFrozen = !_followLive && _frozenEntries != null;
        final logs = ctrl.logs;
        final logsRevision = ctrl.coreLogs.revision;

        if (logsRevision != _cacheSourcesRevision) {
          _syncStructuredCache(logs);
          _cacheSourcesRevision = logsRevision;
        }
        final availableSources = _cachedAvailableSources;
        final availableModules = _cachedAvailableModules;
        final availableTags = _cachedAvailableTags;
        final effectiveSourceFilter =
            (_sourceFilter == 'ALL' || _cachedSourceSet.contains(_sourceFilter))
                ? _sourceFilter
                : 'ALL';
        final effectiveModuleFilter =
            (_moduleFilter == 'ALL' || _cachedModuleSet.contains(_moduleFilter))
                ? _moduleFilter
                : 'ALL';
        final effectiveTagFilter =
            (_tagFilter == 'ALL' || _cachedTagSet.contains(_tagFilter))
                ? _tagFilter
                : 'ALL';

        final List<CoreLogEntry> entries;
        if (isFrozen) {
          entries = _frozenEntries!;
        } else {
          final needsFilter =
              logsRevision != _cacheLogsRevision ||
              q != _cacheKeyword ||
              _levelFilter != _cacheLevelFilter ||
              effectiveSourceFilter != _cacheSourceFilter ||
              effectiveModuleFilter != _cacheModuleFilter ||
              effectiveTagFilter != _cacheTagFilter ||
              _contextIdFilter != _cacheContextIdFilter ||
              minLevel != _cacheMinLevel;
          if (needsFilter) {
            _cachedLiveEntries = logs.reversed.where((item) {
              if (!shouldIncludeLogLevel(item.level, minLevel: minLevel)) {
                return false;
              }
              if (!_matchesLevelFilter(item)) return false;
              if (effectiveSourceFilter != 'ALL' &&
                  item.source.trim() != effectiveSourceFilter) {
                return false;
              }
              final parsed = _parsedFor(item);
              if (effectiveModuleFilter != 'ALL' &&
                  parsed.module != effectiveModuleFilter) {
                return false;
              }
              if (effectiveTagFilter != 'ALL' &&
                  parsed.tag != effectiveTagFilter) {
                return false;
              }
              if (_contextIdFilter.isNotEmpty &&
                  parsed.contextId != _contextIdFilter) {
                return false;
              }
              return query.isEmpty || query.matches(parsed);
            }).toList();
            _cacheLogsRevision = logsRevision;
            _cacheKeyword = q;
            _cacheLevelFilter = _levelFilter;
            _cacheSourceFilter = effectiveSourceFilter;
            _cacheModuleFilter = effectiveModuleFilter;
            _cacheTagFilter = effectiveTagFilter;
            _cacheContextIdFilter = _contextIdFilter;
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
                    icon: Icons.file_download_rounded,
                    label: '导出 .log',
                    onPressed: entries.isEmpty
                        ? null
                        : () => _exportLogs(entries),
                  ),
                  _HeaderAction(
                    icon: Icons.delete_sweep_rounded,
                    label: '清空',
                    onPressed: logs.isEmpty ? null : ctrl.clearLogs,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _LogToolbar(
                searchController: _searchCtrl,
                keyword: _keyword,
                levelFilter: _levelFilter,
                onLevelFilterChanged: (value) =>
                    setState(() => _levelFilter = value),
                sourceFilter: effectiveSourceFilter,
                availableSources: availableSources,
                onSourceFilterChanged: (value) =>
                    setState(() => _sourceFilter = value),
                moduleFilter: effectiveModuleFilter,
                availableModules: availableModules,
                onModuleFilterChanged: (value) =>
                    setState(() => _moduleFilter = value),
                tagFilter: effectiveTagFilter,
                availableTags: availableTags,
                onTagFilterChanged: (value) =>
                    setState(() => _tagFilter = value),
                contextIdFilter: _contextIdFilter,
                onClearContextId: () => setState(() => _contextIdFilter = ''),
                kernelLevel: kernelLevel,
                onKernelLevelChanged: (value) => ctrl.setLogLevel(value),
                onKeywordChanged: (value) => setState(() => _keyword = value),
                onResetFilters: _resetFilters,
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
                                          final parsed = _parsedFor(log);
                                          return _LogLine(
                                            key: ValueKey<int>(log.sequence),
                                            sequence: log.sequence,
                                            parsed: parsed,
                                            onModuleTap: (value) => setState(
                                              () => _moduleFilter = value,
                                            ),
                                            onTagTap: (value) => setState(
                                              () => _tagFilter = value,
                                            ),
                                            onContextTap: (value) => setState(
                                              () => _contextIdFilter = value,
                                            ),
                                            onDetailTap: () =>
                                                _openDetail(parsed),
                                            time: _timeFmt.format(
                                              log.timestamp,
                                            ),
                                            level: log.level.toUpperCase(),
                                            levelColor: _colorForLevel(
                                              log.level,
                                              mc,
                                            ),
                                            levelBg: _bgForLevel(
                                              log.level,
                                              mc,
                                            ),
                                            message: parsed.body,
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
  }
}

// -----------------------------------------------------------------------------
// 统一筛选栏：筛选图标 + 搜索 + 级别/来源下拉 + 内核级别 + 重置
// -----------------------------------------------------------------------------

/// 日志页可在内核设置的四个常规级别之间直接切换。
const List<String> _kernelLevels = ['debug', 'info', 'warn', 'error'];

class _LogToolbar extends StatelessWidget {
  const _LogToolbar({
    required this.searchController,
    required this.keyword,
    required this.levelFilter,
    required this.onLevelFilterChanged,
    required this.sourceFilter,
    required this.availableSources,
    required this.onSourceFilterChanged,
    required this.moduleFilter,
    required this.availableModules,
    required this.onModuleFilterChanged,
    required this.tagFilter,
    required this.availableTags,
    required this.onTagFilterChanged,
    required this.contextIdFilter,
    required this.onClearContextId,
    required this.kernelLevel,
    required this.onKernelLevelChanged,
    required this.onKeywordChanged,
    required this.onResetFilters,
  });

  final TextEditingController searchController;
  final String keyword;
  final _LogLevelFilter levelFilter;
  final ValueChanged<_LogLevelFilter> onLevelFilterChanged;
  final String sourceFilter;
  final List<String> availableSources;
  final ValueChanged<String> onSourceFilterChanged;
  final String moduleFilter;
  final List<String> availableModules;
  final ValueChanged<String> onModuleFilterChanged;
  final String tagFilter;
  final List<String> availableTags;
  final ValueChanged<String> onTagFilterChanged;
  final String contextIdFilter;
  final VoidCallback onClearContextId;
  final String kernelLevel;
  final ValueChanged<String> onKernelLevelChanged;
  final ValueChanged<String> onKeywordChanged;
  final VoidCallback onResetFilters;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final barFill = isGlass
        ? cs.surfaceContainerLow.withValues(alpha: isDark ? 0.42 : 0.62)
        : cs.surface;
    final controlFill = isGlass
        ? cs.surfaceContainerLow.withValues(alpha: isDark ? 0.46 : 0.68)
        : cs.surfaceContainerLow;
    final controlBorder = isGlass
        ? Colors.white.withValues(alpha: isDark ? 0.14 : 0.5)
        : cs.outlineVariant;
    final controlRadius = MeridianRadius.rSm;

    final activeFilterCount =
        (levelFilter != _LogLevelFilter.all ? 1 : 0) +
        (sourceFilter != 'ALL' ? 1 : 0) +
        (moduleFilter != 'ALL' ? 1 : 0) +
        (tagFilter != 'ALL' ? 1 : 0) +
        (contextIdFilter.isNotEmpty ? 1 : 0) +
        (keyword.trim().isNotEmpty ? 1 : 0);
    final hasAnyFilter =
        levelFilter != _LogLevelFilter.all ||
        sourceFilter != 'ALL' ||
        moduleFilter != 'ALL' ||
        tagFilter != 'ALL' ||
        contextIdFilter.isNotEmpty ||
        keyword.isNotEmpty;

    final levelDropdown = _LogFilterDropdown<_LogLevelFilter>(
      dropdownKey: const ValueKey<String>('logs-filter-level-dropdown'),
      value: levelFilter,
      active: levelFilter != _LogLevelFilter.all,
      fillColor: controlFill,
      borderColor: controlBorder,
      items: [
        for (final option in _LogLevelFilter.values)
          (option, option.label),
      ],
      onChanged: onLevelFilterChanged,
    );

    final sourceDropdown = _LogFilterDropdown<String>(
      dropdownKey: const ValueKey<String>('logs-filter-source-dropdown'),
      value: sourceFilter,
      active: sourceFilter != 'ALL',
      fillColor: controlFill,
      borderColor: controlBorder,
      items: [
        const ('ALL', '全部来源'),
        for (final source in availableSources) (source, source),
      ],
      onChanged: onSourceFilterChanged,
    );

    final moduleDropdown = _LogFilterDropdown<String>(
      dropdownKey: const ValueKey<String>('logs-filter-module-dropdown'),
      value: moduleFilter,
      active: moduleFilter != 'ALL',
      fillColor: controlFill,
      borderColor: controlBorder,
      items: [
        const ('ALL', '全部模块'),
        for (final module in availableModules)
          if (module != 'ALL') (module, module),
      ],
      onChanged: onModuleFilterChanged,
    );

    final tagDropdown = _LogFilterDropdown<String>(
      dropdownKey: const ValueKey<String>('logs-filter-tag-dropdown'),
      hugContent: true,
      value: tagFilter,
      active: tagFilter != 'ALL',
      fillColor: controlFill,
      borderColor: controlBorder,
      items: [
        const ('ALL', '全部标签'),
        for (final tag in availableTags)
          if (tag != 'ALL') (tag, tag),
      ],
      onChanged: onTagFilterChanged,
    );

    final levelSwitcher = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.tune_rounded, size: 14, color: cs.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(
          '内核级别',
          style: TextStyle(
            fontSize: MeridianType.label,
            fontWeight: FontWeight.w600,
            color: cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 8),
        _LogFilterDropdown<String>(
          dropdownKey: const ValueKey<String>('logs-kernel-level-dropdown'),
          value: kernelLevel,
          active: false,
          fillColor: controlFill,
          borderColor: controlBorder,
          items: [
            for (final level in _kernelLevels)
              (level, formatLogLevelLabel(level)),
          ],
          onChanged: onKernelLevelChanged,
        ),
      ],
    );

    final activeControls = <Widget>[
      if (contextIdFilter.isNotEmpty)
        LogFieldPill(
          pillKey: const ValueKey<String>('logs-filter-context-chip'),
          label: '会话 #$contextIdFilter ×',
          fg: cs.onPrimaryContainer,
          bg: cs.primaryContainer,
          borderColor: cs.primary.withValues(alpha: 0.42),
          tooltip: '清除会话追踪',
          maxWidth: 240,
          onTap: onClearContextId,
        ),
      if (activeFilterCount > 0)
        MeridianPill(
          text: '筛选 $activeFilterCount 项',
          fg: cs.onPrimaryContainer,
          bg: cs.primaryContainer,
          borderColor: cs.primary.withValues(alpha: 0.25),
        ),
      if (hasAnyFilter)
        _FilterResetButton(
          buttonKey: const ValueKey<String>('logs-filter-reset'),
          onPressed: onResetFilters,
        ),
    ];

    Widget buildSearch(double maxWidth) {
      return SizedBox(
        width: maxWidth,
        height: 32,
        child: TextField(
          controller: searchController,
          onChanged: onKeywordChanged,
          style: TextStyle(fontSize: 12, color: cs.onSurface),
          cursorHeight: 14,
          decoration: InputDecoration(
            hintText: '搜索内容或 module:dns tag:HK...',
            hintStyle: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 16,
              color: cs.onSurfaceVariant,
            ),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 32,
              minHeight: 32,
            ),
            suffixIcon: keyword.isEmpty
                ? null
                : IconButton(
                    key: const ValueKey<String>('logs-search-clear'),
                    tooltip: '清除搜索',
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: cs.onSurfaceVariant,
                    ),
                    onPressed: () {
                      searchController.clear();
                      onKeywordChanged('');
                    },
                  ),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 32,
              minHeight: 32,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 0,
            ),
            filled: true,
            fillColor: controlFill,
            border: OutlineInputBorder(
              borderRadius: controlRadius,
              borderSide: BorderSide(color: controlBorder),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: controlRadius,
              borderSide: BorderSide(color: controlBorder),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: controlRadius,
              borderSide: BorderSide(color: cs.primary, width: 1.4),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: MeridianSpace.sm,
        vertical: MeridianSpace.xs,
      ),
      decoration: BoxDecoration(
        color: barFill,
        borderRadius: MeridianRadius.rMd,
        border: Border.all(color: controlBorder),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final searchWidth = constraints.maxWidth >= 780
              ? 230.0
              : (constraints.maxWidth - 26).clamp(140.0, 320.0);
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.filter_list_rounded,
                    size: 16,
                    color: hasAnyFilter ? cs.primary : cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  buildSearch(searchWidth),
                ],
              ),
              levelDropdown,
              sourceDropdown,
              if (availableModules.isNotEmpty) moduleDropdown,
              if (availableTags.isNotEmpty) tagDropdown,
              levelSwitcher,
              ...activeControls,
            ],
          );
        },
      ),
    );
  }
}

class _LogFilterDropdown<T> extends StatelessWidget {
  const _LogFilterDropdown({
    required this.dropdownKey,
    required this.value,
    required this.active,
    required this.items,
    required this.fillColor,
    required this.borderColor,
    required this.onChanged,
    this.hugContent = false,
  });

  final Key dropdownKey;
  final T value;
  final bool active;
  final List<(T, String)> items;
  final Color fillColor;
  final Color borderColor;
  final ValueChanged<T> onChanged;
  final bool hugContent;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = MeridianRadius.rSm;
    final fg = active ? cs.onPrimaryContainer : cs.onSurface;
    final iconColor = active ? cs.onPrimaryContainer : cs.onSurfaceVariant;
    final labelStyle = TextStyle(
      fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
      fontSize: MeridianType.label,
      fontWeight: active ? FontWeight.w700 : FontWeight.w600,
      color: fg,
    );

    if (hugContent) {
      final selectedLabel = items
          .firstWhere((item) => item.$1 == value, orElse: () => items.first)
          .$2;
      return PopupMenuButton<T>(
        key: dropdownKey,
        initialValue: value,
        tooltip: '筛选标签',
        color: cs.surfaceContainerHigh,
        shape: RoundedRectangleBorder(borderRadius: radius),
        onSelected: onChanged,
        itemBuilder: (context) => [
          for (final item in items)
            PopupMenuItem<T>(
              value: item.$1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: Text(
                  item.$2,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: MeridianType.label,
                    fontWeight:
                        item.$1 == value ? FontWeight.w700 : FontWeight.w500,
                    color: item.$1 == value ? cs.primary : cs.onSurface,
                  ),
                ),
              ),
            ),
        ],
        child: Container(
          height: 32,
          padding: const EdgeInsets.only(left: 12, right: 4),
          decoration: BoxDecoration(
            color: active ? cs.primaryContainer : fillColor,
            borderRadius: radius,
            border: Border.all(
              color: active ? cs.primary.withValues(alpha: 0.42) : borderColor,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(
                  selectedLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                  style: labelStyle,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.expand_more_rounded,
                size: MeridianIconSize.sm,
                color: iconColor,
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      height: 32,
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: BoxDecoration(
        color: active ? cs.primaryContainer : fillColor,
        borderRadius: radius,
        border: Border.all(
          color: active ? cs.primary.withValues(alpha: 0.42) : borderColor,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          key: dropdownKey,
          value: value,
          isDense: true,
          borderRadius: radius,
          dropdownColor: cs.surfaceContainerHigh,
          icon: Icon(
            Icons.expand_more_rounded,
            size: MeridianIconSize.sm,
            color: iconColor,
          ),
          style: labelStyle,
          items: [
            for (final item in items)
              DropdownMenuItem<T>(
                value: item.$1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Text(
                    item.$2,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
          onChanged: (next) {
            if (next != null) onChanged(next);
          },
        ),
      ),
    );
  }
}

class _FilterResetButton extends StatelessWidget {
  const _FilterResetButton({
    required this.buttonKey,
    required this.onPressed,
  });

  final Key buttonKey;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = MeridianRadius.rSm;
    return Material(
      key: buttonKey,
      color: cs.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: cs.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox(
          height: 32,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: MeridianSpace.sm),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.restart_alt_rounded,
                  size: MeridianIconSize.sm,
                  color: cs.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Text(
                  '重置',
                  style: TextStyle(
                    fontSize: MeridianType.label,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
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
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.vertical_align_bottom_rounded,
                size: 16,
                color: colorScheme.onPrimaryContainer,
              ),
              const SizedBox(width: 8),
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
    super.key,
    required this.sequence,
    required this.parsed,
    required this.time,
    required this.level,
    required this.levelColor,
    required this.levelBg,
    required this.message,
    required this.source,
    required this.showSource,
    required this.striped,
    required this.onModuleTap,
    required this.onTagTap,
    required this.onContextTap,
    required this.onDetailTap,
  });

  final int sequence;
  final StructuredCoreLog parsed;
  final String time;
  final String level;
  final Color levelColor;
  final Color levelBg;
  final String message;
  final String source;
  final bool showSource;
  final bool striped;
  final ValueChanged<String> onModuleTap;
  final ValueChanged<String> onTagTap;
  final ValueChanged<String> onContextTap;
  final VoidCallback onDetailTap;

  Widget _timeCell(MeridianColors mc) {
    return SizedBox(
      width: _kTimeWidth,
      child: Text(
        time,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.visible,
        style: MeridianTheme.mono(
          size: 12,
          weight: FontWeight.w400,
          color: mc.inkMuted.withValues(alpha: 0.85),
          height: 1.45,
        ),
      ),
    );
  }

  Widget _levelCell() {
    return SizedBox(
      width: _kLevelWidth,
      child: Align(
        alignment: Alignment.centerLeft,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: levelBg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Text(
              level,
              maxLines: 1,
              style: MeridianTheme.mono(
                size: 12,
                weight: FontWeight.w700,
                color: levelColor,
                height: 1.45,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bodyText(MeridianColors mc) {
    return Text(
      message,
      softWrap: true,
      overflow: TextOverflow.clip,
      style: MeridianTheme.mono(
        size: 14,
        weight: FontWeight.w400,
        color: mc.inkPrimary,
        height: 1.45,
      ),
    );
  }

  Widget _sourceCell(MeridianColors mc) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _kSourceMaxWidth),
      child: Text(
        source,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.right,
        style: MeridianTheme.mono(size: 12, color: mc.inkMuted, height: 1.45),
      ),
    );
  }

  Widget _detailButton(MeridianColors mc) {
    return IconButton(
      key: ValueKey<String>('logs-row-detail-$sequence'),
      tooltip: '查看结构化字段',
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      icon: Icon(Icons.data_object_rounded, size: 16, color: mc.inkSecondary),
      onPressed: onDetailTap,
    );
  }

  List<Widget> _fieldPills(MeridianColors mc) {
    final module = parsed.module;
    final tag = parsed.tag;
    final contextId = parsed.contextId;
    final routeTarget = parsed.routeTarget;
    final moduleColors = module == null ? null : logModuleColors(module, mc);
    final routeColors = routeTarget == null
        ? null
        : logRouteTargetColors(routeTarget, mc);
    return [
      if (module != null && module.isNotEmpty && moduleColors != null)
        LogFieldPill(
          pillKey: ValueKey<String>('logs-row-module-$sequence'),
          label: parsed.moduleDisplay,
          fg: moduleColors.fg,
          bg: moduleColors.bg,
          onTap: () => onModuleTap(module),
        ),
      if (tag != null && tag.isNotEmpty)
        LogFieldPill(
          pillKey: ValueKey<String>('logs-row-tag-$sequence'),
          label: tag,
          icon: Icons.sell_rounded,
          fg: mc.inkSecondary,
          bg: mc.surfaceRecessed,
          borderColor: mc.border,
          maxWidth: 200,
          onTap: () => onTagTap(tag),
        ),
      if (contextId != null && contextId.isNotEmpty)
        LogFieldPill(
          pillKey: ValueKey<String>('logs-row-context-$sequence'),
          label: parsed.elapsed == null
              ? '#$contextId'
              : '#$contextId · ${parsed.elapsed}',
          fg: mc.inkSecondary,
          bg: mc.surface,
          borderColor: mc.borderStrong,
          maxWidth: 200,
          onTap: () => onContextTap(contextId),
        ),
      if (routeTarget != null && routeTarget.isNotEmpty && routeColors != null)
        LogFieldPill(
          pillKey: ValueKey<String>('logs-row-route-$sequence'),
          label: '→ $routeTarget',
          fg: routeColors.fg,
          bg: routeColors.bg,
          maxWidth: 200,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final structured = parsed.isStructured;

    final Widget content;
    if (!structured) {
      content = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _timeCell(mc),
          const SizedBox(width: _kColGap),
          _levelCell(),
          const SizedBox(width: _kColGap),
          Expanded(child: _bodyText(mc)),
          if (showSource) ...[
            const SizedBox(width: _kColGap),
            _sourceCell(mc),
          ],
        ],
      );
    } else if (showSource) {
      // 宽屏：时间 / 级别 / [字段胶囊 + 正文] / 来源 / 详情。
      content = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _timeCell(mc),
          const SizedBox(width: _kColGap),
          _levelCell(),
          const SizedBox(width: _kColGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: _fieldPills(mc),
                ),
                const SizedBox(height: 4),
                _bodyText(mc),
              ],
            ),
          ),
          const SizedBox(width: _kColGap),
          _sourceCell(mc),
          const SizedBox(width: 4),
          _detailButton(mc),
        ],
      );
    } else {
      // 窄屏：首行时间 / 级别 / 详情，下面整行铺开胶囊与正文，避免正文被挤成窄条。
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _timeCell(mc),
              const SizedBox(width: _kColGap),
              _levelCell(),
              const Spacer(),
              _detailButton(mc),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: _fieldPills(mc),
          ),
          const SizedBox(height: 4),
          _bodyText(mc),
        ],
      );
    }

    return Material(
      color: striped ? mc.surface.withValues(alpha: 0.5) : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        hoverColor: mc.surfaceHover,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        mouseCursor: SystemMouseCursors.text,
        onTap: () {},
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: _kRowInset,
            vertical: 4,
          ),
          child: content,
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
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 8),
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12,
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
  all('全部级别'),
  debug('Debug+'),
  info('Info+'),
  warn('Warn+'),
  error('Error+');

  const _LogLevelFilter(this.label);

  final String label;
}
