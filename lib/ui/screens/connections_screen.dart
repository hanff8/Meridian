import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/config/dns_route_builder.dart';
import '../../core/config/dynamic_rule_parser.dart';
import '../../core/models/telemetry_snapshot.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import '../widgets/dynamic_rule_dialog.dart';
import '../widgets/meridian_components.dart';
import '../widgets/meridian_dialog.dart';

// 列宽 / 弹性比例 / 间距常量：表头与数据行通过 `_ConnectionColumnsRow` 共用，
// 保证左右对齐轴像素级重合，且窄屏下维持最小表格宽度以支持横向滚动。
const double _kProtoWidth = 48;
const int _kFlexDestination = 4;
const int _kFlexProcess = 2;
const int _kFlexRule = 3;
const int _kFlexChain = 3;
const double _kTrafficWidth = 132;
const double _kSpeedWidth = 148;
const double _kAgeWidth = 56;
const double _kTrailingWidth = 24;

/// 行尾操作区宽度：添加规则 + 断开两个 24 宽图标按钮 + 4 间距。
const double _kRowActionsWidth = _kTrailingWidth * 2 + 4;
const double _kColGap = 10;
const double _kTrailingGap = 6;
const double _kRowInset = 8;
const double _kMinTableWidth = 988;
const double _kDetailLabelWidth = 72;

/// 窄屏断点：低于该宽度改用双行卡片，绝不在手机上挤压 8 列表格。
const double _kCardBreakpoint = 600;

/// 连接列表的展示项：区分仍在活动的连接与「保留已关闭」产生的历史项。
class _ConnView {
  const _ConnView(this.item, {this.closed = false, this.chainText = ''});

  final ActiveConnection item;
  final bool closed;
  final String chainText;
}

/// 每轮快照预计算的小写排序/筛选键，消除比较器内 O(N log N) 字符串分配。
class _ConnSortEntry {
  const _ConnSortEntry({
    required this.view,
    required this.destinationLower,
    required this.processLower,
    required this.ruleLower,
    required this.chainLower,
    required this.trafficTotal,
    required this.speedTotal,
  });

  final _ConnView view;
  final String destinationLower;
  final String processLower;
  final String ruleLower;
  final String chainLower;
  final int trafficTotal;
  final int speedTotal;
}

/// 可排序列：点击表头按钮后，按该维度对过滤后的连接列表升/降序排列。
enum _ConnSortColumn {
  network,
  destination,
  process,
  rule,
  chain,
  traffic,
  speed,
  age,
}

class ConnectionsScreen extends StatefulWidget {
  const ConnectionsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<ConnectionsScreen> createState() => _ConnectionsScreenState();
}

class _ConnectionsScreenState extends State<ConnectionsScreen> {
  String _query = '';
  String _networkFilter = 'ALL';

  // 默认按时长（开始时间）倒序：最新建立的连接排在最前。
  _ConnSortColumn _sortColumn = _ConnSortColumn.age;
  bool _sortAsc = false;

  void _toggleSort(_ConnSortColumn column) {
    setState(() {
      if (_sortColumn == column) {
        _sortAsc = !_sortAsc;
      } else {
        _sortColumn = column;
        // 文本列默认升序更自然，数值 / 时间列默认降序。
        const textColumns = {
          _ConnSortColumn.network,
          _ConnSortColumn.destination,
          _ConnSortColumn.process,
          _ConnSortColumn.rule,
          _ConnSortColumn.chain,
        };
        _sortAsc = textColumns.contains(column);
      }
    });
  }

  int _compareConnection(_ConnSortEntry a, _ConnSortEntry b) {
    final int r = switch (_sortColumn) {
      _ConnSortColumn.network => a.view.item.network.compareTo(
        b.view.item.network,
      ),
      _ConnSortColumn.destination => a.destinationLower.compareTo(
        b.destinationLower,
      ),
      _ConnSortColumn.process => a.processLower.compareTo(b.processLower),
      _ConnSortColumn.rule => a.ruleLower.compareTo(b.ruleLower),
      _ConnSortColumn.chain => a.chainLower.compareTo(b.chainLower),
      _ConnSortColumn.traffic => a.trafficTotal.compareTo(b.trafficTotal),
      _ConnSortColumn.speed => a.speedTotal.compareTo(b.speedTotal),
      _ConnSortColumn.age => a.view.item.startTime.compareTo(
        b.view.item.startTime,
      ),
    };
    if (r != 0) return _sortAsc ? r : -r;
    return a.view.item.id.compareTo(b.view.item.id);
  }

  String _formatAge(DateTime start) {
    final diff = DateTime.now().difference(start);
    if (diff.inSeconds < 60) return '${diff.inSeconds.clamp(0, 59)}s';
    if (diff.inMinutes < 60) {
      return '${diff.inMinutes}m ${(diff.inSeconds % 60).toString().padLeft(2, '0')}s';
    }
    return '${diff.inHours}h ${(diff.inMinutes % 60)}m';
  }

  bool _paused = false;
  bool _keepClosed = false;
  bool _tickerEnabled = true;

