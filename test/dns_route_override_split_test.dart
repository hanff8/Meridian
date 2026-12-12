import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/config/dns_route_builder.dart';
import 'package:meridian/core/config/outbound_graph.dart';
import 'package:meridian/core/config/subscribe_template.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/dns_route_options.dart';
import 'package:meridian/core/models/profile_entry.dart';

void main() {
  group('AppSettings DNS / 路由独立覆盖开关', () {
    test('旧 overrideProfileDnsRoute 键迁移为两个开关', () {
      final migrated = AppSettings.fromJson(
        const <String, dynamic>{'overrideProfileDnsRoute': true},
      );
      expect(migrated.overrideProfileDns, isTrue);
      expect(migrated.overrideProfileRoute, isTrue);
      expect(migrated.overrideProfileDnsRoute, isTrue);
    });

    test('新键存在时互不干扰', () {
      final split = AppSettings.fromJson(const <String, dynamic>{
        'overrideProfileDns': true,
        'overrideProfileRoute': false,
      });
      expect(split.overrideProfileDns, isTrue);
      expect(split.overrideProfileRoute, isFalse);
      // 兼容 getter 只在两者都打开时为 true。
      expect(split.overrideProfileDnsRoute, isFalse);

      final restored = AppSettings.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(jsonEncode(split.toJson())) as Map,
        ),
      );
      expect(restored.overrideProfileDns, isTrue);
      expect(restored.overrideProfileRoute, isFalse);
    });

    test('旧 JSON 缺失全部新字段时安全回退默认值', () {
      final empty = AppSettings.fromJson(const <String, dynamic>{});
      expect(empty.overrideProfileDns, isFalse);
      expect(empty.overrideProfileRoute, isFalse);
      expect(empty.ruleSetHubTemplate,
          AppSettings.defaultRuleSetHubTemplate);
      expect(empty.ruleSetSources, isEmpty);
      expect(empty.ruleSetDownloadViaProxy, isFalse);
    });

    test('copyWith 旧参数仍同时写两个开关，新参数优先', () {
      const settings = AppSettings();
      final both = settings.copyWith(overrideProfileDnsRoute: true);
      expect(both.overrideProfileDns, isTrue);
      expect(both.overrideProfileRoute, isTrue);

      final onlyDns = both.copyWith(
        overrideProfileDns: true,
        overrideProfileRoute: false,
      );
      expect(onlyDns.overrideProfileDns, isTrue);
      expect(onlyDns.overrideProfileRoute, isFalse);
      expect(onlyDns.toJson().containsKey('overrideProfileDnsRoute'), isTrue);
      expect(onlyDns.toJson().containsKey('overrideProfileDns'), isTrue);
      expect(onlyDns.toJson().containsKey('overrideProfileRoute'), isTrue);
    });

    test('RuleSetSource / RouteRuleSetEntry.sourceId 往返无损', () {
      const source = RuleSetSource(
        id: 'jsdelivr',
        name: 'jsDelivr',
        urlTemplate:
            'https://cdn.jsdelivr.net/gh/SagerNet/sing-{kind}@rule-set/{tag}.{ext}',
        enabled: false,
      );
      final restoredSource = RuleSetSource.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(jsonEncode(source.toJson())) as Map,
        ),
      );
      expect(restoredSource.id, source.id);
      expect(restoredSource.name, source.name);
      expect(restoredSource.urlTemplate, source.urlTemplate);
      expect(restoredSource.enabled, isFalse);

      const entry = RouteRuleSetEntry(
        id: 'rs',
        tag: 'geosite-cn',
        type: RouteRuleSetType.remote,
        format: RouteRuleSetFormat.binary,
        url: 'https://example.com/geosite-cn.srs',
        sourceId: 'jsdelivr',
        updateInterval: '1d',
      );
      final restoredEntry = RouteRuleSetEntry.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(jsonEncode(entry.toJson())) as Map,
        ),
      );
      expect(restoredEntry.sourceId, 'jsdelivr');
      expect(restoredEntry.toJson(), entry.toJson());
    });
  });

  group('4 种覆盖组合对原生 JSON 的正交替换', () {
    Map<String, dynamic> imported() => <String, dynamic>{
          'outbounds': <dynamic>[
            {'type': 'direct', 'tag': '直连'},
            {
              'type': 'vless',
              'tag': '我的节点',
              'server': 'hk.example.net',
              'server_port': 443,
              'uuid': '11111111-1111-1111-1111-111111111111',
              'domain_resolver': 'orig-dns',
            },
            {
              'type': 'selector',
              'tag': '我的策略',
              'outbounds': <String>['我的节点', '直连'],
            },
          ],
          'dns': <String, dynamic>{
            'servers': <dynamic>[
              {'type': 'udp', 'tag': 'orig-dns', 'server': '9.9.9.9'},
            ],
            'rules': <dynamic>[
              {'domain_suffix': ['orig.example'], 'server': 'orig-dns'},
            ],
            'final': 'orig-dns',
          },
          'route': <String, dynamic>{
            'rules': <dynamic>[
              {'domain_suffix': ['orig.example'], 'outbound': '我的策略'},
            ],
            'final': '我的策略',
          },
        };

    ProfileEntry rawProfile() => ProfileEntry(
          id: 'raw',
          name: 'raw',
          kind: ProfileKind.localConfig,
          updatedAt: DateTime(2026, 1, 1),
          rawSingBoxJson: jsonEncode(imported()),
        );

    AppSettings settingsWith({
      required bool overrideDns,
      required bool overrideRoute,
    }) =>
        AppSettings(
          overrideProfileDns: overrideDns,
          overrideProfileRoute: overrideRoute,
          dnsRules: const [
            DnsRule(
              id: 'custom-dns',
              domainSuffixes: ['custom.example'],
              server: 'dns-remote',
            ),
          ],
          routeRules: const [
            RouteRule(
              id: 'custom-route',
              domainSuffixes: ['custom.example'],
              action: RouteRuleAction.route,
              outbound: 'proxy',
            ),
          ],
        );

    Map<String, dynamic> synthesize({
      required bool overrideDns,
      required bool overrideRoute,
    }) =>
        jsonDecode(ConfigSynthesizer.synthesize(
          profile: rawProfile(),
          settings: settingsWith(
            overrideDns: overrideDns,
            overrideRoute: overrideRoute,
          ),
        )) as Map<String, dynamic>;

    Set<String> dnsTags(Map<String, dynamic> cfg) => {
          for (final server in ((cfg['dns'] as Map)['servers'] as List))
            if (server is Map && server['tag'] is String)
              server['tag'] as String,
        };

    bool hasDnsRule(Map<String, dynamic> cfg, String suffix) =>
        (((cfg['dns'] as Map)['rules'] as List).whereType<Map>()).any(
          (rule) =>
              (rule['domain_suffix'] as List?)?.contains(suffix) == true,
        );

    bool hasRouteRule(Map<String, dynamic> cfg, String suffix) =>
        (((cfg['route'] as Map)['rules'] as List).whereType<Map>()).any(
          (rule) =>
              (rule['domain_suffix'] as List?)?.contains(suffix) == true,
        );

    for (final overrideDns in [false, true]) {
      for (final overrideRoute in [false, true]) {
        test(
          'DNS=${overrideDns ? '覆盖' : '保留'} / '
          '路由=${overrideRoute ? '覆盖' : '保留'} 无悬空引用',
          () {
            final cfg = synthesize(
              overrideDns: overrideDns,
              overrideRoute: overrideRoute,
            );

            // 原配置 DNS 只在 DNS 不覆盖时保留。
            expect(dnsTags(cfg).contains('orig-dns'), !overrideDns);
            expect(hasDnsRule(cfg, 'orig.example'), !overrideDns);
            // 原配置路由只在路由不覆盖时保留。
            expect(hasRouteRule(cfg, 'orig.example'), !overrideRoute);

            // 用户规则始终追加，且目标映射到真实 tag。
            expect(hasRouteRule(cfg, 'custom.example'), isTrue);
            if (!overrideDns) {
              expect(hasDnsRule(cfg, 'custom.example'), isFalse,
                  reason: '原配置没有 dns-remote，规则应被丢弃');
            } else {
              expect(hasDnsRule(cfg, 'custom.example'), isTrue);
            }

            expectNoDanglingReferences(cfg);
            expect(findOutboundGraphIssues(cfg), isEmpty);
          },
        );
      }
    }

    test('只覆盖路由时 default_domain_resolver 基于原 DNS tag', () {
      final cfg = synthesize(overrideDns: false, overrideRoute: true);
      final route = cfg['route'] as Map;
      expect(route['default_domain_resolver'], 'orig-dns');
      expect(cfg['experimental']['cache_file']['enabled'], isTrue);
    });

    test('只覆盖 DNS 时 route.default_domain_resolver 被校准', () {
      final cfg = synthesize(overrideDns: true, overrideRoute: false);
      final route = cfg['route'] as Map;
      // 原配置没有 default_domain_resolver，替换 DNS 后也不凭空补一个。
      expect(route.containsKey('default_domain_resolver'), isFalse);
      // 出站上指向 orig-dns 的解析器已被清理。
      final node = (cfg['outbounds'] as List)
          .whereType<Map>()
          .firstWhere((o) => o['tag'] == '我的节点');
      expect(node.containsKey('domain_resolver'), isFalse);
    });
  });

  group('订阅模板同样支持 4 种组合', () {
    const template = SubscribeTemplate(
      id: 't',
      name: 't',
      description: '',
      configJson:
          '{"outbounds":[{"type":"selector","tag":"proxy","outbounds":["{all}","direct"]},{"type":"direct","tag":"direct"}],'
          '"dns":{"servers":[{"type":"udp","tag":"orig-dns","server":"9.9.9.9"}],'
          '"rules":[{"domain_suffix":["orig.example"],"server":"orig-dns"}],"final":"orig-dns"},'
          '"route":{"rules":[{"domain_suffix":["orig.example"],"outbound":"proxy"}],"final":"proxy"}}',
    );

    ProfileEntry profile() => ProfileEntry(
          id: 'p',
          name: 'p',
          kind: ProfileKind.subscription,
          updatedAt: DateTime(2026, 1, 1),
        );

    for (final dns in [false, true]) {
      for (final route in [false, true]) {
        test('DNS=${dns ? '覆盖' : '保留'} 路由=${route ? '覆盖' : '保留'}', () {
          final cfg = jsonDecode(
            ConfigSynthesizer.synthesizeTemplate(
              template: template,
              profile: profile(),
              settings: AppSettings(
                overrideProfileDns: dns,
                overrideProfileRoute: route,
              ),
            ).configJson,
          ) as Map<String, dynamic>;

          final dnsTags = {
            for (final server in ((cfg['dns'] as Map)['servers'] as List))
              if (server is Map && server['tag'] is String)
                server['tag'] as String,
          };
          expect(dnsTags.contains('orig-dns'), !dns);
          expectNoDanglingReferences(cfg);
        });
      }
    }
  });
}

