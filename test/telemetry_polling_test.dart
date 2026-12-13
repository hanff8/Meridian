import 'package:flutter_test/flutter_test.dart';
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
}
