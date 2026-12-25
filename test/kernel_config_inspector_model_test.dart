import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/config/config_document.dart';
import 'package:meridian/core/config/kernel_config_inspector_model.dart';

const _deepEquals = DeepCollectionEquality();

void _expectPatchRoundTrip(
  Map<String, dynamic> base,
  Map<String, dynamic> target, {
  Map<String, dynamic>? expectedOverlayResult,
}) {
  final patch = computeJsonMergePatch(base, target);
  final overlaid = ConfigDocument.parse(jsonEncode(base)).overlay(patch).root;
  expect(
    _deepEquals.equals(overlaid, expectedOverlayResult ?? target),
    isTrue,
    reason: 'patch=$patch\noverlaid=$overlaid\ntarget=$target',
  );
}

void main() {
  group('deepCopyJson & RFC 7396 computeJsonMergePatch', () {
    test('deep copy isolates nested maps and lists', () {
      final source = <String, dynamic>{
        'log': {'level': 'info', 'nested': {'a': 1}},
        'items': [
          {'k': 'v'},
          [1, 2, 3],
        ],
      };

      final copied = deepCopyJsonMap(source);
      (copied['log'] as Map)['level'] = 'debug';
      ((copied['log'] as Map)['nested'] as Map)['a'] = 99;
      ((copied['items'] as List)[0] as Map)['k'] = 'changed';
      ((copied['items'] as List)[1] as List).add(4);

      expect((source['log'] as Map)['level'], 'info');
      expect(((source['log'] as Map)['nested'] as Map)['a'], 1);
      expect(((source['items'] as List)[0] as Map)['k'], 'v');
      expect((source['items'] as List)[1], [1, 2, 3]);
    });

    test('produces minimal patch and preserves round-trip invariant', () {
      final base = <String, dynamic>{
        'log': {'level': 'info', 'timestamp': true, 'output': 'box.log'},
        'dns': {
          'final': 'dns-remote',
          'servers': [
            {'tag': 'dns-remote', 'type': 'https', 'server': '1.1.1.1'},
            {'tag': 'dns-direct', 'type': 'udp', 'server': '223.5.5.5'},
          ],
          'unchanged': {'x': 1, 'y': [1, 2]},
        },
        'route': {
          'rules': [
            {'outbound': 'direct'},
            {'outbound': 'proxy'},
          ],
          'final': 'proxy',
        },
        'removed_section': {'enabled': true},
      };

      final target = <String, dynamic>{
        'log': {'level': 'debug', 'timestamp': true},
        'dns': {
          'final': 'dns-remote',
          'servers': [
            {'tag': 'dns-remote', 'type': 'https', 'server': '1.1.1.1'},
            {'tag': 'dns-direct', 'type': 'udp', 'server': '223.5.5.5'},
          ],
          'unchanged': {'y': [1, 2], 'x': 1},
        },
        'route': {
          'rules': [
            {'outbound': 'proxy'},
            {'outbound': 'direct'},
          ],
          'final': 'proxy',
        },
        'added_section': {'flag': true, 'empty': <String, dynamic>{}},
      };

      final patch = computeJsonMergePatch(base, target);
      expect(patch, {
        'log': {'level': 'debug', 'output': null},
        'route': {
          'rules': [
            {'outbound': 'proxy'},
            {'outbound': 'direct'},
          ],
        },
        'removed_section': null,
        'added_section': {'flag': true, 'empty': <String, dynamic>{}},
      });
      expect(patch.containsKey('dns'), isFalse);
      _expectPatchRoundTrip(base, target);
    });

    test('handles identical objects, type changes, empty maps, and null keys', () {
      final sample = <String, dynamic>{
        'a': {'b': [1, 2]},
        'c': 'text',
      };
      expect(computeJsonMergePatch(sample, deepCopyJsonMap(sample)), isEmpty);

      // Scalar -> empty map must NOT be omitted
      _expectPatchRoundTrip({'x': 42}, {'x': <String, dynamic>{}});
      expect(
        computeJsonMergePatch({'x': 42}, {'x': <String, dynamic>{}}),
        {'x': <String, dynamic>{}},
      );

      // Map -> scalar & list -> map
      _expectPatchRoundTrip(
        {'m': {'nested': 1}, 'l': [1, 2]},
        {'m': 'flat', 'l': {'k': 'v'}},
      );

      // Nested map emptied completely emits null for deleted child
      _expectPatchRoundTrip({'m': {'k': 1}}, {'m': <String, dynamic>{}});

      // Explicit null in target deletes key from base or omits if absent
      final patchWithNull = computeJsonMergePatch(
        {'a': 1, 'b': {'keep': true}},
        {'a': null, 'b': {'keep': true, 'ghost': null}, 'newNull': null},
      );
      expect(patchWithNull, {'a': null});
      _expectPatchRoundTrip(
        {'a': 1, 'b': {'keep': true}},
        {'a': null, 'b': {'keep': true, 'ghost': null}, 'newNull': null},
        expectedOverlayResult: {'b': {'keep': true}},
      );
    });
  });

  group('Section metadata, rule summaries & outbound partitioning', () {
    test('classifies and orders top-level sections canonically', () {
      expect(classifyTopLevelSection('log'), KernelConfigSectionKind.log);
      expect(classifyTopLevelSection('inbounds'), KernelConfigSectionKind.inbounds);
      expect(classifyTopLevelSection('dns'), KernelConfigSectionKind.dns);
      expect(classifyTopLevelSection('outbounds'), KernelConfigSectionKind.outbounds);
      expect(classifyTopLevelSection('route'), KernelConfigSectionKind.route);
      expect(
        classifyTopLevelSection('experimental'),
        KernelConfigSectionKind.experimental,
      );
      expect(classifyTopLevelSection('ntp'), KernelConfigSectionKind.ntp);
      expect(
        classifyTopLevelSection('endpoints'),
        KernelConfigSectionKind.endpoints,
      );
      expect(classifyTopLevelSection('custom_z'), KernelConfigSectionKind.other);

      expect(
        KernelConfigSectionKind.values.map((k) => k.title).toList(),
        [
          '日志',
          '入站监听',
          'DNS 解析',
          '出站与策略组',
          '路由与规则',
          '控制面与缓存',
          'NTP 校时',
          'Endpoints',
          '其他字段',
        ],
      );

      final ordered = orderedTopLevelSectionKeys({
        'zeta': 1,
        'endpoints': [],
        'route': {},
        'alpha': 2,
        'log': {},
        'ntp': {},
        'experimental': {},
        'outbounds': [],
        'dns': {},
        'inbounds': [],
        'middle': 3,
      });
      expect(ordered, [
        'log',
        'inbounds',
        'dns',
        'outbounds',
        'route',
        'experimental',
        'ntp',
        'endpoints',
        'alpha',
        'middle',
        'zeta',
      ]);
    });

    test('summarizes DNS and route rules concisely', () {
      expect(
        summarizeSingBoxRule({
          'rule_set': ['geosite-cn'],
          'domain_suffix': List.generate(44, (i) => 'd$i.example'),
          'outbound': 'direct',
        }, isDns: false),
        'rule_set: geosite-cn · domain_suffix(44) → direct',
      );
      expect(
        summarizeSingBoxRule({
          'clash_mode': 'direct',
          'server': 'dns-direct',
        }, isDns: true),
        'clash_mode: direct → dns-direct',
      );
      expect(
        summarizeSingBoxRule({'action': 'hijack-dns'}, isDns: false),
        'action: hijack-dns',
      );
      expect(
        summarizeSingBoxRule({
          'protocol': 'dns',
          'action': 'hijack-dns',
        }, isDns: false),
        'protocol: dns → hijack-dns',
      );
      expect(
        summarizeSingBoxRule({
          'ip_is_private': true,
          'outbound': 'direct',
        }, isDns: false),
        'ip_is_private → direct',
      );
      expect(
        summarizeSingBoxRule({
          'action': 'resolve',
          'server': 'dns-local',
        }, isDns: false),
        'action: resolve: dns-local',
      );
      expect(
        summarizeSingBoxRule({
          'domain_suffix': ['ads.example'],
          'action': 'reject',
          'method': 'drop',
        }, isDns: false),
        'domain_suffix: ads.example → reject(drop)',
      );
      expect(
        summarizeSingBoxRule({
          'invert': true,
          'type': 'logical',
          'mode': 'or',
          'rules': [{}, {}],
          'outbound': 'proxy',
        }, isDns: false),
        '取反 · logical(or, 2) → proxy',
      );
    });

    test('partitions outbounds preserving original indices', () {
      final result = partitionOutbounds([
        {'tag': 'proxy', 'type': 'selector'},
        {'tag': 'hk-1', 'type': 'vless'},
        {'tag': 'direct', 'type': 'direct'},
        'not-a-map',
        {'tag': 'auto', 'type': 'urltest'},
        {'tag': 'block', 'type': 'block'},
        {'tag': 'dns-out', 'type': 'dns'},
        {'tag': 'jp-1', 'type': 'shadowsocks'},
      ]);

      expect(result.groups.map((e) => (e.index, e.item['tag'])).toList(), [
        (0, 'proxy'),
        (4, 'auto'),
      ]);
      expect(result.bases.map((e) => (e.index, e.item['tag'])).toList(), [
        (2, 'direct'),
        (5, 'block'),
        (6, 'dns-out'),
      ]);
      expect(result.nodes.map((e) => (e.index, e.item['tag'])).toList(), [
        (1, 'hk-1'),
        (7, 'jp-1'),
      ]);
      expect(partitionOutbounds(null).nodes, isEmpty);
    });
  });

  group('KernelConfigDraft', () {
    Map<String, dynamic> sampleConfig() => <String, dynamic>{
      'log': {'level': 'info', 'timestamp': true, 'custom_log': 'keep'},
      'inbounds': [
        {
          'type': 'mixed',
          'tag': 'mixed-in',
          'listen': '127.0.0.1',
          'listen_port': 7890,
          'extra_in': 1,
        },
      ],
      'dns': {
        'servers': [
          {'tag': 'dns-remote', 'type': 'https', 'server': '1.1.1.1'},
          {'tag': 'dns-direct', 'type': 'udp', 'server': '223.5.5.5'},
        ],
        'rules': [
          {'clash_mode': 'direct', 'server': 'dns-direct'},
          {'domain_suffix': ['cn'], 'server': 'dns-direct'},
        ],
        'final': 'dns-remote',
        'custom_dns': 'keep',
      },
      'outbounds': [
        {'tag': 'proxy', 'type': 'selector', 'outbounds': ['node-1', 'direct']},
        {'tag': 'node-1', 'type': 'vless', 'server': '1.2.3.4'},
        {'tag': 'direct', 'type': 'direct'},
      ],
      'endpoints': [
        {'tag': 'wg-ep', 'type': 'wireguard'},
      ],
      'route': {
        'rule_set': [
          {
            'tag': 'geosite-cn',
            'type': 'remote',
            'url': 'https://example.com/cn.srs',
          },
        ],
        'rules': [
          {'action': 'sniff'},
          {'rule_set': ['geosite-cn'], 'outbound': 'direct'},
        ],
        'final': 'proxy',
        'default_domain_resolver': {
          'server': 'dns-direct',
          'strategy': 'prefer_ipv4',
        },
        'custom_route': 'keep',
      },
      'experimental': {
        'clash_api': {
          'external_controller': '127.0.0.1:19090',
          'external_ui': 'ui',
        },
        'cache_file': {'enabled': true, 'path': 'cache.db'},
        'custom_exp': true,
      },
      'ntp': {
        'enabled': true,
        'server': 'time.apple.com',
        'server_port': 123,
        'custom_ntp': 9,
      },
      'future_ext': [3, 2, 1],
    };

    test('constructor deep-copies inputs and tracks dirty/overrides/diffs', () {
      final source = sampleConfig();
      final baseline = sampleConfig();
      final draft = KernelConfigDraft(configMap: source, baselineMap: baseline);

      // Mutating external source does not affect draft
      (source['log'] as Map)['level'] = 'panic';
      expect(draft.isDirty, isFalse);
      expect(draft.hasOverrides, isFalse);
      expect(draft.outboundTags, ['proxy', 'node-1', 'direct', 'wg-ep']);
      expect(draft.dnsServerTags, ['dns-remote', 'dns-direct']);
      expect(draft.ruleSetTags, ['geosite-cn']);
      expect(draft.validate(), isEmpty);

      // Mutating returned configMap copy does not affect draft
      final copy = draft.configMap;
      (copy['log'] as Map)['level'] = 'error';
      expect((draft.configMap['log'] as Map)['level'], 'info');

      draft.updateLog(level: 'debug');
      expect(draft.isDirty, isTrue);
      expect(draft.hasOverrides, isTrue);
      expect(draft.computeOverridesPatch(), {'log': {'level': 'debug'}});
      expect(draft.diffSummaryFromInitial(), ['覆盖  log.level']);
      expect(draft.diffSummaryFromBaseline(), ['覆盖  log.level']);
      _expectPatchRoundTrip(baseline, draft.configMap);

      draft.resetToBaseline();
      expect(draft.isDirty, isFalse);
      expect(draft.hasOverrides, isFalse);
      expect(draft.diffSummaryFromBaseline(), isEmpty);
    });

    test('resetToBaseline is a no-op when baselineMap is null', () {
      final draft = KernelConfigDraft(configMap: sampleConfig());
      draft.updateLog(level: 'warn');
      expect(draft.hasOverrides, isFalse);
      expect(draft.computeOverridesPatch(), isEmpty);
      expect(draft.diffSummaryFromBaseline(), isEmpty);

      draft.resetToBaseline();
      expect((draft.configMap['log'] as Map)['level'], 'warn');
    });

    test('log, inbound, outbound, and top-level CRUD preserve unknown keys', () {
      final draft = KernelConfigDraft(
        configMap: sampleConfig(),
        baselineMap: sampleConfig(),
      );

      draft.updateLog(level: 'warn', disabled: true, output: 'a.log');
      expect(draft.configMap['log'], {
        'level': 'warn',
        'timestamp': true,
        'disabled': true,
        'output': 'a.log',
        'custom_log': 'keep',
      });
      draft.updateLog(output: '   ');
      expect((draft.configMap['log'] as Map).containsKey('output'), isFalse);

      draft.upsertInbound(null, {'type': 'tun', 'tag': 'tun-in'});
      expect((draft.configMap['inbounds'] as List).length, 2);
      draft.upsertInbound(0, {
        'type': 'mixed',
        'tag': 'mixed-in',
        'listen_port': 10808,
      });
      expect((draft.configMap['inbounds'] as List)[0]['listen_port'], 10808);
      draft.removeInbound(1);
      expect((draft.configMap['inbounds'] as List).length, 1);

      draft.upsertOutbound(null, {'tag': 'node-2', 'type': 'trojan'});
      expect(draft.outboundTags, ['proxy', 'node-1', 'direct', 'node-2', 'wg-ep']);
      draft.upsertOutbound(1, {'tag': 'node-1', 'type': 'vless', 'server': '9.9.9.9'});
      expect((draft.configMap['outbounds'] as List)[1]['server'], '9.9.9.9');
      draft.removeOutbound(3);
      expect(draft.outboundTags, ['proxy', 'node-1', 'direct', 'wg-ep']);

      draft.setTopLevelSection('custom_top', {'a': [1, 2]});
      expect(draft.configMap['custom_top'], {'a': [1, 2]});
      draft.setTopLevelSection('custom_top', null);
      expect(draft.configMap.containsKey('custom_top'), isFalse);
      draft.removeTopLevelSection('future_ext');
      expect(draft.configMap.containsKey('future_ext'), isFalse);

      _expectPatchRoundTrip(draft.baselineMap!, draft.configMap);
    });

    test('DNS CRUD handles v1.14 fakeip server entries without breaking others', () {
      final draft = KernelConfigDraft(configMap: sampleConfig());

      draft.updateDnsSettings(
        strategy: 'ipv4_only',
        independentCache: true,
        disableCache: false,
        disableExpire: false,
        reverseMapping: true,
        fakeIpEnabled: true,
        fakeIpInet4: '198.18.0.0/16',
        fakeIpInet6: 'fc00::/20',
      );
      final dns = draft.configMap['dns'] as Map<String, dynamic>;
      expect(dns['custom_dns'], 'keep');
      expect(dns.containsKey('fakeip'), isFalse);
      final servers = dns['servers'] as List<dynamic>;
      expect(servers.length, 3);
      expect(servers[0]['tag'], 'dns-remote');
      expect(servers[1]['tag'], 'dns-direct');
      expect(servers[2], {
        'type': 'fakeip',
        'tag': 'dns-fakeip',
        'inet4_range': '198.18.0.0/16',
        'inet6_range': 'fc00::/20',
      });

      // Updating range edits existing fakeip server in-place without duplicating
      draft.updateDnsSettings(fakeIpInet4: '198.19.0.0/16');
      expect(((draft.configMap['dns'] as Map)['servers'] as List).length, 3);
      expect(
        ((draft.configMap['dns'] as Map)['servers'] as List)[2]['inet4_range'],
        '198.19.0.0/16',
      );

      // Disabling removes only the fakeip server entry
      draft.updateDnsSettings(fakeIpEnabled: false);
      expect(draft.dnsServerTags, ['dns-remote', 'dns-direct']);

      // Server & rule CRUD + reorder
      draft.upsertDnsServer(null, {'tag': 'dns-local', 'type': 'local'});
      expect(draft.dnsServerTags, ['dns-remote', 'dns-direct', 'dns-local']);
      draft.removeDnsServer(2);
      expect(draft.dnsServerTags, ['dns-remote', 'dns-direct']);

      draft.upsertDnsRule(null, {'domain_suffix': ['org'], 'server': 'dns-remote'});
      draft.reorderDnsRule(2, 0);
      expect(
        ((draft.configMap['dns'] as Map)['rules'] as List).first['domain_suffix'],
        ['org'],
      );
      draft.removeDnsRule(0);
      expect(((draft.configMap['dns'] as Map)['rules'] as List).length, 2);
    });

    test('DNS settings preserve legacy dns.fakeip object with unknown keys', () {
      final legacy = <String, dynamic>{
        'dns': {
          'servers': [
            {'tag': 'dns-remote', 'address': 'https://1.1.1.1/dns-query'},
          ],
          'fakeip': {
            'enabled': true,
            'inet4_range': '198.18.0.0/15',
            'legacy_extra': 'keep',
          },
        },
      };
      final draft = KernelConfigDraft(configMap: legacy);

      draft.updateDnsSettings(
        fakeIpEnabled: false,
        fakeIpInet4: '198.18.0.0/16',
        fakeIpInet6: 'fc00::/18',
      );
      final dns = draft.configMap['dns'] as Map<String, dynamic>;
      expect((dns['servers'] as List).length, 1);
      expect(dns['fakeip'], {
        'enabled': false,
        'inet4_range': '198.18.0.0/16',
        'inet6_range': 'fc00::/18',
        'legacy_extra': 'keep',
      });
    });

    test('route, rule_set, experimental, and ntp CRUD preserve unknown keys', () {
      final draft = KernelConfigDraft(
        configMap: sampleConfig(),
        baselineMap: sampleConfig(),
      );

      draft.updateRouteSettings(
        finalOutbound: 'direct',
        autoDetectInterface: true,
        defaultDomainResolver: 'dns-remote',
        findProcess: true,
        overrideAndroidVpn: false,
        defaultInterface: 'eth0',
        defaultMark: 255,
      );
      final route = draft.configMap['route'] as Map<String, dynamic>;
      expect(route['custom_route'], 'keep');
      expect(route['final'], 'direct');
      expect(route['auto_detect_interface'], isTrue);
      expect(route['default_domain_resolver'], {
        'server': 'dns-remote',
        'strategy': 'prefer_ipv4',
      });
      expect(route['find_process'], isTrue);
      expect(route['override_android_vpn'], isFalse);
      expect(route['default_interface'], 'eth0');
      expect(route['default_mark'], 255);

      draft.updateRouteSettings(defaultMark: 0, defaultInterface: '');
      final routeAfter = draft.configMap['route'] as Map<String, dynamic>;
      expect(routeAfter.containsKey('default_mark'), isFalse);
      expect(routeAfter.containsKey('default_interface'), isFalse);

      draft.upsertRuleSet(null, {
        'tag': 'geoip-cn',
        'type': 'remote',
        'url': 'https://example.com/geoip.srs',
      });
      expect(draft.ruleSetTags, ['geosite-cn', 'geoip-cn']);
      draft.removeRuleSet(1);
      expect(draft.ruleSetTags, ['geosite-cn']);

      draft.upsertRouteRule(null, {'outbound': 'node-1'});
      draft.reorderRouteRule(0, 2);
      expect(
        ((draft.configMap['route'] as Map)['rules'] as List)[2]['action'],
        'sniff',
      );
      draft.removeRouteRule(2);
      expect(((draft.configMap['route'] as Map)['rules'] as List).length, 2);

      draft.updateExperimental(
        clashApiListen: '0.0.0.0:9090',
        clashApiSecret: 'secret',
        clashApiDefaultMode: 'global',
        clashApiExternalUi: 'metacubexd',
        cacheEnabled: true,
        cachePath: 'new.db',
        cacheStoreFakeIp: true,
        cacheStoreRdrc: false,
      );
      final exp = draft.configMap['experimental'] as Map<String, dynamic>;
      expect(exp['custom_exp'], isTrue);
      expect(exp['clash_api'], {
        'external_controller': '0.0.0.0:9090',
        'secret': 'secret',
        'default_mode': 'global',
        'external_ui': 'metacubexd',
      });
      expect(exp['cache_file'], {
        'enabled': true,
        'path': 'new.db',
        'store_fakeip': true,
        'store_rdrc': false,
      });

      draft.updateNtp(
        enabled: false,
        server: 'ntp.aliyun.com',
        serverPort: 1234,
        interval: '30m',
        detour: 'direct',
        domainResolver: 'dns-direct',
      );
      expect(draft.configMap['ntp'], {
        'enabled': false,
        'server': 'ntp.aliyun.com',
        'server_port': 1234,
        'interval': '30m',
        'detour': 'direct',
        'domain_resolver': 'dns-direct',
        'custom_ntp': 9,
      });

      expect(draft.validate(), isEmpty);
      _expectPatchRoundTrip(draft.baselineMap!, draft.configMap);
    });

    test('validation detects broken references and replaceFromJson guards errors', () {
      final draft = KernelConfigDraft(configMap: sampleConfig());
      draft.updateRouteSettings(finalOutbound: 'missing-outbound');
      final issues = draft.validate();
      expect(issues, isNotEmpty);
      expect(issues.join(' '), contains('missing-outbound'));

      final beforeReplace = draft.formattedJson;
      expect(() => draft.replaceFromJson('not json'), throwsFormatException);
      expect(() => draft.replaceFromJson('[1, 2, 3]'), throwsFormatException);
      expect(draft.formattedJson, beforeReplace);

      draft.replaceFromJson('{"log":{"level":"error"}}');
      expect(draft.configMap, {
        'log': {'level': 'error'},
      });
      expect(draft.isDirty, isTrue);
    });
  });
}