  /// 暂停刷新时冻结的快照：让用户能细看瞬时连接而列表不跳动。
  List<ActiveConnection>? _pausedSnapshot;
  Map<String, ActiveConnection>? _pausedClosed;
  int _pausedRevision = 0;

  /// 「保留已关闭」：记录上一轮仍存在、这一轮已消失的连接。
  final Map<String, ActiveConnection> _lastSeen = {};
  final Map<String, ActiveConnection> _closed = {};
  int _dataRevision = 0;
  int _closedVersion = 0;

  // 过滤排序结果缓存。
  int _cacheDataRevision = -1;
  int _cacheClosedVersion = -1;
  String? _cacheQuery;
  String? _cacheNetworkFilter;
  String? _cachePolicyFilter;
  _ConnSortColumn? _cacheSortColumn;
  bool? _cacheSortAsc;
  bool? _cacheKeepClosed;
  bool? _cachePaused;
  List<_ConnView> _cachedFiltered = const <_ConnView>[];
  int _cachedActiveCount = 0;
  int _cachedBaseLength = 0;
  Widget? _lastBuiltContent;

  @override
  void initState() {
    super.initState();
    widget.controller.telemetry.addListener(_onTelemetryChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.of(context);
  }

  @override
  void didUpdateWidget(covariant ConnectionsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.telemetry.removeListener(_onTelemetryChanged);
      widget.controller.telemetry.addListener(_onTelemetryChanged);
      _lastSeen.clear();
      _closed.clear();
      _closedVersion++;
      _dataRevision++;
      _cacheDataRevision = -1;
    }
  }

  @override
  void dispose() {
    widget.controller.telemetry.removeListener(_onTelemetryChanged);
    super.dispose();
  }

  /// 在遥测通知时先行比对连接集合，把刚落幕的连接收进 [_closed]。
  /// 离屏或暂停时跳过整表过滤/排序与重建。
  void _onTelemetryChanged() {
    _dataRevision++;
    _trackClosedConnections();
    if (!mounted || !_tickerEnabled || _paused) return;
    setState(() {});
  }

  void _trackClosedConnections() {
    if (!_keepClosed || _paused) return;
    final current = widget.controller.connections;
    final ids = <String>{for (final conn in current) conn.id};
    var changed = false;
    for (final entry in _lastSeen.entries.toList()) {
      if (!ids.contains(entry.key)) {
        _closed[entry.key] = entry.value;
        changed = true;
      }
    }
    _lastSeen
      ..clear()
      ..addEntries(current.map((conn) => MapEntry(conn.id, conn)));
    if (changed) _closedVersion++;
  }

  void _togglePaused() {
    setState(() {
      _paused = !_paused;
      if (_paused) {
        _pausedSnapshot = List<ActiveConnection>.of(
          widget.controller.connections,
        );
        _pausedClosed = Map<String, ActiveConnection>.of(_closed);
        _pausedRevision = _dataRevision;
      } else {
        _pausedSnapshot = null;
        _pausedClosed = null;
      }
    });
  }

  void _toggleKeepClosed() {
    setState(() {
      _keepClosed = !_keepClosed;
      _closed.clear();
      _closedVersion++;
      _lastSeen
        ..clear()
        ..addEntries(
          widget.controller.connections.map((c) => MapEntry(c.id, c)),
        );
    });
  }

  /// 出站策略筛选：使用预计算的小写链路与规则字符串归类。
  bool _matchesPolicy(String chainLower, String ruleLower) {
    if (_policyFilter == 'ALL') return true;
    final blocked =
        chainLower.contains('reject') ||
        chainLower.contains('block') ||
        ruleLower.contains('reject') ||
        ruleLower.contains('block') ||
        ruleLower.contains('drop');
    final direct =
        !blocked &&
        (chainLower.contains('direct') || ruleLower.contains('direct'));
    return switch (_policyFilter) {
      'BLOCK' => blocked,
      'DIRECT' => direct,
      'PROXY' => !blocked && !direct,
      _ => true,
    };
  }

  String _policyFilter = 'ALL';

