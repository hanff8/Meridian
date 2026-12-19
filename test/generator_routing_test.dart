import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/config/config_compatibility.dart';
import 'package:meridian/core/config/config_document.dart';
import 'package:meridian/core/config/config_generator.dart';
import 'package:meridian/core/config/dns_route_builder.dart';
import 'package:meridian/core/config/rule_pipeline_inspector.dart';
import 'package:meridian/core/engine/ffi_engine.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/config_generator_recipe.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';

const _overlap = 'video.example.cn';
const _unknown = 'unlisted.test';
const _custom = CustomGeneratorGroup(
  id: 'special',
  tag: 'special',
  domainSuffixes: ['example.cn', 'special.test', 'google.com', 'lan'],
);
final _local = InternetAddress.loopbackIPv4;

ProfileEntry _profile({String host = 'edge.google.com', int port = 8080}) =>
    ProfileEntry(
      id: 'fixture',
      name: 'fixture',
      kind: ProfileKind.subscription,
      updatedAt: DateTime(2026),
      nodes: [
        ProxyNode(
          tag: 'test-node',
          protocol: 'http',
          server: host,
          serverPort: port,
          outboundConfig: {
            'type': 'http',
            'tag': 'test-node',
            'server': host,
            'server_port': port,
          },
        ),
      ],
    );

Map<String, dynamic> _generate(
  ConfigGeneratorRecipe recipe, {
  AppSettings settings = const AppSettings(),
  ProfileEntry? profile,
  bool empty = false,
}) {
  final result = const ConfigGenerator().generate(
    recipe: recipe,
    settings: settings,
    profiles: empty ? [] : [profile ?? _profile()],
  );
  ConfigDocument.parse(result.configJson).validate();
  return result.configMap;
}

// 只解释用例涉及的条件。用首条终止规则的结果断言，避免只检查两条规则的下标。
String _first(
  Map block,
  String host, {
  bool dns = false,
  String query = 'A',
  String mode = 'rule',
  bool private = false,
  String protocol = 'http',
  Set<String> sets = const {},
}) {
  for (final rule in (block['rules'] as List).cast<Map>()) {
    if (rule.containsKey('clash_mode') && rule['clash_mode'] != mode) continue;
    if (rule.containsKey('protocol') && rule['protocol'] != protocol) continue;
    if (rule['ip_is_private'] == true && !private) continue;
    if (rule.containsKey('ip_cidr')) continue; // 样本仅用域名和私网标志。
    if (rule.containsKey('domain') &&
        !(rule['domain'] as List).contains(host)) {
      continue;
    }
    if (rule.containsKey('domain_suffix') &&
        !(rule['domain_suffix'] as List).cast<String>().any(
          (s) => host == s || host.endsWith(s.startsWith('.') ? s : '.$s'),
        )) {
      continue;
    }
    if (rule.containsKey('rule_set') && !sets.contains(rule['rule_set'])) {
      continue;
    }
    if (rule.containsKey('query_type') &&
        !(rule['query_type'] as List).contains(query)) {
      continue;
    }
    final action = rule['action'] ?? 'route';
    if (const [
      'sniff',
      'route-options',
      'resolve',
      'evaluate',
    ].contains(action)) {
      continue;
    }
    return action == 'route'
        ? rule[dns ? 'server' : 'outbound'] as String
        : action as String;
  }
  return block['final'] as String;
}

