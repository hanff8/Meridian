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
    final cacheDir = await storage.getCacheDir();
    expect(cacheDir, _join(dir.path, 'cache'));
    expect(Directory(cacheDir).existsSync(), isTrue);
  });

  group('resolveWindowsCacheDir', () {
    test('overrideBaseDir 与 MERIDIAN_DATA_DIR 优先使用子目录 cache', () {
      expect(
        resolveWindowsCacheDir(
          overrideBaseDir: r'D:\CustomData',
          environment: const {
            'MERIDIAN_DATA_DIR': r'E:\EnvData',
            'LOCALAPPDATA': r'C:\Users\me\AppData\Local',
          },
          systemTempDir: temp,
        ),
        _join(r'D:\CustomData', 'cache'),
      );

      expect(
        resolveWindowsCacheDir(
          environment: const {
            'MERIDIAN_DATA_DIR': r'E:\EnvData',
            'LOCALAPPDATA': r'C:\Users\me\AppData\Local',
          },
          systemTempDir: temp,
        ),
        _join(r'E:\EnvData', 'cache'),
      );
    });

    test('依次使用 LOCALAPPDATA、USERPROFILE 与 systemTempDir', () {
      expect(
        resolveWindowsCacheDir(
          environment: const {
            'LOCALAPPDATA': r'C:\Users\me\AppData\Local',
            'USERPROFILE': r'C:\Users\me',
          },
          systemTempDir: temp,
        ),
        _join(
          _join(r'C:\Users\me\AppData\Local', 'dev.meridian.singbox'),
          'cache',
        ),
      );

      expect(
        resolveWindowsCacheDir(
          environment: const {'USERPROFILE': r'C:\Users\me'},
          systemTempDir: temp,
        ),
        _join(
          _join(
            _join(_join(r'C:\Users\me', 'AppData'), 'Local'),
            'dev.meridian.singbox',
          ),
          'cache',
        ),
      );

      expect(
        resolveWindowsCacheDir(
          environment: const {},
          systemTempDir: temp,
        ),
        _join(_join(temp, 'dev.meridian.singbox'), 'cache'),
      );
    });
  });

  group('migrateLegacyPortableDataIfNeeded', () {
    test('目标无核心数据时无损拷贝文件与子目录', () {
      final root = Directory.systemTemp.createTempSync('merdian_migrate_');
      addTearDown(() => root.deleteSync(recursive: true));

      final legacy = Directory(_join(_join(root.path, 'portable'), 'data'))
        ..createSync(recursive: true);
      final target = Directory(_join(root.path, 'appdata'));

      File(_join(legacy.path, 'subscriptions.json')).writeAsStringSync('{"s":1}');
      File(_join(legacy.path, 'app_settings.json')).writeAsStringSync('{"a":1}');
      final subDir = Directory(_join(legacy.path, 'rulesets'))
        ..createSync(recursive: true);
      File(_join(subDir.path, 'cn.srs')).writeAsStringSync('srs-bytes');

      final migrated = migrateLegacyPortableDataIfNeeded(
        targetDirPath: target.path,
        legacyPortableDirPath: legacy.path,
      );
      expect(migrated, isTrue);
      expect(
        File(_join(target.path, 'subscriptions.json')).readAsStringSync(),
        '{"s":1}',
      );
      expect(
        File(_join(target.path, 'app_settings.json')).readAsStringSync(),
        '{"a":1}',
      );
      expect(
        File(_join(_join(target.path, 'rulesets'), 'cn.srs')).readAsStringSync(),
        'srs-bytes',
      );
    });

    test('目标已存在核心数据文件时跳过迁移且不覆盖', () {
      final root = Directory.systemTemp.createTempSync('merdian_migrate_skip_');
      addTearDown(() => root.deleteSync(recursive: true));

      final legacy = Directory(_join(_join(root.path, 'portable'), 'data'))
        ..createSync(recursive: true);
      final target = Directory(_join(root.path, 'appdata'))
        ..createSync(recursive: true);

      File(_join(legacy.path, 'subscriptions.json')).writeAsStringSync('old');
      File(_join(legacy.path, 'app_settings.json')).writeAsStringSync('old-a');
      File(_join(target.path, 'subscriptions.json')).writeAsStringSync('new');

      final migrated = migrateLegacyPortableDataIfNeeded(
        targetDirPath: target.path,
        legacyPortableDirPath: legacy.path,
      );
      expect(migrated, isFalse);
      expect(
        File(_join(target.path, 'subscriptions.json')).readAsStringSync(),
        'new',
      );
      expect(File(_join(target.path, 'app_settings.json')).existsSync(), isFalse);
    });

    test('源目录不存在或缺少核心数据时跳过迁移', () {
      final root = Directory.systemTemp.createTempSync('merdian_migrate_empty_');
      addTearDown(() => root.deleteSync(recursive: true));

      final missingLegacy = _join(root.path, 'no-such-dir');
      final target = _join(root.path, 'appdata');
      expect(
        migrateLegacyPortableDataIfNeeded(
          targetDirPath: target,
          legacyPortableDirPath: missingLegacy,
        ),
        isFalse,
      );

      final emptyLegacy = Directory(_join(root.path, 'empty-legacy'))
        ..createSync(recursive: true);
      File(_join(emptyLegacy.path, 'unrelated.txt')).writeAsStringSync('hi');
      expect(
        migrateLegacyPortableDataIfNeeded(
          targetDirPath: target,
          legacyPortableDirPath: emptyLegacy.path,
        ),
        isFalse,
      );
      expect(Directory(target).existsSync(), isFalse);
    });
  });
}
