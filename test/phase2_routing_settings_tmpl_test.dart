import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:meridian/core/deploy/openwrt_deployer.dart';
import 'package:meridian/core/engine/core_download_service.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/deploy_settings.dart';
import 'package:meridian/core/models/dns_route_options.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/platform/windows_autostart.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/settings_screen.dart';
import 'package:meridian/ui/screens/template_deploy/template_deploy_chrome.dart';
import 'package:meridian/ui/screens/template_deploy_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/per_app_proxy_dialog.dart';
import 'package:meridian/ui/widgets/route_strategy_panel.dart';

/// 第二阶段（2.6 / 2.7 / 2.8）新增能力的回归测试。
///
/// 覆盖：
///   * `.srs` 规则集预设与规则编辑器可选 tag；
///   * Android 分应用代理选择弹窗；
///   * Windows 开机自启动的纯 Dart 实现；
///   * 核心下载的 SHA256 校验、备份与回滚；
///   * OpenWrt 多设备预设、连通性测试、备份开关与日志读取；
///   * 设置页四组折叠区域与移动端差异；
///   * 「模板与部署」一体化三段页签与保存为本地配置文件。

String _tmpDir(String name) {
  final dir = Directory('${Directory.systemTemp.path}/merdian_p2_$name');
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  dir.createSync(recursive: true);
  return dir.path;
}

Future<void> _settle(WidgetTester tester, {int rounds = 12}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await tester.pump(const Duration(milliseconds: 60));
  }
}

ProfileEntry _profile() => ProfileEntry(
  id: 'p1',
  name: '原配置',
  kind: ProfileKind.localConfig,
  updatedAt: DateTime(2026, 1, 1),
  rawSingBoxJson: jsonEncode({
    'outbounds': [
      {'type': 'direct', 'tag': 'direct'},
    ],
    'route': {'final': 'direct'},
  }),
);

class _FakeProcessRunner implements ProcessRunner {
  // ignore: library_private_types_in_public_api
  final List<(String, List<String>, String?)> calls = [];

  final Map<int, ProcessResult> _responses = {};

  void respondAt(
    int index, {
    int exitCode = 0,
    String stdout = '',
    String stderr = '',
  }) {
    _responses[index] = ProcessResult(index + 1, exitCode, stdout, stderr);
  }

  @override
  Future<ProcessResult> run(
    String executable,
    List<String> args, {
    String? stdin,
    Map<String, String>? environment,
  }) async {
    final index = calls.length;
    calls.add((executable, List<String>.unmodifiable(args), stdin));
    return _responses[index] ?? ProcessResult(index + 1, 0, '', '');
  }
}