/// 检查 sing-box 在 `start` 阶段才会解析的跨块引用。
void expectNoDanglingReferences(Map<String, dynamic> cfg) {
  final outboundTags = <String>{
    for (final outbound in (cfg['outbounds'] as List? ?? const []))
      if (outbound is Map && outbound['tag'] is String)
        outbound['tag'] as String,
  };
  final dnsTags = <String>{
    for (final server in ((cfg['dns'] as Map?)?['servers'] as List? ?? const []))
      if (server is Map && server['tag'] is String) server['tag'] as String,
  };
  final ruleSetTags = <String>{
    for (final entry in (((cfg['route'] as Map?)?['rule_set']) as List? ??
        const []))
      if (entry is Map && entry['tag'] is String) entry['tag'] as String,
  };

  for (final rule in (((cfg['dns'] as Map?)?['rules']) as List? ?? const [])) {
    if (rule is! Map) continue;
    final server = rule['server'];
    if (server is String && server.isNotEmpty) {
      expect(dnsTags, contains(server), reason: 'DNS 规则指向不存在的服务器');
    }
    for (final tag in (rule['rule_set'] as List? ?? const [])) {
      expect(ruleSetTags, contains(tag), reason: 'DNS 规则指向不存在的规则集');
    }
  }

  final route = cfg['route'];
  if (route is Map) {
    for (final rule in (route['rules'] as List? ?? const [])) {
      if (rule is! Map) continue;
      final outbound = rule['outbound'];
      if (outbound is String && outbound.isNotEmpty) {
        expect(outboundTags, contains(outbound),
            reason: '路由规则指向不存在的出站');
      }
      if (rule['action'] == 'resolve') {
        final server = rule['server'];
        if (server is String && server.isNotEmpty) {
          expect(dnsTags, contains(server), reason: 'resolve 规则指向不存在的服务器');
        }
      }
      for (final tag in (rule['rule_set'] as List? ?? const [])) {
        expect(ruleSetTags, contains(tag), reason: '路由规则指向不存在的规则集');
      }
    }
    final finalTag = route['final'];
    if (finalTag is String && finalTag.isNotEmpty) {
      expect(outboundTags, contains(finalTag), reason: 'route.final 悬空');
    }
    final resolver = route['default_domain_resolver'];
    if (resolver is String && resolver.isNotEmpty) {
      expect(dnsTags, contains(resolver),
          reason: 'default_domain_resolver 悬空');
    }
  }

  for (final key in const ['outbounds', 'inbounds', 'endpoints']) {
    for (final item in (cfg[key] as List? ?? const [])) {
      if (item is! Map) continue;
      final resolver = item['domain_resolver'];
      if (resolver is String && resolver.isNotEmpty) {
        expect(dnsTags, contains(resolver), reason: '$key.domain_resolver 悬空');
      }
    }
  }
}
