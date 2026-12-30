import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/node_badge.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/net/outbound_ip_detector.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/dashboard_screen.dart';
import 'package:meridian/ui/screens/nodes_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/region_flag_badge.dart';

/// Phase 2.1（控制台）与 2.2（策略组 / 节点）的能力测试：
///   1. [NodeBadgeExtractor] 的协议 / 安全 / 传输角标提取（纯 Dart）；
///   2. 控制台桌面 / 移动端快捷开关分支、出口类型徽章与手动 IP 探测；
///   3. 策略组拆分的测速动作、隐藏超时过滤、折叠标题栏延迟徽章与节点角标。
void main() {
  String tmpDir(String name) {
    final dir = Directory('${Directory.systemTemp.path}/merdian_phase2_$name');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir.path;
  }

  AppController coldController(String name) =>
      AppController(storage: StorageService(overrideBaseDir: tmpDir(name)));

  void setSize(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  Widget wrapDashboard(
    AppController controller, {
    VoidCallback? onOpenRouting,
  }) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: MeridianTheme.build(dark: false),
      home: Scaffold(
        body: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => DashboardScreen(
            controller: controller,
            onOpenNodes: () {},
            onOpenProfiles: () {},
            onOpenRouting: onOpenRouting,
          ),
        ),
      ),
    );
  }

  Future<void> pumpNodes(
    WidgetTester tester,
    AppController controller,
    Size size,
  ) async {
    setSize(tester, size);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => NodesScreen(controller: controller),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 构造一个带 selector `proxy`（a / b / direct）与 urltest `auto` 的
  /// 本地配置，节点元数据同时挂在 profile。用于策略组页与出口徽章测试。
  Future<AppController> initProfileController([String name = 'groups']) async {
    final dir = Directory('${Directory.systemTemp.path}/merdian_phase2_$name');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    final storage = StorageService(overrideBaseDir: dir.path);
    await storage.saveSettings(
      const AppSettings(
        enginePreference: EngineDriverPreference.externalProcess,
      ),
    );
    const nodeA = ProxyNode(
      tag: 'a',
      protocol: 'vless',
      server: 'a.example.net',
      serverPort: 443,
      transport: 'ws',
      tlsEnabled: true,
    );
    const nodeB = ProxyNode(
      tag: 'b',
      protocol: 'trojan',
      server: 'b.example.net',
      serverPort: 443,
      realityEnabled: true,
    );
    final profile = ProfileEntry(
      id: 'groups',
      name: 'groups',
      kind: ProfileKind.localConfig,
      updatedAt: DateTime(2026, 12, 7),
      rawSingBoxJson: jsonEncode({
        'outbounds': [
          {
            'type': 'selector',
            'tag': 'proxy',
            'outbounds': ['a', 'b', 'direct'],
            'default': 'a',
          },
          {
            'type': 'urltest',
            'tag': 'auto',
            'outbounds': ['a', 'b'],
          },
          {'type': 'direct', 'tag': 'direct'},
          {
            'type': 'vless',
            'tag': 'a',
            'server': 'a.example.net',
            'server_port': 443,
            'transport': {'type': 'ws'},
            'tls': {'enabled': true},
          },
          {
            'type': 'trojan',
            'tag': 'b',
            'server': 'b.example.net',
            'server_port': 443,
            'tls': {
              'enabled': true,
              'reality': {'enabled': true},
            },
          },
        ],
      }),
      nodes: const [nodeA, nodeB],
    );
    await storage.saveProfiles([profile]);
    await storage.saveActiveProfileId(profile.id);
    final controller = AppController(
      storage: StorageService(overrideBaseDir: dir.path),
    );
    await controller.initialize();
    return controller;
  }

  group('NodeBadgeExtractor', () {
    test('协议简称与 sing-box outbound type 对齐', () {
      const cases = <String, String>{
        'vless': 'VLESS',
        'vmess': 'VMess',
        'trojan': 'Trojan',
        'shadowsocks': 'SS',
        'ss': 'SS',
        'hysteria2': 'Hysteria2',
        'hy2': 'Hysteria2',
        'tuic': 'TUIC',
        'anytls': 'AnyTLS',
        'wireguard': 'WireGuard',
        'socks': 'Socks',
        'http': 'HTTP',
        'unknown-proto': 'UNKNOWN-PROTO',
      };
      cases.forEach((protocol, expected) {
        expect(NodeBadgeExtractor.protocolLabel(protocol), expected);
      });
      expect(NodeBadgeExtractor.protocolLabel('  '), isNull);
    });

    test('从 outboundConfig 提取 Reality + WS', () {
      const node = ProxyNode(
        tag: 'n',
        protocol: 'vless',
        outboundConfig: {
          'tls': {
            'enabled': true,
            'reality': {'enabled': true},
          },
          'transport': {'type': 'ws'},
        },
      );
      final badges = NodeBadgeExtractor.extract(node);
      expect(badges.map((badge) => badge.label).toList(), [
        'VLESS',
        'Reality',
        'WS',
      ]);
      expect(badges.first.kind, NodeBadgeKind.protocol);
      expect(badges[1].kind, NodeBadgeKind.security);
      expect(badges[2].kind, NodeBadgeKind.transport);
    });

    test('TLS + gRPC 与 HTTPUpgrade 归一化', () {
      const tlsNode = ProxyNode(
        tag: 'grpc',
        protocol: 'vmess',
        tlsEnabled: true,
        transport: 'grpc',
      );
      expect(NodeBadgeExtractor.extract(tlsNode).map((b) => b.label).toList(), [
        'VMess',
        'TLS',
        'gRPC',
      ]);

      const upgradeNode = ProxyNode(
        tag: 'upgrade',
        protocol: 'vless',
        outboundConfig: {
          'transport': {'type': 'httpupgrade'},
        },
      );
      expect(
        NodeBadgeExtractor.extract(upgradeNode).map((b) => b.label).toList(),
        ['VLESS', 'HTTPUpgrade'],
      );
    });

    test('Hysteria2 / TUIC 未声明 transport 时补 QUIC', () {
      const hysteria2 = ProxyNode(tag: 'h2', protocol: 'hysteria2');
      expect(
        NodeBadgeExtractor.extract(hysteria2).map((b) => b.label).toList(),
        ['Hysteria2', 'QUIC'],
      );

      const tuic = ProxyNode(tag: 't', protocol: 'tuic', tlsEnabled: true);
      expect(NodeBadgeExtractor.extract(tuic).map((b) => b.label).toList(), [
        'TUIC',
        'TLS',
        'QUIC',
      ]);
    });

    test('空协议不产出角标', () {
      const node = ProxyNode(tag: 'empty', protocol: '');
      expect(NodeBadgeExtractor.extract(node), isEmpty);
    });
  });

  group('控制台平台化快捷控制', () {
    late AppController desktop;

    setUp(() {
      desktop = coldController('dashboard_desktop');
    });

    tearDown(() {
      desktop.dispose();
    });

    testWidgets('桌面端保留系统代理 / TUN，并显示托盘与自启开关', (tester) async {
      setSize(tester, const Size(1440, 900));
      await tester.pumpWidget(wrapDashboard(desktop));
      await tester.pumpAndSettle();

      expect(find.text('系统代理'), findsOneWidget);
      expect(find.text('TUN 网卡'), findsOneWidget);
      expect(find.text('最小化到托盘'), findsOneWidget);
      expect(find.text('开机自启'), findsOneWidget);
      expect(find.text('VPN 保活'), findsNothing);
      expect(find.text('分应用代理'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('移动端隐藏系统代理，显示 VPN 保活与分应用入口', (tester) async {
      AppSettings.debugPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppSettings.debugPlatformOverride = null);

      var routingOpened = 0;
      setSize(tester, const Size(360, 800));
      await tester.pumpWidget(
        wrapDashboard(desktop, onOpenRouting: () => routingOpened++),
      );
      await tester.pumpAndSettle();

      expect(find.text('系统代理'), findsNothing);
      expect(find.textContaining('HTTP / SOCKS5'), findsNothing);
      expect(find.text('最小化到托盘'), findsNothing);
      expect(find.text('VPN 保活'), findsOneWidget);
      expect(find.textContaining('VPN 自动注入'), findsOneWidget);
      expect(find.text('分应用代理'), findsOneWidget);
      expect(find.text('全部应用'), findsOneWidget);

      await tester.tap(find.text('分应用代理'));
      await tester.pumpAndSettle();
      expect(routingOpened, 1);
      expect(tester.takeException(), isNull);
    });
  });

  group('控制台出站 IP 探测', () {
    late AppController egress;

    // 带 profile 的 controller 要真实文件 IO，必须放在 setUpAll，
    // 否则 testWidgets 的 fake-async 会挂起。
    setUpAll(() async {
      egress = await initProfileController('egress');
    });

    tearDownAll(() => egress.dispose());

    testWidgets('已连接时不自动探测，手动点击才请求且重建不重复', (tester) async {
      var probes = 0;
      final controller = AppController(
        storage: StorageService(overrideBaseDir: tmpDir('dashboard_probe')),
        outboundIpDetector: OutboundIpDetector(
          mixedPort: 7890,
          probe: (tag) async {
            probes++;
            return OutboundIpInfo(
              ip: '203.0.113.9',
              latencyMs: 30,
              checkedAt: DateTime(2026, 12, 7),
              outboundTag: tag,
            );
          },
        ),
      );
      addTearDown(controller.dispose);
      controller.debugSetLifecycleState(TunnelLifecycleState.connected);

      setSize(tester, const Size(1440, 900));
      await tester.pumpWidget(wrapDashboard(controller));
      await tester.pumpAndSettle();

      // 挂载 / 切回控制台都不应自动请求外部 IP。
      expect(probes, 0);
      // 冷启动没有配置文件，主出站为 direct -> 标注直连出口。
      expect(find.text('直连出口'), findsOneWidget);
      expect(find.text('代理出口'), findsNothing);

      await tester.tap(find.text('检测 IP'));
      await tester.pumpAndSettle();
      expect(probes, 1);
      expect(find.text('203.0.113.9'), findsOneWidget);

      // 模拟切走后再切回：同一出站已有结果，不应再次请求。
      await tester.pumpWidget(wrapDashboard(controller));
      await tester.pumpAndSettle();
      expect(probes, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('主出站为真实节点时标注代理出口', (tester) async {
      egress.debugSetLifecycleState(TunnelLifecycleState.connected);

      setSize(tester, const Size(1440, 900));
      await tester.pumpWidget(wrapDashboard(egress));
      await tester.pumpAndSettle();

      expect(find.text('代理出口'), findsOneWidget);
      expect(find.text('直连出口'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('当前出口延迟胶囊展示 HTTP 延迟并带测速 URL 提示', (tester) async {
      final controller = coldController('dashboard_latency');
      addTearDown(controller.dispose);
      controller.nodeLatency.setDelay('direct', 123);

      setSize(tester, const Size(1440, 900));
      await tester.pumpWidget(wrapDashboard(controller));
      await tester.pumpAndSettle();

      expect(find.text('HTTP 123 ms'), findsOneWidget);
      expect(
        find.byTooltip(
          '使用 https://www.gstatic.com/generate_204 重测当前出口 HTTP 延迟',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('策略组精细化测速与角标', () {
    late AppController controller;
    late AppController regionCtrl;

    setUpAll(() async {
      controller = await initProfileController();
      final dir = Directory('${Directory.systemTemp.path}/merdian_phase2_region_flags');
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      dir.createSync(recursive: true);
      final storage = StorageService(overrideBaseDir: dir.path);
      await storage.saveSettings(
        const AppSettings(
          enginePreference: EngineDriverPreference.externalProcess,
        ),
      );
      final regionProfile = ProfileEntry(
        id: 'region-groups',
        name: 'region-groups',
        kind: ProfileKind.localConfig,
        updatedAt: DateTime(2026, 12, 7),
        rawSingBoxJson: jsonEncode({
          'outbounds': [
            {
              'type': 'selector',
              'tag': 'connect',
              'outbounds': ['🇭🇰 香港', 'region-jp', 'direct'],
              'default': '🇭🇰 香港',
            },
            {
              'type': 'urltest',
              'tag': '🇭🇰 香港',
              'outbounds': ['a'],
            },
            {
              'type': 'urltest',
              'tag': 'region-jp',
              'outbounds': ['b'],
            },
            {'type': 'direct', 'tag': 'direct'},
            {'type': 'vless', 'tag': 'a', 'server': 'a.example.net'},
            {'type': 'trojan', 'tag': 'b', 'server': 'b.example.net'},
          ],
        }),
      );
      await storage.saveProfiles([regionProfile]);
      await storage.saveActiveProfileId(regionProfile.id);
      regionCtrl = AppController(
        storage: StorageService(overrideBaseDir: dir.path),
      );
      await regionCtrl.initialize();
    });

    tearDownAll(() {
      controller.dispose();
      regionCtrl.dispose();
    });

    setUp(() {
      controller.debugSetLifecycleState(TunnelLifecycleState.disconnected);
      controller.nodeLatency.clearDelay('a');
      controller.nodeLatency.clearDelay('b');
    });

    tearDown(() {
      AppSettings.debugPlatformOverride = null;
    });

    testWidgets('工具带提供全部 / 展开组 / 搜索结果测速与隐藏超时', (tester) async {
      await pumpNodes(tester, controller, const Size(1440, 900));

      expect(find.text('全部测速'), findsOneWidget);
      expect(find.text('展开组测速'), findsOneWidget);
      expect(find.text('搜索结果测速'), findsOneWidget);
      expect(find.text('隐藏超时'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('toggle-hide-unavailable')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('移动端折叠标题栏显示组名 / 当前节点 / 延迟徽章', (tester) async {
      AppSettings.debugPlatformOverride = TargetPlatform.android;
      controller.nodeLatency.setDelay('a', 55);

      await pumpNodes(tester, controller, const Size(360, 800));

      // proxy 默认展开，auto 保持折叠；折叠标题栏仍给出当前节点与延迟。
      // v2 间距与字号放大后，360×800 视口下 auto 卡片需先滚动入视口。
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('group-now-auto')),
        120,
        scrollable: find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      final autoNow = tester.widget<Text>(
        find.byKey(const ValueKey('group-now-auto')),
      );
      expect(autoNow.data, 'a');
      expect(find.byKey(const ValueKey('group-latency-auto')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('group-latency-auto')),
          matching: find.text('55 ms'),
        ),
        findsOneWidget,
      );
      expect(find.text('proxy'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('隐藏超时开关过滤无有效延迟的节点，关闭后恢复', (tester) async {
      controller.nodeLatency.setDelay('b', 0);
      addTearDown(() => controller.nodeLatency.clearDelay('b'));

      await pumpNodes(tester, controller, const Size(1440, 900));
      expect(find.byKey(const ValueKey('member-proxy-b')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('toggle-hide-unavailable')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('member-proxy-b')), findsNothing);
      expect(find.byKey(const ValueKey('member-proxy-a')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('toggle-hide-unavailable')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('member-proxy-b')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('节点卡片展示协议 / 安全 / 传输角标', (tester) async {
      await pumpNodes(tester, controller, const Size(1440, 900));

      // 成员 a: VLESS + WS + TLS；成员 b: Trojan + Reality。
      expect(find.text('VLESS'), findsOneWidget);
      expect(find.text('WS'), findsOneWidget);
      expect(find.text('TLS'), findsOneWidget);
      expect(find.text('Trojan'), findsOneWidget);
      expect(find.text('Reality'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('策略组支持列表与网格视图切换，地区组与成员显示矢量国旗徽章', (tester) async {
      await regionCtrl.setGridView('nodes', false);

      await pumpNodes(tester, regionCtrl, const Size(1440, 900));

      // 头部 2 个地区组国旗（38x38）+ connect 展开成员里的 2 个国旗（18x18）
      final flags = tester.widgetList<RegionFlagBadge>(
        find.byType(RegionFlagBadge),
      );
      expect(flags.where((f) => f.regionCode == 'hk').length, 2);
      expect(flags.where((f) => f.regionCode == 'jp').length, 2);

      final toggle = find.byKey(const ValueKey('nodes-layout-toggle'));
      expect(toggle, findsOneWidget);
      await tester.tap(find.descendant(of: toggle, matching: find.byTooltip('网格视图')));
      await tester.pumpAndSettle();
      expect(regionCtrl.isGridView('nodes'), isTrue);
      expect(find.byKey(const ValueKey('group-card-connect')), findsOneWidget);
      expect(find.byKey(const ValueKey('group-card-🇭🇰 香港')), findsOneWidget);
      expect(find.byKey(const ValueKey('group-card-region-jp')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.descendant(of: toggle, matching: find.byTooltip('列表视图')));
      await tester.pumpAndSettle();
      expect(regionCtrl.isGridView('nodes'), isFalse);
      expect(tester.takeException(), isNull);
    });
  });
}
