import 'dart:convert';

import '../models/app_settings.dart';
import '../models/config_generator_recipe.dart';
import '../models/profile_entry.dart';
import 'app_grouper.dart';
import 'config_document.dart';
import 'config_policy.dart';
import 'dns_route_builder.dart';
import 'generator_nodes.dart';
import 'node_grouper.dart';
import 'outbound_graph.dart';
import 'rule_set_catalog.dart';

part 'generator_routing.dart';

/// 配置生成器的输出结果。
class ConfigGenerateResult {
  const ConfigGenerateResult({
    required this.configJson,
    required this.configMap,
    required this.nodeCount,
    required this.filteredOutCount,
    this.duplicateCount = 0,
    required this.groupTags,
    required this.warnings,
  });

  final String configJson;
  final Map<String, dynamic> configMap;
  final int nodeCount;
  final int filteredOutCount;
  final int duplicateCount;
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

    final collected = GeneratorNodes.collect(
      recipe: recipe,
      profiles: profiles,
      activeProfile: activeProfile,
      warnings: warnings,
      reservedTags: _reservedTags,
    );
    final nodeOutbounds = collected.outbounds;
    final nodeTags = nodeOutbounds.map((m) => m['tag'] as String).toList();
    final hasNodes = nodeTags.isNotEmpty;

    if (!hasNodes) {
      warnings.add(
        collected.rawCount == collected.invalid
            ? '当前所选订阅不包含可用节点，代理出站已退化为 direct。'
            : '没有节点符合当前过滤条件，代理出站已退化为 direct。',
      );
    }

    // 2. 构建策略组与出站列表（严格保证无环、单向引用、urltest 仅含真实节点）。
    final testUrl = recipe.autoTestUrl.trim().isNotEmpty
        ? recipe.autoTestUrl.trim()
        : settings.latencyTestUrl;