void main() {
  for (final policy in GeneratorFinalPolicy.values) {
    final direct = policy == GeneratorFinalPolicy.direct;
    final recipe = ConfigGeneratorCatalog.tunGrouped.copyWith(
      finalPolicy: policy,
      customGroups: const [_custom],
      blockAds: true,
    );
    test('${policy.id} · 离线规则的首次终止匹配、私网、Clash 与兜底', () {
      final cfg = _generate(recipe);
      final dns = cfg['dns'] as Map;
      final route = cfg['route'] as Map;
      expect((route['rules'] as List).take(3), [
        {'action': 'sniff'},
        {'protocol': 'dns', 'action': 'hijack-dns'},
        {'ip_is_private': true, 'outbound': 'direct'},
      ]);
      expect(
        _first(route, _unknown, protocol: 'dns', private: true),
        'hijack-dns',
      );
      expect(_first(route, _unknown, private: true, mode: 'global'), 'direct');
      expect(_first(route, 'github.com', mode: 'direct'), 'direct');
      expect(
        _first(dns, 'edge.google.com', dns: true, mode: 'global'),
        direct ? 'dns-direct' : 'dns-remote',
      );
      expect(_first(dns, 'sub.edge.google.com', dns: true), 'dns-remote');
      expect(route['default_domain_resolver'], 'dns-direct');
      if (!direct) {
        final dnsRules = (dns['rules'] as List).cast<Map>();
        expect(
          dnsRules.any(
            (r) =>
                r['domain'] is List &&
                (r['domain'] as List).contains('edge.google.com'),
          ),
          isFalse,
          reason: '白名单模式不应再输出代理节点域名引导 DNS 规则',
        );
      }
      final fallback = switch (policy) {
        GeneratorFinalPolicy.direct => 'direct',
        GeneratorFinalPolicy.proxy => 'connect',
        GeneratorFinalPolicy.selector => 'final',
      };
      for (final (host, server, outbound) in [
        (
          _overlap,
          direct ? 'dns-remote' : 'dns-direct',
          direct ? 'special' : 'direct',
        ),
        ('special.test', 'dns-remote', 'special'),
        ('www.google.com', 'dns-remote', 'special'),
        ('github.com', 'dns-remote', 'app-dev'),
        ('ad.qq.com', 'reject', 'reject'),
        ('ads.youtube.com', 'reject', 'reject'),
        ('router.lan', 'dns-local', 'direct'),
        ('office.internal', 'dns-local', 'direct'),
        ('mail.qq.com', 'dns-direct', 'direct'),
        (_unknown, direct ? 'dns-direct' : 'dns-remote', fallback),
      ]) {
        expect(_first(dns, host, dns: true), server, reason: host);
        expect(_first(route, host), outbound, reason: host);
      }
    });

    test('${policy.id} · 国内外规则集重叠、应用重叠与 FakeIP', () {
      final cfg = _generate(
        recipe.copyWith(
          ruleSource: GeneratorRuleSource.srsRuleSets,
          enableFakeIp: true,
        ),
      );
      final dns = cfg['dns'] as Map;
      final route = cfg['route'] as Map;
      const both = {'geosite-cn', 'geosite-geolocation-!cn'};
      for (final (host, proxy) in [
        (_unknown, 'connect'),
        ('github.com', 'app-dev'),
        (_overlap, 'special'),
      ]) {
        expect(_first(route, host, sets: both), direct ? proxy : 'direct');
        expect(
          _first(dns, host, dns: true, sets: both),
          direct ? 'dns-fakeip' : 'dns-direct',
        );
        expect(
          _first(dns, host, dns: true, sets: both, query: 'TXT'),
          direct ? 'dns-remote' : 'dns-direct',
        );
      }
      expect(
        _first(dns, _unknown, dns: true),
        direct ? 'dns-direct' : 'dns-fakeip',
      );
      expect(
        _first(dns, _unknown, dns: true, query: 'TXT'),
        direct ? 'dns-direct' : 'dns-remote',
      );
      expect(
        _first(dns, 'edge.google.com', dns: true),
        direct ? 'dns-direct' : 'dns-fakeip',
      );
      expect(_first(dns, 'router.local', dns: true), 'dns-local');
      expect(_first(route, 'router.local', sets: both), 'direct');
    });

    test('${policy.id} · 用户动作、手动顺序、关闭绕过与高级 JSON', () {
      const settings = AppSettings(
        dnsRules: [
          DnsRule(
            id: 'prepare',
            domains: [_overlap],
            action: DnsRuleAction.routeOptions,
            disableCache: true,
          ),
          DnsRule(
            id: 'dns-cn-direct',
            domains: [_overlap],
            server: 'dns-local',
          ),
          DnsRule(id: 'last', domains: [_overlap], server: 'dns-direct'),
        ],
        routeRules: [
          RouteRule(
            id: 'prepare',
            domains: [_overlap],
            action: RouteRuleAction.resolve,
          ),
          RouteRule(
            id: 'route-cn-direct',
            domains: [_overlap],
            action: RouteRuleAction.reject,
          ),
          RouteRule(id: 'last', domains: [_overlap], outbound: 'direct'),
        ],
      );
      final cfg = _generate(recipe, settings: settings);
      expect(_first(cfg['dns'], _overlap, dns: true), 'dns-local');
      expect(_first(cfg['route'], _overlap), 'reject');
      expect(
        (cfg['route']['rules'] as List)
            .where((r) => r['domain'] != null)
            .map((r) => r['action'] ?? 'route'),
        ['resolve', 'reject', 'route'],
      );
      expect(
        (cfg['dns']['rules'] as List)
            .where((r) => r['domain']?.contains(_overlap) == true)
            .map((r) => r['action'] ?? r['server']),
        ['route-options', 'dns-local', 'dns-direct'],
      );
      final bypassOff = _generate(recipe.copyWith(bypassLanAndChina: false));
      expect(_first(bypassOff['route'], _overlap), 'special');
      expect(_first(bypassOff['dns'], _overlap, dns: true), 'dns-remote');
      const patch = {
        'dns': {
          'rules': [
            {'server': 'dns-direct'},
            {'server': 'dns-remote'},
          ],
          'final': 'dns-local',
        },
        'route': {
          'rules': [
            {'outbound': 'connect'},
            {'outbound': 'direct'},
          ],
          'final': 'direct',
        },
      };
      final overridden = _generate(recipe.copyWith(overrides: patch));
      for (final key in patch.keys) {
        for (final field in ['rules', 'final']) {
          expect(overridden[key][field], patch[key]![field]);
        }
      }
    });

    test('${policy.id} · 零节点、禁用 DNS 和旧方案', () {
      final old = ConfigGeneratorRecipe.fromJson({'finalPolicy': policy.id});
      expect(old.finalPolicy, policy);
      final empty = _generate(recipe.copyWith(enableFakeIp: true), empty: true);
      expect(empty['dns']['final'], 'dns-direct');
      expect(_first(empty['dns'], _unknown, dns: true), 'dns-direct');
      expect(jsonEncode(empty['dns']['rules']), isNot(contains('dns-remote')));
      final noDns = _generate(recipe.copyWith(enableDns: false));
      expect(noDns.containsKey('dns'), isFalse);
      expect(noDns['route'].containsKey('default_domain_resolver'), isFalse);
    });
  }
  test('旧方案缺少 finalPolicy 时保留独立 final 和 connect 默认成员', () {
    final old = ConfigGeneratorRecipe.fromJson(
      ConfigGeneratorCatalog.tunGrouped.toJson()..remove('finalPolicy'),
    );
    final config = _generate(old);
    expect(config['route']['final'], 'final');
    expect(
      (config['outbounds'] as List).firstWhere(
        (item) => item['tag'] == 'final',
      )['default'],
      'connect',
    );
  });

  test('bypassLan / bypassChina 独立开关与旧 bypassLanAndChina 向后兼容', () {
    final legacyFalse = ConfigGeneratorRecipe.fromJson({
      'id': 'legacy-false',
      'name': 'legacy',
      'bypassLanAndChina': false,
    });
    expect(legacyFalse.bypassLan, isFalse);
    expect(legacyFalse.bypassChina, isFalse);
    expect(legacyFalse.bypassLanAndChina, isFalse);

    final lanOnly = ConfigGeneratorCatalog.tunGrouped.copyWith(
      bypassLan: true,
      bypassChina: false,
    );
    expect(lanOnly.bypassLanAndChina, isTrue);
    final json = lanOnly.toJson();
    expect(json['bypassLan'], isTrue);
    expect(json['bypassChina'], isFalse);
    expect(json['bypassLanAndChina'], isTrue);

    final reloaded = ConfigGeneratorRecipe.fromJson(json);
    expect(reloaded.bypassLan, isTrue);
    expect(reloaded.bypassChina, isFalse);

    final cleared = lanOnly.copyWith(bypassLanAndChina: false);
    expect(cleared.bypassLan, isFalse);
    expect(cleared.bypassChina, isFalse);

    final lanCfg = _generate(lanOnly);
    expect(_first(lanCfg['route'], _unknown, private: true), 'direct');
    expect(_first(lanCfg['route'], 'router.lan'), 'direct');
    expect(_first(lanCfg['route'], 'mail.qq.com'), 'final');
    expect(_first(lanCfg['dns'], 'mail.qq.com', dns: true), 'dns-remote');

    final chinaOnly = ConfigGeneratorCatalog.tunGrouped.copyWith(
      bypassLan: false,
      bypassChina: true,
    );
    final chinaCfg = _generate(chinaOnly);
    expect(_first(chinaCfg['route'], _unknown, private: true), 'final');
    expect(_first(chinaCfg['route'], 'router.lan'), 'final');
    expect(_first(chinaCfg['route'], 'mail.qq.com'), 'direct');
  });

  test('新增路由字段、rule_set 下载选项与自定义 IP 规则编译', () {
    final recipe = ConfigGeneratorCatalog.tunGrouped.copyWith(
      ruleSource: GeneratorRuleSource.srsRuleSets,
      routeDefaultInterface: 'eth0',
      routeDefaultMark: 255,
      findProcess: true,
      ruleSetDownloadDetour: 'direct',
      ruleSetUpdateInterval: '12h',
      customDirectIps: const ['1.2.3.4/32'],
      customProxyIps: const ['5.6.7.8/32'],
      customRejectIps: const ['9.9.9.9/32'],
    );
    final cfg = _generate(recipe);
    final route = cfg['route'] as Map<String, dynamic>;
    expect(route['default_interface'], 'eth0');
    expect(route['default_mark'], 255);
    expect(route['find_process'], isTrue);

    final ruleSets = (route['rule_set'] as List).cast<Map>();
    expect(ruleSets, isNotEmpty);
    for (final rs in ruleSets) {
      expect(rs['download_detour'], 'direct');
      expect(rs['update_interval'], '12h');
    }

    final rules = (route['rules'] as List).cast<Map>();
    expect(
      rules.any(
        (r) =>
            (r['ip_cidr'] as List?)?.contains('1.2.3.4/32') == true &&
            r['outbound'] == 'direct',
      ),
      isTrue,
    );
    expect(
      rules.any(
        (r) =>
            (r['ip_cidr'] as List?)?.contains('5.6.7.8/32') == true &&
            r['outbound'] == 'connect',
      ),
      isTrue,
    );
    expect(
      rules.any(
        (r) =>
            (r['ip_cidr'] as List?)?.contains('9.9.9.9/32') == true &&
            r['action'] == 'reject',
      ),
      isTrue,
    );

    // 悬空 download_detour 安全回退到主代理出口；mark <= 0 不输出。
    final fallbackCfg = _generate(
      recipe.copyWith(
        routeDefaultMark: 0,
        ruleSetDownloadDetour: 'missing-outbound',
      ),
    );
    final fbRoute = fallbackCfg['route'] as Map<String, dynamic>;
    expect(fbRoute.containsKey('default_mark'), isFalse);
    for (final rs in (fbRoute['rule_set'] as List).cast<Map>()) {
      expect(rs['download_detour'], 'connect');
    }

    // copyWith 显式传 null 可清空 routeDefaultMark。
    expect(recipe.copyWith(routeDefaultMark: null).routeDefaultMark, isNull);
    final reloaded = ConfigGeneratorRecipe.fromJson(recipe.toJson());
    expect(reloaded.routeDefaultInterface, 'eth0');
    expect(reloaded.routeDefaultMark, 255);
    expect(reloaded.findProcess, isTrue);
    expect(reloaded.ruleSetDownloadDetour, 'direct');
    expect(reloaded.ruleSetUpdateInterval, '12h');
    expect(reloaded.customDirectIps, ['1.2.3.4/32']);
    expect(reloaded.customProxyIps, ['5.6.7.8/32']);
    expect(reloaded.customRejectIps, ['9.9.9.9/32']);
  });

  test('自定义 DnsRule / RouteRule 编译过滤无效项、悬空引用与 FakeIP 响应字段', () {
    final recipe = ConfigGeneratorCatalog.tunGrouped.copyWith(
      enableFakeIp: true,
      customDnsRules: const [
        DnsRule(
          id: 'ok-dns',
          domainSuffixes: ['corp.internal.test'],
          server: 'dns-direct',
        ),
        DnsRule(
          id: 'disabled-dns',
          domainSuffixes: ['disabled.test'],
          server: 'dns-direct',
          enabled: false,
        ),
        DnsRule(
          id: 'dangling-dns',
          domainSuffixes: ['dangling.test'],
          server: 'nonexistent-dns',
        ),
        DnsRule(
          id: 'response-only-dns',
          ipIsPrivate: true,
          server: 'dns-direct',
        ),
        DnsRule(
          id: 'empty-dns',
          server: 'dns-direct',
        ),
      ],
      customRouteRules: const [
        RouteRule(
          id: 'ok-route',
          domainSuffixes: ['corp.internal.test'],
          outbound: 'proxy',
        ),
        RouteRule(
          id: 'disabled-route',
          domainSuffixes: ['disabled.test'],
          outbound: 'direct',
          enabled: false,
        ),
        RouteRule(
          id: 'dangling-route',
          domainSuffixes: ['dangling.test'],
          outbound: 'nonexistent-out',
        ),
        RouteRule(
          id: 'empty-route',
          outbound: 'direct',
        ),
        RouteRule(
          id: 'resolve-route',
          domainSuffixes: ['resolve.test'],
          action: RouteRuleAction.resolve,
          resolveServer: 'dns-direct',
        ),
      ],
    );

    final cfg = _generate(recipe);
    final dnsRules = (cfg['dns']['rules'] as List).cast<Map>();
    expect(
      dnsRules.any(
        (r) =>
            (r['domain_suffix'] as List?)?.contains('corp.internal.test') ==
                true &&
            r['server'] == 'dns-direct',
      ),
      isTrue,
    );
    expect(jsonEncode(dnsRules), isNot(contains('disabled.test')));
    expect(jsonEncode(dnsRules), isNot(contains('dangling.test')));
    expect(
      dnsRules.any((r) => r['ip_is_private'] == true),
      isFalse,
      reason: 'FakeIP 下无 match_response 的响应字段必须移除',
    );

    final routeRules = (cfg['route']['rules'] as List).cast<Map>();
    expect(
      routeRules.any(
        (r) =>
            (r['domain_suffix'] as List?)?.contains('corp.internal.test') ==
                true &&
            r['outbound'] == 'connect',
      ),
      isTrue,
    );
    expect(jsonEncode(routeRules), isNot(contains('disabled.test')));
    expect(jsonEncode(routeRules), isNot(contains('dangling.test')));
    expect(
      routeRules.any(
        (r) =>
            (r['domain_suffix'] as List?)?.contains('resolve.test') == true &&
            r['action'] == 'resolve',
      ),
      isTrue,
    );

    // 禁用 DNS 时 resolve 规则应被跳过。
    final noDnsCfg = _generate(recipe.copyWith(enableDns: false));
    expect(
      jsonEncode(noDnsCfg['route']['rules']),
      isNot(contains('resolve.test')),
    );

    // JSON 往返保留 customDnsRules / customRouteRules。
    final reloaded = ConfigGeneratorRecipe.fromJson(recipe.toJson());
    expect(reloaded.customDnsRules.length, 5);
    expect(reloaded.customRouteRules.length, 5);
    expect(reloaded.customDnsRules.first.id, 'ok-dns');
    expect(reloaded.customRouteRules.first.id, 'ok-route');
  });

  test('规则阶段自定义排序、系统前置锁定与 validateRuleStageOrder 风险校验', () {
    // 默认白名单与黑名单顺序零警告。
    expect(
      validateRuleStageOrder(
        whitelist: true,
        dnsOrder: defaultDnsStageOrder(whitelist: true),
        routeOrder: defaultRouteStageOrder(whitelist: true),
      ),
      isEmpty,
    );
    expect(
      validateRuleStageOrder(
        whitelist: false,
        dnsOrder: defaultDnsStageOrder(whitelist: false),
        routeOrder: defaultRouteStageOrder(whitelist: false),
      ),
      isEmpty,
    );

    // normalizeStageOrder 去重、忽略未知 ID 并补齐缺失阶段。
    final normalized = normalizeStageOrder(
      ['china_ip', 'unknown_stage', 'china_ip', 'ads'],
      defaultRouteStageOrder(whitelist: true),
    );
    expect(normalized.take(2), ['china_ip', 'ads']);
    expect(normalized, isNot(contains('unknown_stage')));
    expect(normalized.length, defaultRouteStageOrder(whitelist: true).length);

    // 风险检测：chinaIp 前置 + 黑名单 chinaDomain 前置 + ads 后置。
    final issues = validateRuleStageOrder(
      whitelist: false,
      dnsOrder: const [
        GeneratorDnsStageIds.chinaDomain,
        GeneratorDnsStageIds.proxyDomains,
        GeneratorDnsStageIds.ads,
      ],
      routeOrder: const [
        GeneratorRouteStageIds.chinaIp,
        GeneratorRouteStageIds.chinaDomain,
        GeneratorRouteStageIds.appGroups,
        GeneratorRouteStageIds.intlRuleSet,
        GeneratorRouteStageIds.ads,
      ],
    );
    expect(issues.any((i) => i.isRoute && i.isError && i.title.contains('IP')), isTrue);
    expect(issues.any((i) => i.isRoute && i.isError && i.title.contains('国内域名')), isTrue);
    expect(issues.any((i) => i.isRoute && i.title.contains('广告')), isTrue);
    expect(issues.any((i) => !i.isRoute && i.isError), isTrue);
    expect(issues.any((i) => !i.isRoute && i.title.contains('广告')), isTrue);

    // 自定义排序真实改变规则输出顺序，但系统前置与 FakeIP 兜底始终锁定。
    final reordered = ConfigGeneratorCatalog.tunGrouped.copyWith(
      finalPolicy: GeneratorFinalPolicy.direct,
      enableFakeIp: false,
      blockAds: true,
      blockQuic: true,
      customGroups: const [_custom],
      customRejectDomains: const ['deny.example.test'],
      routeStageOrder: const [
        GeneratorRouteStageIds.chinaDomain,
        GeneratorRouteStageIds.appGroups,
        GeneratorRouteStageIds.blockQuic,
      ],
      dnsStageOrder: const [
        GeneratorDnsStageIds.chinaDomain,
        GeneratorDnsStageIds.proxyDomains,
        GeneratorDnsStageIds.ads,
      ],
    );
    final cfg = _generate(reordered);
    final routeRules = (cfg['route']['rules'] as List).cast<Map>();
    expect(routeRules[0], {'action': 'sniff'});
    expect(routeRules[1], {'protocol': 'dns', 'action': 'hijack-dns'});
    expect(routeRules[2], {'ip_is_private': true, 'outbound': 'direct'});
    expect(routeRules[3]['clash_mode'], 'direct');
    expect(routeRules[4]['clash_mode'], 'global');
    expect(
      _first(cfg['route'], _overlap),
      'direct',
      reason: 'chinaDomain 被显式拖到 appGroups 之前后应优先直连',
    );
    expect(
      _first(cfg['dns'], _overlap, dns: true),
      'dns-direct',
      reason: 'DNS chinaDomain 被显式拖到 proxyDomains 之前后应优先直连解析',
    );

    // RulePipelineInspector 准确标记 locked 与 stageKey。
    final report = RulePipelineInspector.inspect(jsonEncode(cfg));
    final routeDetails = [
      for (final s in report.route.stages) ...s.details,
    ];
    final dnsDetails = [
      for (final s in report.dns.stages) ...s.details,
    ];
    expect(
      routeDetails
          .where((d) => d.rawJson.contains('"sniff"') || d.rawJson.contains('"hijack-dns"') || d.rawJson.contains('"ip_is_private"') || d.rawJson.contains('"clash_mode"'))
          .every((d) => d.locked),
      isTrue,
    );
    expect(
      routeDetails.any((d) => d.stageKey == GeneratorRouteStageIds.blockQuic),
      isTrue,
    );
    expect(
      routeDetails.any((d) => d.stageKey == GeneratorRouteStageIds.lanDomain),
      isTrue,
    );
    expect(
      routeDetails.any((d) => d.stageKey == GeneratorRouteStageIds.ads),
      isTrue,
    );
    expect(
      routeDetails.any((d) => d.stageKey == GeneratorRouteStageIds.customReject),
      isTrue,
    );
    expect(
      routeDetails.any((d) => d.stageKey == GeneratorRouteStageIds.chinaDomain),
      isTrue,
    );
    expect(
      routeDetails.any((d) => d.stageKey == GeneratorRouteStageIds.appGroups),
      isTrue,
    );
    expect(
      routeDetails.any((d) => d.stageKey == GeneratorRouteStageIds.chinaIp),
      isTrue,
    );
    expect(
      dnsDetails
          .where((d) => d.rawJson.contains('"clash_mode"') || d.rawJson.contains('edge.google.com'))
          .every((d) => d.locked),
      isTrue,
    );
    expect(
      dnsDetails.any((d) => d.stageKey == GeneratorDnsStageIds.chinaDomain),
      isTrue,
    );
    expect(
      dnsDetails.any((d) => d.stageKey == GeneratorDnsStageIds.proxyDomains),
      isTrue,
    );
  });

  for (final mode in [
    GeneratorFinalPolicy.proxy,
    GeneratorFinalPolicy.direct,
  ]) {
    test('真实内核 ${mode.id} · 重叠域名及未命中域名的 DNS 回答与 TCP 去向', () async {
      await _verifyCore(mode);
    });
  }
}