  @override
  Widget build(BuildContext context) {
    final tickerEnabled = TickerMode.of(context);
    _tickerEnabled = tickerEnabled;
    if (!tickerEnabled) {
      return _lastBuiltContent ?? const SizedBox.shrink();
    }

    final ctrl = widget.controller;
    // 暂停刷新时展示冻结快照，不因遥测推送重新过滤或重排。
    final effectiveRevision = _paused ? _pausedRevision : _dataRevision;
    final q = _query.trim().toLowerCase();
    final needsRecompute =
        effectiveRevision != _cacheDataRevision ||
        _closedVersion != _cacheClosedVersion ||
        q != _cacheQuery ||
        _networkFilter != _cacheNetworkFilter ||
        _policyFilter != _cachePolicyFilter ||
        _sortColumn != _cacheSortColumn ||
        _sortAsc != _cacheSortAsc ||
        _keepClosed != _cacheKeepClosed ||
        _paused != _cachePaused;

    if (needsRecompute) {
      final base = _paused
          ? (_pausedSnapshot ?? const <ActiveConnection>[])
          : ctrl.connections;
      final closedMap = _paused
          ? (_pausedClosed ?? const <String, ActiveConnection>{})
          : _closed;

      final entries = <_ConnSortEntry>[];
      void append(ActiveConnection conn, {required bool closed}) {
        if (_networkFilter != 'ALL' && conn.network != _networkFilter) return;
        final chainText = conn.chains.reversed.join(' › ').trim();
        final chainLower = chainText.toLowerCase();
        final ruleLower = conn.rule.toLowerCase();
        if (!_matchesPolicy(chainLower, ruleLower)) return;
        final destLower = conn.destination.toLowerCase();
        final procLower = conn.processName.toLowerCase();
        if (q.isNotEmpty &&
            !destLower.contains(q) &&
            !ruleLower.contains(q) &&
            !chainLower.contains(q) &&
            !procLower.contains(q)) {
          return;
        }
        entries.add(
          _ConnSortEntry(
            view: _ConnView(conn, closed: closed, chainText: chainText),
            destinationLower: destLower,
            processLower: procLower,
            ruleLower: ruleLower,
            chainLower: chainLower,
            trafficTotal: conn.uploadBytes + conn.downloadBytes,
            speedTotal: conn.uploadSpeed + conn.downloadSpeed,
          ),
        );
      }

      for (final conn in base) {
        append(conn, closed: false);
      }
      if (_keepClosed) {
        for (final conn in closedMap.values) {
          append(conn, closed: true);
        }
      }
      entries.sort(_compareConnection);
      _cachedFiltered = entries.map((e) => e.view).toList(growable: false);
      _cachedActiveCount = _cachedFiltered.where((v) => !v.closed).length;
      _cachedBaseLength = base.length;
      _cacheDataRevision = effectiveRevision;
      _cacheClosedVersion = _closedVersion;
      _cacheQuery = q;
      _cacheNetworkFilter = _networkFilter;
      _cachePolicyFilter = _policyFilter;
      _cacheSortColumn = _sortColumn;
      _cacheSortAsc = _sortAsc;
      _cacheKeepClosed = _keepClosed;
      _cachePaused = _paused;
    }

    final filtered = _cachedFiltered;
    final visibleActive = _cachedActiveCount;
    final visibleClosed = filtered.length - visibleActive;
    final badgeText = visibleClosed > 0
        ? '活动 $visibleActive · 已关闭 $visibleClosed'
        : '活动 $visibleActive / 总计 $_cachedBaseLength';
    final hasAnyConnection = _cachedBaseLength > 0;

    final content = Padding(
      padding: MeridianTheme.pagePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianPageHeader(
            title: '实时连接',
            badge: MeridianPill(text: badgeText),
          ),
          const SizedBox(height: 12),
          _ConnectionsToolbar(
            filter: _networkFilter,
            onFilterChanged: (value) =>
                setState(() => _networkFilter = value),
            onQueryChanged: (value) => setState(() => _query = value),
            policy: _policyFilter,
            onPolicyChanged: (value) =>
                setState(() => _policyFilter = value),
            paused: _paused,
            onTogglePaused: _togglePaused,
            keepClosed: _keepClosed,
            onToggleKeepClosed: _toggleKeepClosed,
            onCloseAll: hasAnyConnection ? ctrl.closeAllConnections : null,
            onQuickRule: _openQuickDynamicRule,
          ),
          const SizedBox(height: 12),
          Expanded(
            child: RepaintBoundary(
              child: MeridianCard(
                radius: 12,
                padding: const EdgeInsets.all(16),
                child: AnimatedSwitcher(
                  duration: MeridianMotion.duration(
                    context,
                    MeridianMotion.medium1,
                  ),
                  transitionBuilder: MeridianFadeThrough.switcherTransition,
                  child: !ctrl.isConnected
                      ? const MeridianEmptyState(
                          key: ValueKey<String>('conn-disconnected'),
                          icon: Icons.swap_horiz_rounded,
                          title: '隧道尚未启动',
                          subtitle: '启动隧道后将通过 Clash API 实时展示活动连接与规则命中链路',
                        )
                      : filtered.isEmpty
                      ? const MeridianEmptyState(
                          key: ValueKey<String>('conn-empty'),
                          icon: Icons.link_off_rounded,
                          title: '当前暂无活动连接',
                          subtitle: '网络请求发出后，实时会话将显示在此处',
                        )
                      : _ConnectionTable(
                          key: const ValueKey<String>('conn-table'),
                          items: filtered,
                          ageFormatter: _formatAge,
                          onClose: ctrl.closeConnection,
                          onAddRule: _openDynamicRuleForConnection,
                          onDetail: _openConnectionDetail,
                          sortColumn: _sortColumn,
                          sortAsc: _sortAsc,
                          onSort: _toggleSort,
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    _lastBuiltContent = content;
    return content;
  }

  /// 用页面级 context 打开详情，避免行被遥测刷新回收后 context 失效。
  void _openConnectionDetail(ActiveConnection item) {
    _showConnectionDetailDialog(context, item, widget.controller);
  }

  /// 从连接行 / 详情打开动态规则对话框，预填目标、进程与连接 id。
  Future<void> _openDynamicRuleForConnection(ActiveConnection item) async {
    final result = await showDynamicRuleDialog(
      context,
      controller: widget.controller,
      destination: item.destination,
      processName: item.processName,
      connectionId: item.id,
    );
    _showAddResult(result);
  }

  /// 工具条「快速规则」：不依赖具体连接，手动填写规则。
  Future<void> _openQuickDynamicRule() async {
    final result = await showDynamicRuleDialog(
      context,
      controller: widget.controller,
    );
    _showAddResult(result);
  }

  void _showAddResult(DynamicRuleAddResult? result) {
    if (result == null || !mounted) return;
    final parts = <String>[
      if (result.added > 0) '新增 ${result.added} 条',
      if (result.updated > 0) '更新 ${result.updated} 条',
      if (result.skipped > 0) '跳过 ${result.skipped} 条',
    ];
    final summary = parts.isEmpty ? '规则未变化' : parts.join('，');
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('$summary，核心已热重载生效'),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}

// -----------------------------------------------------------------------------
// 顶部紧凑工具条：协议筛选 + 搜索 + 断开全部
// -----------------------------------------------------------------------------

class _ConnectionsToolbar extends StatelessWidget {
  const _ConnectionsToolbar({
    required this.filter,
    required this.onFilterChanged,
    required this.onQueryChanged,
    required this.policy,
    required this.onPolicyChanged,
    required this.paused,
    required this.onTogglePaused,
    required this.keepClosed,
    required this.onToggleKeepClosed,
    required this.onCloseAll,
    required this.onQuickRule,
  });

  final String filter;
  final ValueChanged<String> onFilterChanged;
  final ValueChanged<String> onQueryChanged;

  /// 出站策略筛选：ALL / PROXY / DIRECT / BLOCK。
  final String policy;
  final ValueChanged<String> onPolicyChanged;

  final bool paused;
  final VoidCallback onTogglePaused;
  final bool keepClosed;
  final VoidCallback onToggleKeepClosed;
  final VoidCallback? onCloseAll;

  /// 不依赖具体连接，直接打开动态规则对话框。
  final VoidCallback? onQuickRule;

  static const List<(String, String)> _options = [
    ('ALL', '全部协议'),
    ('TCP', 'TCP'),
    ('UDP', 'UDP'),
  ];

  static const List<(String, String)> _policyOptions = [
    ('ALL', '全部'),
    ('PROXY', 'Proxy'),
    ('DIRECT', 'Direct'),
    ('BLOCK', 'Block'),
  ];

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;

    final networkChips = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final option in _options)
          MeridianFilterChip(
            label: option.$2,
            selected: filter == option.$1,
            onSelected: () => onFilterChanged(option.$1),
          ),
      ],
    );

    final chips = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        networkChips,
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('出站策略', style: TextStyle(fontSize: 10.5, color: mc.inkMuted)),
            for (final option in _policyOptions)
              MeridianFilterChip(
                label: option.$2,
                selected: policy == option.$1,
                onSelected: () => onPolicyChanged(option.$1),
              ),
          ],
        ),
      ],
    );

