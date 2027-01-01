import 'package:flutter/material.dart';

import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import 'strategy_group_avatar.dart';

const Set<String> _strategyOutboundTypes = <String>{
  'selector',
  'urltest',
  'direct',
  'block',
  'dns',
};

const Set<String> _reservedBaseTags = <String>{
  'direct',
  'block',
  'dns-out',
};

/// 分类后的出站候选集合：将策略组/基础出站与纯节点严格分开。
class OutboundChoicePartitions {
  const OutboundChoicePartitions({
    required this.strategyGroups,
    required this.proxyNodes,
  });

  final List<String> strategyGroups;
  final List<String> proxyNodes;
}

/// 从 [AppController] 提取去重后的「策略组」与「纯节点」候选列表。
OutboundChoicePartitions partitionOutboundsFromController(
  AppController controller,
) {
  final groups = <String>[];
  final groupSeen = <String>{};
  void addGroup(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isNotEmpty && groupSeen.add(trimmed)) {
      groups.add(trimmed);
    }
  }

  addGroup('proxy');
  addGroup('direct');
  addGroup(controller.settings.effectiveRouteProxyOutboundTag);
  for (final group in controller.displayGroups) {
    addGroup(group.name);
  }

  final nodes = <String>[];
  final nodeSeen = <String>{};
  void addNode(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;
    if (groupSeen.contains(trimmed)) return;
    if (_reservedBaseTags.contains(trimmed)) return;
    if (nodeSeen.add(trimmed)) {
      nodes.add(trimmed);
    }
  }

  for (final node in controller.activeNodes) {
    addNode(node.tag);
  }
  for (final node in controller.activeProfile?.nodes ?? const []) {
    addNode(node.tag);
  }

  return OutboundChoicePartitions(
    strategyGroups: groups,
    proxyNodes: nodes,
  );
}

/// 从 sing-box 配置中的 `outbounds` 数组拆分「策略组/基础出站」与「纯节点」。
OutboundChoicePartitions partitionOutboundsFromConfigList(
  List<Map<String, dynamic>> outbounds,
) {
  final groups = <String>[];
  final groupSeen = <String>{};
  final rawNodeTags = <String>[];

  for (final entry in outbounds) {
    final tag = (entry['tag'] ?? '').toString().trim();
    if (tag.isEmpty) continue;
    final type = (entry['type'] ?? '').toString().trim().toLowerCase();
    if (_strategyOutboundTypes.contains(type)) {
      if (groupSeen.add(tag)) groups.add(tag);
    } else {
      rawNodeTags.add(tag);
    }
  }

  final nodes = <String>[];
  final nodeSeen = <String>{};
  for (final tag in rawNodeTags) {
    if (groupSeen.contains(tag)) continue;
    if (nodeSeen.add(tag)) nodes.add(tag);
  }

  return OutboundChoicePartitions(
    strategyGroups: groups,
    proxyNodes: nodes,
  );
}

/// 分栏出站选择器：通过「策略组 | 纯节点」双 Tab 清晰区分选择目标。
///
/// 选项数量超过 8 个时自动展示内联搜索框与限高滚动列表，避免在 100+ 节点配置下
/// 难以查找或撑爆弹窗高度。
class CategorizedOutboundPicker extends StatefulWidget {
  const CategorizedOutboundPicker({
    super.key,
    required this.value,
    required this.strategyGroups,
    required this.proxyNodes,
    required this.onChanged,
    this.label = '目标出站',
    this.allowEmpty = false,
    this.emptyLabel = '不指定',
  });

  final String? value;
  final List<String> strategyGroups;
  final List<String> proxyNodes;
  final ValueChanged<String?> onChanged;
  final String label;
  final bool allowEmpty;
  final String emptyLabel;

  @override
  State<CategorizedOutboundPicker> createState() =>
      _CategorizedOutboundPickerState();
}

