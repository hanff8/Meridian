import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models/telemetry_snapshot.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';

// 列宽 / 间距常量：表头与数据行共用，保证左右对齐轴精确重合。
const double _kProtoWidth = 40;
const double _kTrafficWidth = 150;
const double _kTrafficWidthMin = 96;
const double _kTrailingWidth = 24;
const double _kColGap = 10;
const double _kRowInset = 8;
const double _kDetailLabelWidth = 72;

/// 可排序列：点击表头按钮后，按该维度对过滤后的连接列表升/降序排列。
enum _ConnSortColumn {
  network,
  destination,
  chain,
  traffic,
  speed,
  age,
  process,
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
          _ConnSortColumn.chain,
          _ConnSortColumn.process,
        };
        _sortAsc = textColumns.contains(column);
      }
    });
  }

  int _compareConnection(ActiveConnection a, ActiveConnection b) {
    final int r = switch (_sortColumn) {
      _ConnSortColumn.network => a.network.compareTo(b.network),
      _ConnSortColumn.destination => a.destination.toLowerCase().compareTo(
        b.destination.toLowerCase(),
      ),
      _ConnSortColumn.chain =>
        a.chains.reversed
            .join(' › ')
            .toLowerCase()
            .compareTo(b.chains.reversed.join(' › ').toLowerCase()),
      _ConnSortColumn.traffic => (a.uploadBytes + a.downloadBytes).compareTo(
        b.uploadBytes + b.downloadBytes,
      ),
      _ConnSortColumn.speed => (a.uploadSpeed + a.downloadSpeed).compareTo(
        b.uploadSpeed + b.downloadSpeed,
      ),
      _ConnSortColumn.age => a.startTime.compareTo(b.startTime),
      _ConnSortColumn.process => a.processName.toLowerCase().compareTo(
        b.processName.toLowerCase(),
      ),
    };
    return _sortAsc ? r : -r;
  }

  String _formatAge(DateTime start) {
    final diff = DateTime.now().difference(start);
    if (diff.inSeconds < 60) return '${diff.inSeconds.clamp(0, 59)}s';
    if (diff.inMinutes < 60) {
      return '${diff.inMinutes}m ${(diff.inSeconds % 60).toString().padLeft(2, '0')}s';
    }
    return '${diff.inHours}h ${(diff.inMinutes % 60)}m';
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    // 连接快照随轮询高频变化；只让本页跟随遥测通知，外壳与其它页面不动。
    return ListenableBuilder(
      listenable: ctrl.telemetry,
      builder: (context, _) {
        final all = ctrl.connections;
        final q = _query.trim().toLowerCase();

        final filtered = all.where((conn) {
          if (_networkFilter != 'ALL' && conn.network != _networkFilter) {
            return false;
          }
          if (q.isEmpty) return true;
          return conn.destination.toLowerCase().contains(q) ||
              conn.rule.toLowerCase().contains(q) ||
              conn.chains.any((c) => c.toLowerCase().contains(q)) ||
              conn.processName.toLowerCase().contains(q);
        }).toList()..sort(_compareConnection);

        return Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MeridianPageHeader(
                title: '活动会话追踪',
                subtitle: '实时监视通过 Clash API 捕获的 TCP / UDP 连接与规则命中链路',
                badge: MeridianPill(
                  text: '活动 ${filtered.length} / 总计 ${all.length}',
                ),
              ),
              const SizedBox(height: 14),
              _ConnectionsToolbar(
                filter: _networkFilter,
                onFilterChanged: (value) =>
                    setState(() => _networkFilter = value),
                onQueryChanged: (value) => setState(() => _query = value),
                onCloseAll: all.isEmpty ? null : ctrl.closeAllConnections,
              ),
              const SizedBox(height: 12),
              Expanded(
                child: RepaintBoundary(
                  child: MeridianCard(
                    radius: 12,
                    padding: const EdgeInsets.all(16),
                    child: !ctrl.isConnected
                        ? const MeridianEmptyState(
                            icon: Icons.swap_horiz_rounded,
                            title: '隧道尚未启动',
                            subtitle: '启动隧道后将通过 Clash API 实时展示活动连接与规则命中链路',
                          )
                        : filtered.isEmpty
                        ? const MeridianEmptyState(
                            icon: Icons.link_off_rounded,
                            title: '当前暂无活动连接',
                            subtitle: '网络请求发出后，实时会话将显示在此处',
                          )
                        : _ConnectionTable(
                            items: filtered,
                            ageFormatter: _formatAge,
                            onClose: ctrl.closeConnection,
                            sortColumn: _sortColumn,
                            sortAsc: _sortAsc,
                            onSort: _toggleSort,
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
// 顶部紧凑工具条：协议筛选 + 搜索 + 断开全部
// -----------------------------------------------------------------------------

class _ConnectionsToolbar extends StatelessWidget {
  const _ConnectionsToolbar({
    required this.filter,
    required this.onFilterChanged,
    required this.onQueryChanged,
    required this.onCloseAll,
  });

  final String filter;
  final ValueChanged<String> onFilterChanged;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback? onCloseAll;

  static const List<(String, String)> _options = [
    ('ALL', '全部协议'),
    ('TCP', 'TCP'),
    ('UDP', 'UDP'),
  ];

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;

    final chips = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final option in _options)
          _FilterPill(
            label: option.$2,
            selected: filter == option.$1,
            onSelected: () => onFilterChanged(option.$1),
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

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: mc.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: mc.border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 640) {
            return Row(
              children: [
                Expanded(
                  child: Align(alignment: Alignment.centerLeft, child: chips),
                ),
                const SizedBox(width: _kColGap),
                SizedBox(width: 240, child: search),
                const SizedBox(width: _kColGap),
                action,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(alignment: Alignment.centerLeft, child: chips),
              const SizedBox(height: _kColGap),
              Row(
                children: [
                  Expanded(child: search),
                  const SizedBox(width: _kColGap),
                  action,
                ],
              ),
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

class _ConnectionTable extends StatelessWidget {
  const _ConnectionTable({
    required this.items,
    required this.ageFormatter,
    required this.onClose,
    required this.sortColumn,
    required this.sortAsc,
    required this.onSort,
  });

  final List<ActiveConnection> items;
  final String Function(DateTime) ageFormatter;
  final void Function(String id) onClose;
  final _ConnSortColumn sortColumn;
  final bool sortAsc;
  final ValueChanged<_ConnSortColumn> onSort;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 窄窗口收缩右侧数值列，但保留 96 的下限，避免左右对齐轴塌陷。
        final trafficWidth = constraints.maxWidth >= 700
            ? _kTrafficWidth
            : (constraints.maxWidth * 0.28).clamp(
                _kTrafficWidthMin,
                _kTrafficWidth,
              );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ConnectionTableHeader(
              trafficWidth: trafficWidth,
              sortColumn: sortColumn,
              sortAsc: sortAsc,
              onSort: onSort,
            ),
            const SizedBox(height: _kColGap),
            Expanded(
              child: ListView.separated(
                padding: EdgeInsets.zero,
                itemCount: items.length,
                separatorBuilder: (_, _) => const SizedBox(height: _kColGap),
                itemBuilder: (context, index) {
                  final item = items[index];
                  return _ConnectionRow(
                    item: item,
                    ageText: ageFormatter(item.startTime),
                    trafficWidth: trafficWidth,
                    onClose: () => onClose(item.id),
                    onTap: () => _showConnectionDetail(context, item),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ConnectionTableHeader extends StatelessWidget {
  const _ConnectionTableHeader({
    required this.trafficWidth,
    required this.sortColumn,
    required this.sortAsc,
    required this.onSort,
  });

  final double trafficWidth;
  final _ConnSortColumn sortColumn;
  final bool sortAsc;
  final ValueChanged<_ConnSortColumn> onSort;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _kRowInset, vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: _kProtoWidth,
            child: _SortLabel(
              label: '协议',
              column: _ConnSortColumn.network,
              activeColumn: sortColumn,
              ascending: sortAsc,
              onSort: onSort,
            ),
          ),
          const SizedBox(width: _kColGap),
          Expanded(
            flex: 4,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SortLabel(
                  label: '目标',
                  column: _ConnSortColumn.destination,
                  activeColumn: sortColumn,
                  ascending: sortAsc,
                  onSort: onSort,
                ),
                const SizedBox(height: 1),
                _SortLabel(
                  label: '进程',
                  column: _ConnSortColumn.process,
                  activeColumn: sortColumn,
                  ascending: sortAsc,
                  onSort: onSort,
                ),
              ],
            ),
          ),
          const SizedBox(width: _kColGap),
          Expanded(
            flex: 3,
            child: _SortLabel(
              label: '规则/链路',
              column: _ConnSortColumn.chain,
              activeColumn: sortColumn,
              ascending: sortAsc,
              onSort: onSort,
            ),
          ),
          const SizedBox(width: _kColGap),
          SizedBox(
            width: trafficWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _SortLabel(
                  label: '流量',
                  column: _ConnSortColumn.traffic,
                  activeColumn: sortColumn,
                  ascending: sortAsc,
                  onSort: onSort,
                  textAlign: TextAlign.right,
                ),
                const SizedBox(height: 1),
                _SortLabel(
                  label: '速度',
                  column: _ConnSortColumn.speed,
                  activeColumn: sortColumn,
                  ascending: sortAsc,
                  onSort: onSort,
                  textAlign: TextAlign.right,
                ),
                const SizedBox(height: 1),
                _SortLabel(
                  label: '时长',
                  column: _ConnSortColumn.age,
                  activeColumn: sortColumn,
                  ascending: sortAsc,
                  onSort: onSort,
                  textAlign: TextAlign.right,
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          const SizedBox(width: _kTrailingWidth),
        ],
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

class _ConnectionRow extends StatefulWidget {
  const _ConnectionRow({
    required this.item,
    required this.ageText,
    required this.trafficWidth,
    required this.onClose,
    required this.onTap,
  });

  final ActiveConnection item;
  final String ageText;
  final double trafficWidth;
  final VoidCallback onClose;
  final VoidCallback onTap;

  @override
  State<_ConnectionRow> createState() => _ConnectionRowState();
}

class _ConnectionRowState extends State<_ConnectionRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final item = widget.item;
    final isUdp = item.network == 'UDP';
    final badgeFg = isUdp ? mc.warning : mc.accent;
    final badgeBg = isUdp ? mc.warningSoft : mc.accentSoft;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(
            horizontal: _kRowInset,
            vertical: 6,
          ),
          decoration: BoxDecoration(
            color: _hovered ? mc.surfaceHover : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              SizedBox(
                width: _kProtoWidth,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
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
              ),
              const SizedBox(width: _kColGap),
              Expanded(
                flex: 4,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.destination,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeridianTheme.mono(
                        size: 13,
                        weight: FontWeight.w600,
                        color: mc.inkPrimary,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      [
                        if (item.processName.isNotEmpty) item.processName,
                        item.rule,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: _kColGap),
              Expanded(
                flex: 3,
                child: Text(
                  item.chains.reversed.join(' › '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: mc.inkSecondary,
                  ),
                ),
              ),
              const SizedBox(width: _kColGap),
              SizedBox(
                width: widget.trafficWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    // 累计流量：与历史版本视觉一致。
                    FittedBox(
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
                          size: 11.5,
                          weight: FontWeight.w600,
                          color: mc.inkPrimary,
                          height: 1.25,
                        ),
                      ),
                    ),
                    const SizedBox(height: 1),
                    // 实时速度：紧贴累计流量下方，弱化字号但沿用相同方向配色。
                    FittedBox(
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
                          size: 10,
                          weight: FontWeight.w500,
                          color: mc.inkMuted,
                          height: 1.2,
                        ),
                      ),
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        widget.ageText,
                        maxLines: 1,
                        style: MeridianTheme.mono(
                          size: 10.5,
                          color: mc.inkMuted,
                          height: 1.2,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: _kTrailingWidth,
                child: _RowAction(
                  icon: Icons.close_rounded,
                  tooltip: '终止此连接',
                  onTap: widget.onClose,
                ),
              ),
            ],
          ),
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

void _showConnectionDetail(BuildContext context, ActiveConnection item) {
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
      return AlertDialog(
        backgroundColor: mc.surfaceElevated,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
        contentPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        title: Text(
          '连接详情',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: mc.inkPrimary,
          ),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            child: Column(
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
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(
              '关闭',
              style: TextStyle(color: mc.accent, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      );
    },
  );
}

// -----------------------------------------------------------------------------
// 局部交互控件
// -----------------------------------------------------------------------------

/// 筛选胶囊：基于 ChoiceChip，选中用 accentSoft，悬停用 surfaceHover。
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

/// 行尾小图标按钮：悬停时染上危险色并浮出柔和底色。
class _RowAction extends StatefulWidget {
  const _RowAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_RowAction> createState() => _RowActionState();
}

class _RowActionState extends State<_RowAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: _kTrailingWidth,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hovered ? mc.dangerSoft : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Icon(
              widget.icon,
              size: 14,
              color: _hovered ? mc.danger : mc.inkMuted,
            ),
          ),
        ),
      ),
    );
  }
}

/// 工具条按钮：紧凑高度、悬停高亮描边与底色。
class _ToolbarAction extends StatefulWidget {
  const _ToolbarAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.tone,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? tone;

  @override
  State<_ToolbarAction> createState() => _ToolbarActionState();
}

class _ToolbarActionState extends State<_ToolbarAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final enabled = widget.onPressed != null;
    final tone = widget.tone;
    final fg = enabled ? (tone ?? mc.inkSecondary) : mc.inkMuted;
    final bg = !enabled
        ? mc.surfaceRecessed
        : _hovered
        ? (tone == null
              ? mc.surfaceHover
              : Color.alphaBlend(tone.withValues(alpha: 0.1), mc.surface))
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
