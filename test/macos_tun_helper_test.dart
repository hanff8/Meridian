import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/tun/macos_tun_helper.dart';

ProcessResult _ok() => ProcessResult(1, 0, '', '');

void main() {
  group('setuid-root 解析', () {
    test('八进制 mode 104755 / 106755 都识别为 setuid', () {
      expect(
        MacosTunHelper.parseSetuidRootStat('Regular File|0|0|104755'),
        isTrue,
      );
      expect(
        MacosTunHelper.parseSetuidRootStat('Regular File|0|0|106755'),
        isTrue,
      );
      // 100755 没有 setuid 位；若按十进制解析 104755 会误判。
      expect(
        MacosTunHelper.parseSetuidRootStat('Regular File|0|0|100755'),
        isFalse,
      );
    });

    test('拒绝符号链接、非 root 与非零 gid', () {
      expect(
        MacosTunHelper.parseSetuidRootStat('Symbolic Link|0|0|104755'),
        isFalse,
      );
      expect(
        MacosTunHelper.parseSetuidRootStat('Regular File|501|0|104755'),
        isFalse,
      );
      expect(
        MacosTunHelper.parseSetuidRootStat('Regular File|0|20|104755'),
        isFalse,
      );
    });
  });

  test('mtime 更新但内容摘要一致时仍视为已安装有效', () async {
    final root = Directory.systemTemp.createTempSync('merdian_tun_digest_');
    addTearDown(() => root.deleteSync(recursive: true));
    final bundled = File('${root.path}/bundled-helper')
      ..writeAsStringSync('same-helper-binary');
    final installed = File('${root.path}/bin/meridian-tun-helper');
    installed.parent.createSync(recursive: true);
    await bundled.copy(installed.path);
    // 安装副本的 mtime 更新；旧实现会因此要求重新授权。
    installed.setLastModifiedSync(
      DateTime.now().add(const Duration(days: 1)),
    );

    final helper = MacosTunHelper(
      helperPath: bundled.path,
      statRunner: (_) async =>
          ProcessResult(1, 0, 'Regular File|0|0|104755', ''),
    );
    expect(await helper.isInstalledHelperValid(root.path), isTrue);

    installed.writeAsStringSync('different-helper-binary');
    expect(await helper.isInstalledHelperValid(root.path), isFalse);
  });

  group('reload 哨兵协议', () {
    test('连续 3 次热重载不触发管理员授权', () async {
      final workDir = Directory.systemTemp.createTempSync('merdian_tun_reload_');
      addTearDown(() => workDir.deleteSync(recursive: true));
      final helper = MacosTunHelper(
        processRunner: (_, _) async => _ok(),
        processAliveProbe: (_) => true,
        adminRunner: (_) async {
          fail('reload 不应调用管理员授权');
        },
        reloadTimeout: const Duration(seconds: 2),
        pollInterval: const Duration(milliseconds: 5),
      );
      Directory(helper.privilegedDir(workDir.path)).createSync(recursive: true);
      File(helper.pidPathFor(workDir.path)).writeAsStringSync('12345');

      for (var i = 0; i < 3; i++) {
        final timer = Timer.periodic(const Duration(milliseconds: 5), (timer) {
          final sentinel = File(helper.reloadPathFor(workDir.path));
          if (!sentinel.existsSync()) return;
          File(
            helper.reloadResultPathFor(workDir.path),
          ).writeAsStringSync('ok');
          timer.cancel();
        });
        try {
          await helper.reload(workDir: workDir.path, configJson: '{"run":$i}');
        } finally {
          timer.cancel();
        }
        expect(
          File(helper.reloadResultPathFor(workDir.path)).existsSync(),
          isFalse,
        );
      }
    });

    test('助手进程已退出时抛出可识别的「已退出」异常', () async {
      final workDir = Directory.systemTemp.createTempSync('merdian_tun_dead_');
      addTearDown(() => workDir.deleteSync(recursive: true));
      final helper = MacosTunHelper(
        processRunner: (_, _) async => _ok(),
        processAliveProbe: (_) => false,
        adminRunner: (_) async => _ok(),
      );
      Directory(helper.privilegedDir(workDir.path)).createSync(recursive: true);
      File(helper.pidPathFor(workDir.path)).writeAsStringSync('12345');

      await expectLater(
        helper.reload(workDir: workDir.path, configJson: '{}'),
        throwsA(
          predicate(
            (Object error) => '$error'.contains('已退出'),
            '包含「已退出」',
          ),
        ),
      );
    });
  });
}
