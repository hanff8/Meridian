import 'dart:convert';

import '../models/app_settings.dart';
import '../models/config_generator_recipe.dart';
import '../models/profile_entry.dart';
import '../models/proxy_node.dart';
import 'app_grouper.dart';
import 'config_policy.dart';
import 'dns_route_builder.dart';
import 'node_grouper.dart';
import 'outbound_graph.dart';
import 'rule_set_catalog.dart';

/// 配置生成器的输出结果。
class ConfigGenerateResult {
  const ConfigGenerateResult({
    required this.configJson,
    required this.configMap,
    required this.nodeCount,
    required this.filteredOutCount,
    required this.groupTags,
    required this.warnings,
  });

  final String configJson;
  final Map<String, dynamic> configMap;
  final int nodeCount;
  final int filteredOutCount;
  final List<String> groupTags;
  final List<String> warnings;
}

/// sing-box v1.14 结构化配置生成器。
///
/// 纯 Dart 实现，零 Flutter 依赖：输入 [ConfigGeneratorRecipe]、本机订阅列表与
/// 全局 [AppSettings]，直接构造合法的 sing-box v1.14 配置对象并执行出站引用图校验，
/// 从设计上消除占位符语法错误与悬空引用问题。
class ConfigGenerator {
  const ConfigGenerator();

  static const JsonEncoder _prettyEncoder = JsonEncoder.withIndent('  ');

  static const Set<String> _reservedTags = <String>{
    'direct',
    'block',
    'dns-out',
    'proxy',
    'connect',
    'auto',
    'final',
  };

  /// 常见广告域名（离线模式启用「广告拦截」时兜底使用）。
  static const List<String> _builtinAdDomainSuffixes = <String>[
    'doubleclick.net',
    'googlesyndication.com',
    'googleadservices.com',
    'adservice.google.com',
    'ads.youtube.com',
    'adnxs.com',
    'taboola.com',
    'outbrain.com',
    'criteo.com',
    'scorecardresearch.com',
    'pangolin-sdk-toutiao.com',
    'ad.qq.com',
    'gdt.qq.com',
    'union.baidu.com',
    'pos.baidu.com',
    'cpro.baidu.com',
  ];

  /// 国内常见大段 CIDR（离线模式开启绕过大陆时兜底直连）。
  static const List<String> _chinaCidrs = <String>[
    '10.0.0.0/8',
    '172.16.0.0/12',
    '192.168.0.0/16',
    '100.64.0.0/10',
    '127.0.0.0/8',
    '169.254.0.0/16',
    '1.0.1.0/24',
    '1.0.2.0/23',
    '1.0.8.0/21',
    '1.0.32.0/19',
    '1.1.0.0/24',
    '1.1.2.0/23',
    '1.1.4.0/22',
    '1.2.0.0/23',
    '14.0.0.0/8',
    '27.0.0.0/8',
    '36.0.0.0/8',
    '39.0.0.0/8',
    '42.0.0.0/8',
    '49.0.0.0/8',
    '58.0.0.0/8',
    '59.0.0.0/8',
    '60.0.0.0/8',
    '61.0.0.0/8',
    '101.0.0.0/8',
    '106.0.0.0/8',
    '110.0.0.0/8',
    '111.0.0.0/8',
    '112.0.0.0/8',
    '113.0.0.0/8',
    '114.0.0.0/8',
    '115.0.0.0/8',
    '116.0.0.0/8',
    '117.0.0.0/8',
    '118.0.0.0/8',
    '119.0.0.0/8',
    '120.0.0.0/8',
    '121.0.0.0/8',
    '122.0.0.0/8',
    '123.0.0.0/8',
    '124.0.0.0/8',
    '125.0.0.0/8',
    '171.0.0.0/8',
    '175.0.0.0/8',
    '180.0.0.0/8',
    '182.0.0.0/8',
    '183.0.0.0/8',
    '202.96.0.0/12',
    '210.0.0.0/8',
    '211.0.0.0/8',
    '218.0.0.0/8',
    '219.0.0.0/8',
    '220.0.0.0/8',
    '221.0.0.0/8',
    '222.0.0.0/8',
    '223.0.0.0/8',
  ];

