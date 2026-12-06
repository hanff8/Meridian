import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/state/core_log_notifier.dart';
import 'package:meridian/state/node_latency_notifier.dart';

String _tmpDir(String name) {
  final dir = Directory('${Directory.systemTemp.path}/merdian_state_$name');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir.path;
}

AppController _controller(String name) {
  return AppController(storage: StorageService(overrideBaseDir: _tmpDir(name)));
}

CoreLogEntry _log(String message, {int sequence = 1}) {
  return CoreLogEntry(
    sequence: sequence,
    timestamp: DateTime(2026, 12, 6),
    level: 'info',
    message: message,
    source: 'test',
  );
}

void main() {
  group('B0 遥测轮询缺陷', () {
    late AppController controller;

    setUp(() {
      controller = _controller('b0');
    });

    tearDown(() {
      controller.dispose();
    });

    test('采样值未变化时不通知', () {
      var notifications = 0;
      controller.telemetry.addListener(() => notifications++);

      controller.debugRecordTrafficSample(1024, 2048);
      expect(notifications, 1);
      expect(controller.currentUpBps, 1024);
      expect(controller.currentDownBps, 2048);

      controller.debugRecordTrafficSample(1024, 2048);
      expect(notifications, 1, reason: '相同样本不应触发重建');

      controller.debugRecordTrafficSample(1024, 4096);
      expect(notifications, 2, reason: '数值变化仍需通知');
    });

    test('重复启动轮询被重入守卫挡住', () {
      final generation = controller.debugTelemetryGeneration;

      controller.debugStartTelemetryPolling();
      expect(controller.debugIsTelemetryPolling, isTrue);
      expect(controller.debugTelemetryGeneration, generation + 1);

      controller.debugStartTelemetryPolling();
      expect(
        controller.debugTelemetryGeneration,
        generation + 1,
        reason: '已有活动轮询时不应再次启动',
      );

      controller.debugStopTelemetryPolling();
      expect(controller.debugIsTelemetryPolling, isFalse);
      expect(controller.debugTelemetryGeneration, generation + 2);

      controller.debugStartTelemetryPolling();
      expect(
        controller.debugTelemetryGeneration,
        generation + 3,
        reason: '停止后重新启动应换一代',
      );
      controller.debugStopTelemetryPolling();
    });
  });

  group('B1 高频状态子 Notifier', () {
    late AppController controller;

    setUp(() {
      controller = _controller('b1');
    });

    tearDown(() {
      controller.dispose();
    });

    test('流量采样只通知 TelemetryNotifier，不通知 AppController', () {
      var controllerNotifications = 0;
      var telemetryNotifications = 0;
      controller.addListener(() => controllerNotifications++);
      controller.telemetry.addListener(() => telemetryNotifications++);

      controller.debugRecordTrafficSample(2048, 4096);

      expect(telemetryNotifications, 1);
      expect(controllerNotifications, 0, reason: '高频路径不应触发整页重建');
      expect(controller.telemetry.currentDownBps, 4096);
      expect(controller.currentDownBps, 4096, reason: '门面 getter 保持可用');
    });

    test('日志追加只通知 CoreLogNotifier，不通知 AppController', () {
      var controllerNotifications = 0;
      var logNotifications = 0;
      controller.addListener(() => controllerNotifications++);
      controller.coreLogs.addListener(() => logNotifications++);

      controller.debugAppendLog('测试日志行');

      expect(logNotifications, 1);
      expect(controllerNotifications, 0);
      expect(controller.logs, hasLength(1));
      expect(controller.logs.single.message, '测试日志行');
    });

    test('节点延迟只通知 NodeLatencyNotifier，不通知 AppController', () {
      var controllerNotifications = 0;
      var latencyNotifications = 0;
      controller.addListener(() => controllerNotifications++);
      controller.nodeLatency.addListener(() => latencyNotifications++);

      controller.nodeLatency.setDelay('JP-01', 88);

      expect(latencyNotifications, 1);
      expect(controllerNotifications, 0);
      expect(controller.latencyForTag('JP-01'), 88);
    });

    test('根节点依赖的 darkModeListenable 不被高频遥测触发', () async {
      var rebuilds = 0;
      controller.darkModeListenable.addListener(() => rebuilds++);

      controller.debugRecordTrafficSample(4096, 8192);
      controller.debugAppendLog('高频日志行');
      controller.nodeLatency.setDelay('JP-01', 120);
      expect(rebuilds, 0, reason: '高频路径不应让根节点重建');

      await controller.toggleDarkMode();
      expect(rebuilds, 1);
      expect(controller.darkModeListenable.value, isTrue);
    });
  });

  group('子 Notifier 自身契约', () {
    test('CoreLogNotifier 按 600 条上限裁剪并通知清空', () {
      final notifier = CoreLogNotifier();
      addTearDown(notifier.dispose);

      for (var i = 0; i < 605; i++) {
        notifier.add(_log('line $i', sequence: i));
      }
      expect(notifier.logs, hasLength(CoreLogNotifier.maxEntries));
      expect(notifier.logs.first.sequence, 5);

      var notifications = 0;
      notifier.addListener(() => notifications++);
      notifier.clear();
      expect(notifier.isEmpty, isTrue);
      expect(notifications, 1);

      notifier.clear();
      expect(notifications, 1, reason: '已经为空时清空不再通知');
    });

    test('NodeLatencyNotifier 批量写入可合并为一次通知', () {
      final notifier = NodeLatencyNotifier();
      addTearDown(notifier.dispose);

      var notifications = 0;
      notifier.addListener(() => notifications++);

      notifier.setDelay('A', 10, notify: false);
      notifier.setDelay('B', 20, notify: false);
      expect(notifications, 0);
      expect(notifier.latencyForTag('A'), 10);
      expect(notifier.latencyForTag('B'), 20);

      notifier.setBatchTesting(true);
      notifier.setBatchTesting(true);
      notifier.setBatchTesting(false);
      expect(notifications, 2, reason: '重复设置批量开关不重复通知');

      notifier.beginTest('A');
      expect(notifier.isTestingTag('A'), isTrue);
      notifier.endTest('A');
      expect(notifier.isTestingTag('A'), isFalse);
      expect(notifications, 4);
    });
  });
}