    final search = TextField(
      onChanged: onQueryChanged,
      style: TextStyle(fontSize: 13, color: mc.inkPrimary),
      cursorHeight: 14,
      decoration: InputDecoration(
        hintText: '过滤目标主机 / 规则 / 进程...',
        hintStyle: TextStyle(fontSize: 11.5, color: mc.inkMuted),
        prefixIcon: Icon(
          Icons.filter_list_rounded,
          size: 15,
          color: mc.inkMuted,
        ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 30,
          minHeight: 30,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      ),
    );

    final action = _ToolbarAction(
      icon: Icons.clear_all_rounded,
      label: '断开全部',
      tone: mc.danger,
      onPressed: onCloseAll,
    );

    final quickRule = _ToolbarAction(
      icon: Icons.rule_folder_outlined,
      label: '快速规则',
      onPressed: onQuickRule,
    );

    final pauseToggle = _ToolbarAction(
      icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
      label: paused ? '继续刷新' : '暂停刷新',
      active: paused,
      tone: mc.accent,
      onPressed: onTogglePaused,
    );

    final keepClosedToggle = _ToolbarAction(
      icon: Icons.history_rounded,
      label: '保留已关闭',
      active: keepClosed,
      tone: mc.accent,
      onPressed: onToggleKeepClosed,
    );

    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [quickRule, pauseToggle, keepClosedToggle, action],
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
          if (constraints.maxWidth >= 980) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Align(alignment: Alignment.centerLeft, child: chips),
                ),
                const SizedBox(width: _kColGap),
                SizedBox(width: 220, child: search),
                const SizedBox(width: _kColGap),
                Flexible(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: actions,
                  ),
                ),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(alignment: Alignment.centerLeft, child: chips),
              const SizedBox(height: _kColGap),
              search,
              const SizedBox(height: _kColGap),
              actions,
            ],
          );
        },
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 连接表：表头 + 紧凑数据行
// -----------------------------------------------------------------------------

class _ConnectionTable extends StatefulWidget {
  const _ConnectionTable({
    super.key,
    required this.items,
    required this.ageFormatter,
    required this.onClose,
    required this.onAddRule,
    required this.onDetail,
    required this.sortColumn,
    required this.sortAsc,
    required this.onSort,
  });

