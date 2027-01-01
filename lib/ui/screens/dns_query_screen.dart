import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/models/dns_connection_record.dart';
import '../../core/models/dns_query_result.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_glass.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import '../widgets/active_listenable_builder.dart';
import '../widgets/dynamic_rule_dialog.dart';
import '../widgets/meridian_components.dart';
import '../widgets/meridian_dialog.dart';
import 'connections/connection_models.dart';

// 行内栅格常量：表头与数据行共用，保证各列纵向对齐轴一致。
const double _kColGap = 8;
const double _kRowInset = 8;
const double _kTimeWidth = 64;
const double _kTypeWidth = 58;
const double _kStatusWidth = 72;
const double _kServerWidth = 108;
const double _kSourceWidth = 88;
const double _kLatencyWidth = 60;
const double _kDnsRowExtent = 40.0;

/// 表格最小宽度。窄屏（360×800）靠横向滚动完整展示每一列，绝不合并字段。
const double _kTableMinWidth = 940;

/// 判断一个 IP 是否落在 sing-box FakeIP 网段。
///
/// - IPv4：RFC 2544 保留网段 `198.18.0.0/15`（`198.18.x.x` / `198.19.x.x`）
/// - IPv6：sing-box FakeIP 默认 `fc00::/18`（`fc00:0000::` – `fc00:3fff:...`）
///
/// 非 IP 文本（CNAME、TXT 等）一律返回 false，方便直接对 DNS answer 数据调用。
bool isFakeIp(String rawIp) {
  var ip = rawIp.trim().toLowerCase();
  if (ip.isEmpty) return false;
  // 去掉 IPv6 作用域后缀，如 fe80::1%eth0。
  final zoneIndex = ip.indexOf('%');
  if (zoneIndex >= 0) ip = ip.substring(0, zoneIndex);
  if (ip.startsWith('[') && ip.endsWith(']')) {
    ip = ip.substring(1, ip.length - 1);
  }

  if (ip.contains(':')) {
    final groups = ip.split(':');
    if (groups.isEmpty || groups.first != 'fc00') return false;
    // 第二组为空说明是 `fc00::...` 的压缩写法，按 0 处理。
    final second = groups.length > 1 && groups[1].isNotEmpty
        ? int.tryParse(groups[1], radix: 16)
        : 0;
    if (second == null) return false;
    return second >= 0 && second <= 0x3fff;
  }

  final parts = ip.split('.');
  if (parts.length != 4) return false;
  final octets = <int>[];
  for (final part in parts) {
    final value = int.tryParse(part);
    if (value == null || value < 0 || value > 255) return false;
    octets.add(value);
  }
  return octets[0] == 198 && (octets[1] == 18 || octets[1] == 19);
}

/// 最近查询历史的一项（域名 + 类型 + 状态 + 耗时）。
class DnsQueryHistoryEntry {
  const DnsQueryHistoryEntry({
    required this.domain,
    required this.recordType,
    required this.status,
    required this.elapsedMs,
  });

  final String domain;
  final String recordType;
  final String status;
  final int elapsedMs;
}

/// 手动解析弹窗的本地查询历史：去重、最多 10 条、最新在前。
class DnsQueryHistory {
  DnsQueryHistory({this.maxEntries = 10});

  final int maxEntries;
  final List<DnsQueryHistoryEntry> _entries = [];

  List<DnsQueryHistoryEntry> get entries =>
      List<DnsQueryHistoryEntry>.unmodifiable(_entries);

  void record(DnsQueryHistoryEntry entry) {
    final domain = entry.domain.trim();
    if (domain.isEmpty) return;
    _entries.removeWhere(
      (existing) =>
          existing.domain.toLowerCase() == domain.toLowerCase() &&
          existing.recordType.toUpperCase() ==
              entry.recordType.toUpperCase(),
    );
    _entries.insert(0, entry);
    if (_entries.length > maxEntries) {
      _entries.removeRange(maxEntries, _entries.length);
    }
  }

  void clear() => _entries.clear();
}

/// DNS 查询页。
///
/// 主体是 sing-box 运行期间产生的实时 DNS 解析 / DNS 连接列表：日志行由
/// [DnsLogParser] 解析、Clash API `/connections` 的 DNS 连接由
/// `TelemetryNotifier.syncDnsConnections` 并入，二者都归 `TelemetryNotifier`
/// 持有。本页只监听 `controller.telemetry`，不扩大 AppController 的通知范围。
///
/// 手动 `dig` 式查询保留为「手动解析」弹窗，继续复用
/// [AppController.runDnsQuery]，不再占用主视图。
class DnsQueryScreen extends StatefulWidget {
  const DnsQueryScreen({
    super.key,
    required this.controller,
    this.embedded = false,
  });

  final AppController controller;
  final bool embedded;

  @override
  State<DnsQueryScreen> createState() => _DnsQueryScreenState();
}

