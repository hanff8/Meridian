import 'package:flutter/material.dart';

import '../../core/models/telemetry_snapshot.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_glass.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import '../widgets/dynamic_rule_dialog.dart';
import '../widgets/meridian_components.dart';
import 'connections/connection_detail_dialog.dart';
import 'connections/connection_facet_sidebar.dart';
import 'connections/connection_models.dart';
import 'connections/connection_table.dart';

/// 兼容导出：供测试与外部调用方从连接目标字符串提取主机名。
String destinationHost(String destination) =>
    extractConnectionHost(destination);

/// 宽屏双栏 Master-Detail 断点：左侧显示「按客户端 / 按主机名」分组侧栏。
const double _kSidebarBreakpoint = 960;

/// 实时连接监控页（参考 macOS Surge / Loon 风格 + Material 3 规范）。
///
/// 桌面宽屏采用「左侧分组筛选栏 + 右侧高密度斑马纹表格」双栏布局；
/// 窄屏/移动端将分组筛选收敛进底部弹出面板，表格切换为紧凑 M3 卡片列表。
class ConnectionsScreen extends StatefulWidget {
  const ConnectionsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<ConnectionsScreen> createState() => _ConnectionsScreenState();
}

class _ConnectionsScreenState extends State<ConnectionsScreen> {
  String _query = '';
  String _networkFilter = 'ALL';
  String _policyFilter = 'ALL';

  ConnectionViewMode _viewMode = ConnectionViewMode.active;
  ConnectionFacetMode _facetMode = ConnectionFacetMode.client;
  String _selectedFacetKey = '';

  // 默认按「时间」倒序：最新建立的请求排在最前。
  ConnSortColumn _sortColumn = ConnSortColumn.time;
  bool _sortAsc = false;

  bool _paused = false;
  bool _keepClosed = false;

  /// 暂停刷新时冻结的快照：让用户细看瞬时连接而列表不跳动。
  List<ActiveConnection>? _pausedSnapshot;
  Map<String, ActiveConnection>? _pausedClosed;

  /// 「保留已关闭 / 最近的请求」：记录上一轮仍存在、这一轮已消失的连接。
  final Map<String, ActiveConnection> _lastSeen = {};
  final Map<String, ActiveConnection> _closed = {};

  /// 离屏与缓存控制：避免切走或暂停时仍执行 O(N log N) 重排与规则解析。
  bool _tickerEnabled = true;
  int _dataRevision = 0;
  int _pausedRevision = 0;
  int _closedVersion = 0;

  // 第一级缓存：解析后的全量条目与分组统计（仅数据/关闭列表变化时重算）。
  int _cacheBaseRevision = -1;
  int _cacheBaseClosedVersion = -1;
  bool _cacheBaseKeepClosed = false;
  bool _cacheBasePaused = false;
  List<ConnSortEntry> _cachedAllEntries = const [];
  List<ConnectionFacetItem> _cachedClientFacets = const [];
  List<ConnectionFacetItem> _cachedHostFacets = const [];

