import 'package:flutter/material.dart';

import '../../core/config/node_badge.dart';
import '../../core/models/proxy_node.dart';
import '../../core/models/strategy_group_config.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';
import '../widgets/meridian_dialog.dart';
import '../widgets/strategy_group_editor_dialog.dart';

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

class _NodesScreenState extends State<NodesScreen> {
  String _searchQuery = '';
  _NodeSortMode _sortMode = _NodeSortMode.original;
  bool _sortHovered = false;

  /// 展开的组名。默认优先展开 `connect`（分组模板主出站组），
  /// 其次 `proxy`，都没有时展开第一组。
  final Set<String> _expandedGroups = <String>{};
  bool _expansionInitialized = false;

  /// 隐藏已测速超时 / 不可用的节点。未测速节点保持可见，避免刚导入订阅
  /// 时整页空白；判断依据是「测速结束后仍没有有效延迟」或延迟 <= 0。
  bool _hideUnavailable = false;
  final Set<String> _failedTags = <String>{};
  final Set<String> _probingTags = <String>{};

  @override
  void initState() {
    super.initState();
    widget.controller.nodeLatency.addListener(_onLatencyChanged);
  }

  @override
  void didUpdateWidget(covariant NodesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.nodeLatency.removeListener(_onLatencyChanged);
      widget.controller.nodeLatency.addListener(_onLatencyChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.nodeLatency.removeListener(_onLatencyChanged);
    super.dispose();
  }

  /// NodeLatencyNotifier 只有「延迟表 + 测速中」两个状态：测速结束时延迟
  /// 被清空就说明该节点超时 / 不可用。这里跟踪测速前后状态并记录失败集合，
  /// 供「隐藏超时节点」过滤使用。
  void _onLatencyChanged() {
    final ctrl = widget.controller;
    var changed = false;
    for (final node in ctrl.activeNodes) {
      final tag = node.tag;
      if (ctrl.isTestingTag(tag)) {
        _probingTags.add(tag);
        continue;
      }
      final delay = ctrl.latencyForTag(tag);
      if (_probingTags.remove(tag)) {
        if (delay == null) {
          if (_failedTags.add(tag)) changed = true;
        } else if (_failedTags.remove(tag)) {
          changed = true;
        }
      }
      if (delay != null && _failedTags.remove(tag)) changed = true;
    }
    if (changed && mounted) setState(() {});
  }

  /// 已测速失败的节点（无有效延迟）。未测速的节点返回 false。
  bool _isUnavailable(String tag) {
    final delay = widget.controller.latencyForTag(tag);
    return _failedTags.contains(tag) || (delay != null && delay <= 0);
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
              fontSize: 13,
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
    final ctrl = widget.controller;
    final groups = ctrl.displayGroups;

    if (groups.isEmpty) {
      return const MeridianEmptyState(
        icon: Icons.hub_outlined,
        title: '当前配置暂无可用节点组',
        subtitle: '请前往「订阅与配置」导入远程订阅或分享链接后重试',
      );
    }

    _ensureDefaultExpansion(groups);

    // 延迟表随测速高频变化；只让本页跟随延迟 Notifier，组与配置文件仍由
    // 外层页面监听 AppController。
    return ListenableBuilder(
      listenable: ctrl.nodeLatency,
      builder: (context, _) {
        final mc = context.mc;
        final query = _searchQuery.trim().toLowerCase();
        final groupNames = groups.map((g) => g.name).toSet();

        // 搜索时只保留有命中的组，并让它们全部展开；排序只作用于展开区成员。
        final visibleGroups = <({ProxyGroup group, List<String> members})>[];
        for (final group in groups) {
          final members = group.all.where((tag) {
            if (!_matchesQuery(ctrl.findNodeByTag(tag), tag, query)) {
              return false;
            }
            if (_hideUnavailable && _isUnavailable(tag)) return false;
            return true;
          }).toList();
          if ((query.isNotEmpty || _hideUnavailable) && members.isEmpty) {
            continue;
          }
          _sortMembers(members, ctrl);
          visibleGroups.add((group: group, members: members));
        }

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
              ),
              const SizedBox(height: 12),
              _buildToolbar(mc, groups, query, groupNames),
              const SizedBox(height: 12),
              Expanded(
                child: visibleGroups.isEmpty
                    ? const MeridianEmptyState(
                        icon: Icons.search_off_rounded,
                        title: '没有匹配的节点',
                        subtitle: '尝试清空搜索关键词，节点名称、协议与域名都会参与匹配',
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          // 卡片按窗口宽度分 3 / 2 / 1 列，组数少于最大列数时收紧列数，
                          // 避免 2 个策略组在宽屏下右侧留出大片空列并提前截断主机名。
                          final maxCols = constraints.maxWidth >= 1200
                              ? 3
                              : (constraints.maxWidth >= 760 ? 2 : 1);
                          final cols = visibleGroups.length < maxCols
                              ? visibleGroups.length
                              : maxCols;
                          const gap = 12.0;
                          final cardWidth = cols == 1
                              ? constraints.maxWidth
                              : (constraints.maxWidth - gap * (cols - 1)) /
                                    cols;

                          return SingleChildScrollView(
                            child: Wrap(
                              spacing: gap,
                              runSpacing: gap,
                              crossAxisAlignment: WrapCrossAlignment.start,
                              children: [
                                for (final entry in visibleGroups)
                                  SizedBox(
                                    width: cardWidth,
                                    child: _GroupCard(
                                      key: ValueKey(
                                        'group-card-${entry.group.name}',
                                      ),
                                      controller: ctrl,
                                      group: entry.group,
                                      members: entry.members,
                                      groupNames: groupNames,
                                      customGroup:
                                          ctrl.findCustomStrategyGroupByTag(
                                            entry.group.name,
                                          ),
                                      onEdit: () {
                                        final group =
                                            ctrl.findCustomStrategyGroupByTag(
                                              entry.group.name,
                                            );
                                        if (group != null) _openEditGroup(group);
                                      },
                                      onDelete: () {
                                        final group =
                                            ctrl.findCustomStrategyGroupByTag(
                                              entry.group.name,
                                            );
                                        if (group != null) {
                                          _confirmDeleteGroup(group);
                                        }
                                      },
                                      expanded:
                                          query.isNotEmpty ||
                                          _expandedGroups.contains(
                                            entry.group.name,
                                          ),
                                      onToggle: () =>
                                          _toggleGroup(entry.group.name),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildToolbar(
    MeridianColors mc,
    List<ProxyGroup> groups,
    String query,
    Set<String> groupNames,
  ) {
    final ctrl = widget.controller;
    final busy = ctrl.isBatchTesting;
    final expandedTags = _collectExpandedTags(groups, groupNames);
    final searchTags = _collectSearchTags(groups, groupNames, query);

    return Wrap(
      spacing: 10,
      runSpacing: 10,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 300,
          child: TextField(
            onChanged: (v) => setState(() => _searchQuery = v),
            style: TextStyle(fontSize: 13, color: mc.inkPrimary),
            decoration: InputDecoration(
              hintText: '搜索节点名称、协议或域名...',
              hintStyle: TextStyle(fontSize: 13, color: mc.inkMuted),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              prefixIcon: Icon(
                Icons.search_rounded,
                size: 16,
                color: mc.inkMuted,
              ),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 36,
                minHeight: 36,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(9),
                borderSide: BorderSide(color: mc.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(9),
                borderSide: BorderSide(color: mc.accent, width: 1.4),
              ),
            ),
          ),
        ),
        // 测速拆分 + 隐藏超时节点：与搜索 / 排序同处一条工具带。
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              key: const ValueKey('add-strategy-group'),
              onPressed: _openCreateGroup,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text(
                '新增策略组',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
            ),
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
              tooltip: expandedTags.isEmpty ? '当前没有展开的策略组' : '仅测当前展开策略组内的节点',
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
                        fontSize: 13,
                        color: m == _sortMode ? mc.accent : mc.inkPrimary,
                      ),
                    ),
                  ),
                )
                .toList(),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              decoration: BoxDecoration(
                color: _sortHovered ? mc.surfaceHover : mc.surface,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: _sortHovered ? mc.borderStrong : mc.border,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.sort_rounded,
                    size: 15,
                    color: _sortHovered ? mc.accent : mc.inkSecondary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _sortMode.label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: mc.inkPrimary,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(Icons.expand_more_rounded, size: 15, color: mc.inkMuted),
                ],
              ),
            ),
          ),
        ),
      ],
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
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            decoration: BoxDecoration(
              color: active ? mc.accentSoft : mc.surface,
              borderRadius: BorderRadius.circular(9),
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
                  size: 15,
                  color: active ? mc.accent : mc.inkSecondary,
                ),
                const SizedBox(width: 6),
                Text(
                  '隐藏超时',
                  style: TextStyle(
                    fontSize: 13,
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
    Set<String> groupNames,
  ) {
    final tags = <String>{};
    for (final group in groups) {
      if (!_expandedGroups.contains(group.name)) continue;
      for (final tag in group.all) {
        if (tag == 'direct' || groupNames.contains(tag)) continue;
        tags.add(tag);
      }
    }
    return tags.toList();
  }

  /// 当前搜索命中的真实节点 tag；关键词为空时不提供该操作。
  List<String> _collectSearchTags(
    List<ProxyGroup> groups,
    Set<String> groupNames,
    String query,
  ) {
    if (query.isEmpty) return const <String>[];
    final tags = <String>{};
    for (final group in groups) {
      for (final tag in group.all) {
        if (tag == 'direct' || groupNames.contains(tag)) continue;
        if (_matchesQuery(widget.controller.findNodeByTag(tag), tag, query)) {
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
            borderRadius: BorderRadius.circular(9),
            onTap: enabled ? onTap : null,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: mc.surface,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: mc.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (busy && showProgress)
                    SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        valueColor: AlwaysStoppedAnimation<Color>(mc.accent),
                      ),
                    )
                  else
                    Icon(
                      icon,
                      size: 15,
                      color: enabled ? mc.accent : mc.inkMuted,
                    ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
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
      icon: Icon(icon, size: 15),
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
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
      decoration: BoxDecoration(
        color: mc.latencyBg(delay),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: hasDelay
              ? mc.latencyColor(delay).withValues(alpha: 0.3)
              : mc.borderSubtle,
        ),
      ),
      child: testing
          ? SizedBox(
              width: 11,
              height: 11,
              child: CircularProgressIndicator(
                strokeWidth: 1.6,
                valueColor: AlwaysStoppedAnimation<Color>(mc.accent),
              ),
            )
          : Text(
              hasDelay ? '$delay ms' : '未测速',
              style: MeridianTheme.mono(
                size: 10.5,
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
    return Wrap(
      spacing: 4,
      runSpacing: 3,
      children: [
        for (final badge in badges)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: switch (badge.kind) {
                NodeBadgeKind.protocol => mc.accentSoft,
                NodeBadgeKind.security => mc.signalUpSoft,
                NodeBadgeKind.transport => mc.surface,
              },
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: switch (badge.kind) {
                  NodeBadgeKind.protocol => mc.accent.withValues(alpha: 0.3),
                  NodeBadgeKind.security => mc.signalUp.withValues(alpha: 0.3),
                  NodeBadgeKind.transport => mc.borderSubtle,
                },
              ),
            ),
            child: Text(
              badge.label,
              style: MeridianTheme.mono(
                size: 8.5,
                weight: FontWeight.w600,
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

/// 单个策略组卡片：头部可展开/收起，展开区列出成员小块。
class _GroupCard extends StatefulWidget {
  const _GroupCard({
    super.key,
    required this.controller,
    required this.group,
    required this.members,
    required this.groupNames,
    required this.expanded,
    required this.onToggle,
    this.customGroup,
    this.onEdit,
    this.onDelete,
  });

  final AppController controller;
  final ProxyGroup group;
  final List<String> members;
  final Set<String> groupNames;
  final bool expanded;
  final VoidCallback onToggle;

  /// 非空表示这是用户在 App 内创建的策略组，卡片显示「自定义」徽章
  /// 与编辑 / 删除入口；订阅自带的组只读。
  final CustomStrategyGroup? customGroup;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  State<_GroupCard> createState() => _GroupCardState();
}

class _GroupCardState extends State<_GroupCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final group = widget.group;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        decoration: BoxDecoration(
          color: mc.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _hovered ? mc.borderStrong : mc.border),
          boxShadow: MeridianTheme.cardShadowFor(mc),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(mc, group),
            if (widget.expanded) ...[
              Divider(height: 1, thickness: 1, color: mc.borderSubtle),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildMembers(mc),
                    const SizedBox(height: 10),
                    _buildFooter(mc),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(MeridianColors mc, ProxyGroup group) {
    final isSelector = group.isSelectable;
    final custom = widget.customGroup;

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: ValueKey('group-header-${group.name}'),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
        onTap: widget.onToggle,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // 360×800 下卡片只有 ~316px，两个操作图标 + 类型胶囊会把
              // 名称与当前出口压到溢出。窄卡片收起类型胶囊，把编辑 / 删除
              // 收进菜单，保证「自定义」徽章与当前出口始终可见。
              final compact = constraints.maxWidth < 320;
              return Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: mc.accentSoft,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: mc.accent.withValues(alpha: 0.22),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      isSelector
                          ? Icons.alt_route_rounded
                          : Icons.speed_rounded,
                      size: 19,
                      color: mc.accent,
                    ),
                  ),
                  const SizedBox(width: 11),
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
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: mc.inkPrimary,
                                ),
                              ),
                            ),
                            if (custom != null) ...[
                              const SizedBox(width: 6),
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
                        const SizedBox(height: 3),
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
                                  size: 11.5,
                                  color: mc.inkSecondary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            ListenableBuilder(
                              listenable: widget.controller.nodeLatency,
                              builder: (context, _) {
                                final delay = widget.controller.latencyForTag(
                                  group.now,
                                );
                                return _GroupLatencyBadge(
                                  key: ValueKey(
                                    'group-latency-${group.name}',
                                  ),
                                  delay: delay,
                                  testing: widget.controller.isTestingTag(
                                    group.now,
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (custom != null && compact)
                    PopupMenuButton<String>(
                      key: ValueKey('custom-group-menu-${group.name}'),
                      tooltip: '策略组操作',
                      padding: EdgeInsets.zero,
                      iconSize: 18,
                      onSelected: (value) {
                        if (value == 'edit') widget.onEdit?.call();
                        if (value == 'delete') widget.onDelete?.call();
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
                      icon: Icons.edit_outlined,
                      tooltip: '编辑策略组',
                      color: mc.inkSecondary,
                      onTap: widget.onEdit,
                    ),
                    const SizedBox(width: 2),
                    _CardActionIcon(
                      key: ValueKey('delete-group-${group.name}'),
                      icon: Icons.delete_outline_rounded,
                      tooltip: '删除策略组',
                      color: mc.danger,
                      onTap: widget.onDelete,
                    ),
                  ],
                  SizedBox(width: compact ? 2 : 8),
                  if (!compact)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: mc.surfaceRecessed,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: mc.borderSubtle),
                      ),
                      child: Text(
                        group.type,
                        style: MeridianTheme.mono(
                          size: 10.5,
                          weight: FontWeight.w600,
                          color: mc.inkSecondary,
                        ),
                      ),
                    ),
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: widget.expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: 20,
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

  Widget _buildMembers(MeridianColors mc) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 卡片够宽时成员排两列，窄卡片单列，避免标签被挤成省略号。
        final tileWidth = constraints.maxWidth >= 380
            ? (constraints.maxWidth - 8) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final tag in widget.members)
              SizedBox(
                width: tileWidth,
                child: _MemberTile(
                  key: ValueKey('member-${widget.group.name}-$tag'),
                  controller: widget.controller,
                  group: widget.group,
                  tag: tag,
                  node: widget.controller.findNodeByTag(tag),
                  isGroupTag: widget.groupNames.contains(tag),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildFooter(MeridianColors mc) {
    final ctrl = widget.controller;
    final testing = ctrl.isBatchTesting;
    // 组名与 direct 不是可测速的真实 outbound，传进去会被内核跳过。
    final targets = widget.group.all
        .where((t) => t != 'auto' && t != 'direct')
        .toList();

    return Row(
      children: [
        Text(
          '共 ${widget.group.all.length} 个成员',
          style: MeridianTheme.mono(size: 10.5, color: mc.inkMuted),
        ),
        const Spacer(),
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(7),
            onTap: testing || targets.isEmpty
                ? null
                : () => ctrl.testAllNodesDelay(targets),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: mc.surfaceRecessed,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: mc.borderSubtle),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (testing)
                    SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        valueColor: AlwaysStoppedAnimation<Color>(mc.accent),
                      ),
                    )
                  else
                    Icon(
                      Icons.network_check_rounded,
                      size: 13,
                      color: mc.inkSecondary,
                    ),
                  const SizedBox(width: 5),
                  Text(
                    testing ? '测速中...' : '测速本组',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: mc.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 展开区里的成员小块：tag、次要信息与可点击的延迟胶囊。
class _MemberTile extends StatefulWidget {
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

  @override
  State<_MemberTile> createState() => _MemberTileState();
}

class _MemberTileState extends State<_MemberTile> {
  bool _hovered = false;
  bool _badgeHovered = false;

  String _subtitle({required bool hasBadges}) {
    final tag = widget.tag;
    if (tag == 'direct') return '直连';
    if (widget.isGroupTag) return '策略组';
    final node = widget.node;
    if (node == null) return '出站';
    final protocol = node.displayProtocol;
    if (node.server.isEmpty) return protocol;
    // 下方已有协议/传输徽章时直接展示服务器地址，避免重复打印协议名。
    return hasBadges ? node.server : '$protocol · ${node.server}';
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final ctrl = widget.controller;
    final tag = widget.tag;
    final selected = widget.group.now == tag;
    // 只有 Selector 组允许切换成员；URLTest 的成员只读，但可单独测速。
    final selectable = widget.group.isSelectable;
    final delay = ctrl.latencyForTag(tag);
    final testing = ctrl.isTestingTag(tag);
    final node = widget.node;
    final badges = (node != null && !widget.isGroupTag)
        ? NodeBadgeExtractor.extract(node)
        : const <NodeBadge>[];

    return MouseRegion(
      cursor: selectable ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: selectable
            ? () => ctrl.selectOutbound(
                groupName: widget.group.name,
                outboundTag: tag,
              )
            : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.fromLTRB(9, 7, 7, 7),
          decoration: BoxDecoration(
            color: selected
                ? Color.alphaBlend(
                    mc.accent.withValues(alpha: 0.08),
                    mc.surface,
                  )
                : (_hovered && selectable
                      ? mc.surfaceHover
                      : mc.surfaceRecessed),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: selected
                  ? mc.accent.withValues(alpha: 0.55)
                  : (_hovered && selectable
                        ? mc.borderStrong
                        : mc.borderSubtle),
              width: selected ? 1.15 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tag,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _subtitle(hasBadges: badges.isNotEmpty),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeridianTheme.mono(size: 10, color: mc.inkMuted),
                    ),
                    if (badges.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      _NodeBadgeStrip(badges: badges),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              MouseRegion(
                cursor: SystemMouseCursors.click,
                onEnter: (_) => setState(() => _badgeHovered = true),
                onExit: (_) => setState(() => _badgeHovered = false),
                child: GestureDetector(
                  onTap: () => ctrl.testNodeDelay(tag),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: mc.latencyBg(delay),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color: _badgeHovered
                            ? mc.borderStrong
                            : (delay != null
                                  ? mc
                                        .latencyColor(delay)
                                        .withValues(alpha: 0.3)
                                  : mc.borderSubtle),
                      ),
                    ),
                    child: testing
                        ? SizedBox(
                            width: 11,
                            height: 11,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.6,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                mc.accent,
                              ),
                            ),
                          )
                        : Text(
                            delay != null ? '$delay ms' : '测速',
                            style: MeridianTheme.mono(
                              size: 10,
                              weight: FontWeight.w600,
                              color: mc.latencyColor(delay),
                            ),
                          ),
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