  final List<_ConnView> items;
  final String Function(DateTime) ageFormatter;
  final void Function(String id) onClose;
  final void Function(ActiveConnection item) onAddRule;
  final void Function(ActiveConnection item) onDetail;
  final _ConnSortColumn sortColumn;
  final bool sortAsc;
  final ValueChanged<_ConnSortColumn> onSort;

  @override
  State<_ConnectionTable> createState() => _ConnectionTableState();
}

class _ConnectionTableState extends State<_ConnectionTable> {
  final ScrollController _horizontalController = ScrollController();
  final ScrollController _verticalController = ScrollController();

  @override
  void dispose() {
    _horizontalController.dispose();
    _verticalController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < _kCardBreakpoint) {
          // 手机窄屏：放弃横向挤压的多列表格，改为双行卡片列表。
          final hasBoundedHeight = constraints.hasBoundedHeight;
          return ListView.separated(
            controller: _verticalController,
            primary: false,
            shrinkWrap: !hasBoundedHeight,
            physics: hasBoundedHeight
                ? null
                : const NeverScrollableScrollPhysics(),
            itemCount: widget.items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final view = widget.items[index];
              return RepaintBoundary(
                child: _ConnectionCard(
                  view: view,
                  onClose: () => widget.onClose(view.item.id),
                  onTap: () => widget.onDetail(view.item),
                ),
              );
            },
          );
        }

        final tableWidth = math.max(constraints.maxWidth, _kMinTableWidth);
        final needsHorizontalScroll = constraints.maxWidth < _kMinTableWidth;
        final hasBoundedHeight = constraints.hasBoundedHeight;

        final listView = ListView.separated(
          controller: _verticalController,
          primary: false,
          padding: EdgeInsets.only(bottom: needsHorizontalScroll ? 10 : 0),
          shrinkWrap: !hasBoundedHeight,
          physics: hasBoundedHeight
              ? null
              : const NeverScrollableScrollPhysics(),
          itemCount: widget.items.length,
          separatorBuilder: (_, _) => const SizedBox(height: 4),
          itemBuilder: (context, index) {
            final view = widget.items[index];
            final item = view.item;
            return RepaintBoundary(
              child: _ConnectionRow(
                item: item,
                closed: view.closed,
                chainText: view.chainText,
                ageText: widget.ageFormatter(item.startTime),
                onClose: () => widget.onClose(item.id),
                onAddRule: () => widget.onAddRule(item),
                onTap: () => widget.onDetail(item),
              ),
            );
          },
        );

        final tableContent = SizedBox(
          width: tableWidth,
          height: hasBoundedHeight ? constraints.maxHeight : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ConnectionTableHeader(
                sortColumn: widget.sortColumn,
                sortAsc: widget.sortAsc,
                onSort: widget.onSort,
              ),
              const SizedBox(height: 6),
              Divider(height: 1, thickness: 1, color: mc.borderSubtle),
              const SizedBox(height: 6),
              if (hasBoundedHeight) Expanded(child: listView) else listView,
            ],
          ),
        );

        // 表头与数据行共享同一个横向滚动视口，保证窄屏横向滚动时列头与数据严格对齐，
        // 同时内部 ListView 负责纵向滚动，表头始终固定在顶部。
        return Scrollbar(
          controller: _horizontalController,
          thumbVisibility: needsHorizontalScroll,
          scrollbarOrientation: ScrollbarOrientation.bottom,
          child: SingleChildScrollView(
            controller: _horizontalController,
            scrollDirection: Axis.horizontal,
            child: tableContent,
          ),
        );
      },
    );
  }
}

/// 共用 9 列骨架：表头与数据行通过同一组件排布，确保各列宽与对齐轴像素级重合。
class _ConnectionColumnsRow extends StatelessWidget {
  const _ConnectionColumnsRow({
    required this.protocol,
    required this.destination,
    required this.process,
    required this.rule,
    required this.chain,
    required this.traffic,
    required this.speed,
    required this.age,
    required this.trailing,
  });

  final Widget protocol;
  final Widget destination;
  final Widget process;
  final Widget rule;
  final Widget chain;
  final Widget traffic;
  final Widget speed;
  final Widget age;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(width: _kProtoWidth, child: protocol),
        const SizedBox(width: _kColGap),
        Expanded(flex: _kFlexDestination, child: destination),
        const SizedBox(width: _kColGap),
        Expanded(flex: _kFlexProcess, child: process),
        const SizedBox(width: _kColGap),
        Expanded(flex: _kFlexRule, child: rule),
        const SizedBox(width: _kColGap),
        Expanded(flex: _kFlexChain, child: chain),
        const SizedBox(width: _kColGap),
        SizedBox(width: _kTrafficWidth, child: traffic),
        const SizedBox(width: _kColGap),
        SizedBox(width: _kSpeedWidth, child: speed),
        const SizedBox(width: _kColGap),
        SizedBox(width: _kAgeWidth, child: age),
        const SizedBox(width: _kTrailingGap),
        SizedBox(width: _kRowActionsWidth, child: trailing),
      ],
    );
  }
}

class _ConnectionTableHeader extends StatelessWidget {
  const _ConnectionTableHeader({
    required this.sortColumn,
    required this.sortAsc,
    required this.onSort,
  });

