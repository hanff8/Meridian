import 'package:flutter/material.dart';

import '../../core/models/proxy_node.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';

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
          final members = group.all
              .where(
                (tag) => _matchesQuery(ctrl.findNodeByTag(tag), tag, query),
              )
              .toList();
          if (query.isNotEmpty && members.isEmpty) continue;
          _sortMembers(members, ctrl);
          visibleGroups.add((group: group, members: members));
        }

        return Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MeridianPageHeader(
                title: '策略组',
                subtitle: '按组展开查看节点与延迟，点击成员即可切换出站',
                badge: MeridianPill(
                  text: query.isEmpty
                      ? '${groups.length} 个策略组'
                      : '${visibleGroups.length}/${groups.length} 组命中',
                ),
              ),
              const SizedBox(height: 14),
              _buildToolbar(mc),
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
                          // 卡片按窗口宽度分 3 / 2 / 1 列，宽度平均分配。
                          final cols = constraints.maxWidth >= 1200
                              ? 3
                              : (constraints.maxWidth >= 760 ? 2 : 1);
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

  Widget _buildToolbar(MeridianColors mc) {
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
  });

  final AppController controller;
  final ProxyGroup group;
  final List<String> members;
  final Set<String> groupNames;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  State<_GroupCard> createState() => _GroupCardState();
}

class _GroupCardState extends State<_GroupCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final group = widget.group;
    final delay = widget.controller.latencyForTag(group.now);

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
            _buildHeader(mc, group, delay),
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

  Widget _buildHeader(MeridianColors mc, ProxyGroup group, int? delay) {
    final isSelector = group.isSelectable;
    final delayText = delay != null ? '$delay ms' : '未测速';

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: ValueKey('group-header-${group.name}'),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
        onTap: widget.onToggle,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: mc.accentSoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: mc.accent.withValues(alpha: 0.22)),
                ),
                alignment: Alignment.center,
                child: Icon(
                  isSelector ? Icons.alt_route_rounded : Icons.speed_rounded,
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
                    Text(
                      group.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: mc.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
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
                        Text(
                          ' · ',
                          style: MeridianTheme.mono(
                            size: 11.5,
                            color: mc.inkMuted,
                          ),
                        ),
                        Text(
                          delayText,
                          style: MeridianTheme.mono(
                            size: 11.5,
                            weight: FontWeight.w600,
                            color: mc.latencyColor(delay),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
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

  String _subtitle() {
    final tag = widget.tag;
    if (tag == 'direct') return '直连';
    if (widget.isGroupTag) return '策略组';
    final node = widget.node;
    if (node == null) return '出站';
    final protocol = node.displayProtocol;
    if (node.server.isEmpty) return protocol;
    return '$protocol · ${node.server}';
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
                  ? mc.accent
                  : (_hovered && selectable
                        ? mc.borderStrong
                        : mc.borderSubtle),
              width: selected ? 1.3 : 1.0,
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
                      _subtitle(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeridianTheme.mono(size: 10, color: mc.inkMuted),
                    ),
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