void main() {
  group('规则集预设', () {
    test('四个官方 .srs 预设的 tag 与 URL 完整', () {
      expect(kSingBoxRuleSetPresets, hasLength(4));
      final byTag = {
        for (final preset in kSingBoxRuleSetPresets) preset.tag: preset,
      };
      expect(
        byTag.keys,
        containsAll(<String>[
          'geosite-cn',
          'geoip-cn',
          'category-ads-all',
          'geosite-geolocation-!cn',
        ]),
      );
      expect(
        byTag['geosite-cn']!.url,
        'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs',
      );
      expect(
        byTag['geoip-cn']!.url,
        'https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs',
      );
      expect(
        byTag['category-ads-all']!.url,
        contains('geosite-category-ads-all.srs'),
      );
      expect(
        byTag['geosite-geolocation-!cn']!.url,
        contains('geosite-geolocation-!cn.srs'),
      );
      for (final preset in kSingBoxRuleSetPresets) {
        expect(preset.label, isNotEmpty);
        expect(preset.description, isNotEmpty);
        expect(preset.url, startsWith('https://'));
      }
    });

    test('findRuleSetPreset 忽略空白并返回 null 表示未知 tag', () {
      expect(findRuleSetPreset(' geosite-cn ')?.tag, 'geosite-cn');
      expect(findRuleSetPreset('custom-set'), isNull);
    });

    test('presetRuleSetEntry 生成已启用的 remote binary 规则集', () {
      final preset = findRuleSetPreset('geoip-cn')!;
      final entry = presetRuleSetEntry(preset, id: 'fixed-id');
      expect(entry.id, 'fixed-id');
      expect(entry.tag, 'geoip-cn');
      expect(entry.type, RouteRuleSetType.remote);
      expect(entry.format, RouteRuleSetFormat.binary);
      expect(entry.url, preset.url);
      expect(entry.enabled, isTrue);
    });
  });

  group('Windows 开机自启动', () {
    test('开启写入 HKCU Run，关闭删除同名值', () async {
      final calls = <(String, List<String>)>[];
      final autostart = WindowsAutostart(
        debugIsWindows: true,
        runner: (executable, args) async {
          calls.add((executable, List<String>.of(args)));
          return ProcessResult(1, 0, '', '');
        },
      );

      expect(
        await autostart.setEnabled(
          true,
          executablePath: r'C:\Apps\Meridian.exe',
        ),
        isTrue,
      );
      expect(calls.first.$1, 'reg');
      expect(
        calls.first.$2,
        containsAllInOrder(<String>[
          'add',
          WindowsAutostart.registryKey,
          '/v',
          WindowsAutostart.valueName,
          '/t',
          'REG_SZ',
          '/d',
          r'"C:\Apps\Meridian.exe"',
          '/f',
        ]),
      );

      expect(await autostart.setEnabled(false), isTrue);
      expect(
        calls.last.$2,
        containsAllInOrder(<String>[
          'delete',
          WindowsAutostart.registryKey,
          '/v',
          WindowsAutostart.valueName,
          '/f',
        ]),
      );
    });

    test('关闭时值不存在（reg 返回 unable to find）也视为成功', () async {
      final autostart = WindowsAutostart(
        debugIsWindows: true,
        runner: (_, _) async => ProcessResult(
          1,
          1,
          '',
          'ERROR: Unable to find the specified registry key or value.',
        ),
      );
      expect(await autostart.setEnabled(false), isTrue);
    });

    test('非 Windows 宿主完全 no-op', () async {
      var called = false;
      final autostart = WindowsAutostart(
        debugIsWindows: false,
        runner: (_, _) async {
          called = true;
          return ProcessResult(1, 0, '', '');
        },
      );
      expect(autostart.isSupported, isFalse);
      expect(await autostart.setEnabled(true), isFalse);
      expect(await autostart.registeredCommand(), isNull);
      expect(called, isFalse);
    });

    test('registeredCommand 解析 REG_SZ 并去掉引号', () async {
      final autostart = WindowsAutostart(
        debugIsWindows: true,
        runner: (_, _) async => ProcessResult(
          1,
          0,
          'HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run\n'
              '    Meridian    REG_SZ    "C:\\Apps\\Meridian.exe"\n',
          '',
        ),
      );
      expect(await autostart.registeredCommand(), r'C:\Apps\Meridian.exe');
    });
  });

  group('核心下载校验、备份与回滚', () {
    test('parseChecksumText 优先匹配目标文件，其次回退唯一摘要', () {
      const asset = 'sing-box-1.14.6-windows-amd64.zip';
      final text =
          '''
aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  other.zip
bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb  $asset
''';
      expect(CoreDownloadService.parseChecksumText(text, asset), 'b' * 64);
      // 单行只有摘要（.sha256 文件）时也接受。
      expect(
        CoreDownloadService.parseChecksumText('${'c' * 64}\n', asset),
        'c' * 64,
      );
      expect(
        CoreDownloadService.parseChecksumText('not a hash', asset),
        isNull,
      );
    });

    test('sha256OfBytes 与标准向量一致', () {
      expect(
        CoreDownloadService.sha256OfBytes(utf8.encode('abc')),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });

    test('镜像前缀拼接不会重复或漏斜杠', () {
      final service = CoreDownloadService();
      addTearDown(service.dispose);
      const url = 'https://github.com/SagerNet/sing-box/releases/x';
      expect(service.applyMirror(url), url);
      service.mirrorPrefix = 'https://ghproxy.net/';
      expect(service.applyMirror(url), 'https://ghproxy.net/$url');
      service.mirrorPrefix = 'https://ghproxy.net';
      expect(service.applyMirror(url), 'https://ghproxy.net/$url');
      service.mirrorPrefix = '';
      expect(service.applyMirror(url), url);
    });

    test('SHA256 不匹配时快速失败且旧核心完全不动', () async {
      final dir = _tmpDir('sha_mismatch');
      addTearDown(() {
        try {
          Directory(dir).deleteSync(recursive: true);
        } catch (_) {}
      });
      final binaryName = Platform.isWindows ? 'sing-box.exe' : 'sing-box';
      final binary = File('$dir/$binaryName')..writeAsStringSync('old-core');

      final payload = utf8.encode('fake archive payload');
      final client = MockClient((request) async {
        if (request.url.path.endsWith('checksums.txt') ||
            request.url.path.endsWith('.sha256')) {
          return http.Response('', 404);
        }
        return http.Response.bytes(payload, 200);
      });
      final service = CoreDownloadService(client: client);
      addTearDown(service.dispose);

      final release = CoreRelease(
        tag: 'v1.14.6',
        version: '1.14.6',
        channel: CoreChannel.release,
        publishedAt: null,
        htmlUrl: '',
      );

      await expectLater(
        service.downloadWithReceipt(
          release: release,
          managedDir: dir,
          expectedSha256: '0' * 64,
        ),
        throwsA(isA<HttpException>()),
      );
      expect(binary.readAsStringSync(), 'old-core');
      expect(
        service.lastComputedSha256,
        CoreDownloadService.sha256OfBytes(payload),
      );
      // 临时归档在失败时被清理。
      expect(
        Directory(dir).listSync().whereType<File>().any(
          (file) => file.path.contains('_download_'),
        ),
        isFalse,
      );
    });

    test('hasBackup / rollback 从 .bak 原子恢复上一版本', () async {
      final dir = _tmpDir('rollback');
      addTearDown(() {
        try {
          Directory(dir).deleteSync(recursive: true);
        } catch (_) {}
      });
      final binaryName = Platform.isWindows ? 'sing-box.exe' : 'sing-box';
      final binary = File('$dir/$binaryName')..writeAsStringSync('new-core');
      File(
        '$dir/$binaryName${CoreDownloadService.backupSuffix}',
      ).writeAsStringSync('old-core');

      final service = CoreDownloadService();
      addTearDown(service.dispose);

      expect(service.managedBinaryPath(dir), binary.path);
      expect(service.hasBackup(dir), isTrue);

      final restored = await service.rollback(dir);
      expect(restored, binary.path);
      expect(binary.readAsStringSync(), 'old-core');
      expect(
        File(
          '${binary.path}${CoreDownloadService.backupSuffix}.json',
        ).existsSync(),
        isTrue,
      );
    });

    test('没有备份时 rollback 返回 null', () async {
      final dir = _tmpDir('no_backup');
      addTearDown(() {
        try {
          Directory(dir).deleteSync(recursive: true);
        } catch (_) {}
      });
      final service = CoreDownloadService();
      addTearDown(service.dispose);
      expect(service.hasBackup(dir), isFalse);
      expect(await service.rollback(dir), isNull);
    });
  });

  group('OpenWrt 多设备部署', () {
    test('部署设置 JSON 往返保留预设与密码', () {
      const settings = OpenWrtDeploySettings(
        host: '192.168.1.2',
        presets: [
          OpenWrtDevicePreset(
            id: 'home',
            name: '家里',
            host: '192.168.1.2',
            password: 'unit-test-password',
            autoBackup: false,
          ),
          OpenWrtDevicePreset(id: 'office', name: '公司', host: '10.0.0.1'),
        ],
        activePresetId: 'home',
      );
      final restored = OpenWrtDeploySettings.fromJson(settings.toJson());
      expect(restored.presets, hasLength(2));
      expect(restored.activePresetId, 'home');
      expect(restored.presets.first.name, '家里');
      expect(restored.presets.first.autoBackup, isFalse);
      expect(restored.presets.last.host, '10.0.0.1');
    });

    test('testConnection 与 checkConnection 命令一致', () async {
      final runner = _FakeProcessRunner();
      final deployer = OpenWrtDeployer(
        settings: const OpenWrtDeploySettings(),
        runner: runner,
      );
      final result = await deployer.testConnection();
      expect(result.success, isTrue);
      expect(runner.calls.single.$3, isNull);
      expect(runner.calls.single.$2.last, 'echo ok');
    });

    test('recentLogs 固定读取最近 20 行并限制上限', () async {
      final runner = _FakeProcessRunner();
      final deployer = OpenWrtDeployer(
        settings: const OpenWrtDeploySettings(),
        runner: runner,
      );

      await deployer.recentLogs();
      expect(runner.calls.last.$2.last, 'logread -e sing-box | tail -n 20');

      await deployer.recentLogs(lines: 500);
      expect(runner.calls.last.$2.last, endsWith('tail -n 200'));

      await deployer.recentLogs(lines: 0);
      expect(runner.calls.last.$2.last, endsWith('tail -n 1'));
    });

    test('deployAndStart 关闭自动备份时跳过 cp 步骤', () async {
      final runner = _FakeProcessRunner();
      final deployer = OpenWrtDeployer(
        settings: const OpenWrtDeploySettings(),
        runner: runner,
      );
      final result = await deployer.deployAndStart(
        '{"log":{"level":"info"}}',
        autoBackup: false,
      );
      expect(result.success, isTrue);
      expect(runner.calls, hasLength(3));
      final commands = runner.calls.map((call) => call.$2.last).toList();
      expect(commands[0], contains('cat >'));
      expect(commands[1], contains('python3 -m json.tool'));
      expect(commands[2], contains('/etc/init.d/sing-box restart'));
      expect(commands.any((command) => command.contains('cp -f')), isFalse);
    });

    test('serviceState 解析重启后的服务状态', () async {
      final runner = _FakeProcessRunner()
        ..respondAt(0, stdout: 'sing-box is running with pid 1234');
      final deployer = OpenWrtDeployer(
        settings: const OpenWrtDeploySettings(),
        runner: runner,
      );
      expect(await deployer.serviceState(), OpenWrtServiceState.running);
    });
  });

  group('分应用代理选择弹窗', () {
    testWidgets('搜索、系统应用过滤与确定写回包名列表', (tester) async {
      AppSettings.debugPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppSettings.debugPlatformOverride = null);

      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final controller = AppController(
        storage: StorageService(overrideBaseDir: _tmpDir('per_app_dialog')),
      );
      addTearDown(controller.dispose);

      const apps = <Map<String, dynamic>>[
        {
          'name': '微信',
          'packageName': 'com.tencent.mm',
          'isSystem': false,
          'iconBase64': '',
        },
        {
          'name': 'Chrome',
          'packageName': 'com.android.chrome',
          'isSystem': false,
          'iconBase64': '',
        },
        {
          'name': '设置',
          'packageName': 'com.android.settings',
          'isSystem': true,
          'iconBase64': '',
        },
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => PerAppProxyDialog(
                    controller: controller,
                    injectedApps: apps,
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      expect(find.text('选择分应用代理应用'), findsOneWidget);
      // 系统应用默认被过滤。
      expect(find.text('设置'), findsNothing);
      expect(find.text('微信'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, '搜索应用名或包名'),
        'chrome',
      );
      await tester.pumpAndSettle();
      expect(find.text('Chrome'), findsOneWidget);
      expect(find.text('微信'), findsNothing);

      await tester.tap(find.byType(CheckboxListTile).first);
      await tester.pumpAndSettle();
      expect(find.text('已选 1 个'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '确定'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();

      expect(controller.settings.perAppProxyPackages, ['com.android.chrome']);
      expect(tester.takeException(), isNull);
    });
  });

  group('设置页分组与移动端差异', () {
    Future<void> pumpSettings(
      WidgetTester tester,
      AppController controller, {
      Size size = const Size(1200, 1400),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(body: SettingsScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('桌面端四个设置分组与 Windows 专属开关可见', (tester) async {
      final controller = AppController(
        storage: StorageService(overrideBaseDir: _tmpDir('settings_desktop')),
      );
      addTearDown(controller.dispose);
      await pumpSettings(tester, controller);

      for (final title in const ['基础网络', 'TUN 模式', '内核与驱动', '测速与常规']) {
        expect(find.text(title), findsOneWidget, reason: '缺少分组 $title');
      }
      if (Platform.isWindows) {
        expect(find.text('开机自启动'), findsOneWidget);
        expect(find.text('关闭窗口时最小化到系统托盘'), findsOneWidget);
        expect(find.text('退出程序时自动还原系统代理'), findsOneWidget);
      }
      expect(find.text('核心版本管理'), findsOneWidget);
      expect(find.text('管理内核版本'), findsOneWidget);
      expect(find.text('控制面与日志'), findsOneWidget);
      expect(find.text('即时生效'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('桌面端自定义核心路径默认折叠，点击展开，已有值时初始展开', (tester) async {
      final emptyController = AppController(
        storage: StorageService(overrideBaseDir: _tmpDir('settings_paths_off')),
      );
      addTearDown(emptyController.dispose);
      await pumpSettings(tester, emptyController);

      const libLabel = '自定义 libboxcore 动态库路径 (可选，重启后生效)';
      const binLabel = '自定义外部 sing-box 可执行路径 (可选)';

      expect(find.text('高级：自定义核心路径'), findsOneWidget);
      expect(find.text(libLabel), findsNothing);
      expect(find.text(binLabel), findsNothing);

      final toggle = find.text('高级：自定义核心路径');
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      expect(find.text(libLabel), findsOneWidget);
      expect(find.text(binLabel), findsOneWidget);

      final filledDir = _tmpDir('settings_paths_on');
      final filledStorage = StorageService(overrideBaseDir: filledDir);
      final filledController = AppController(storage: filledStorage);
      addTearDown(filledController.dispose);
      await tester.runAsync(() async {
        final s = await filledStorage.loadSettings();
        await filledStorage.saveSettings(
          s.copyWith(externalBinaryPath: '/custom/sing-box'),
        );
        await filledController.initialize();
      });
      await pumpSettings(tester, filledController);

      expect(find.text(libLabel), findsOneWidget);
      expect(find.text(binLabel), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('移动端只读内核卡片且不出现桌面下载入口', (tester) async {
      AppSettings.debugPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppSettings.debugPlatformOverride = null);

      final controller = AppController(
        storage: StorageService(overrideBaseDir: _tmpDir('settings_mobile')),
      );
      addTearDown(controller.dispose);
      await pumpSettings(tester, controller, size: const Size(360, 800));

      expect(find.text('移动端内核（只读）'), findsOneWidget);
      expect(find.text('管理内核版本'), findsNothing);
      expect(find.text('开机自启动'), findsNothing);
      expect(find.text('忽略电池优化'), findsOneWidget);
      expect(find.text('网络切换（Wi-Fi / 移动数据）行为'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('模板与部署工作流', () {
    testWidgets('展示一体化三段页签与部署页设备预设/备份开关', (tester) async {
      tester.view.physicalSize = const Size(1400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final controller = AppController(
        storage: StorageService(overrideBaseDir: _tmpDir('tmpl_workflow')),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(body: TemplateDeployScreen(controller: controller)),
        ),
      );
      await _settle(tester);

      // 冗余的四步胶囊栏与页签栏已合并为一体化三步分段切换条。
      expect(find.text('配置生成器'), findsOneWidget);
      expect(find.text('路由草稿编辑'), findsOneWidget);
      expect(find.text('OpenWrt 部署'), findsOneWidget);
      expect(
        find.text('离线组装与编辑独立 config.json 草稿，不影响当前运行中的配置，确认后再导入本机或部署至 OpenWrt'),
        findsOneWidget,
      );
      expect(find.text('1. 组装配置草稿'), findsOneWidget);
      expect(find.text('2. 微调路由与策略组'), findsOneWidget);
      expect(find.text('3. 导入本机或部署路由器'), findsOneWidget);

      await tester.tap(find.text('OpenWrt 部署'));
      await _settle(tester);

      expect(find.text('设备预设'), findsOneWidget);
      expect(find.text('保存为预设'), findsOneWidget);
      expect(find.text('推送前自动备份路由器原配置'), findsOneWidget);

      expect(find.text('连通性测试'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('TemplateDeploySegmentBar 随 selectedIndex 同步激活页签', (
      tester,
    ) async {
      var selected = 0;
      late StateSetter outerSetState;
      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                outerSetState = setState;
                return TemplateDeploySegmentBar(
                  selectedIndex: selected,
                  onSelect: (index) => setState(() => selected = index),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      TabBar tabBar() => tester.widget<TabBar>(find.byType(TabBar));
      expect(tabBar().controller?.index, 0);

      outerSetState(() => selected = 2);
      await tester.pumpAndSettle();
      expect(tabBar().controller?.index, 2);

      outerSetState(() => selected = 1);
      await tester.pumpAndSettle();
      expect(tabBar().controller?.index, 1);

      expect(find.text('配置生成器'), findsOneWidget);
      expect(find.text('路由草稿编辑'), findsOneWidget);
      expect(find.text('OpenWrt 部署'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('模板与部署在 360px 窄屏下显示说明与流程提示且无溢出', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final controller = AppController(
        storage: StorageService(overrideBaseDir: _tmpDir('tmpl_mobile')),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(body: TemplateDeployScreen(controller: controller)),
        ),
      );
      await _settle(tester);

      expect(
        find.text('离线组装与编辑独立 config.json 草稿，不影响当前运行中的配置，确认后再导入本机或部署至 OpenWrt'),
        findsOneWidget,
      );
      expect(find.text('1. 组装配置草稿'), findsOneWidget);
      expect(find.text('2. 微调路由与策略组'), findsOneWidget);
      expect(find.text('3. 导入本机或部署路由器'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('保存为本地配置文件：取消勾选后不切换当前配置', (tester) async {
      tester.view.physicalSize = const Size(1400, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final dir = _tmpDir('tmpl_save_profile');
      final storage = StorageService(overrideBaseDir: dir);
      final controller = AppController(storage: storage);
      addTearDown(controller.dispose);

      await tester.runAsync(() async {
        await storage.saveProfiles([_profile()]);
        await storage.saveActiveProfileId('p1');
        await controller.initialize();
      });
      controller.templateConfig.controller.text =
          const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
            'outbounds': [
              {'type': 'direct', 'tag': 'direct'},
            ],
            'route': {'final': 'direct'},
          });

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(body: TemplateDeployScreen(controller: controller)),
        ),
      );
      await _settle(tester);

      final saveButton = find.text('保存为本地配置文件');
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pumpAndSettle();

      expect(find.text('配置名称'), findsOneWidget);
      expect(find.text('保存后立即设为当前激活配置'), findsOneWidget);

      // 取消勾选「保存后立即设为当前激活配置」。
      await tester.tap(find.text('保存后立即设为当前激活配置'));
      await tester.pumpAndSettle();

      final before = controller.profiles.length;
      final beforeActiveId = controller.activeKernelConfigId;
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      var foundSnack = false;
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 60));
        });
        await tester.pump(const Duration(milliseconds: 60));
        if (find.textContaining('未切换当前配置').evaluate().isNotEmpty) {
          foundSnack = true;
          break;
        }
      }

      expect(controller.profiles.length, before + 1);
      expect(controller.activeKernelConfigId, beforeActiveId);
      expect(foundSnack, isTrue);
      expect(tester.takeException(), isNull);
      try {
        Directory(dir).deleteSync(recursive: true);
      } catch (_) {}
    });
  });
}
