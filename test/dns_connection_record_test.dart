import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/models/dns_connection_record.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/state/telemetry_notifier.dart';

final DateTime _t0 = DateTime(2026, 12, 6, 10, 0, 0);

DnsConnectionRecord _parse(String line, {DateTime? now}) {
  final record = DnsLogParser.parse(line, now: now ?? _t0);
  expect(record, isNotNull, reason: '应当解析：$line');
  return record!;
}

ActiveConnection _conn({
  required String id,
  required String destination,
  String network = 'UDP',
  String rule = 'Match',
  List<String> chains = const <String>['dns-out'],
  String processName = '',
}) {
  return ActiveConnection(
    id: id,
    network: network,
    type: 'Tun',
    destination: destination,
    rule: rule,
    chains: chains,
    uploadBytes: 0,
    downloadBytes: 0,
    startTime: _t0,
    processName: processName,
  );
}

void main() {
  group('DnsLogParser · sing-box v1.14 日志形态', () {
    test('lookup：解析中，带上下文 id 与耗时', () {
      final record = _parse('[12345 0ms] dns: lookup example.com');
      expect(record.id, '12345');
      expect(record.domain, 'example.com');
      expect(record.status, DnsRecordStatus.querying);
      expect(record.latencyMs, 0);
      expect(record.network, 'DNS');
    });

    test('lookup domain：解析中', () {
      final record = _parse('[12345 3ms] dns: lookup domain example.com');
      expect(record.domain, 'example.com');
      expect(record.status, DnsRecordStatus.querying);
      expect(record.latencyMs, 3);
    });

    test('exchanged 逐条记录：成功 + 类型 + 解析结果', () {
      final record = _parse(
        '[12345 12ms] dns: exchanged A example.com. 120 IN A 93.184.216.34',
      );
      expect(record.status, DnsRecordStatus.resolved);
      expect(record.queryType, 'A');
      expect(record.domain, 'example.com');
      expect(record.answers, <String>['93.184.216.34']);
      expect(record.latencyMs, 12);
    });

    test('exchanged 汇总行：成功', () {
      final record = _parse(
        '[12345 12ms] dns: exchanged example.com NOERROR 120',
      );
      expect(record.status, DnsRecordStatus.resolved);
      expect(record.domain, 'example.com');
      expect(record.answers, isEmpty);
    });

    test('exchanged 汇总行 NXDOMAIN：失败', () {
      final record = _parse(
        '[12345 9ms] dns: exchanged missing.example NXDOMAIN 0',
      );
      expect(record.status, DnsRecordStatus.failed);
      expect(record.answers, <String>['NXDOMAIN']);
    });

    test('cached：缓存状态', () {
      final record = _parse('[12345 0ms] dns: cached example.com NOERROR 300');
      expect(record.status, DnsRecordStatus.cached);
      expect(record.domain, 'example.com');
    });

    test('cached 逐条记录：缓存 + 类型 + 答案', () {
      final record = _parse(
        '[1 2ms] dns: cached A example.com. 300 IN A 1.2.3.4',
      );
      expect(record.status, DnsRecordStatus.cached);
      expect(record.queryType, 'A');
      expect(record.answers, <String>['1.2.3.4']);
    });

    test('optimistic：缓存状态', () {
      final record = _parse('[12345 0ms] dns: optimistic example.com NOERROR');
      expect(record.status, DnsRecordStatus.cached);
    });

    test('refreshed：缓存状态', () {
      final record = _parse(
        '[12345 0ms] dns: refreshed example.com NOERROR 60',
      );
      expect(record.status, DnsRecordStatus.cached);
    });

    test('lookup succeed：成功 + 多个地址', () {
      final record = _parse(
        '[12345 1ms] dns: lookup succeed for example.com: '
        '93.184.216.34 2606:2800:220:1::1',
      );
      expect(record.status, DnsRecordStatus.resolved);
      expect(record.domain, 'example.com');
      expect(record.answers, <String>['93.184.216.34', '2606:2800:220:1::1']);
    });

    test('rejected：拒绝状态', () {
      final record = _parse('[12345 5ms] dns: rejected example.com');
      expect(record.status, DnsRecordStatus.rejected);
      expect(record.domain, 'example.com');
    });

    test('rejected 逐条记录：拒绝 + 答案', () {
      final record = _parse(
        '[1 5ms] dns: rejected A ads.example. 60 IN A 0.0.0.0',
      );
      expect(record.status, DnsRecordStatus.rejected);
      expect(record.queryType, 'A');
      expect(record.answers, <String>['0.0.0.0']);
    });

    test('exchange failed：失败 + 错误文本 + 问题类型', () {
      final record = _parse(
        '[12345 5ms] dns: exchange failed for example.com. IN A: '
        'dial tcp 1.1.1.1:53: i/o timeout',
      );
      expect(record.status, DnsRecordStatus.failed);
      expect(record.domain, 'example.com');
      expect(record.queryType, 'A');
      expect(record.answers.single, contains('i/o timeout'));
    });

    test('lookup failed：失败 + 错误文本', () {
      final record = _parse(
        '[12345 5ms] dns: lookup failed for example.com: no such host',
      );
      expect(record.status, DnsRecordStatus.failed);
      expect(record.domain, 'example.com');
      expect(record.answers, <String>['no such host']);
    });

    test('lookup rejected：拒绝', () {
      final record = _parse('[12345 5ms] dns: lookup rejected for example.com');
      expect(record.status, DnsRecordStatus.rejected);
    });

    test('router 命中 hijack-dns：服务器与规则', () {
      final record = _parse(
        '[12345 0ms] router: match[2] protocol=dns => hijack-dns',
      );
      expect(record.id, '12345');
      expect(record.server, 'hijack-dns');
      expect(record.rule, 'protocol=dns');
      expect(record.status, DnsRecordStatus.querying);
    });

    test('dns 规则 route(server)：服务器 tag 与规则', () {
      final record = _parse(
        '[12345 0ms] dns: match[1] domain_suffix=cn => route(dns-remote)',
      );
      expect(record.server, 'dns-remote');
      expect(record.rule, 'domain_suffix=cn');
    });

    test('域名规则可反推域名', () {
      final record = _parse(
        '[1 0ms] dns: match[0] domain=api.github.com => route(dns-remote)',
      );
      expect(record.domain, 'api.github.com');
      expect(record.server, 'dns-remote');
    });

    test('兼容桌面 FFI 的 INFO[0000] 前缀', () {
      final record = _parse(
        'INFO[0000] [12345 12ms] dns: exchanged A example.com. 120 IN A '
        '93.184.216.34',
      );
      expect(record.id, '12345');
      expect(record.domain, 'example.com');
      expect(record.queryType, 'A');
      expect(record.latencyMs, 12);
    });

    test('兼容旧格式 exchanged <domain> <type> <latency>', () {
      final record = _parse('[12345 0ms] dns: exchanged example.com A 1.2ms');
      expect(record.status, DnsRecordStatus.resolved);
      expect(record.queryType, 'A');
      expect(record.latencyMs, 1);
    });

    test('CNAME 与 HTTPS 记录保留完整答案', () {
      final cname = _parse(
        '[1 2ms] dns: exchanged CNAME www.example.com. 300 IN CNAME '
        'example.com.',
      );
      expect(cname.queryType, 'CNAME');
      expect(cname.answers, <String>['example.com']);

      final https = _parse(
        '[2 2ms] dns: exchanged HTTPS example.com. 300 IN HTTPS 1 . '
        'alpn="h2,h3"',
      );
      expect(https.queryType, 'HTTPS');
      expect(https.answers.single, contains('alpn='));
    });

    test('兼容超过一分钟的上下文耗时前缀', () {
      final record = _parse('[12345 2m5s] dns: lookup example.com');
      expect(record.id, '12345');
      expect(record.latencyMs, 125000);
    });

    test('非 DNS 日志返回 null', () {
      expect(
        DnsLogParser.parse(
          '[42 0ms] inbound/mixed[mixed-in]: inbound connection from '
          '127.0.0.1:5000',
        ),
        isNull,
      );
      expect(DnsLogParser.parse('sing-box 核心已启动'), isNull);
      expect(DnsLogParser.parse(''), isNull);
    });
  });

  group('TelemetryNotifier · DNS 记录合并', () {
    late TelemetryNotifier telemetry;

    setUp(() => telemetry = TelemetryNotifier());

    test('同一上下文 id 的多行日志合并成一条记录', () {
      telemetry.recordDnsEvent(
        _parse('[77 0ms] dns: lookup example.com'),
      );
      telemetry.recordDnsEvent(
        _parse('[77 12ms] dns: exchanged A example.com. 120 IN A 1.2.3.4'),
      );
      telemetry.recordDnsEvent(
        _parse('[77 15ms] dns: lookup succeed for example.com: 1.2.3.4'),
      );

      expect(telemetry.dnsRecords.length, 1);
      final record = telemetry.dnsRecords.first;
      expect(record.domain, 'example.com');
      expect(record.queryType, 'A');
      expect(record.status, DnsRecordStatus.resolved);
      expect(record.answers, <String>['1.2.3.4']);
      expect(record.latencyMs, 15);
      expect(record.rawDetail.split('\n').length, 3);
    });

    test('已落定的状态不会被后到的解析中覆盖', () {
      telemetry.recordDnsEvent(
        _parse('[88 12ms] dns: exchanged A example.com. 120 IN A 1.2.3.4'),
      );
      telemetry.recordDnsEvent(
        _parse('[88 13ms] dns: lookup example.com'),
      );
      expect(telemetry.dnsRecords.first.status, DnsRecordStatus.resolved);
    });

    test('不同上下文 id 是两条记录，且最新在前', () {
      telemetry.recordDnsEvent(
        _parse('[1 1ms] dns: lookup one.example', now: _t0),
      );
      telemetry.recordDnsEvent(
        _parse(
          '[2 1ms] dns: lookup two.example',
          now: _t0.add(const Duration(seconds: 1)),
        ),
      );
      expect(telemetry.dnsRecords.length, 2);
      expect(telemetry.dnsRecords.first.domain, 'two.example');
    });

    test('没有上下文 id 的日志各自生成独立记录', () {
      telemetry.recordDnsEvent(
        DnsLogParser.parse('dns: cached example.com A', now: _t0)!,
      );
      telemetry.recordDnsEvent(
        DnsLogParser.parse('dns: cached example.org AAAA', now: _t0)!,
      );
      expect(telemetry.dnsRecords.length, 2);
    });

    test('环形上限 500 条，保留最新记录', () {
      for (var i = 0; i < 505; i++) {
        telemetry.recordDnsEvent(
          DnsLogParser.parse('dns: lookup d$i.example', now: _t0)!,
        );
      }
      expect(telemetry.dnsRecords.length, TelemetryNotifier.maxDnsRecords);
      expect(telemetry.dnsRecords.first.domain, 'd504.example');
      expect(telemetry.dnsRecords.last.domain, 'd5.example');
    });

    test('clearDnsRecords 清空记录', () {
      telemetry.recordDnsEvent(_parse('[1 1ms] dns: lookup one.example'));
      expect(telemetry.dnsRecords, isNotEmpty);
      telemetry.clearDnsRecords();
      expect(telemetry.dnsRecords, isEmpty);
    });

    test('beginSession 清空上一会话的 DNS 记录', () {
      telemetry.recordDnsEvent(_parse('[1 1ms] dns: lookup one.example'));
      telemetry.beginSession();
      expect(telemetry.dnsRecords, isEmpty);
    });
  });

  group('Clash API /connections DNS 连接', () {
    late TelemetryNotifier telemetry;

    setUp(() => telemetry = TelemetryNotifier());

    test('目标端口 53/853 识别为 DNS 连接并生成活动记录', () {
      telemetry.syncDnsConnections(<ActiveConnection>[
        _conn(id: 'c1', destination: '8.8.8.8:53'),
        _conn(id: 'c2', destination: '1.1.1.1:853', network: 'TCP'),
      ]);

      expect(telemetry.dnsRecords.length, 2);
      final record = telemetry.dnsRecords.last;
      expect(record.id, 'c1');
      expect(record.status, DnsRecordStatus.active);
      expect(record.queryType, 'UDP');
      expect(record.network, 'UDP');
      expect(record.server, 'dns-out');
    });

    test('规则 hijack-dns / 链路 dns- 也识别为 DNS 连接', () {
      telemetry.syncDnsConnections(<ActiveConnection>[
        _conn(
          id: 'c3',
          destination: 'example.com:443',
          rule: 'protocol=dns (hijack-dns)',
          chains: <String>['dns-remote'],
        ),
      ]);
      expect(telemetry.dnsRecords.length, 1);
      expect(telemetry.dnsRecords.first.server, 'dns-remote');
    });

    test('普通连接被忽略', () {
      telemetry.syncDnsConnections(<ActiveConnection>[
        _conn(
          id: 'c4',
          destination: 'api.github.com:443',
          chains: <String>['proxy'],
          rule: 'domain_suffix=github.com',
        ),
      ]);
      expect(telemetry.dnsRecords, isEmpty);
    });

    test('重复轮询不会产生重复记录', () {
      final connections = <ActiveConnection>[
        _conn(id: 'c5', destination: '9.9.9.9:53'),
      ];
      telemetry.syncDnsConnections(connections);
      telemetry.syncDnsConnections(connections);
      telemetry.syncDnsConnections(connections);
      expect(telemetry.dnsRecords.length, 1);
    });

    test('looksLikeDnsConnection 判定', () {
      expect(
        looksLikeDnsConnection(_conn(id: 'a', destination: '[::1]:53')),
        isTrue,
      );
      expect(
        looksLikeDnsConnection(
          _conn(id: 'b', destination: 'x:443', rule: 'hijack-dns'),
        ),
        isTrue,
      );
      expect(
        looksLikeDnsConnection(
          _conn(id: 'c', destination: 'x:443', chains: <String>['dns-out']),
        ),
        isTrue,
      );
      expect(
        looksLikeDnsConnection(
          _conn(
            id: 'd',
            destination: 'x:443',
            chains: const <String>['proxy'],
          ),
        ),
        isFalse,
      );
    });
  });
}