  // 第二级缓存：筛选与排序后的最终展示列表。
  int _cacheFilterRevision = -1;
  int _cacheFilterClosedVersion = -1;
  String _cacheQuery = '';
  String _cacheNetworkFilter = 'ALL';
  String _cachePolicyFilter = 'ALL';
  ConnectionFacetMode _cacheFacetMode = ConnectionFacetMode.client;
  String _cacheSelectedFacetKey = '';
  ConnSortColumn _cacheSortColumn = ConnSortColumn.time;
  bool _cacheSortAsc = false;
  bool _cacheFilterKeepClosed = false;
  bool _cacheFilterPaused = false;
  List<ConnSortEntry> _cachedFiltered = const [];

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
      _cacheBaseRevision = -1;
      _cacheFilterRevision = -1;
    }
  }

  @override
  void dispose() {
    widget.controller.telemetry.removeListener(_onTelemetryChanged);
    super.dispose();
  }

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

  void _setViewMode(ConnectionViewMode mode) {
    if (_viewMode == mode) return;
    final wantClosed = mode == ConnectionViewMode.recent;
    setState(() {
      _viewMode = mode;
      if (_keepClosed != wantClosed) {
        _applyKeepClosed(wantClosed);
      }
    });
  }

  void _toggleKeepClosed() {
    setState(() {
      final next = !_keepClosed;
      _applyKeepClosed(next);
      _viewMode = next
          ? ConnectionViewMode.recent
          : ConnectionViewMode.active;
    });
  }

  void _applyKeepClosed(bool enabled) {
    _keepClosed = enabled;
    _closed.clear();
    _closedVersion++;
    _lastSeen
      ..clear()
      ..addEntries(
        widget.controller.connections.map((c) => MapEntry(c.id, c)),
      );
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

  void _toggleSort(ConnSortColumn column) {
    setState(() {
      if (_sortColumn == column) {
        _sortAsc = !_sortAsc;
      } else {
        _sortColumn = column;
        const textColumns = {
          ConnSortColumn.process,
          ConnSortColumn.destination,
          ConnSortColumn.rule,
          ConnSortColumn.chain,
          ConnSortColumn.network,
        };
        _sortAsc = textColumns.contains(column);
      }
    });
  }

  int _compareEntries(ConnSortEntry a, ConnSortEntry b) {
    final ia = a.view.item;
    final ib = b.view.item;
    final int r = switch (_sortColumn) {
      ConnSortColumn.time => ia.startTime.compareTo(ib.startTime),
      ConnSortColumn.age => ia.startTime.compareTo(ib.startTime),
      ConnSortColumn.process => a.processLower.compareTo(b.processLower),
      ConnSortColumn.destination => a.destinationLower.compareTo(
        b.destinationLower,
      ),
      ConnSortColumn.rule => a.ruleLower.compareTo(b.ruleLower),
      ConnSortColumn.chain => a.chainLower.compareTo(b.chainLower),
      ConnSortColumn.upload => ia.uploadBytes.compareTo(ib.uploadBytes),
      ConnSortColumn.download => ia.downloadBytes.compareTo(ib.downloadBytes),
      ConnSortColumn.network => a.networkLower.compareTo(b.networkLower),
    };
    if (r != 0) return _sortAsc ? r : -r;
    return ia.id.compareTo(ib.id);
  }

  bool _matchesPolicy(ConnectionPolicyKind kind) {
    return switch (_policyFilter) {
      'BLOCK' => kind == ConnectionPolicyKind.block,
      'DIRECT' => kind == ConnectionPolicyKind.direct,
      'PROXY' => kind == ConnectionPolicyKind.proxy,
      _ => true,
    };
  }

  bool _matchesFacet(ConnSortEntry entry) {
    if (_selectedFacetKey.isEmpty) return true;
    final isClient = _facetMode == ConnectionFacetMode.client;
    final raw = isClient ? entry.processKey : entry.host.trim().toLowerCase();
    if (_selectedFacetKey == kUnknownConnectionFacetKey) {
      return raw.isEmpty;
    }
    return raw == _selectedFacetKey;
  }

  void _ensureCaches(AppController ctrl) {
    final effectiveRevision = _paused ? _pausedRevision : _dataRevision;
    final needBase =
        effectiveRevision != _cacheBaseRevision ||
        _closedVersion != _cacheBaseClosedVersion ||
        _keepClosed != _cacheBaseKeepClosed ||
        _paused != _cacheBasePaused;

    if (needBase) {
      final base = _paused
          ? (_pausedSnapshot ?? const <ActiveConnection>[])
          : ctrl.connections;
      final closedMap = _paused
          ? (_pausedClosed ?? const <String, ActiveConnection>{})
          : _closed;

      final parsed = <ConnSortEntry>[
        for (final conn in base) ConnSortEntry.fromView(ConnView(conn)),
        if (_keepClosed)
          for (final conn in closedMap.values)
            ConnSortEntry.fromView(ConnView(conn, closed: true)),
      ];

      _cachedAllEntries = parsed;
      _cachedClientFacets = buildConnectionFacets(
        parsed,
        ConnectionFacetMode.client,
      );
      _cachedHostFacets = buildConnectionFacets(
        parsed,
        ConnectionFacetMode.host,
      );
      _cacheBaseRevision = effectiveRevision;
      _cacheBaseClosedVersion = _closedVersion;
      _cacheBaseKeepClosed = _keepClosed;
      _cacheBasePaused = _paused;
      // 底层数据已更新，强制刷新过滤排序结果。
      _cacheFilterRevision = -1;
    }

    final q = _query.trim().toLowerCase();
    final needFilter =
        effectiveRevision != _cacheFilterRevision ||
        _closedVersion != _cacheFilterClosedVersion ||
        q != _cacheQuery ||
        _networkFilter != _cacheNetworkFilter ||
        _policyFilter != _cachePolicyFilter ||
        _facetMode != _cacheFacetMode ||
        _selectedFacetKey != _cacheSelectedFacetKey ||
        _sortColumn != _cacheSortColumn ||
        _sortAsc != _cacheSortAsc ||
        _keepClosed != _cacheFilterKeepClosed ||
        _paused != _cacheFilterPaused;

    if (needFilter) {
      final result = <ConnSortEntry>[];
      for (final entry in _cachedAllEntries) {
        final item = entry.view.item;
        if (_networkFilter != 'ALL' && item.network != _networkFilter) {
          continue;
        }
        if (!_matchesPolicy(entry.policyKind)) continue;
        if (!_matchesFacet(entry)) continue;
        if (q.isNotEmpty &&
            !entry.destinationLower.contains(q) &&
            !entry.processLower.contains(q) &&
            !entry.ruleLower.contains(q) &&
            !entry.chainLower.contains(q)) {
          continue;
        }
        result.add(entry);
      }
      result.sort(_compareEntries);

      _cachedFiltered = result;
      _cacheFilterRevision = effectiveRevision;
      _cacheFilterClosedVersion = _closedVersion;
      _cacheQuery = q;
      _cacheNetworkFilter = _networkFilter;
      _cachePolicyFilter = _policyFilter;
      _cacheFacetMode = _facetMode;
      _cacheSelectedFacetKey = _selectedFacetKey;
      _cacheSortColumn = _sortColumn;
      _cacheSortAsc = _sortAsc;
      _cacheFilterKeepClosed = _keepClosed;
      _cacheFilterPaused = _paused;
    }
  }

  List<ConnectionFacetItem> _facetsFor(ConnectionFacetMode mode) =>
      mode == ConnectionFacetMode.client
      ? _cachedClientFacets
      : _cachedHostFacets;

  void _openFacetSheet() {
    showConnectionFacetSheet(
      context: context,
      facetMode: _facetMode,
      facets: _facetsFor(_facetMode),
      selectedKey: _selectedFacetKey,
      facetsForMode: _facetsFor,
      onFacetModeChanged: (mode) {
        if (_facetMode == mode) return;
        setState(() {
          _facetMode = mode;
          _selectedFacetKey = '';
        });
      },
      onSelectKey: (key) => setState(() => _selectedFacetKey = key),
    );
  }

  void _openConnectionDetail(ActiveConnection item) {
    final isClosed = _keepClosed && _closed.containsKey(item.id);
    showConnectionDetailDialog(
      context: context,
      controller: widget.controller,
      item: item,
      ageFormatter: formatConnectionAge,
      closed: isClosed,
    );
  }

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

  @override
  Widget build(BuildContext context) {
    final tickerEnabled = TickerMode.of(context);
    _tickerEnabled = tickerEnabled;
    if (!tickerEnabled) {
      return _lastBuiltContent ?? const SizedBox.shrink();
    }

    final ctrl = widget.controller;
    _ensureCaches(ctrl);

    final filtered = _cachedFiltered;
    final totalCount = _cachedAllEntries.length;
    final activeFacets = _facetsFor(_facetMode);
    final selectedFacetLabel = _selectedFacetKey.isEmpty
        ? null
        : activeFacets
              .where((item) => item.key == _selectedFacetKey)
              .map((item) => item.label)
              .firstOrNull;

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final surfaceBorderColor = isGlass
        ? Colors.white.withValues(alpha: isDark ? 0.14 : 0.56)
        : colorScheme.outlineVariant.withValues(alpha: 0.78);
    final toolbarBg = isGlass
        ? colorScheme.surfaceContainerLow.withValues(alpha: isDark ? 0.46 : 0.66)
        : Colors.transparent;
    final tableBg = isGlass
        ? colorScheme.surfaceContainerLowest.withValues(
            alpha: isDark ? 0.42 : 0.62,
          )
        : colorScheme.surfaceContainerLowest;
    final innerDividerColor = isGlass
        ? (isDark
              ? Colors.white.withValues(alpha: 0.1)
              : colorScheme.outlineVariant.withValues(alpha: 0.55))
        : colorScheme.outlineVariant.withValues(alpha: 0.72);

    final content = LayoutBuilder(
      builder: (context, constraints) {
        final showSidebar =
            ctrl.isConnected && constraints.maxWidth >= _kSidebarBreakpoint;
        final compact = constraints.maxWidth < 640;

        final mainWorkspace = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(
              color: toolbarBg,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  compact ? 12 : 16,
                  compact ? 12 : 14,
                  compact ? 12 : 16,
                  10,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _ConnectionsTopBar(
                      viewMode: _viewMode,
                      onViewModeChanged: _setViewMode,
                      totalCount: totalCount,
                      filteredCount: filtered.length,
                      connected: ctrl.isConnected,
                      paused: _paused,
                      keepClosed: _keepClosed,
                      hasConnections: ctrl.connections.isNotEmpty,
                      onTogglePaused: _togglePaused,
                      onToggleKeepClosed: _toggleKeepClosed,
                      onQuickRule: _openQuickDynamicRule,
                      onCloseAll: ctrl.closeAllConnections,
                    ),
                    const SizedBox(height: 10),
                    _ConnectionsFilterStrip(
                      query: _query,
                      onQueryChanged: (v) => setState(() => _query = v),
                      networkFilter: _networkFilter,
                      onNetworkChanged: (v) =>
                          setState(() => _networkFilter = v),
                      policyFilter: _policyFilter,
                      onPolicyChanged: (v) => setState(() => _policyFilter = v),
                      showFacetButton: ctrl.isConnected && !showSidebar,
                      facetMode: _facetMode,
                      selectedFacetLabel: selectedFacetLabel,
                      onOpenFacetSheet: _openFacetSheet,
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: innerDividerColor),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(color: tableBg),
                child: AnimatedSwitcher(
                  duration: MeridianMotion.duration(
                    context,
                    MeridianMotion.short2,
                  ),
                  switchInCurve: MeridianMotion.standardDecelerate,
                  switchOutCurve: MeridianMotion.standard,
                  child: !ctrl.isConnected
                      ? const MeridianEmptyState(
                          key: ValueKey<String>('conn-disconnected'),
                          icon: Icons.swap_vert_rounded,
                          title: '当前未连接代理',
                          subtitle: '启动代理隧道后，可在此实时观测活跃 TCP/UDP 会话与出站链路',
                        )
                      : filtered.isEmpty
                      ? const MeridianEmptyState(
                          key: ValueKey<String>('conn-empty'),
                          icon: Icons.link_off_rounded,
                          title: '当前暂无活动连接',
                          subtitle: '网络请求发出后，实时会话将显示在此处',
                        )
                      : ConnectionTable(
                          key: const ValueKey<String>('conn-table'),
                          entries: filtered,
                          sortColumn: _sortColumn,
                          sortAsc: _sortAsc,
                          onSort: _toggleSort,
                          ageFormatter: formatConnectionAge,
                          onClose: ctrl.closeConnection,
                          onAddRule: _openDynamicRuleForConnection,
                          onDetail: _openConnectionDetail,
                        ),
                ),
              ),
            ),
          ],
        );

        if (!showSidebar) {
          return mainWorkspace;
        }

        final cardRadius = BorderRadius.circular(MeridianTheme.radiusCard);
        final cardBg = isGlass
            ? colorScheme.surfaceContainerLow.withValues(
                alpha: isDark ? 0.34 : 0.48,
              )
            : colorScheme.surfaceContainerLowest;

        return Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConnectionFacetSidebar(
                facetMode: _facetMode,
                facets: activeFacets,
                selectedKey: _selectedFacetKey,
                onFacetModeChanged: (mode) {
                  if (_facetMode == mode) return;
                  setState(() {
                    _facetMode = mode;
                    _selectedFacetKey = '';
                  });
                },
                onSelectKey: (key) => setState(() => _selectedFacetKey = key),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ClipRRect(
                  borderRadius: cardRadius,
                  child: Container(
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: cardRadius,
                    ),
                    foregroundDecoration: BoxDecoration(
                      borderRadius: cardRadius,
                      border: Border.all(
                        color: surfaceBorderColor,
                        width: 1,
                      ),
                    ),
                    child: mainWorkspace,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );

    _lastBuiltContent = content;
    return content;
  }
}

