import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/engine/core_download_service.dart';
import 'package:meridian/core/engine/subprocess_engine.dart';
import 'package:meridian/core/models/app_settings.dart';

/// 核心管理相关的纯逻辑测试。
///
/// 覆盖两块改动：
///   1. 核心探测不再扫描 PATH / 系统安装目录，只认显式路径与托管目录；
///   2. 版本比较与发布通道筛选的正确性。
///
/// 不涉及网络：`fetchLatest` 依赖 GitHub API，这里只测本地可判定的部分。
void main() {
  group('核心探测不再自动扫描系统', () {
    test('无自定义路径且无托管目录时返回 null', () {
      // 即便本机 PATH 里真的装了 sing-box，也不应该被找到。
      expect(
        SubprocessSingBoxEngine.resolveBinaryPath(
          customPath: '',
          managedDir: '',
        ),
        isNull,
      );
    });

    test('托管目录不存在时返回 null', () {
      expect(
        SubprocessSingBoxEngine.resolveBinaryPath(
          customPath: '',
          managedDir: '/nonexistent/merdian/core',
        ),
        isNull,
      );
    });

    test('不存在的自定义路径被忽略', () {
      expect(
        SubprocessSingBoxEngine.resolveBinaryPath(
          customPath: 'C:/nope/sing-box.exe',
          managedDir: '',
        ),
        isNull,
      );
    });
  });

  group('版本比较', () {
    final service = CoreDownloadService();

    CoreRelease release(String version) => CoreRelease(
          tag: 'v$version',
          version: version,
          channel: CoreChannel.release,
          publishedAt: null,
          htmlUrl: '',
        );

    test('主版本更高时判定有更新', () {
      expect(
        service.compareVersion('1.14.6', release('1.15.0')),
        CoreUpdateStatus.updateAvailable,
      );
    });

    test('完全相同判定已是最新', () {
      expect(
        service.compareVersion('1.14.6', release('1.14.6')),
        CoreUpdateStatus.upToDate,
      );
    });

    test('本地版本更高不提示更新', () {
      expect(
        service.compareVersion('1.16.0', release('1.14.6')),
        CoreUpdateStatus.upToDate,
      );
    });

    test('未安装时判定需要下载', () {
      expect(
        service.compareVersion('', release('1.14.6')),
        CoreUpdateStatus.updateAvailable,
      );
    });

    test('alpha 版本小于同号稳定版', () {
      expect(
        service.compareVersion('1.15.0-alpha.3', release('1.15.0')),
        CoreUpdateStatus.updateAvailable,
      );
    });

    test('远端为空时状态未知', () {
      expect(
        service.compareVersion('1.14.6', null),
        CoreUpdateStatus.unknown,
      );
    });

    test('带 v 前缀的版本也能正确比较', () {
      expect(
        service.compareVersion('v1.14.6', release('1.14.10')),
        CoreUpdateStatus.updateAvailable,
      );
    });
  });

  group('发布通道', () {
    test('通道标识与展示名齐备', () {
      expect(CoreChannel.release.id, 'release');
      expect(CoreChannel.alpha.id, 'alpha');
      expect(CoreChannel.release.label, 'Release');
      expect(CoreChannel.alpha.label, 'Alpha');
      // 两个通道都要有说明文案，供下载页展示
      for (final channel in CoreChannel.values) {
        expect(channel.description, isNotEmpty);
      }
    });

    test('默认仓库为官方地址', () {
      expect(CoreDownloadService.defaultRepo, 'SagerNet/sing-box');
    });

    test('产物文件名包含版本号与平台标识', () {
      final name = CoreDownloadService.assetName('1.14.6');
      expect(name, contains('1.14.6'));
      expect(name, contains('sing-box'));
      // 桌面平台必须是压缩包
      expect(name.endsWith('.zip') || name.endsWith('.tar.gz'), isTrue);
    });
  });

  group('核心来源设置', () {
    test('默认留空表示使用官方仓库', () {
      expect(const AppSettings().coreRepo, isEmpty);
    });

    test('copyWith 可写入自定义仓库', () {
      const settings = AppSettings();
      final updated = settings.copyWith(coreRepo: 'myorg/sing-box-mirror');
      expect(updated.coreRepo, 'myorg/sing-box-mirror');
      // 其余字段不受影响
      expect(updated.mixedPort, settings.mixedPort);
      expect(updated.routingMode, settings.routingMode);
    });

    test('序列化能保留自定义仓库', () {
      const settings = AppSettings(coreRepo: 'myorg/fork');
      final restored = AppSettings.fromJson(settings.toJson());
      expect(restored.coreRepo, 'myorg/fork');
    });
  });

  group('下载进度', () {
    test('总量为 0 时比率归零且不除零', () {
      const progress = CoreDownloadProgress(receivedBytes: 100, totalBytes: 0);
      expect(progress.ratio, 0);
      expect(progress.label, '100 B');
    });

    test('比率在 0~1 之间且有可读文案', () {
      const progress = CoreDownloadProgress(
        receivedBytes: 512 * 1024,
        totalBytes: 1024 * 1024,
      );
      expect(progress.ratio, closeTo(0.5, 0.001));
      expect(progress.label, contains('512.0 KB'));
      expect(progress.label, contains('1.0 MB'));
    });
  });

  group('发布信息来源', () {
    test('两种来源都有明确标识', () {
      expect(CoreReleaseSource.values, hasLength(2));
      expect(CoreReleaseSource.api.name, 'api');
      expect(CoreReleaseSource.htmlFallback.name, 'htmlFallback');
    });

    test('通道区分逻辑：alpha 含 prerelease 关键字', () {
      // 与 _fetchFromHtml 中的判定保持一致：
      // 含 alpha 的归 Alpha 通道，其余归 Release 通道。
      bool isAlpha(String tag) => tag.toLowerCase().contains('alpha');
      expect(isAlpha('v1.15.0-alpha.16'), isTrue);
      expect(isAlpha('v1.14.7'), isFalse);
      expect(isAlpha('v1.15.0-beta.1'), isFalse);
    });
  });

}
