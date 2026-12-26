import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/engine/mobile_engine.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/deploy_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/logs_screen.dart';
import 'package:meridian/ui/screens/routing_screen.dart';
import 'package:meridian/ui/screens/settings_screen.dart';
import 'package:meridian/ui/screens/tools_screen.dart';
import 'package:meridian/ui/shell/meridian_shell.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

/// Phase 1：双端导航收敛、配置归口与兼容模型。
///
/// 三类覆盖：
///   1. 壳层导航：移动端恰好 5 个 Tab、工具页二级入口、桌面侧边栏无「核心管理」；
///   2. 配置归口：路由页 4 页签 + 全局覆写提示，设置页只保留跳转入口；
///   3. 兼容模型与 Android 桥接：新字段缺省值、旧 JSON 读取、分应用参数转发。
void main() {
  late AppController controller;

  setUpAll(() async {
    final dir = Directory(
      '${Directory.systemTemp.path}/merdian_phase1_nav',
    );
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final storage = StorageService(overrideBaseDir: dir.path);
    final settings = await storage.loadSettings();
    await storage.saveSettings(
      settings.copyWith(
        enginePreference: EngineDriverPreference.externalProcess,
      ),
    );
    controller = AppController(
      storage: StorageService(overrideBaseDir: dir.path),
    );
    await controller.initialize();
  });

  tearDownAll(() => controller.dispose());

  tearDown(() {
    AppSettings.debugPlatformOverride = null;
  });

  void setSize(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  Widget app(Widget child) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MeridianTheme.build(dark: false),
        home: child,
      );

  group('MeridianTab 枚举', () {
    test('包含全部 15 个命名页签且拆分订阅、内核配置与规则集', () {
      expect(MeridianTab.values.length, 15);
      expect(MeridianTab.values, contains(MeridianTab.subscriptions));
      expect(MeridianTab.values, contains(MeridianTab.kernelConfigs));
      expect(MeridianTab.values, contains(MeridianTab.ruleSets));
      expect(MeridianTab.values, contains(MeridianTab.mobileConfigHub));
      expect(MeridianTab.values, contains(MeridianTab.tools));
      expect(MeridianTab.values, contains(MeridianTab.settings));
      // 核心管理并入设置后不应再保留单独枚举值。
      expect(
        MeridianTab.values.map((tab) => tab.name),
        isNot(contains('coreDownload')),
      );
      expect(MeridianTab.connections.label, '请求');
      expect(MeridianTab.values, contains(MeridianTab.dnsQuery));
      expect(MeridianTab.routing.label, '路由与 DNS');
      expect(MeridianTab.ruleSets.label, '规则集');
      expect(MeridianTab.tools.label, '工具');
    });
  });

  group('移动端导航', () {
    testWidgets('底部恰好 4 个高频 Tab，工具页进入二级页面', (tester) async {
      AppSettings.debugPlatformOverride = TargetPlatform.android;
      setSize(tester, const Size(412, 915));
      await tester.pumpWidget(app(MeridianShell(controller: controller)));
      await tester.pumpAndSettle();

      final bar = find.byType(NavigationBar);
      expect(bar, findsOneWidget);
      expect(tester.widget<NavigationBar>(bar).destinations.length, 4);

      await tester.tap(
        find.descendant(of: bar, matching: find.text('工具')).first,
      );
      await tester.pumpAndSettle();

      expect(find.byType(ToolsScreen), findsOneWidget);
      for (final entry in const [
        '诊断与监控',
        '分流与配置',
        '应用与核心',
        '请求',
        '内核日志',
        '路由与 DNS',
        '规则集',
        '模板与部署',
        '设置',
        '核心版本信息',
      ]) {
        expect(find.text(entry), findsWidgets, reason: '工具页缺少 $entry');
      }
      expect(find.text('实时连接'), findsNothing);
      expect(find.text('DNS 查询'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('工具页的二级页面以带返回键的路由打开', (tester) async {
      setSize(tester, const Size(412, 915));
      await tester.pumpWidget(app(MeridianShell(controller: controller)));
      await tester.pumpAndSettle();

      final bar = find.byType(NavigationBar);
      await tester.tap(
        find.descendant(of: bar, matching: find.text('工具')).first,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('内核日志'));
      await tester.pumpAndSettle();

      expect(find.byType(LogsScreen), findsOneWidget);
      // 压栈页面自带 AppBar，确保用户能返回。
      expect(find.byType(BackButton), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ToolsScreen), findsOneWidget);
    });
  });

  group('桌面端侧边栏', () {
    testWidgets('拆分订阅与内核配置，不再有核心管理独立入口', (tester) async {
      setSize(tester, const Size(1280, 900));
      await tester.pumpWidget(app(MeridianShell(controller: controller)));
      await tester.pumpAndSettle();

      expect(find.byType(NavigationBar), findsNothing);
      final sidebar = find.ancestor(
        of: find.text('运行监控'),
        matching: find.byType(SingleChildScrollView),
      );
      expect(find.text('订阅'), findsOneWidget);
      expect(find.text('内核配置'), findsOneWidget);
      expect(
        find.descendant(of: sidebar, matching: find.text('请求')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sidebar, matching: find.text('实时连接')),
        findsNothing,
      );
      expect(
        find.descendant(of: sidebar, matching: find.text('规则集')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sidebar, matching: find.text('DNS 查询')),
        findsNothing,
      );
      expect(find.text('设置'), findsOneWidget);
      expect(find.text('核心管理'), findsNothing);
      expect(find.text('运行监控'), findsOneWidget);
      expect(find.text('配置与工具'), findsOneWidget);

      await tester.tap(find.text('路由与 DNS'));
      await tester.pumpAndSettle();
      expect(find.byType(RoutingScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('设置内可直接展开核心版本管理', (tester) async {
      setSize(tester, const Size(1280, 900));
      await tester.pumpWidget(app(MeridianShell(controller: controller)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();

      expect(find.text('前往路由与 DNS 设置'), findsNothing);
      expect(find.text('核心版本管理'), findsOneWidget);
      expect(find.text('管理内核版本'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('配置单一事实来源', () {
    testWidgets('路由页展示当前托管内核配置并保留路由页签', (tester) async {
      setSize(tester, const Size(1200, 900));
      await tester.pumpWidget(
        app(Scaffold(body: RoutingScreen(controller: controller))),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('当前托管配置'), findsOneWidget);
      expect(find.text('路由编辑'), findsNothing);

      // 绕过大陆归口到「路由」页签。
      await tester.tap(find.text('路由').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('绕过局域网与中国大陆地址'), findsOneWidget);
    });

    testWidgets('移动端设置页通过 onOpenRouting 跳到路由页', (tester) async {
      AppSettings.debugPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppSettings.debugPlatformOverride = null);
      var jumped = false;
      setSize(tester, const Size(400, 900));
      await tester.pumpWidget(
        app(
          Scaffold(
            body: SettingsScreen(
              controller: controller,
              onOpenRouting: () => jumped = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 设置页不再提供 DNS / 绕过大陆的直接编辑控件。
      expect(find.text('远程代理 DNS'), findsNothing);
      expect(find.text('国内直连 DNS'), findsNothing);

      final btn = find.text('前往路由与 DNS 设置');
      await tester.ensureVisible(btn);
      await tester.pumpAndSettle();
      await tester.tap(btn);
      await tester.pumpAndSettle();
      expect(jumped, isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('共享模型向后兼容', () {
    test('旧 settings.json 缺少新键时使用安全默认值', () {
      final restored = AppSettings.fromJson(const <String, dynamic>{});
      expect(restored.launchAtStartup, isFalse);
      expect(restored.minimizeToTrayOnClose, isFalse);
      expect(restored.restoreSystemProxyOnExit, isTrue);
      expect(restored.coreDownloadViaProxy, isFalse);
      expect(restored.coreDownloadMirrorPrefix, '');
      expect(restored.perAppProxyMode, PerAppProxyMode.all);
      expect(restored.perAppProxyPackages, isEmpty);
      expect(restored.androidNetworkSwitchBehavior, 'auto');
    });

    test('新设置字段可 round-trip 且非法网络策略回退 auto', () {
      const settings = AppSettings(
        launchAtStartup: true,
        minimizeToTrayOnClose: true,
        restoreSystemProxyOnExit: false,
        coreDownloadViaProxy: true,
        coreDownloadMirrorPrefix: 'https://ghproxy.example/',
        perAppProxyMode: PerAppProxyMode.allowlist,
        perAppProxyPackages: ['com.example.a', 'com.example.b'],
        androidNetworkSwitchBehavior: 'keep',
      );
      final restored = AppSettings.fromJson(settings.toJson());
      expect(restored.launchAtStartup, isTrue);
      expect(restored.minimizeToTrayOnClose, isTrue);
      expect(restored.restoreSystemProxyOnExit, isFalse);
      expect(restored.coreDownloadViaProxy, isTrue);
      expect(restored.coreDownloadMirrorPrefix, 'https://ghproxy.example/');
      expect(restored.perAppProxyMode, PerAppProxyMode.allowlist);
      expect(restored.perAppProxyPackages, ['com.example.a', 'com.example.b']);
      expect(restored.androidNetworkSwitchBehavior, 'keep');

      final invalid = AppSettings.fromJson(
        const {'androidNetworkSwitchBehavior': 'bogus'},
      );
      expect(invalid.androidNetworkSwitchBehavior, 'auto');
    });

    test('ProfileEntry 自动更新字段向后兼容', () {
      final legacy = ProfileEntry.fromJson(const {
        'id': 'p',
        'name': '旧配置',
        'kind': 'subscription',
      });
      expect(legacy.autoUpdateEnabled, isFalse);
      expect(legacy.updateOnStartup, isFalse);
      expect(legacy.autoUpdateHours, 24);

      final updated = legacy.copyWith(
        autoUpdateEnabled: true,
        updateOnStartup: true,
        autoUpdateHours: 72,
      );
      final restored = ProfileEntry.fromJson(updated.toJson());
      expect(restored.autoUpdateEnabled, isTrue);
      expect(restored.updateOnStartup, isTrue);
      expect(restored.autoUpdateHours, 72);
    });

    test('DeploySettings 旧单路由器 JSON 与多设备预设共存', () {
      final legacy = DeploySettings.fromJson(const {
        'host': '10.0.0.1',
        'user': 'root',
      });
      expect(legacy.host, '10.0.0.1');
      expect(legacy.presets, isEmpty);
      expect(legacy.activePresetId, '');

      const preset = OpenWrtDevicePreset(
        id: 'r1',
        name: '客厅路由',
        host: '192.168.1.2',
        password: 'secret',
        autoBackup: false,
      );
      final restored = DeploySettings.fromJson(
        legacy.copyWith(presets: [preset], activePresetId: 'r1').toJson(),
      );
      expect(restored.presets.single.name, '客厅路由');
      expect(restored.presets.single.password, 'secret');
      expect(restored.presets.single.autoBackup, isFalse);
      expect(restored.activePresetId, 'r1');
    });
  });

  group('Android 原生桥接', () {
    const channel = MethodChannel('dev.meridian.singbox/vpn');

    testWidgets('startVpn / reloadVpn 转发分应用参数', (tester) async {
      AppSettings.debugPlatformOverride = TargetPlatform.android;
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async {
          calls.add(call);
          return <String, dynamic>{'ok': true};
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
      });

      final engine = MobileMethodChannelEngine()
        ..perAppProxyMode = PerAppProxyMode.disallowlist
        ..perAppProxyPackages = const ['com.example.video'];

      await engine.start('{"outbounds":[]}', workDir: '/data/app');
      await engine.reload('{"outbounds":[]}', workDir: '/data/app');

      expect(calls.map((c) => c.method), ['startVpn', 'reloadVpn']);
      for (final call in calls) {
        final args = call.arguments as Map;
        expect(args['perAppMode'], 'disallowlist');
        expect(args['perAppPackages'], ['com.example.video']);
      }
    });

    testWidgets('getInstalledApps 在 Android 上返回规范化列表', (tester) async {
      AppSettings.debugPlatformOverride = TargetPlatform.android;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async {
          expect(call.method, 'getInstalledApps');
          return <Map<String, Object>>[
            {
              'name': '示例',
              'packageName': 'com.example.app',
              'isSystem': false,
              'iconBase64': '',
            },
          ];
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
      });

      final apps = await MobileMethodChannelEngine().getInstalledApps();
      expect(apps.single['packageName'], 'com.example.app');
      expect(apps.single['isSystem'], isFalse);
    });

    test('非 Android 宿主上桥接方法安全降级', () async {
      AppSettings.debugPlatformOverride = TargetPlatform.windows;
      final engine = MobileMethodChannelEngine();
      expect(await engine.getInstalledApps(), isEmpty);
      expect(await engine.getDeviceAbi(), '');
      expect(await engine.getBatteryOptimizationStatus(), isFalse);
      expect(await engine.requestIgnoreBatteryOptimizations(), isFalse);
    });
  });
}
