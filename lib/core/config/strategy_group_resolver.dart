import 'dart:convert';

import '../models/kernel_config.dart';
import '../models/profile_entry.dart';
import '../models/proxy_node.dart';
import '../models/strategy_group_config.dart';
import 'strategy_groups.dart';

/// 在线优先使用 Clash API 的组；离线时复用最近一次从运行配置解析的结果。
class StrategyGroupResolver {
  List<ProxyGroup>? _cached;
  String _cacheKey = '';

  String? _lastKcId;
  KernelConfigMode? _lastKcMode;
  DateTime? _lastKcUpdatedAt;
  Map<String, String>? _lastKcSelections;
  StrategyGroupSpec? _lastKcStrategyGroups;
  List<String>? _lastKcActiveNodeTags;

  void invalidate() {
    _cached = null;
    _cacheKey = '';
    _lastKcId = null;
    _lastKcMode = null;
    _lastKcUpdatedAt = null;
    _lastKcSelections = null;
    _lastKcStrategyGroups = null;
    _lastKcActiveNodeTags = null;
  }

  bool _matchesFastKernelConfig(
    KernelConfig config,
    List<ProxyNode> activeNodes,
  ) {
    if (_cached == null) return false;
    if (_lastKcId != config.id ||
        _lastKcMode != config.mode ||
        _lastKcUpdatedAt != config.updatedAt ||
        !identical(_lastKcStrategyGroups, config.managed.strategyGroups)) {
      return false;
    }
    final prevSel = _lastKcSelections;
    final nextSel = config.selectedOutboundsByGroup;
    if (prevSel == null || prevSel.length != nextSel.length) return false;
    for (final entry in nextSel.entries) {
      if (prevSel[entry.key] != entry.value) return false;
    }
    final prevTags = _lastKcActiveNodeTags;
    if (prevTags == null || prevTags.length != activeNodes.length) return false;
    for (var i = 0; i < activeNodes.length; i++) {
      if (prevTags[i] != activeNodes[i].tag) return false;
    }
    return true;
  }

  void _rememberFastKernelConfig(
    KernelConfig config,
    List<ProxyNode> activeNodes,
  ) {
    _lastKcId = config.id;
    _lastKcMode = config.mode;
    _lastKcUpdatedAt = config.updatedAt;
    _lastKcSelections = Map<String, String>.of(config.selectedOutboundsByGroup);
    _lastKcStrategyGroups = config.managed.strategyGroups;
    _lastKcActiveNodeTags = [for (final n in activeNodes) n.tag];
  }

  /// 基于新版 [KernelConfig] 与编译产物解析离线策略组。
  List<ProxyGroup> resolveForKernelConfig({
    required List<ProxyGroup> runtimeGroups,
    required KernelConfig? config,
    required List<ProxyNode> activeNodes,
    required String Function(KernelConfig) compile,
  }) {
    if (runtimeGroups.isNotEmpty) {
      final userGroups = runtimeGroups
          .where((g) => g.name != 'GLOBAL')
          .toList();
      return userGroups.isEmpty ? runtimeGroups : userGroups;
    }
    if (config == null) return const [];

    if (_matchesFastKernelConfig(config, activeNodes)) {
      return _cached!;
    }

    final key = _keyForKernelConfig(config, activeNodes);
    final cached = _cached;
    if (cached != null && _cacheKey == key) {
      _rememberFastKernelConfig(config, activeNodes);
      return cached;
    }

    List<ProxyGroup> parsed = const [];
    try {
      final decoded = jsonDecode(compile(config));
      if (decoded is Map<String, dynamic>) {
        final primarySelected =
            config.selectedOutboundForGroup('connect') ??
            config.selectedOutboundForGroup('proxy') ??
            '';
        final groups = strategyGroupsFromConfig(
          decoded,
          selectedTag: primarySelected,
          selectedByGroup: config.selectedOutboundsByGroup,
        );
        if (groups.isEmpty || activeNodes.isEmpty) {
          parsed = groups;
        } else {
          final nodeTags = activeNodes.map((n) => n.tag).toSet();
          final hasNodeMember = groups.any(
            (group) => group.all.any(nodeTags.contains),
          );
          parsed = hasNodeMember ? groups : const [];
        }
      }
    } catch (_) {
      parsed = const [];
    }

    _cacheKey = key;
    final resolved = parsed.isEmpty
        ? _fallbackForNodes(config, activeNodes)
        : parsed;
    _cached = resolved;
    _rememberFastKernelConfig(config, activeNodes);
    return resolved;
  }

  String _keyForKernelConfig(
    KernelConfig config,
    List<ProxyNode> activeNodes,
  ) {
    final selectedByGroup = config.selectedOutboundsByGroup.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final buf = StringBuffer('kc|')
      ..write(config.id)
      ..write('|')
      ..write(config.mode.id)
      ..write('|')
      ..write(config.updatedAt.millisecondsSinceEpoch)
      ..write('|');
    for (final entry in selectedByGroup) {
      buf
        ..write(entry.key)
        ..write('=')
        ..write(entry.value)
        ..write(';');
    }
    buf
      ..write('|')
      ..write(jsonEncode(config.managed.strategyGroups.toJson()))
      ..write('|');
    for (final node in activeNodes) {
      buf
        ..write(node.tag)
        ..write(',');
    }
    return buf.toString();
  }

  List<ProxyGroup> _fallbackForNodes(
    KernelConfig config,
    List<ProxyNode> activeNodes,
  ) {
    final tags = activeNodes.map((n) => n.tag).toList();
    final selectorMembers = <String>[
      if (tags.isNotEmpty) 'auto',
      ...tags,
      'direct',
    ];
    final saved =
        config.selectedOutboundForGroup('proxy') ??
        config.selectedOutboundForGroup('connect');
    final currentSelected =
        (saved != null && selectorMembers.contains(saved))
        ? saved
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
