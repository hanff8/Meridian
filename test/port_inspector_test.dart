import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/net/port_inspector.dart';

void main() {
  group('PortInspector parsers', () {
    test('parseWindowsNetstat finds LISTENING loopback/wildcard PID and ignores suffix collisions',
        () {
      const sample = '''
  Proto  Local Address          Foreign Address        State           PID
  TCP    127.0.0.1:30010        0.0.0.0:0              LISTENING       9999
  TCP    127.0.0.1:3001         127.0.0.1:54321        ESTABLISHED     8888
  TCP    127.0.0.1:3001         0.0.0.0:0              LISTENING       14256
  TCP    0.0.0.0:7890           0.0.0.0:0              LISTENING       20104
''';

      final m3001 = PortInspector.parseWindowsNetstat(sample, 3001);
      expect(m3001, isNotNull);
      expect(m3001!.pid, 14256);
      expect(m3001.localAddress, '127.0.0.1:3001');

      final m7890 = PortInspector.parseWindowsNetstat(sample, 7890);
      expect(m7890, isNotNull);
      expect(m7890!.pid, 20104);

      expect(PortInspector.parseWindowsNetstat(sample, 9090), isNull);
    });

    test('parseWindowsTasklistCsv extracts executable image name', () {
      const sample = '"node.exe","14256","Console","1","45,120 K"\r\n';
      expect(PortInspector.parseWindowsTasklistCsv(sample), 'node.exe');
      expect(
        PortInspector.parseWindowsTasklistCsv('INFO: No tasks are running.'),
        isNull,
      );
    });

    test('parseLsofOutput extracts pid and command name', () {
      const sample = 'p4321\ncnode\n';
      final parsed = PortInspector.parseLsofOutput(sample);
      expect(parsed, isNotNull);
      expect(parsed!.pid, 4321);
      expect(parsed.processName, 'node');
    });
  });

  group('PortInspector live socket & safety checks', () {
    test('inspectPort detects occupied local port and frees after close',
        () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final testPort = server.port;
      final inspector = PortInspector(
        commandRunner: (exe, args) async => ProcessResult(0, 0, '', ''),
      );

      try {
        final occupied = await inspector.inspectPort(testPort);
        expect(occupied, isNotNull);
        expect(occupied!.port, testPort);
      } finally {
        await server.close();
      }

      final afterClose = await inspector.inspectPort(testPort);
      expect(afterClose, isNull);
    });

    test('killProcess refuses system PIDs and current process PID', () async {
      var called = false;
      final inspector = PortInspector(
        currentPid: 5555,
        commandRunner: (exe, args) async {
          called = true;
          return ProcessResult(0, 0, '', '');
        },
      );

      expect(await inspector.killProcess(0), isFalse);
      expect(await inspector.killProcess(4), isFalse);
      expect(await inspector.killProcess(5555), isFalse);
      expect(called, isFalse);

      expect(
        const PortOccupant(port: 3001, pid: 5555, isCurrentProcess: true)
            .canKill,
        isFalse,
      );
      expect(
        const PortOccupant(port: 3001, pid: 12345, processName: 'node.exe')
            .canKill,
        isTrue,
      );
    });
  });
}
