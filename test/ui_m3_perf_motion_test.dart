import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/state/telemetry_notifier.dart';
import 'package:meridian/ui/screens/connections_screen.dart';
import 'package:meridian/ui/screens/logs_screen.dart';
import 'package:meridian/ui/screens/nodes_screen.dart';
import 'package:meridian/ui/shell/meridian_shell.dart';
import 'package:meridian/ui/theme/meridian_motion.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

class _FakeConnectedController extends AppController {
  _FakeConnectedController({super.storage});

  @override
  bool get isConnected => true;
}

Future<AppController> _buildController(
  String name, {
  ProfileEntry? profile,
  bool connected = false,
}) async {
  final dir = Directory.systemTemp.createTempSync('meridian_m3_perf_$name');
  final storage = StorageService(overrideBaseDir: dir.path);
  await storage.saveSettings(
    const AppSettings(enginePreference: EngineDriverPreference.externalProcess),
  );
  if (profile != null) {
    await storage.saveProfiles([profile]);
    await storage.saveActiveProfileId(profile.id);
  }
  final controller = connected
      ? _FakeConnectedController(
          storage: StorageService(overrideBaseDir: dir.path),
        )
      : AppController(
          storage: StorageService(overrideBaseDir: dir.path),
        );
  await controller.initialize();
  return controller;
}

ProfileEntry _sampleProfile() {
  const nodeA = ProxyNode(
    tag: 'HK-01',
    protocol: 'vless',
    server: 'hk01.example.net',
    serverPort: 443,
  );
  const nodeB = ProxyNode(
    tag: 'JP-02',
    protocol: 'trojan',
    server: 'jp02.example.net',
    serverPort: 443,
  );
  return ProfileEntry(
    id: 'm3-test-profile',
    name: 'M3 测试配置',
    kind: ProfileKind.localConfig,
    updatedAt: DateTime(2026, 12, 19),
    rawSingBoxJson: jsonEncode({
      'outbounds': [
        {
          'type': 'selector',
          'tag': 'proxy',
          'outbounds': ['HK-01', 'JP-02', 'direct'],
          'default': 'HK-01',
        },
        {
          'type': 'urltest',
          'tag': 'auto',
          'outbounds': ['HK-01', 'JP-02'],
        },
        {'type': 'direct', 'tag': 'direct'},
        {'type': 'vless', 'tag': 'HK-01', 'server': 'hk01.example.net'},
        {'type': 'trojan', 'tag': 'JP-02', 'server': 'jp02.example.net'},
      ],
    }),
    nodes: const [nodeA, nodeB],
  );
}

