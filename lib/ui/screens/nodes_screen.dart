import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/config/node_badge.dart';
import '../../core/models/proxy_node.dart';
import '../../core/models/strategy_group_config.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_glass.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import '../widgets/active_listenable_builder.dart';
import '../widgets/meridian_components.dart';
import '../widgets/meridian_dialog.dart';
import '../widgets/region_flag_badge.dart';
import '../widgets/strategy_group_avatar.dart';
import '../widgets/strategy_group_editor_dialog.dart';
import '../widgets/strategy_group_icons.dart';
import '../widgets/view_mode_toggle.dart';

enum _NodeSortMode {
  original('默认顺序'),
  latency('延迟升序'),
  alphabetical('名称排序');

  const _NodeSortMode(this.label);
  final String label;
}

/// 「策略组」页：FlClash 风格的组卡片列表。
///
/// 每个 selector / urltest 是一张可展开卡片，展开后以成员小块列出组内
/// 节点与延迟。页面只做展示与交互编排，组与延迟都来自 [AppController]。
class NodesScreen extends StatefulWidget {
  const NodesScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<NodesScreen> createState() => _NodesScreenState();
}

/// 缓存节点协议 / 安全 / 传输角标提取结果，避免列表重建时重复分配。
final Expando<List<NodeBadge>> _nodeBadgeCache = Expando<List<NodeBadge>>();

List<NodeBadge> _cachedBadgesForNode(ProxyNode node) {
  final cached = _nodeBadgeCache[node];
  if (cached != null) return cached;
  final extracted = NodeBadgeExtractor.extract(node);
  _nodeBadgeCache[node] = extracted;
  return extracted;
}

class _NodesScreenState extends State<NodesScreen> {
  String _searchQuery = '';
  _NodeSortMode _sortMode = _NodeSortMode.original;
  bool _sortHovered = false;
  bool _tickerEnabled = true;
  bool _reordering = false;
  bool get _gridMode => widget.controller.isGridView('nodes');

  /// 展开的组名。默认优先展开 `connect`（分组模板主出站组），
  /// 其次 `proxy`，都没有时展开第一组。
  final Set<String> _expandedGroups = <String>{};
  bool _expansionInitialized = false;

  /// 超过该成员数且处于展开态时，改用 SliverMainAxisGroup + SliverGrid.builder
  /// 做真正的视口虚拟化，避免 300+ 节点一次性构建。
  static const int _sliverMemberThreshold = 24;
  static const double _memberGap = MeridianSpace.sm;
  static const double _memberMinWidth = 252.0;
  static const double _memberMainAxisExtent = 120.0;

  /// 隐藏已测速超时 / 不可用的节点。未测速节点保持可见，避免刚导入订阅
  /// 时整页空白；判断依据直接读取 NodeLatencyNotifier 的 O(1) 失败标记。
  bool _hideUnavailable = false;

  // 缓存派生可见分组列表，直接复用 AppController 已缓存的 activeNodeByTag
  // 与 displayGroupByName，避免 hover 等无关 rebuild 触发全页重算。
  int _latencyRevision = 0;
  Map<String, ProxyNode> _cachedNodeByTag = const <String, ProxyNode>{};
  Map<String, ProxyGroup> _cachedGroupByName = const <String, ProxyGroup>{};

  List<ProxyGroup>? _cachedGroupsRef;
  String? _cachedGroupsSignature;
  String? _cachedQuery;
  _NodeSortMode? _cachedSortMode;
  bool? _cachedHideUnavailable;
  int _cachedLatencyRevision = -1;
  List<({ProxyGroup group, List<String> members})> _cachedVisibleGroups =
      const <({ProxyGroup group, List<String> members})>[];

  Widget? _lastBuiltContent;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    widget.controller.nodeLatency.addListener(_onLatencyChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.of(context);
  }

  @override
  void didUpdateWidget(covariant NodesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      oldWidget.controller.nodeLatency.removeListener(_onLatencyChanged);
      widget.controller.addListener(_onControllerChanged);
      widget.controller.nodeLatency.addListener(_onLatencyChanged);
      _invalidateDerivedCache();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    widget.controller.nodeLatency.removeListener(_onLatencyChanged);
    super.dispose();
  }

  void _invalidateDerivedCache() {
    _cachedNodeByTag = const <String, ProxyNode>{};
    _cachedGroupByName = const <String, ProxyGroup>{};
    _cachedGroupsRef = null;
    _cachedGroupsSignature = null;
    _cachedQuery = null;
    _cachedSortMode = null;
    _cachedHideUnavailable = null;
    _cachedLatencyRevision = -1;
  }

  void _onControllerChanged() {
    if (!mounted || !_tickerEnabled) return;
    setState(() {});
  }

  /// 延迟变化时仅递增版本号；只有启用了「隐藏超时」或「延迟升序」且当前
  /// 页签可见时才触发整页重算，避免测速期间 O(N) 扫描与后台重建。
  void _onLatencyChanged() {
    _latencyRevision++;
    if ((_hideUnavailable || _sortMode == _NodeSortMode.latency) &&
        mounted &&
        _tickerEnabled) {
      setState(() {});
    }
  }

  /// 已测速失败的节点（无有效延迟）。未测速的节点返回 false。
  bool _isUnavailable(String tag) {
    final delay = widget.controller.latencyForTag(tag);
    return widget.controller.nodeLatency.isFailedTag(tag) ||
        (delay != null && delay <= 0);
  }

  /// 组列表是懒加载的（controller 未初始化时为空），所以默认展开要在
  /// 第一次拿到非空组列表时补上，而不是在 initState 里硬编码。
  void _ensureDefaultExpansion(List<ProxyGroup> groups) {
    // 组列表变化后丢弃已不存在的展开项，避免残留失效状态。
    if (_expandedGroups.isNotEmpty) {
      final names = groups.map((g) => g.name).toSet();
      _expandedGroups.removeWhere((name) => !names.contains(name));
    }
    if (_expansionInitialized || groups.isEmpty) return;
    _expansionInitialized = true;
    for (final name in const ['connect', 'proxy']) {
      if (groups.any((g) => g.name == name)) {
        _expandedGroups.add(name);
        return;
      }
    }
    _expandedGroups.add(groups.first.name);
  }

  bool _matchesQuery(ProxyNode? node, String tag, String query) {
    if (query.isEmpty) return true;
    if (tag.toLowerCase().contains(query)) return true;
    if (node == null) return false;
    return node.displayProtocol.toLowerCase().contains(query) ||
        node.server.toLowerCase().contains(query);
  }

  void _sortMembers(List<String> tags, AppController ctrl) {
    if (_sortMode == _NodeSortMode.latency) {
      tags.sort((a, b) {
        final da = ctrl.latencyForTag(a) ?? 999999;
        final db = ctrl.latencyForTag(b) ?? 999999;
        return da.compareTo(db);
      });
    } else if (_sortMode == _NodeSortMode.alphabetical) {
      tags.sort((a, b) => a.compareTo(b));
    }
  }

  void _toggleGroup(String name) {
    setState(() {
      if (!_expandedGroups.remove(name)) _expandedGroups.add(name);
    });
  }

  void _setGridMode(bool value) {
    widget.controller.setGridView('nodes', value);
  }

  void _enterReorderMode() {
    if (_reordering) return;
    HapticFeedback.mediumImpact();
    setState(() => _reordering = true);
  }

  void _moveGroup(List<ProxyGroup> groups, int fromIndex, int toIndex) {
    if (fromIndex < 0 ||
        toIndex < 0 ||
        fromIndex >= groups.length ||
        toIndex >= groups.length ||
        fromIndex == toIndex) {
      return;
    }
    final nextOrder = <String>[for (final g in groups) g.name];
    final moved = nextOrder.removeAt(fromIndex);
    nextOrder.insert(toIndex, moved);
    widget.controller.setStrategyGroupOrder(nextOrder);
  }