  final _ConnSortColumn sortColumn;
  final bool sortAsc;
  final ValueChanged<_ConnSortColumn> onSort;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _kRowInset, vertical: 2),
      child: _ConnectionColumnsRow(
        protocol: _SortLabel(
          label: '协议',
          column: _ConnSortColumn.network,
          activeColumn: sortColumn,
          ascending: sortAsc,
          onSort: onSort,
        ),
        destination: _SortLabel(
          label: '目标',
          column: _ConnSortColumn.destination,
          activeColumn: sortColumn,
          ascending: sortAsc,
          onSort: onSort,
        ),
        process: _SortLabel(
          label: '进程',
          column: _ConnSortColumn.process,
          activeColumn: sortColumn,
          ascending: sortAsc,
          onSort: onSort,
        ),
        rule: _SortLabel(
          label: '规则',
          column: _ConnSortColumn.rule,
          activeColumn: sortColumn,
          ascending: sortAsc,
          onSort: onSort,
        ),
        chain: _SortLabel(
          label: '链路',
          column: _ConnSortColumn.chain,
          activeColumn: sortColumn,
          ascending: sortAsc,
          onSort: onSort,
        ),
        traffic: _SortLabel(
          label: '流量',
          column: _ConnSortColumn.traffic,
          activeColumn: sortColumn,
          ascending: sortAsc,
          onSort: onSort,
          textAlign: TextAlign.right,
        ),
        speed: _SortLabel(
          label: '速度',
          column: _ConnSortColumn.speed,
          activeColumn: sortColumn,
          ascending: sortAsc,
          onSort: onSort,
          textAlign: TextAlign.right,
        ),
        age: _SortLabel(
          label: '时长',
          column: _ConnSortColumn.age,
          activeColumn: sortColumn,
          ascending: sortAsc,
          onSort: onSort,
          textAlign: TextAlign.right,
        ),
        trailing: const SizedBox.shrink(),
      ),
    );
  }
}

/// 表头排序按钮：显示列名，当前排序列追加 ▲/▼ 指示并可点击切换升降序。
class _SortLabel extends StatelessWidget {
  const _SortLabel({
    required this.label,
    required this.column,
    required this.activeColumn,
    required this.ascending,
    required this.onSort,
    this.textAlign = TextAlign.left,
  });

  final String label;
  final _ConnSortColumn column;
  final _ConnSortColumn activeColumn;
  final bool ascending;
  final ValueChanged<_ConnSortColumn> onSort;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final active = column == activeColumn;
    final arrow = active ? (ascending ? ' ▲' : ' ▼') : '';
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onSort(column),
        child: Text(
          '$label$arrow',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: textAlign,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: active ? FontWeight.w700 : FontWeight.w600,
            letterSpacing: 0.3,
            color: active ? mc.accent : mc.inkMuted,
          ),
        ),
      ),
    );
  }
}

class _ConnectionRow extends StatelessWidget {
  const _ConnectionRow({
    required this.item,
    required this.closed,
    required this.chainText,
    required this.ageText,
    required this.onClose,
    required this.onAddRule,
    required this.onTap,
  });

  final ActiveConnection item;
  final bool closed;
  final String chainText;
  final String ageText;
  final VoidCallback onClose;
  final VoidCallback onAddRule;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final isUdp = item.network == 'UDP';
    final badgeFg = isUdp ? mc.warning : mc.accent;
    final badgeBg = isUdp ? mc.warningSoft : mc.accentSoft;
    final processText = item.processName.trim();
    final ruleText = item.rule.trim();