    final regions = recipe.enableRegionGroups && hasNodes
        ? groupByRegion(nodeTags)
        : const <RegionGroup, List<String>>{};
    final regionTags = <String>[for (final r in regions.keys) r.groupTag];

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
      final tag = entry.key.groupTag;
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
          isRegionGroupTag(cleanTag) ||
          usedOutboundTags.contains(cleanTag)) {
        warnings.add('自定义策略组「$cleanTag」与内置或已有出站重名，已跳过。');
        continue;
      }
      final filter = NodeNameFilter(
        group.includeKeywords,
        group.excludeKeywords,
      );
      final matchedNodes = nodeTags.where(filter.accepts).toList();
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

    // 两张规则表从同一份分流顺序生成。高级 JSON 在最后整体替换数组。
    final routing = _GeneratorRouting.build(
      recipe: recipe,
      nodeOutbounds: nodeOutbounds,
      apps: apps,
      primaryProxyTag: primaryProxyTag,
      customGroups: activeCustomGroups,
      knownRuleSetTags: knownRuleSetTags,
    );
    final ruleSettings = recipe.includeSettingsUserRules
        ? _withoutGeneratorDefaults(settings)
        : settings;
    final dnsBlock = recipe.enableDns
        ? _buildDnsBlock(
            recipe: recipe,
            settings: ruleSettings,
            hasNodes: hasNodes,
            primaryProxyTag: primaryProxyTag,
            routing: routing,
            knownRuleSetTags: knownRuleSetTags,
          )
        : null;

    final dnsServerTags = dnsBlock == null
        ? const <String>{}
        : <String>{
            for (final s
                in (dnsBlock['servers'] as List? ?? const []).whereType<Map>())
              if (s['tag'] is String) s['tag'] as String,
          };

    final routeRules = _buildRouteRules(
      recipe: recipe,
      settings: ruleSettings,
      hasNodes: hasNodes,
      primaryProxyTag: primaryProxyTag,
      routing: routing,
      knownRuleSetTags: knownRuleSetTags,
      outboundTags: outboundTags,
      dnsServerTags: dnsServerTags,
    );

    final routeBlock = <String, dynamic>{
      'auto_detect_interface': recipe.routeAutoDetectInterface,
      if (recipe.routeDefaultInterface.trim().isNotEmpty)
        'default_interface': recipe.routeDefaultInterface.trim(),
      if (recipe.routeDefaultMark != null && recipe.routeDefaultMark! > 0)
        'default_mark': recipe.routeDefaultMark,
      if (recipe.findProcess) 'find_process': true,
      if (recipe.enableDns) 'default_domain_resolver': 'dns-direct',
      if (ruleSetEntries.isNotEmpty) 'rule_set': ruleSetEntries,
      'rules': routeRules,
      'final': routing.routeFinal,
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
      'experimental': {'clash_api': clashApi, 'cache_file': cacheFile},
    };

    // 先清理订阅带入的旧引用，再应用显式覆盖。覆盖造成的悬空引用须报错。
    dropStaleDomainResolvers(configMap, dnsBlock);
    final graphIssues = findOutboundGraphIssues(configMap);
    if (graphIssues.isNotEmpty) throw FormatException(graphIssues.join('；'));
    var output = configMap;
    var count = nodeOutbounds.length;
    if (recipe.overrides.isNotEmpty) {
      final base = ConfigDocument.parse(jsonEncode(configMap));
      final merged = base.overlay(recipe.overrides);
      merged.validate();
      output = merged.root;
      final changes = base.changesTo(output);
      if (changes.isNotEmpty) warnings.add('高级覆盖生效 · ${changes.length} 处变更');
      if (recipe.overrides.containsKey('outbounds')) {
        groupTags.clear();
        count = 0;
        for (final item
            in (output['outbounds'] as List? ?? const []).whereType<Map>()) {
          if (item['type'] == 'selector' || item['type'] == 'urltest') {
            groupTags.add(item['tag']?.toString() ?? '');
          } else if (!const {'direct', 'block', 'dns'}.contains(item['type'])) {
            count++;
          }
        }
        warnings.add('outbounds 已整体替换，自动分组和订阅节点不再决定出站列表。');
      }
    }
    return ConfigGenerateResult(
      configJson: _prettyEncoder.convert(output),
      configMap: output,
      nodeCount: count,
      filteredOutCount: collected.filteredOutCount,
      duplicateCount: collected.duplicates,
      groupTags: groupTags,
      warnings: warnings,
    );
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
        if (recipe.bypassChina) 'geosite-cn',
        if (recipe.bypassChina) 'geoip-cn',
        'geosite-geolocation-!cn',
      ];
      final configuredDetour = recipe.ruleSetDownloadDetour.trim();
      final effectiveDetour =
          configuredDetour.isNotEmpty && outboundTags.contains(configuredDetour)
          ? configuredDetour
          : (hasNodes ? primaryProxyTag : '');
      final configuredInterval = recipe.ruleSetUpdateInterval.trim();
      final effectiveInterval = configuredInterval.isNotEmpty
          ? configuredInterval
          : '1d';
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
          if (effectiveDetour.isNotEmpty) 'download_detour': effectiveDetour,
          'update_interval': effectiveInterval,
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
    required _GeneratorRouting routing,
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
      // 系统前置锁定规则（不可被业务排序打乱）：
      // 黑名单模式下显式引导代理节点域名直连解析，避免陷入代理或 FakeIP 循环。
      if (!recipe.finalPolicy.defaultsToProxy &&
          routing.nodeDomains.isNotEmpty)
        {'domain': routing.nodeDomains, 'server': 'dns-direct'},
      ...dnsRulePrelude(
        settings,
        hasNodes: hasNodes,
        directTag: 'dns-direct',
        remoteTag: 'dns-remote',
      ),
    ];

    final proxyFallback = routing.dnsFinal == 'dns-remote';
    final dnsOrder = normalizeStageOrder(
      recipe.dnsStageOrder,
      defaultDnsStageOrder(whitelist: recipe.finalPolicy.defaultsToProxy),
    );
    final settingsDnsRules = recipe.includeSettingsUserRules
        ? _compileDnsRuleMaps(
            userDnsRules(settings, knownRuleSetTags: knownRuleSetTags),
            settings: settings,
            serverTags: serverTags,
          )
        : const <Map<String, dynamic>>[];
    final customDnsRules = recipe.customDnsRules.isNotEmpty
        ? _compileDnsRuleMaps(
            buildDnsRules(
              recipe.customDnsRules,
              knownRuleSetTags: knownRuleSetTags,
            ),
            settings: settings,
            serverTags: serverTags,
          )
        : const <Map<String, dynamic>>[];

    for (final stageId in dnsOrder) {
      switch (stageId) {
        case GeneratorDnsStageIds.lanDomain:
          if (recipe.bypassLan) {
            rules.add({
              'domain_suffix': DnsRouteDefaults.lanDomainSuffixes,
              'server': 'dns-local',
            });
          }
        case GeneratorDnsStageIds.customReject:
          if (routing.customRejectDomains.isNotEmpty) {
            rules.add({
              'domain_suffix': routing.customRejectDomains,
              'action': 'reject',
            });
          }
        case GeneratorDnsStageIds.ads:
          if (routing.ads != null) {
            rules.add({...routing.ads!, 'action': 'reject'});
          }
        case GeneratorDnsStageIds.settingsUserRules:
          rules.addAll(settingsDnsRules);
        case GeneratorDnsStageIds.customDnsRules:
          rules.addAll(customDnsRules);
        case GeneratorDnsStageIds.customDirect:
          if (routing.customDirectDomains.isNotEmpty) {
            rules.add({
              'domain_suffix': routing.customDirectDomains,
              'server': 'dns-direct',
            });
          }
        case GeneratorDnsStageIds.customProxy:
          if (hasNodes &&
              routing.customProxyDomains.isNotEmpty &&
              !proxyFallback) {
            final match = {'domain_suffix': routing.customProxyDomains};
            if (recipe.enableFakeIp) {
              rules.add({...match, ...routing.fakeIpRule(recipe)});
            }
            rules.add({...match, 'server': 'dns-remote'});
          }
        case GeneratorDnsStageIds.chinaDomain:
          if (routing.chinaDomainRule != null) {
            rules.add({
              ...routing.chinaDomainRule!.match,
              'server': 'dns-direct',
            });
          }
        case GeneratorDnsStageIds.proxyDomains:
          rules.addAll(routing.proxyDnsRules(recipe));
      }
    }

    // 末尾兜底锁定规则：白名单模式下 FakeIP 兜底接管 A/AAAA。
    if (recipe.enableFakeIp && proxyFallback) {
      rules.add(routing.fakeIpRule(recipe));
    }

    return {
      'servers': servers,
      'rules': rules,
      'final': routing.dnsFinal,
      'strategy': recipe.dnsStrategy,
    };
  }

  List<Map<String, dynamic>> _compileDnsRuleMaps(
    List<Map<String, dynamic>> rawRules, {
    required AppSettings settings,
    required Set<String> serverTags,
  }) {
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
    final out = <Map<String, dynamic>>[];
    for (final rule in rawRules) {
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
      final action = copy['action']?.toString() ?? 'route';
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
      } else if (action == 'route' || action == 'evaluate') {
        continue;
      }
      out.add(copy);
    }
    return out;
  }

  List<Map<String, dynamic>> _buildRouteRules({
    required ConfigGeneratorRecipe recipe,
    required AppSettings settings,
    required bool hasNodes,
    required String primaryProxyTag,
    required _GeneratorRouting routing,
    required Set<String> knownRuleSetTags,
    required Set<String> outboundTags,
    required Set<String> dnsServerTags,
  }) {
    // 系统前置锁定规则（不可被业务排序打乱）：
    // sniff -> hijack-dns -> ip_is_private(bypassLan) -> clash_mode。
    final rawPrelude = routeRulePrelude(
      settings.copyWith(bypassLanAndChina: recipe.bypassLan),
      hasNodes: hasNodes,
      proxyTag: primaryProxyTag,
    );
    final rules = <Map<String, dynamic>>[
      for (final rule in rawPrelude)
        if ((rule['action'] != 'sniff' || recipe.enableSniff) &&
            (rule['action'] != 'hijack-dns' || recipe.enableHijackDns))
          rule,
    ];

    final routeOrder = normalizeStageOrder(
      recipe.routeStageOrder,
      defaultRouteStageOrder(whitelist: recipe.finalPolicy.defaultsToProxy),
    );
    final settingsRouteRules = recipe.includeSettingsUserRules
        ? _compileRouteRuleMaps(
            userRouteRules(
              settings,
              proxyTag: primaryProxyTag,
              knownRuleSetTags: knownRuleSetTags,
            ),
            outboundTags: outboundTags,
            dnsServerTags: dnsServerTags,
            dnsEnabled: recipe.enableDns,
            requireMatcher: false,
          )
        : const <Map<String, dynamic>>[];
    final customRouteRules = recipe.customRouteRules.isNotEmpty
        ? _compileRouteRuleMaps(
            buildRouteRules(
              recipe.customRouteRules,
              proxyTag: primaryProxyTag,
              directTag: 'direct',
              knownRuleSetTags: knownRuleSetTags,
            ),
            outboundTags: outboundTags,
            dnsServerTags: dnsServerTags,
            dnsEnabled: recipe.enableDns,
            requireMatcher: true,
          )
        : const <Map<String, dynamic>>[];

    for (final stageId in routeOrder) {
      switch (stageId) {
        case GeneratorRouteStageIds.blockQuic:
          if (recipe.blockQuic) {
            rules.add({'protocol': 'quic', 'action': 'reject'});
          }
        case GeneratorRouteStageIds.lanDomain:
          if (recipe.bypassLan) {
            rules.add({
              'domain_suffix': DnsRouteDefaults.lanDomainSuffixes,
              'outbound': 'direct',
            });
          }
        case GeneratorRouteStageIds.customReject:
          if (routing.customRejectDomains.isNotEmpty) {
            rules.add({
              'domain_suffix': routing.customRejectDomains,
              'action': 'reject',
            });
          }
          if (routing.customRejectIps.isNotEmpty) {
            rules.add({'ip_cidr': routing.customRejectIps, 'action': 'reject'});
          }
        case GeneratorRouteStageIds.ads:
          if (routing.ads != null) {
            rules.add({...routing.ads!, 'action': 'reject'});
          }
        case GeneratorRouteStageIds.settingsUserRules:
          rules.addAll(settingsRouteRules);
        case GeneratorRouteStageIds.customRouteRules:
          rules.addAll(customRouteRules);
        case GeneratorRouteStageIds.customDirect:
          if (routing.customDirectDomains.isNotEmpty) {
            rules.add({
              'domain_suffix': routing.customDirectDomains,
              'outbound': 'direct',
            });
          }
          if (routing.customDirectIps.isNotEmpty) {
            rules.add({
              'ip_cidr': routing.customDirectIps,
              'outbound': 'direct',
            });
          }
        case GeneratorRouteStageIds.customProxy:
          if (hasNodes && routing.customProxyDomains.isNotEmpty) {
            rules.add({
              'domain_suffix': routing.customProxyDomains,
              'outbound': primaryProxyTag,
            });
          }
          if (hasNodes && routing.customProxyIps.isNotEmpty) {
            rules.add({
              'ip_cidr': routing.customProxyIps,
              'outbound': primaryProxyTag,
            });
          }
        case GeneratorRouteStageIds.chinaDomain:
          if (routing.chinaDomainRule != null) {
            rules.add({
              ...routing.chinaDomainRule!.match,
              'outbound': routing.chinaDomainRule!.outbound,
            });
          }
        case GeneratorRouteStageIds.appGroups:
          for (final rule in routing.appAndCustomGroupRules) {
            rules.add({...rule.match, 'outbound': rule.outbound});
          }
        case GeneratorRouteStageIds.intlRuleSet:
          if (routing.intlRuleSetRule != null) {
            rules.add({
              ...routing.intlRuleSetRule!.match,
              'outbound': routing.intlRuleSetRule!.outbound,
            });
          }
        case GeneratorRouteStageIds.chinaIp:
          if (recipe.bypassChina) {
            rules.add({
              if (knownRuleSetTags.contains('geoip-cn'))
                'rule_set': 'geoip-cn'
              else
                'ip_cidr': _chinaCidrs,
              'outbound': 'direct',
            });
          }
      }
    }
    return rules;
  }

  List<Map<String, dynamic>> _compileRouteRuleMaps(
    List<Map<String, dynamic>> rawRules, {
    required Set<String> outboundTags,
    required Set<String> dnsServerTags,
    required bool dnsEnabled,
    required bool requireMatcher,
  }) {
    const metaKeys = <String>{
      'action',
      'outbound',
      'method',
      'no_drop',
      'override_address',
      'override_port',
      'udp_disable_domain_unmapping',
      'udp_connect',
      'udp_timeout',
      'tls_fragment',
      'tls_record_fragment',
      'sniffer',
      'timeout',
      'server',
      'strategy',
      'disable_cache',
      'rewrite_ttl',
      'client_subnet',
      'invert',
      'rule_set_ip_cidr_match_source',
    };
    final out = <Map<String, dynamic>>[];
    for (final rule in rawRules) {
      final copy = Map<String, dynamic>.from(rule);
      final action = copy['action']?.toString() ?? 'route';
      if (requireMatcher && action != 'sniff' && action != 'hijack-dns') {
        final hasMatcher = copy.keys.any((k) => !metaKeys.contains(k));
        if (!hasMatcher) continue;
      }
      final target = copy['outbound'];
      if (target is String &&
          target.isNotEmpty &&
          !outboundTags.contains(target)) {
        continue;
      }
      if (action == 'resolve') {
        if (!dnsEnabled) continue;
        final server = copy['server'];
        if (server is String &&
            server.isNotEmpty &&
            !dnsServerTags.contains(server)) {
          continue;
        }
      }
      out.add(copy);
    }
    return out;
  }
}

class _BuiltCustomGroup {
  const _BuiltCustomGroup({required this.tag, required this.domainSuffixes});

  final String tag;
  final List<String> domainSuffixes;
}