  Widget _buildReorderList(
    BuildContext context,
    AppController ctrl,
    List<ProxyGroup> groups,
  ) {
    final mc = context.mc;
    return ReorderableListView.builder(
      buildDefaultDragHandles: false,
      padding: const EdgeInsets.only(bottom: MeridianSpace.md),
      itemCount: groups.length,
      onReorder: (oldIndex, newIndex) {
        final target = newIndex > oldIndex ? newIndex - 1 : newIndex;
        _moveGroup(groups, oldIndex, target);
      },
      itemBuilder: (context, index) {
        final group = groups[index];
        return Padding(
          key: ValueKey('reorder-group-${group.name}'),
          padding: const EdgeInsets.only(bottom: MeridianSpace.sm),
          child: ReorderableDelayedDragStartListener(
            index: index,
            child: MeridianCard(
              surface: MeridianCardSurface.solid,
              padding: const EdgeInsets.symmetric(
                horizontal: MeridianSpace.sm,
                vertical: MeridianSpace.sm,
              ),
              radius: MeridianTheme.radiusCard,
              child: Row(
                children: [
                  ReorderableDragStartListener(
                    index: index,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Padding(
                        padding: const EdgeInsets.only(right: MeridianSpace.xs),
                        child: Icon(
                          Icons.drag_indicator_rounded,
                          size: MeridianIconSize.md,
                          color: mc.inkMuted,
                        ),
                      ),
                    ),
                  ),
                  StrategyGroupAvatar(
                    tag: group.name,
                    customIconKey: ctrl.strategyGroupIconKey(group.name),
                    groupType: group.type,
                    size: 36,
                    borderRadius: MeridianRadius.md,
                    backgroundColor: mc.accentSoft,
                    iconColor: mc.accent,
                    borderColor: mc.accent.withValues(alpha: 0.22),
                    useTagFallback: false,
                  ),
                  const SizedBox(width: MeridianSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          group.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: MeridianType.title,
                            fontWeight: FontWeight.w700,
                            color: mc.inkPrimary,
                          ),
                        ),
                        const SizedBox(height: MeridianSpace.xxs),
                        Wrap(
                          spacing: MeridianSpace.xs,
                          runSpacing: MeridianSpace.xxs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: MeridianSpace.xs,
                                vertical: MeridianSpace.xxs,
                              ),
                              decoration: BoxDecoration(
                                color: mc.surfaceRecessed,
                                borderRadius: MeridianRadius.rSm,
                                border: Border.all(color: mc.borderSubtle),
                              ),
                              child: Text(
                                group.type,
                                style: MeridianTheme.tabular(
                                  size: MeridianType.label,
                                  weight: FontWeight.w600,
                                  color: mc.inkSecondary,
                                ),
                              ),
                            ),
                            Text(
                              '${group.all.length} 个成员',
                              style: MeridianTheme.tabular(
                                size: MeridianType.caption,
                                color: mc.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  _CardActionIcon(
                    key: ValueKey('move-group-up-${group.name}'),
                    icon: Icons.arrow_upward_rounded,
                    tooltip: '上移',
                    color: index == 0
                        ? mc.inkMuted.withValues(alpha: 0.4)
                        : mc.inkSecondary,
                    onTap: index == 0
                        ? null
                        : () => _moveGroup(groups, index, index - 1),
                  ),
                  const SizedBox(width: MeridianSpace.xxs),
                  _CardActionIcon(
                    key: ValueKey('move-group-down-${group.name}'),
                    icon: Icons.arrow_downward_rounded,
                    tooltip: '下移',
                    color: index == groups.length - 1
                        ? mc.inkMuted.withValues(alpha: 0.4)
                        : mc.inkSecondary,
                    onTap: index == groups.length - 1
                        ? null
                        : () => _moveGroup(groups, index, index + 1),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildGroupCard({
    required AppController ctrl,
    required ({ProxyGroup group, List<String> members}) entry,
    required Map<String, ProxyGroup> groupByName,
    required Map<String, ProxyNode> nodeByTag,
    required Map<String, CustomStrategyGroup> customGroupByTag,
    required String query,
  }) {
    final custom = customGroupByTag[entry.group.name];
    return RepaintBoundary(
      child: _GroupCard(
        key: ValueKey('group-card-${entry.group.name}'),
        controller: ctrl,
        group: entry.group,
        members: entry.members,
        groupByName: groupByName,
        nodeByTag: nodeByTag,
        customGroup: custom,
        onEdit: custom == null ? null : () => _openEditGroup(custom),
        onDelete: custom == null ? null : () => _confirmDeleteGroup(custom),
        expanded: query.isNotEmpty || _expandedGroups.contains(entry.group.name),
        onToggle: () => _toggleGroup(entry.group.name),
        onEnterReorder: _enterReorderMode,
      ),
    );
  }

  bool _shouldVirtualizeGroup(
    ({ProxyGroup group, List<String> members}) entry,
    String query,
  ) {
    final expanded =
        query.isNotEmpty || _expandedGroups.contains(entry.group.name);
    return expanded && entry.members.length > _sliverMemberThreshold;
  }

  List<Widget> _buildVirtualizedGroupSlivers({
    required BuildContext context,
    required AppController ctrl,
    required ({ProxyGroup group, List<String> members}) entry,
    required Map<String, ProxyGroup> groupByName,
    required Map<String, ProxyNode> nodeByTag,
    required Map<String, CustomStrategyGroup> customGroupByTag,
  }) {
    final mc = context.mc;
    final colorScheme = Theme.of(context).colorScheme;
    final isGlass = context.isLiquidGlass;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = mc.accent;
    final borderColor = isGlass
        ? accent.withValues(alpha: isDark ? 0.36 : 0.30)
        : accent.withValues(alpha: 0.48);
    final cardBg = isGlass
        ? Color.alphaBlend(
            accent.withValues(alpha: isDark ? 0.08 : 0.05),
            mc.surface.withValues(alpha: isDark ? 0.86 : 0.89),
          )
        : Color.alphaBlend(
            accent.withValues(alpha: 0.03),
            colorScheme.surfaceContainerLow,
          );
    final group = entry.group;
    final members = entry.members;
    final custom = customGroupByTag[group.name];
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final mainAxisExtent =
        _memberMainAxisExtent * textScale.clamp(1.0, 1.6);

    return [
      SliverMainAxisGroup(
        key: ValueKey('group-card-${group.name}'),
        slivers: [
          SliverToBoxAdapter(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(MeridianTheme.radiusCard),
                ),
                border: Border(
                  top: BorderSide(color: borderColor, width: 1.0),
                  left: BorderSide(color: borderColor, width: 1.0),
                  right: BorderSide(color: borderColor, width: 1.0),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _GroupHeader(
                    controller: ctrl,
                    group: group,
                    expanded: true,
                    onToggle: () => _toggleGroup(group.name),
                    onEnterReorder: _enterReorderMode,
                    customGroup: custom,
                    onEdit: custom == null
                        ? null
                        : () => _openEditGroup(custom),
                    onDelete: custom == null
                        ? null
                        : () => _confirmDeleteGroup(custom),
                  ),
                  Divider(height: 1, thickness: 1, color: mc.borderSubtle),
                ],
              ),
            ),
          ),
          DecoratedSliver(
            decoration: BoxDecoration(
              color: cardBg,
              border: Border.symmetric(
                vertical: BorderSide(color: borderColor, width: 1.0),
              ),
            ),
            sliver: SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  final columns =
                      ((constraints.crossAxisExtent + _memberGap) /
                              (_memberMinWidth * textScale + _memberGap))
                          .floor()
                          .clamp(1, 5);
                  return SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: _memberGap,
                      crossAxisSpacing: _memberGap,
                      mainAxisExtent: mainAxisExtent,
                    ),
                    itemCount: members.length,
                    itemBuilder: (context, index) {
                      final tag = members[index];
                      return _MemberTile(
                        key: ValueKey('member-${group.name}-$tag'),
                        controller: ctrl,
                        group: group,
                        tag: tag,
                        node: nodeByTag[tag],
                        isGroupTag: groupByName.containsKey(tag),
                      );
                    },
                  );
                },
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(MeridianTheme.radiusCard),
                ),
                border: Border(
                  left: BorderSide(color: borderColor, width: 1.0),
                  right: BorderSide(color: borderColor, width: 1.0),
                  bottom: BorderSide(color: borderColor, width: 1.0),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  MeridianSpace.md,
                  MeridianSpace.sm,
                  MeridianSpace.md,
                  MeridianSpace.md,
                ),
                child: _GroupFooter(controller: ctrl, group: group),
              ),
            ),
          ),
        ],
      ),
    ];
  }

  Widget _buildGroupCollection({
    required BuildContext context,
    required AppController ctrl,
    required List<({ProxyGroup group, List<String> members})> visibleGroups,
    required Map<String, ProxyGroup> groupByName,
    required Map<String, ProxyNode> nodeByTag,
    required Map<String, CustomStrategyGroup> customGroupByTag,
    required String query,
  }) {
    if (!_gridMode) {
      final slivers = <Widget>[];
      for (var i = 0; i < visibleGroups.length; i++) {
        if (i > 0) {
          slivers.add(const SliverToBoxAdapter(child: SizedBox(height: MeridianSpace.md)));
        }
        final entry = visibleGroups[i];
        if (_shouldVirtualizeGroup(entry, query)) {
          slivers.addAll(
            _buildVirtualizedGroupSlivers(
              context: context,
              ctrl: ctrl,
              entry: entry,
              groupByName: groupByName,
              nodeByTag: nodeByTag,
              customGroupByTag: customGroupByTag,
            ),
          );
        } else {
          slivers.add(
            SliverToBoxAdapter(
              child: _buildGroupCard(
                ctrl: ctrl,
                entry: entry,
                groupByName: groupByName,
                nodeByTag: nodeByTag,
                customGroupByTag: customGroupByTag,
                query: query,
              ),
            ),
          );
        }
      }
      slivers.add(const SliverToBoxAdapter(child: SizedBox(height: MeridianSpace.md)));
      return CustomScrollView(cacheExtent: 400, slivers: slivers);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 1280
            ? 3
            : (constraints.maxWidth >= 760 ? 2 : 1);
        final slivers = <Widget>[];
        final pendingCards = <({ProxyGroup group, List<String> members})>[];

        void flushPendingRows() {
          if (pendingCards.isEmpty) return;
          final snapshot =
              List<({ProxyGroup group, List<String> members})>.of(pendingCards);
          pendingCards.clear();
          final rowCount = (snapshot.length + cols - 1) ~/ cols;
          slivers.add(
            SliverList.builder(
              itemCount: rowCount,
              itemBuilder: (context, rowIndex) {
                final start = rowIndex * cols;
                return Padding(
                  padding: EdgeInsets.only(
                    bottom: rowIndex == rowCount - 1 ? 0 : MeridianSpace.md,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var col = 0; col < cols; col++) ...[
                        if (col > 0) const SizedBox(width: MeridianSpace.md),
                        Expanded(
                          child: start + col < snapshot.length
                              ? _buildGroupCard(
                                  ctrl: ctrl,
                                  entry: snapshot[start + col],
                                  groupByName: groupByName,
                                  nodeByTag: nodeByTag,
                                  customGroupByTag: customGroupByTag,
                                  query: query,
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          );
        }

        for (final entry in visibleGroups) {
          final isExpanded =
              query.isNotEmpty || _expandedGroups.contains(entry.group.name);
          if (_shouldVirtualizeGroup(entry, query)) {
            if (pendingCards.isNotEmpty) {
              flushPendingRows();
              slivers.add(
                const SliverToBoxAdapter(
                  child: SizedBox(height: MeridianSpace.md),
                ),
              );
            }
            slivers.addAll(
              _buildVirtualizedGroupSlivers(
                context: context,
                ctrl: ctrl,
                entry: entry,
                groupByName: groupByName,
                nodeByTag: nodeByTag,
                customGroupByTag: customGroupByTag,
              ),
            );
            slivers.add(
              const SliverToBoxAdapter(
                child: SizedBox(height: MeridianSpace.md),
              ),
            );
          } else if (isExpanded) {
            if (pendingCards.isNotEmpty) {
              flushPendingRows();
              slivers.add(
                const SliverToBoxAdapter(
                  child: SizedBox(height: MeridianSpace.md),
                ),
              );
            }
            slivers.add(
              SliverToBoxAdapter(
                child: _buildGroupCard(
                  ctrl: ctrl,
                  entry: entry,
                  groupByName: groupByName,
                  nodeByTag: nodeByTag,
                  customGroupByTag: customGroupByTag,
                  query: query,
                ),
              ),
            );
            slivers.add(
              const SliverToBoxAdapter(
                child: SizedBox(height: MeridianSpace.md),
              ),
            );
          } else {
            pendingCards.add(entry);
          }
        }
        flushPendingRows();
        slivers.add(const SliverToBoxAdapter(child: SizedBox(height: MeridianSpace.md)));

        return CustomScrollView(cacheExtent: 400, slivers: slivers);
      },
    );
  }

  Future<void> _openCreateGroup() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => StrategyGroupEditorDialog(controller: widget.controller),
    );
    if (saved == true && mounted) _snack('策略组已保存');
  }

  Future<void> _openEditGroup(CustomStrategyGroup group) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => StrategyGroupEditorDialog(
        controller: widget.controller,
        initial: group,
      ),
    );
    if (saved == true && mounted) _snack('策略组「${group.tag}」已更新');
  }

  /// 删除前把仍指向该组的引用列出来。删除后这些引用会被后端复位到
  /// 默认代理出站，用户需要知道哪些规则 / 策略组会因此改变行为。
  List<String> _groupReferences(String tag) {
    final ctrl = widget.controller;
    final refs = <String>[];
    for (final group in ctrl.displayGroups) {
      if (group.name == tag) continue;
      if (group.all.contains(tag)) refs.add('策略组「${group.name}」');
    }
    final settings = ctrl.settings;
    final ruleHits = settings.routeRules
        .where((rule) => rule.outbound?.trim() == tag)
        .length;
    if (ruleHits > 0) refs.add('$ruleHits 条路由规则');
    if (settings.routeFinal.trim() == tag) refs.add('路由兜底');
    return refs;
  }

  Future<void> _confirmDeleteGroup(CustomStrategyGroup group) async {
    final refs = _groupReferences(group.tag);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final mc = dialogContext.mc;
        return MeridianDialog(
          title: '删除策略组',
          icon: Icons.warning_amber_rounded,
          iconColor: mc.danger,
          maxWidth: 420,
          content: Text(
            refs.isEmpty
                ? '确定删除策略组「${group.tag}」？'
                : '策略组「${group.tag}」仍被 ${refs.join('、')} 引用，'
                      '删除后这些引用会回退到默认代理出站。确定继续？',
            style: TextStyle(
              fontSize: MeridianType.body,
              height: 1.5,
              color: mc.inkSecondary,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const ValueKey('delete-strategy-group-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: mc.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('删除'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    final result = await widget.controller.deleteCustomStrategyGroup(group.id);
    if (!mounted) return;
    if (!result.ok) {
      _snack(result.error ?? '删除策略组失败');
      return;
    }
    _snack('策略组「${group.tag}」已删除');
  }

  void _snack(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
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
    final groups = ctrl.displayGroups;

    if (groups.isEmpty) {
      const empty = MeridianEmptyState(
        icon: Icons.hub_rounded,
        title: '当前配置暂无可用节点组',
        subtitle: '请前往「订阅与配置」导入远程订阅或分享链接后重试',
      );
      _lastBuiltContent = empty;
      return empty;
    }

    _ensureDefaultExpansion(groups);

    // 仅在「延迟升序」或「隐藏超时」启用时才在整页层监听延迟表，
    // 平时由单个延迟徽章与测速按钮局部监听，避免测速与展开/收起触发整页重排。
    final needsPageLatencyRebuild =
        _sortMode == _NodeSortMode.latency || _hideUnavailable;
    final Widget body;
    if (needsPageLatencyRebuild) {
      body = ActiveListenableBuilder(
        listenable: ctrl.nodeLatency,
        builder: (context, _) => _buildPageBody(context, ctrl, groups),
      );
    } else {
      body = _buildPageBody(context, ctrl, groups);
    }
    _lastBuiltContent = body;
    return body;
  }

  String _groupsSignature(List<ProxyGroup> groups) {
    final buffer = StringBuffer();
    for (final g in groups) {
      buffer
        ..write(g.name)
        ..write(':')
        ..write(g.type)
        ..write(':')
        ..write(g.now)
        ..write(':')
        ..write(g.all.length)
        ..write('|');
    }
    return buffer.toString();
  }

  Widget _buildPageBody(
    BuildContext context,
    AppController ctrl,
    List<ProxyGroup> groups,
  ) {
    final mc = context.mc;
    final query = _searchQuery.trim().toLowerCase();
    final nodeByTag = ctrl.activeNodeByTag;
    final groupByName = ctrl.displayGroupByName;
    final nodesChanged = !identical(nodeByTag, _cachedNodeByTag);
    if (nodesChanged) {
      _cachedNodeByTag = nodeByTag;
    }

    final groupsSig = identical(groups, _cachedGroupsRef)
        ? _cachedGroupsSignature
        : _groupsSignature(groups);
    final groupsChanged =
        !identical(groupByName, _cachedGroupByName) ||
        (!identical(groups, _cachedGroupsRef) &&
            groupsSig != _cachedGroupsSignature);
    if (groupsChanged) {
      _cachedGroupsRef = groups;
      _cachedGroupByName = groupByName;
      _cachedGroupsSignature = groupsSig;
    }

    final customGroupByTag = <String, CustomStrategyGroup>{
      for (final g in ctrl.settings.customStrategyGroups) g.tag.trim(): g,
    };

    final latencySensitive =
        _sortMode == _NodeSortMode.latency || _hideUnavailable;
    final needsVisibleRecompute =
        nodesChanged ||
        groupsChanged ||
        query != _cachedQuery ||
        _sortMode != _cachedSortMode ||
        _hideUnavailable != _cachedHideUnavailable ||
        (latencySensitive && _latencyRevision != _cachedLatencyRevision);

    if (needsVisibleRecompute) {
      // 搜索时只保留有命中的组，并让它们全部展开；排序只作用于展开区成员。
      final computed = <({ProxyGroup group, List<String> members})>[];
      for (final group in groups) {
        final members = group.all.where((tag) {
          if (!_matchesQuery(nodeByTag[tag], tag, query)) {
            return false;
          }
          if (_hideUnavailable && _isUnavailable(tag)) return false;
          return true;
        }).toList();
        if ((query.isNotEmpty || _hideUnavailable) && members.isEmpty) {
          continue;
        }
        _sortMembers(members, ctrl);
        computed.add((group: group, members: members));
      }
      _cachedVisibleGroups = computed;
      _cachedQuery = query;
      _cachedSortMode = _sortMode;
      _cachedHideUnavailable = _hideUnavailable;
      _cachedLatencyRevision = _latencyRevision;
    }

    final visibleGroups = _cachedVisibleGroups;

    return Padding(
      padding: MeridianTheme.pagePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianPageHeader(
            title: '策略组',
            badge: MeridianPill(
              text: query.isEmpty
                  ? '${groups.length} 个策略组'
                  : '${visibleGroups.length}/${groups.length} 组命中',
            ),
            actions: [
              if (_reordering)
                Builder(
                  builder: (context) {
                    final compactHeader = MediaQuery.sizeOf(context).width < 480;
                    final resetAction = ctrl.strategyGroupOrder.isNotEmpty
                        ? (compactHeader
                              ? IconButton(
                                  key: const ValueKey('nodes-reorder-reset'),
                                  tooltip: '恢复默认',
                                  onPressed: ctrl.resetStrategyGroupOrder,
                                  icon: const Icon(
                                    Icons.restore_rounded,
                                    size: MeridianIconSize.md,
                                  ),
                                  color: mc.inkSecondary,
                                  style: IconButton.styleFrom(
                                    minimumSize: const Size(36, 36),
                                    padding: EdgeInsets.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                )
                              : TextButton.icon(
                                  key: const ValueKey('nodes-reorder-reset'),
                                  onPressed: ctrl.resetStrategyGroupOrder,
                                  icon: const Icon(
                                    Icons.restore_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('恢复默认'),
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(0, 40),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: MeridianSpace.sm,
                                    ),
                                  ),
                                ))
                        : null;
                    final doneAction = compactHeader
                        ? IconButton(
                            key: const ValueKey('nodes-reorder-done'),
                            tooltip: '完成排序',
                            onPressed: () =>
                                setState(() => _reordering = false),
                            icon: const Icon(
                              Icons.check_rounded,
                              size: MeridianIconSize.md,
                            ),
                            color: mc.accent,
                            style: IconButton.styleFrom(
                              backgroundColor: mc.accentSoft,
                              side: BorderSide(
                                color: mc.accent.withValues(alpha: 0.4),
                              ),
                              minimumSize: const Size(36, 36),
                              padding: EdgeInsets.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                            ),
                          )
                        : OutlinedButton.icon(
                            key: const ValueKey('nodes-reorder-done'),
                            onPressed: () =>
                                setState(() => _reordering = false),
                            icon: const Icon(Icons.check_rounded, size: 16),
                            label: const Text(
                              '完成排序',
                              style: TextStyle(
                                fontSize: MeridianType.label,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 40),
                              padding: const EdgeInsets.symmetric(
                                horizontal: MeridianSpace.sm,
                              ),
                            ),
                          );
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (resetAction != null) ...[
                          resetAction,
                          const SizedBox(width: MeridianSpace.xs),
                        ],
                        doneAction,
                      ],
                    );
                  },
                ),
              FilledButton.icon(
                key: const ValueKey('add-strategy-group'),
                onPressed: _openCreateGroup,
                icon: const Icon(Icons.add_rounded, size: MeridianIconSize.sm),
                label: const Text(
                  '新增策略组',
                  style: TextStyle(
                    fontSize: MeridianType.label,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(
                    horizontal: MeridianSpace.sm,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: MeridianSpace.md),
          if (!_reordering) ...[
            _buildToolbar(mc, groups, query, groupByName, nodeByTag),
            const SizedBox(height: MeridianSpace.md),
          ],
          Expanded(
            child: _reordering
                ? _buildReorderList(context, ctrl, groups)
                : visibleGroups.isEmpty
                ? const MeridianEmptyState(
                    icon: Icons.search_off_rounded,
                    title: '没有匹配的节点',
                    subtitle: '尝试清空搜索关键词，节点名称、协议与域名都会参与匹配',
                  )
                : _buildGroupCollection(
                    context: context,
                    ctrl: ctrl,
                    visibleGroups: visibleGroups,
                    groupByName: groupByName,
                    nodeByTag: nodeByTag,
                    customGroupByTag: customGroupByTag,
                    query: query,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar(
    MeridianColors mc,
    List<ProxyGroup> groups,
    String query,
    Map<String, ProxyGroup> groupByName,
    Map<String, ProxyNode> nodeByTag,
  ) {
    final ctrl = widget.controller;
    final expandedTags = _collectExpandedTags(groups, groupByName);
    final searchTags = _collectSearchTags(groups, groupByName, query, nodeByTag);

    return LayoutBuilder(
      builder: (context, constraints) {
        final searchWidth = constraints.maxWidth >= 1060
            ? (constraints.maxWidth - 780).clamp(160.0, 280.0)
            : 260.0;
        return Wrap(
          spacing: MeridianSpace.sm,
          runSpacing: MeridianSpace.sm,
          alignment: WrapAlignment.start,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: searchWidth,
              child: TextField(
            onChanged: (v) => setState(() => _searchQuery = v),
            style: TextStyle(fontSize: MeridianType.body, color: mc.inkPrimary),
            decoration: InputDecoration(
              hintText: '搜索节点名称、协议或域名',
              hintStyle: TextStyle(fontSize: MeridianType.body, color: mc.inkMuted),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: MeridianSpace.sm,
                vertical: MeridianSpace.xs,
              ),
              prefixIcon: Icon(
                Icons.search_rounded,
                size: MeridianIconSize.md,
                color: mc.inkMuted,
              ),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 36,
                minHeight: 36,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: MeridianRadius.rMd,
                borderSide: BorderSide(color: mc.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: MeridianRadius.rMd,
                borderSide: BorderSide(
                  color: mc.accent,
                  width: MeridianElevation.focusBorderWidth,
                ),
              ),
            ),
          ),
        ),
        // 测速拆分 + 隐藏超时节点：与搜索 / 排序同处一条工具带。
        ActiveListenableBuilder(
          listenable: ctrl.nodeLatency,
          builder: (context, _) {
            final busy = ctrl.isBatchTesting;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _LatencyTestButton(
                  key: const ValueKey('latency-test-all'),
                  icon: Icons.speed_rounded,
                  label: '全部测速',
                  tooltip: '测试订阅内全部真实节点',
                  busy: busy,
                  showProgress: true,
                  onTap: () => ctrl.testAllNodesDelay(),
                ),
                _LatencyTestButton(
                  key: const ValueKey('latency-test-expanded'),
                  icon: Icons.unfold_more_rounded,
                  label: '展开组测速',
                  tooltip: expandedTags.isEmpty
                      ? '当前没有展开的策略组'
                      : '仅测当前展开策略组内的节点',
                  busy: busy,
                  onTap: expandedTags.isEmpty
                      ? null
                      : () => ctrl.testAllNodesDelay(expandedTags),
                ),
                _LatencyTestButton(
                  key: const ValueKey('latency-test-search'),
                  icon: Icons.manage_search_rounded,
                  label: '搜索结果测速',
                  tooltip: searchTags.isEmpty ? '先输入搜索关键词' : '仅测当前搜索命中的节点',
                  busy: busy,
                  onTap: searchTags.isEmpty
                      ? null
                      : () => ctrl.testAllNodesDelay(searchTags),
                ),
                _buildHideUnavailableToggle(mc),
              ],
            );
          },
        ),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _sortHovered = true),
          onExit: (_) => setState(() => _sortHovered = false),
          child: PopupMenuButton<_NodeSortMode>(
            initialValue: _sortMode,
            onSelected: (mode) => setState(() => _sortMode = mode),
            itemBuilder: (context) => _NodeSortMode.values
                .map(
                  (m) => PopupMenuItem(
                    value: m,
                    child: Text(
                      m.label,
                      style: TextStyle(
                        fontSize: MeridianType.body,
                        color: m == _sortMode ? mc.accent : mc.inkPrimary,
                      ),
                    ),
                  ),
                )
                .toList(),
            child: AnimatedContainer(
              duration: MeridianMotion.duration(context, MeridianMotion.short2),
              curve: MeridianMotion.standard,
              padding: const EdgeInsets.symmetric(
                horizontal: MeridianSpace.sm,
                vertical: MeridianSpace.xs,
              ),
              decoration: BoxDecoration(
                color: _sortHovered ? mc.surfaceHover : mc.surface,
                borderRadius: MeridianRadius.rSm,
                border: Border.all(
                  color: _sortHovered ? mc.borderStrong : mc.border,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.sort_rounded,
                    size: MeridianIconSize.sm,
                    color: _sortHovered ? mc.accent : mc.inkSecondary,
                  ),
                  const SizedBox(width: MeridianSpace.xs),
                  Text(
                    _sortMode.label,
                    style: TextStyle(
                      fontSize: MeridianType.label,
                      fontWeight: FontWeight.w500,
                      color: mc.inkPrimary,
                    ),
                  ),
                  const SizedBox(width: MeridianSpace.xxs),
                  Icon(
                    Icons.expand_more_rounded,
                    size: MeridianIconSize.sm,
                    color: mc.inkMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
        MeridianViewModeToggle(
          key: const ValueKey('nodes-layout-toggle'),
          isGrid: _gridMode,
          onChanged: _setGridMode,
        ),
          ],
        );
      },
    );
  }

  Widget _buildHideUnavailableToggle(MeridianColors mc) {
    final active = _hideUnavailable;
    return Tooltip(
      message: '隐藏已测速超时 / 不可用的节点；未测速的节点保持可见',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: const ValueKey('toggle-hide-unavailable'),
          onTap: () => setState(() => _hideUnavailable = !_hideUnavailable),
          child: AnimatedContainer(
            duration: MeridianMotion.duration(context, MeridianMotion.short2),
            curve: MeridianMotion.standard,
            padding: const EdgeInsets.symmetric(
              horizontal: MeridianSpace.sm,
              vertical: MeridianSpace.xs,
            ),
            decoration: BoxDecoration(
              color: active ? mc.accentSoft : mc.surface,
              borderRadius: MeridianRadius.rSm,
              border: Border.all(
                color: active ? mc.accent.withValues(alpha: 0.5) : mc.border,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  active
                      ? Icons.visibility_off_rounded
                      : Icons.visibility_rounded,
                  size: MeridianIconSize.sm,
                  color: active ? mc.accent : mc.inkSecondary,
                ),
                const SizedBox(width: MeridianSpace.xs),
                Text(
                  '隐藏超时',
                  style: TextStyle(
                    fontSize: MeridianType.label,
                    fontWeight: FontWeight.w500,
                    color: active ? mc.accent : mc.inkPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 当前展开组内可作为测速目标的真实节点 tag（排除组名与 direct）。
  List<String> _collectExpandedTags(
    List<ProxyGroup> groups,
    Map<String, ProxyGroup> groupByName,
  ) {
    final tags = <String>{};
    for (final group in groups) {
      if (!_expandedGroups.contains(group.name)) continue;
      for (final tag in group.all) {
        if (tag == 'direct' || groupByName.containsKey(tag)) continue;
        tags.add(tag);
      }
    }
    return tags.toList();
  }

  /// 当前搜索命中的真实节点 tag；关键词为空时不提供该操作。
  List<String> _collectSearchTags(
    List<ProxyGroup> groups,
    Map<String, ProxyGroup> groupByName,
    String query,
    Map<String, ProxyNode> nodeByTag,
  ) {
    if (query.isEmpty) return const <String>[];
    final tags = <String>{};
    for (final group in groups) {
      for (final tag in group.all) {
        if (tag == 'direct' || groupByName.containsKey(tag)) continue;
        if (_matchesQuery(nodeByTag[tag], tag, query)) {
          tags.add(tag);
        }
      }
    }
    return tags.toList();
  }
}

/// 工具带里的测速按钮：批量测速进行中时统一禁用，主按钮显示进度圈。
class _LatencyTestButton extends StatelessWidget {
  const _LatencyTestButton({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.busy,
    required this.onTap,
    this.showProgress = false,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final bool busy;
  final VoidCallback? onTap;
  final bool showProgress;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final enabled = !busy && onTap != null;

    return Tooltip(
      message: tooltip,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: MeridianRadius.rSm,
            onTap: enabled ? onTap : null,
            child: AnimatedContainer(
              duration: MeridianMotion.duration(context, MeridianMotion.short2),
              curve: MeridianMotion.standard,
              padding: const EdgeInsets.symmetric(
                horizontal: MeridianSpace.sm,
                vertical: MeridianSpace.xs,
              ),
              decoration: BoxDecoration(
                color: mc.surface,
                borderRadius: MeridianRadius.rSm,
                border: Border.all(color: mc.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (busy && showProgress)
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        valueColor: AlwaysStoppedAnimation<Color>(mc.accent),
                      ),
                    )
                  else
                    Icon(
                      icon,
                      size: MeridianIconSize.sm,
                      color: enabled ? mc.accent : mc.inkMuted,
                    ),
                  const SizedBox(width: MeridianSpace.xs),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: MeridianType.label,
                      fontWeight: FontWeight.w500,
                      color: enabled ? mc.inkPrimary : mc.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 策略组卡片头部的轻量图标按钮（编辑 / 删除）。
///
/// 默认 IconButton 的 48px 点击区会把窄卡片头部撑爆，这里收缩到 28px，
/// 仅图标本身可点；窄屏会改用 [_GroupCard] 里的弹出菜单。
class _CardActionIcon extends StatelessWidget {
  const _CardActionIcon({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      icon: Icon(icon, size: MeridianIconSize.sm),
      color: color,
      style: IconButton.styleFrom(
        minimumSize: const Size(28, 28),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

/// 策略组折叠标题栏里的当前出口延迟徽章。
class _GroupLatencyBadge extends StatelessWidget {
  const _GroupLatencyBadge({
    super.key,
    required this.delay,
    required this.testing,
  });

  final int? delay;
  final bool testing;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final hasDelay = delay != null && delay! > 0;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: MeridianSpace.xs,
        vertical: MeridianSpace.xxs,
      ),
      decoration: BoxDecoration(
        color: mc.latencyBg(delay),
        borderRadius: MeridianRadius.rSm,
        border: Border.all(
          color: hasDelay
              ? mc.latencyColor(delay).withValues(alpha: 0.3)
              : mc.borderSubtle,
        ),
      ),
      child: testing
          ? SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.6,
                valueColor: AlwaysStoppedAnimation<Color>(mc.accent),
              ),
            )
          : Text(
              hasDelay ? '$delay ms' : '未测速',
              style: MeridianTheme.tabular(
                size: MeridianType.label,
                weight: FontWeight.w600,
                color: mc.latencyColor(delay),
              ),
            ),
    );
  }
}

/// 节点卡片上的协议 / 安全 / 传输角标条。
class _NodeBadgeStrip extends StatelessWidget {
  const _NodeBadgeStrip({required this.badges});

  final List<NodeBadge> badges;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final isGlass = context.isLiquidGlass;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Wrap(
      spacing: MeridianSpace.xxs,
      runSpacing: MeridianSpace.xxs,
      children: [
        for (final badge in badges)
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: MeridianSpace.xs,
              vertical: MeridianSpace.xxs,
            ),
            decoration: BoxDecoration(
              color: switch (badge.kind) {
                NodeBadgeKind.protocol => mc.accentSoft,
                NodeBadgeKind.security => mc.signalUpSoft,
                NodeBadgeKind.transport => isGlass
                    ? (isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.white.withValues(alpha: 0.52))
                    : mc.surface,
              },
              borderRadius: MeridianRadius.rSm,
            ),
            child: Text(
              badge.label,
              style: MeridianTheme.tabular(
                size: MeridianType.label,
                weight: FontWeight.w600,
                height: 1.1,
                color: switch (badge.kind) {
                  NodeBadgeKind.protocol => mc.accent,
                  NodeBadgeKind.security => mc.signalUp,
                  NodeBadgeKind.transport => mc.inkSecondary,
                },
              ),
            ),
          ),
      ],
    );
  }
}

/// 策略组卡片头部：可展开/收起、点击图标可自定义图标、支持单组测速与编辑/删除。
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.controller,
    required this.group,
    required this.expanded,
    required this.onToggle,
    this.onEnterReorder,
    this.customGroup,
    this.onEdit,
    this.onDelete,
  });

  final AppController controller;
  final ProxyGroup group;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback? onEnterReorder;
  final CustomStrategyGroup? customGroup;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  Future<void> _pickIcon(BuildContext context) async {
    final picked = await showStrategyGroupIconPickerDialog(
      context,
      groupName: group.name,
      currentKey: controller.strategyGroupIconKey(group.name),
    );
    if (picked != null) {
      await controller.setStrategyGroupIcon(group.name, picked);
    }
  }

  Listenable _nowLatencyListenable() {
    final nowTag = group.now;
    final groupsByName = controller.displayGroupByName;
    if (!groupsByName.containsKey(nowTag)) {
      return controller.nodeLatency.listenableForTag(nowTag);
    }
    final leaf = controller.resolveEffectiveLeafTag(
      nowTag,
      groupsByName: groupsByName,
    );
    if (leaf == nowTag) {
      return controller.nodeLatency.listenableForTag(nowTag);
    }
    return Listenable.merge([
      controller.nodeLatency.listenableForTag(nowTag),
      controller.nodeLatency.listenableForTag(leaf),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final custom = customGroup;
    final customIconKey = controller.strategyGroupIconKey(group.name);

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: ValueKey('group-header-${group.name}'),
        borderRadius: BorderRadius.vertical(
          top: const Radius.circular(16),
          bottom: expanded ? Radius.zero : const Radius.circular(16),
        ),
        onTap: onToggle,
        onLongPress: onEnterReorder,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            MeridianSpace.md,
            MeridianSpace.sm,
            MeridianSpace.sm,
            MeridianSpace.sm,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // 360×800 下卡片只有 ~316px，操作图标 + 类型胶囊会把
              // 名称与当前出口压到溢出。窄卡片收起类型胶囊，把编辑 / 删除
              // 收进菜单，保证「自定义」徽章、测速按钮与当前出口始终可见。
              final compact = constraints.maxWidth < 340;
              return Row(
                children: [
                  Tooltip(
                    message: '点击设置策略组图标',
                    child: InkWell(
                      key: ValueKey('group-icon-${group.name}'),
                      borderRadius: MeridianRadius.rMd,
                      onTap: () => _pickIcon(context),
                      child: StrategyGroupAvatar(
                        tag: group.name,
                        customIconKey: customIconKey,
                        groupType: group.type,
                        size: 40,
                        borderRadius: MeridianRadius.md,
                        backgroundColor: mc.accentSoft,
                        iconColor: mc.accent,
                        borderColor: mc.accent.withValues(alpha: 0.22),
                        useTagFallback: false,
                      ),
                    ),
                  ),
                  const SizedBox(width: MeridianSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                group.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: MeridianType.title,
                                  fontWeight: FontWeight.w700,
                                  color: mc.inkPrimary,
                                ),
                              ),
                            ),
                            if (custom != null) ...[
                              const SizedBox(width: MeridianSpace.xs),
                              MeridianPill(
                                key: ValueKey('custom-badge-${group.name}'),
                                text: '自定义',
                                fg: mc.accent,
                                bg: mc.accentSoft,
                                borderColor: mc.accent.withValues(alpha: 0.3),
                                mono: false,
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: MeridianSpace.xxs),
                        // 折叠态也直接给出「当前选中节点 + 延迟徽章」，
                        // 移动端无需展开即可确认当前出口与连通性。
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                group.now,
                                key: ValueKey('group-now-${group.name}'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MeridianTheme.mono(
                                  size: MeridianType.caption,
                                  color: mc.inkSecondary,
                                ),
                              ),
                            ),
                            const SizedBox(width: MeridianSpace.xs),
                            ActiveListenableBuilder(
                              listenable: _nowLatencyListenable(),
                              builder: (context, _) {
                                final delay = controller.latencyForTag(
                                  group.now,
                                );
                                return _GroupLatencyBadge(
                                  key: ValueKey('group-latency-${group.name}'),
                                  delay: delay,
                                  testing: controller.isTestingTag(group.now),
                                );
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  ActiveListenableBuilder(
                    listenable: controller.nodeLatency.listenableForTag(
                      group.name,
                    ),
                    builder: (context, _) {
                      final testing = controller.isTestingGroup(group.name);
                      if (testing) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: MeridianSpace.xs,
                          ),
                          child: SizedBox(
                            key: ValueKey('test-group-${group.name}'),
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                mc.accent,
                              ),
                            ),
                          ),
                        );
                      }
                      return _CardActionIcon(
                        key: ValueKey('test-group-${group.name}'),
                        icon: Icons.speed_rounded,
                        tooltip: '测试本组延迟',
                        color: mc.accent,
                        onTap: () => controller.testGroupDelay(group),
                      );
                    },
                  ),
                  if (custom != null && compact)
                    PopupMenuButton<String>(
                      key: ValueKey('custom-group-menu-${group.name}'),
                      tooltip: '策略组操作',
                      padding: EdgeInsets.zero,
                      iconSize: MeridianIconSize.md,
                      onSelected: (value) {
                        if (value == 'edit') onEdit?.call();
                        if (value == 'delete') onDelete?.call();
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          key: ValueKey('edit-group-${group.name}'),
                          value: 'edit',
                          child: const Text('编辑策略组'),
                        ),
                        PopupMenuItem(
                          key: ValueKey('delete-group-${group.name}'),
                          value: 'delete',
                          child: const Text('删除策略组'),
                        ),
                      ],
                    )
                  else if (custom != null) ...[
                    _CardActionIcon(
                      key: ValueKey('edit-group-${group.name}'),
                      icon: Icons.edit_rounded,
                      tooltip: '编辑策略组',
                      color: mc.inkSecondary,
                      onTap: onEdit,
                    ),
                    const SizedBox(width: MeridianSpace.xxs),
                    _CardActionIcon(
                      key: ValueKey('delete-group-${group.name}'),
                      icon: Icons.delete_rounded,
                      tooltip: '删除策略组',
                      color: mc.danger,
                      onTap: onDelete,
                    ),
                  ],
                  SizedBox(width: compact ? MeridianSpace.xxs : MeridianSpace.xs),
                  if (!compact)
                    Builder(
                      builder: (context) {
                        final isGlass = context.isLiquidGlass;
                        final isDark =
                            Theme.of(context).brightness == Brightness.dark;
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: MeridianSpace.xs,
                            vertical: MeridianSpace.xxs,
                          ),
                          decoration: BoxDecoration(
                            color: isGlass
                                ? (isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : Colors.white.withValues(alpha: 0.48))
                                : mc.surfaceRecessed,
                            borderRadius: MeridianRadius.rSm,
                            border: Border.all(
                              color: isGlass
                                  ? (isDark
                                        ? Colors.white.withValues(alpha: 0.14)
                                        : Colors.white.withValues(alpha: 0.72))
                                  : mc.borderSubtle,
                            ),
                          ),
                          child: Text(
                            group.type,
                            style: MeridianTheme.tabular(
                              size: MeridianType.label,
                              weight: FontWeight.w600,
                              color: mc.inkSecondary,
                            ),
                          ),
                        );
                      },
                    ),
                  const SizedBox(width: MeridianSpace.xxs),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0.0,
                    duration: MeridianMotion.duration(
                      context,
                      MeridianMotion.medium1,
                    ),
                    curve: MeridianMotion.emphasizedDecelerate,
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: MeridianIconSize.md,
                      color: mc.inkMuted,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 策略组展开区底部：成员数量与单组测速入口。
class _GroupFooter extends StatelessWidget {
  const _GroupFooter({required this.controller, required this.group});

  final AppController controller;
  final ProxyGroup group;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final targets = controller.resolveTestableTagsForGroup(group);

    return Row(
      children: [
        Text(
          '共 ${group.all.length} 个成员',
          style: MeridianTheme.tabular(size: 12, color: mc.inkMuted),
        ),
        const Spacer(),
        ActiveListenableBuilder(
          listenable: controller.nodeLatency,
          builder: (context, _) {
            final testing =
                controller.isTestingGroup(group.name) ||
                controller.isBatchTesting;
            return Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: MeridianRadius.rSm,
                onTap: testing || targets.isEmpty
                    ? null
                    : () => controller.testGroupDelay(group),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: MeridianSpace.xs,
                    vertical: MeridianSpace.xxs,
                  ),
                  decoration: BoxDecoration(
                    color: context.isLiquidGlass
                        ? (Theme.of(context).brightness == Brightness.dark
                              ? Colors.white.withValues(alpha: 0.08)
                              : Colors.white.withValues(alpha: 0.48))
                        : mc.surfaceRecessed,
                    borderRadius: MeridianRadius.rSm,
                    border: Border.all(
                      color: context.isLiquidGlass
                          ? (Theme.of(context).brightness == Brightness.dark
                                ? Colors.white.withValues(alpha: 0.14)
                                : Colors.white.withValues(alpha: 0.72))
                          : mc.borderSubtle,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (testing)
                        SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.6,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              mc.accent,
                            ),
                          ),
                        )
                      else
                        Icon(
                          Icons.network_check_rounded,
                          size: MeridianIconSize.xs,
                          color: mc.inkSecondary,
                        ),
                      const SizedBox(width: MeridianSpace.xxs),
                      Text(
                        testing ? '测速中...' : '测速本组',
                        style: TextStyle(
                          fontSize: MeridianType.label,
                          fontWeight: FontWeight.w500,
                          color: mc.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// 单个策略组卡片：头部可展开/收起、点击图标可自定义图标、头部支持单组测速。
class _GroupCard extends StatelessWidget {
  const _GroupCard({
    super.key,
    required this.controller,
    required this.group,
    required this.members,
    required this.groupByName,
    required this.nodeByTag,
    required this.expanded,
    required this.onToggle,
    this.onEnterReorder,
    this.customGroup,
    this.onEdit,
    this.onDelete,
  });

  final AppController controller;
  final ProxyGroup group;
  final List<String> members;
  final Map<String, ProxyGroup> groupByName;
  final Map<String, ProxyNode> nodeByTag;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback? onEnterReorder;

  /// 非空表示这是用户在 App 内创建的策略组，卡片显示「自定义」徽章
  /// 与编辑 / 删除入口；订阅自带的组只读。
  final CustomStrategyGroup? customGroup;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;

    return ClipRRect(
      borderRadius: BorderRadius.circular(MeridianTheme.radiusCard),
      child: MeridianCard(
        surface: MeridianCardSurface.solid,
        padding: EdgeInsets.zero,
        radius: MeridianTheme.radiusCard,
        highlighted: expanded,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _GroupHeader(
              controller: controller,
              group: group,
              expanded: expanded,
              onToggle: onToggle,
              onEnterReorder: onEnterReorder,
              customGroup: customGroup,
              onEdit: onEdit,
              onDelete: onDelete,
            ),
            MeridianExpandable(
              expanded: expanded,
              unmountWhenCollapsed: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Divider(height: 1, thickness: 1, color: mc.borderSubtle),
                  Padding(
                    padding: MeridianSpace.cardPadding,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildMembers(),
                        const SizedBox(height: MeridianSpace.sm),
                        _GroupFooter(controller: controller, group: group),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMembers() {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 让成员随可用空间换列，展开组时不在旁边留下整列空白。
        const gap = _NodesScreenState._memberGap;
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final columns =
            ((constraints.maxWidth + gap) /
                    (_NodesScreenState._memberMinWidth * scale + gap))
                .floor()
                .clamp(1, 5);
        final tileWidth =
            (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final tag in members)
              SizedBox(
                width: tileWidth,
                child: _MemberTile(
                  key: ValueKey('member-${group.name}-$tag'),
                  controller: controller,
                  group: group,
                  tag: tag,
                  node: nodeByTag[tag],
                  isGroupTag: groupByName.containsKey(tag),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 展开区里的成员小块：tag、次要信息与局部监听的延迟胶囊（无整块重绘开销）。
class _MemberTile extends StatelessWidget {
  const _MemberTile({
    super.key,
    required this.controller,
    required this.group,
    required this.tag,
    required this.node,
    required this.isGroupTag,
  });

  final AppController controller;
  final ProxyGroup group;
  final String tag;
  final ProxyNode? node;
  final bool isGroupTag;

  String _subtitle({required bool hasBadges}) {
    if (tag == 'direct') return '直连';
    if (isGroupTag) return '策略组';
    final current = node;
    if (current == null) return '出站';
    final protocol = current.displayProtocol;
    if (current.server.isEmpty) return protocol;
    // 下方已有协议/传输徽章时直接展示服务器地址，避免重复打印协议名。
    return hasBadges ? current.server : '$protocol · ${current.server}';
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final colorScheme = Theme.of(context).colorScheme;
    final selected = group.now == tag;
    // 只有 Selector 组允许切换成员；URLTest 的成员只读，但可单独测速。
    final selectable = group.isSelectable;
    final current = node;
    final badges = (current != null && !isGroupTag)
        ? _cachedBadgesForNode(current)
        : const <NodeBadge>[];
    final motionShort = MeridianMotion.duration(context, MeridianMotion.short2);
    final isGlass = context.isLiquidGlass;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selectedFill = isGlass
        ? mc.accent.withValues(alpha: isDark ? 0.22 : 0.14)
        : Color.alphaBlend(
            colorScheme.primaryContainer.withValues(alpha: 0.72),
            colorScheme.surfaceContainerLow,
          );
    final unselectedFill = isGlass
        ? (isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.white.withValues(alpha: 0.42))
        : colorScheme.surfaceContainerLow;
    final unselectedBorder = isGlass
        ? (isDark
              ? Colors.white.withValues(alpha: 0.12)
              : Colors.white.withValues(alpha: 0.65))
        : colorScheme.outlineVariant;

    return Semantics(
      selected: selected,
      button: selectable,
      child: Material(
        type: MaterialType.transparency,
        child: AnimatedContainer(
          duration: motionShort,
          curve: MeridianMotion.standard,
          decoration: BoxDecoration(
            color: selected ? selectedFill : unselectedFill,
            borderRadius: MeridianRadius.rMd,
            border: Border.all(
              color: selected ? mc.accent : unselectedBorder,
              width: selected
                  ? MeridianElevation.focusBorderWidth
                  : MeridianElevation.cardBorderWidth,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: MeridianRadius.rMd,
            hoverColor: selectable ? mc.surfaceHover : Colors.transparent,
            onTap: selectable
                ? () => controller.selectOutbound(
                    groupName: group.name,
                    outboundTag: tag,
                  )
                : null,
            child: Container(
              constraints: const BoxConstraints(minHeight: 96),
              padding: const EdgeInsets.symmetric(
                horizontal: MeridianSpace.sm,
                vertical: MeridianSpace.sm,
              ),
              child: Row(
                children: [
                  if (selectable) ...[
                    AnimatedSwitcher(
                      duration: motionShort,
                      transitionBuilder: (child, animation) =>
                          ScaleTransition(
                            scale: animation.drive(
                              CurveTween(curve: MeridianMotion.standard),
                            ),
                            child: FadeTransition(
                              opacity: animation,
                              child: child,
                            ),
                          ),
                      child: Icon(
                        selected
                            ? Icons.check_circle_rounded
                            : Icons.radio_button_unchecked_rounded,
                        key: ValueKey<bool>(selected),
                        size: MeridianIconSize.md,
                        color: selected ? mc.accent : mc.borderStrong,
                      ),
                    ),
                    const SizedBox(width: MeridianSpace.xs),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Builder(
                          builder: (context) {
                            final memberFlagCode = resolveRegionCodeForGroup(tag);
                            final displayTag = memberFlagCode == null
                                ? tag
                                : _stripRedundantCountryPrefix(
                                    tag,
                                    memberFlagCode,
                                  );
                            final tagText = Text(
                              displayTag,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: MeridianType.body,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                color: mc.inkPrimary,
                              ),
                            );
                            if (memberFlagCode == null) return tagText;
                            return Row(
                              children: [
                                RegionFlagBadge(
                                  regionCode: memberFlagCode,
                                  size: 18,
                                  borderRadius: MeridianRadius.xs,
                                ),
                                const SizedBox(width: MeridianSpace.xs),
                                Expanded(child: tagText),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: MeridianSpace.xxs),
                        Text(
                          _subtitle(hasBadges: badges.isNotEmpty),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeridianTheme.tabular(
                            size: MeridianType.caption,
                            color: mc.inkMuted,
                          ),
                        ),
                        if (badges.isNotEmpty) ...[
                          const SizedBox(height: MeridianSpace.xxs),
                          _NodeBadgeStrip(badges: badges),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: MeridianSpace.xs),
                  ActiveListenableBuilder(
                    listenable: () {
                      if (!isGroupTag) {
                        return controller.nodeLatency.listenableForTag(tag);
                      }
                      final leaf = controller.resolveEffectiveLeafTag(
                        tag,
                        groupsByName: controller.displayGroupByName,
                      );
                      if (leaf == tag) {
                        return controller.nodeLatency.listenableForTag(tag);
                      }
                      return Listenable.merge([
                        controller.nodeLatency.listenableForTag(tag),
                        controller.nodeLatency.listenableForTag(leaf),
                      ]);
                    }(),
                    builder: (context, _) {
                      final delay = controller.latencyForTag(tag);
                      final testing = controller.isTestingTag(tag);
                      return InkWell(
                        borderRadius: MeridianRadius.rSm,
                        onTap: () => controller.testNodeDelay(tag),
                        child: AnimatedContainer(
                          duration: motionShort,
                          curve: MeridianMotion.standard,
                          padding: const EdgeInsets.symmetric(
                            horizontal: MeridianSpace.xs,
                            vertical: MeridianSpace.xxs,
                          ),
                          decoration: BoxDecoration(
                            color: mc.latencyBg(delay),
                            borderRadius: MeridianRadius.rSm,
                            border: Border.all(
                              color: delay != null
                                  ? mc.latencyColor(delay).withValues(alpha: 0.3)
                                  : mc.borderSubtle,
                            ),
                          ),
                          child: AnimatedSwitcher(
                            duration: motionShort,
                            child: testing
                                ? SizedBox(
                                    key: const ValueKey<String>('testing'),
                                    width: 12,
                                    height: 12,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 1.6,
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                        mc.accent,
                                      ),
                                    ),
                                  )
                                : Text(
                                    delay != null ? '$delay ms' : '测速',
                                    key: ValueKey<String>('delay-$delay'),
                                    style: MeridianTheme.tabular(
                                      size: MeridianType.label,
                                      weight: FontWeight.w600,
                                      color: mc.latencyColor(delay),
                                    ),
                                  ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 当国旗徽章已展示两位地区代码时，去除紧跟的非 ASCII 地区名称前的重复前缀
/// （如 `JP 日本` → `日本`），保留 `JP AWS日本01`、`JP-01` 等具体节点命名。
String _stripRedundantCountryPrefix(String tag, String regionCode) {
  final code = regionCode.trim();
  if (code.length != 2) return tag;
  final pattern = RegExp(
    '^${RegExp.escape(code)}\\s+([^\\x00-\\x7F].*)\$',
    caseSensitive: false,
  );
  final match = pattern.firstMatch(tag.trimLeft());
  if (match == null) return tag;
  return match.group(1) ?? tag;
}
