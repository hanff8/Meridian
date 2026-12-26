import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/dns_connection_record.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/state/telemetry_notifier.dart';

void main() {
  late TelemetryNotifier telemetry;
  late DateTime start;

  setUp(() {
    telemetry = TelemetryNotifier();
    start = DateTime.now();
    addTearDown(telemetry.dispose);
  });

  void poll(int seconds, int bytes) {
    telemetry.applyPollingSnapshot(
      sampledAt: start.add(Duration(seconds: seconds)),
      connections: [
        ActiveConnection(
          id: '42',
          network: 'UDP',
          type: 'Tun',
          destination: '127.0.0.1:53',
          rule: 'Match',
          chains: const ['dns-out'],
          uploadBytes: bytes,
          downloadBytes: bytes * 2,
          startTime: start,
        ),
      ],
      sessionUploadBytes: bytes,
      sessionDownloadBytes: bytes * 2,
      coreMemoryBytes: 1,
      appMemoryBytes: 2,
    );
  }

  ActiveConnection makeConn(
    String id, {
    int uploadSpeed = 100,
    int downloadSpeed = 200,
  }) {
    return ActiveConnection(
      id: id,
      network: 'TCP',
      type: 'Mixed',
      destination: '$id.example.com:443',
      rule: 'Match',
      chains: const ['proxy'],
      uploadBytes: 1024,
      downloadBytes: 2048,
      uploadSpeed: uploadSpeed,
      downloadSpeed: downloadSpeed,
      startTime: start,
      processName: 'app.exe',
    );
  }

  test('轮询合并请求去重、DNS 记录与断流补零，只通知一次', () {
    telemetry.ingestLog(
      '[42 0ms] inbound/mixed[mixed-in]: inbound connection from client',
    );
    telemetry.recordTrafficSample(123, 456);
    var updates = 0;
    telemetry.addListener(() => updates++);
    poll(5, 100);
    expect(updates, 1);
    expect(telemetry.currentUpBps, 0);
    expect(telemetry.peakUpBps, 123);
    expect(telemetry.totalRequests, 1);
    expect(telemetry.dnsRecords, hasLength(1));
    expect(telemetry.connections.single.uploadSpeed, 0);
    poll(7, 130);
    expect(updates, 2);
    expect(telemetry.totalRequests, 1);
    expect(telemetry.dnsRecords, hasLength(1));
    expect(telemetry.connections.single.uploadSpeed, 15);
    expect(telemetry.connections.single.downloadSpeed, 30);
  });

  test('累计值回退不会产生负速率，新会话不复用同 id 的旧基线', () {
    poll(0, 100);
    poll(1, 50);
    expect(telemetry.connections.single.uploadSpeed, 0);
    telemetry.endSession();
    telemetry.beginSession();
    expect(telemetry.connections, isEmpty);
    expect(telemetry.totalRequests, 0);
    expect(telemetry.dnsRecords, isEmpty);
    poll(2, 500);
    expect(telemetry.connections.single.uploadSpeed, 0);
    expect(telemetry.connections.single.downloadSpeed, 0);
  });

  test('applyPollingSnapshot 与 replaceConnections 自动归档消失的连接并清零速度', () {
    telemetry.applyPollingSnapshot(
      sampledAt: start,
      connections: [makeConn('c1'), makeConn('c2')],
      sessionUploadBytes: 2048,
      sessionDownloadBytes: 4096,
      coreMemoryBytes: 10,
      appMemoryBytes: 20,
    );
    expect(telemetry.closedConnections, isEmpty);

    // 轮询中 c1 消失
    telemetry.applyPollingSnapshot(
      sampledAt: start.add(const Duration(seconds: 2)),
      connections: [makeConn('c2')],
      sessionUploadBytes: 2048,
      sessionDownloadBytes: 4096,
      coreMemoryBytes: 10,
      appMemoryBytes: 20,
    );
    expect(telemetry.closedConnections.map((c) => c.id), ['c1']);
    expect(telemetry.closedConnections.first.uploadSpeed, 0);
    expect(telemetry.closedConnections.first.downloadSpeed, 0);
    expect(telemetry.closedConnectionsRevision, 1);

    // replaceConnections 中 c2 消失，最新关闭在前
    telemetry.replaceConnections(const []);
    expect(telemetry.closedConnections.map((c) => c.id), ['c2', 'c1']);
    expect(telemetry.closedConnections.first.uploadSpeed, 0);
    expect(telemetry.closedConnections.first.downloadSpeed, 0);
    expect(telemetry.closedConnectionsRevision, 2);

    // 同 id 再次关闭时去重并移到最前
    telemetry.replaceConnections([makeConn('c1', uploadSpeed: 999)]);
    telemetry.replaceConnections(const []);
    expect(telemetry.closedConnections.map((c) => c.id), ['c1', 'c2']);
    expect(telemetry.closedConnections.first.uploadSpeed, 0);
  });

  test('已关闭连接按 maxClosedConnections 封顶，clearClosedConnections 清空历史', () {
    for (var i = 0; i < TelemetryNotifier.maxClosedConnections + 5; i++) {
      telemetry.replaceConnections([makeConn('conn-$i')]);
      telemetry.replaceConnections(const []);
    }
    expect(
      telemetry.closedConnections.length,
      TelemetryNotifier.maxClosedConnections,
    );
    expect(
      telemetry.closedConnections.first.id,
      'conn-${TelemetryNotifier.maxClosedConnections + 4}',
    );

    final revBeforeClear = telemetry.closedConnectionsRevision;
    telemetry.clearClosedConnections();
    expect(telemetry.closedConnections, isEmpty);
    expect(telemetry.closedConnectionsRevision, revBeforeClear + 1);
  });

  test('endSession 归档活动连接并结算进行中 DNS，且保留历史；beginSession 仅清 DNS', () {
    telemetry.replaceConnections([
      makeConn('live-1', uploadSpeed: 321, downloadSpeed: 654),
    ]);
    telemetry.recordDnsEvent(
      DnsConnectionRecord(
        id: 'dns-answered',
        timestamp: start,
        domain: 'answered.example',
        queryType: 'A',
        status: DnsRecordStatus.querying,
        answers: const ['1.2.3.4'],
      ),
    );
    telemetry.recordDnsEvent(
      DnsConnectionRecord(
        id: 'dns-pending',
        timestamp: start,
        domain: 'pending.example',
        queryType: 'A',
        status: DnsRecordStatus.active,
      ),
    );
    telemetry.recordDnsEvent(
      DnsConnectionRecord(
        id: 'dns-cached',
        timestamp: start,
        domain: 'cached.example',
        queryType: 'A',
        status: DnsRecordStatus.cached,
      ),
    );

    expect(telemetry.activeDnsRecords, hasLength(2));
    expect(telemetry.closedDnsRecords, hasLength(1));

    telemetry.endSession();

    expect(telemetry.connections, isEmpty);
    expect(telemetry.closedConnections.map((c) => c.id), ['live-1']);
    expect(telemetry.closedConnections.first.uploadSpeed, 0);
    expect(telemetry.closedConnections.first.downloadSpeed, 0);

    expect(telemetry.activeDnsRecords, isEmpty);
    expect(telemetry.closedDnsRecords, hasLength(3));
    final byId = {for (final r in telemetry.dnsRecords) r.id: r};
    expect(byId['dns-answered']!.status, DnsRecordStatus.resolved);
    expect(byId['dns-pending']!.status, DnsRecordStatus.failed);
    expect(byId['dns-cached']!.status, DnsRecordStatus.cached);

    // beginSession 清空 DNS 但保留已关闭连接历史
    telemetry.beginSession();
    expect(telemetry.dnsRecords, isEmpty);
    expect(telemetry.activeDnsRecords, isEmpty);
    expect(telemetry.closedDnsRecords, isEmpty);
    expect(telemetry.closedConnections.map((c) => c.id), ['live-1']);
  });
}
