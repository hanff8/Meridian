import 'package:flutter/foundation.dart';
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
import 'dns_query_screen.dart';

/// 兼容导出：供测试与外部调用方从连接目标字符串提取主机名。
String destinationHost(String destination) =>
    extractConnectionHost(destination);

/// 宽屏双栏 Master-Detail 断点：左侧显示「按客户端 / 按主机名」分组侧栏。
const double _kSidebarBreakpoint = 960;

/// 统一「请求」监控页：顶部一级页签切换「连接 / DNS 查询」。
///
/// 连接视图支持「活动连接 / 已关闭连接」子页签，关闭历史始终由
/// `TelemetryNotifier.closedConnections` 持久化于会话内存，断开后仍可回溯。
class ConnectionsScreen extends StatefulWidget {
  const ConnectionsScreen({
    super.key,
    required this.controller,
    this.initialTab = RequestsPrimaryTab.connections,
    this.tabSelector,
  });

  final AppController controller;
  final RequestsPrimaryTab initialTab;
  final ValueListenable<RequestsPrimaryTab>? tabSelector;

  @override
  State<ConnectionsScreen> createState() => _ConnectionsScreenState();
}

class _ConnectionsScreenState extends State<ConnectionsScreen> {
  late RequestsPrimaryTab _primaryTab;

  final TextEditingController _searchCtrl = TextEditingController();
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

  /// 暂停刷新时冻结的快照：让用户细看瞬时连接而列表不跳动。
  List<ActiveConnection>? _pausedSnapshot;
  List<ActiveConnection>? _pausedClosedSnapshot;

  /// 离屏与缓存控制：避免切走或暂停时仍执行 O(N log N) 重排与规则解析。
  bool _tickerEnabled = true;
  bool _subscribed = false;
  late Listenable _connListenable;
  int _pausedConnRevision = 0;
  int _pausedClosedRevision = 0;

  // 第一级缓存：解析后的全量条目与分组统计（仅连接/已关闭修订号或视图/暂停状态变化时重算）。
  int _cacheBaseConnRevision = -1;
  int _cacheBaseClosedRevision = -1;
  ConnectionViewMode _cacheBaseViewMode = ConnectionViewMode.active;
  bool _cacheBasePaused = false;
  List<ConnSortEntry> _cachedAllEntries = const [];
  List<ConnectionFacetItem> _cachedClientFacets = const [];
  List<ConnectionFacetItem> _cachedHostFacets = const [];

  // 第二级缓存：筛选与排序后的最终展示列表。
  int _cacheFilterConnRevision = -1;
  int _cacheFilterClosedRevision = -1;
  String _cacheQuery = '';
  String _cacheNetworkFilter = 'ALL';
  String _cachePolicyFilter = 'ALL';
  ConnectionFacetMode _cacheFacetMode = ConnectionFacetMode.client;
  String _cacheSelectedFacetKey = '';
  ConnSortColumn _cacheSortColumn = ConnSortColumn.time;
  bool _cacheSortAsc = false;
  ConnectionViewMode _cacheFilterViewMode = ConnectionViewMode.active;
  bool _cacheFilterPaused = false;
  List<ConnSortEntry> _cachedFiltered = const [];

  Widget? _lastBuiltContent;

  Listenable _createConnListenable(AppController ctrl) => Listenable.merge([
    ctrl.telemetry.connectionsRevisionListenable,
    ctrl.telemetry.closedConnectionsRevisionListenable,
  ]);

  void _subscribe() {
    if (_subscribed) return;
    _connListenable.addListener(_onConnectionsChanged);
    _subscribed = true;
  }

  void _unsubscribe() {
    if (!_subscribed) return;
    _connListenable.removeListener(_onConnectionsChanged);
    _subscribed = false;
  }

