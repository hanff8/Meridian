import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/builtin_template.dart';
import 'package:meridian/core/config/config_policy.dart';
import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/config/dns_route_builder.dart';
import 'package:meridian/core/config/outbound_graph.dart';
import 'package:meridian/core/config/subscribe_template.dart';
import 'package:meridian/core/engine/ffi_engine.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/dns_route_options.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';

/// 任务 4：配置单一真源与设置全覆盖。
///
/// 这些用例锁定两件事：
///   1. 「检视运行配置」/ 精简合成 / 分组模板 / 原生 JSON / 订阅模板
///      都应用同一套 AppSettings，不存在某条路径忽略某项设置；
///   2. 「绕过局域网与中国大陆地址」等设置真正影响最终配置。

ProfileEntry _profile() {
  return ProfileEntry(
    id: 'p',
    name: 'demo',
    kind: ProfileKind.subscription,
    updatedAt: DateTime(2026, 1, 1),
    nodes: const [
      ProxyNode(
        tag: 'hk-01',
        protocol: 'vless',
        server: 'hk.example.net',
        serverPort: 443,
        outboundConfig: {
          'type': 'vless',
          'tag': 'hk-01',
          'server': 'hk.example.net',
          'server_port': 443,
          'uuid': '11111111-1111-1111-1111-111111111111',
        },
      ),
    ],
  );
}

ProfileEntry _rawProfile(Map<String, dynamic> raw) {
  return ProfileEntry(
    id: 'raw',
    name: 'raw',
    kind: ProfileKind.localConfig,
    updatedAt: DateTime(2026, 1, 1),
    rawSingBoxJson: jsonEncode(raw),
  );
}

Map<String, dynamic> _config(String json) =>
    jsonDecode(json) as Map<String, dynamic>;

List<Map<String, dynamic>> _rules(Map<String, dynamic> config) =>
    ((config['route'] as Map)['rules'] as List)
        .cast<Map<String, dynamic>>();

List<Map<String, dynamic>> _dnsRules(Map<String, dynamic> config) =>
    (((config['dns'] as Map)['rules'] as List))
        .cast<Map<String, dynamic>>();