  ConfigGenerateResult generate({
    required ConfigGeneratorRecipe recipe,
    required List<ProfileEntry> profiles,
    ProfileEntry? activeProfile,
    required AppSettings settings,
    Map<String, String> localRuleSetPaths = const <String, String>{},
    bool skipUncachedRemoteRuleSets = false,
  }) {
    final warnings = <String>[];

    // 1. 汇总所选订阅源节点并清洗/过滤/去重。
    final sourceProfiles = _resolveSourceProfiles(
      recipe: recipe,
      profiles: profiles,
      activeProfile: activeProfile,
      warnings: warnings,
    );
    final collected = _collectAndCleanNodes(
      recipe: recipe,
      sourceProfiles: sourceProfiles,
    );
    final nodeOutbounds = collected.outbounds;
    final nodeTags = nodeOutbounds.map((m) => m['tag'] as String).toList();
    final hasNodes = nodeTags.isNotEmpty;

    if (!hasNodes) {
      warnings.add(
        collected.rawCount == 0
            ? '当前所选订阅不包含可用节点，代理出站已退化为 direct。'
            : '所有 ${collected.rawCount} 个节点均被关键词过滤排除，代理出站已退化为 direct。',
      );
    }

    // 2. 构建策略组与出站列表（严格保证无环、单向引用、urltest 仅含真实节点）。
    final testUrl = recipe.autoTestUrl.trim().isNotEmpty
        ? recipe.autoTestUrl.trim()
        : settings.latencyTestUrl;

    final regions = recipe.enableRegionGroups && hasNodes
        ? groupByRegion(nodeTags)
        : const <RegionGroup, List<String>>{};
    final regionTags = <String>[
      for (final r in regions.keys) 'region-${r.id}',
    ];

    final enabledAppIds = recipe.enabledAppGroupIds.toSet();
    final apps = <AppGroup>[
      for (final app in appCatalog)
        if (enabledAppIds.contains(app.id)) app,
    ];

    final useGroupedLayout = recipe.enableRegionGroups || apps.isNotEmpty;
    final primaryProxyTag = useGroupedLayout ? 'connect' : 'proxy';
    // 在 grouped 模式下 `connect` 只能引用 `auto` / `region-*` / `direct`；
    // 若有节点但地区组为空，必须启用 `auto` 确保 `connect` 能连到真实节点。
    final emitAuto =
        hasNodes &&
        (recipe.enableAutoGroup || (useGroupedLayout && regionTags.isEmpty));

    final outbounds = <Map<String, dynamic>>[];
    final groupTags = <String>[];
    final usedOutboundTags = <String>{...nodeTags, 'direct'};

    // (a) 应用分组（按 outbound_graph 约束必须排在所有 region-* 之前）。
    if (useGroupedLayout) {
      final appMembers = <String>[
        if (hasNodes) 'connect',
        ...regionTags,
        'direct',
      ];
      final appDefault = hasNodes ? 'connect' : 'direct';
      for (final app in apps) {
        final tag = 'app-${app.id}';
        outbounds.add({
          'type': 'selector',
          'tag': tag,
          'outbounds': appMembers,
          'default': appDefault,
          'interrupt_exist_connections': false,
        });
        groupTags.add(tag);
        usedOutboundTags.add(tag);
      }
    }

    // (b) 地区分组。
    for (final entry in regions.entries) {
      final tag = 'region-${entry.key.id}';
      if (recipe.regionGroupType == GeneratorGroupType.selector) {
        outbounds.add({
          'type': 'selector',
          'tag': tag,
          'outbounds': entry.value,
          'default': entry.value.first,
          'interrupt_exist_connections': false,
        });
      } else {
        outbounds.add({
          'type': 'urltest',
          'tag': tag,
          'outbounds': entry.value,
          'url': testUrl,
          'interval': recipe.autoInterval,
          'tolerance': recipe.autoTolerance,
        });
      }
      groupTags.add(tag);
      usedOutboundTags.add(tag);
    }

    // (c) 自动测速组。
    if (emitAuto) {
      outbounds.add({
        'type': 'urltest',
        'tag': 'auto',
        'outbounds': nodeTags,
        'url': testUrl,
        'interval': recipe.autoInterval,
        'tolerance': recipe.autoTolerance,
      });
      groupTags.add('auto');
      usedOutboundTags.add('auto');
    }

    // (d) 自定义关键词过滤策略组（放在 region-* 之后、主选择器之前，不违反 app/region 约束）。
    final activeCustomGroups = <_BuiltCustomGroup>[];
    for (final group in recipe.customGroups) {
      final cleanTag = group.tag.trim();
      if (cleanTag.isEmpty) continue;
      if (_reservedTags.contains(cleanTag) ||
          cleanTag.startsWith('app-') ||
          cleanTag.startsWith('region-') ||
          usedOutboundTags.contains(cleanTag)) {
        warnings.add('自定义策略组「$cleanTag」与内置或已有出站重名，已跳过。');
        continue;
      }
      final matchedNodes = _filterTagsByKeywords(
        nodeTags,
        includeKeywords: group.includeKeywords,
        excludeKeywords: group.excludeKeywords,
      );
      if (matchedNodes.isEmpty) {
        warnings.add('自定义策略组「$cleanTag」未匹配到任何节点，已省略。');
        continue;
      }
      if (group.type == GeneratorGroupType.urltest) {
        outbounds.add({
          'type': 'urltest',
          'tag': cleanTag,
          'outbounds': matchedNodes,
          'url': testUrl,
          'interval': recipe.autoInterval,
          'tolerance': recipe.autoTolerance,
        });
      } else {
        final members = <String>[
          ...matchedNodes,
          if (group.includeDirect) 'direct',
        ];
        outbounds.add({
          'type': 'selector',
          'tag': cleanTag,
          'outbounds': members,
          'default': members.first,
          'interrupt_exist_connections': false,
        });
      }
      groupTags.add(cleanTag);
      usedOutboundTags.add(cleanTag);
      activeCustomGroups.add(
        _BuiltCustomGroup(tag: cleanTag, domainSuffixes: group.domainSuffixes),
      );
    }

    // (e) 主代理出口选择器 & 兜底选择器。
    if (useGroupedLayout) {
      final connectMembers = <String>[
        if (emitAuto) 'auto',
        ...regionTags,
        'direct',
      ];
      final connectDefault = emitAuto
          ? 'auto'
          : (regionTags.isNotEmpty ? regionTags.first : 'direct');
      outbounds.add({
        'type': 'selector',
        'tag': 'connect',
        'outbounds': connectMembers,
        'default': connectDefault,
        'interrupt_exist_connections': false,
      });
      groupTags.add('connect');
      usedOutboundTags.add('connect');

      if (recipe.finalPolicy == GeneratorFinalPolicy.selector) {
        final finalMembers = <String>{
          'connect',
          if (emitAuto) 'auto',
          ...regionTags,
          'direct',
        }.toList();
        outbounds.add({
          'type': 'selector',
          'tag': 'final',
          'outbounds': finalMembers,
          'default': hasNodes ? 'connect' : 'direct',
          'interrupt_exist_connections': false,
        });
        groupTags.add('final');
        usedOutboundTags.add('final');
      }
    } else {
      final proxyMembers = <String>[
        if (emitAuto) 'auto',
        for (final custom in activeCustomGroups) custom.tag,
        ...nodeTags,
        'direct',
      ];
      final proxyDefault = emitAuto
          ? 'auto'
          : (hasNodes ? nodeTags.first : 'direct');
      outbounds.add({
        'type': 'selector',
        'tag': 'proxy',
        'outbounds': proxyMembers,
        'default': proxyDefault,
        'interrupt_exist_connections': false,
      });
      groupTags.add('proxy');
      usedOutboundTags.add('proxy');
    }

    outbounds.addAll(nodeOutbounds);
    outbounds.add({'type': 'direct', 'tag': 'direct'});

    final outboundTags = <String>{
      for (final o in outbounds)
        if (o['tag'] is String) o['tag'] as String,
    };

    // 3. 入站构建（至少保留 Mixed 或 TUN 之一）。
    final inbounds = _buildInbounds(recipe, warnings);

    // 4. 规则集构建（.srs 模式优先本地缓存，未缓存且要求跳过时自动降级）。
    final ruleSetEntries = _buildRuleSets(
      recipe: recipe,
      settings: settings,
      hasNodes: hasNodes,
      primaryProxyTag: primaryProxyTag,
      outbounds: outbounds,
      outboundTags: outboundTags,
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    );
    final knownRuleSetTags = <String>{
      for (final entry in ruleSetEntries) entry['tag'] as String,
    };

    // 5. DNS 构建（sing-box v1.14 规范：含 FakeIP / 国内外分离 / 零悬空引用）。
    final dnsBlock = recipe.enableDns
        ? _buildDnsBlock(
            recipe: recipe,
            settings: settings,
            hasNodes: hasNodes,
            primaryProxyTag: primaryProxyTag,
            apps: apps,
            knownRuleSetTags: knownRuleSetTags,
          )
        : null;

    // 6. 路由规则与兜底出口构建。
    final routeFinal = switch (recipe.finalPolicy) {
      GeneratorFinalPolicy.direct => 'direct',
      GeneratorFinalPolicy.proxy => hasNodes ? primaryProxyTag : 'direct',
      GeneratorFinalPolicy.selector =>
        useGroupedLayout ? 'final' : (hasNodes ? 'proxy' : 'direct'),
    };

    final routeRules = _buildRouteRules(
      recipe: recipe,
      settings: settings,
      hasNodes: hasNodes,
      primaryProxyTag: primaryProxyTag,
      apps: apps,
      customGroups: activeCustomGroups,
      knownRuleSetTags: knownRuleSetTags,
      outboundTags: outboundTags,
    );

    final routeBlock = <String, dynamic>{
      'auto_detect_interface': settings.routeAutoDetectInterface,
      if (recipe.enableDns) 'default_domain_resolver': 'dns-direct',
      if (ruleSetEntries.isNotEmpty) 'rule_set': ruleSetEntries,
      'rules': routeRules,
      'final': routeFinal,
    };

    // 7. 控制面与缓存文件（支持 OpenWrt 外部面板与 FakeIP 持久化）。
    final effectiveSecret = recipe.clashApiSecret.trim().isNotEmpty
        ? recipe.clashApiSecret.trim()
        : settings.clashApiSecret;
    final clashApi = <String, dynamic>{
      'external_controller': recipe.clashApiListen,
      if (recipe.clashApiExternalUi.trim().isNotEmpty)
        'external_ui': recipe.clashApiExternalUi.trim(),
      'secret': effectiveSecret,
      'default_mode': recipe.clashApiDefaultMode,
    };
    final cacheFile = <String, dynamic>{
      'enabled': true,
      'path': 'cache.db',
      if (recipe.enableDns && recipe.enableFakeIp) 'store_fakeip': true,
    };

    final configMap = <String, dynamic>{
      'log': {'level': settings.logLevel, 'timestamp': true},
      'dns': ?dnsBlock,
      'inbounds': inbounds,
      'outbounds': outbounds,
      'route': routeBlock,
      'experimental': {
        'clash_api': clashApi,
        'cache_file': cacheFile,
      },
    };

    // 8. 出站引用图自检：把任何结构异常直接反馈在 warnings 里。
    final graphIssues = findOutboundGraphIssues(configMap);
    warnings.addAll(graphIssues);

    return ConfigGenerateResult(
      configJson: _prettyEncoder.convert(configMap),
      configMap: configMap,
      nodeCount: nodeOutbounds.length,
      filteredOutCount: collected.filteredOutCount,
      groupTags: groupTags,
      warnings: warnings,
    );
  }

