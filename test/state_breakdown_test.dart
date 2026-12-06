import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';

String _tmpDir(String name) {
  final dir = Directory('${Directory.systemTemp.path}/merdian_state_$name');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir.path;
}

AppController _controller(String name) {
  return AppController(storage: StorageService(overrideBaseDir: _tmpDir(name)));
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

    test('采样值未变化时不通知 AppController', () {
      var notifications = 0;
      controller.addListener(() => notifications++);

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
}
