import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/storage/storage_service.dart';

String _join(String dir, String name) =>
    '$dir${Platform.pathSeparator}$name';

void main() {
  const exe = r'C:\Apps\Meridian\Meridian.exe';
  final exeDir = r'C:\Apps\Meridian';
  final marker = _join(exeDir, kPortableMarkerFileName);
  final portableData = _join(_join(exeDir, 'portable'), 'data');
  const temp = r'C:\Windows\Temp';

  group('resolveWindowsBaseDir', () {
    test('overrideBaseDir 优先级最高', () {
      final resolved = resolveWindowsBaseDir(
        overrideBaseDir: r'D:\CustomData',
        executablePath: exe,
        environment: const {
          'MERIDIAN_DATA_DIR': r'E:\EnvData',
          'APPDATA': r'C:\Users\me\AppData\Roaming',
        },
        systemTempDir: temp,
        isDirWritable: (_) => true,
        pathExists: (_) => true,
      );
      expect(resolved.path, r'D:\CustomData');
      expect(resolved.isPortable, isFalse);
      expect(resolved.isVolatileTemp, isFalse);
    });

    test('MERIDIAN_DATA_DIR 优先于便携与 APPDATA', () {
      final resolved = resolveWindowsBaseDir(
        executablePath: exe,
        environment: const {
          'MERIDIAN_DATA_DIR': r'E:\EnvData',
          'APPDATA': r'C:\Users\me\AppData\Roaming',
        },
        systemTempDir: temp,
        isDirWritable: (_) => true,
        pathExists: (_) => true,
      );
      expect(resolved.path, r'E:\EnvData');
      expect(resolved.isPortable, isFalse);
    });

    test('有便携标记且目录可写时使用 portable/data', () {
      final resolved = resolveWindowsBaseDir(
        executablePath: exe,
        environment: const {'APPDATA': r'C:\Users\me\AppData\Roaming'},
        systemTempDir: temp,
        isDirWritable: (path) => path == portableData,
        pathExists: (path) => path == marker,
      );
      expect(resolved.path, portableData);
      expect(resolved.isPortable, isTrue);
      expect(resolved.isVolatileTemp, isFalse);
    });

    test('便携目录不可写时回退 APPDATA', () {
      final resolved = resolveWindowsBaseDir(
        executablePath: exe,
        environment: const {'APPDATA': r'C:\Users\me\AppData\Roaming'},
        systemTempDir: temp,
        isDirWritable: (_) => false,
        pathExists: (path) => path == marker,
      );
      expect(
        resolved.path,
        _join(r'C:\Users\me\AppData\Roaming', 'dev.meridian.singbox'),
      );
      expect(resolved.isPortable, isFalse);
    });

    test('APPDATA 缺失时用 USERPROFILE，最后一层是临时目录', () {
      final roaming = resolveWindowsBaseDir(
        executablePath: exe,
        environment: const {'USERPROFILE': r'C:\Users\me'},
        systemTempDir: temp,
        isDirWritable: (_) => false,
        pathExists: (_) => false,
      );
      expect(
        roaming.path,
        _join(
          _join(_join(r'C:\Users\me', 'AppData'), 'Roaming'),
          'dev.meridian.singbox',
        ),
      );

      final volatile = resolveWindowsBaseDir(
        executablePath: exe,
        environment: const {},
        systemTempDir: temp,
        isDirWritable: (_) => false,
        pathExists: (_) => false,
      );
      expect(volatile.path, _join(temp, 'dev.meridian.singbox'));
      expect(volatile.isVolatileTemp, isTrue);
    });
  });

  test('测试注入 overrideBaseDir 时不会误报便携 / 临时模式', () async {
    final dir = Directory.systemTemp.createTempSync('merdian_storage_portable_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final storage = StorageService(overrideBaseDir: dir.path);
    await storage.getBaseDir();
    expect(storage.isPortableMode, isFalse);
    expect(storage.isVolatileBaseDir, isFalse);
  });
}
