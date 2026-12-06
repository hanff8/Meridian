import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/dns_route_builder.dart';
import 'package:meridian/core/config/dynamic_rule_parser.dart';

void main() {
  group('parseDynamicRuleLine 基础类型', () {
    test('DOMAIN / DOMAIN-SUFFIX / DOMAIN-KEYWORD / DOMAIN-REGEX', () {
      final domain = parseDynamicRuleLine('DOMAIN,api.example.com,PROXY');
      expect(domain.domains, ['api.example.com']);
      expect(domain.outbound, 'proxy');
      expect(domain.effectiveAction, RouteRuleAction.route);
      expect(domain.id, startsWith('dyn-'));

      final suffix = parseDynamicRuleLine('DOMAIN-SUFFIX,.openai.com,DIRECT');
      expect(suffix.domainSuffixes, ['openai.com'], reason: '去掉前导点');

      final keyword = parseDynamicRuleLine('DOMAIN-KEYWORD,openai,PROXY');
      expect(keyword.domainKeywords, ['openai']);

      // 正则里的逗号不能被当成字段分隔符。
      final regex = parseDynamicRuleLine(r'DOMAIN-REGEX,^a{1,3}\.example\.com$,REJECT');
      expect(regex.domainRegexes, [r'^a{1,3}\.example\.com$']);
      expect(regex.effectiveAction, RouteRuleAction.reject);
    });

    test('IP-CIDR 自动补前缀并剥离 no-resolve', () {
      final v4 = parseDynamicRuleLine('IP-CIDR,1.2.3.4,DIRECT');
      expect(v4.ipCidrs, ['1.2.3.4/32']);

      final cidr = parseDynamicRuleLine(
        'IP-CIDR,192.168.0.0/16,DIRECT,no-resolve',
      );
      expect(cidr.ipCidrs, ['192.168.0.0/16']);

      final v6 = parseDynamicRuleLine('IP-CIDR,2001:db8::1,DIRECT');
      expect(v6.ipCidrs, ['2001:db8::1/128']);

      final v6Explicit = parseDynamicRuleLine('IP-CIDR6,2001:db8::/32,PROXY');
      expect(v6Explicit.ipCidrs, ['2001:db8::/32']);

      final src = parseDynamicRuleLine('SRC-IP-CIDR,10.0.0.0/8,DIRECT');
      expect(src.sourceIpCidrs, ['10.0.0.0/8']);
    });

    test('IP-CIDR6 拒绝 IPv4', () {
      expect(
        () => parseDynamicRuleLine('IP-CIDR6,1.2.3.4,PROXY'),
        throwsA(isA<DynamicRuleParseException>()),
      );
    });

    test('DST-PORT / SRC-PORT 支持单端口、多端口与端口段', () {
      final single = parseDynamicRuleLine('DST-PORT,443,PROXY');
      expect(single.ports, [443]);
      expect(single.portRanges, isEmpty);

      final range = parseDynamicRuleLine('DST-PORT,8000-8100,PROXY');
      expect(range.portRanges, ['8000:8100']);

      final multi = parseDynamicRuleLine('DEST-PORT,80,443,PROXY');
      expect(multi.ports, [80, 443], reason: 'DEST-PORT 是 DST-PORT 的别名');

      final src = parseDynamicRuleLine('SRC-PORT,1000-2000,DIRECT');
      expect(src.sourcePortRanges, ['1000:2000']);
    });

    test('进程、包名与协议类型', () {
      expect(
        parseDynamicRuleLine('PROCESS-NAME,chrome.exe,PROXY').processName,
        'chrome.exe',
      );
      expect(
        parseDynamicRuleLine(r'PROCESS-PATH,C:\App\a.exe,DIRECT').processPath,
        r'C:\App\a.exe',
      );
      expect(
        parseDynamicRuleLine('PACKAGE-NAME,com.example.app,DIRECT').packageName,
        'com.example.app',
      );
      expect(
        parseDynamicRuleLine('PROTOCOL,TLS,PROXY').protocols,
        ['tls'],
        reason: 'sing-box 协议名小写',
      );
      expect(
        parseDynamicRuleLine('NETWORK,UDP,DIRECT').networks,
        ['udp'],
      );
      expect(
        parseDynamicRuleLine('RULE-SET,geosite-cn,DIRECT').ruleSets,
        ['geosite-cn'],
      );
    });
  });

  group('策略映射', () {
    test('PROXY 使用传入的真实代理 tag', () {
      final rule = parseDynamicRuleLine(
        'DOMAIN-SUFFIX,openai.com,PROXY',
        proxyTag: 'connect',
      );
      expect(rule.outbound, 'connect');
    });

    test('DIRECT / REJECT / REJECT-DROP / 自定义策略组', () {
      expect(
        parseDynamicRuleLine('DOMAIN,a.com,DIRECT').outbound,
        'direct',
      );

      final reject = parseDynamicRuleLine('DOMAIN,a.com,REJECT');
      expect(reject.effectiveAction, RouteRuleAction.reject);
      expect(reject.outbound, isNull);

      final drop = parseDynamicRuleLine('DOMAIN,a.com,REJECT-DROP');
      expect(drop.effectiveAction, RouteRuleAction.reject);
      expect(drop.rejectMethod, 'drop');

      final group = parseDynamicRuleLine('DOMAIN,a.com,app-ai');
      expect(group.effectiveAction, RouteRuleAction.route);
      expect(group.outbound, 'app-ai');
    });
  });

  group('解析错误', () {
    test('未知类型 / 缺值 / 缺策略', () {
      expect(
        () => parseDynamicRuleLine('GEOIP,CN,PROXY'),
        throwsA(isA<DynamicRuleParseException>()),
      );
      expect(
        () => parseDynamicRuleLine('DOMAIN,,PROXY'),
        throwsA(isA<DynamicRuleParseException>()),
      );
      expect(
        () => parseDynamicRuleLine('DOMAIN,example.com'),
        throwsA(isA<DynamicRuleParseException>()),
      );
    });

    test('非法 CIDR 与端口', () {
      expect(
        () => parseDynamicRuleLine('IP-CIDR,999.1.1.1/32,PROXY'),
        throwsA(isA<DynamicRuleParseException>()),
      );
      expect(
        () => parseDynamicRuleLine('IP-CIDR,1.2.3.4/99,PROXY'),
        throwsA(isA<DynamicRuleParseException>()),
      );
      expect(
        () => parseDynamicRuleLine('DST-PORT,70000,PROXY'),
        throwsA(isA<DynamicRuleParseException>()),
      );
      expect(
        () => parseDynamicRuleLine('DST-PORT,9000-8000,PROXY'),
        throwsA(isA<DynamicRuleParseException>()),
      );
    });
  });

  group('parseDynamicRulesText 批量解析', () {
    test('忽略空行与注释，逐行收集错误', () {
      final text = <String>[
        '# Loon 风格规则', // 1
        'DOMAIN-SUFFIX,openai.com,PROXY', // 2
        '// 注释', // 3
        '; 也是注释', // 4
        '', // 5
        'DOMAIN,example.com,DIRECT', // 6
        'IP-CIDR,192.168.0.0/16,DIRECT,no-resolve', // 7
        'BAD-TYPE,foo,PROXY', // 8
        'DST-PORT,99999,DIRECT', // 9
        'PROCESS-NAME,steam.exe,DIRECT', // 10
      ].join('\n');
      final result = parseDynamicRulesText(text);
      expect(result.rules.length, 4);
      expect(result.errors.length, 2);
      // 行号按原始文本计算（1 起始）。
      expect(result.errors[0].lineNumber, 8);
      expect(result.errors[0].message, contains('不支持'));
      expect(result.errors[1].lineNumber, 9);
      expect(result.errors[1].message, contains('端口'));
      // 每行规则 id 唯一。
      expect(result.rules.map((r) => r.id).toSet().length, 4);
    });

    test('批量解析也使用传入的代理 tag', () {
      final result = parseDynamicRulesText(
        'DOMAIN,a.com,PROXY\nDOMAIN,b.com,PROXY',
        proxyTag: '我的节点',
      );
      expect(result.rules.map((r) => r.outbound), ['我的节点', '我的节点']);
    });
  });

  group('formatRouteRuleAsLoonSurge', () {
    test('常见类型生成简洁预览行', () {
      expect(
        formatRouteRuleAsLoonSurge(
          buildDynamicRouteRule(
            type: 'DOMAIN-SUFFIX',
            value: 'openai.com',
            policy: 'PROXY',
          ),
        ),
        'DOMAIN-SUFFIX,openai.com,PROXY',
      );
      expect(
        formatRouteRuleAsLoonSurge(
          buildDynamicRouteRule(
            type: 'IP-CIDR',
            value: '1.2.3.4',
            policy: 'DIRECT',
          ),
        ),
        'IP-CIDR,1.2.3.4/32,DIRECT',
      );
      expect(
        formatRouteRuleAsLoonSurge(
          buildDynamicRouteRule(
            type: 'DST-PORT',
            value: '8000-8100',
            policy: 'PROXY',
          ),
        ),
        'DST-PORT,8000-8100,PROXY',
      );
      expect(
        formatRouteRuleAsLoonSurge(
          buildDynamicRouteRule(
            type: 'PROCESS-NAME',
            value: 'chrome.exe',
            policy: 'REJECT-DROP',
          ),
        ),
        'PROCESS-NAME,chrome.exe,REJECT-DROP',
      );
      expect(
        formatRouteRuleAsLoonSurge(
          buildDynamicRouteRule(
            type: 'DOMAIN',
            value: 'a.com',
            policy: 'app-ai',
          ),
        ),
        'DOMAIN,a.com,app-ai',
      );
    });

    test('PROXY 在导入配置里显示为 PROXY 而不是真实 tag', () {
      final rule = buildDynamicRouteRule(
        type: 'DOMAIN',
        value: 'a.com',
        policy: 'PROXY',
        proxyTag: 'connect',
      );
      expect(formatRouteRuleAsLoonSurge(rule, proxyTag: 'connect'),
          'DOMAIN,a.com,PROXY');
    });
  });

  group('suggestDynamicRuleCandidates', () {
    test('域名按「父后缀 → 精确域名 → 端口」排序', () {
      final suggestions = suggestDynamicRuleCandidates(
        destination: 'api.chat.openai.com:443',
      );
      expect(suggestions.map((s) => '${s.type.label}:${s.value}'), [
        'DOMAIN-SUFFIX:openai.com',
        'DOMAIN:api.chat.openai.com',
        'DST-PORT:443',
      ]);
    });

    test('两级公共后缀保留三段', () {
      final suggestions = suggestDynamicRuleCandidates(
        destination: 'www.bbc.co.uk',
      );
      expect(suggestions.first.type, DynamicRuleType.domainSuffix);
      expect(suggestions.first.value, 'bbc.co.uk');
    });

    test('IPv4 / IPv6 目标给出 IP-CIDR 候选', () {
      final v4 = suggestDynamicRuleCandidates(destination: '1.2.3.4:8080');
      expect(v4.first.type, DynamicRuleType.ipCidr);
      expect(v4.first.value, '1.2.3.4/32');
      expect(v4.last.value, '8080');

      final v6 = suggestDynamicRuleCandidates(
        destination: '[2001:db8::1]:443',
      );
      expect(v6.first.type, DynamicRuleType.ipCidr6);
      expect(v6.first.value, '2001:db8::1/128');
    });

    test('进程名作为独立候选', () {
      final suggestions = suggestDynamicRuleCandidates(
        destination: 'example.com',
        processName: 'chrome.exe',
      );
      expect(suggestions.last.type, DynamicRuleType.processName);
      expect(suggestions.last.value, 'chrome.exe');
    });

    test('空目标不产生域名候选', () {
      expect(
        suggestDynamicRuleCandidates(destination: '', processName: ''),
        isEmpty,
      );
    });
  });

  group('dynamicRuleMatchKey', () {
    test('同匹配条件不同目标视为同一条规则', () {
      final a = parseDynamicRuleLine('DOMAIN-SUFFIX,openai.com,PROXY');
      final b = parseDynamicRuleLine('DOMAIN-SUFFIX,openai.com,DIRECT');
      expect(dynamicRuleMatchKey(a), dynamicRuleMatchKey(b));
    });

    test('不同匹配条件不相等', () {
      final a = parseDynamicRuleLine('DOMAIN-SUFFIX,openai.com,PROXY');
      final b = parseDynamicRuleLine('DOMAIN,openai.com,PROXY');
      expect(dynamicRuleMatchKey(a), isNot(dynamicRuleMatchKey(b)));
    });
  });
}
