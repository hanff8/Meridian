import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/storage/storage_service.dart';

void main() {
  test('数据目录不可写时不抛异常，只记录 lastWriteError', () async {
    final parent = await Directory.systemTemp.createTemp('merdian_storage_');
    addTearDown(() async {
      try {
        await parent.delete(recursive: true);
      } catch (_) {}
    });

    // 用「普通文件」充当数据目录：在其下创建 runtime 子目录必然失败，
    // 用来模拟受管环境/杀软拦截 AppData 写入的场景。
    final blocker = File('${parent.path}/blocked');
    await blocker.writeAsString('not a directory');

    final storage = StorageService(overrideBaseDir: blocker.path);
    await expectLater(storage.saveSettings(const AppSettings()), completes);
    expect(storage.lastWriteError, isNotNull);
  });
}
