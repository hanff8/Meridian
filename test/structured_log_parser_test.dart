import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/util/structured_log_parser.dart';

CoreLogEntry _e(
  String message, {
  String level = 'info',
  String source = 'sing-box',
}) => CoreLogEntry(
  sequence: 1,
  timestamp: DateTime(2026, 12, 26),
  level: level,
  message: message,
  source: source,
);

StructuredCoreLog _p(String message, {String level = 'info'}) =>
    StructuredLogParser.parse(_e(message, level: level));

void main() {
  group('StructuredLogParser', () {
    test('inbound mixed with context id and ms elapsed', () {
      final l = _p(
        '[123456789 12ms] inbound/mixed[mixed-in]: inbound connection from 127.0.0.1:54321',
      );
      expect(l.contextId, '123456789');
      expect(l.elapsed, '12ms');
      expect(l.module, 'inbound');
      expect(l.protocol, 'mixed');
      expect(l.moduleDisplay, 'inbound/mixed');
      expect(l.tag, 'mixed-in');
      expect(l.action, 'inbound_conn');
      expect(l.target, '127.0.0.1:54321');
      expect(l.body, 'inbound connection from 127.0.0.1:54321');
      expect(l.isStructured, isTrue);
    });

    test('inbound tun packet connection without context', () {
      final l = _p(
        'inbound/tun[tun-in]: inbound packet connection to 1.1.1.1:443',
      );
      expect(l.contextId, isNull);
      expect(l.module, 'inbound');
      expect(l.protocol, 'tun');
      expect(l.tag, 'tun-in');
      expect(l.action, 'inbound_conn');
      expect(l.target, '1.1.1.1:443');
    });

    test('outbound with emoji and spaces in tag, seconds elapsed', () {
      final l = _p(
        '[abcd1234 1.2s] outbound/vless[🇭🇰 香港 01]: outbound connection to api.github.com:443',
      );
      expect(l.contextId, 'abcd1234');
      expect(l.elapsed, '1.2s');
      expect(l.module, 'outbound');
      expect(l.protocol, 'vless');
      expect(l.tag, '🇭🇰 香港 01');
      expect(l.action, 'outbound_conn');
      expect(l.target, 'api.github.com:443');
    });

    test('outbound tag with pipe and microsecond elapsed', () {
      final l = _p(
        '[123456 350µs] outbound/vless[🇭🇰 香港 01 | 0.1倍]: outbound connection to example.com:443',
      );
      expect(l.elapsed, '350µs');
      expect(l.tag, '🇭🇰 香港 01 | 0.1倍');
      expect(l.target, 'example.com:443');
    });

    test('timestamp and level prefixes are stripped', () {
      final a = _p(
        'INFO[0001] [42 5ms] router: match[12] domain_suffix=github.com => proxy',
      );
      expect(a.contextId, '42');
      expect(a.module, 'router');
      expect(a.action, 'route_match');
      expect(a.body, 'match[12] domain_suffix=github.com => proxy');

      final b = _p(
        '2026-12-26 12:30:01 ERROR dns: lookup failed for bad.example: NXDOMAIN',
      );
      expect(b.module, 'dns');
      expect(b.action, 'dns_error');
      expect(b.target, 'bad.example');
      expect(b.body, startsWith('lookup failed'));

      final c = _p(
        '+0800 2026-12-26 12:30:01 INFO outbound/direct[direct]: outbound connection to a.com:80',
      );
      expect(c.protocol, 'direct');
      expect(c.tag, 'direct');
      expect(c.target, 'a.com:80');
    });

    test('router match extracts rule and route target', () {
      final l = _p('router: match[12] domain_suffix=github.com => proxy');
      expect(l.module, 'router');
      expect(l.action, 'route_match');
      expect(l.ruleMatch, 'domain_suffix=github.com');
      expect(l.routeTarget, 'proxy');
      expect(l.target, isNull);
    });

    test('route alias normalises to router; compound rule and hijack-dns', () {
      final l = _p('route: match[0] protocol=dns => hijack-dns');
      expect(l.module, 'router');
      expect(l.routeTarget, 'hijack-dns');
      expect(l.ruleMatch, 'protocol=dns');
      final r = _p(
        'router: match[5] ip_cidr=1.2.3.0/24 inbound=tun-in => reject',
      );
      expect(r.ruleMatch, 'ip_cidr=1.2.3.0/24 inbound=tun-in');
      expect(r.routeTarget, 'reject');
    });

    test('router process path keeps Windows path intact', () {
      final l = _p(
        r'router: found process path: C:\Program Files\Chrome\chrome.exe',
      );
      expect(l.module, 'router');
      expect(l.action, 'process');
      expect(l.target, r'C:\Program Files\Chrome\chrome.exe');
    });

    test('dns lookup domain', () {
      final l = _p('dns: lookup domain api.github.com');
      expect(l.module, 'dns');
      expect(l.action, 'dns_lookup');
      expect(l.target, 'api.github.com');
    });

    test('dns match', () {
      final l = _p('dns: match[3] rule_set=geosite-cn => route(dns-direct)');
      expect(l.action, 'dns_match');
      expect(l.ruleMatch, 'rule_set=geosite-cn');
      expect(l.routeTarget, 'route(dns-direct)');
    });

    test('dns exchanged / succeed / failed / cached', () {
      final ex = _p('dns: exchanged api.github.com. IN A 140.82.114.6');
      expect(ex.action, 'dns_exchange');
      expect(ex.target, 'api.github.com');

      final ok = _p('dns: lookup succeed for api.github.com: 140.82.114.6');
      expect(ok.action, 'dns_lookup');
      expect(ok.target, 'api.github.com');

      final bad = _p('dns: lookup failed for bad.example: NXDOMAIN');
      expect(bad.action, 'dns_error');
      expect(bad.target, 'bad.example');

      final cache = _p('dns: cached example.com IN A 1.2.3.4');
      expect(cache.action, 'dns_cache');
      expect(cache.target, 'example.com');
      expect(_p('dns: optimistic x.com. IN A 1.1.1.1').action, 'dns_cache');
      expect(_p('dns: refreshed x.com. IN A 1.1.1.1').action, 'dns_cache');
      expect(_p('dns: rejected x.com. IN AAAA').action, 'dns_error');
    });

    test('clash-api listening', () {
      final l = _p('clash-api: restful api listening at 127.0.0.1:19090');
      expect(l.module, 'clash-api');
      expect(l.action, 'lifecycle');
      expect(l.target, '127.0.0.1:19090');
    });

    test('dial error', () {
      final l = _p(
        'outbound/vless[hk]: dial tcp 1.2.3.4:443: i/o timeout',
        level: 'error',
      );
      expect(l.module, 'outbound');
      expect(l.action, 'dial_error');
      expect(l.target, '1.2.3.4:443');
    });

    test('lifecycle line has no structure but action', () {
      final l = _p('sing-box started (0.08s)');
      expect(l.action, 'lifecycle');
      expect(l.isStructured, isFalse);
      expect(l.body, 'sing-box started (0.08s)');
    });

    test('plain unstructured lines keep body identical to message', () {
      for (final m in [
        'debug-line-01',
        'e-core',
        'late-fatal-shown',
        '  padded line  ',
        'error: timeout',
        'http://example.com/path',
        r'C:\foo\bar',
        'ERROR something went wrong',
        'foo/bar baz: not a module',
      ]) {
        final l = _p(m);
        expect(l.isStructured, isFalse, reason: m);
        expect(l.module, isNull, reason: m);
        expect(l.body, m.trim(), reason: m);
      }
    });

    test('unknown bare word before colon is not a module', () {
      final l = _p('error: dns: lookup failed');
      expect(l.module, isNull);
    });

    test('displayFields ordered Chinese labels, empty skipped', () {
      final l = _p('[1 2ms] router: match[1] domain=a.com => direct');
      final keys = l.displayFields.keys.toList();
      expect(keys, ['上下文 ID', '耗时', '模块', '动作', '命中规则', '路由去向', '来源', '原始消息']);
      expect(l.displayFields['路由去向'], 'direct');
      expect(_p('plain').displayFields.keys, ['来源', '原始消息']);
    });

    test('searchableLower is lowercase and includes parsed fields', () {
      final l = _p(
        'outbound/VLESS[HK-01]: outbound connection to Example.COM:443',
      );
      expect(l.searchableLower, contains('example.com:443'));
      expect(l.searchableLower, contains('hk-01'));
      expect(l.searchableLower, contains('vless'));
      expect(l.searchableLower, contains('outbound_conn'));
      expect(l.searchableLower, equals(l.searchableLower.toLowerCase()));
    });
  });

  group('StructuredLogQuery', () {
    final inbound = _p(
      '[111 3ms] inbound/mixed[mixed-in]: inbound connection from 127.0.0.1:5000',
    );
    final outbound = _p(
      '[abcd1234 1.2s] outbound/vless[🇭🇰 香港 01 | 0.1倍]: outbound connection to api.github.com:443',
    );
    final route = _p('router: match[12] domain_suffix=github.com => proxy');
    final plain = _p('debug-line-01');
    final err = StructuredLogParser.parse(
      _e('dns: lookup failed for bad.example: NXDOMAIN', level: 'error'),
    );

    test('empty query', () {
      expect(StructuredLogQuery.parse('').isEmpty, isTrue);
      expect(StructuredLogQuery.parse('   ').isEmpty, isTrue);
      expect(StructuredLogQuery.parse('tag:').isEmpty, isTrue);
      expect(StructuredLogQuery.parse('').matches(plain), isTrue);
      expect(StructuredLogQuery.parse('x').isEmpty, isFalse);
    });

    test('module prefix matches module and module/protocol', () {
      for (final p in ['module:', 'mod:', 'm:', 'MODULE:']) {
        expect(
          StructuredLogQuery.parse('${p}inbound').matches(inbound),
          isTrue,
          reason: p,
        );
        expect(
          StructuredLogQuery.parse('${p}inbound').matches(outbound),
          isFalse,
        );
      }
      expect(
        StructuredLogQuery.parse('module:inbound/mixed').matches(inbound),
        isTrue,
      );
      expect(
        StructuredLogQuery.parse('module:inbound/tun').matches(inbound),
        isFalse,
      );
      expect(StructuredLogQuery.parse('module:router').matches(route), isTrue);
    });

    test('protocol prefixes', () {
      for (final p in ['proto:', 'protocol:']) {
        expect(StructuredLogQuery.parse('${p}vless').matches(outbound), isTrue);
        expect(StructuredLogQuery.parse('${p}vless').matches(inbound), isFalse);
      }
    });

    test('tag prefixes with quoted value', () {
      expect(StructuredLogQuery.parse('tag:mixed-in').matches(inbound), isTrue);
      expect(StructuredLogQuery.parse('t:mixed').matches(inbound), isTrue);
      final q = StructuredLogQuery.parse('tag:"香港 01"');
      expect(q.matches(outbound), isTrue);
      expect(q.matches(inbound), isFalse);
      expect(
        StructuredLogQuery.parse('tag:"hk 01"').matches(outbound),
        isFalse,
      );
    });

    test('id prefixes', () {
      for (final p in ['id:', 'ctx:', 'cid:']) {
        expect(StructuredLogQuery.parse('${p}abcd').matches(outbound), isTrue);
        expect(StructuredLogQuery.parse('${p}abcd').matches(inbound), isFalse);
      }
    });

    test('target prefixes', () {
      for (final p in ['target:', 'host:', 'domain:']) {
        expect(
          StructuredLogQuery.parse('${p}GitHub.com').matches(outbound),
          isTrue,
        );
        expect(
          StructuredLogQuery.parse('${p}github.com').matches(inbound),
          isFalse,
        );
      }
    });

    test('route and rule prefixes', () {
      for (final p in ['route:', 'out:', 'to:']) {
        expect(StructuredLogQuery.parse('${p}proxy').matches(route), isTrue);
        expect(StructuredLogQuery.parse('${p}direct').matches(route), isFalse);
      }
      expect(
        StructuredLogQuery.parse('rule:domain_suffix').matches(route),
        isTrue,
      );
      expect(StructuredLogQuery.parse('rule:ip_cidr').matches(route), isFalse);
    });

    test('source and level prefixes', () {
      expect(
        StructuredLogQuery.parse('source:sing-box').matches(inbound),
        isTrue,
      );
      expect(
        StructuredLogQuery.parse('src:meridian').matches(inbound),
        isFalse,
      );
      expect(StructuredLogQuery.parse('level:error').matches(err), isTrue);
      expect(StructuredLogQuery.parse('lvl:error').matches(inbound), isFalse);
    });

    test('free text AND semantics against searchableLower', () {
      expect(StructuredLogQuery.parse('github 443').matches(outbound), isTrue);
      expect(StructuredLogQuery.parse('github 80').matches(outbound), isFalse);
      expect(
        StructuredLogQuery.parse('github nomatch').matches(outbound),
        isFalse,
      );
      expect(StructuredLogQuery.parse('DEBUG-LINE').matches(plain), isTrue);
      expect(
        StructuredLogQuery.parse('"connection to"').matches(outbound),
        isTrue,
      );
    });

    test('mixed fields and free text are ANDed', () {
      final q = StructuredLogQuery.parse('module:outbound proto:vless github');
      expect(q.matches(outbound), isTrue);
      expect(q.matches(inbound), isFalse);
      expect(
        StructuredLogQuery.parse(
          'module:outbound github nomatch',
        ).matches(outbound),
        isFalse,
      );
      expect(
        StructuredLogQuery.parse(
          'module:outbound module:inbound',
        ).matches(outbound),
        isFalse,
      );
    });

    test('predicates never match logs lacking the field', () {
      expect(StructuredLogQuery.parse('tag:x').matches(plain), isFalse);
      expect(StructuredLogQuery.parse('route:proxy').matches(inbound), isFalse);
    });

    test('unknown prefix is treated as free text', () {
      final l = _p('router: found process path: C:\\a\\b.exe');
      expect(StructuredLogQuery.parse('path: c:').matches(l), isTrue);
      expect(StructuredLogQuery.parse('foo:bar').matches(l), isFalse);
    });
  });
}
