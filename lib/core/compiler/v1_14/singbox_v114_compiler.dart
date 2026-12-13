import 'dart:convert';

import '../../config/app_grouper.dart';
import '../../config/config_document.dart';
import '../../config/config_policy.dart';
import '../../config/generator_nodes.dart';
import '../../config/node_grouper.dart';
import '../../config/outbound_graph.dart';
import '../../models/kernel_config.dart';
import '../../models/strategy_group_config.dart';
import '../singbox_compile_input.dart';
import '../singbox_compile_result.dart';
import '../singbox_compiler.dart';
import '../singbox_target_version.dart';
import 'v114_dns_emitter.dart';
import 'v114_inbound_emitter.dart';
import 'v114_node_normalizer.dart';
import 'v114_raw_adapter.dart';
import 'v114_route_emitter.dart';

/// sing-box v1.14 专属编译器：集中隔离所有 v1.14 schema 生成逻辑。
class SingBoxV114Compiler extends SingBoxCompiler {
  const SingBoxV114Compiler({
    V114InboundEmitter inboundEmitter = const V114InboundEmitter(),
    V114DnsEmitter dnsEmitter = const V114DnsEmitter(),
    V114RouteEmitter routeEmitter = const V114RouteEmitter(),
    V114RawAdapter rawAdapter = const V114RawAdapter(),
  }) : _inboundEmitter = inboundEmitter,
       _dnsEmitter = dnsEmitter,
       _routeEmitter = routeEmitter,
       _rawAdapter = rawAdapter;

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

  final V114InboundEmitter _inboundEmitter;
  final V114DnsEmitter _dnsEmitter;
  final V114RouteEmitter _routeEmitter;
  final V114RawAdapter _rawAdapter;

  @override
  SingBoxTargetVersion get targetVersion => SingBoxTargetVersion.bundled;

  @override
  bool supports(SingBoxTargetVersion version) =>
      version.major == 1 && version.minor == 14;

  @override
  SingBoxCompileResult compile(SingBoxCompileInput input) {
    if (input.config.isRawPassthrough) {
      return _rawAdapter.compile(input, targetVersion: targetVersion);
    }
    return _compileManaged(input);
  }

