import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/config/route_editor.dart';

Map<String, dynamic> _sampleConfig() => <String, dynamic>{
      'outbounds': <dynamic>[
        <String, dynamic>{
          'type': 'selector',
          'tag': 'proxy',
          'outbounds': <String>['hk', 'us'],
          'default': 'hk',
          'interrupt_exist_connections': false,
        },
        <String, dynamic>{
          'type': 'urltest',
          'tag': 'auto',
          'outbounds': <String>['hk', 'us'],
        },
        <String, dynamic>{'type': 'shadowsocks', 'tag': 'hk'},
        <String, dynamic>{'type': 'shadowsocks', 'tag': 'us'},
        <String, dynamic>{'type': 'direct', 'tag': 'direct'},
        <String, dynamic>{'type': 'block', 'tag': 'block'},
      ],
      'route': <String, dynamic>{
        'rules': <dynamic>[
          <String, dynamic>{'action': 'sniff'},
          <String, dynamic>{'ip_is_private': true, 'outbound': 'direct'},
          <String, dynamic>{'domain_suffix': <String>['cn'], 'outbound': 'direct'},
        ],
        'final': 'proxy',
      },
    };

void main() {
  group('read', () {
    test('readRules returns route rules', () {
      final rules = readRules(_sampleConfig());
      expect(rules.length, 3);
      expect(rules[1]['ip_is_private'], true);
    });

    test('outboundTags lists all outbound tags in order', () {
      final tags = outboundTags(_sampleConfig());
      expect(tags, <String>['proxy', 'auto', 'hk', 'us', 'direct', 'block']);
    });

    test('readStrategyGroups finds selector and urltest only', () {
      final groups = readStrategyGroups(_sampleConfig());
      expect(groups.length, 2);
      expect(groups[0].tag, 'proxy');
      expect(groups[0].type, 'selector');
      expect(groups[0].members, <String>['hk', 'us']);
      expect(groups[1].tag, 'auto');
      expect(groups[1].type, 'urltest');
    });

    test('ruleMatchConditions strips outbound and action keys', () {
      final conditions = ruleMatchConditions(
        <String, dynamic>{'domain_suffix': <String>['cn'], 'outbound': 'direct'},
      );
      expect(conditions.containsKey('outbound'), false);
      expect(conditions['domain_suffix'], <String>['cn']);
    });
  });

  group('addRule / updateRule / removeRule', () {
    test('addRule appends rule and leaves original untouched', () {
      final config = _sampleConfig();
      final next = addRule(
        config,
        <String, dynamic>{'port': 443, 'outbound': 'proxy'},
      );
      expect(readRules(next).length, 4);
      expect(readRules(config).length, 3); // 原配置未被修改
      expect(readRules(next).last['port'], 443);
    });

    test('addRule creates route block when missing', () {
      final next = addRule(
        <String, dynamic>{'outbounds': <dynamic>[]},
        <String, dynamic>{'domain': 'x.com', 'outbound': 'proxy'},
      );
      expect(readRules(next).length, 1);
    });

    test('updateRule replaces at index', () {
      final next = updateRule(
        _sampleConfig(),
        1,
        <String, dynamic>{'port': 8080, 'outbound': 'block'},
      );
      final rules = readRules(next);
      expect(rules[1]['port'], 8080);
      expect(rules[1]['ip_is_private'], isNull);
    });

    test('removeRule deletes at index', () {
      final next = removeRule(_sampleConfig(), 2);
      final rules = readRules(next);
      expect(rules.length, 2);
      expect(rules.last['ip_is_private'], true);
    });

    test('removeRule throws on out-of-range index', () {
      expect(() => removeRule(_sampleConfig(), 99), throwsRangeError);
    });
  });

  group('move', () {
    test('moveRuleUp swaps with previous', () {
      final next = moveRuleUp(_sampleConfig(), 2);
      final rules = readRules(next);
      expect(rules[1]['domain_suffix'], <String>['cn']);
      expect(rules[2]['ip_is_private'], true);
    });

    test('moveRuleDown swaps with next', () {
      final next = moveRuleDown(_sampleConfig(), 1);
      final rules = readRules(next);
      expect(rules[1]['domain_suffix'], <String>['cn']);
      expect(rules[2]['ip_is_private'], true);
    });

    test('moveRuleUp at index 0 is a no-op', () {
      final next = moveRuleUp(_sampleConfig(), 0);
      final rules = readRules(next);
      expect(rules[0]['action'], 'sniff');
      expect(rules.length, 3);
    });

    test('moveRuleDown at last index is a no-op', () {
      final next = moveRuleDown(_sampleConfig(), 2);
      final rules = readRules(next);
      expect(rules[2]['domain_suffix'], <String>['cn']);
    });
  });

  group('strategy groups', () {
    test('addStrategyGroup inserts at head', () {
      final next = addStrategyGroup(
        _sampleConfig(),
        tag: 'streaming',
        type: 'selector',
        members: <String>['hk', 'us'],
      );
      final groups = readStrategyGroups(next);
      expect(groups.length, 3);
      expect(groups.first.tag, 'streaming');
      expect(groups.first.type, 'selector');
      expect(groups.first.members, <String>['hk', 'us']);
    });

    test('addStrategyGroup rejects duplicate tag', () {
      expect(
        () => addStrategyGroup(
          _sampleConfig(),
          tag: 'proxy',
          type: 'selector',
        ),
        throwsArgumentError,
      );
    });

    test('updateStrategyGroup renames tag and updates references', () {
      final next = updateStrategyGroup(
        _sampleConfig(),
        0,
        tag: 'main',
        type: 'selector',
        members: <String>['hk'],
      );
      // 路由规则中 outbound 引用 proxy 应同步为 main，route.final 亦更新。
      final rules = readRules(next);
      expect(rules.every((r) => r['outbound'] != 'proxy'), true);
      expect((next['route'] as Map)['final'], 'main');
      final groups = readStrategyGroups(next);
      expect(groups.first.tag, 'main');
      expect(groups.first.members, <String>['hk']);
    });

    test('removeStrategyGroup removes at index', () {
      final next = removeStrategyGroup(_sampleConfig(), 1); // auto
      final groups = readStrategyGroups(next);
      expect(groups.length, 1);
      expect(groups.first.tag, 'proxy');
    });
  });

  group('encode', () {
    test('encodeConfig keeps indent 2 and valid json', () {
      final encoded = encodeConfig(_sampleConfig());
      expect(encoded.contains('\n  "outbounds"'), true);
      final decoded = jsonDecode(encoded) as Map<String, dynamic>;
      expect(readRules(decoded).length, 3);
    });
  });

  group('reorderRouteRule / duplicateRule / route.final', () {
    test('reorderRouteRule moves item to 0-based destination index', () {
      final next = reorderRouteRule(_sampleConfig(), 0, 2);
      final rules = readRules(next);
      expect(rules[0]['ip_is_private'], true);
      expect(rules[1]['domain_suffix'], <String>['cn']);
      expect(rules[2]['action'], 'sniff');
    });

    test('reorderRouteRule moves item upwards and clamps out-of-range target', () {
      final up = reorderRouteRule(_sampleConfig(), 2, 0);
      expect(readRules(up)[0]['domain_suffix'], <String>['cn']);
      final clamped = reorderRouteRule(_sampleConfig(), 0, 99);
      expect(readRules(clamped).last['action'], 'sniff');
    });

    test('duplicateRule inserts deep copy at index + 1', () {
      final config = _sampleConfig();
      final next = duplicateRule(config, 2);
      final rules = readRules(next);
      expect(rules.length, 4);
      expect(rules[2], equals(rules[3]));
      (rules[3]['domain_suffix'] as List).add('org');
      expect(rules[2]['domain_suffix'], <String>['cn']);
    });

    test('readRouteFinal and updateRouteFinal update or remove route.final', () {
      final config = _sampleConfig();
      expect(readRouteFinal(config), 'proxy');
      final updated = updateRouteFinal(config, 'direct');
      expect(readRouteFinal(updated), 'direct');
      expect(readRouteFinal(config), 'proxy');
      final cleared = updateRouteFinal(updated, '');
      expect(readRouteFinal(cleared), '');
      expect((cleared['route'] as Map).containsKey('final'), isFalse);
    });
  });

  group('DNS helpers', () {
    Map<String, dynamic> dnsConfig() => <String, dynamic>{
      ..._sampleConfig(),
      'dns': <String, dynamic>{
        'servers': <dynamic>[
          <String, dynamic>{'tag': 'dns-remote', 'type': 'https'},
          <String, dynamic>{'tag': 'dns-direct', 'type': 'udp'},
        ],
        'rules': <dynamic>[
          <String, dynamic>{'domain_suffix': <String>['cn'], 'server': 'dns-direct'},
          <String, dynamic>{'clash_mode': 'global', 'server': 'dns-remote'},
        ],
        'final': 'dns-remote',
      },
    };

    test('readDnsServers, readDnsRules, readDnsFinal, updateDnsFinal', () {
      final config = dnsConfig();
      expect(readDnsServers(config), <String>['dns-remote', 'dns-direct']);
      expect(readDnsRules(config).length, 2);
      expect(readDnsFinal(config), 'dns-remote');

      final updated = updateDnsFinal(config, 'dns-direct');
      expect(readDnsFinal(updated), 'dns-direct');
      expect(readDnsFinal(config), 'dns-remote');

      final cleared = updateDnsFinal(updated, '');
      expect(readDnsFinal(cleared), '');
      expect((cleared['dns'] as Map).containsKey('final'), isFalse);
    });

    test('addDnsRule, updateDnsRule, removeDnsRule, duplicateDnsRule', () {
      final added = addDnsRule(
        dnsConfig(),
        <String, dynamic>{'domain': 'ads.example', 'action': 'reject'},
      );
      expect(readDnsRules(added).length, 3);
      expect(readDnsRules(added).last['action'], 'reject');

      final updated = updateDnsRule(
        added,
        2,
        <String, dynamic>{'domain': 'a.example', 'server': 'dns-direct'},
      );
      expect(readDnsRules(updated)[2]['server'], 'dns-direct');

      final duped = duplicateDnsRule(updated, 0);
      expect(readDnsRules(duped).length, 4);
      expect(readDnsRules(duped)[1]['domain_suffix'], <String>['cn']);

      final removed = removeDnsRule(duped, 1);
      expect(readDnsRules(removed).length, 3);
    });

    test('reorderDnsRule, moveDnsRuleUp, moveDnsRuleDown', () {
      final up = moveDnsRuleUp(dnsConfig(), 1);
      expect(readDnsRules(up)[0]['clash_mode'], 'global');

      final down = moveDnsRuleDown(up, 0);
      expect(readDnsRules(down)[0]['domain_suffix'], <String>['cn']);

      final reordered = reorderDnsRule(dnsConfig(), 0, 1);
      expect(readDnsRules(reordered)[1]['domain_suffix'], <String>['cn']);
    });
  });

  group('summarizeDraftConfig', () {
    test('summarizes valid TUN + TProxy router-friendly config', () {
      final raw = jsonEncode(<String, dynamic>{
        ..._sampleConfig(),
        'inbounds': <dynamic>[
          <String, dynamic>{'type': 'tun', 'tag': 'tun-in'},
          <String, dynamic>{'type': 'tproxy', 'tag': 'tproxy-in'},
          <String, dynamic>{'type': 'mixed', 'tag': 'mixed-in'},
        ],
        'dns': <String, dynamic>{
          'rules': <dynamic>[
            <String, dynamic>{'domain_suffix': 'cn', 'server': 'dns-direct'},
          ],
          'final': 'dns-remote',
        },
        'experimental': <String, dynamic>{
          'clash_api': <String, dynamic>{
            'external_controller': '0.0.0.0:9090',
          },
        },
      });
      final summary = summarizeDraftConfig(raw);
      expect(summary.valid, isTrue);
      expect(summary.nodeCount, 2);
      expect(summary.groupCount, 2);
      expect(summary.routeRuleCount, 3);
      expect(summary.dnsRuleCount, 1);
      expect(summary.inboundTypes, <String>['tun', 'tproxy', 'mixed']);
      expect(summary.hasTun, isTrue);
      expect(summary.hasTProxy, isTrue);
      expect(summary.hasMixed, isTrue);
      expect(summary.clashApiAddress, '0.0.0.0:9090');
      expect(summary.routeFinal, 'proxy');
      expect(summary.dnsFinal, 'dns-remote');
      expect(summary.routerFriendly, isTrue);
      expect(summary.routerHint, isEmpty);
    });

    test('marks Mixed-only config as non-router-friendly with Chinese hint', () {
      final raw = jsonEncode(<String, dynamic>{
        ..._sampleConfig(),
        'inbounds': <dynamic>[
          <String, dynamic>{'type': 'mixed', 'tag': 'mixed-in'},
        ],
      });
      final summary = summarizeDraftConfig(raw);
      expect(summary.valid, isTrue);
      expect(summary.hasMixed, isTrue);
      expect(summary.hasTun, isFalse);
      expect(summary.hasTProxy, isFalse);
      expect(summary.routerFriendly, isFalse);
      expect(summary.routerHint, contains('TUN'));
    });

    test('returns invalid summary on empty or broken JSON', () {
      expect(summarizeDraftConfig('').valid, isFalse);
      expect(summarizeDraftConfig('{not json').valid, isFalse);
      expect(summarizeDraftConfig('[1, 2, 3]').valid, isFalse);
    });
  });
}