// 在回环上运行两台 TCP 接收端。直连接收端由 dns-direct 解析到本机，
// HTTP 代理端本地应答 CONNECT 和隧道内的 GET，不向公网转发。
Future<void> _verifyCore(GeneratorFinalPolicy mode) async {
  final engine = FfiSingBoxEngine();
  expect(await engine.isAvailable(), isTrue);
  expect(await engine.getCoreVersion(), ConfigCompatibility.bundledVersion);
  final cwd = Directory.current;
  final dir = await Directory.systemTemp.createTemp('meridian-split-');
  final direct = await ServerSocket.bind(_local, 0);
  final proxy = await ServerSocket.bind(_local, 0);
  final hosts = [_overlap, _unknown];
  for (final server in [direct, proxy]) {
    server.listen((socket) async {
      try {
        var handshake = server == proxy;
        var request = '';
        await for (final chunk in ascii.decoder.bind(socket)) {
          request += chunk;
          if (!request.contains('\r\n\r\n')) continue;
          if (handshake) {
            expect(request, startsWith('CONNECT '));
            socket.write('HTTP/1.1 200 Connection Established\r\n\r\n');
            await socket.flush();
            request = '';
            handshake = false;
            continue;
          }
          expect(request, startsWith('GET / '));
          final body = server == direct ? 'direct' : 'proxy';
          socket.write(
            'HTTP/1.1 200 OK\r\nContent-Length: ${body.length}\r\nConnection: close\r\n\r\n$body',
          );
          await socket.flush();
          await socket.close();
          break;
        }
      } finally {
        socket.destroy();
      }
    });
  }
  final dnsSocket = await RawDatagramSocket.bind(_local, 0);
  final dnsPort = dnsSocket.port;
  dnsSocket.close();
  final listeners = <String, ServerSocket>{
    for (final host in hosts) host: await ServerSocket.bind(_local, 0),
  };
  final ports = listeners.map((host, socket) => MapEntry(host, socket.port));
  for (final socket in listeners.values) {
    await socket.close();
  }
  try {
    final config = _generate(
      ConfigGeneratorCatalog.ruleLite.copyWith(
        finalPolicy: mode,
        enableAutoGroup: false,
        customGroups: const [_custom],
        overrides: {
          // 仅替换测试端点。dns.rules、route.rules、final 和选择器均使用生成结果。
          'experimental': null,
          'dns': {
            'servers': [
              for (final tag in ['dns-direct', 'dns-remote', 'dns-local'])
                {
                  'type': 'hosts',
                  'tag': tag,
                  'predefined': {
                    for (final host in hosts)
                      host: tag == 'dns-remote' ? '127.0.0.2' : '127.0.0.1',
                  },
                },
            ],
          },
          'inbounds': [
            {
              'type': 'direct',
              'network': 'udp',
              'tag': 'dns-in',
              'listen': '127.0.0.1',
              'listen_port': dnsPort,
              'override_address': '127.0.0.1',
              'override_port': 53,
            },
            for (final host in hosts)
              {
                'type': 'direct',
                'network': 'tcp',
                'tag': host,
                'listen': '127.0.0.1',
                'listen_port': ports[host],
                'override_address': host,
                'override_port': direct.port,
              },
          ],
        },
      ),
      profile: _profile(host: '127.0.0.1', port: proxy.port),
    );
    final json = jsonEncode(config);
    await engine.checkConfig(json, workDir: dir.path);
    await engine.start(json, workDir: dir.path);
    for (final host in hosts) {
      final viaProxy = host == _overlap
          ? mode == GeneratorFinalPolicy.direct
          : mode == GeneratorFinalPolicy.proxy;
      expect(
        await _queryA(host, dnsPort),
        viaProxy ? '127.0.0.2' : '127.0.0.1',
        reason: host,
      );
      final client = await Socket.connect(_local, ports[host]!);
      try {
        client.write(
          'GET / HTTP/1.1\r\nHost: $host\r\nConnection: close\r\n\r\n',
        );
        await client.flush();
        expect(
          await ascii.decoder
              .bind(client)
              .join()
              .timeout(const Duration(seconds: 4)),
          endsWith(viaProxy ? '\r\n\r\nproxy' : '\r\n\r\ndirect'),
          reason: host,
        );
      } finally {
        client.destroy();
      }
    }
  } finally {
    await engine.stop();
    await direct.close();
    await proxy.close();
    Directory.current = cwd;
    await dir.delete(recursive: true);
  }
}

Future<String> _queryA(String host, int port) async {
  final socket = await RawDatagramSocket.bind(_local, 0);
  try {
    socket.send(
      [
        0x41,
        0x42,
        1,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        0,
        for (final label in host.split('.')) ...[
          label.length,
          ...ascii.encode(label),
        ],
        0,
        0,
        1,
        0,
        1,
      ],
      _local,
      port,
    );
    final reply = await socket
        .where((event) => event == RawSocketEvent.read)
        .map((_) => socket.receive()!)
        .first
        .timeout(const Duration(seconds: 4));
    expect(reply.data.take(2), [0x41, 0x42]);
    expect(reply.data[3] & 15, 0, reason: 'DNS rcode');
    expect(reply.data.sublist(4, 8), [0, 1, 0, 1], reason: '一条问题及一条回答');
    return reply.data.sublist(reply.data.length - 4).join('.');
  } finally {
    socket.close();
  }
}