  SingBoxCompileResult _compileManaged(SingBoxCompileInput input) {
    final config = input.config;
    final spec = config.managed;
    final groupSpec = spec.strategyGroups;
    final warnings = <String>[];

    // 1. 收集并规范化来自绑定订阅源的代理节点。
    final collected = V114NormalizedNodes.collect(
      sourceSpec: spec.nodeSource,
      subscriptions: input.subscriptions,
      warnings: warnings,
      reservedTags: _reservedTags,
    );
    final nodeOutbounds = collected.outbounds;
    final nodeTags = collected.tags;
    final hasNodes = nodeTags.isNotEmpty;

    if (!hasNodes) {
      warnings.add(
        collected.rawCount == collected.invalid
            ? '当前所选订阅不包含可用节点，代理出站已退化为 direct。'
            : '没有节点符合当前过滤条件，代理出站已退化为 direct。',
      );
    }

    // 2. 构建策略组（应用组 -> 地区组 -> auto -> 统一自定义策略组 -> 主选择器/兜底选择器）。
    final testUrl = groupSpec.autoTestUrl.trim().isNotEmpty
        ? groupSpec.autoTestUrl.trim()
        : input.preferences.latencyTestUrl;

    final regions = groupSpec.enableRegionGroups && hasNodes
        ? groupByRegion(nodeTags)
        : const <RegionGroup, List<String>>{};
    final regionTags = <String>[for (final r in regions.keys) 'region-${r.id}'];

    final enabledAppIds = groupSpec.enabledAppGroupIds.toSet();
    final apps = <AppGroup>[
      for (final app in appCatalog)
        if (enabledAppIds.contains(app.id)) app,
    ];

    final useGroupedLayout = groupSpec.enableRegionGroups || apps.isNotEmpty;
    final primaryProxyTag = useGroupedLayout ? 'connect' : 'proxy';
    final emitAuto =
        hasNodes &&
        (groupSpec.enableAutoGroup ||
            (useGroupedLayout && regionTags.isEmpty));

    final outbounds = <Map<String, dynamic>>[];
    final groupTags = <String>[];
    final usedOutboundTags = <String>{...nodeTags, 'direct'};

    // (a) 应用组
    if (useGroupedLayout) {
      final appMembers = <String>[
        if (hasNodes) 'connect',
        ...regionTags,
        'direct',
      ];
      final fallbackAppDefault = hasNodes ? 'connect' : 'direct';
      for (final app in apps) {
        final tag = 'app-${app.id}';
        outbounds.add({
          'type': 'selector',
          'tag': tag,
          'outbounds': appMembers,
          'default': _pickSelectorDefault(
            config: config,
            tag: tag,
            members: appMembers,
            fallback: fallbackAppDefault,
          ),
          'interrupt_exist_connections': false,
        });
        groupTags.add(tag);
        usedOutboundTags.add(tag);
      }
    }

    // (b) 地区组
    for (final entry in regions.entries) {
      final tag = 'region-${entry.key.id}';
      if (groupSpec.regionGroupType == StrategyGroupType.selector) {
        outbounds.add({
          'type': 'selector',
          'tag': tag,
          'outbounds': entry.value,
          'default': _pickSelectorDefault(
            config: config,
            tag: tag,
            members: entry.value,
            fallback: entry.value.first,
          ),
          'interrupt_exist_connections': false,
        });
      } else {
        outbounds.add({
          'type': 'urltest',
          'tag': tag,
          'outbounds': entry.value,
          'url': testUrl,
          'interval': groupSpec.autoInterval,
          'tolerance': groupSpec.autoTolerance,
        });
      }
      groupTags.add(tag);
      usedOutboundTags.add(tag);
    }

    // (c) auto 自动测速组
    if (emitAuto) {
      outbounds.add({
        'type': 'urltest',
        'tag': 'auto',
        'outbounds': nodeTags,
        'url': testUrl,
        'interval': groupSpec.autoInterval,
        'tolerance': groupSpec.autoTolerance,
      });
      groupTags.add('auto');
      usedOutboundTags.add('auto');
    }

    // (d) 统一自定义策略组（兼容显式成员 + 关键词匹配 + 域名路由绑定）
    final activeCustomRoutes = <V114CustomGroupRoute>[];
    final customGroupsReferencingPrimary = <String>{};
    final allowedCustomMemberTags = <String>{
      ...usedOutboundTags,
      primaryProxyTag,
    };
    for (final group in groupSpec.customGroups) {
      if (!group.enabled) continue;
      final cleanTag = group.tag.trim();
      if (cleanTag.isEmpty) continue;
      if (_reservedTags.contains(cleanTag) ||
          cleanTag.startsWith('app-') ||
          cleanTag.startsWith('region-') ||
          usedOutboundTags.contains(cleanTag)) {
        warnings.add('自定义策略组「$cleanTag」与内置或已有出站重名，已跳过。');
        continue;
      }

      final members = _resolveCustomGroupMembers(
        group: group,
        nodeTags: nodeTags,
        knownTags: allowedCustomMemberTags,
      );
      if (members.isEmpty) {
        warnings.add('自定义策略组「$cleanTag」未匹配到任何有效成员，已省略。');
        continue;
      }

      if (group.type == StrategyGroupType.urltest) {
        final nodeOnly = members.where(nodeTags.contains).toList();
        if (nodeOnly.isEmpty) {
          warnings.add('自动测速组「$cleanTag」只能包含真实代理节点，已省略。');
          continue;
        }
        outbounds.add({
          'type': 'urltest',
          'tag': cleanTag,
          'outbounds': nodeOnly,
          'url': group.url.trim().isNotEmpty ? group.url.trim() : testUrl,
          'interval': group.interval.trim().isNotEmpty
              ? group.interval.trim()
              : groupSpec.autoInterval,
          'tolerance': group.tolerance,
        });
      } else {
        if (members.contains(primaryProxyTag)) {
          customGroupsReferencingPrimary.add(cleanTag);
        }
        final fallback =
            group.defaultMember.trim().isNotEmpty &&
                members.contains(group.defaultMember.trim())
            ? group.defaultMember.trim()
            : members.first;
        outbounds.add({
          'type': 'selector',
          'tag': cleanTag,
          'outbounds': members,
          'default': _pickSelectorDefault(
            config: config,
            tag: cleanTag,
            members: members,
            fallback: fallback,
          ),
          'interrupt_exist_connections': group.interruptExistConnections,
        });
      }
      groupTags.add(cleanTag);
      usedOutboundTags.add(cleanTag);
      allowedCustomMemberTags.add(cleanTag);
      activeCustomRoutes.add(
        V114CustomGroupRoute(tag: cleanTag, domainSuffixes: group.domainSuffixes),
      );
    }

    // (e) 主选择器与可选兜底选择器
    if (useGroupedLayout) {
      final connectMembers = <String>[
        if (emitAuto) 'auto',
        ...regionTags,
        'direct',
      ];
      final connectFallback = emitAuto
          ? 'auto'
          : (regionTags.isNotEmpty ? regionTags.first : 'direct');
      outbounds.add({
        'type': 'selector',
        'tag': 'connect',
        'outbounds': connectMembers,
        'default': _pickSelectorDefault(
          config: config,
          tag: 'connect',
          members: connectMembers,
          fallback: connectFallback,
        ),
        'interrupt_exist_connections': false,
      });
      groupTags.add('connect');
      usedOutboundTags.add('connect');

      if (groupSpec.finalPolicy == KernelFinalPolicy.selector) {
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
          'default': _pickSelectorDefault(
            config: config,
            tag: 'final',
            members: finalMembers,
            fallback: hasNodes ? 'connect' : 'direct',
          ),
          'interrupt_exist_connections': false,
        });
        groupTags.add('final');
        usedOutboundTags.add('final');
      }
    } else {
      final proxyMembers = <String>[
        if (emitAuto) 'auto',
        for (final custom in activeCustomRoutes)
          if (!customGroupsReferencingPrimary.contains(custom.tag)) custom.tag,
        ...nodeTags,
        'direct',
      ];
      final proxyFallback = emitAuto
          ? 'auto'
          : (hasNodes ? nodeTags.first : 'direct');
      outbounds.add({
        'type': 'selector',
        'tag': 'proxy',
        'outbounds': proxyMembers,
        'default': _pickSelectorDefault(
          config: config,
          tag: 'proxy',
          members: proxyMembers,
          fallback: proxyFallback,
        ),
        'interrupt_exist_connections': false,
      });
      groupTags.add('proxy');
      usedOutboundTags.add('proxy');
    }

    outbounds.addAll(nodeOutbounds);
    outbounds.add({'type': 'direct', 'tag': 'direct'});

    final outboundTags = <String>{
      for (final item in outbounds)
        if (item['tag'] is String) item['tag'] as String,
    };

    // 3. 入站构建。
    final inbounds = _inboundEmitter.emitManagedInbounds(
      input: input,
      override: spec.inboundOverride,
      warnings: warnings,
    );

    // 4. 规则集构建。
    final ruleSetEntries = _routeEmitter.emitRuleSets(
      routeSpec: spec.route,
      ruleSetHubTemplate: input.preferences.ruleSetHubTemplate,
      hasNodes: hasNodes,
      primaryProxyTag: primaryProxyTag,
      outboundTags: outboundTags,
      localRuleSetPaths: input.localRuleSetPaths,
      skipUncachedRemoteRuleSets: input.skipUncachedRemoteRuleSets,
    );
    final knownRuleSetTags = <String>{
      for (final entry in ruleSetEntries) entry['tag'] as String,
    };

    // 5. 统一 DNS / 路由分流计划。
    final overriddenOutbounds = spec.overrides['outbounds'];
    final bootstrapServers = overriddenOutbounds is List
        ? overriddenOutbounds
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
        : nodeOutbounds;
    final nodeDomains = V114NormalizedNodes.extractServerDomains(
      bootstrapServers,
    );

    final routingPlan = V114RoutingPlan.build(
      spec: spec,
      hasNodes: hasNodes,
      nodeDomains: nodeDomains,
      apps: apps,
      primaryProxyTag: primaryProxyTag,
      customGroups: activeCustomRoutes,
      knownRuleSetTags: knownRuleSetTags,
    );

    final enableIpv6 =
        spec.inboundOverride.enabled && spec.inboundOverride.enableIpv6;

    final dnsBlock = spec.dns.enabled
        ? _dnsEmitter.emit(
            dnsSpec: spec.dns,
            bypassLanAndChina: spec.route.bypassLanAndChina,
            enableIpv6: enableIpv6,
            hasNodes: hasNodes,
            primaryProxyTag: primaryProxyTag,
            outboundTags: outboundTags,
            routingPlan: routingPlan,
            knownRuleSetTags: knownRuleSetTags,
          )
        : null;

    final dnsServerTags = <String>{
      if (dnsBlock != null)
        for (final s in (dnsBlock['servers'] as List? ?? const []))
          if (s is Map && s['tag'] is String) s['tag'] as String,
    };

    final routeBlock = _routeEmitter.emitRouteBlock(
      routeSpec: spec.route,
      dnsEnabled: spec.dns.enabled,
      dnsServerTags: dnsServerTags,
      hasNodes: hasNodes,
      primaryProxyTag: primaryProxyTag,
      outboundTags: outboundTags,
      routingPlan: routingPlan,
      ruleSetEntries: ruleSetEntries,
      knownRuleSetTags: knownRuleSetTags,
    );

    // 6. 控制面与缓存文件。
    final clashApi = _inboundEmitter.emitClashApi(
      input: input,
      override: spec.inboundOverride,
    );
    final cacheFile = <String, dynamic>{
      'enabled': true,
      'path': 'cache.db',
      if (spec.dns.enabled && spec.dns.enableFakeIp) 'store_fakeip': true,
    };

    final configMap = <String, dynamic>{
      'log': {'level': input.runtime.logLevel, 'timestamp': true},
      'dns': ?dnsBlock,
      'inbounds': inbounds,
      'outbounds': outbounds,
      'route': routeBlock,
      'experimental': {'clash_api': clashApi, 'cache_file': cacheFile},
    };

    // 7. 清理悬空 domain_resolver 并执行出站引用图静态校验。
    dropStaleDomainResolvers(configMap, dnsBlock);
    final graphIssues = findOutboundGraphIssues(configMap);
    if (graphIssues.isNotEmpty) {
      throw FormatException(graphIssues.join('；'));
    }

    // 8. 应用用户显式高级 JSON Merge Patch 覆盖。
    var output = configMap;
    var finalNodeCount = nodeOutbounds.length;
    if (spec.overrides.isNotEmpty) {
      final base = ConfigDocument.parse(jsonEncode(configMap));
      final merged = base.overlay(spec.overrides);
      merged.validate();
      output = merged.root;
      final changes = base.changesTo(output);
      if (changes.isNotEmpty) {
        warnings.add('高级覆盖生效 · ${changes.length} 处变更');
      }
      if (spec.overrides.containsKey('outbounds')) {
        groupTags.clear();
        finalNodeCount = 0;
        for (final item
            in (output['outbounds'] as List? ?? const []).whereType<Map>()) {
          final type = item['type'];
          if (type == 'selector' || type == 'urltest') {
            final tag = item['tag']?.toString() ?? '';
            if (tag.isNotEmpty) groupTags.add(tag);
          } else if (!const {'direct', 'block', 'dns'}.contains(type)) {
            finalNodeCount++;
          }
        }
        warnings.add('outbounds 已整体替换，自动分组和订阅节点不再决定出站列表。');
      }
    }

    return SingBoxCompileResult(
      targetVersion: targetVersion,
      configJson: _prettyEncoder.convert(output),
      configMap: output,
      nodeCount: finalNodeCount,
      filteredOutCount: collected.filteredOutCount,
      duplicateCount: collected.duplicates,
      groupTags: groupTags,
      warnings: warnings,
    );
  }

  List<String> _resolveCustomGroupMembers({
    required ManagedStrategyGroup group,
    required List<String> nodeTags,
    required Set<String> knownTags,
  }) {
    final result = <String>[];
    final seen = <String>{};

    // 1. 显式指定的有效成员（忽略不存在或指向自身的引用）
    for (final rawMember in group.members) {
      final member = rawMember.trim();
      if (member.isEmpty || member == group.tag.trim()) continue;
      if (knownTags.contains(member) && seen.add(member)) {
        result.add(member);
      }
    }

    // 2. 关键词匹配的真实节点（若未指定显式成员且未填关键词，则匹配全部节点）
    final shouldMatchKeywords =
        group.includeKeywords.isNotEmpty ||
        group.excludeKeywords.isNotEmpty ||
        group.members.isEmpty;
    if (shouldMatchKeywords) {
      final filter = NodeNameFilter(
        group.includeKeywords,
        group.excludeKeywords,
      );
      for (final tag in nodeTags) {
        if (filter.accepts(tag) && seen.add(tag)) {
          result.add(tag);
        }
      }
    }

    if (group.includeDirect &&
        group.type == StrategyGroupType.selector &&
        seen.add('direct')) {
      result.add('direct');
    }
    return result;
  }

  String _pickSelectorDefault({
    required KernelConfig config,
    required String tag,
    required List<String> members,
    required String fallback,
  }) {
    final saved = config.selectedOutboundForGroup(tag);
    if (saved != null && members.contains(saved)) return saved;
    return fallback;
  }
}