class _DnsQueryScreenState extends State<DnsQueryScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _horizontal = ScrollController();
  final DateFormat _timeFmt = DateFormat('HH:mm:ss');

  String _query = '';
  DnsViewMode? _userViewMode;
  String _statusFilter = 'ALL';
  String _typeFilter = 'ALL';
  String _serverFilter = 'ALL';
  _DnsSortColumn _sortColumn = _DnsSortColumn.time;
  bool _sortAsc = false;

  // 过滤排序结果缓存：按遥测修订号、子页签、筛选与排序状态失效。
  int _cacheDnsRevision = -1;
  DnsViewMode? _cacheMode;
  String? _cacheQuery;
  String? _cacheStatusFilter;
  String? _cacheTypeFilter;
  String? _cacheServerFilter;
  _DnsSortColumn? _cacheSortColumn;
  bool? _cacheSortAsc;
  List<DnsConnectionRecord> _cachedFiltered = const [];

  @override
  void dispose() {
    _searchCtrl.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  void _setViewMode(DnsViewMode mode) {
    setState(() {
      _userViewMode = mode;
      _statusFilter = 'ALL';
      _typeFilter = 'ALL';
      _serverFilter = 'ALL';
    });
  }

  void _resetFilters() {
    _searchCtrl.clear();
    setState(() {
      _query = '';
      _statusFilter = 'ALL';
      _typeFilter = 'ALL';
      _serverFilter = 'ALL';
    });
  }

  void _toggleSort(_DnsSortColumn column) {
    setState(() {
      if (_sortColumn == column) {
        _sortAsc = !_sortAsc;
      } else {
        _sortColumn = column;
        // 时间 / 耗时默认倒序（最新、最慢在前），文本列默认升序。
        const descending = {_DnsSortColumn.time, _DnsSortColumn.latency};
        _sortAsc = !descending.contains(column);
      }
    });
  }

  bool _matchesStatus(
    DnsConnectionRecord record,
    DnsViewMode mode,
    String statusFilter,
  ) {
    if (statusFilter == 'ALL') return true;
    if (mode == DnsViewMode.active) {
      return switch (statusFilter) {
        'ACTIVE' => record.status == DnsRecordStatus.active,
        'QUERYING' => record.status == DnsRecordStatus.querying,
        _ => true,
      };
    }
    return switch (statusFilter) {
      'RESOLVED' => record.status == DnsRecordStatus.resolved,
      'CACHED' => record.status == DnsRecordStatus.cached,
      'FAILED' => record.isFailure,
      _ => true,
    };
  }

  bool _matchesQuery(DnsConnectionRecord record, String query) {
    if (query.isEmpty) return true;
    final haystack = <String>[
      record.domain,
      record.queryType,
      record.status.label,
      record.answers.join(' '),
      record.server,
      record.rule,
      record.source,
      record.network,
    ].join(' ').toLowerCase();
    return haystack.contains(query);
  }

  int _compare(DnsConnectionRecord a, DnsConnectionRecord b) {
    final result = switch (_sortColumn) {
      _DnsSortColumn.time => a.timestamp.compareTo(b.timestamp),
      _DnsSortColumn.domain =>
        a.domain.toLowerCase().compareTo(b.domain.toLowerCase()),
      _DnsSortColumn.type => a.queryType.compareTo(b.queryType),
      _DnsSortColumn.status => a.status.index.compareTo(b.status.index),
      _DnsSortColumn.answers => a.answers
          .join(',')
          .toLowerCase()
          .compareTo(b.answers.join(',').toLowerCase()),
      _DnsSortColumn.server =>
        a.server.toLowerCase().compareTo(b.server.toLowerCase()),
      _DnsSortColumn.rule =>
        a.rule.toLowerCase().compareTo(b.rule.toLowerCase()),
      _DnsSortColumn.source =>
        a.source.toLowerCase().compareTo(b.source.toLowerCase()),
      _DnsSortColumn.latency =>
        (a.latencyMs ?? -1).compareTo(b.latencyMs ?? -1),
    };
    return _sortAsc ? result : -result;
  }

  Future<void> _openManualQuery() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _ManualQueryDialog(controller: widget.controller),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    // DNS 记录随日志 / 连接轮询变化；仅在激活页签订阅 dnsRevisionListenable。
    return ActiveListenableBuilder(
      listenable: ctrl.telemetry.dnsRevisionListenable,
      builder: (context, _) {
        final active = ctrl.telemetry.activeDnsRecords;
        final closed = ctrl.telemetry.closedDnsRecords;
        final effectiveMode = _userViewMode ??
            (active.isEmpty && closed.isNotEmpty
                ? DnsViewMode.closed
                : DnsViewMode.active);
        final modeRecords = effectiveMode == DnsViewMode.active
            ? active
            : closed;
        final all = ctrl.dnsRecords;

        final typeSet = <String>{
          for (final r in modeRecords)
            if (r.queryType.trim().isNotEmpty) r.queryType.trim(),
        };
        final availableTypes = typeSet.toList()..sort();
        final serverSet = <String>{
          for (final r in modeRecords)
            if (r.server.trim().isNotEmpty) r.server.trim(),
        };
        final availableServers = serverSet.toList()..sort();

        final effectiveStatusFilter = _validStatusFilter(
          effectiveMode,
          _statusFilter,
        );
        final effectiveTypeFilter =
            (_typeFilter == 'ALL' || typeSet.contains(_typeFilter))
                ? _typeFilter
                : 'ALL';
        final effectiveServerFilter =
            (_serverFilter == 'ALL' || serverSet.contains(_serverFilter))
                ? _serverFilter
                : 'ALL';

        final query = _query.trim().toLowerCase();
        final dnsRevision = ctrl.telemetry.dnsRevision;
        final needsRecompute =
            dnsRevision != _cacheDnsRevision ||
            effectiveMode != _cacheMode ||
            query != _cacheQuery ||
            effectiveStatusFilter != _cacheStatusFilter ||
            effectiveTypeFilter != _cacheTypeFilter ||
            effectiveServerFilter != _cacheServerFilter ||
            _sortColumn != _cacheSortColumn ||
            _sortAsc != _cacheSortAsc;
        if (needsRecompute) {
          _cachedFiltered = modeRecords
              .where(
                (record) =>
                    _matchesStatus(
                      record,
                      effectiveMode,
                      effectiveStatusFilter,
                    ) &&
                    (effectiveTypeFilter == 'ALL' ||
                        record.queryType.trim() == effectiveTypeFilter) &&
                    (effectiveServerFilter == 'ALL' ||
                        record.server.trim() == effectiveServerFilter) &&
                    _matchesQuery(record, query),
              )
              .toList()
            ..sort(_compare);
          _cacheDnsRevision = dnsRevision;
          _cacheMode = effectiveMode;
          _cacheQuery = query;
          _cacheStatusFilter = effectiveStatusFilter;
          _cacheTypeFilter = effectiveTypeFilter;
          _cacheServerFilter = effectiveServerFilter;
          _cacheSortColumn = _sortColumn;
          _cacheSortAsc = _sortAsc;
        }
        final filtered = _cachedFiltered;
        final compact = MediaQuery.sizeOf(context).width < 640;

        final subTabBar = _DnsViewModeSegmented(
          selected: effectiveMode,
          activeCount: active.length,
          closedCount: closed.length,
          onChanged: _setViewMode,
        );

        final countBadge = MeridianPill(
          text: '记录 ${filtered.length} / 总计 ${ctrl.totalDnsQueries}',
        );

        final actions = <Widget>[
          _HeaderAction(
            icon: Icons.travel_explore_rounded,
            label: '手动解析',
            onPressed: _openManualQuery,
          ),
          _HeaderAction(
            icon: Icons.delete_sweep_rounded,
            label: '清空',
            onPressed: all.isEmpty ? null : ctrl.clearDnsRecords,
          ),
        ];

        final Widget tableBody;
        if (effectiveMode == DnsViewMode.closed && closed.isEmpty) {
          tableBody = MeridianEmptyState(
            icon: Icons.history_rounded,
            title: '暂无已关闭 DNS 记录',
            subtitle: ctrl.isConnected
                ? '已完成的 DNS 解析记录将保留在这里'
                : '启动代理并完成解析后将保留历史记录',
          );
        } else if (effectiveMode == DnsViewMode.active && active.isEmpty) {
          tableBody = MeridianEmptyState(
            icon: Icons.dns_rounded,
            title: ctrl.isConnected ? '暂无 DNS 解析记录' : '隧道尚未启动',
            subtitle: ctrl.isConnected
                ? '有域名解析或 DNS 连接时将实时显示'
                : '启动 sing-box 后将实时显示 DNS 解析详情',
            action: closed.isNotEmpty
                ? OutlinedButton.icon(
                    key: const ValueKey<String>('dns-view-closed-history'),
                    onPressed: () => _setViewMode(DnsViewMode.closed),
                    icon: const Icon(Icons.history_rounded, size: 16),
                    label: Text('查看已关闭 DNS (${closed.length})'),
                  )
                : null,
          );
        } else if (filtered.isEmpty) {
          tableBody = const MeridianEmptyState(
            icon: Icons.search_off_rounded,
            title: '没有匹配的 DNS 记录',
            subtitle: '调整筛选条件或搜索关键字后重试',
          );
        } else {
          tableBody = _DnsTable(
            items: filtered,
            timeFormatter: _timeFmt.format,
            horizontalController: _horizontal,
            sortColumn: _sortColumn,
            sortAsc: _sortAsc,
            onSort: _toggleSort,
            onTap: (record) => _showDnsDetail(context, ctrl, record),
          );
        }

        final padding = widget.embedded
            ? EdgeInsets.fromLTRB(12, compact ? 8 : 12, 12, 12)
            : MeridianTheme.pagePadding(context);

        return Padding(
          padding: padding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.embedded)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [subTabBar, countBadge],
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: actions,
                    ),
                  ],
                )
              else ...[
                MeridianPageHeader(
                  title: 'DNS 查询',
                  badge: countBadge,
                  actions: actions,
                ),
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerLeft, child: subTabBar),
              ],
              const SizedBox(height: 8),
              _DnsToolbar(
                mode: effectiveMode,
                searchController: _searchCtrl,
                query: _query,
                statusFilter: effectiveStatusFilter,
                typeFilter: effectiveTypeFilter,
                availableTypes: availableTypes,
                serverFilter: effectiveServerFilter,
                availableServers: availableServers,
                onStatusChanged: (value) =>
                    setState(() => _statusFilter = value),
                onTypeChanged: (value) => setState(() => _typeFilter = value),
                onServerChanged: (value) =>
                    setState(() => _serverFilter = value),
                onQueryChanged: (value) => setState(() => _query = value),
                onResetFilters: _resetFilters,
              ),
              const SizedBox(height: 8),
              Expanded(
                child: RepaintBoundary(
                  child: MeridianCard(
                    surface: MeridianCardSurface.solid,
                    radius: 12,
                    padding: const EdgeInsets.all(12),
                    child: tableBody,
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

String _validStatusFilter(DnsViewMode mode, String current) {
  final valid = mode == DnsViewMode.active
      ? const {'ALL', 'ACTIVE', 'QUERYING'}
      : const {'ALL', 'RESOLVED', 'CACHED', 'FAILED'};
  return valid.contains(current) ? current : 'ALL';
}

// -----------------------------------------------------------------------------
// 子页签切换 + 顶部紧凑工具条：下拉筛选 + 搜索
// -----------------------------------------------------------------------------

class _DnsViewModeSegmented extends StatelessWidget {
  const _DnsViewModeSegmented({
    required this.selected,
    required this.activeCount,
    required this.closedCount,
    required this.onChanged,
  });

  final DnsViewMode selected;
  final int activeCount;
  final int closedCount;
  final ValueChanged<DnsViewMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final duration = MeridianMotion.duration(context, MeridianMotion.short2);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(MeridianTheme.radiusControl),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _DnsViewModeItem(
              key: const ValueKey<String>('dns-subtab-active'),
              label: DnsViewMode.active.label,
              count: activeCount,
              selected: selected == DnsViewMode.active,
              duration: duration,
              onTap: () => onChanged(DnsViewMode.active),
            ),
            _DnsViewModeItem(
              key: const ValueKey<String>('dns-subtab-closed'),
              label: DnsViewMode.closed.label,
              count: closedCount > 0 ? closedCount : null,
              selected: selected == DnsViewMode.closed,
              duration: duration,
              onTap: () => onChanged(DnsViewMode.closed),
            ),
          ],
        ),
      ),
    );
  }
}