void main() {
  group('绕过局域网与中国大陆地址', () {
    test('关闭时不再输出私有网段与国内直连规则', () {
      const settings = AppSettings(bypassLanAndChina: false);
      final cfg = _config(
        ConfigSynthesizer.synthesize(profile: _profile(), settings: settings),
      );

      expect(_rules(cfg).any((r) => r['ip_is_private'] == true), isFalse);
      expect(
        _rules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('.cn') == true),
        isFalse,
      );
      expect(
        _dnsRules(cfg).any((r) =>
            r['server'] == 'dns-direct' && r['domain_suffix'] != null),
        isFalse,
        reason: '关闭后不应再有国内域名走直连 DNS',
      );
      // 兜底 DNS 也不应打到已停用的直连 DNS。
      expect((cfg['dns'] as Map)['final'], 'dns-remote');
    });

    test('开启时包含私有网段与国内直连规则', () {
      const settings = AppSettings(bypassLanAndChina: true);
      final cfg = _config(
        ConfigSynthesizer.synthesize(profile: _profile(), settings: settings),
      );

      expect(_rules(cfg).any((r) => r['ip_is_private'] == true), isTrue);
      expect(
        _rules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('.cn') == true),
        isTrue,
      );
      expect(
        _dnsRules(cfg).any((r) => r['server'] == 'dns-direct'),
        isTrue,
      );
    });
  });

  group('设置全覆盖（默认合成）', () {
    test('每一项影响配置的设置都进入最终 JSON', () {
      const settings = AppSettings(
        mixedPort: 8123,
        allowLan: true,
        tunEnabled: true,
        tunStack: TunStack.gvisor,
        tunMtu: 1400,
        tunStrictRoute: false,
        clashApiPort: 19999,
        clashApiSecret: 'unit-secret',
        routingMode: RoutingMode.global,
        logLevel: 'debug',
        dnsFinal: 'dns-local',
        dnsIndependentCache: false,
        routeFinal: 'direct',
        routeAutoDetectInterface: false,
        bypassLanAndChina: false,
      );
      final cfg = _config(
        ConfigSynthesizer.synthesize(profile: _profile(), settings: settings),
      );

      expect((cfg['log'] as Map)['level'], 'debug');

      final inbounds = (cfg['inbounds'] as List).cast<Map>();
      final mixed = inbounds.firstWhere((i) => i['type'] == 'mixed');
      expect(mixed['listen'], '0.0.0.0');
      expect(mixed['listen_port'], 8123);
      final tun = inbounds.firstWhere((i) => i['type'] == 'tun');
      expect(tun['mtu'], 1400);
      expect(tun['stack'], 'gvisor');
      expect(tun['strict_route'], false);

      final api = (cfg['experimental'] as Map)['clash_api'] as Map;
      expect(api['external_controller'], '127.0.0.1:19999');
      expect(api['secret'], 'unit-secret');
      expect(api['default_mode'], 'global');

      final dns = cfg['dns'] as Map;
      expect(dns['final'], 'dns-local');
      expect(dns.containsKey('independent_cache'), isFalse);

      final route = cfg['route'] as Map;
      expect(route['auto_detect_interface'], false);
      expect(route['final'], 'direct');
    });

    test('路由与 DNS 页的自定义规则进入运行配置', () {
      const settings = AppSettings(
        routeRules: [
          RouteRule(
            id: 'custom-route',
            domainSuffixes: ['only-this.example'],
            action: RouteRuleAction.route,
            outbound: 'proxy',
          ),
        ],
        dnsRules: [
          DnsRule(
            id: 'custom-dns',
            domainSuffixes: ['only-this.example'],
            server: 'dns-remote',
          ),
        ],
      );
      final cfg = _config(
        ConfigSynthesizer.synthesize(profile: _profile(), settings: settings),
      );

      expect(
        _rules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('only-this.example') ==
                true &&
            r['outbound'] == 'proxy'),
        isTrue,
      );
      expect(
        _dnsRules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('only-this.example') ==
                true &&
            r['server'] == 'dns-remote'),
        isTrue,
      );
    });
  });

  group('设置全覆盖（分组增强模板）', () {
    test('分组模板同样遵循自定义规则、最终出口与日志级别', () {
      const settings = AppSettings(
        logLevel: 'warn',
        routeFinal: 'direct',
        dnsFinal: 'dns-local',
        routeRules: [
          RouteRule(
            id: 'custom-route',
            domainSuffixes: ['only-this.example'],
            action: RouteRuleAction.route,
            outbound: 'proxy',
          ),
        ],
        dnsRules: [
          DnsRule(
            id: 'custom-dns',
            domainSuffixes: ['only-this.example'],
            server: 'dns-remote',
          ),
        ],
      );
      final cfg = _config(
        BuiltinTemplate.synthesize(profile: _profile(), settings: settings),
      );

      expect((cfg['log'] as Map)['level'], 'warn');
      expect((cfg['route'] as Map)['final'], 'final');
      expect((cfg['dns'] as Map)['final'], 'dns-local');
      expect(
        _rules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('only-this.example') ==
                true &&
            r['outbound'] == 'connect'),
        isTrue,
      );
      expect(
        _dnsRules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('only-this.example') ==
                true),
        isTrue,
      );
    });

    test('关闭绕过开关后分组模板也不再国内直连', () {
      const settings = AppSettings(bypassLanAndChina: false);
      final cfg = _config(
        BuiltinTemplate.synthesize(profile: _profile(), settings: settings),
      );

      expect(_rules(cfg).any((r) => r['ip_is_private'] == true), isFalse);
      expect(_rules(cfg).any((r) => r['ip_cidr'] != null), isFalse);
      expect(
        _rules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('.cn') == true),
        isFalse,
      );
    });
  });

  group('原生 JSON 与订阅模板', () {
    test('原生 JSON 跟随 App 设置，同时保留模板扩展字段', () {
      final profile = _rawProfile({
        'log': {'level': 'info', 'timestamp': false},
        'inbounds': [
          {'type': 'mixed', 'tag': 'mixed-in', 'listen_port': 1},
        ],
        'outbounds': [
          {'type': 'selector', 'tag': 'proxy', 'outbounds': ['direct']},
          {'type': 'direct', 'tag': 'direct'},
        ],
        'route': {
          'rules': [],
          'final': 'proxy',
        },
        'experimental': {
          'clash_api': {
            'external_controller': '127.0.0.1:9090',
            'external_ui': 'ui',
          },
        },
      });
      const settings = AppSettings(
        mixedPort: 7777,
        logLevel: 'trace',
        tunEnabled: true,
        routingMode: RoutingMode.direct,
        routeRules: [
          RouteRule(
            id: 'custom-route',
            domainSuffixes: ['direct-this.example'],
            action: RouteRuleAction.route,
            outbound: 'direct',
          ),
        ],
      );
      final cfg = _config(
        ConfigSynthesizer.synthesize(profile: profile, settings: settings),
      );

      expect((cfg['log'] as Map)['level'], 'trace');
      final inbounds = (cfg['inbounds'] as List).cast<Map>();
      final mixed = inbounds.firstWhere((i) => i['type'] == 'mixed');
      expect(mixed['listen_port'], 7777);
      expect(inbounds.any((i) => i['type'] == 'tun'), isTrue);
      final api = (cfg['experimental'] as Map)['clash_api'] as Map;
      expect(api['external_ui'], 'ui', reason: '模板扩展字段不能被覆盖丢失');
      expect(api['external_controller'], '127.0.0.1:19090');
      expect((cfg['route'] as Map)['final'], 'direct');
      expect(
        _rules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('direct-this.example') ==
                true),
        isTrue,
      );
    });

    test('订阅模板生成结果与运行时使用同一套设置', () {
      const template = SubscribeTemplate(
        id: 't',
        name: 't',
        description: '',
        configJson:
            '{"outbounds":[{"type":"selector","tag":"proxy","outbounds":["{all}"]},{"type":"direct","tag":"direct"}],"route":{"rules":[],"final":"proxy"}}',
      );
      const settings = AppSettings(
        mixedPort: 8899,
        logLevel: 'warn',
        routeFinal: 'direct',
        dnsFinal: 'dns-local',
        routeRules: [
          RouteRule(
            id: 'custom-route',
            domainSuffixes: ['template.example'],
            action: RouteRuleAction.route,
            outbound: 'proxy',
          ),
        ],
      );
      final result = ConfigSynthesizer.synthesizeTemplate(
        template: template,
        profile: _profile(),
        settings: settings,
      );
      final cfg = _config(result.configJson);

      expect(result.nodeCount, 1);
      expect((cfg['log'] as Map)['level'], 'warn');
      final mixed = ((cfg['inbounds'] as List).cast<Map>())
          .firstWhere((i) => i['type'] == 'mixed');
      expect(mixed['listen_port'], 8899);
      expect((cfg['route'] as Map)['final'], 'direct');
      expect(
        _rules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('template.example') ==
                true),
        isTrue,
      );
    });
  });

  group('覆盖原配置的 DNS 与路由', () {
    // 一份典型的导入配置：出站 tag 与 App 的约定名不同，并且自带一套
    // DNS 服务器 / DNS 规则 / 路由规则。
    Map<String, dynamic> imported({
      List<Map<String, dynamic>> outbounds = const [
        {'type': 'direct', 'tag': 'direct'},
        {
          'type': 'vless',
          'tag': 'hk-01',
          'server': 'hk.example.net',
          'server_port': 443,
          'uuid': '11111111-1111-1111-1111-111111111111',
        },
        {
          'type': 'selector',
          'tag': '我的策略',
          'outbounds': ['hk-01', 'direct'],
        },
      ],
    }) => {
        'outbounds': outbounds,
        'dns': {
          'servers': [
            {'type': 'udp', 'tag': 'orig-dns', 'server': '9.9.9.9'},
          ],
          'rules': [
            {'domain_suffix': ['orig.example'], 'server': 'orig-dns'},
          ],
          'final': 'orig-dns',
        },
        'route': {
          'rules': [
            {'domain_suffix': ['orig.example'], 'outbound': '我的策略'},
          ],
          'final': '我的策略',
        },
      };

    const settings = AppSettings(
      overrideProfileDnsRoute: true,
      routeRules: [
        RouteRule(
          id: 'custom-proxy',
          domainSuffixes: ['custom.example'],
          action: RouteRuleAction.route,
            outbound: 'proxy',
        ),
      ],
      dnsRules: [
        DnsRule(
          id: 'custom-dns',
          domainSuffixes: ['custom.example'],
          server: 'dns-remote',
        ),
      ],
    );

    Set<String> serverTags(Map<String, dynamic> cfg) => {
          for (final server in (cfg['dns'] as Map)['servers'] as List)
            server['tag'] as String,
        };

    test('开关关闭时保留原生 JSON 自带的 dns/route 规则（现有行为）', () {
      final cfg = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile(imported()),
          settings: const AppSettings(),
        ),
      );

      final dns = cfg['dns'] as Map;
      expect(serverTags(cfg), contains('orig-dns'));
      expect(
        _dnsRules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('orig.example') == true),
        isTrue,
      );
      // 混合模式仍然追加用户规则，但只追加目标服务器在原配置里存在的规则：
      // 这份原配置没有 dns-direct / dns-remote / dns-local，所以一条都不追加，
      // 也不会留下悬空引用。
      final originalServers = {
        for (final s in dns['servers'] as List) s['tag'] as String,
      };
      for (final rule in _dnsRules(cfg)) {
        expect(originalServers, contains(rule['server']));
      }
      expect(_dnsRules(cfg).length, 1);
      // 最终出口只在原配置有同名服务器时才改写。
      expect(dns['final'], 'orig-dns');

      expect(
        _rules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('orig.example') == true &&
            r['outbound'] == '我的策略'),
        isTrue,
      );
      // 追加的用户规则落在原配置自带规则之后；原配置的 sniff / hijack-dns
      // 不会被补上。
      expect(_rules(cfg).first['outbound'], '我的策略');
      expect(_rules(cfg).any((r) => r['action'] == 'sniff'), isFalse);
      expect(_rules(cfg).any((r) => r['outbound'] == 'direct'), isTrue,
          reason: '混合模式仍然追加目标出站存在的用户规则');
      expect((cfg['route'] as Map)['final'], '我的策略');
    });

    test('开关关闭时带同名服务器的原配置仍会追加用户规则', () {
      final cfg = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile({
            'outbounds': [
              {'type': 'direct', 'tag': 'direct'},
              {
                'type': 'selector',
                'tag': 'proxy',
                'outbounds': ['direct'],
              },
            ],
            'dns': {
              'servers': [
                {'type': 'udp', 'tag': 'dns-direct', 'server': '223.5.5.5'},
              ],
              'rules': [
                {'domain_suffix': ['orig.example'], 'server': 'dns-direct'},
              ],
              'final': 'dns-direct',
            },
            'route': {'rules': [], 'final': 'proxy'},
          }),
          settings: const AppSettings(),
        ),
      );

      final dnsRules = _dnsRules(cfg);
      expect(
        dnsRules.any((r) =>
            (r['domain_suffix'] as List?)?.contains('orig.example') == true),
        isTrue,
      );
      expect(dnsRules.any((r) => r['server'] == 'dns-direct'), isTrue);
      // 混合模式只追加用户规则，不补 Clash 模式前缀。
      expect(dnsRules.any((r) => r['clash_mode'] != null), isFalse);
      expect(dnsRules.length, 2);
      expect((cfg['dns'] as Map)['final'], 'dns-direct');
      // 路由同理：只追加用户规则，不补 sniff / ip_is_private / Clash 模式前缀。
      final routeRules = _rules(cfg);
      expect(
        routeRules.any((r) =>
            (r['domain_suffix'] as List?)?.contains('.cn') == true &&
            r['outbound'] == 'direct'),
        isTrue,
      );
      expect(routeRules.any((r) => r['ip_is_private'] == true), isFalse);
      expect(routeRules.any((r) => r['action'] == 'sniff'), isFalse);
      // 原配置有 proxy 出站，最终出口保持不变。
      expect((cfg['route'] as Map)['final'], 'proxy');
    });

    test('混合模式下动态规则排在配置文件规则之前', () {
      final cfg = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile(imported()),
          settings: const AppSettings(
            routeRules: [
              RouteRule(
                id: 'dyn-1',
                domainSuffixes: ['google.com'],
                action: RouteRuleAction.route,
                outbound: 'direct',
              ),
              RouteRule(
                id: 'route-cn-direct',
                domainSuffixes: ['.cn'],
                action: RouteRuleAction.route,
                outbound: 'direct',
              ),
            ],
          ),
        ),
      );

      final rules = _rules(cfg);
      int indexOfSuffix(String suffix) => rules.indexWhere(
            (r) => (r['domain_suffix'] as List?)?.contains(suffix) == true,
          );

      final dynamicIndex = indexOfSuffix('google.com');
      final profileIndex = indexOfSuffix('orig.example');
      final regularIndex = indexOfSuffix('.cn');
      expect(dynamicIndex, 0, reason: '动态规则置顶');
      expect(dynamicIndex, lessThan(profileIndex),
          reason: '动态规则优先于配置文件自带规则');
      expect(profileIndex, lessThan(regularIndex),
          reason: '普通用户规则仍追加在末尾');
    });

    test('动态规则插在固定前缀（sniff / hijack-dns）之后', () {
      final cfg = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile({
            'outbounds': [
              {'type': 'direct', 'tag': 'direct'},
              {
                'type': 'selector',
                'tag': 'proxy',
                'outbounds': ['direct'],
              },
            ],
            'route': {
              'rules': [
                {'action': 'sniff'},
                {'protocol': 'dns', 'action': 'hijack-dns'},
                {
                  'domain_suffix': ['broad.example'],
                  'outbound': 'proxy',
                },
              ],
              'final': 'proxy',
            },
          }),
          settings: const AppSettings(
            routeRules: [
              RouteRule(
                id: 'dyn-2',
                domainSuffixes: ['google.com'],
                action: RouteRuleAction.route,
                outbound: 'direct',
              ),
            ],
          ),
        ),
      );

      final rules = _rules(cfg);
      expect(rules[0]['action'], 'sniff');
      expect(rules[1]['action'], 'hijack-dns');
      expect(
        (rules[2]['domain_suffix'] as List?)?.contains('google.com'),
        isTrue,
        reason: '动态规则紧随固定前缀',
      );
      expect(
        rules.indexWhere(
          (r) => (r['domain_suffix'] as List?)?.contains('broad.example') == true,
        ),
        3,
        reason: '原配置的一般规则让位给动态规则',
      );
    });

    test('动态规则的目标出站不存在时丢弃，不产生悬空引用', () {
      final cfg = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile(imported()),
          settings: const AppSettings(
            routeRules: [
              RouteRule(
                id: 'dyn-3',
                domainSuffixes: ['dangling.example'],
                action: RouteRuleAction.route,
                outbound: 'not-exist',
              ),
            ],
          ),
        ),
      );
      final rules = _rules(cfg);
      expect(
        rules.any(
          (r) =>
              (r['domain_suffix'] as List?)?.contains('dangling.example') ==
              true,
        ),
        isFalse,
      );
    });

    test('开关打开时原生 JSON 自带的 DNS 服务器与规则被整体替换', () {
      final cfg = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile(imported()),
          settings: settings,
        ),
      );

      final dns = cfg['dns'] as Map;
      expect(serverTags(cfg), ['dns-direct', 'dns-remote', 'dns-local']);
      expect(
        _dnsRules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('orig.example') == true),
        isFalse,
        reason: '原配置自带的 DNS 规则不能保留',
      );
      expect(_dnsRules(cfg).first, {'clash_mode': 'direct', 'server': 'dns-direct'});
      expect(
        _dnsRules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('custom.example') == true &&
            r['server'] == 'dns-remote'),
        isTrue,
      );
      expect(dns['final'], 'dns-remote');
      expect(dns['independent_cache'], isTrue);
      // dns-remote 经由原配置里的代理选择器，而不是不存在的 proxy。
      final remote = ((dns['servers'] as List)
              .cast<Map<String, dynamic>>())
          .firstWhere((s) => s['tag'] == 'dns-remote');
      expect(remote['detour'], '我的策略');
      // domain_resolver 只在服务器地址是域名时才写入（见 buildDnsServer）；
      // 远程 DNS 是 DoH 时用 dns-direct 解析其域名。
      final localDns = (cfg['dns'] as Map)['servers'] as List;
      expect(
        (localDns.first as Map<String, dynamic>).containsKey('detour'),
        isFalse,
        reason: 'dns-direct 不能带指向空 direct 出站的 detour',
      );

      // 规则与最终出口都只指向本块生成的服务器。
      for (final rule in _dnsRules(cfg)) {
        final server = rule['server'];
        if (server != null) expect(serverTags(cfg), contains(server));
      }
      expect(findOutboundGraphIssues(cfg), isEmpty);
    });

    test('开关打开时原生 JSON 自带的 route rules 被整体替换并映射代理出站', () {
      final cfg = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile(imported()),
          settings: settings,
        ),
      );

      final route = cfg['route'] as Map;
      final tags = {for (final o in cfg['outbounds'] as List) o['tag']}
          .toSet();
      expect(
        _rules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('orig.example') == true),
        isFalse,
        reason: '原配置自带的路由规则不能保留',
      );
      expect(_rules(cfg).first, {'action': 'sniff'});
      expect(_rules(cfg)[1], {'protocol': 'dns', 'action': 'hijack-dns'});
      expect(
        _rules(cfg).any((r) => r['ip_is_private'] == true && r['outbound'] == 'direct'),
        isTrue,
        reason: '原配置里的 ip_is_private 规则没有 sniff/hijack，覆盖后结构完整',
      );
      expect(
        _rules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('custom.example') == true &&
            r['outbound'] == '我的策略'),
        isTrue,
        reason: '用户规则的 proxy 要映射到原配置的代理出站',
      );
      expect(
        _rules(cfg).any((r) => r['clash_mode'] == 'global'),
        isTrue,
        reason: '有代理出站时才生成全局模式规则',
      );
      for (final rule in _rules(cfg)) {
        final target = rule['outbound'];
        if (target != null) expect(tags, contains(target));
      }
      expect(route['final'], '我的策略');
      expect(route['default_domain_resolver'], 'dns-direct');
      expect(findOutboundGraphIssues(cfg), isEmpty);
    });

    test('出站 tag 不叫 proxy 时映射正确：选择器优先，其次真实节点', () {
      // 第一个 selector 不在首位，也排在真实节点之后。
      final bySelector = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile(imported()),
          settings: settings,
        ),
      );
      expect(
        ((bySelector['dns'] as Map)['servers'] as List)
            .cast<Map<String, dynamic>>()
            .firstWhere((s) => s['tag'] == 'dns-remote')['detour'],
        '我的策略',
      );

      // 只有 tag 为 proxy / connect 时优先于其它选择器。
      final named = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile(imported(outbounds: [
            {'type': 'direct', 'tag': 'direct'},
            {
              'type': 'selector',
              'tag': '另一个策略',
              'outbounds': ['direct'],
            },
            {
              'type': 'selector',
              'tag': 'connect',
              'outbounds': ['direct'],
            },
          ])),
          settings: settings,
        ),
      );
      expect(
        ((named['dns'] as Map)['servers'] as List)
            .cast<Map<String, dynamic>>()
            .firstWhere((s) => s['tag'] == 'dns-remote')['detour'],
        'connect',
      );

      // 没有分组时退到第一个会转发流量的出站。
      final bareNode = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile(imported(outbounds: [
            {'type': 'block', 'tag': 'block'},
            {'type': 'direct', 'tag': '直连'},
            {
              'type': 'vless',
              'tag': '我的节点',
              'server': 'hk.example.net',
              'server_port': 443,
              'uuid': '11111111-1111-1111-1111-111111111111',
            },
          ])),
          settings: settings,
        ),
      );
      final servers = ((bareNode['dns'] as Map)['servers'] as List)
          .cast<Map<String, dynamic>>();
      expect(servers.last['tag'], 'dns-local', reason: '顺序：direct、remote、local');
      expect(
          servers.firstWhere((s) => s['tag'] == 'dns-remote')['detour'],
        '我的节点',
      );
      // 没有 tag 为 direct 的出站：直连规则与最终出口落到真实的 direct 出站。
      final route = bareNode['route'] as Map;
      final rules = ((route['rules'] as List).cast<Map<String, dynamic>>());
      expect(
        rules.firstWhere((r) => r['ip_is_private'] == true)['outbound'],
        '直连',
      );
      expect(
        rules.firstWhere((r) => r['clash_mode'] == 'direct')['outbound'],
        '直连',
      );
      expect(route['final'], '我的节点');
      expect(findOutboundGraphIssues(bareNode), isEmpty);
    });

    test('只有直连类出站时不生成 dns-remote，最终出口退回直连', () {
      final cfg = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile(imported(outbounds: [
            {'type': 'direct', 'tag': 'direct'},
          ])),
          settings: settings,
        ),
      );

      final dns = cfg['dns'] as Map;
      expect(serverTags(cfg), ['dns-direct', 'dns-local']);
      expect(dns['final'], 'dns-direct');
      expect(
        _dnsRules(cfg).any((r) => r['server'] == 'dns-remote'),
        isFalse,
        reason: '指向 dns-remote 的规则必须丢弃，否则是悬空引用',
      );
      final route = cfg['route'] as Map;
      expect(_rules(cfg).any((r) => r['outbound'] == 'proxy'), isFalse);
      expect(_rules(cfg).any((r) => r['clash_mode'] == 'global'), isFalse);
      expect(route['final'], 'direct');
      expect(findOutboundGraphIssues(cfg), isEmpty);
    });

    test('DNS 关闭时删除整个 dns 块与 default_domain_resolver', () {
      final cfg = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile(imported()),
          settings: const AppSettings(
            overrideProfileDnsRoute: true,
            dnsEnabled: false,
          ),
        ),
      );

      expect(cfg.containsKey('dns'), isFalse);
      expect((cfg['route'] as Map).containsKey('default_domain_resolver'),
          isFalse);
      expect((cfg['route'] as Map)['final'], '我的策略');
    });

    test('出站上指向被丢弃 DNS 服务器的 domain_resolver 一并清理', () {
      final cfg = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile({
            'outbounds': [
              {
                'type': 'vless',
                'tag': '我的节点',
                'server': 'hk.example.net',
                'server_port': 443,
                'uuid': '11111111-1111-1111-1111-111111111111',
                'domain_resolver': 'orig-dns',
              },
            ],
            'dns': {
              'servers': [
                {'type': 'udp', 'tag': 'orig-dns', 'server': '9.9.9.9'},
              ],
              'rules': [],
              'final': 'orig-dns',
            },
            'route': {'rules': [], 'final': '我的节点'},
          }),
          settings: settings,
        ),
      );

      final node = (cfg['outbounds'] as List).single as Map;
      expect(node.containsKey('domain_resolver'), isFalse);
      expect((cfg['route'] as Map)['default_domain_resolver'], 'dns-direct');
    });

    test('订阅模板同样受开关控制', () {
      const template = SubscribeTemplate(
        id: 't',
        name: 't',
        description: '',
        configJson: '{"outbounds":[{"type":"selector","tag":"proxy","outbounds":["{all}"]},{"type":"direct","tag":"direct"}],"route":{"rules":[{"domain_suffix":["orig.example"],"outbound":"proxy"}],"final":"proxy"}}',
      );
      final cfg = _config(
        ConfigSynthesizer.synthesizeTemplate(
          template: template,
          profile: _profile(),
          settings: settings,
        ).configJson,
      );

      expect(
        _rules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('orig.example') == true),
        isFalse,
      );
      expect(
        _rules(cfg).any((r) =>
            (r['domain_suffix'] as List?)?.contains('custom.example') == true &&
            r['outbound'] == 'proxy'),
        isTrue,
      );
      expect(serverTags(cfg), ['dns-direct', 'dns-remote', 'dns-local']);
      expect(findOutboundGraphIssues(cfg), isEmpty);
    });

    test('检视运行配置与核心加载的是同一份配置', () {
      // buildActiveConfigJson 与 start 都调用 ConfigSynthesizer.synthesize；
      // 这里确认的是同一入口在开关打开后的输出确实是 GUI 生成的。
      final cfg = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile(imported()),
          settings: settings,
        ),
      );
      final plain = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile(imported()),
          settings: const AppSettings(),
        ),
      );
      expect(jsonEncode(cfg['dns']), isNot(jsonEncode(plain['dns'])));
      expect(jsonEncode(cfg['route']), isNot(jsonEncode(plain['route'])));
      // outbounds 不受影响。
      expect(jsonEncode(cfg['outbounds']), jsonEncode(plain['outbounds']));
    });

    test('开关持久化且默认关闭', () {
      expect(const AppSettings().overrideProfileDnsRoute, isFalse);
      expect(AppSettings.fromJson({}).overrideProfileDnsRoute, isFalse);
      final restored = AppSettings.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(jsonEncode(settings.toJson())) as Map,
        ),
      );
      expect(restored.overrideProfileDnsRoute, isTrue);
      expect(settings.copyWith(overrideProfileDnsRoute: false).toJson(),
          contains('overrideProfileDnsRoute'));
    });
  });

  test('精简合成与分组模板共享同一套用户规则', () {
    const settings = AppSettings();
    final plain = _config(
      ConfigSynthesizer.synthesize(profile: _profile(), settings: settings),
    );
    final grouped = _config(
      BuiltinTemplate.synthesize(profile: _profile(), settings: settings),
    );

    final plainCn = _rules(plain).firstWhere(
      (r) => (r['domain_suffix'] as List?)?.contains('.cn') == true,
    );
    expect(_rules(grouped).map(jsonEncode), contains(jsonEncode(plainCn)));

    final plainDns = _dnsRules(plain).firstWhere(
      (r) => r['server'] == 'dns-direct',
    );
    expect(_dnsRules(grouped).map(jsonEncode), contains(jsonEncode(plainDns)));
  });

  group('零节点时 DNS 规则不得指向未生成的服务器', () {
    // 没有节点时 dns-remote 服务器不会生成，但默认 dnsRules 里有一条
    // clash_mode=global 的规则指向它。check config 只看结构不报错，
    // 内核 start 才以
    // `initialize dns router: dns rule[N]: server not found: dns-remote`
    // 拒绝整份配置——用户没订阅节点时连直连都起不来。
    ProfileEntry emptyProfile() => ProfileEntry(
          id: 'empty',
          name: 'empty',
          kind: ProfileKind.builtIn,
          updatedAt: DateTime(2026, 1, 1),
        );

    void expectNoDanglingDns(Map<String, dynamic> cfg) {
      final dns = cfg['dns'] as Map<String, dynamic>;
      final tags = (dns['servers'] as List)
          .cast<Map<String, dynamic>>()
          .map((s) => s['tag'])
          .toSet();
      expect(tags, isNot(contains('dns-remote')));

      for (final rule in (dns['rules'] as List).cast<Map<String, dynamic>>()) {
        final target = rule['server'];
        if (target is String && target.isNotEmpty) {
          expect(tags, contains(target),
              reason: 'DNS 规则指向未生成的服务器 $target: ${jsonEncode(rule)}');
        }
      }
      expect(tags, contains(dns['final']));
    }

    test('精简合成：默认设置 + 零节点', () {
      expectNoDanglingDns(
        _config(ConfigSynthesizer.synthesize(
          profile: emptyProfile(),
          settings: const AppSettings(),
        )),
      );
    });

    test('分组模板：默认设置 + 零节点', () {
      expectNoDanglingDns(
        _config(BuiltinTemplate.synthesize(
          profile: emptyProfile(),
          settings: const AppSettings(),
        )),
      );
    });

    test('自定义 DNS server tag + 零节点：规则跟着改写成真实 tag', () {
      const settings = AppSettings(
        dnsRemoteServerTag: '远程DNS',
        dnsDirectServerTag: '直连DNS',
        dnsLocalServerTag: '本地DNS',
        dnsFinal: '直连DNS',
        bypassLanAndChina: false,
      );
      expectNoDanglingDns(
        _config(ConfigSynthesizer.synthesize(
          profile: emptyProfile(),
          settings: settings,
        )),
      );
      expectNoDanglingDns(
        _config(BuiltinTemplate.synthesize(
          profile: emptyProfile(),
          settings: settings,
        )),
      );
    });

    test('有节点时 dns-remote 仍然生成，规则保留', () {
      final cfg = _config(ConfigSynthesizer.synthesize(
        profile: _profile(),
        settings: const AppSettings(),
      ));
      final dns = cfg['dns'] as Map<String, dynamic>;
      final tags = (dns['servers'] as List)
          .cast<Map<String, dynamic>>()
          .map((s) => s['tag'])
          .toSet();
      expect(tags, contains('dns-remote'));
      expect(
        (dns['rules'] as List)
            .cast<Map<String, dynamic>>()
            .any((r) => r['server'] == 'dns-remote'),
        isTrue,
      );
    });
  });

  group('DNS detour 不得指向空的 direct 出站', () {
    // sing-box 1.12+ 在启动时拒绝 `detour: direct` 且 direct 出站没有任何
    // 拨号选项的 DNS server（detour to an empty direct outbound makes no sense），
    // check config 不会报，只有 start 才失败。
    Map<String, dynamic> serverByTag(Map<String, dynamic> cfg, String tag) {
      final servers = ((cfg['dns'] as Map)['servers'] as List)
          .cast<Map<String, dynamic>>();
      return servers.firstWhere((s) => s['tag'] == tag);
    }

    test('精简合成的 dns-direct 不含 detour 字段', () {
      final cfg = _config(
        ConfigSynthesizer.synthesize(profile: _profile(), settings: const AppSettings()),
      );
      expect(serverByTag(cfg, 'dns-direct').containsKey('detour'), isFalse);
      // 经由代理的远程 DNS 仍然带 detour。
      expect(serverByTag(cfg, 'dns-remote')['detour'], 'proxy');
    });

    test('分组模板的 dns-direct 同样不含 detour 字段', () {
      final cfg = _config(
        BuiltinTemplate.synthesize(profile: _profile(), settings: const AppSettings()),
      );
      expect(serverByTag(cfg, 'dns-direct').containsKey('detour'), isFalse);
      expect(serverByTag(cfg, 'dns-remote')['detour'], 'connect');
    });

    test('isEmptyDirectOutbound 只认带拨号字段的 direct 为非空', () {
      expect(isEmptyDirectOutbound({'type': 'direct', 'tag': 'direct'}), isTrue);
      expect(
        isEmptyDirectOutbound({
          'type': 'direct',
          'tag': 'direct',
          'bind_interface': 'en0',
        }),
        isFalse,
      );
      expect(
        isEmptyDirectOutbound({
          'type': 'direct',
          'tag': 'direct',
          'routing_mark': 255,
        }),
        isFalse,
      );
      // 值为空的拨号字段不算非空。
      expect(
        isEmptyDirectOutbound({
          'type': 'direct',
          'tag': 'direct',
          'bind_interface': '',
        }),
        isTrue,
      );
      // 未知字段（如 Clash 专有字段）不会让空出站被误判为非空。
      expect(
        isEmptyDirectOutbound({
          'type': 'direct',
          'tag': 'direct',
          'ip-version': 'ipv4-prefer',
        }),
        isTrue,
      );
      // 非 direct 出站永远不是「空 direct」。
      expect(isEmptyDirectOutbound({'type': 'block', 'tag': 'block'}), isFalse);
    });

    test('resolveDnsDetour 对空 direct 返回 null，其余保留', () {
      const outbounds = [
        {'type': 'direct', 'tag': 'direct'},
        {'type': 'direct', 'tag': 'direct-lan', 'bind_interface': 'en0'},
        {'type': 'selector', 'tag': 'proxy'},
      ];
      expect(resolveDnsDetour('direct', outbounds), isNull);
      expect(resolveDnsDetour('direct-lan', outbounds), 'direct-lan');
      expect(resolveDnsDetour('proxy', outbounds), 'proxy');
      expect(resolveDnsDetour(null, outbounds), isNull);
    });
  });

  group('真实出站 / DNS server tag', () {
    test('userRouteRules 的代理动作写设置的 routeProxyOutboundTag', () {
      const settings = AppSettings(
        routeProxyOutboundTag: '我的节点',
        routeRules: [
          RouteRule(
            id: 'r',
            domainSuffixes: ['a.example'],
            action: RouteRuleAction.route,
            outbound: 'proxy',
          ),
        ],
      );
      expect(userRouteRules(settings).single['outbound'], '我的节点');
      // 显式传入的 tag 优先（分组模板要用自己的 connect）。
      expect(userRouteRules(settings, proxyTag: 'connect').single['outbound'],
          'connect');
      // 默认设置仍然写 proxy，精简合成输出不变。
      const plain = AppSettings(
        routeRules: [
          RouteRule(
            id: 'r',
            domainSuffixes: ['a.example'],
            action: RouteRuleAction.route,
            outbound: 'proxy',
          ),
        ],
      );
      expect(userRouteRules(plain).single['outbound'], 'proxy');
    });

    test('前缀与最终 DNS 出口读设置里的真实 tag', () {
      const settings = AppSettings(
        dnsRemoteServerTag: '远程DNS',
        dnsDirectServerTag: '直连DNS',
        dnsLocalServerTag: '本地DNS',
        dnsFinal: '直连DNS',
        bypassLanAndChina: false,
      );
      final dnsPrelude = dnsRulePrelude(settings, hasNodes: true);
      expect(dnsPrelude.first['server'], '直连DNS');
      expect(dnsPrelude.last['server'], '远程DNS');

      final routePrelude = routeRulePrelude(settings, hasNodes: true);
      expect(routePrelude.last['outbound'], 'proxy');
      expect(
        routeRulePrelude(settings, hasNodes: true, proxyTag: 'connect').last[
            'outbound'],
        'connect',
      );

      // 关闭绕过开关时，直连 DNS 兜底被换到远程 DNS（用真实 tag 比较）。
      expect(
        effectiveDnsFinal(settings, hasNodes: true),
        '远程DNS',
      );
      expect(
        effectiveDnsFinal(settings, hasNodes: false),
        '直连DNS',
      );

      // 生成的 DNS 块与 route 块同样使用真实 tag。
      final dns = buildGeneratedDnsBlock(
        settings,
        hasNodes: true,
        proxyTag: 'connect',
      );
      expect(
        (dns['servers'] as List).map((s) => s['tag']),
        ['直连DNS', '远程DNS', '本地DNS'],
      );
      expect(dns['final'], '远程DNS');
      final route = buildGeneratedRouteBlock(
        settings,
        hasNodes: true,
        proxyTag: 'connect',
      );
      expect(route['default_domain_resolver'], '直连DNS');
    });

    test('默认设置下精简合成输出逐字节不变', () {
      final cfg = _config(
        ConfigSynthesizer.synthesize(
          profile: _profile(),
          settings: const AppSettings(),
        ),
      );
      expect(
        (cfg['dns'] as Map)['servers'],
        [
          {'type': 'udp', 'tag': 'dns-direct', 'server': '223.5.5.5'},
          {
            'type': 'https',
            'tag': 'dns-remote',
            'server': '1.1.1.1',
            'path': '/dns-query',
            'tls': {'enabled': true, 'server_name': 'cloudflare-dns.com'},
            'detour': 'proxy',
          },
          {'type': 'local', 'tag': 'dns-local'},
        ],
      );
      expect((cfg['route'] as Map)['final'], 'proxy');
      expect((cfg['route'] as Map)['default_domain_resolver'], 'dns-direct');
    });
  });

  group('混合模式 / DNS 关闭 / geosite-geoip 的真实内核回归', () {
    // 固定目录：Go 内核 start 会 chdir 到 workDir 且 stop 后不切回，
    // 目录在本进程内删不掉，只能复用。端口避开本机正在运行的 Meridian。
    const workDirPath = 'test/tmp_core_fix_start';
    const mixedPort = 47894;
    const clashApiPort = 49094;

    // 内核 start 会 chdir 到 workDir，之后相对路径解析不到 DLL；
    // 在第一个用例之前把库路径与工作目录都解析成绝对路径。
    String? libraryPath;
    late String absoluteWorkDir;
    setUpAll(() {
      libraryPath = FfiSingBoxEngine.resolveLibraryPath();
      absoluteWorkDir = Directory(workDirPath).absolute.path;
    });

    Directory workDir() {
      final dir = Directory(absoluteWorkDir);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return dir;
    }

    /// 出站 tag 为「直连」/「我的节点」的原生配置：两者都不是 App 的
    /// 约定名，任何写死 `direct` / `proxy` 的规则都会被丢掉。
    Map<String, dynamic> nativeProfile({
      String? nodeDomainResolver,
      bool withDns = true,
    }) =>
        {
          'outbounds': [
            {'type': 'direct', 'tag': '直连'},
            {
              'type': 'vless',
              'tag': '我的节点',
              'server': 'hk.example.net',
              'server_port': 443,
              'uuid': '11111111-1111-1111-1111-111111111111',
              'domain_resolver': ?nodeDomainResolver,
            },
          ],
          if (withDns)
            'dns': {
              'servers': [
                {'type': 'udp', 'tag': 'orig-dns', 'server': '9.9.9.9'},
              ],
              'rules': <Map<String, dynamic>>[],
              'final': 'orig-dns',
            },
          'route': {'rules': <Map<String, dynamic>>[], 'final': '我的节点'},
        };

    /// 启动真实内核。没有本地 boxcore 时返回 false，由用例决定跳过，
    /// 与 `test/builtin_template_test.dart` 的约定保持一致。
    Future<bool> startAndStop(String cfg) async {
      final engine = FfiSingBoxEngine(customLibraryPath: libraryPath ?? '');
      if (!await engine.isAvailable()) return false;
      await engine.start(cfg, workDir: workDir().path);
      await engine.stop();
      return true;
    }

    /// Map 的 `==` 是引用相等，`contains` 对 Map 元素永远是 false；
    /// 用规范化 JSON 比较。
    bool hasRule(
      List<Map<String, dynamic>> rules,
      Map<String, dynamic> expected,
    ) =>
        rules.any((rule) => canonicalJson(rule) == canonicalJson(expected));

    test('混合模式用户规则写入真实 tag，内核 start 成功', () async {
      const settings = AppSettings(
        mixedPort: mixedPort,
        clashApiPort: clashApiPort,
        clashApiSecret: 'test-real-core-secret',
        // 导入配置后由 importDnsRouteFromConfig 填入的真实 tag。
        routeFinal: '我的节点',
        dnsFinal: 'orig-dns',
        dnsDirectServerTag: 'orig-dns',
        routeRules: [
          RouteRule(
            id: 'to-direct',
            domainSuffixes: ['direct.example'],
            action: RouteRuleAction.route,
            outbound: 'direct',
          ),
          RouteRule(
            id: 'to-proxy',
            domainSuffixes: ['proxy.example'],
            action: RouteRuleAction.route,
            outbound: 'proxy',
          ),
        ],
        dnsRules: [
          DnsRule(
            id: 'dns-real-tag',
            domainSuffixes: ['dns.example'],
            server: 'orig-dns',
          ),
        ],
      );
      final cfg = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile(nativeProfile()),
          settings: settings,
        ),
      );

      final rules = _rules(cfg);
      expect(
        hasRule(rules, {'domain_suffix': ['direct.example'], 'outbound': '直连'}),
        isTrue,
        reason: '直连动作必须写配置里真实的直连出站，而不是 direct；实际 $rules',
      );
      expect(
        hasRule(rules, {'domain_suffix': ['proxy.example'], 'outbound': '我的节点'}),
        isTrue,
        reason: '代理动作必须写配置里真实的代理出站，而不是 proxy；实际 $rules',
      );
      // 用户 DNS 规则指向配置里真实存在的 server tag，_overlayDns 的
      // serverTags 判断不能把它误丢。
      expect(
        hasRule(
          _dnsRules(cfg),
          {'domain_suffix': ['dns.example'], 'server': 'orig-dns'},
        ),
        isTrue,
        reason: '实际 DNS 规则 ${_dnsRules(cfg)}',
      );
      // 不能出现约定名：配置里没有 proxy / direct 出站。
      for (final rule in rules) {
        final target = rule['outbound'];
        if (target is String) {
          expect(target, isNot('proxy'));
          expect(target, isNot('direct'));
        }
      }
      expect(findOutboundGraphIssues(cfg), isEmpty);

      if (!await startAndStop(jsonEncode(cfg))) {
        markTestSkipped('本地没有 boxcore，跳过真实内核校验');
      }
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('DNS 关闭时清掉所有 domain_resolver，内核 start 成功', () async {
      const settings = AppSettings(
        mixedPort: mixedPort,
        clashApiPort: clashApiPort,
        clashApiSecret: 'test-real-core-secret',
        dnsEnabled: false,
        routeFinal: '我的节点',
      );
      final cfg = _config(
        ConfigSynthesizer.synthesize(
          profile: _rawProfile(nativeProfile(nodeDomainResolver: 'orig-dns')),
          settings: settings,
        ),
      );

      expect(cfg.containsKey('dns'), isFalse);
      expect((cfg['route'] as Map).containsKey('default_domain_resolver'),
          isFalse);
      // 整个 dns 块都没了，任何 domain_resolver 都是悬空引用：
      // 内核会报 `initialize outbound[0]: domain resolver not found: orig-dns`。
      for (final key in const ['outbounds', 'inbounds', 'endpoints']) {
        for (final item in (cfg[key] as List? ?? const [])) {
          if (item is Map) {
            expect(item.containsKey('domain_resolver'), isFalse,
                reason: '$key 里的 ${item['tag']} 仍带 domain_resolver');
          }
        }
      }

      if (!await startAndStop(jsonEncode(cfg))) {
        markTestSkipped('本地没有 boxcore，跳过真实内核校验');
      }
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('geosite / geoip 不再进入配置，内核 start 成功', () async {
      const settings = AppSettings(
        mixedPort: mixedPort,
        clashApiPort: clashApiPort,
        clashApiSecret: 'test-real-core-secret',
        dnsRules: [
          DnsRule(
            id: 'geosite-only',
            geosite: ['geosite-cn'],
            server: 'dns-direct',
          ),
        ],
        routeRules: [
          RouteRule(
            id: 'geoip-only',
            geoip: ['cn'],
            action: RouteRuleAction.route,
            outbound: 'direct',
          ),
        ],
      );
      final cfg = _config(
        ConfigSynthesizer.synthesize(
          profile: _profile(),
          settings: settings,
        ),
      );

      // rule_set 需要 route.rule_set 定义，精简合成从不生成；
      // geoip 在 sing-box 1.12 起被移除。两者都会让内核拒绝整份配置。
      for (final rule in _dnsRules(cfg)) {
        expect(rule.containsKey('rule_set'), isFalse);
      }
      for (final rule in _rules(cfg)) {
        expect(rule.containsKey('geoip'), isFalse);
      }

      if (!await startAndStop(jsonEncode(cfg))) {
        markTestSkipped('本地没有 boxcore，跳过真实内核校验');
      }
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('自定义 DNS 服务器与扩展 route 字段能通过真实内核 start', () async {
      // 本地规则集需要一个真实存在的文件：内核 start 时会加载它。
      final ruleSetFile =
          File('${workDir().path}${Platform.pathSeparator}custom-rule-set.json');
      ruleSetFile.writeAsStringSync(
        jsonEncode({
          'version': 1,
          'rules': [
            {
              'domain_suffix': ['ruleset.example'],
            },
          ],
        }),
      );

      final settings = AppSettings(
        mixedPort: mixedPort,
        clashApiPort: clashApiPort,
        clashApiSecret: 'test-real-core-secret',
        customDnsServers: const [
          // https + 已知 IP：SNI 必须推断成证书域名，否则 TLS 校验失败。
          CustomDnsServer(
            id: 'c1',
            tag: 'dns-google',
            type: CustomDnsServerType.https,
            server: '8.8.8.8',
            domainResolver: 'dns-direct',
          ),
          // detour 指向空 direct 出站：必须被省略，否则 start 报
          // `detour to an empty direct outbound makes no sense`。
          CustomDnsServer(
            id: 'c2',
            tag: 'dns-plain',
            server: '9.9.9.9',
            detour: 'direct',
          ),
        ],
        dnsFinal: 'dns-google',
        routeDefaultDomainResolver: 'dns-google',
        // default_interface 与 default_network_strategy 互斥，这里不设网卡。
        routeDefaultNetworkStrategy: 'fallback',
        routeDefaultNetworkType: const ['wifi', 'cellular'],
        routeDefaultFallbackNetworkType: const ['ethernet', 'other'],
        routeDefaultFallbackDelay: '300ms',
        routeRuleSets: [
          RouteRuleSetEntry(
            id: 'r1',
            tag: 'local-rules',
            type: RouteRuleSetType.local,
            format: RouteRuleSetFormat.source,
            path: ruleSetFile.path,
          ),
        ],
      );
      final cfg = _config(
        ConfigSynthesizer.synthesize(profile: _profile(), settings: settings),
      );

      final dns = cfg['dns'] as Map;
      expect(
        (dns['servers'] as List).map((s) => s['tag']),
        ['dns-direct', 'dns-remote', 'dns-local', 'dns-google', 'dns-plain'],
      );
      expect(dns['final'], 'dns-google');
      final custom = (dns['servers'] as List)
          .cast<Map>()
          .firstWhere((s) => s['tag'] == 'dns-google');
      // typed server 不允许 strategy；SNI 必须是域名。
      expect(custom.containsKey('strategy'), isFalse);
      expect((custom['tls'] as Map)['server_name'], 'dns.google');
      final plain = (dns['servers'] as List)
          .cast<Map>()
          .firstWhere((s) => s['tag'] == 'dns-plain');
      expect(plain.containsKey('detour'), isFalse);

      final route = cfg['route'] as Map;
      expect(route['default_domain_resolver'], 'dns-google');
      expect(route['default_network_strategy'], 'fallback');
      expect(route['default_network_type'], ['wifi', 'cellular']);
      expect(route['default_fallback_network_type'], ['ethernet', 'other']);
      expect(route['default_fallback_delay'], '300ms');
      expect((route['rule_set'] as List).single['tag'], 'local-rules');

      if (!await startAndStop(jsonEncode(cfg))) {
        markTestSkipped('本地没有 boxcore，跳过真实内核校验');
      }
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('旧动作 id 回退到等价动作', () {
      // block 与 reject 输出逐字节相同，direct 与 route 相同；
      // 旧 settings.json 里可能还是旧 id。
      expect(RouteRuleAction.fromId('block'), RouteRuleAction.reject);
      expect(RouteRuleAction.fromId('reject'), RouteRuleAction.reject);
      expect(DnsRuleAction.fromId('direct'), DnsRuleAction.route);
      expect(DnsRuleAction.fromId('route'), DnsRuleAction.route);
      // 新写入的 json 不再出现旧 id。
      const routeRule = RouteRule(
        id: 'r',
        domainSuffixes: ['a.example'],
        action: RouteRuleAction.reject,
      );
      expect(routeRule.toJson()['action'], 'reject');
      const dnsRule = DnsRule(
        id: 'd',
        domainSuffixes: ['a.example'],
        action: DnsRuleAction.route,
      );
      expect(dnsRule.toJson()['action'], 'route');
      expect(
        RouteRule.fromJson({'id': 'r', 'name': 'r', 'action': 'block'}).action,
        RouteRuleAction.reject,
      );
      expect(
        DnsRule.fromJson({'id': 'd', 'name': 'd', 'action': 'direct'}).action,
        DnsRuleAction.route,
      );
    });
  });
}