    return Material(
      color: closed ? mc.surfaceRecessed : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        hoverColor: mc.surfaceHover,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: _kRowInset,
            vertical: 7,
          ),
          child: _ConnectionColumnsRow(
            protocol: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  item.network,
                  textAlign: TextAlign.center,
                  style: MeridianTheme.mono(
                    size: 10.5,
                    weight: FontWeight.w700,
                    color: badgeFg,
                    height: 1.2,
                  ),
                ),
              ),
            ),
            destination: Row(
              children: [
                if (closed) ...[
                  const _ClosedPill(),
                  const SizedBox(width: 5),
                ],
                Expanded(
                  child: Text(
                    item.destination,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeridianTheme.mono(
                      size: 12.5,
                      weight: FontWeight.w600,
                      color: closed ? mc.inkMuted : mc.inkPrimary,
                      height: 1.25,
                    ),
                  ),
                ),
              ],
            ),
            process: Text(
              processText.isEmpty ? '—' : processText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: processText.isEmpty ? mc.inkMuted : mc.inkSecondary,
              ),
            ),
            rule: Text(
              ruleText.isEmpty ? '—' : ruleText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: ruleText.isEmpty ? mc.inkMuted : mc.inkSecondary,
              ),
            ),
            chain: Text(
              chainText.isEmpty ? '—' : chainText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: chainText.isEmpty ? mc.inkMuted : mc.inkSecondary,
              ),
            ),
            traffic: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '↓ ${formatBytes(item.downloadBytes)}',
                      style: TextStyle(color: mc.accent),
                    ),
                    const TextSpan(text: '  '),
                    TextSpan(
                      text: '↑ ${formatBytes(item.uploadBytes)}',
                      style: TextStyle(color: mc.signalUp),
                    ),
                  ],
                ),
                maxLines: 1,
                style: MeridianTheme.mono(
                  size: 11,
                  weight: FontWeight.w600,
                  color: mc.inkPrimary,
                  height: 1.25,
                ),
              ),
            ),
            speed: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text:
                          '↓ ${formatBytes(item.downloadSpeed, perSecond: true)}',
                      style: TextStyle(color: mc.accent),
                    ),
                    const TextSpan(text: '  '),
                    TextSpan(
                      text:
                          '↑ ${formatBytes(item.uploadSpeed, perSecond: true)}',
                      style: TextStyle(color: mc.signalUp),
                    ),
                  ],
                ),
                maxLines: 1,
                style: MeridianTheme.mono(
                  size: 10.5,
                  weight: FontWeight.w500,
                  color: mc.inkMuted,
                  height: 1.2,
                ),
              ),
            ),
            age: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                ageText,
                maxLines: 1,
                style: MeridianTheme.mono(
                  size: 11,
                  color: mc.inkMuted,
                  height: 1.2,
                ),
              ),
            ),
            trailing: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SizedBox(
                  width: _kTrailingWidth,
                  child: _RowAction(
                    icon: Icons.rule_folder_outlined,
                    tooltip: '快速添加分流规则',
                    tone: mc.accent,
                    onTap: onAddRule,
                  ),
                ),
                const SizedBox(width: 4),
                SizedBox(
                  width: _kTrailingWidth,
                  child: _RowAction(
                    icon: Icons.close_rounded,
                    tooltip: '终止此连接',
                    onTap: onClose,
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

/// 窄屏双行连接卡片：第一行目标 / 进程 / 实时速率，第二行协议 / 规则链路 / 断开。
class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({
    required this.view,
    required this.onClose,
    required this.onTap,
  });

  final _ConnView view;
  final VoidCallback onClose;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final item = view.item;
    final isUdp = item.network == 'UDP';
    final badgeFg = isUdp ? mc.warning : mc.accent;
    final badgeBg = isUdp ? mc.warningSoft : mc.accentSoft;
    final process = item.processName.trim();
    final rule = item.rule.trim();
    final chain = view.chainText.isNotEmpty
        ? view.chainText
        : item.chains.reversed.join(' › ').trim();
    final detail = [
      rule.isEmpty ? '—' : rule,
      if (chain.isNotEmpty) chain,
    ].join(' › ');

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: view.closed ? mc.surfaceRecessed : mc.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: view.closed ? mc.borderSubtle : mc.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Text(
                    item.destination,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeridianTheme.mono(
                      size: 12.5,
                      weight: FontWeight.w700,
                      color: view.closed ? mc.inkMuted : mc.inkPrimary,
                      height: 1.25,
                    ),
                  ),
                ),
                if (process.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    flex: 3,
                    child: Text(
                      process,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: mc.inkMuted,
                        height: 1.25,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text:
                            '↓ ${formatBytes(item.downloadSpeed, perSecond: true)}',
                        style: TextStyle(color: mc.accent),
                      ),
                      const TextSpan(text: '  '),
                      TextSpan(
                        text:
                            '↑ ${formatBytes(item.uploadSpeed, perSecond: true)}',
                        style: TextStyle(color: mc.signalUp),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  style: MeridianTheme.mono(
                    size: 10,
                    weight: FontWeight.w500,
                    color: mc.inkMuted,
                    height: 1.2,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    item.network,
                    style: MeridianTheme.mono(
                      size: 10,
                      weight: FontWeight.w700,
                      color: badgeFg,
                      height: 1.2,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                if (view.closed) ...[
                  const _ClosedPill(),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: view.closed ? mc.inkMuted : mc.inkSecondary,
                      height: 1.25,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                SizedBox(
                  width: _kTrailingWidth,
                  child: _RowAction(
                    icon: Icons.close_rounded,
                    tooltip: '终止此连接',
                    onTap: onClose,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 「已关闭」徽章：配合灰底 / 弱化文字标示保留的历史连接。
class _ClosedPill extends StatelessWidget {
  const _ClosedPill();

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: mc.borderSubtle),
      ),
      child: Text(
        '已关闭',
        maxLines: 1,
        style: MeridianTheme.mono(
          size: 9.5,
          weight: FontWeight.w700,
          color: mc.inkMuted,
          height: 1.2,
        ),
      ),
    );
  }
}

/// 弹窗内的单个字段行：标签 + 可点击复制的值。
class _DetailField extends StatelessWidget {
  const _DetailField({
    required this.label,
    required this.value,
    required this.onCopy,
  });

  final String label;
  final String value;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: SizedBox(
              width: _kDetailLabelWidth,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: mc.inkMuted,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(7),
              onTap: onCopy,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: mc.surfaceRecessed,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        value,
                        style: MeridianTheme.mono(
                          size: 12,
                          color: mc.inkPrimary,
                          height: 1.35,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(Icons.copy_rounded, size: 13, color: mc.inkMuted),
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

String _formatDateTime(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

String _formatConnectionDuration(DateTime start) {
  var secs = DateTime.now().difference(start).inSeconds;
  if (secs < 0) secs = 0;
  final h = secs ~/ 3600;
  final m = (secs % 3600) ~/ 60;
  final s = secs % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  if (h > 0) return '${h}h ${two(m)}m ${two(s)}s';
  if (m > 0) return '${m}m ${two(s)}s';
  return '${s}s';
}

/// 从 Clash 连接目标里取出主机名，兼容 `host:port`、`[ipv6]:port` 与裸主机。
String destinationHost(String destination) {
  final value = destination.trim();
  if (value.isEmpty) return '';
  if (value.startsWith('[')) {
    final end = value.indexOf(']');
    if (end > 0) return value.substring(1, end);
  }
  final firstColon = value.indexOf(':');
  final lastColon = value.lastIndexOf(':');
  if (firstColon > 0 && firstColon == lastColon) {
    final host = value.substring(0, lastColon).trim();
    if (host.isNotEmpty) return host;
  }
  return value;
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
    final mc = context.mc;
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 14),
      label: Text(label, style: const TextStyle(fontSize: 11.5)),
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        foregroundColor: mc.accent,
        side: BorderSide(color: mc.borderStrong),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }
}

void _showConnectionDetailDialog(
  BuildContext context,
  ActiveConnection item,
  AppController controller,
) {
  final mc = context.mc;
  final messenger = ScaffoldMessenger.of(context);
  final fields = <(String, String)>[
    ('连接ID', item.id),
    ('网络', item.network),
    ('类型', item.type),
    ('目标', item.destination),
    ('进程', item.processName.isEmpty ? '—' : item.processName),
    ('规则', item.rule),
    ('链路', item.chains.isEmpty ? '—' : item.chains.join(' › ')),
    ('上传字节', formatBytes(item.uploadBytes)),
    ('下载字节', formatBytes(item.downloadBytes)),
    ('上传速度', formatBytes(item.uploadSpeed, perSecond: true)),
    ('下载速度', formatBytes(item.downloadSpeed, perSecond: true)),
    ('开始时间', _formatDateTime(item.startTime)),
    ('时长', _formatConnectionDuration(item.startTime)),
  ];

  showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return MeridianDialog(
        title: '连接详情',
        icon: Icons.hub_outlined,
        maxWidth: 460,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final field in fields)
              _DetailField(
                label: field.$1,
                value: field.$2,
                onCopy: () {
                  Clipboard.setData(ClipboardData(text: field.$2));
                  messenger
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      SnackBar(
                        content: Text('已复制 ${field.$1}'),
                        duration: const Duration(seconds: 1),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                },
              ),
            const SizedBox(height: 10),
            Text(
              '一键分流（写入全局路由规则）',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: mc.inkMuted,
              ),
            ),
            const SizedBox(height: 6),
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
                    value: destinationHost(item.destination),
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
                    value: destinationHost(item.destination),
                    policy: 'PROXY',
                  ),
                ),
                if (item.processName.trim().isNotEmpty)
                  _QuickRuleButton(
                    icon: Icons.memory_rounded,
                    label: '进程加入直连',
                    onTap: () => _applyConnectionQuickRule(
                      context,
                      controller,
                      type: 'PROCESS-NAME',
                      value: item.processName.trim(),
                      policy: 'DIRECT',
                    ),
                  ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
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
            icon: const Icon(Icons.rule_folder_outlined, size: 16),
            label: const Text('添加分流规则'),
          ),
        ],
      );
    },
  );
}

