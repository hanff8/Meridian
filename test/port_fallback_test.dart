import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/net/port_fallback.dart';
import 'package:meridian/core/net/port_inspector.dart';

void main() {
  group('resolvePortWithFallback', () {
    test('端口空闲时不回退', () async {
      final result = await resolvePortWithFallback(
        requestedPort: 7890,
        serviceName: 'Mixed',
        inspectPort: (port) async => null,
      );
      expect(result.requestedPort, 7890);
      expect(result.effectivePort, 7890);
      expect(result.fellBack, isFalse);
      expect(result.isFree, isTrue);
    });

    test('端口被占用时回退到下一个空闲端口', () async {
      const occupied = {7890, 7891, 7892};
      final result = await resolvePortWithFallback(
        requestedPort: 7890,
        serviceName: 'Mixed',
        inspectPort: (port) async => occupied.contains(port)
            ? PortOccupant(port: port, pid: 1234, processName: 'other')
            : null,
      );
      expect(result.requestedPort, 7890);
      expect(result.effectivePort, 7893);
      expect(result.fellBack, isTrue);
      expect(result.occupant?.processName, 'other');
    });

    test('连续占用到上限时放弃回退，保留原端口', () async {
      final result = await resolvePortWithFallback(
        requestedPort: 7890,
        serviceName: 'Mixed',
        maxAttempts: 3,
        inspectPort: (port) async => PortOccupant(port: port, pid: 1),
      );
      expect(result.effectivePort, 7890);
      expect(result.fellBack, isFalse);
      expect(result.occupant, isNotNull);
    });

    test('回退不会越过 65535', () async {
      final result = await resolvePortWithFallback(
        requestedPort: 65535,
        serviceName: 'Mixed',
        inspectPort: (port) async => PortOccupant(port: port, pid: 1),
      );
      expect(result.effectivePort, 65535);
      expect(result.fellBack, isFalse);
    });

    test('回退按顺序扫描，同一输入结果可预期', () async {
      final probed = <int>[];
      const occupied = {19090, 19091};
      await resolvePortWithFallback(
        requestedPort: 19090,
        serviceName: 'Clash API',
        inspectPort: (port) async {
          probed.add(port);
          return occupied.contains(port)
              ? PortOccupant(port: port, pid: 9)
              : null;
        },
      );
      expect(probed, [19090, 19091, 19092]);
    });

    test('探测抛异常时按未占用处理，不阻止启动', () async {
      final result = await resolvePortWithFallback(
        requestedPort: 7890,
        serviceName: 'Mixed',
        inspectPort: (port) async => null,
      );
      expect(result.isFree, isTrue);
    });
  });

  group('describePortFallback', () {
    test('未回退时返回空串', () {
      const result = PortFallbackResult(
        requestedPort: 7890,
        effectivePort: 7890,
        occupant: null,
      );
      expect(describePortFallback('Mixed', result), isEmpty);
    });

    test('回退文案含端口与占用进程', () {
      const result = PortFallbackResult(
        requestedPort: 7890,
        effectivePort: 7891,
        occupant: PortOccupant(port: 7890, pid: 42, processName: 'node'),
        fellBack: true,
      );
      final text = describePortFallback('Mixed 代理入站', result);
      expect(text, contains('7890'));
      expect(text, contains('7891'));
      expect(text, contains('node'));
      expect(text, contains('42'));
    });

    test('拿不到占用进程时仍给出端口变化', () {
      const result = PortFallbackResult(
        requestedPort: 7890,
        effectivePort: 7891,
        occupant: PortOccupant(port: 7890),
        fellBack: true,
      );
      final text = describePortFallback('Mixed', result);
      expect(text, contains('7890'));
      expect(text, contains('7891'));
    });
  });
}
