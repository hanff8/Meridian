import '../models/config_generator_recipe.dart';
import '../models/profile_entry.dart';
import '../models/proxy_node.dart';
import 'config_policy.dart';
import 'node_grouper.dart';

/// 同一次合成只解析一次订阅与过滤词，保留订阅原始顺序。
class GeneratorNodes {
  const GeneratorNodes(
    this.outbounds,
    this.rawCount,
    this.duplicates,
    this.invalid,
  );

  final List<Map<String, dynamic>> outbounds;
  final int rawCount;
  final int duplicates;
  final int invalid;
  int get filteredOutCount => rawCount - outbounds.length;

  static GeneratorNodes collect({
    required ConfigGeneratorRecipe recipe,
    required List<ProfileEntry> profiles,
    required ProfileEntry? activeProfile,
    required List<String> warnings,
    required Set<String> reservedTags,
  }) {
    final sources = _resolveSourceProfiles(
      recipe: recipe,
      profiles: profiles,
      activeProfile: activeProfile,
      warnings: warnings,
    );
    final matches = NodeNameFilter(
      recipe.includeKeywords,
      recipe.excludeKeywords,
    );
    final result = <Map<String, dynamic>>[];
    final usedTags = {...reservedTags};
    final fingerprints = <String>{};
    var rawCount = 0;
    var duplicates = 0;
    var invalid = 0;
    for (final profile in sources) {
      final prefix = recipe.prefixWithProfileName
          ? '${profile.name.trim()} | '
          : '';
      for (final node in profile.nodes) {
        rawCount++;
        final outbound = ProxyNode.sanitizeOutbound(
          Map<String, dynamic>.from(node.outboundConfig),
        );
        final tag = outbound['tag'];
        final type = outbound['type'];
        if (tag is! String ||
            tag.trim().isEmpty ||
            type is! String ||
            type.isEmpty ||
            const {
              'direct',
              'block',
              'dns',
              'selector',
              'urltest',
            }.contains(type)) {
          invalid++;
          continue;
        }
        final name = '$prefix${tag.trim()}';
        if (!matches.accepts(name)) continue;
        // 同一服务器可能存在不同的传输、TLS 或认证配置。只忽略展示名称。
        if (recipe.deduplicateNodes &&
            !fingerprints.add(canonicalJson({...outbound}..remove('tag')))) {
          duplicates++;
          continue;
        }
        final reserved = name.startsWith('app-') || isRegionGroupTag(name);
        outbound['tag'] = _dedupeTag(reserved ? 'node-$name' : name, usedTags);
        result.add(outbound);
      }
    }
    if (invalid > 0) warnings.add('已跳过 $invalid 条缺少有效节点出站的记录。');
    return GeneratorNodes(result, rawCount, duplicates, invalid);
  }

  static List<ProfileEntry> _resolveSourceProfiles({
    required ConfigGeneratorRecipe recipe,
    required List<ProfileEntry> profiles,
    required ProfileEntry? activeProfile,
    required List<String> warnings,
  }) {
    if (recipe.usesAllProfiles) {
      return profiles;
    }
    if (recipe.usesActiveProfile) {
      if (activeProfile != null) return <ProfileEntry>[activeProfile];
      return profiles.isNotEmpty ? <ProfileEntry>[profiles.first] : const [];
    }
    final byId = <String, ProfileEntry>{for (final p in profiles) p.id: p};
    final selected = <ProfileEntry>[];
    for (final id in recipe.profileIds.toSet()) {
      final found = byId[id];
      if (found != null) {
        selected.add(found);
      } else {
        warnings.add('所选订阅 ID「$id」已不存在，已跳过。');
      }
    }
    if (selected.isEmpty && activeProfile != null) {
      warnings.add('指定订阅均已失效，已回退至当前活动订阅「${activeProfile.name}」。');
      return <ProfileEntry>[activeProfile];
    }
    return selected;
  }

  static String _dedupeTag(String candidate, Set<String> used) {
    var base = candidate.trim();
    if (base.isEmpty) base = 'node';
    if (used.add(base)) return base;
    var index = 2;
    while (true) {
      final next = '$base #$index';
      if (used.add(next)) return next;
      index++;
    }
  }
}

class NodeNameFilter {
  NodeNameFilter(List<String> includes, List<String> excludes)
    : _includes = _normalize(includes),
      _excludes = _normalize(excludes);

  final Set<String> _includes;
  final Set<String> _excludes;

  static Set<String> _normalize(List<String> words) => words
      .map((word) => word.trim().toLowerCase())
      .where((word) => word.isNotEmpty)
      .toSet();

  bool accepts(String tag) {
    final lower = tag.toLowerCase();
    return !_excludes.any(lower.contains) &&
        (_includes.isEmpty || _includes.any(lower.contains));
  }
}
