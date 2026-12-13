import '../../config/config_policy.dart';
import '../../config/dns_route_builder.dart';
import '../../models/dns_route_options.dart';
import '../../models/kernel_config.dart';
import 'v114_route_emitter.dart';

/// sing-box v1.14 DNS 块发射器（typed DNS servers + FakeIP + match_response 校验）。
class V114DnsEmitter {
  const V114DnsEmitter();

  static const Set<String> _responseOnlyKeys = <String>{
    'ip_cidr',
    'ip_is_private',
    'ip_accept_any',
    'response_rcode',
    'response_answer',
    'response_ns',
    'response_extra',
  };

  static const Set<String> _metaKeys = <String>{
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

  Map<String, dynamic> emit({
    required DnsSpec dnsSpec,
    required bool bypassLanAndChina,
    required bool enableIpv6,
    required bool hasNodes,
    required String primaryProxyTag,
    required Set<String> outboundTags,
    required V114RoutingPlan routingPlan,
    required Set<String> knownRuleSetTags,
  }) {
    final servers = <Map<String, dynamic>>[
      buildDnsServer(spec: dnsSpec.directUpstream, tag: 'dns-direct'),
      if (hasNodes)
        buildDnsServer(
          spec: dnsSpec.remoteUpstream,
          tag: 'dns-remote',
          detour: primaryProxyTag,
          domainResolver: 'dns-direct',
        ),
      {'type': 'local', 'tag': 'dns-local'},
      if (dnsSpec.enableFakeIp)
        {
          'type': 'fakeip',
          'tag': 'dns-fakeip',
          'inet4_range': '198.18.0.0/15',
          if (enableIpv6) 'inet6_range': 'fc00::/18',
        },
    ];

    final serverTags = <String>{for (final s in servers) s['tag'] as String};

    // 追加用户自定义 DNS 服务器（过滤悬空 detour / domain_resolver 与重复 tag）。
    for (final custom in dnsSpec.customServers) {
      if (!custom.enabled) continue;
      final tag = custom.tag.trim();
      if (tag.isEmpty || serverTags.contains(tag)) continue;
      final built = _buildCustomDnsServer(
        custom,
        outboundTags: outboundTags,
        knownServerTags: serverTags,
        primaryProxyTag: primaryProxyTag,
      );
      if (built == null) continue;
      servers.add(built);
      serverTags.add(tag);
    }

    final rules = <Map<String, dynamic>>[
      // 节点服务器域名必须走直连 DNS，不能经过代理或 FakeIP。
      if (routingPlan.nodeDomains.isNotEmpty)
        {'domain': routingPlan.nodeDomains, 'server': 'dns-direct'},
      if (hasNodes) {'clash_mode': 'global', 'server': 'dns-remote'},
      {'clash_mode': 'direct', 'server': 'dns-direct'},
      if (bypassLanAndChina)
        {
          'domain_suffix': DnsRouteDefaults.lanDomainSuffixes,
          'server': 'dns-local',
        },
      if (routingPlan.adsMatch != null)
        {...routingPlan.adsMatch!, 'action': 'reject'},
    ];

    // 用户自定义 DNS 规则（sing-box v1.14 response-only 字段需要 match_response）。
    final userBuilt = buildDnsRules(
      dnsSpec.rules,
      knownRuleSetTags: knownRuleSetTags,
    );
    for (final rawRule in userBuilt) {
      final copy = Map<String, dynamic>.from(rawRule);
      if (copy['match_response'] != true) {
        for (final key in _responseOnlyKeys) {
          copy.remove(key);
        }
        if (!copy.keys.any((k) => !_metaKeys.contains(k))) {
          continue;
        }
      }
      final targetServer = copy['server'];
      if (targetServer is String &&
          targetServer.isNotEmpty &&
          !serverTags.contains(targetServer)) {
        continue;
      }
      rules.add(copy);
    }

    final requestedFinal = dnsSpec.finalServer.trim();
    final effectiveFinal =
        requestedFinal.isNotEmpty && serverTags.contains(requestedFinal)
        ? requestedFinal
        : (serverTags.contains(routingPlan.dnsFinal)
              ? routingPlan.dnsFinal
              : 'dns-direct');

    // 分流顺序与路由保持一致；白名单模式（dns.final == dns-remote）下代理域名由兜底接管，
    // 无需重复输出应用/自定义组/国际代理域名 DNS 规则。
    final proxyFallback = effectiveFinal == 'dns-remote';
    final fakeIpRule = <String, dynamic>{
      'query_type': <String>['A', if (enableIpv6) 'AAAA'],
      'server': 'dns-fakeip',
    };
    for (final domainRoute in routingPlan.domains) {
      if (domainRoute.outbound == 'direct') {
        rules.add({...domainRoute.match, 'server': 'dns-direct'});
      } else if (!proxyFallback) {
        if (dnsSpec.enableFakeIp) {
          rules.add({...domainRoute.match, ...fakeIpRule});
        }
        if (serverTags.contains('dns-remote')) {
          rules.add({...domainRoute.match, 'server': 'dns-remote'});
        }
      }
    }

    if (dnsSpec.enableFakeIp && proxyFallback) {
      rules.add(fakeIpRule);
    }

    return <String, dynamic>{
      'servers': servers,
      'rules': rules,
      'final': effectiveFinal,
      if (dnsSpec.strategy.trim().isNotEmpty)
        'strategy': dnsSpec.strategy.trim(),
    };
  }

  Map<String, dynamic>? _buildCustomDnsServer(
    CustomDnsServer custom, {
    required Set<String> outboundTags,
    required Set<String> knownServerTags,
    required String primaryProxyTag,
  }) {
    final tag = custom.tag.trim();
    final entry = <String, dynamic>{'type': custom.type.id, 'tag': tag};

    switch (custom.type) {
      case CustomDnsServerType.local:
        break;
      case CustomDnsServerType.hosts:
        break;
      case CustomDnsServerType.fakeip:
        entry['inet4_range'] = custom.inet4Range.trim().isNotEmpty
            ? custom.inet4Range.trim()
            : '198.18.0.0/15';
        if (custom.inet6Range.trim().isNotEmpty) {
          entry['inet6_range'] = custom.inet6Range.trim();
        }
      case CustomDnsServerType.dhcp:
        if (custom.server.trim().isNotEmpty) {
          entry['interface'] = custom.server.trim();
        }
      case CustomDnsServerType.udp:
      case CustomDnsServerType.tcp:
      case CustomDnsServerType.tls:
      case CustomDnsServerType.https:
      case CustomDnsServerType.quic:
      case CustomDnsServerType.h3:
        final server = custom.server.trim();
        if (server.isEmpty) return null;
        entry['server'] = server;
        if (custom.serverPort != null && custom.serverPort! > 0) {
          entry['server_port'] = custom.serverPort;
        }
        if ((custom.type == CustomDnsServerType.https ||
                custom.type == CustomDnsServerType.h3) &&
            custom.path.trim().isNotEmpty) {
          entry['path'] = custom.path.trim();
        }
        if (custom.type == CustomDnsServerType.tls ||
            custom.type == CustomDnsServerType.https ||
            custom.type == CustomDnsServerType.quic ||
            custom.type == CustomDnsServerType.h3) {
          final sni = custom.tlsServerName.trim().isNotEmpty
              ? custom.tlsServerName.trim()
              : knownDnsTlsServerName(server);
          entry['tls'] = <String, dynamic>{
            'enabled': true,
            if (sni != null && sni.isNotEmpty) 'server_name': sni,
          };
        }
        final resolvedDetour = _resolveDetour(
          custom.detour,
          outboundTags: outboundTags,
          primaryProxyTag: primaryProxyTag,
        );
        if (resolvedDetour != null) {
          entry['detour'] = resolvedDetour;
        }
        final resolver = custom.domainResolver.trim();
        if (!isIpAddress(server)) {
          if (resolver.isNotEmpty && knownServerTags.contains(resolver)) {
            entry['domain_resolver'] = resolver;
          } else if (knownServerTags.contains('dns-direct')) {
            entry['domain_resolver'] = 'dns-direct';
          }
        }
    }
    return entry;
  }

  String? _resolveDetour(
    String rawDetour, {
    required Set<String> outboundTags,
    required String primaryProxyTag,
  }) {
    final trimmed = rawDetour.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed == 'proxy' && outboundTags.contains(primaryProxyTag)) {
      return primaryProxyTag;
    }
    if (outboundTags.contains(trimmed)) return trimmed;
    return null;
  }
}
