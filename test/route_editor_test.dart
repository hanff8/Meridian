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
}
