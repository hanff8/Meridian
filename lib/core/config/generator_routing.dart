part of 'config_generator.dart';

/// 只对生成器拥有的规则分组，保留自定义组及应用目录各自的顺序。
typedef _DomainRoute = ({Map<String, dynamic> match, String outbound});

class _GeneratorRouting {
  const _GeneratorRouting({
    required this.nodeDomains,
    required this.customRejectDomains,
    required this.customDirectDomains,
    required this.customProxyDomains,
    required this.customRejectIps,
    required this.customDirectIps,
    required this.customProxyIps,
    required this.ads,
    required this.chinaDomainRule,
    required this.appAndCustomGroupRules,
    required this.intlRuleSetRule,
    required this.routeFinal,
    required this.dnsFinal,
  });

  final List<String> nodeDomains;
  final List<String> customRejectDomains;
  final List<String> customDirectDomains;
  final List<String> customProxyDomains;
  final List<String> customRejectIps;
  final List<String> customDirectIps;
  final List<String> customProxyIps;
  final Map<String, dynamic>? ads;
  final _DomainRoute? chinaDomainRule;
  final List<_DomainRoute> appAndCustomGroupRules;
  final _DomainRoute? intlRuleSetRule;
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
    final customDirectIps = _cleanIpList(recipe.customDirectIps);
    final customProxyIps = _cleanIpList(recipe.customProxyIps);
    final customRejectIps = _cleanIpList(recipe.customRejectIps);

    final _DomainRoute? chinaDomainRule = !recipe.bypassChina
        ? null
        : (
            match: {
              if (knownRuleSetTags.contains('geosite-cn'))
                'rule_set': 'geosite-cn'
              else
                'domain_suffix': DnsRouteDefaults.chinaDomainSuffixes
                    .where(
                      (s) => !DnsRouteDefaults.lanDomainSuffixes.contains(s),
                    )
                    .toList(),
            },
            outbound: 'direct',
          );

    final appAndCustomGroupRules = <_DomainRoute>[
      for (final group in customGroups)
        if (group.domainSuffixes.isNotEmpty)
          (match: {'domain_suffix': group.domainSuffixes}, outbound: group.tag),
      if (hasNodes)
        for (final app in apps)
          (match: {'domain_suffix': app.domains}, outbound: 'app-${app.id}'),
    ];

    final _DomainRoute? intlRuleSetRule =
        hasNodes && knownRuleSetTags.contains('geosite-geolocation-!cn')
        ? (
            match: {'rule_set': 'geosite-geolocation-!cn'},
            outbound: primaryProxyTag,
          )
        : null;

    return _GeneratorRouting(
      nodeDomains: hosts.toList(),
      customRejectDomains: customReject,
      customDirectDomains: customDirect,
      customProxyDomains: customProxy,
      customRejectIps: customRejectIps,
      customDirectIps: customDirectIps,
      customProxyIps: customProxyIps,
      ads: !recipe.blockAds
          ? null
          : {
              if (knownRuleSetTags.contains('category-ads-all'))
                'rule_set': 'category-ads-all'
              else
                'domain_suffix': ConfigGenerator._builtinAdDomainSuffixes,
            },
      chinaDomainRule: chinaDomainRule,
      appAndCustomGroupRules: appAndCustomGroupRules,
      intlRuleSetRule: intlRuleSetRule,
      routeFinal: selector
          ? 'final'
          : proxyDefault
          ? primaryProxyTag
          : 'direct',
      dnsFinal: proxyDefault ? 'dns-remote' : 'dns-direct',
    );
  }

  List<Map<String, dynamic>> proxyDnsRules(ConfigGeneratorRecipe recipe) {
    final proxyFallback = dnsFinal == 'dns-remote';
    if (proxyFallback) return const <Map<String, dynamic>>[];
    final fakeIp = _fakeIpRule(recipe);
    final rules = <Map<String, dynamic>>[];
    for (final rule in [...appAndCustomGroupRules, ?intlRuleSetRule]) {
      if (recipe.enableFakeIp) rules.add({...rule.match, ...fakeIp});
      rules.add({...rule.match, 'server': 'dns-remote'});
    }
    return rules;
  }

  Map<String, dynamic> fakeIpRule(ConfigGeneratorRecipe recipe) =>
      _fakeIpRule(recipe);

  static Map<String, dynamic> _fakeIpRule(ConfigGeneratorRecipe recipe) => {
    'query_type': ['A', if (recipe.enableIpv6) 'AAAA'],
    'server': 'dns-fakeip',
  };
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

List<String> _cleanIpList(List<String> raw) {
  final seen = <String>{};
  final cleaned = <String>[];
  for (final item in raw) {
    final normalized = item.trim();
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
