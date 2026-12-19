part of 'config_generator.dart';

/// 只对生成器拥有的规则分组，保留自定义组及应用目录各自的顺序。
typedef _DomainRoute = ({Map<String, dynamic> match, String outbound});

class _GeneratorRouting {
  const _GeneratorRouting({
    required this.domains,
    required this.nodeDomains,
    required this.customRejectDomains,
    required this.ads,
    required this.routeFinal,
    required this.dnsFinal,
  });

  final List<_DomainRoute> domains;
  final List<String> nodeDomains;
  final List<String> customRejectDomains;
  final Map<String, dynamic>? ads;
  final String routeFinal;
  final String dnsFinal;

  factory _GeneratorRouting.build({
    required ConfigGeneratorRecipe recipe,
    required List<Map<String, dynamic>> nodeOutbounds,
    required List<AppGroup> apps,
    required String primaryProxyTag,
    required List<_BuiltCustomGroup> customGroups,
    required Set<String> knownRuleSetTags,
  }) {
    final hasNodes = nodeOutbounds.isNotEmpty;
    final proxyDefault = hasNodes && recipe.finalPolicy.defaultsToProxy;
    final selector =
        recipe.finalPolicy == GeneratorFinalPolicy.selector &&
        primaryProxyTag == 'connect';
    final hosts = <String>{};
    // 覆盖出站数组后，只为最终配置中的服务器保留引导解析。
    final overridden = recipe.overrides['outbounds'];
    final servers = overridden is List
        ? overridden.whereType<Map>()
        : nodeOutbounds;
    for (final item in servers) {
      final server = item['server'];
      if (server is! String) continue;
      final host = server.trim().toLowerCase().replaceFirst(RegExp(r'\.$'), '');
      if (host.isNotEmpty && !isIpAddress(host)) hosts.add(host);
    }

    final customDirect = _cleanDomainList(recipe.customDirectDomains);
    final customProxy = _cleanDomainList(recipe.customProxyDomains);
    final customReject = _cleanDomainList(recipe.customRejectDomains);
    final customDirectRule = <_DomainRoute>[
      if (customDirect.isNotEmpty)
        (match: {'domain_suffix': customDirect}, outbound: 'direct'),
    ];
    final customProxyRule = <_DomainRoute>[
      if (hasNodes && customProxy.isNotEmpty)
        (match: {'domain_suffix': customProxy}, outbound: primaryProxyTag),
    ];

    final direct = <_DomainRoute>[
      if (recipe.bypassLanAndChina)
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
    final proxy = <_DomainRoute>[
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

    // 先处理用户自定义高优先级域名例外，再按默认出口相反/相同方向处理常规规则。
    return _GeneratorRouting(
      domains: proxyDefault
          ? [...customDirectRule, ...customProxyRule, ...direct, ...proxy]
          : [...customDirectRule, ...customProxyRule, ...proxy, ...direct],
      nodeDomains: hosts.toList(),
      customRejectDomains: customReject,
      ads: !recipe.blockAds
          ? null
          : {
              if (knownRuleSetTags.contains('category-ads-all'))
                'rule_set': 'category-ads-all'
              else
                'domain_suffix': ConfigGenerator._builtinAdDomainSuffixes,
            },
      routeFinal: selector
          ? 'final'
          : proxyDefault
          ? primaryProxyTag
          : 'direct',
      dnsFinal: proxyDefault ? 'dns-remote' : 'dns-direct',
    );
  }

  Iterable<Map<String, dynamic>> dnsRules(ConfigGeneratorRecipe recipe) sync* {
    final fakeIp = {
      'query_type': ['A', if (recipe.enableIpv6) 'AAAA'],
      'server': 'dns-fakeip',
    };
    final proxyFallback = dnsFinal == 'dns-remote';
    for (final rule in domains) {
      if (rule.outbound == 'direct') {
        yield {...rule.match, 'server': 'dns-direct'};
      } else if (!proxyFallback) {
        // 白名单模式（dns.final == dns-remote）下，代理域名均由末尾兜底
        // （含 FakeIP 兜底规则）统一接管，无需在 dns.rules 中重复列出。
        // 黑名单模式（dns.final == dns-direct）才需显式把代理域名指向 dns-remote。
        if (recipe.enableFakeIp) yield {...rule.match, ...fakeIp};
        yield {...rule.match, 'server': 'dns-remote'};
      }
    }
    if (recipe.enableFakeIp && proxyFallback) yield fakeIp;
  }
}

List<String> _cleanDomainList(List<String> raw) {
  final seen = <String>{};
  final cleaned = <String>[];
  for (final item in raw) {
    final normalized = item.trim().toLowerCase();
    if (normalized.isEmpty || !seen.add(normalized)) continue;
    cleaned.add(normalized);
  }
  return cleaned;
}

/// 设置页也会附带未编辑的内置规则，重复插入会提前终止匹配。
/// 只有 id 和内容都相同才跳过，编辑过的规则（包括沿用内置 id 的）仍按原序输出。
AppSettings _withoutGeneratorDefaults(AppSettings settings) {
  final defaults = {
    for (final rule in DnsRouteDefaults.defaultDnsRules)
      rule.id: jsonEncode(rule.toJson()),
    for (final rule in DnsRouteDefaults.defaultRouteRules)
      rule.id: jsonEncode(rule.toJson()),
  };
  return settings.copyWith(
    dnsRules: [
      for (final rule in settings.dnsRules)
        if (!defaults.containsKey(rule.id) ||
            defaults[rule.id] != jsonEncode(rule.toJson()))
          rule,
    ],
    routeRules: [
      for (final rule in settings.routeRules)
        if (!defaults.containsKey(rule.id) ||
            defaults[rule.id] != jsonEncode(rule.toJson()))
          rule,
    ],
  );
}
