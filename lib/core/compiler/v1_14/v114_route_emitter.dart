import '../../config/app_grouper.dart';
import '../../config/dns_route_builder.dart';
import '../../config/rule_set_catalog.dart';
import '../../models/dns_route_options.dart';
import '../../models/kernel_config.dart';

typedef V114DomainRoute = ({Map<String, dynamic> match, String outbound});

class V114CustomGroupRoute {
  const V114CustomGroupRoute({required this.tag, required this.domainSuffixes});

  final String tag;
  final List<String> domainSuffixes;
}

/// DNS 与路由共享的分流顺序计划：
/// 默认代理时先匹配直连例外，默认直连时先匹配代理例外，保留各组原始顺序。
class V114RoutingPlan {
  const V114RoutingPlan({
    required this.domains,
    required this.nodeDomains,
    required this.adsMatch,
    required this.routeFinal,
    required this.dnsFinal,
  });

  final List<V114DomainRoute> domains;
  final List<String> nodeDomains;
  final Map<String, dynamic>? adsMatch;
  final String routeFinal;
  final String dnsFinal;

  static const List<String> builtinAdDomainSuffixes = <String>[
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

  static const List<String> chinaCidrs = <String>[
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

  factory V114RoutingPlan.build({
    required ManagedKernelSpec spec,
    required bool hasNodes,
    required List<String> nodeDomains,
    required List<AppGroup> apps,
    required String primaryProxyTag,
    required List<V114CustomGroupRoute> customGroups,
    required Set<String> knownRuleSetTags,
  }) {
    final finalPolicy = spec.strategyGroups.finalPolicy;
    final proxyDefault = hasNodes && finalPolicy.defaultsToProxy;
    final useFinalSelector =
        finalPolicy == KernelFinalPolicy.selector &&
        primaryProxyTag == 'connect';

    final direct = <V114DomainRoute>[
      if (spec.route.bypassLanAndChina)
        (
          match: {
            if (knownRuleSetTags.contains('geosite-cn'))
              'rule_set': 'geosite-cn'
            else
              'domain_suffix': DnsRouteDefaults.chinaDomainSuffixes
                  .where((s) => !DnsRouteDefaults.lanDomainSuffixes.contains(s))
                  .toList(),
          },
          outbound: 'direct',
        ),
    ];

    final proxy = <V114DomainRoute>[
      for (final group in customGroups)
        if (group.domainSuffixes.isNotEmpty)
          (match: {'domain_suffix': group.domainSuffixes}, outbound: group.tag),
      if (hasNodes) ...[
        for (final app in apps)
          (match: {'domain_suffix': app.domains}, outbound: 'app-${app.id}'),
        if (knownRuleSetTags.contains('geosite-geolocation-!cn'))
          (
            match: {'rule_set': 'geosite-geolocation-!cn'},
            outbound: primaryProxyTag,
          ),
      ],
    ];

    return V114RoutingPlan(
      domains: proxyDefault ? [...direct, ...proxy] : [...proxy, ...direct],
      nodeDomains: nodeDomains,
      adsMatch: !spec.route.blockAds
          ? null
          : {
              if (knownRuleSetTags.contains('category-ads-all'))
                'rule_set': 'category-ads-all'
              else
                'domain_suffix': builtinAdDomainSuffixes,
            },
      routeFinal: useFinalSelector
          ? 'final'
          : proxyDefault
          ? primaryProxyTag
          : 'direct',
      dnsFinal: proxyDefault ? 'dns-remote' : 'dns-direct',
    );
  }
}

/// sing-box v1.14 路由与规则集块发射器。
class V114RouteEmitter {
  const V114RouteEmitter();

  List<Map<String, dynamic>> emitRuleSets({
    required RouteSpec routeSpec,
    required String ruleSetHubTemplate,
    required bool hasNodes,
    required String primaryProxyTag,
    required Set<String> outboundTags,
    required Map<String, String> localRuleSetPaths,
    required bool skipUncachedRemoteRuleSets,
  }) {
    final entries = <Map<String, dynamic>>[];
    final addedTags = <String>{};

    if (routeSpec.ruleSource == KernelRuleSource.srsRuleSets) {
      final wantTags = <String>[
        if (routeSpec.blockAds) 'category-ads-all',
        if (routeSpec.bypassLanAndChina) 'geosite-cn',
        if (routeSpec.bypassLanAndChina) 'geoip-cn',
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
          hubTemplate: ruleSetHubTemplate,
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

    for (final custom in routeSpec.ruleSets) {
      if (!custom.enabled) continue;
      final tag = custom.tag.trim();
      if (tag.isEmpty || !addedTags.add(tag)) continue;

      final cachedPath = localRuleSetPaths[tag]?.trim() ?? '';
      if (custom.type == RouteRuleSetType.local) {
        final localPath = custom.path.trim().isNotEmpty
            ? custom.path.trim()
            : cachedPath;
        if (localPath.isEmpty) continue;
        entries.add({
          'tag': tag,
          'type': 'local',
          'format': custom.format.id,
          'path': localPath,
        });
      } else {
        if (cachedPath.isNotEmpty) {
          entries.add({
            'tag': tag,
            'type': 'local',
            'format': 'binary',
            'path': cachedPath,
          });
          continue;
        }
        if (skipUncachedRemoteRuleSets) continue;
        final url = custom.url.trim();
        if (url.isEmpty) continue;
        final rawDetour = custom.downloadDetour.trim();
        final resolvedDetour = rawDetour.isEmpty
            ? (hasNodes ? primaryProxyTag : null)
            : (rawDetour == 'proxy' && outboundTags.contains(primaryProxyTag)
                  ? primaryProxyTag
                  : (outboundTags.contains(rawDetour) ? rawDetour : null));
        entries.add({
          'tag': tag,
          'type': 'remote',
          'format': custom.format.id,
          'url': url,
          'download_detour': ?resolvedDetour,
          if (custom.updateInterval.trim().isNotEmpty)
            'update_interval': custom.updateInterval.trim(),
        });
      }
    }

    return entries;
  }

  Map<String, dynamic> emitRouteBlock({
    required RouteSpec routeSpec,
    required bool dnsEnabled,
    required Set<String> dnsServerTags,
    required bool hasNodes,
    required String primaryProxyTag,
    required Set<String> outboundTags,
    required V114RoutingPlan routingPlan,
    required List<Map<String, dynamic>> ruleSetEntries,
    required Set<String> knownRuleSetTags,
  }) {
    final rules = <Map<String, dynamic>>[
      {'action': 'sniff'},
      {'protocol': 'dns', 'action': 'hijack-dns'},
      if (hasNodes) {'clash_mode': 'global', 'outbound': primaryProxyTag},
      {'clash_mode': 'direct', 'outbound': 'direct'},
      if (routeSpec.bypassLanAndChina)
        {'ip_is_private': true, 'outbound': 'direct'},
      if (routeSpec.bypassLanAndChina)
        {
          'domain_suffix': DnsRouteDefaults.lanDomainSuffixes,
          'outbound': 'direct',
        },
      if (routingPlan.adsMatch != null)
        {...routingPlan.adsMatch!, 'action': 'reject'},
    ];

    // 用户自定义路由规则
    final userRules = buildRouteRules(
      routeSpec.rules,
      proxyTag: primaryProxyTag,
      directTag: 'direct',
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

    for (final domainRoute in routingPlan.domains) {
      rules.add({...domainRoute.match, 'outbound': domainRoute.outbound});
    }

    if (routeSpec.bypassLanAndChina) {
      rules.add({
        if (knownRuleSetTags.contains('geoip-cn'))
          'rule_set': 'geoip-cn'
        else
          'ip_cidr': V114RoutingPlan.chinaCidrs,
        'outbound': 'direct',
      });
    }

    final requestedFinal = routeSpec.finalOutbound.trim();
    final mappedFinal = requestedFinal == 'proxy'
        ? primaryProxyTag
        : requestedFinal;
    final effectiveFinal =
        mappedFinal.isNotEmpty && outboundTags.contains(mappedFinal)
        ? mappedFinal
        : routingPlan.routeFinal;

    String? defaultResolver;
    if (dnsEnabled) {
      final requestedResolver = routeSpec.defaultDomainResolver.trim();
      if (requestedResolver.isNotEmpty &&
          dnsServerTags.contains(requestedResolver)) {
        defaultResolver = requestedResolver;
      } else if (dnsServerTags.contains('dns-direct')) {
        defaultResolver = 'dns-direct';
      } else if (dnsServerTags.isNotEmpty) {
        defaultResolver = dnsServerTags.first;
      }
    }

    return <String, dynamic>{
      'auto_detect_interface': routeSpec.autoDetectInterface,
      if (routeSpec.findProcess) 'find_process': true,
      if (routeSpec.overrideAndroidVpn) 'override_android_vpn': true,
      if (routeSpec.defaultInterface.trim().isNotEmpty)
        'default_interface': routeSpec.defaultInterface.trim(),
      if (routeSpec.defaultMark > 0) 'default_mark': routeSpec.defaultMark,
      'default_domain_resolver': ?defaultResolver,
      if (routeSpec.defaultNetworkStrategy.trim().isNotEmpty)
        'default_network_strategy': routeSpec.defaultNetworkStrategy.trim(),
      if (routeSpec.defaultNetworkType.isNotEmpty)
        'default_network_type': routeSpec.defaultNetworkType,
      if (routeSpec.defaultFallbackNetworkType.isNotEmpty)
        'default_fallback_network_type': routeSpec.defaultFallbackNetworkType,
      if (routeSpec.defaultFallbackDelay.trim().isNotEmpty)
        'default_fallback_delay': routeSpec.defaultFallbackDelay.trim(),
      if (ruleSetEntries.isNotEmpty) 'rule_set': ruleSetEntries,
      'rules': rules,
      'final': effectiveFinal,
    };
  }
}