  List<ProfileEntry> _resolveSourceProfiles({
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
    for (final id in recipe.profileIds) {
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

  _CollectedNodes _collectAndCleanNodes({
    required ConfigGeneratorRecipe recipe,
    required List<ProfileEntry> sourceProfiles,
  }) {
    final result = <Map<String, dynamic>>[];
    final usedTags = <String>{..._reservedTags};
    final seenFingerprints = <String>{};
    var rawCount = 0;
    var filteredOutCount = 0;
    final multiSource = sourceProfiles.length > 1;

    for (final profile in sourceProfiles) {
      final prefix =
          (recipe.prefixWithProfileName ||
              (multiSource && recipe.prefixWithProfileName))
          ? '${profile.name.trim()} | '
          : '';

      for (final node in profile.nodes) {
        final sanitized = ProxyNode.sanitizeOutbound(
          Map<String, dynamic>.from(node.outboundConfig),
        );
        final rawTag = (sanitized['tag'] as String?)?.trim() ?? '';
        if (sanitized.isEmpty || rawTag.isEmpty) continue;
        rawCount++;

        final displayTag = prefix.isEmpty ? rawTag : '$prefix$rawTag';
        if (!_matchesNodeFilters(
          displayTag,
          includeKeywords: recipe.includeKeywords,
          excludeKeywords: recipe.excludeKeywords,
        )) {
          filteredOutCount++;
          continue;
        }

        if (recipe.deduplicateNodes) {
          final fp = _nodeFingerprint(sanitized);
          if (fp.isNotEmpty && !seenFingerprints.add(fp)) {
            filteredOutCount++;
            continue;
          }
        }

        final uniqueTag = _dedupeTag(displayTag, usedTags);
        sanitized['tag'] = uniqueTag;
        result.add(sanitized);
      }
    }

    return _CollectedNodes(
      outbounds: result,
      rawCount: rawCount,
      filteredOutCount: filteredOutCount,
    );
  }

  bool _matchesNodeFilters(
    String tag, {
    required List<String> includeKeywords,
    required List<String> excludeKeywords,
  }) {
    final lower = tag.toLowerCase();
    for (final kw in excludeKeywords) {
      final needle = kw.trim().toLowerCase();
      if (needle.isNotEmpty && lower.contains(needle)) return false;
    }
    final activeIncludes = includeKeywords
        .map((k) => k.trim().toLowerCase())
        .where((k) => k.isNotEmpty)
        .toList();
    if (activeIncludes.isEmpty) return true;
    return activeIncludes.any(lower.contains);
  }

  List<String> _filterTagsByKeywords(
    List<String> tags, {
    required List<String> includeKeywords,
    required List<String> excludeKeywords,
  }) {
    return tags
        .where(
          (tag) => _matchesNodeFilters(
            tag,
            includeKeywords: includeKeywords,
            excludeKeywords: excludeKeywords,
          ),
        )
        .toList();
  }

  String _nodeFingerprint(Map<String, dynamic> outbound) {
    final type = outbound['type'];
    final server = outbound['server'];
    final port = outbound['server_port'];
    if (type is! String || server is! String || port == null) return '';
    final id =
        outbound['uuid'] ??
        outbound['password'] ??
        outbound['private_key'] ??
        '';
    final sni = outbound['tls'] is Map
        ? (outbound['tls'] as Map)['server_name'] ?? ''
        : '';
    return '$type|$server:$port|$id|$sni';
  }

  String _dedupeTag(String candidate, Set<String> used) {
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

  List<Map<String, dynamic>> _buildInbounds(
    ConfigGeneratorRecipe recipe,
    List<String> warnings,
  ) {
    final inbounds = <Map<String, dynamic>>[];
    if (recipe.enableMixedInbound) {
      inbounds.add({
        'type': 'mixed',
        'tag': 'mixed-in',
        'listen': recipe.mixedListen,
        'listen_port': recipe.mixedPort,
      });
    }
    if (recipe.enableTunInbound) {
      inbounds.add({
        'type': 'tun',
        'tag': 'tun-in',
        'address': <String>[
          '172.19.0.1/30',
          if (recipe.enableIpv6) 'fdfe:dcba:9876::1/126',
        ],
        'mtu': recipe.tunMtu,
        'auto_route': recipe.tunAutoRoute,
        'strict_route': recipe.tunStrictRoute,
        'stack': recipe.tunStack,
      });
    }
    if (inbounds.isEmpty) {
      warnings.add('Mixed 与 TUN 入站均未开启，已自动补充本地 Mixed 入站保证配置可运行。');
      inbounds.add({
        'type': 'mixed',
        'tag': 'mixed-in',
        'listen': '127.0.0.1',
        'listen_port': recipe.mixedPort,
      });
    }
    return inbounds;
  }

  List<Map<String, dynamic>> _buildRuleSets({
    required ConfigGeneratorRecipe recipe,
    required AppSettings settings,
    required bool hasNodes,
    required String primaryProxyTag,
    required List<Map<String, dynamic>> outbounds,
    required Set<String> outboundTags,
    required Map<String, String> localRuleSetPaths,
    required bool skipUncachedRemoteRuleSets,
  }) {
    final entries = <Map<String, dynamic>>[];
    final addedTags = <String>{};

    if (recipe.ruleSource == GeneratorRuleSource.srsRuleSets) {
      final wantTags = <String>[
        if (recipe.blockAds) 'category-ads-all',
        if (recipe.bypassLanAndChina) 'geosite-cn',
        if (recipe.bypassLanAndChina) 'geoip-cn',
        'geosite-geolocation-!cn',
      ];
      for (final tag in wantTags) {
        final preset = findRuleSetPreset(tag);
        if (preset == null) continue;
        final cachedPath = localRuleSetPaths[tag]?.trim() ?? '';
        if (cachedPath.isNotEmpty) {
          entries.add({
            'tag': tag,
            'type': 'local',
            'format': 'binary',
            'path': cachedPath,
          });
          addedTags.add(tag);
          continue;
        }
        if (skipUncachedRemoteRuleSets) continue;
        final entry = presetRuleSetEntry(
          preset,
          hubTemplate: settings.ruleSetHubTemplate,
        );
        entries.add({
          'tag': tag,
          'type': 'remote',
          'format': 'binary',
          'url': entry.url,
          if (hasNodes) 'download_detour': primaryProxyTag,
          'update_interval': '1d',
        });
        addedTags.add(tag);
      }
    }

    if (recipe.includeSettingsUserRules) {
      final userEntries = buildRuleSetEntries(
        settings,
        outbounds: outbounds,
        outboundTags: outboundTags,
        localRuleSetPaths: localRuleSetPaths,
        skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
      );
      for (final entry in userEntries) {
        final tag = entry['tag'] as String?;
        if (tag == null || tag.isEmpty || !addedTags.add(tag)) continue;
        entries.add(entry);
      }
    }

    return entries;
  }

  Map<String, dynamic> _buildDnsBlock({
    required ConfigGeneratorRecipe recipe,
    required AppSettings settings,
    required bool hasNodes,
    required String primaryProxyTag,
    required List<AppGroup> apps,
    required Set<String> knownRuleSetTags,
  }) {
    final servers = <Map<String, dynamic>>[
      buildDnsServer(spec: recipe.directDns, tag: 'dns-direct'),
      if (hasNodes)
        buildDnsServer(
          spec: recipe.remoteDns,
          tag: 'dns-remote',
          detour: primaryProxyTag,
          domainResolver: 'dns-direct',
        ),
      {'type': 'local', 'tag': 'dns-local'},
      if (recipe.enableFakeIp)
        {
          'type': 'fakeip',
          'tag': 'dns-fakeip',
          'inet4_range': '198.18.0.0/15',
          if (recipe.enableIpv6) 'inet6_range': 'fc00::/18',
        },
    ];
    final serverTags = <String>{for (final s in servers) s['tag'] as String};

    final rules = <Map<String, dynamic>>[
      {'clash_mode': 'direct', 'server': 'dns-direct'},
      if (hasNodes) {'clash_mode': 'global', 'server': 'dns-remote'},
    ];

    if (recipe.blockAds) {
      if (knownRuleSetTags.contains('category-ads-all')) {
        rules.add({'rule_set': 'category-ads-all', 'action': 'reject'});
      } else {
        rules.add({
          'domain_suffix': _builtinAdDomainSuffixes,
          'action': 'reject',
        });
      }
    }

    if (hasNodes) {
      for (final app in apps) {
        rules.add({
          'domain_suffix': app.domains,
          'server': recipe.enableFakeIp ? 'dns-fakeip' : 'dns-remote',
        });
      }
    }

    if (recipe.bypassLanAndChina) {
      if (knownRuleSetTags.contains('geosite-cn')) {
        rules.add({'rule_set': 'geosite-cn', 'server': 'dns-direct'});
      } else {
        rules.add({
          'domain_suffix': DnsRouteDefaults.chinaDomainSuffixes,
          'server': 'dns-direct',
        });
      }
    }

    if (recipe.includeSettingsUserRules) {
      final remapped = userDnsRules(
        settings,
        knownRuleSetTags: knownRuleSetTags,
      );
      const responseOnlyKeys = <String>{
        'ip_cidr',
        'ip_is_private',
        'ip_accept_any',
        'response_rcode',
        'response_answer',
        'response_ns',
        'response_extra',
      };
      const metaKeys = <String>{
        'action',
        'server',
        'strategy',
        'disable_cache',
        'disable_optimistic_cache',
        'rewrite_ttl',
        'client_subnet',
        'method',
        'no_drop',
        'rcode',
        'answer',
        'invert',
        'match_response',
      };
      for (final rule in remapped) {
        final copy = Map<String, dynamic>.from(rule);
        // sing-box v1.14 要求含响应匹配字段（ip_is_private / ip_cidr 等）的
        // DNS 规则必须显式启用 match_response（尤其开启 FakeIP 时严格校验）。
        if (copy['match_response'] != true) {
          for (final key in responseOnlyKeys) {
            copy.remove(key);
          }
          final hasMatcher = copy.keys.any((k) => !metaKeys.contains(k));
          if (!hasMatcher) continue;
        }
        final target = copy['server'];
        if (target is String && target.isNotEmpty) {
          if (target == settings.effectiveDnsDirectServerTag) {
            copy['server'] = 'dns-direct';
          } else if (target == settings.effectiveDnsRemoteServerTag) {
            copy['server'] = 'dns-remote';
          } else if (target == settings.effectiveDnsLocalServerTag) {
            copy['server'] = 'dns-local';
          }
          if (!serverTags.contains(copy['server'])) continue;
        }
        rules.add(copy);
      }
    }

    if (recipe.enableFakeIp) {
      rules.add({
        'query_type': recipe.enableIpv6
            ? const <String>['A', 'AAAA']
            : const <String>['A'],
        'server': 'dns-fakeip',
      });
    } else if (hasNodes && knownRuleSetTags.contains('geosite-geolocation-!cn')) {
      rules.add({
        'rule_set': 'geosite-geolocation-!cn',
        'server': 'dns-remote',
      });
    }

    final dnsFinal = hasNodes
        ? (recipe.finalPolicy == GeneratorFinalPolicy.direct
              ? 'dns-direct'
              : 'dns-remote')
        : 'dns-direct';

    return {
      'servers': servers,
      'rules': rules,
      'final': dnsFinal,
      if (settings.dnsIndependentCache || recipe.enableFakeIp)
        'independent_cache': true,
      'strategy': recipe.dnsStrategy,
    };
  }

  List<Map<String, dynamic>> _buildRouteRules({
    required ConfigGeneratorRecipe recipe,
    required AppSettings settings,
    required bool hasNodes,
    required String primaryProxyTag,
    required List<AppGroup> apps,
    required List<_BuiltCustomGroup> customGroups,
    required Set<String> knownRuleSetTags,
    required Set<String> outboundTags,
  }) {
    final rules = <Map<String, dynamic>>[
      {'action': 'sniff'},
      {'protocol': 'dns', 'action': 'hijack-dns'},
      {'clash_mode': 'direct', 'outbound': 'direct'},
      if (hasNodes) {'clash_mode': 'global', 'outbound': primaryProxyTag},
      if (recipe.bypassLanAndChina) {'ip_is_private': true, 'outbound': 'direct'},
    ];

    if (recipe.blockAds) {
      if (knownRuleSetTags.contains('category-ads-all')) {
        rules.add({'rule_set': 'category-ads-all', 'action': 'reject'});
      } else {
        rules.add({
          'domain_suffix': _builtinAdDomainSuffixes,
          'action': 'reject',
        });
      }
    }

    // 自定义分组附带的域名规则优先于通用应用规则，方便定向覆盖。
    for (final custom in customGroups) {
      if (custom.domainSuffixes.isEmpty) continue;
      rules.add({
        'domain_suffix': custom.domainSuffixes,
        'outbound': custom.tag,
      });
    }

    for (final app in apps) {
      rules.add({
        'domain_suffix': app.domains,
        'outbound': 'app-${app.id}',
      });
    }

    if (recipe.includeSettingsUserRules) {
      final userRules = userRouteRules(
        settings,
        proxyTag: primaryProxyTag,
        knownRuleSetTags: knownRuleSetTags,
      );
      for (final rule in userRules) {
        final target = rule['outbound'];
        if (target is String &&
            target.isNotEmpty &&
            !outboundTags.contains(target)) {
          continue;
        }
        rules.add(rule);
      }
    }

    if (recipe.bypassLanAndChina) {
      if (knownRuleSetTags.contains('geosite-cn')) {
        rules.add({'rule_set': 'geosite-cn', 'outbound': 'direct'});
      } else if (!recipe.includeSettingsUserRules) {
        rules.add({
          'domain_suffix': DnsRouteDefaults.chinaDomainSuffixes,
          'outbound': 'direct',
        });
      }
      if (knownRuleSetTags.contains('geoip-cn')) {
        rules.add({'rule_set': 'geoip-cn', 'outbound': 'direct'});
      } else {
        rules.add({'ip_cidr': _chinaCidrs, 'outbound': 'direct'});
      }
    }

    if (hasNodes && knownRuleSetTags.contains('geosite-geolocation-!cn')) {
      rules.add({
        'rule_set': 'geosite-geolocation-!cn',
        'outbound': primaryProxyTag,
      });
    }

    return rules;
  }
}

class _CollectedNodes {
  const _CollectedNodes({
    required this.outbounds,
    required this.rawCount,
    required this.filteredOutCount,
  });

  final List<Map<String, dynamic>> outbounds;
  final int rawCount;
  final int filteredOutCount;
}

class _BuiltCustomGroup {
  const _BuiltCustomGroup({required this.tag, required this.domainSuffixes});

  final String tag;
  final List<String> domainSuffixes;
}