class _DnsViewModeItem extends StatelessWidget {
  const _DnsViewModeItem({
    super.key,
    required this.label,
    required this.count,
    required this.selected,
    required this.duration,
    required this.onTap,
  });

  final String label;
  final int? count;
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
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
              if (count != null) ...[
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
                    '$count',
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

class _DnsToolbar extends StatelessWidget {
  const _DnsToolbar({
    required this.mode,
    required this.searchController,
    required this.query,
    required this.statusFilter,
    required this.typeFilter,
    required this.availableTypes,
    required this.serverFilter,
    required this.availableServers,
    required this.onStatusChanged,
    required this.onTypeChanged,
    required this.onServerChanged,
    required this.onQueryChanged,
    required this.onResetFilters,
  });

  final DnsViewMode mode;
  final TextEditingController searchController;
  final String query;
  final String statusFilter;
  final String typeFilter;
  final List<String> availableTypes;
  final String serverFilter;
  final List<String> availableServers;
  final ValueChanged<String> onStatusChanged;
  final ValueChanged<String> onTypeChanged;
  final ValueChanged<String> onServerChanged;
  final ValueChanged<String> onQueryChanged;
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

    final statusItems = mode == DnsViewMode.active
        ? const <(String, String)>[
            ('ALL', '全部状态'),
            ('ACTIVE', '连接中'),
            ('QUERYING', '解析中'),
          ]
        : const <(String, String)>[
            ('ALL', '全部状态'),
            ('RESOLVED', '成功'),
            ('CACHED', '缓存'),
            ('FAILED', '失败/拒绝'),
          ];

    final typeItems = <(String, String)>[
      ('ALL', '全部类型'),
      for (final type in availableTypes) (type, type),
    ];

    final serverItems = <(String, String)>[
      ('ALL', '全部服务器'),
      for (final server in availableServers) (server, server),
    ];

    final activeFilterCount =
        (query.trim().isNotEmpty ? 1 : 0) +
        (statusFilter != 'ALL' ? 1 : 0) +
        (typeFilter != 'ALL' ? 1 : 0) +
        (serverFilter != 'ALL' ? 1 : 0);
    final hasAnyFilter =
        query.isNotEmpty ||
        statusFilter != 'ALL' ||
        typeFilter != 'ALL' ||
        serverFilter != 'ALL';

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
            hintText: '过滤域名 / 解析结果 / 服务器 / 规则...',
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
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    key: const ValueKey<String>('dns-search-clear'),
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
              ? 250.0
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
              _DnsFilterDropdown(
                dropdownKey: const ValueKey<String>(
                  'dns-filter-status-dropdown',
                ),
                value: statusFilter,
                items: statusItems,
                fillColor: controlFill,
                borderColor: controlBorder,
                onChanged: onStatusChanged,
              ),
              _DnsFilterDropdown(
                dropdownKey: const ValueKey<String>('dns-filter-type-dropdown'),
                value: typeFilter,
                items: typeItems,
                fillColor: controlFill,
                borderColor: controlBorder,
                onChanged: onTypeChanged,
              ),
              _DnsFilterDropdown(
                dropdownKey: const ValueKey<String>(
                  'dns-filter-server-dropdown',
                ),
                value: serverFilter,
                items: serverItems,
                fillColor: controlFill,
                borderColor: controlBorder,
                onChanged: onServerChanged,
              ),
              if (activeFilterCount > 0)
                MeridianPill(
                  text: '筛选 $activeFilterCount 项',
                  fg: cs.onPrimaryContainer,
                  bg: cs.primaryContainer,
                  borderColor: cs.primary.withValues(alpha: 0.25),
                ),
              if (hasAnyFilter)
                _DnsFilterResetButton(onPressed: onResetFilters),
            ],
          );
        },
      ),
    );
  }
}

