import '../models/app_settings.dart';
import '../models/strategy_group_config.dart';
import 'config_policy.dart';

/// 按首次出现的顺序去重。编辑、校验、保存都使用同一套成员规则。
Set<String> _uniqueTags(Iterable<String> tags) => {
  for (final tag in tags)
    if (tag.trim().isNotEmpty) tag.trim(),
};

/// 只依赖当前可见的节点与组，便于在未连接内核时编辑策略组。
class StrategyGroupEditor {
  StrategyGroupEditor({
    required Iterable<String> nodeTags,
    required Iterable<String> groupTags,
    required this.customGroups,
  }) : _nodes = _uniqueTags(nodeTags),
       _groupTags = groupTags;

  final Set<String> _nodes;
  final Iterable<String> _groupTags;
  late final Set<String> _visible = _uniqueTags(_groupTags);
  final List<CustomStrategyGroup> customGroups;

  List<String> availableMembers(StrategyGroupType type, {String? excludeTag}) {
    final members = <String>{..._nodes};
    if (type == StrategyGroupType.selector) {
      members.addAll(_visible.where((tag) => tag != 'GLOBAL'));
      members.add(logicalDirectTag);
    }
    members.remove(excludeTag?.trim());
    return members.toList();
  }

  List<String> validate(CustomStrategyGroup draft, {String? editingId}) {
    final errors = <String>[];
    final tag = draft.tag.trim();
    if (tag.isEmpty) errors.add('策略组 tag 不能为空');
    if (kReservedStrategyGroupTags.contains(tag)) {
      errors.add('tag「$tag」是保留名称，不能用作策略组');
    }
    final editing = customGroups
        .where((group) => group.id == editingId)
        .firstOrNull;
    final oldTag = editing?.tag.trim() ?? '';
    if (customGroups.any(
      (group) => group.id != editingId && group.tag.trim() == tag,
    )) {
      errors.add('策略组 tag「$tag」已存在');
    }
    if (_nodes.contains(tag)) {
      errors.add('tag「$tag」与现有节点重名');
    }
    if (tag.isNotEmpty && tag != oldTag && _visible.contains(tag)) {
      errors.add('tag「$tag」与现有策略组重名');
    }

    final members = _uniqueTags(draft.members);
    if (members.isEmpty) {
      errors.add('至少选择一个成员');
    }
    final available = availableMembers(
      draft.type,
      excludeTag: oldTag.isEmpty ? tag : oldTag,
    ).toSet();
    for (final member in members) {
      if (!available.contains(member)) {
        errors.add(
          draft.type == StrategyGroupType.urltest
              ? 'urltest 成员「$member」不是真实节点'
              : '成员「$member」不存在或不允许被引用',
        );
      }
    }
    if (draft.type == StrategyGroupType.selector) {
      final defaultMember = draft.defaultMember.trim();
      if (defaultMember.isNotEmpty && !members.contains(defaultMember)) {
        errors.add('默认成员「$defaultMember」不在成员列表中');
      }
    } else {
      if (draft.interval.trim().isEmpty) errors.add('测速间隔不能为空');
      if (draft.tolerance < 0) errors.add('容差不能为负数');
    }

    if (tag.isNotEmpty && _createsCycle(tag, members, editingId)) {
      errors.add('策略组之间存在循环引用');
    }
    return errors;
  }

  // 只需检查草稿是否能沿启用的自定义组回到自己。共享子图只访问一次。
  bool _createsCycle(String tag, Set<String> members, String? editingId) {
    final groups = {
      for (final group in customGroups)
        if (group.enabled &&
            group.id != editingId &&
            group.tag.trim().isNotEmpty)
          group.tag.trim(): group,
    };
    final pending = members.toList();
    final visited = <String>{};
    while (pending.isNotEmpty) {
      final current = pending.removeLast();
      if (current == tag) return true;
      if (!visited.add(current)) continue;
      final group = groups[current];
      if (group != null) pending.addAll(_uniqueTags(group.members));
    }
    return false;
  }

  /// 校验通过后生成新的设置列表，保持已有组的顺序和稳定 id。
  List<CustomStrategyGroup> upsert(CustomStrategyGroup group) {
    final normalized = group.copyWith(
      id: group.id.trim().isEmpty
          ? 'group-${DateTime.now().microsecondsSinceEpoch}'
          : group.id.trim(),
      tag: group.tag.trim(),
      members: _uniqueTags(group.members).toList(),
      filterKeywords: <String>[
        for (final keyword in group.filterKeywords)
          if (keyword.trim().isNotEmpty) keyword.trim(),
      ],
      defaultMember: group.type == StrategyGroupType.selector
          ? group.defaultMember.trim()
          : '',
      interruptExistConnections:
          group.type == StrategyGroupType.selector &&
          group.interruptExistConnections,
    );
    final groups = [...customGroups];
    final index = groups.indexWhere((item) => item.id == normalized.id);
    if (index >= 0) {
      groups[index] = normalized;
    } else {
      groups.add(normalized);
    }
    return groups;
  }
}

/// 删除时同步修复组成员、默认成员及路由引用，避免写出悬空的 tag。
AppSettings removeStrategyGroup(
  AppSettings settings,
  CustomStrategyGroup removed,
) {
  final tag = removed.tag.trim();
  final proxyTag = settings.effectiveRouteProxyOutboundTag;
  final groups = <CustomStrategyGroup>[];
  for (final group in settings.customStrategyGroups) {
    if (group.id == removed.id) continue;
    if (!group.members.contains(tag)) {
      groups.add(group);
      continue;
    }
    final members = [
      for (final member in group.members)
        if (member.trim() != tag) member,
    ];
    groups.add(
      group.copyWith(
        members: members,
        defaultMember: members.contains(group.defaultMember)
            ? group.defaultMember
            : '',
      ),
    );
  }
  return settings.copyWith(
    customStrategyGroups: groups,
    routeRules: [
      for (final rule in settings.routeRules)
        rule.outbound == tag ? rule.copyWith(outbound: proxyTag) : rule,
    ],
    routeFinal: settings.routeFinal == tag ? proxyTag : settings.routeFinal,
  );
}
