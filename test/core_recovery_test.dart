import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/engine/core_watchdog.dart';
import 'package:meridian/core/engine/subprocess_engine.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/core/system_proxy/system_proxy_manager.dart';
import 'package:meridian/core/system_proxy/system_proxy_snapshot.dart';

void main() {
  group('CoreWatchdog', () {
    test('连续失败达到阈值后触发一次，触发后不再重复', () {
      fakeAsync((async) {
        final reasons = <String>[];
        final watchdog = CoreWatchdog(
          probe: () async => false,
          onFailure: (reason) async => reasons.add(reason),
          interval: const Duration(seconds: 5),
          failureThreshold: 3,
        )..start();

        async.elapse(const Duration(seconds: 14));
        expect(reasons, isEmpty, reason: '未到阈值不应触发');
        expect(watchdog.consecutiveFailures, 2);

        async.elapse(const Duration(seconds: 6));
        expect(reasons, hasLength(1));
        expect(watchdog.hasTripped, isTrue);
        expect(watchdog.isRunning, isFalse);

        async.elapse(const Duration(seconds: 30));
        expect(reasons, hasLength(1), reason: '触发后应自停，不再回调');
      });
    });

    test('一次成功探测会清零失败计数', () {
      fakeAsync((async) {
        var alive = false;
        final reasons = <String>[];
        final watchdog = CoreWatchdog(
          probe: () async => alive,
          onFailure: (reason) async => reasons.add(reason),
          interval: const Duration(seconds: 1),
          failureThreshold: 3,
        )..start();

        async.elapse(const Duration(seconds: 2));
        expect(watchdog.consecutiveFailures, 2);

        alive = true;
        async.elapse(const Duration(seconds: 1));
        expect(watchdog.consecutiveFailures, 0);

        alive = false;
        async.elapse(const Duration(seconds: 2));
        expect(reasons, isEmpty, reason: '中间的成功应打断累积');
        expect(watchdog.consecutiveFailures, 2);
      });
    });

    test('探测抛异常按失败处理', () {
      fakeAsync((async) {
        final reasons = <String>[];
        CoreWatchdog(
          probe: () async => throw StateError('boom'),
          onFailure: (reason) async => reasons.add(reason),
          interval: const Duration(seconds: 1),
          failureThreshold: 2,
        ).start();

        async.elapse(const Duration(seconds: 2));
        expect(reasons, hasLength(1));
      });
    });

    test('stop 之后不再探测', () {
      fakeAsync((async) {
        var probes = 0;
        final watchdog = CoreWatchdog(
          probe: () async {
            probes++;
            return false;
          },
          onFailure: (reason) async {},
          interval: const Duration(seconds: 1),
          failureThreshold: 5,
        )..start();

        async.elapse(const Duration(seconds: 1));
        watchdog.stop();
        final before = probes;
        async.elapse(const Duration(seconds: 5));
        expect(probes, before);
      });
    });
  });

  group('SystemProxySnapshot', () {
    test('序列化往返保留平台字段与 ownedPort', () {
      final snapshot = SystemProxySnapshot(
        platform: 'windows',
        data: {
          'ProxyEnable': '1',
          'ProxyServer': '127.0.0.1:7890',
          'ProxyOverride': 'localhost;<local>',
        },
        capturedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        ownedPort: 7890,
      );

      final restored = SystemProxySnapshot.fromJsonString(
        snapshot.toJsonString(),
      );
      expect(restored, isNotNull);
      expect(restored!.platform, 'windows');
      expect(restored.data['ProxyServer'], '127.0.0.1:7890');
      expect(restored.ownedPort, 7890);
      expect(restored.capturedAt.millisecondsSinceEpoch, 1700000000000);
    });

    test('损坏的 JSON 返回 null 而不是抛异常', () {
      expect(SystemProxySnapshot.fromJsonString('{not json'), isNull);
      expect(SystemProxySnapshot.fromJsonString('{"platform": 1}'), isNull);
    });
  });

  group('SystemProxyJournal', () {
    test('损坏内容按未接管处理', () {
      final journal = SystemProxyJournal.fromJsonString('garbage');
      expect(journal.dirty, isFalse);
      expect(journal.snapshot, isNull);
    });

    test('dirty 状态与快照一起落盘并读回', () async {
      final dir = Directory.systemTemp.createTempSync(
        'meridian-proxy-journal-',
      );
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final storage = StorageService(overrideBaseDir: dir.path);
      final snapshot = SystemProxySnapshot(
        platform: 'macos',
        data: {
          'services': {
            'Wi-Fi': {
              'web': {'enabled': 'on', 'server': 'proxy.local', 'port': '8080'},
            },
          },
        },
        capturedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        ownedPort: 7890,
      );

      await storage.saveSystemProxyJournal(
        SystemProxyJournal(dirty: true, snapshot: snapshot),
      );
      final loaded = await storage.loadSystemProxyJournal();
      expect(loaded.dirty, isTrue);
      expect(loaded.snapshot?.platform, 'macos');
      expect(loaded.snapshot?.ownedPort, 7890);
      final services = loaded.snapshot?.data['services'] as Map;
      final wifi = services['Wi-Fi'] as Map;
      expect((wifi['web'] as Map)['server'], 'proxy.local');

      await storage.saveSystemProxyJournal(
        const SystemProxyJournal(dirty: false),
      );
      final clean = await storage.loadSystemProxyJournal();
      expect(clean.dirty, isFalse);
      expect(clean.snapshot, isNull);
    });

    test('没有快照时不认为系统状态匹配', () async {
      expect(await SystemProxyManager().matchesSnapshot(null), isFalse);
    });
  });

  group('ProcessSignalGuard', () {
    test('只在 POSIX 桌面平台注册信号', () {
      final guard = ProcessSignalGuard(onShutdown: () async {});
      expect(guard.isSupported, Platform.isMacOS || Platform.isLinux);
    });
  });

  group('外部进程配置落盘权限', () {
    test('含凭据的配置文件收紧到仅属主可读', () async {
      // Windows 上 %APPDATA% 本身是用户专属目录，没有 chmod 可用，
      // 权限模型不同，这条断言只对 POSIX 桌面平台有意义。
      if (Platform.isWindows) return;

      final dir = Directory.systemTemp.createTempSync(
        'meridian-engine-config-',
      );
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      const configJson = '{"outbounds":[{"password":"s3cret"}]}';
      final file = File('${dir.path}/runtime-config.json');
      final engine = SubprocessSingBoxEngine();
      await engine.writeConfigFile(file, configJson);

      expect(await file.readAsString(), configJson);
      final mode = (await FileStat.stat(file.path)).mode & 0x1FF;
      expect(
        mode,
        0x180, // 0600：仅属主可读写
        reason: '配置含节点凭据与 API secret，不应停留在默认 0644',
      );
    });
  });
}