class _ConnectionsTopBar extends StatelessWidget {
  const _ConnectionsTopBar({
    required this.viewMode,
    required this.onViewModeChanged,
    required this.totalCount,
    required this.filteredCount,
    required this.connected,
    required this.paused,
    required this.keepClosed,
    required this.hasConnections,
    required this.onTogglePaused,
    required this.onToggleKeepClosed,
    required this.onQuickRule,
    required this.onCloseAll,
  });

  final ConnectionViewMode viewMode;
  final ValueChanged<ConnectionViewMode> onViewModeChanged;
  final int totalCount;
  final int filteredCount;
  final bool connected;
  final bool paused;
  final bool keepClosed;
  final bool hasConnections;
  final VoidCallback onTogglePaused;
  final VoidCallback onToggleKeepClosed;
  final VoidCallback onQuickRule;
  final VoidCallback onCloseAll;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final cs = Theme.of(context).colorScheme;
    final countText = filteredCount == totalCount
        ? '$totalCount 个连接'
        : '$filteredCount / $totalCount';

    return Wrap(
      spacing: 10,
      runSpacing: 8,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _ViewModeSegmented(
              selected: viewMode,
              onChanged: onViewModeChanged,
            ),
            MeridianPill(
              text: countText,
              fg: cs.onSurfaceVariant,
              bg: cs.surfaceContainerHigh,
              mono: true,
            ),
          ],
        ),
        if (connected)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _TopActionButton(
                icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                label: paused ? '继续刷新' : '暂停刷新',
                active: paused,
                onPressed: onTogglePaused,
              ),
              _TopActionButton(
                icon: Icons.history_rounded,
                label: '保留已关闭',
                active: keepClosed,
                onPressed: onToggleKeepClosed,
              ),
              _TopActionButton(
                icon: Icons.add_moderator_outlined,
                label: '快速规则',
                onPressed: onQuickRule,
              ),
              _TopActionButton(
                icon: Icons.close_fullscreen_rounded,
                label: '断开全部',
                danger: true,
                onPressed: hasConnections ? onCloseAll : null,
                tooltip: '断开所有活跃连接',
                iconColor: hasConnections ? mc.danger : mc.inkMuted,
              ),
            ],
          ),
      ],
    );
  }
}

