import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/core/tun/windows_tun_helper.dart';
import 'package:meridian/state/app_controller.dart';

import 'support/fake_engine.dart';

/// 两个内核各自持有控制面端口，以验证切换时先停旧内核再拉起新内核。
class _TestHelper extends WindowsTunHelper {
  _TestHelper() : super(elevationProbe: () => false);

  final engine = FakeEngine();
  bool failAfterStart = false;

  @override
  Future<String> start({
    required String workDir,
    required String configJson,
  }) async {
    await engine.start(configJson, workDir: workDir);
    if (failAfterStart) throw Exception('等待助手就绪超时');
    return '';
  }

  @override
  Future<void> stop(String workDir) => engine.stop();
}

bool _hasTun(String config) {
  final inbounds = jsonDecode(config)['inbounds'] as List;
  return inbounds.any((inbound) => inbound['type'] == 'tun');
}

void main() {
  group('隧道生命周期', () {
    late AppController controller;
    late FakeEngine mixed;
    late _TestHelper helper;
    late StorageService storage;

    setUp(() async {
      final base = Directory.systemTemp.createTempSync('meridian-tun-');
      addTearDown(() => base.deleteSync(recursive: true));
      storage = StorageService(overrideBaseDir: base.path);
      await storage.saveSettings(
        const AppSettings(mixedPort: 47897, clashApiPort: 49097),
      );
      await storage.saveProfiles([
        ProfileEntry(
          id: 'test',
          name: 'test',
          kind: ProfileKind.builtIn,
          updatedAt: DateTime(2026),
        ),
      ]);
      await storage.saveActiveProfileId('test');
      mixed = FakeEngine();
      helper = _TestHelper();
      controller = AppController(
        storage: storage,
        engineOverride: mixed,
        windowsTunHelper: helper,
      );
      addTearDown(mixed.stop);
      addTearDown(helper.engine.stop);
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.startTunnel();
      expect(controller.isConnected, isTrue, reason: controller.errorBanner);
    });

    test('热重载前发出的请求返回 401 不会停止新一轮遥测', () async {
      final pending = Completer<HttpResponse>();
      mixed.onConnections = (response) {
        mixed.onConnections = null;
        pending.complete(response);
      };
      final oldResponse = await pending.future.timeout(
        const Duration(seconds: 8),
      );
      await controller.reloadTunnelIfRunning();
      expect(mixed.reloadAttempts, 1);
      final refreshed = Completer<void>();
      controller.telemetry.addListener(() {
        if (!refreshed.isCompleted) refreshed.complete();
      });
      oldResponse.statusCode = HttpStatus.unauthorized;
      await oldResponse.close();
      await refreshed.future.timeout(const Duration(seconds: 8));
      expect(controller.debugIsTelemetryPolling, isTrue);
      expect(controller.errorBanner, isNull);
    });

    test('开启后由助手接管，关闭后恢复普通内核和遥测', () async {
      await controller.toggleTunMode(true);
      expect(
        controller.isTunHelperActive,
        isTrue,
        reason: controller.errorBanner,
      );
      expect(mixed.running, isFalse);
      expect(_hasTun(helper.engine.startedConfigs.single), isTrue);
      expect(controller.debugIsTelemetryPolling, isTrue);

      await controller.toggleTunMode(false);
      expect(controller.isTunHelperActive, isFalse);
      expect(helper.engine.running, isFalse);
      expect(mixed.running, isTrue);
      expect(_hasTun(mixed.startedConfigs.last), isFalse);
      expect(controller.debugIsTelemetryPolling, isTrue);
      expect(controller.errorBanner, isNull);
    }, skip: !Platform.isWindows);

    test('助手已占用端口但未就绪时清理助手并回滚设置', () async {
      helper.failAfterStart = true;
      await controller.toggleTunMode(true);
      expect(controller.errorBanner, contains('等待助手就绪超时'));
      expect(controller.isTunHelperActive, isFalse);
      expect(helper.engine.running, isFalse);
      expect(controller.settings.tunEnabled, isFalse);
      expect((await storage.loadSettings()).tunEnabled, isFalse);
      expect(mixed.running, isTrue);
      expect(mixed.startedConfigs.last, mixed.startedConfigs.first);
      expect(controller.debugIsTelemetryPolling, isTrue);
    }, skip: !Platform.isWindows);
  });
}
