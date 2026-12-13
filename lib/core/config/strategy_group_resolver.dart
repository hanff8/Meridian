import 'dart:convert';

import '../models/profile_entry.dart';
import '../models/proxy_node.dart';
import '../models/strategy_group_config.dart';
import 'strategy_groups.dart';

/// 在线优先使用 Clash API 的组；离线时复用最近一次从运行配置解析的结果。
class StrategyGroupResolver {
  List<ProxyGroup>? _cached;
  String _cacheKey = '';

  void invalidate() {
    _cached = null;
    _cacheKey = '';
  }

  List<ProxyGroup> resolve({
    required List<ProxyGroup> runtimeGroups,
    required ProfileEntry? profile,
    required List<CustomStrategyGroup> customGroups,
    required String Function(ProfileEntry) synthesize,
  }) {
    if (runtimeGroups.isNotEmpty) {
      // 只有 GLOBAL 时保留它，确保用户仍然有可选的组。
      final userGroups = runtimeGroups
          .where((g) => g.name != 'GLOBAL')
          .toList();
      return userGroups.isEmpty ? runtimeGroups : userGroups;
    }
    if (profile == null) return const [];

    final key = _keyFor(profile, customGroups);
    final cached = _cached;
    if (cached != null && _cacheKey == key) return cached;

    final parsed = _fromConfig(profile, synthesize);
    _cacheKey = key;
    final resolved = parsed.isEmpty ? _fallback(profile) : parsed;
    _cached = resolved;
    return resolved;
  }

  // 保存选择不会改动 updatedAt，必须把每个组的选择都纳入缓存键。
  String _keyFor(ProfileEntry profile, List<CustomStrategyGroup> customGroups) {
    final selectedByGroup = profile.selectedOutboundsByGroup.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return '${profile.id}|${profile.updatedAt.millisecondsSinceEpoch}'
        '|${profile.selectedOutboundTag}'
        '|${jsonEncode([
          for (final e in selectedByGroup) [e.key, e.value],
        ])}'
        '|${jsonEncode([for (final group in customGroups) group.toJson()])}';
  }

  List<ProxyGroup> _fromConfig(
    ProfileEntry profile,
    String Function(ProfileEntry) synthesize,
  ) {
    try {
      final decoded = jsonDecode(synthesize(profile));
      if (decoded is! Map<String, dynamic>) return const [];
      final groups = strategyGroupsFromConfig(
        decoded,
        selectedTag: profile.selectedOutboundTag,
        selectedByGroup: profile.selectedOutboundsByGroup,
      );
      // 旧节点可能没有 outboundConfig，合成后只剩 direct，不能误报已直连。
      if (groups.isEmpty || profile.nodes.isEmpty) return groups;
      final nodeTags = profile.nodes.map((n) => n.tag).toSet();
      final hasNodeMember = groups.any(
        (group) => group.all.any(nodeTags.contains),
      );
      return hasNodeMember ? groups : const [];
    } catch (_) {
      // 编辑中的 JSON 暂不可解析时仍能展示节点。
      return const [];
    }
  }

  List<ProxyGroup> _fallback(ProfileEntry profile) {
    final tags = profile.nodes.map((n) => n.tag).toList();
    final selectorMembers = <String>[
      if (tags.isNotEmpty) 'auto',
      ...tags,
      'direct',
    ];
    final currentSelected =
        (profile.selectedOutboundTag.isNotEmpty &&
            selectorMembers.contains(profile.selectedOutboundTag))
        ? profile.selectedOutboundTag
        : (tags.isNotEmpty ? tags.first : 'direct');

    return <ProxyGroup>[
      ProxyGroup(
        name: 'proxy',
        type: 'Selector',
        now: currentSelected,
        all: selectorMembers,
      ),
      if (tags.isNotEmpty)
        ProxyGroup(name: 'auto', type: 'URLTest', now: tags.first, all: tags),
    ];
  }
}