// -----------------------------------------------------------------------------
// 局部交互控件
// -----------------------------------------------------------------------------

/// 行尾小图标按钮：轻量 M3 Material + InkWell 反馈，无每行动画器开销。
class _RowAction extends StatelessWidget {
  const _RowAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.tone,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  /// 悬停高亮色；为空时按「危险操作」处理（红色）。
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final hoverBg = tone == null
        ? mc.dangerSoft
        : Color.alphaBlend(tone!.withValues(alpha: 0.12), mc.surface);
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          hoverColor: hoverBg,
          onTap: onTap,
          child: SizedBox(
            height: _kTrailingWidth,
            child: Center(
              child: Icon(icon, size: 14, color: mc.inkMuted),
            ),
          ),
        ),
      ),
    );
  }
}

/// 工具条按钮：紧凑高度、M3 Material + InkWell 悬停与涟漪反馈。
class _ToolbarAction extends StatelessWidget {
  const _ToolbarAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.tone,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? tone;

  /// 切换类按钮的选中态：用强调色描边与柔和底色。
  final bool active;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final enabled = onPressed != null;
    final fg = enabled
        ? (tone ?? (active ? mc.accent : mc.inkSecondary))
        : mc.inkMuted;
    final bg = !enabled
        ? mc.surfaceRecessed
        : active
        ? mc.accentSoft
        : mc.surface;
    final hoverBg = tone == null
        ? mc.surfaceHover
        : Color.alphaBlend(tone!.withValues(alpha: 0.1), mc.surface);
    final borderColor = active
        ? mc.accent.withValues(alpha: 0.5)
        : mc.border;

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        hoverColor: enabled ? hoverBg : Colors.transparent,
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