  @override
  void initState() {
    super.initState();
    _primaryTab = widget.tabSelector?.value ?? widget.initialTab;
    _connListenable = _createConnListenable(widget.controller);
    widget.tabSelector?.addListener(_onTabSelectorChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tickerEnabled = TickerMode.of(context);
    _tickerEnabled = tickerEnabled;
    if (tickerEnabled) {
      if (!_subscribed) {
        _subscribe();
      }
    } else {
      _unsubscribe();
    }
  }

  @override
  void didUpdateWidget(covariant ConnectionsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabSelector != widget.tabSelector) {
      oldWidget.tabSelector?.removeListener(_onTabSelectorChanged);
      widget.tabSelector?.addListener(_onTabSelectorChanged);
      if (widget.tabSelector != null) {
        _primaryTab = widget.tabSelector!.value;
      }
    }
    if (oldWidget.controller != widget.controller) {
      final wasSubscribed = _subscribed;
      _unsubscribe();
      _connListenable = _createConnListenable(widget.controller);
      if (wasSubscribed) {
        _subscribe();
      }
      _paused = false;
      _pausedSnapshot = null;
      _pausedClosedSnapshot = null;
      _cacheBaseConnRevision = -1;
      _cacheBaseClosedRevision = -1;
      _cacheFilterConnRevision = -1;
      _cacheFilterClosedRevision = -1;
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    widget.tabSelector?.removeListener(_onTabSelectorChanged);
    _unsubscribe();
    super.dispose();
  }

  void _resetFilters() {
    _searchCtrl.clear();
    setState(() {
      _query = '';
      _networkFilter = 'ALL';
      _policyFilter = 'ALL';
      _selectedFacetKey = '';
    });
  }

  void _onTabSelectorChanged() {
    final next = widget.tabSelector?.value;
    if (next == null || next == _primaryTab || !mounted) return;
    setState(() => _primaryTab = next);
  }

  void _onConnectionsChanged() {
    if (!mounted || !_subscribed || !_tickerEnabled) return;
    if (_paused && _primaryTab == RequestsPrimaryTab.connections) return;
    setState(() {});
  }

  void _setPrimaryTab(RequestsPrimaryTab tab) {
    if (_primaryTab == tab) return;
    setState(() => _primaryTab = tab);
  }

  void _setViewMode(ConnectionViewMode mode) {
    if (_viewMode == mode) return;
    setState(() {
      _viewMode = mode;
      _selectedFacetKey = '';
    });
  }

  void _togglePaused() {
    setState(() {
      _paused = !_paused;
      if (_paused) {
        _pausedSnapshot = List<ActiveConnection>.of(
          widget.controller.connections,
        );
        _pausedClosedSnapshot = List<ActiveConnection>.of(
          widget.controller.telemetry.closedConnections,
        );
        _pausedConnRevision = widget.controller.telemetry.connectionsRevision;
        _pausedClosedRevision =
            widget.controller.telemetry.closedConnectionsRevision;
      } else {
        _pausedSnapshot = null;
        _pausedClosedSnapshot = null;
      }
    });
  }

  void _clearClosedHistory() {
    widget.controller.telemetry.clearClosedConnections();
    if (_paused) {
      setState(() {
        _pausedClosedSnapshot = const [];
        _cacheBaseClosedRevision = -1;
        _cacheFilterClosedRevision = -1;
      });
    }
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
    final connRevision = _paused
        ? _pausedConnRevision
        : ctrl.telemetry.connectionsRevision;
    final closedRevision = _paused
        ? _pausedClosedRevision
        : ctrl.telemetry.closedConnectionsRevision;
    final needBase =
        connRevision != _cacheBaseConnRevision ||
        closedRevision != _cacheBaseClosedRevision ||
        _viewMode != _cacheBaseViewMode ||
        _paused != _cacheBasePaused;

    if (needBase) {
      final isClosedMode = _viewMode == ConnectionViewMode.closed;
      final source = isClosedMode
          ? (_paused
                ? (_pausedClosedSnapshot ?? const <ActiveConnection>[])
                : ctrl.telemetry.closedConnections)
          : (_paused
                ? (_pausedSnapshot ?? const <ActiveConnection>[])
                : ctrl.connections);

      final parsed = <ConnSortEntry>[
        for (final conn in source)
          ConnSortEntry.fromView(ConnView(conn, closed: isClosedMode)),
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
      _cacheBaseConnRevision = connRevision;
      _cacheBaseClosedRevision = closedRevision;
      _cacheBaseViewMode = _viewMode;
      _cacheBasePaused = _paused;
      _cacheFilterConnRevision = -1;
      _cacheFilterClosedRevision = -1;
    }

    final q = _query.trim().toLowerCase();
    final needFilter =
        connRevision != _cacheFilterConnRevision ||
        closedRevision != _cacheFilterClosedRevision ||
        q != _cacheQuery ||
        _networkFilter != _cacheNetworkFilter ||
        _policyFilter != _cachePolicyFilter ||
        _facetMode != _cacheFacetMode ||
        _selectedFacetKey != _cacheSelectedFacetKey ||
        _sortColumn != _cacheSortColumn ||
        _sortAsc != _cacheSortAsc ||
        _viewMode != _cacheFilterViewMode ||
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
      _cacheFilterConnRevision = connRevision;
      _cacheFilterClosedRevision = closedRevision;
      _cacheQuery = q;
      _cacheNetworkFilter = _networkFilter;
      _cachePolicyFilter = _policyFilter;
      _cacheFacetMode = _facetMode;
      _cacheSelectedFacetKey = _selectedFacetKey;
      _cacheSortColumn = _sortColumn;
      _cacheSortAsc = _sortAsc;
      _cacheFilterViewMode = _viewMode;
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
    final isClosed = _viewMode == ConnectionViewMode.closed;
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

  Widget _buildConnectionsBody(BuildContext context, AppController ctrl) {
    _ensureCaches(ctrl);

    final filtered = _cachedFiltered;
    final totalCount = _cachedAllEntries.length;
    final closedList = _paused
        ? (_pausedClosedSnapshot ?? const <ActiveConnection>[])
        : ctrl.telemetry.closedConnections;
    final closedCount = closedList.length;
    final isClosedMode = _viewMode == ConnectionViewMode.closed;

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

    return LayoutBuilder(
      builder: (context, constraints) {
        final showSidebar = constraints.maxWidth >= _kSidebarBreakpoint;
        final compact = constraints.maxWidth < 640;

        final Widget stateChild;
        if (!isClosedMode && !ctrl.isConnected) {
          stateChild = MeridianEmptyState(
            key: const ValueKey<String>('conn-disconnected'),
            icon: Icons.swap_vert_rounded,
            title: '当前未连接代理',
            subtitle: '启动代理隧道后，可在此实时观测活跃 TCP/UDP 会话与出站链路',
            action: closedCount > 0
                ? OutlinedButton.icon(
                    key: const ValueKey<String>('conn-view-closed-history'),
                    onPressed: () => _setViewMode(ConnectionViewMode.closed),
                    icon: const Icon(Icons.history_rounded, size: 16),
                    label: Text('查看已关闭历史 ($closedCount)'),
                  )
                : null,
          );
        } else if (isClosedMode && closedCount == 0) {
          stateChild = const MeridianEmptyState(
            key: ValueKey<String>('conn-closed-empty'),
            icon: Icons.history_rounded,
            title: '暂无已关闭连接记录',
            subtitle: '连接关闭或代理停止后将自动归档',
          );
        } else if (filtered.isEmpty) {
          stateChild = MeridianEmptyState(
            key: const ValueKey<String>('conn-empty'),
            icon: isClosedMode
                ? Icons.search_off_rounded
                : Icons.link_off_rounded,
            title: isClosedMode ? '没有匹配的已关闭连接' : '当前暂无活动连接',
            subtitle: isClosedMode
                ? '调整协议、策略筛选或搜索关键字后重试'
                : '网络请求发出后将实时显示',
          );
        } else {
          stateChild = ConnectionTable(
            key: ValueKey<String>(
              isClosedMode ? 'conn-table-closed' : 'conn-table',
            ),
            entries: filtered,
            sortColumn: _sortColumn,
            sortAsc: _sortAsc,
            onSort: _toggleSort,
            ageFormatter: formatConnectionAge,
            onClose: ctrl.closeConnection,
            onAddRule: _openDynamicRuleForConnection,
            onDetail: _openConnectionDetail,
          );
        }

        final mainWorkspace = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(
              color: toolbarBg,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  compact ? 12 : 16,
                  compact ? 8 : 12,
                  compact ? 12 : 16,
                  8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _ConnectionsTopBar(
                      viewMode: _viewMode,
                      onViewModeChanged: _setViewMode,
                      totalCount: totalCount,
                      filteredCount: filtered.length,
                      closedCount: closedCount,
                      connected: ctrl.isConnected,
                      paused: _paused,
                      hasConnections: ctrl.connections.isNotEmpty,
                      onTogglePaused: _togglePaused,
                      onClearClosed: _clearClosedHistory,
                      onQuickRule: _openQuickDynamicRule,
                      onCloseAll: ctrl.closeAllConnections,
                    ),
                    const SizedBox(height: 8),
                    _ConnectionsFilterStrip(
                      searchController: _searchCtrl,
                      query: _query,
                      onQueryChanged: (v) => setState(() => _query = v),
                      networkFilter: _networkFilter,
                      onNetworkChanged: (v) =>
                          setState(() => _networkFilter = v),
                      policyFilter: _policyFilter,
                      onPolicyChanged: (v) => setState(() => _policyFilter = v),
                      showFacetButton: !showSidebar,
                      facetMode: _facetMode,
                      selectedFacetLabel: selectedFacetLabel,
                      onOpenFacetSheet: _openFacetSheet,
                      onResetFilters: _resetFilters,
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
                  child: stateChild,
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
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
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
  }

  @override
  Widget build(BuildContext context) {
    final tickerEnabled = TickerMode.of(context);
    _tickerEnabled = tickerEnabled;
    if (!tickerEnabled) {
      return _lastBuiltContent ?? const SizedBox.shrink();
    }

    final ctrl = widget.controller;
    final activeConnCount = ctrl.isConnected ? ctrl.connections.length : 0;
    final dnsCount = ctrl.telemetry.dnsRecords.length;
    final compact = MediaQuery.sizeOf(context).width < 640;

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(12, compact ? 8 : 12, 12, 8),
          child: _RequestsPrimaryTabBar(
            selected: _primaryTab,
            activeConnectionsCount: activeConnCount,
            dnsRecordsCount: dnsCount,
            onChanged: _setPrimaryTab,
          ),
        ),
        Expanded(
          child: _primaryTab == RequestsPrimaryTab.connections
              ? _buildConnectionsBody(context, ctrl)
              : DnsQueryScreen(controller: ctrl, embedded: true),
        ),
      ],
    );

    _lastBuiltContent = content;
    return content;
  }
}

class _RequestsPrimaryTabBar extends StatelessWidget {
  const _RequestsPrimaryTabBar({
    required this.selected,
    required this.activeConnectionsCount,
    required this.dnsRecordsCount,
    required this.onChanged,
  });

  final RequestsPrimaryTab selected;
  final int activeConnectionsCount;
  final int dnsRecordsCount;
  final ValueChanged<RequestsPrimaryTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final duration = MeridianMotion.duration(context, MeridianMotion.short2);

    return Align(
      alignment: Alignment.centerLeft,
      child: DecoratedBox(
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
          padding: const EdgeInsets.all(4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _PrimaryTabItem(
                key: const ValueKey<String>('requests-tab-connections'),
                icon: Icons.swap_vert_rounded,
                label: RequestsPrimaryTab.connections.label,
                count: activeConnectionsCount,
                selected: selected == RequestsPrimaryTab.connections,
                duration: duration,
                onTap: () => onChanged(RequestsPrimaryTab.connections),
              ),
              const SizedBox(width: 4),
              _PrimaryTabItem(
                key: const ValueKey<String>('requests-tab-dns'),
                icon: Icons.dns_rounded,
                label: RequestsPrimaryTab.dns.label,
                count: dnsRecordsCount,
                selected: selected == RequestsPrimaryTab.dns,
                duration: duration,
                onTap: () => onChanged(RequestsPrimaryTab.dns),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PrimaryTabItem extends StatelessWidget {
  const _PrimaryTabItem({
    super.key,
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.duration,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final int count;
  final bool selected;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(MeridianTheme.radiusBadge);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: AnimatedContainer(
          duration: duration,
          curve: MeridianMotion.standard,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? cs.surface : Colors.transparent,
            borderRadius: radius,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? cs.primary : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: selected
                      ? cs.primaryContainer
                      : cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$count',
                  style: MeridianTheme.mono(
                    size: 12,
                    weight: FontWeight.w700,
                    color: selected
                        ? cs.onPrimaryContainer
                        : cs.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConnectionsTopBar extends StatelessWidget {
  const _ConnectionsTopBar({
    required this.viewMode,
    required this.onViewModeChanged,
    required this.totalCount,
    required this.filteredCount,
    required this.closedCount,
    required this.connected,
    required this.paused,
    required this.hasConnections,
    required this.onTogglePaused,
    required this.onClearClosed,
    required this.onQuickRule,
    required this.onCloseAll,
  });

  final ConnectionViewMode viewMode;
  final ValueChanged<ConnectionViewMode> onViewModeChanged;
  final int totalCount;
  final int filteredCount;
  final int closedCount;
  final bool connected;
  final bool paused;
  final bool hasConnections;
  final VoidCallback onTogglePaused;
  final VoidCallback onClearClosed;
  final VoidCallback onQuickRule;
  final VoidCallback onCloseAll;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final cs = Theme.of(context).colorScheme;
    final countText = filteredCount == totalCount
        ? '$totalCount 个连接'
        : '$filteredCount / $totalCount';
    final isClosedMode = viewMode == ConnectionViewMode.closed;

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 32),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _ViewModeSegmented(
              selected: viewMode,
              closedCount: closedCount,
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
        if (isClosedMode)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _TopActionButton(
                key: const ValueKey<String>('conn-clear-closed'),
                icon: Icons.delete_sweep_rounded,
                label: '清空历史',
                onPressed: closedCount > 0 ? onClearClosed : null,
              ),
              if (connected)
                _TopActionButton(
                  icon: Icons.add_moderator_rounded,
                  label: '快速规则',
                  onPressed: onQuickRule,
                ),
            ],
          )
        else if (connected)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _TopActionButton(
                icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                label: paused ? '继续刷新' : '暂停刷新',
                active: paused,
                onPressed: onTogglePaused,
              ),
              _TopActionButton(
                icon: Icons.add_moderator_rounded,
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
      ),
    );
  }
}

class _ViewModeSegmented extends StatelessWidget {
  const _ViewModeSegmented({
    required this.selected,
    required this.closedCount,
    required this.onChanged,
  });

  final ConnectionViewMode selected;
  final int closedCount;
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
        padding: const EdgeInsets.all(4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ViewModeItem(
              key: const ValueKey<String>('conn-subtab-active'),
              label: ConnectionViewMode.active.label,
              selected: selected == ConnectionViewMode.active,
              duration: duration,
              onTap: () => onChanged(ConnectionViewMode.active),
            ),
            _ViewModeItem(
              key: const ValueKey<String>('conn-subtab-closed'),
              label: ConnectionViewMode.closed.label,
              badgeCount: closedCount > 0 ? closedCount : null,
              selected: selected == ConnectionViewMode.closed,
              duration: duration,
              onTap: () => onChanged(ConnectionViewMode.closed),
            ),
          ],
        ),
      ),
    );
  }
}

class _ViewModeItem extends StatelessWidget {
  const _ViewModeItem({
    super.key,
    required this.label,
    this.badgeCount,
    required this.selected,
    required this.duration,
    required this.onTap,
  });

  final String label;
  final int? badgeCount;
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
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? cs.surface : Colors.transparent,
            borderRadius: itemRadius,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
              if (badgeCount != null) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? cs.secondaryContainer
                        : cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$badgeCount',
                    style: MeridianTheme.mono(
                      size: 12,
                      weight: FontWeight.w700,
                      color: selected
                          ? cs.onSecondaryContainer
                          : cs.onSurfaceVariant,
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

class _TopActionButton extends StatelessWidget {
  const _TopActionButton({
    super.key,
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
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: iconColor ?? fg),
              const SizedBox(width: 4),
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
    required this.searchController,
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
    required this.onResetFilters,
  });

  final TextEditingController searchController;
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
    final controlBorder = isGlass
        ? Colors.white.withValues(alpha: isDark ? 0.14 : 0.5)
        : cs.outlineVariant;
    final controlFill = isGlass
        ? cs.surfaceContainerLow.withValues(alpha: isDark ? 0.46 : 0.68)
        : cs.surfaceContainerLow;
    final controlRadius = MeridianRadius.rSm;

    final activeFilterCount =
        (query.trim().isNotEmpty ? 1 : 0) +
        (networkFilter != 'ALL' ? 1 : 0) +
        (policyFilter != 'ALL' ? 1 : 0) +
        (selectedFacetLabel != null ? 1 : 0);
    final hasAnyFilter =
        query.isNotEmpty ||
        networkFilter != 'ALL' ||
        policyFilter != 'ALL' ||
        selectedFacetLabel != null;

    Widget buildSearch(double width) {
      return SizedBox(
        width: width,
        height: 32,
        child: TextField(
          controller: searchController,
          onChanged: onQueryChanged,
          style: TextStyle(fontSize: 12, color: cs.onSurface),
          cursorHeight: 14,
          decoration: InputDecoration(
            hintText: '搜索目标、进程、规则或策略',
            hintStyle: TextStyle(
              fontSize: 12,
              color: cs.onSurfaceVariant,
            ),
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 16,
              color: cs.onSurfaceVariant,
            ),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 32,
              minHeight: 32,
            ),
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    key: const ValueKey<String>('conn-search-clear'),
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
                      onQueryChanged('');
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
          final searchWidth = constraints.maxWidth >= 600
              ? 240.0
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
              if (showFacetButton)
                ActionChip(
                  avatar: Icon(
                    facetMode == ConnectionFacetMode.client
                        ? Icons.apps_rounded
                        : Icons.language_rounded,
                    size: 16,
                    color: selectedFacetLabel != null
                        ? cs.onPrimaryContainer
                        : cs.onSurfaceVariant,
                  ),
                  label: Text(
                    selectedFacetLabel ?? facetMode.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  backgroundColor: selectedFacetLabel != null
                      ? cs.primaryContainer
                      : controlFill,
                  side: BorderSide(
                    color: selectedFacetLabel != null
                        ? cs.primary.withValues(alpha: 0.42)
                        : controlBorder,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(
                      MeridianTheme.radiusBadge,
                    ),
                  ),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  onPressed: onOpenFacetSheet,
                ),
              _CompactFilterDropdown(
                dropdownKey: const ValueKey<String>(
                  'conn-filter-network-dropdown',
                ),
                value: networkFilter,
                items: const <(String, String)>[
                  ('ALL', '全部协议'),
                  ('TCP', 'TCP'),
                  ('UDP', 'UDP'),
                ],
                fillColor: controlFill,
                borderColor: controlBorder,
                onChanged: onNetworkChanged,
              ),
              _CompactFilterDropdown(
                dropdownKey: const ValueKey<String>(
                  'conn-filter-policy-dropdown',
                ),
                value: policyFilter,
                items: const <(String, String)>[
                  ('ALL', '全部策略'),
                  ('PROXY', 'Proxy'),
                  ('DIRECT', 'Direct'),
                  ('BLOCK', 'Block'),
                ],
                fillColor: controlFill,
                borderColor: controlBorder,
                onChanged: onPolicyChanged,
              ),
              if (activeFilterCount > 0)
                MeridianPill(
                  text: '筛选 $activeFilterCount 项',
                  fg: cs.onPrimaryContainer,
                  bg: cs.primaryContainer,
                  borderColor: cs.primary.withValues(alpha: 0.25),
                ),
              if (hasAnyFilter)
                _ConnFilterResetButton(onPressed: onResetFilters),
            ],
          );
        },
      ),
    );
  }
}

class _ConnFilterResetButton extends StatelessWidget {
  const _ConnFilterResetButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = MeridianRadius.rSm;
    return Material(
      key: const ValueKey<String>('conn-filter-reset'),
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

class _CompactFilterDropdown extends StatelessWidget {
  const _CompactFilterDropdown({
    required this.dropdownKey,
    required this.value,
    required this.items,
    required this.fillColor,
    required this.borderColor,
    required this.onChanged,
  });

  final Key dropdownKey;
  final String value;
  final List<(String, String)> items;
  final Color fillColor;
  final Color borderColor;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selectedActive = value != 'ALL';
    return Container(
      height: 32,
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: BoxDecoration(
        color: selectedActive ? cs.primaryContainer : fillColor,
        borderRadius: MeridianRadius.rSm,
        border: Border.all(
          color: selectedActive
              ? cs.primary.withValues(alpha: 0.42)
              : borderColor,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          key: dropdownKey,
          value: value,
          isDense: true,
          borderRadius: MeridianRadius.rSm,
          icon: Icon(
            Icons.expand_more_rounded,
            size: MeridianIconSize.sm,
            color: selectedActive
                ? cs.onPrimaryContainer
                : cs.onSurfaceVariant,
          ),
          style: TextStyle(
            fontSize: MeridianType.label,
            fontWeight: selectedActive ? FontWeight.w700 : FontWeight.w600,
            color: selectedActive
                ? cs.onPrimaryContainer
                : cs.onSurface,
          ),
          dropdownColor: cs.surfaceContainerHigh,
          items: [
            for (final item in items)
              DropdownMenuItem<String>(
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
