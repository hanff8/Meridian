import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/config/dns_route_builder.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';

ProfileEntry _profile() {
  return ProfileEntry(
    id: 'test',
    name: 'test',
    kind: ProfileKind.builtIn,
    updatedAt: DateTime(2026, 1, 1),
    nodes: const [
      ProxyNode(
        tag: 'jp-01',
        protocol: 'vless',
        server: 'jp.example.com',
        serverPort: 443,
        outboundConfig: {
          'type': 'vless',
          'tag': 'jp-01',
          'server': 'jp.example.com',
          'server_port': 443,
          'uuid': 'b831381d-6324-4d53-ad4f-8cda48b30811',
        },
      ),
    ],
  );
}

void main() {
  group('DnsRouteDefaults', () {
    test('provides >= 3 default DNS rules and a CN-direct default route rule',
        () {
      final dns = DnsRouteDefaults.dnsRules();
      expect(dns.length, greaterThanOrEqualTo(3));
      // Default CN-direct rule routes .cn to dns-direct.
      final cnDirect = dns.firstWhere((r) => r.id == 'dns-cn-direct');
      expect(cnDirect.server, 'dns-direct');
      expect(cnDirect.domainSuffixes, contains('.cn'));

      // Default route rules contain the CN-domain-direct split (editable).
      final routes = DnsRouteDefaults.routeRules();
      final cnRule = routes.firstWhere((r) => r.id == 'route-cn-direct');
      expect(cnRule.action, RouteRuleAction.route);
      expect(cnRule.outbound, 'direct');
      expect(cnRule.domainSuffixes, contains('.cn'));
      expect(cnRule.domainSuffixes, contains('qq.com'));
      expect(cnRule.enabled, isTrue);
      // Base sniff/hijack/private rules are added by the synthesizer, not here
      // (avoids duplicate rules in the final config).
      expect(routes.any((r) => r.sniff), isFalse);
      expect(routes.any((r) => r.hijackDns), isFalse);
    });

    test('returns independent copies (mutation-safe)', () {
      final a = DnsRouteDefaults.dnsRules();
      final b = DnsRouteDefaults.dnsRules();
      expect(identical(a, b), isFalse);
      a.clear();
      expect(b, isNotEmpty);
    });
  });

  group('AppSettings DNS/route fields', () {
    test('defaults are applied when omitted', () {
      const s = AppSettings();
      expect(s.dnsEnabled, isTrue);
      expect(s.dnsFinal, 'dns-remote');
      expect(s.dnsIndependentCache, isTrue);
      expect(s.routeFinal, 'proxy');
      expect(s.routeAutoDetectInterface, isTrue);
      expect(s.dnsRules.length, greaterThanOrEqualTo(3));
      expect(s.routeRules, isNotEmpty);
    });

    test('fromJson falls back to defaults for old settings.json (no new keys)',
        () {
      // Simulate an old settings.json that predates the DNS/route fields.
      final old = <String, dynamic>{
        'mixedPort': 7890,
        'routingMode': 'rule',
        'logLevel': 'warn',
      };
      final s = AppSettings.fromJson(old);
      expect(s.dnsEnabled, isTrue);
      expect(s.dnsFinal, 'dns-remote');
      expect(s.dnsIndependentCache, isTrue);
      expect(s.routeFinal, 'proxy');
      expect(s.routeAutoDetectInterface, isTrue);
      expect(s.dnsRules.length, greaterThanOrEqualTo(3));
      expect(s.routeRules, isNotEmpty);
      // Pre-existing fields still parsed.
      expect(s.mixedPort, 7890);
      expect(s.logLevel, 'warn');
    });

    test('round-trips custom dnsRules/routeRules through toJson/fromJson', () {
      final settings = AppSettings(
        dnsEnabled: false,
        dnsFinal: 'dns-local',
        routeFinal: 'direct',
        routeAutoDetectInterface: false,
        dnsRules: const [
          DnsRule(
            id: 'r1',
            domainSuffixes: ['.test'],
            server: 'dns-local',
          ),
        ],
        routeRules: const [
          RouteRule(
            id: 'rr1',
            domainKeywords: ['ads'],
            action: RouteRuleAction.reject,
          ),
        ],
      );
      final restored = AppSettings.fromJson(
        Map<String, dynamic>.from(jsonDecode(jsonEncode(settings.toJson()))),
      );
      expect(restored.dnsEnabled, isFalse);
      expect(restored.dnsFinal, 'dns-local');
      expect(restored.routeFinal, 'direct');
      expect(restored.routeAutoDetectInterface, isFalse);
      expect(restored.dnsRules.single.domainSuffixes, ['.test']);
      expect(restored.dnsRules.single.action, DnsRuleAction.route);
      expect(restored.dnsRules.single.toJson().containsKey('name'), isFalse);
      expect(restored.routeRules.single.action, RouteRuleAction.reject);
      expect(restored.routeRules.single.domainKeywords, ['ads']);
      expect(restored.routeRules.single.toJson().containsKey('name'), isFalse);
    });

    test('DnsRule/RouteRule fromJson ignores legacy name and toJson omits name',
        () {
      final dnsRule = DnsRule.fromJson(const {
        'id': 'legacy-dns',
        'name': '旧版规则名称',
        'domainSuffixes': ['.cn'],
        'server': 'dns-direct',
        'action': 'route',
      });
      expect(dnsRule.id, 'legacy-dns');
      expect(dnsRule.domainSuffixes, ['.cn']);
      expect(dnsRule.server, 'dns-direct');
      expect(dnsRule.toJson().containsKey('name'), isFalse);

      final routeRule = RouteRule.fromJson(const {
        'id': 'legacy-route',
        'name': '旧版路由名称',
        'domainKeywords': ['ads'],
        'action': 'reject',
      });
      expect(routeRule.id, 'legacy-route');
      expect(routeRule.domainKeywords, ['ads']);
      expect(routeRule.action, RouteRuleAction.reject);
      expect(routeRule.toJson().containsKey('name'), isFalse);
    });
  });

  group('ConfigSynthesizer dns/route synthesis', () {
    test('drives route.rules from structured routeRules (custom rules)', () {
      final settings = AppSettings(
        routeRules: [
          const RouteRule(id: 'sniff', sniff: true),
          const RouteRule(
            id: 'ads',
            domainKeywords: ['doubleclick'],
            action: RouteRuleAction.reject,
          ),
          const RouteRule(
            id: 'cn',
            domainSuffixes: ['.cn'],
            action: RouteRuleAction.route,
            outbound: 'direct',
          ),
        ],
      );
      final cfg = ConfigSynthesizer.buildConfigMap(
        profile: _profile(),
        settings: settings,
      );
      final route = cfg['route'] as Map<String, dynamic>;
      final rules = (route['rules'] as List).cast<Map<String, dynamic>>();

      // Base rules preserved in order.
      expect(rules.first['action'], 'sniff');
      expect(rules[1]['action'], 'hijack-dns');
      expect(rules[2]['ip_is_private'], isTrue);
      expect(rules[3]['clash_mode'], 'direct');
      expect(rules[4]['clash_mode'], 'global');

      // Custom rules appended, mapped to valid sing-box fields.
      final rejectRule =
          rules.firstWhere((r) => r['domain_keyword']?.toString() == '[doubleclick]');
      expect(rejectRule['action'], 'reject');
      final cnRule = rules.firstWhere((r) => r['domain_suffix']?.toString() == '[.cn]');
      expect(cnRule['outbound'], 'direct');

      // No geoip/geosite legacy fields (removed in sing-box 1.12).
      expect(rules.every((r) => !r.containsKey('geoip')), isTrue);
      expect(rules.every((r) => !r.containsKey('geosite')), isTrue);

      // route.final honours settings.routeFinal.
      expect(route['final'], 'proxy');
    });

    test('drives dns.rules from structured dnsRules; dns.final from settings',
        () {
      final settings = AppSettings(
        dnsFinal: 'dns-local',
        dnsRules: [
          const DnsRule(
            id: 'cn',
            domainSuffixes: ['.cn'],
            server: 'dns-direct',
          ),
          const DnsRule(
            id: 'block',
            domainKeywords: ['tracker'],
            action: DnsRuleAction.reject,
          ),
        ],
      );
      final cfg = ConfigSynthesizer.buildConfigMap(
        profile: _profile(),
        settings: settings,
      );
      final dns = cfg['dns'] as Map<String, dynamic>;
      expect(dns['final'], 'dns-local');
      expect(dns['independent_cache'], isTrue);
      final rules = (dns['rules'] as List).cast<Map<String, dynamic>>();
      final cnRule =
          rules.firstWhere((r) => r['domain_suffix']?.toString() == '[.cn]');
      expect(cnRule['server'], 'dns-direct');
      final rejectRule = rules.firstWhere((r) => r['action'] == 'reject');
      expect(rejectRule['domain_keyword'], ['tracker']);
    });

    test('dnsEnabled=false omits the dns block entirely', () {
      final cfg = ConfigSynthesizer.buildConfigMap(
        profile: _profile(),
        settings: const AppSettings(dnsEnabled: false),
      );
      expect(cfg.containsKey('dns'), isFalse);
      // route still present and valid.
      expect(cfg['route'], isA<Map>());
    });

    test('route.final follows routing mode: direct mode -> direct', () {
      final directCfg = ConfigSynthesizer.buildConfigMap(
        profile: _profile(),
        settings: const AppSettings(routingMode: RoutingMode.direct),
      );
      expect((directCfg['route'] as Map)['final'], 'direct');

      final ruleCfg = ConfigSynthesizer.buildConfigMap(
        profile: _profile(),
        settings: const AppSettings(routingMode: RoutingMode.rule),
      );
      // rule mode falls through to proxy for overseas traffic.
      expect((ruleCfg['route'] as Map)['final'], 'proxy');
    });

    test('routeAutoDetectInterface is honoured', () {
      final off = ConfigSynthesizer.buildConfigMap(
        profile: _profile(),
        settings: const AppSettings(routeAutoDetectInterface: false),
      );
      expect((off['route'] as Map)['auto_detect_interface'], isFalse);
    });
  });
}