class _DnsFilterResetButton extends StatelessWidget {
  const _DnsFilterResetButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = MeridianRadius.rSm;
    return Material(
      key: const ValueKey<String>('dns-filter-reset'),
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

class _DnsFilterDropdown extends StatelessWidget {
  const _DnsFilterDropdown({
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
    final radius = MeridianRadius.rSm;
    return Container(
      height: 32,
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: BoxDecoration(
        color: selectedActive ? cs.primaryContainer : fillColor,
        borderRadius: radius,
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
          borderRadius: radius,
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

// -----------------------------------------------------------------------------
// 实时 DNS 表：固定列宽 + 表头与数据行同步横向滚动
// -----------------------------------------------------------------------------

class _DnsTable extends StatelessWidget {
  const _DnsTable({
    required this.items,
    required this.timeFormatter,
    required this.horizontalController,
    required this.sortColumn,
    required this.sortAsc,
    required this.onSort,
    required this.onTap,
  });

  final List<DnsConnectionRecord> items;
  final String Function(DateTime) timeFormatter;
  final ScrollController horizontalController;
  final _DnsSortColumn sortColumn;
  final bool sortAsc;
  final ValueChanged<_DnsSortColumn> onSort;
  final ValueChanged<DnsConnectionRecord> onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final hasAnyServer = items.any((r) => r.server.trim().isNotEmpty);
    final hasAnyRule = items.any((r) => r.rule.trim().isNotEmpty);
    final hasAnySource = items.any((r) => r.source.trim().isNotEmpty);
    // 仅当三个元数据列在所有可见行中全部为空时统一折叠，避免全 `—` 占满 40% 宽度，
    // 同时在有任意元数据（如 server/rule）时保留完整独立列表头。
    final showMetaColumns = hasAnyServer || hasAnyRule || hasAnySource;
    final showServer = showMetaColumns;
    final showRule = showMetaColumns;
    final showSource = showMetaColumns;
    final minTableWidth = _kTableMinWidth -
        (showServer ? 0 : _kServerWidth + _kColGap) -
        (showRule ? 0 : 120 + _kColGap) -
        (showSource ? 0 : _kSourceWidth + _kColGap);

    return LayoutBuilder(
      builder: (context, constraints) {
        // 窄屏把整张表放进横向滚动：表头与数据行在同一个滚动视图里，
        // 因此左右滚动天然同步，任何一列都不会被压缩或溢出。
        final width = math.max(constraints.maxWidth, minTableWidth);
        final needsScroll = width > constraints.maxWidth + 0.5;

        final table = SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _DnsTableHeader(
                sortColumn: sortColumn,
                sortAsc: sortAsc,
                onSort: onSort,
                showServer: showServer,
                showRule: showRule,
                showSource: showSource,
              ),
              Divider(height: 1, thickness: 1, color: mc.borderSubtle),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.only(top: 4),
                  itemExtent: _kDnsRowExtent,
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final record = items[index];
                    return RepaintBoundary(
                      child: _DnsRow(
                        record: record,
                        timeText: timeFormatter(record.timestamp),
                        onTap: () => onTap(record),
                        showServer: showServer,
                        showRule: showRule,
                        showSource: showSource,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );

        if (!needsScroll) return table;
        return Scrollbar(
          controller: horizontalController,
          thumbVisibility: true,
          notificationPredicate: (notification) =>
              notification.metrics.axis == Axis.horizontal,
          child: SingleChildScrollView(
            controller: horizontalController,
            scrollDirection: Axis.horizontal,
            child: table,
          ),
        );
      },
    );
  }
}

class _DnsTableHeader extends StatelessWidget {
  const _DnsTableHeader({
    required this.sortColumn,
    required this.sortAsc,
    required this.onSort,
    required this.showServer,
    required this.showRule,
    required this.showSource,
  });

  final _DnsSortColumn sortColumn;
  final bool sortAsc;
  final ValueChanged<_DnsSortColumn> onSort;
  final bool showServer;
  final bool showRule;
  final bool showSource;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: _kRowInset,
        vertical: 8,
      ),
      child: Row(
        children: [
          SizedBox(
            width: _kTimeWidth,
            child: _SortHeader(
              label: '时间',
              column: _DnsSortColumn.time,
              activeColumn: sortColumn,
              ascending: sortAsc,
              onSort: onSort,
            ),
          ),
          const SizedBox(width: _kColGap),
          Expanded(
            flex: 3,
            child: _SortHeader(
              label: '域名 / 目标',
              column: _DnsSortColumn.domain,
              activeColumn: sortColumn,
              ascending: sortAsc,
              onSort: onSort,
            ),
          ),
          const SizedBox(width: _kColGap),
          SizedBox(
            width: _kTypeWidth,
            child: _SortHeader(
              label: '类型',
              column: _DnsSortColumn.type,
              activeColumn: sortColumn,
              ascending: sortAsc,
              onSort: onSort,
            ),
          ),
          const SizedBox(width: _kColGap),
          SizedBox(
            width: _kStatusWidth,
            child: _SortHeader(
              label: '状态',
              column: _DnsSortColumn.status,
              activeColumn: sortColumn,
              ascending: sortAsc,
              onSort: onSort,
            ),
          ),
          const SizedBox(width: _kColGap),
          Expanded(
            flex: 3,
            child: _SortHeader(
              label: '解析结果',
              column: _DnsSortColumn.answers,
              activeColumn: sortColumn,
              ascending: sortAsc,
              onSort: onSort,
            ),
          ),
          if (showServer) ...[
            const SizedBox(width: _kColGap),
            SizedBox(
              width: _kServerWidth,
              child: _SortHeader(
                label: 'DNS 服务器',
                column: _DnsSortColumn.server,
                activeColumn: sortColumn,
                ascending: sortAsc,
                onSort: onSort,
              ),
            ),
          ],
          if (showRule) ...[
            const SizedBox(width: _kColGap),
            Expanded(
              flex: 2,
              child: _SortHeader(
                label: '规则',
                column: _DnsSortColumn.rule,
                activeColumn: sortColumn,
                ascending: sortAsc,
                onSort: onSort,
              ),
            ),
          ],
          if (showSource) ...[
            const SizedBox(width: _kColGap),
            SizedBox(
              width: _kSourceWidth,
              child: _SortHeader(
                label: '来源',
                column: _DnsSortColumn.source,
                activeColumn: sortColumn,
                ascending: sortAsc,
                onSort: onSort,
              ),
            ),
          ],
          const SizedBox(width: _kColGap),
          SizedBox(
            width: _kLatencyWidth,
            child: _SortHeader(
              label: '耗时',
              column: _DnsSortColumn.latency,
              activeColumn: sortColumn,
              ascending: sortAsc,
              onSort: onSort,
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }
}

class _DnsRow extends StatelessWidget {
  const _DnsRow({
    required this.record,
    required this.timeText,
    required this.onTap,
    required this.showServer,
    required this.showRule,
    required this.showSource,
  });

  final DnsConnectionRecord record;
  final String timeText;
  final VoidCallback onTap;
  final bool showServer;
  final bool showRule;
  final bool showSource;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final answersText = record.answers.isEmpty
        ? '—'
        : record.answers.join(', ');

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        hoverColor: mc.surfaceHover,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: _kRowInset,
            vertical: 8,
          ),
          child: Row(
            children: [
              SizedBox(
                width: _kTimeWidth,
                child: Text(
                  timeText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeridianTheme.mono(
                    size: 12,
                    color: mc.inkMuted,
                    height: 1.25,
                  ),
                ),
              ),
              const SizedBox(width: _kColGap),
              Expanded(
                flex: 3,
                child: Text(
                  record.domain.isEmpty ? '—' : record.domain,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeridianTheme.mono(
                    size: 12,
                    weight: FontWeight.w600,
                    color: mc.inkPrimary,
                    height: 1.25,
                  ),
                ),
              ),
              const SizedBox(width: _kColGap),
              SizedBox(
                width: _kTypeWidth,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _TypePill(text: record.queryType),
                ),
              ),
              const SizedBox(width: _kColGap),
              SizedBox(
                width: _kStatusWidth,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _StatusPill(status: record.status),
                ),
              ),
              const SizedBox(width: _kColGap),
              Expanded(
                flex: 3,
                child: Row(
                  children: [
                    if (record.answers.any(isFakeIp)) ...[
                      const _FakeIpPill(),
                      const SizedBox(width: 4),
                    ],
                    Expanded(
                      child: Text(
                        answersText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeridianTheme.mono(
                          size: 12,
                          color: record.isFailure ? mc.danger : mc.inkSecondary,
                          height: 1.25,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (showServer) ...[
                const SizedBox(width: _kColGap),
                SizedBox(
                  width: _kServerWidth,
                  child: Text(
                    record.server.isEmpty ? '—' : record.server,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeridianTheme.mono(
                      size: 12,
                      color: mc.inkSecondary,
                      height: 1.25,
                    ),
                  ),
                ),
              ],
              if (showRule) ...[
                const SizedBox(width: _kColGap),
                Expanded(
                  flex: 2,
                  child: Text(
                    record.rule.isEmpty ? '—' : record.rule,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: mc.inkMuted,
                      height: 1.25,
                    ),
                  ),
                ),
              ],
              if (showSource) ...[
                const SizedBox(width: _kColGap),
                SizedBox(
                  width: _kSourceWidth,
                  child: Text(
                    record.source.isEmpty ? '—' : record.source,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: mc.inkMuted,
                      height: 1.25,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: _kColGap),
              SizedBox(
                width: _kLatencyWidth,
                child: Text(
                  record.latencyMs == null ? '—' : '${record.latencyMs}ms',
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  style: MeridianTheme.mono(
                    size: 12,
                    weight: FontWeight.w600,
                    color: record.latencyMs == null
                        ? mc.inkMuted
                        : mc.latencyColor(record.latencyMs),
                    height: 1.25,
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

/// 表头排序按钮：当前排序列追加 ▲/▼ 指示并可点击切换升降序。
class _SortHeader extends StatelessWidget {
  const _SortHeader({
    required this.label,
    required this.column,
    required this.activeColumn,
    required this.ascending,
    required this.onSort,
    this.textAlign = TextAlign.left,
  });

  final String label;
  final _DnsSortColumn column;
  final _DnsSortColumn activeColumn;
  final bool ascending;
  final ValueChanged<_DnsSortColumn> onSort;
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
            fontSize: 12,
            fontWeight: active ? FontWeight.w700 : FontWeight.w600,
            letterSpacing: 0.3,
            color: active ? mc.accent : mc.inkMuted,
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 局部徽章 / 筛选胶囊 / 页头按钮
// -----------------------------------------------------------------------------

/// 醒目的 FakeIP 标识：解析结果落在 FakeIP 网段时展示。
class _FakeIpPill extends StatelessWidget {
  const _FakeIpPill();

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      decoration: BoxDecoration(
        color: mc.warningSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.warning.withValues(alpha: 0.4)),
      ),
      child: Text(
        'FakeIP',
        maxLines: 1,
        style: MeridianTheme.mono(
          size: 12,
          weight: FontWeight.w700,
          color: mc.warning,
          height: 1.2,
        ),
      ),
    );
  }
}

class _TypePill extends StatelessWidget {
  const _TypePill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final label = text.isEmpty ? 'DNS' : text;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.borderSubtle),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: MeridianTheme.mono(
          size: 12,
          weight: FontWeight.w700,
          color: mc.inkSecondary,
          height: 1.2,
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});

  final DnsRecordStatus status;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final (tone, background) = switch (status) {
      DnsRecordStatus.resolved => (mc.signalUp, mc.signalUpSoft),
      DnsRecordStatus.cached => (mc.accent, mc.accentSoft),
      DnsRecordStatus.rejected => (mc.warning, mc.warningSoft),
      DnsRecordStatus.failed => (mc.danger, mc.dangerSoft),
      DnsRecordStatus.active => (mc.accent, mc.accentSoft),
      DnsRecordStatus.querying => (mc.warning, mc.warningSoft),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              status.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeridianTheme.mono(
                size: 12,
                weight: FontWeight.w700,
                color: tone,
                height: 1.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 页头操作按钮：轻量 M3 Material + InkWell。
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

// -----------------------------------------------------------------------------
// 详情弹窗
// -----------------------------------------------------------------------------

String _formatDateTime(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}

void _showDnsDetail(
  BuildContext context,
  AppController controller,
  DnsConnectionRecord record,
) {
  final messenger = ScaffoldMessenger.of(context);
  final fields = <(String, String)>[
    ('时间', _formatDateTime(record.timestamp)),
    if (record.domain.trim().isNotEmpty) ('域名 / 目标', record.domain),
    if (record.queryType.trim().isNotEmpty) ('类型', record.queryType),
    ('状态', record.status.label),
    if (record.answers.isNotEmpty) ('解析结果', record.answers.join(', ')),
    if (record.server.trim().isNotEmpty) ('DNS 服务器', record.server),
    if (record.rule.trim().isNotEmpty) ('命中规则', record.rule),
    if (record.source.trim().isNotEmpty) ('来源', record.source),
    if (record.network.trim().isNotEmpty) ('网络', record.network),
    if (record.latencyMs != null) ('耗时', '${record.latencyMs}ms'),
  ];
  final rawDetail = record.rawDetail.trim();

  showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return MeridianDialog(
        title: 'DNS 解析详情',
        icon: Icons.dns_rounded,
        maxWidth: 480,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (record.answers.any(isFakeIp))
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _FakeIpPill(),
                ),
              ),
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
            if (rawDetail.isNotEmpty) ...[
              const SizedBox(height: MeridianSpace.xs),
              _DetailField(
                label: '原始日志',
                value: rawDetail,
                scrollableMaxHeight: 160,
                onCopy: () {
                  Clipboard.setData(ClipboardData(text: rawDetail));
                  messenger
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      const SnackBar(
                        content: Text('已复制 原始日志'),
                        duration: Duration(seconds: 1),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                },
              ),
            ],
          ],
        ),
        actions: [
          if (record.domain.trim().isNotEmpty)
            FilledButton.icon(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                showDynamicRuleDialog(
                  context,
                  controller: controller,
                  destination: record.domain.trim(),
                );
              },
              icon: const Icon(Icons.rule_folder_rounded, size: 16),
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

/// 弹窗内的单个字段行：标签 + 可点击复制的值。
class _DetailField extends StatelessWidget {
  const _DetailField({
    required this.label,
    required this.value,
    required this.onCopy,
    this.scrollableMaxHeight,
  });

  final String label;
  final String value;
  final VoidCallback onCopy;
  final double? scrollableMaxHeight;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final trimmed = value.trim();
    final canCopy = trimmed.isNotEmpty && trimmed != '—';
    final valueText = Text(
      value,
      style: MeridianTheme.mono(
        size: 12,
        color: mc.inkPrimary,
        height: 1.4,
      ),
    );
    final valueWidget = scrollableMaxHeight == null
        ? valueText
        : ConstrainedBox(
            constraints: BoxConstraints(maxHeight: scrollableMaxHeight!),
            child: SingleChildScrollView(child: valueText),
          );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: SizedBox(
              width: 78,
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
              borderRadius: MeridianRadius.rSm,
              onTap: canCopy ? onCopy : null,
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
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: valueWidget),
                    if (canCopy) ...[
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(
                          Icons.copy_rounded,
                          size: 14,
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

// -----------------------------------------------------------------------------
// 手动解析弹窗：保留原有 dig 式诊断能力，不再占用主视图
// -----------------------------------------------------------------------------

class _ManualQueryDialog extends StatefulWidget {
  const _ManualQueryDialog({required this.controller});

  final AppController controller;

  @override
  State<_ManualQueryDialog> createState() => _ManualQueryDialogState();
}

class _ManualQueryDialogState extends State<_ManualQueryDialog> {
  static const List<String> _recordTypes = <String>[
    'A',
    'AAAA',
    'CNAME',
    'MX',
    'TXT',
    'NS',
    'SOA',
    'SRV',
    'PTR',
    'CAA',
    'HTTPS',
  ];

  /// 常用测试域名：点击即回填并在已连接时立即查询。
  static const List<String> _quickDomains = <String>[
    'google.com',
    'github.com',
    'baidu.com',
    'bilibili.com',
  ];

  /// 本地查询历史跨弹窗保留（同一次 App 运行内），最新在前。
  static final DnsQueryHistory _history = DnsQueryHistory();

  final TextEditingController _domainCtrl = TextEditingController();
  String _recordType = 'A';

  /// 最近一次手动查询的实际耗时（Stopwatch 实测）。
  int? _lastElapsedMs;

  @override
  void initState() {
    super.initState();
    final lastDomain = widget.controller.dnsQueryLastDomain;
    if (lastDomain.isNotEmpty) _domainCtrl.text = lastDomain;
    final lastType = widget.controller.dnsQueryLastType;
    if (_recordTypes.contains(lastType)) _recordType = lastType;
  }

  @override
  void dispose() {
    _domainCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final domain = _domainCtrl.text.trim();
    if (domain.isEmpty) return;
    FocusScope.of(context).unfocus();
    final stopwatch = Stopwatch()..start();
    await widget.controller.runDnsQuery(name: domain, type: _recordType);
    stopwatch.stop();
    if (!mounted) return;
    final elapsed = stopwatch.elapsedMilliseconds;
    final error = widget.controller.dnsQueryError;
    final result = widget.controller.dnsQueryResult;
    final status = error != null
        ? '失败'
        : (result?.status.isNotEmpty == true ? result!.status : '完成');
    _history.record(
      DnsQueryHistoryEntry(
        domain: domain,
        recordType: _recordType,
        status: status,
        elapsedMs: elapsed,
      ),
    );
    setState(() => _lastElapsedMs = elapsed);
  }

  /// 回填域名（可同时切换类型）并在内核已连接时立即查询。
  Future<void> _runDomain(String domain, {String? recordType}) async {
    _domainCtrl.text = domain;
    if (recordType != null && _recordTypes.contains(recordType)) {
      setState(() => _recordType = recordType);
    }
    if (widget.controller.isConnected && !widget.controller.isQueryingDns) {
      await _submit();
    }
  }

  /// 在实时 DNS 记录里查找同名域名，作为服务器 / 命中规则的兜底来源。
  DnsConnectionRecord? _findLiveRecord(
    AppController controller,
    String name,
  ) {
    final target = name.trim().toLowerCase();
    if (target.isEmpty) return null;
    for (final record in controller.dnsRecords) {
      if (record.domain.trim().toLowerCase() == target) return record;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final mc = context.mc;
        final connected = controller.isConnected;
        final querying = controller.isQueryingDns;
        final result = controller.dnsQueryResult;
        final error = controller.dnsQueryError;
        final liveMatch = result == null
            ? null
            : _findLiveRecord(controller, result.questionName);

        return MeridianDialog(
          title: '手动 DNS 解析',
          icon: Icons.travel_explore_rounded,
          maxWidth: 560,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '发起一次独立的 DNS 解析查询，结果仅在当前弹窗展示。',
                style: TextStyle(
                  fontSize: MeridianType.body,
                  height: 1.45,
                  color: mc.inkSecondary,
                ),
              ),
              const SizedBox(height: MeridianSpace.sm),
              LayoutBuilder(
                builder: (context, constraints) {
                  final domainField = TextField(
                    controller: _domainCtrl,
                    enabled: !querying,
                    textInputAction: TextInputAction.search,
                    autocorrect: false,
                    enableSuggestions: false,
                    onSubmitted: (_) {
                      if (connected && !querying) _submit();
                    },
                    style: TextStyle(fontSize: 14, color: mc.inkPrimary),
                    decoration: InputDecoration(
                      labelText: '域名',
                      hintText: '例如 example.com',
                      prefixIcon: Icon(
                        Icons.travel_explore_rounded,
                        size: 16,
                        color: mc.inkMuted,
                      ),
                    ),
                  );
                  final typeDropdown = SizedBox(
                    width: 96,
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _recordType,
                      decoration: const InputDecoration(labelText: '记录类型'),
                      icon: Icon(
                        Icons.expand_more_rounded,
                        size: 20,
                        color: mc.inkMuted,
                      ),
                      items: [
                        for (final type in _recordTypes)
                          DropdownMenuItem<String>(
                            value: type,
                            child: Text(
                              type,
                              style: TextStyle(
                                fontSize: 14,
                                color: mc.inkPrimary,
                                fontFeatures: const <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                      ],
                      onChanged: querying
                          ? null
                          : (value) {
                              if (value != null) {
                                setState(() => _recordType = value);
                              }
                            },
                    ),
                  );
                  final queryButton = SizedBox(
                    height: 44,
                    child: FilledButton.icon(
                      onPressed: connected && !querying ? _submit : null,
                      icon: querying
                          ? SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: mc.accent,
                              ),
                            )
                          : const Icon(Icons.search_rounded, size: 16),
                      label: Text(querying ? '查询中' : '查询'),
                    ),
                  );
                  if (constraints.maxWidth < 400) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        domainField,
                        const SizedBox(height: MeridianSpace.xs),
                        Row(
                          children: [
                            typeDropdown,
                            const SizedBox(width: MeridianSpace.xs),
                            Expanded(child: queryButton),
                          ],
                        ),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: domainField),
                      const SizedBox(width: MeridianSpace.xs),
                      typeDropdown,
                      const SizedBox(width: MeridianSpace.xs),
                      queryButton,
                    ],
                  );
                },
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '常用域名',
                    style: TextStyle(fontSize: 12, color: mc.inkMuted),
                  ),
                  for (final domain in _quickDomains)
                    ActionChip(
                      label: Text(
                        domain,
                        style: TextStyle(
                          fontSize: 12,
                          color: mc.inkSecondary,
                        ),
                      ),
                      onPressed: querying ? null : () => _runDomain(domain),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      side: BorderSide(color: mc.border),
                      backgroundColor: mc.surfaceRecessed,
                      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                    ),
                ],
              ),
              if (_history.entries.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  '最近查询',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: mc.inkMuted,
                  ),
                ),
                const SizedBox(height: 4),
                for (final entry in _history.entries)
                  _HistoryRow(
                    entry: entry,
                    onTap: querying
                        ? null
                        : () => _runDomain(
                            entry.domain,
                            recordType: entry.recordType,
                          ),
                  ),
              ],
              if (!connected) ...[
                const SizedBox(height: MeridianSpace.xs),
                _InlineNotice(
                  icon: Icons.power_settings_new_rounded,
                  message: '请先启动代理后再查询 DNS',
                  tone: mc.warning,
                ),
              ],
              if (querying) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: mc.accent,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '正在查询…',
                      style: TextStyle(
                        fontSize: 12,
                        color: mc.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ],
              if (error != null) ...[
                const SizedBox(height: 12),
                _InlineNotice(
                  icon: Icons.error_outline_rounded,
                  message: error,
                  tone: mc.danger,
                ),
              ],
              if (!querying && error == null && result == null) ...[
                const SizedBox(height: 12),
                Text(
                  '输入域名后点击「查询」，解析结果会显示在这里。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: mc.inkMuted,
                  ),
                ),
              ],
              if (!querying && result != null) ...[
                const SizedBox(height: 12),
                _ManualResult(
                  result: result,
                  elapsedMs: _lastElapsedMs,
                  fallbackServer: liveMatch?.server ?? '',
                  fallbackRule: liveMatch?.rule ?? '',
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
  }
}

class _ManualResult extends StatelessWidget {
  const _ManualResult({
    required this.result,
    this.elapsedMs,
    this.fallbackServer = '',
    this.fallbackRule = '',
  });

  final DnsQueryResult result;
  final int? elapsedMs;

  /// Clash API 未返回服务器 / 规则时，从同名实时 DNS 记录里兜底展示。
  final String fallbackServer;
  final String fallbackRule;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final question = <String>[
      if (result.questionName.isNotEmpty) result.questionName,
      if (result.questionType.isNotEmpty) result.questionType,
    ].join(' ');
    final tone = switch (result.status.toUpperCase()) {
      'NOERROR' => mc.signalUp,
      'NXDOMAIN' => mc.warning,
      _ => mc.danger,
    };
    final serverLabel = result.server.trim().isNotEmpty
        ? result.server.trim()
        : fallbackServer.trim();
    final ruleLabel = fallbackRule.trim();
    final hasFakeIp = result.answers.any((answer) => isFakeIp(answer.data));

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MeridianPill(
                text: result.status.isEmpty ? 'UNKNOWN' : result.status,
                fg: tone,
                bg: tone.withValues(alpha: 0.10),
                borderColor: tone.withValues(alpha: 0.30),
              ),
              MeridianPill(
                text: question.isEmpty ? '问题 -' : '问题 $question',
              ),
              MeridianPill(
                text: elapsedMs == null ? '解析耗时 -' : '解析耗时 ${elapsedMs}ms',
              ),
              MeridianPill(
                text: serverLabel.isEmpty ? '服务器 -' : '服务器 $serverLabel',
              ),
              MeridianPill(
                text: ruleLabel.isEmpty ? '规则 -' : '规则 $ruleLabel',
              ),
              if (hasFakeIp) const _FakeIpPill(),
              MeridianPill(text: '答案 ${result.answers.length} 条'),
            ],
          ),
          if (result.answers.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final answer in result.answers)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 58,
                      child: Text(
                        answer.type.isEmpty ? '—' : answer.type,
                        style: MeridianTheme.mono(
                          size: 12,
                          weight: FontWeight.w700,
                          color: mc.accent,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        answer.data.isEmpty ? '—' : answer.data,
                        style: MeridianTheme.mono(
                          size: 12,
                          color: mc.inkPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'TTL ${answer.ttl}',
                      style: MeridianTheme.mono(
                        size: 12,
                        color: mc.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// 最近查询历史的一行：点击回填并按原记录类型重测。
class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.entry, required this.onTap});

  final DnsQueryHistoryEntry entry;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '${entry.domain}  ${entry.recordType}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeridianTheme.mono(
                  size: 12,
                  color: mc.inkSecondary,
                  height: 1.25,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              entry.status,
              style: MeridianTheme.mono(
                size: 12,
                color: mc.inkMuted,
                height: 1.25,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${entry.elapsedMs}ms',
              style: MeridianTheme.mono(
                size: 12,
                weight: FontWeight.w600,
                color: mc.accent,
                height: 1.25,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({
    required this.icon,
    required this.message,
    required this.tone,
  });

  final IconData icon;
  final String message;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tone.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: tone),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: mc.inkSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 枚举
// -----------------------------------------------------------------------------

enum _DnsSortColumn {
  time,
  domain,
  type,
  status,
  answers,
  server,
  rule,
  source,
  latency,
}
