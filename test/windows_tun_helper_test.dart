import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/core/tun/windows_tun_helper.dart';
import 'package:meridian/state/app_controller.dart';

/// 固定测试目录：`testWidgets` 里创建临时目录可能挂起，README 已记录。
Directory _tempDir(String name) {
  final dir = Directory('${Directory.systemTemp.path}/meridian_win_tun_$name');
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  dir.createSync(recursive: true);
  return dir;
}

void _deleteDir(Directory dir) {
  if (dir.existsSync()) dir.deleteSync(recursive: true);
}

/// 直接写 pid 文件前先建好 tun-helper 子目录（正常情况下由 start 创建）。
void _writePid(WindowsTunHelper helper, String workDir, String value) {
  Directory(helper.privilegedDir(workDir)).createSync(recursive: true);
  File(helper.pidPathFor(workDir)).writeAsStringSync(value);
}

void main() {
  group('WindowsTunHelper 启动协议', () {
    test('用户取消 UAC 时抛出清晰的中文错误', () async {
      final dir = _tempDir('cancel');
      addTearDown(() => _deleteDir(dir));

      final helper = WindowsTunHelper(
        helperPath: r'C:\fake\meridian-tun-helper.exe',
        launcher:
            ({
              required String executable,
              required List<String> arguments,
              required String workingDirectory,
            }) => const WindowsTunLaunchResult(code: 5, lastError: 1223),
        processAliveProbe: (_) => false,
        pollInterval: const Duration(milliseconds: 5),
        readyTimeout: const Duration(milliseconds: 100),
      );

      await expectLater(
        helper.start(workDir: dir.path, configJson: '{"log":{}}'),
        throwsA(
          predicate<Object>(
            (error) => '$error'.contains('已取消 Windows 管理员（UAC）授权'),
          ),
        ),
      );
    });

    test('成功启动时写入配置并等待 .ready', () async {
      final dir = _tempDir('ready');
      addTearDown(() => _deleteDir(dir));

      late String launchedExecutable;
      final helper = WindowsTunHelper(
        helperPath: r'C:\fake\meridian-tun-helper.exe',
        launcher:
            ({
              required String executable,
              required List<String> arguments,
              required String workingDirectory,
            }) {
              launchedExecutable = executable;
              // 模拟提权助手：sing-box 启动成功后写 .ready。
              File('$workingDirectory\\tun-helper.ready').writeAsStringSync('ok');
              return const WindowsTunLaunchResult(code: 42);
            },
        processAliveProbe: (_) => true,
        pollInterval: const Duration(milliseconds: 5),
        readyTimeout: const Duration(seconds: 1),
      );

      final logPath = await helper.start(
        workDir: dir.path,
        configJson: '{"log":{"level":"info"}}',
      );

      expect(launchedExecutable, r'C:\fake\meridian-tun-helper.exe');
      expect(File(helper.configPathFor(dir.path)).readAsStringSync(), contains('"level":"info"'));
      expect(logPath, helper.logPathFor(dir.path));
    });

    test('清理上一次崩溃遗留的 pid 文件，不会误判启动失败', () async {
      final dir = _tempDir('stale_pid');
      addTearDown(() => _deleteDir(dir));

      final helper = WindowsTunHelper(
        helperPath: r'C:\fake\meridian-tun-helper.exe',
        launcher:
            ({
              required String executable,
              required List<String> arguments,
              required String workingDirectory,
            }) {
              // 模拟助手启动：先写自己的 pid，稍后才写 .ready。期间旧 pid
              // 已经失效，若没清理就会被误判成「启动即退出」。
              Timer(const Duration(milliseconds: 10), () {
                File('$workingDirectory\\tun-helper.pid').writeAsStringSync(
                  '999999',
                );
              });
              final readyTimer = Timer(
                const Duration(milliseconds: 30),
                () => File(
                  '$workingDirectory\\tun-helper.ready',
                ).writeAsStringSync('ok'),
              );
              addTearDown(readyTimer.cancel);
              return const WindowsTunLaunchResult(code: 42);
            },
        // 旧 pid（888888）已失效，新 pid（999999）视为存活。
        processAliveProbe: (helperPid) => helperPid == 999999,
        pollInterval: const Duration(milliseconds: 5),
        readyTimeout: const Duration(seconds: 1),
      );
      _writePid(helper, dir.path, '888888');

      final logPath = await helper.start(
        workDir: dir.path,
        configJson: '{}',
      );

      expect(logPath, helper.logPathFor(dir.path));
      expect(File(helper.pidPathFor(dir.path)).readAsStringSync(), '999999');
    });

    test('启动失败时把 .err 内容原样抛出', () async {
      final dir = _tempDir('err');
      addTearDown(() => _deleteDir(dir));

      final helper = WindowsTunHelper(
        helperPath: r'C:\fake\meridian-tun-helper.exe',
        launcher:
            ({
              required String executable,
              required List<String> arguments,
              required String workingDirectory,
            }) {
              File(
                '$workingDirectory\\tun-helper.err',
              ).writeAsStringSync('tunhelper: start sing-box: invalid config');
              return const WindowsTunLaunchResult(code: 42);
            },
        processAliveProbe: (_) => false,
        pollInterval: const Duration(milliseconds: 5),
        readyTimeout: const Duration(seconds: 1),
      );

      await expectLater(
        helper.start(workDir: dir.path, configJson: '{}'),
        throwsA(
          predicate<Object>(
            (error) => '$error'.contains('invalid config'),
          ),
        ),
      );
    });

    test('就绪超时且没有错误文件时抛出超时', () async {
      final dir = _tempDir('timeout');
      addTearDown(() => _deleteDir(dir));

      final helper = WindowsTunHelper(
        helperPath: r'C:\fake\meridian-tun-helper.exe',
        launcher:
            ({
              required String executable,
              required List<String> arguments,
              required String workingDirectory,
            }) => const WindowsTunLaunchResult(code: 42),
        processAliveProbe: (_) => true,
        pollInterval: const Duration(milliseconds: 5),
        readyTimeout: const Duration(milliseconds: 60),
      );

      await expectLater(
        helper.start(workDir: dir.path, configJson: '{}'),
        throwsA(predicate<Object>((error) => '$error'.contains('超时'))),
      );
    });
  });

  group('WindowsTunHelper 停止 / 热重载协议', () {
    test('stop 通过 .stop 哨兵让助手退出，并清理控制文件', () async {
      final dir = _tempDir('stop');
      addTearDown(() => _deleteDir(dir));

      final helper = WindowsTunHelper(
        helperPath: r'C:\fake\meridian-tun-helper.exe',
        processAliveProbe: (_) => true,
        pollInterval: const Duration(milliseconds: 5),
        stopTimeout: const Duration(seconds: 1),
      );
      _writePid(helper, dir.path, '4242');

      var sawStopSentinel = false;
      final timer = Timer.periodic(const Duration(milliseconds: 10), (timer) {
        if (File(helper.stopPathFor(dir.path)).existsSync()) {
          sawStopSentinel = true;
          timer.cancel();
          // 模拟提权助手收尾：删除 pid 文件后退出。
          File(helper.pidPathFor(dir.path)).deleteSync();
        }
      });
      addTearDown(timer.cancel);

      await helper.stop(dir.path);

      expect(sawStopSentinel, isTrue);
      expect(File(helper.pidPathFor(dir.path)).existsSync(), isFalse);
      expect(File(helper.stopPathFor(dir.path)).existsSync(), isFalse);
    });

    test('stop 在助手已退出时只做清理，不写哨兵', () async {
      final dir = _tempDir('stop_dead');
      addTearDown(() => _deleteDir(dir));

      final helper = WindowsTunHelper(
        helperPath: r'C:\fake\meridian-tun-helper.exe',
        processAliveProbe: (_) => false,
        pollInterval: const Duration(milliseconds: 5),
      );
      _writePid(helper, dir.path, '4242');
      File(helper.readyPathFor(dir.path)).writeAsStringSync('ok');

      await helper.stop(dir.path);

      expect(File(helper.stopPathFor(dir.path)).existsSync(), isFalse);
      expect(File(helper.readyPathFor(dir.path)).existsSync(), isFalse);
    });

    test('reload 写新配置并等待 .reload.result 的 ok', () async {
      final dir = _tempDir('reload_ok');
      addTearDown(() => _deleteDir(dir));

      final helper = WindowsTunHelper(
        helperPath: r'C:\fake\meridian-tun-helper.exe',
        processAliveProbe: (_) => true,
        pollInterval: const Duration(milliseconds: 5),
        reloadTimeout: const Duration(seconds: 1),
      );
      _writePid(helper, dir.path, '4242');

      final timer = Timer.periodic(const Duration(milliseconds: 10), (timer) {
        final sentinel = File(helper.reloadPathFor(dir.path));
        if (!sentinel.existsSync()) return;
        timer.cancel();
        // 模拟助手：读到哨兵后写结果并删除哨兵。
        File(
          helper.reloadResultPathFor(dir.path),
        ).writeAsStringSync('ok');
        sentinel.deleteSync();
      });
      addTearDown(timer.cancel);

      await helper.reload(workDir: dir.path, configJson: '{"log":{}}');

      expect(
        File(helper.configPathFor(dir.path)).readAsStringSync(),
        '{"log":{}}',
      );
      expect(File(helper.reloadPathFor(dir.path)).existsSync(), isFalse);
      expect(File(helper.reloadResultPathFor(dir.path)).existsSync(), isFalse);
    });

    test('reload 把 err: 结果转换成异常', () async {
      final dir = _tempDir('reload_err');
      addTearDown(() => _deleteDir(dir));

      final helper = WindowsTunHelper(
        helperPath: r'C:\fake\meridian-tun-helper.exe',
        processAliveProbe: (_) => true,
        pollInterval: const Duration(milliseconds: 5),
        reloadTimeout: const Duration(seconds: 1),
      );
      _writePid(helper, dir.path, '4242');

      final timer = Timer.periodic(const Duration(milliseconds: 10), (timer) {
        final sentinel = File(helper.reloadPathFor(dir.path));
        if (!sentinel.existsSync()) return;
        timer.cancel();
        File(
          helper.reloadResultPathFor(dir.path),
        ).writeAsStringSync('err:bad outbound tag');
        sentinel.deleteSync();
      });
      addTearDown(timer.cancel);

      await expectLater(
        helper.reload(workDir: dir.path, configJson: '{}'),
        throwsA(
          predicate<Object>((error) => '$error'.contains('bad outbound tag')),
        ),
      );
    });

    test('reload 在助手退出后立即失败，避免无限等待', () async {
      final dir = _tempDir('reload_dead');
      addTearDown(() => _deleteDir(dir));

      final helper = WindowsTunHelper(
        helperPath: r'C:\fake\meridian-tun-helper.exe',
        processAliveProbe: (_) => false,
        pollInterval: const Duration(milliseconds: 5),
        reloadTimeout: const Duration(seconds: 1),
      );
      _writePid(helper, dir.path, '4242');

      await expectLater(
        helper.reload(workDir: dir.path, configJson: '{}'),
        throwsA(predicate<Object>((error) => '$error'.contains('已退出'))),
      );
    });
  });

  group('WindowsTunHelper 基础能力', () {
    test('isCurrentProcessElevated 使用注入的探测函数', () {
      expect(
        WindowsTunHelper(elevationProbe: () => true).isCurrentProcessElevated(),
        isTrue,
      );
      expect(
        WindowsTunHelper(elevationProbe: () => false).isCurrentProcessElevated(),
        isFalse,
      );
    });

    test('privilegedDir 与各控制文件都位于 tun-helper 子目录', () {
      final helper = WindowsTunHelper(helperPath: 'x');
      expect(helper.privilegedDir(r'C:\runtime'), r'C:\runtime\tun-helper');
      expect(
        helper.configPathFor(r'C:\runtime'),
        r'C:\runtime\tun-helper\tun-config.json',
      );
      expect(
        helper.reloadResultPathFor(r'C:\runtime'),
        r'C:\runtime\tun-helper\tun-helper.reload.result',
      );
    });

    test('ShellExecuteW 返回值大于 32 才算成功', () {
      expect(const WindowsTunLaunchResult(code: 42).succeeded, isTrue);
      expect(const WindowsTunLaunchResult(code: 33).succeeded, isTrue);
      expect(const WindowsTunLaunchResult(code: 32).succeeded, isFalse);
      expect(const WindowsTunLaunchResult(code: 0).succeeded, isFalse);
    });
  });

  group('AppController Windows TUN 接线', () {
    test('未提权且未连接时开启 TUN 会提示将弹出 UAC', () async {
      if (!Platform.isWindows) return;
      final dir = _tempDir('controller_uac_banner');
      final controller = AppController(
        storage: StorageService(overrideBaseDir: dir.path),
        windowsTunHelper: WindowsTunHelper(
          helperPath: 'unused.exe',
          elevationProbe: () => false,
          processAliveProbe: (_) => false,
          launcher:
              ({
                required String executable,
                required List<String> arguments,
                required String workingDirectory,
              }) => const WindowsTunLaunchResult(code: 42),
        ),
      );
      addTearDown(() {
        controller.dispose();
        _deleteDir(dir);
      });

      await controller.toggleTunMode(true);

      expect(controller.settings.tunEnabled, isTrue);
      expect(controller.infoBanner, contains('UAC'));
      expect(controller.isConnected, isFalse);
    });

    test('已提权时不再提示 UAC', () async {
      if (!Platform.isWindows) return;
      final dir = _tempDir('controller_admin_banner');
      final controller = AppController(
        storage: StorageService(overrideBaseDir: dir.path),
        windowsTunHelper: WindowsTunHelper(
          helperPath: 'unused.exe',
          elevationProbe: () => true,
        ),
      );
      addTearDown(() {
        controller.dispose();
        _deleteDir(dir);
      });

      await controller.toggleTunMode(true);

      expect(controller.settings.tunEnabled, isTrue);
      expect(controller.infoBanner, isNot(contains('UAC')));
      expect(controller.infoBanner, contains('管理员权限'));
    });
  });
}