void main() {
  group('Material 3 主题缓存与设计令牌', () {
    test('MeridianTheme.build 返回缓存单例并配置完整 M3 ColorScheme 与零卡片阴影', () {
      final lightA = MeridianTheme.build(dark: false);
      final lightB = MeridianTheme.build(dark: false);
      final darkA = MeridianTheme.build(dark: true);
      final darkB = MeridianTheme.build(dark: true);

      expect(identical(lightA, lightB), isTrue);
      expect(identical(darkA, darkB), isTrue);
      expect(identical(lightA, darkA), isFalse);

      expect(lightA.useMaterial3, isTrue);
      expect(darkA.useMaterial3, isTrue);
      expect(lightA.colorScheme.surfaceContainerLow, isNot(Colors.transparent));
      expect(lightA.colorScheme.secondaryContainer, isNot(Colors.transparent));
      expect(lightA.colorScheme.outlineVariant, isNot(Colors.transparent));
      expect(darkA.colorScheme.surfaceContainerLow, isNot(Colors.transparent));
      expect(darkA.colorScheme.secondaryContainer, isNot(Colors.transparent));

      expect(MeridianTheme.cardShadowFor(MeridianColors.light), isEmpty);
      expect(MeridianTheme.cardShadowFor(MeridianColors.dark), isEmpty);
    });
  });

  group('MeridianMotion 无障碍降级', () {
    testWidgets('disableAnimations=true 时返回 Duration.zero', (tester) async {
      late Duration normalDuration;
      late Duration reducedDuration;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              normalDuration = MeridianMotion.duration(
                context,
                MeridianMotion.medium1,
              );
              return MediaQuery(
                data: const MediaQueryData(disableAnimations: true),
                child: Builder(
                  builder: (reducedContext) {
                    reducedDuration = MeridianMotion.duration(
                      reducedContext,
                      MeridianMotion.medium1,
                    );
                    return const SizedBox.shrink();
                  },
                ),
              );
            },
          ),
        ),
      );

      expect(normalDuration, MeridianMotion.medium1);
      expect(reducedDuration, Duration.zero);
    });
  });

  group('TelemetryNotifier 缓存与版本计数', () {
    test('未变更时复用缓存不可变视图且变更时递增 revision', () {
      final telemetry = TelemetryNotifier();
      addTearDown(telemetry.dispose);

      final history1 = telemetry.trafficHistory;
      final history2 = telemetry.trafficHistory;
      expect(identical(history1, history2), isTrue);

      final revBefore = telemetry.trafficRevision;
      telemetry.recordTrafficSample(1024, 2048);
      expect(telemetry.trafficRevision, greaterThan(revBefore));

      final connRevBefore = telemetry.connectionsRevision;
      final now = DateTime(2026, 12, 19, 12, 0, 0);
      telemetry.applyPollingSnapshot(
        connections: [
          ActiveConnection(
            id: 'c1',
            network: 'TCP',
            type: 'HTTPS',
            destination: 'example.com:443',
            chains: const ['HK-01', 'proxy'],
            rule: 'domain_suffix',
            uploadBytes: 100,
            downloadBytes: 200,
            startTime: now,
          ),
        ],
        sessionUploadBytes: 100,
        sessionDownloadBytes: 200,
        coreMemoryBytes: 1024,
        appMemoryBytes: 2048,
        sampledAt: now,
      );
      expect(telemetry.connectionsRevision, greaterThan(connRevBefore));
      expect(identical(telemetry.connections, telemetry.connections), isTrue);
      expect(identical(telemetry.dnsRecords, telemetry.dnsRecords), isTrue);
    });
  });

  group('壳层切页保活与高频页面优化', () {
    late AppController shellController;
    late AppController nodesController;
    late AppController logsController;
    late AppController connController;

    setUpAll(() async {
      shellController = await _buildController(
        'shell_keepalive',
        profile: _sampleProfile(),
      );
      nodesController = await _buildController(
        'nodes_expand',
        profile: _sampleProfile(),
      );
      logsController = await _buildController('logs_perf');
      connController = await _buildController('conn_pause', connected: true);
    });

    tearDownAll(() {
      shellController.dispose();
      nodesController.dispose();
      logsController.dispose();
      connController.dispose();
    });

    testWidgets('MeridianShell 桌面切页保活并保留策略组状态且不阻塞 pumpAndSettle', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final controller = shellController;

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: MeridianShell(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      // 切到策略组并输入搜索词。
      await tester.tap(find.text('策略组').first);
      await tester.pumpAndSettle();
      expect(find.byType(NodesScreen), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'JP-02');
      await tester.pump();
      expect(find.text('JP-02'), findsWidgets);

      // 切回控制台，再切回策略组：搜索词与页面状态应保留。
      await tester.tap(find.text('控制台').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('策略组').first);
      await tester.pumpAndSettle();

      expect(find.text('JP-02'), findsWidgets);
    });

    testWidgets('NodesScreen 手风琴展开/收起平滑完成且不阻塞 pumpAndSettle', (
      tester,
    ) async {
      final controller = nodesController;

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(body: NodesScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MeridianExpandable), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('group-header-auto')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('member-auto-HK-01')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('group-header-auto')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('member-auto-HK-01')), findsNothing);
    });

    testWidgets('LogsScreen 使用 SelectionArea 代替逐行 SelectableText', (
      tester,
    ) async {
      final controller = logsController;
      controller.debugAppendLog('第一条内核日志');
      controller.debugAppendLog('第二条内核日志');

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(body: LogsScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SelectionArea), findsOneWidget);
      expect(find.byType(SelectableText), findsNothing);
      expect(find.text('第一条内核日志'), findsOneWidget);
    });

    testWidgets('ConnectionsScreen 暂停态冻结连接快照不受后续遥测刷新影响', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final controller = connController;
      final now = DateTime(2026, 12, 19, 12, 0, 0);
      controller.telemetry.applyPollingSnapshot(
        connections: [
          ActiveConnection(
            id: 'c1',
            network: 'TCP',
            type: 'HTTPS',
            destination: 'alpha.example.com:443',
            chains: const ['HK-01', 'proxy'],
            rule: 'domain',
            uploadBytes: 100,
            downloadBytes: 200,
            startTime: now,
          ),
        ],
        sessionUploadBytes: 100,
        sessionDownloadBytes: 200,
        coreMemoryBytes: 1024,
        appMemoryBytes: 2048,
        sampledAt: now,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(body: ConnectionsScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('alpha.example.com:443'), findsOneWidget);

      // 暂停刷新
      await tester.tap(find.text('暂停刷新'));
      await tester.pumpAndSettle();

      // 推送新连接快照
      controller.telemetry.applyPollingSnapshot(
        connections: [
          ActiveConnection(
            id: 'c2',
            network: 'TCP',
            type: 'HTTPS',
            destination: 'beta.example.com:443',
            chains: const ['JP-02', 'proxy'],
            rule: 'domain',
            uploadBytes: 300,
            downloadBytes: 400,
            startTime: now.add(const Duration(seconds: 2)),
          ),
        ],
        sessionUploadBytes: 400,
        sessionDownloadBytes: 600,
        coreMemoryBytes: 1024,
        appMemoryBytes: 2048,
        sampledAt: now.add(const Duration(seconds: 2)),
      );
      await tester.pumpAndSettle();

      // 冻结快照保持不变
      expect(find.text('alpha.example.com:443'), findsOneWidget);
      expect(find.text('beta.example.com:443'), findsNothing);
    });
  });
}