class _CategorizedOutboundPickerState extends State<CategorizedOutboundPicker> {
  static const int _searchThreshold = 8;
  static const double _maxListHeight = 144;

  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _listScrollCtrl = ScrollController();
  late int _activeTab;
  String _query = '';

  List<String> _dedupe(List<String> source) {
    final seen = <String>{};
    final result = <String>[];
    for (final raw in source) {
      final trimmed = raw.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
    return result;
  }

  @override
  void initState() {
    super.initState();
    final groups = _dedupe(widget.strategyGroups);
    final nodes = _dedupe(widget.proxyNodes);
    final current = widget.value?.trim() ?? '';
    if (current.isNotEmpty &&
        !groups.contains(current) &&
        nodes.contains(current)) {
      _activeTab = 1;
    } else {
      _activeTab = 0;
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _listScrollCtrl.dispose();
    super.dispose();
  }

  void _selectTab(int index) {
    if (_activeTab == index) return;
    setState(() {
      _activeTab = index;
      _query = '';
      _searchCtrl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final groups = _dedupe(widget.strategyGroups);
    final groupSet = groups.toSet();
    final nodes = _dedupe(
      widget.proxyNodes,
    ).where((tag) => !groupSet.contains(tag)).toList(growable: false);

    final current = widget.value?.trim() ?? '';
    final isUnknownValue = current.isNotEmpty &&
        !groupSet.contains(current) &&
        !nodes.contains(current);

    final isNodeTab = _activeTab == 1;
    final activeItems = isNodeTab ? nodes : groups;
    final showSearch = activeItems.length > _searchThreshold;
    final lowerQuery = _query.trim().toLowerCase();
    final filteredItems = lowerQuery.isEmpty
        ? activeItems
        : activeItems
              .where((tag) => tag.toLowerCase().contains(lowerQuery))
              .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                widget.label,
                style: TextStyle(
                  fontSize: MeridianType.label,
                  fontWeight: FontWeight.w600,
                  color: mc.inkSecondary,
                ),
              ),
            ),
            if (isUnknownValue)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: MeridianSpace.xs,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: mc.accentSoft,
                  borderRadius: MeridianRadius.rSm,
                  border: Border.all(color: mc.accent.withValues(alpha: 0.35)),
                ),
                child: Text(
                  '当前：$current',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeridianTheme.mono(
                    size: MeridianType.label,
                    color: mc.accent,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: MeridianSpace.xxs),
        Container(
          decoration: BoxDecoration(
            color: mc.surfaceRecessed,
            borderRadius: MeridianRadius.rMd,
            border: Border.all(color: mc.border),
          ),
          padding: MeridianSpace.allXs,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _OutboundTabButton(
                      key: const ValueKey('outbound-tab-groups'),
                      label: '策略组 (${groups.length})',
                      selected: !isNodeTab,
                      onTap: () => _selectTab(0),
                    ),
                  ),
                  const SizedBox(width: MeridianSpace.xs),
                  Expanded(
                    child: _OutboundTabButton(
                      key: const ValueKey('outbound-tab-nodes'),
                      label: '纯节点 (${nodes.length})',
                      selected: isNodeTab,
                      onTap: () => _selectTab(1),
                    ),
                  ),
                ],
              ),
              if (showSearch) ...[
                const SizedBox(height: MeridianSpace.xs),
                TextField(
                  key: const ValueKey('outbound-search-field'),
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _query = v),
                  style: TextStyle(
                    fontSize: MeridianType.label,
                    color: mc.inkPrimary,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '搜索节点名称...',
                    hintStyle: TextStyle(
                      fontSize: MeridianType.label,
                      color: mc.inkMuted,
                    ),
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: MeridianIconSize.sm,
                      color: mc.inkMuted,
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清空搜索',
                            visualDensity: VisualDensity.compact,
                            iconSize: MeridianIconSize.sm,
                            icon: Icon(Icons.close_rounded, color: mc.inkMuted),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                          ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: MeridianSpace.sm,
                      vertical: MeridianSpace.xs,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: MeridianSpace.xs),
              if (widget.allowEmpty && !isNodeTab && lowerQuery.isEmpty) ...[
                _OutboundOptionRow(
                  label: widget.emptyLabel,
                  selected: current.isEmpty,
                  isEmptyOption: true,
                  onTap: () => widget.onChanged(null),
                ),
                if (filteredItems.isNotEmpty)
                  const SizedBox(height: MeridianSpace.xxs),
              ],
              if (activeItems.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: MeridianSpace.sm),
                  child: Center(
                    child: Text(
                      isNodeTab ? '暂无纯节点' : '暂无策略组',
                      style: TextStyle(
                        fontSize: MeridianType.label,
                        color: mc.inkMuted,
                      ),
                    ),
                  ),
                )
              else if (filteredItems.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: MeridianSpace.sm),
                  child: Center(
                    child: Text(
                      '未找到匹配的出站',
                      style: TextStyle(
                        fontSize: MeridianType.label,
                        color: mc.inkMuted,
                      ),
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: _maxListHeight),
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (bounds) => LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: filteredItems.length > 4
                          ? const [
                              Colors.white,
                              Colors.white,
                              Colors.transparent,
                            ]
                          : const [Colors.white, Colors.white, Colors.white],
                      stops: const [0.0, 0.84, 1.0],
                    ).createShader(bounds),
                    child: Scrollbar(
                      controller: _listScrollCtrl,
                      thumbVisibility: filteredItems.length > 4,
                      child: ListView.separated(
                        controller: _listScrollCtrl,
                        shrinkWrap: true,
                        padding: const EdgeInsets.only(
                          right: MeridianSpace.xxs,
                          bottom: MeridianSpace.xs,
                        ),
                        itemCount: filteredItems.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: MeridianSpace.xxs),
                        itemBuilder: (_, index) {
                          final tag = filteredItems[index];
                          return _OutboundOptionRow(
                            label: tag,
                            selected: current == tag,
                            isNode: isNodeTab,
                            onTap: () => widget.onChanged(tag),
                          );
                        },
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _OutboundTabButton extends StatelessWidget {
  const _OutboundTabButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Material(
      color: selected ? mc.accentSoft : mc.surface,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: MeridianSpace.sm,
            vertical: MeridianSpace.xs,
          ),
          decoration: BoxDecoration(
            borderRadius: MeridianRadius.rSm,
            border: Border.all(
              color: selected ? mc.accent.withValues(alpha: 0.45) : mc.border,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: MeridianType.label,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? mc.accent : mc.inkSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _OutboundOptionRow extends StatelessWidget {
  const _OutboundOptionRow({
    required this.label,
    required this.selected,
    required this.onTap,
    this.isNode = false,
    this.isEmptyOption = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool isNode;
  final bool isEmptyOption;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Material(
      color: selected ? mc.accentSoft : mc.surface,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: MeridianSpace.xs,
            vertical: MeridianSpace.xxs + 2,
          ),
          decoration: BoxDecoration(
            borderRadius: MeridianRadius.rSm,
            border: Border.all(
              color: selected
                  ? mc.accent.withValues(alpha: 0.45)
                  : mc.borderSubtle,
            ),
          ),
          child: Row(
            children: [
              if (isEmptyOption)
                Icon(
                  Icons.remove_circle_outline_rounded,
                  size: MeridianIconSize.sm,
                  color: selected ? mc.accent : mc.inkMuted,
                )
              else
                StrategyGroupAvatar(
                  tag: label,
                  groupType: isNode ? 'node' : 'selector',
                  size: 18,
                  borderRadius: MeridianRadius.xs,
                ),
              const SizedBox(width: MeridianSpace.xs),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: MeridianType.label,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected
                        ? mc.accent
                        : (isEmptyOption ? mc.inkSecondary : mc.inkPrimary),
                  ),
                ),
              ),
              if (selected)
                Icon(
                  Icons.check_rounded,
                  size: MeridianIconSize.sm,
                  color: mc.accent,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