class _ViewModeSegmented extends StatelessWidget {
  const _ViewModeSegmented({required this.selected, required this.onChanged});

  final ConnectionViewMode selected;
  final ValueChanged<ConnectionViewMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final duration = MeridianMotion.duration(context, MeridianMotion.short2);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isGlass
            ? cs.surfaceContainerHigh.withValues(alpha: isDark ? 0.45 : 0.65)
            : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(MeridianTheme.radiusControl),
        border: Border.all(
          color: isGlass
              ? Colors.white.withValues(alpha: isDark ? 0.12 : 0.5)
              : cs.outlineVariant,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final mode in ConnectionViewMode.values)
              _ViewModeItem(
                label: mode.label,
                selected: mode == selected,
                duration: duration,
                onTap: () => onChanged(mode),
              ),
          ],
        ),
      ),
    );
  }
}

class _ViewModeItem extends StatelessWidget {
  const _ViewModeItem({
    required this.label,
    required this.selected,
    required this.duration,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final itemRadius = BorderRadius.circular(MeridianTheme.radiusBadge);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: itemRadius,
        onTap: onTap,
        child: AnimatedContainer(
          duration: duration,
          curve: MeridianMotion.standard,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? cs.surface : Colors.transparent,
            borderRadius: itemRadius,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? cs.onSurface : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _TopActionButton extends StatelessWidget {
  const _TopActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.active = false,
    this.danger = false,
    this.tooltip,
    this.iconColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool active;
  final bool danger;
  final String? tooltip;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final mc = context.mc;
    final enabled = onPressed != null;
    final fg = !enabled
        ? mc.inkMuted
        : danger
        ? mc.danger
        : active
        ? cs.onSecondaryContainer
        : cs.onSurfaceVariant;
    final bg = active
        ? cs.secondaryContainer
        : danger && enabled
        ? mc.dangerSoft
        : (isGlass
              ? cs.surfaceContainerLow.withValues(alpha: isDark ? 0.45 : 0.68)
              : cs.surfaceContainerLow);
    final border = active
        ? cs.primary.withValues(alpha: 0.35)
        : danger && enabled
        ? mc.danger.withValues(alpha: 0.25)
        : (isGlass
              ? Colors.white.withValues(alpha: isDark ? 0.14 : 0.5)
              : cs.outlineVariant);

    final button = Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MeridianTheme.radiusControl),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: iconColor ?? fg),
              const SizedBox(width: 5),
              Text(
                label,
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

    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

class _ConnectionsFilterStrip extends StatelessWidget {
  const _ConnectionsFilterStrip({
    required this.query,
    required this.onQueryChanged,
    required this.networkFilter,
    required this.onNetworkChanged,
    required this.policyFilter,
    required this.onPolicyChanged,
    required this.showFacetButton,
    required this.facetMode,
    required this.selectedFacetLabel,
    required this.onOpenFacetSheet,
  });

  final String query;
  final ValueChanged<String> onQueryChanged;
  final String networkFilter;
  final ValueChanged<String> onNetworkChanged;
  final String policyFilter;
  final ValueChanged<String> onPolicyChanged;
  final bool showFacetButton;
  final ConnectionFacetMode facetMode;
  final String? selectedFacetLabel;
  final VoidCallback onOpenFacetSheet;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final controlBorder = isGlass
        ? Colors.white.withValues(alpha: isDark ? 0.14 : 0.5)
        : cs.outlineVariant;
    final controlFill = isGlass
        ? cs.surfaceContainerLow.withValues(alpha: isDark ? 0.46 : 0.68)
        : cs.surfaceContainerLow;
    final controlRadius = BorderRadius.circular(MeridianTheme.radiusControl);

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (showFacetButton)
          ActionChip(
            avatar: Icon(
              facetMode == ConnectionFacetMode.client
                  ? Icons.apps_rounded
                  : Icons.language_rounded,
              size: 16,
              color: selectedFacetLabel != null
                  ? cs.onSecondaryContainer
                  : cs.onSurfaceVariant,
            ),
            label: Text(
              selectedFacetLabel ?? facetMode.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            backgroundColor: selectedFacetLabel != null
                ? cs.secondaryContainer
                : controlFill,
            side: BorderSide(color: controlBorder),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(MeridianTheme.radiusBadge),
            ),
            visualDensity: VisualDensity.compact,
            onPressed: onOpenFacetSheet,
          ),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 160, maxWidth: 260),
          child: SizedBox(
            height: 34,
            child: TextField(
              onChanged: onQueryChanged,
              style: TextStyle(fontSize: 12.5, color: cs.onSurface),
              decoration: InputDecoration(
                hintText: '搜索目标、进程、规则或策略',
                hintStyle: TextStyle(
                  fontSize: 12,
                  color: cs.onSurfaceVariant,
                ),
                prefixIcon: Icon(
                  Icons.search_rounded,
                  size: 17,
                  color: cs.onSurfaceVariant,
                ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 32,
                  minHeight: 32,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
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
          ),
        ),
        MeridianFilterChip(
          label: '全部协议',
          selected: networkFilter == 'ALL',
          onSelected: () => onNetworkChanged('ALL'),
        ),
        MeridianFilterChip(
          label: 'TCP',
          selected: networkFilter == 'TCP',
          onSelected: () => onNetworkChanged('TCP'),
        ),
        MeridianFilterChip(
          label: 'UDP',
          selected: networkFilter == 'UDP',
          onSelected: () => onNetworkChanged('UDP'),
        ),
        SizedBox(
          height: 18,
          child: VerticalDivider(
            width: 8,
            thickness: 1,
            color: cs.outlineVariant,
          ),
        ),
        MeridianFilterChip(
          label: '全部',
          selected: policyFilter == 'ALL',
          onSelected: () => onPolicyChanged('ALL'),
        ),
        MeridianFilterChip(
          label: 'Proxy',
          selected: policyFilter == 'PROXY',
          onSelected: () => onPolicyChanged('PROXY'),
        ),
        MeridianFilterChip(
          label: 'Direct',
          selected: policyFilter == 'DIRECT',
          onSelected: () => onPolicyChanged('DIRECT'),
        ),
        MeridianFilterChip(
          label: 'Block',
          selected: policyFilter == 'BLOCK',
          onSelected: () => onPolicyChanged('BLOCK'),
        ),
      ],
    );
  }
}
