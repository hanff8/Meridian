import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/engine/sing_box_engine.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/dns_connection_record.dart';
import 'package:meridian/core/models/kernel_config.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/models/subscription.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/state/core_log_notifier.dart';
import 'package:meridian/ui/screens/connections_screen.dart';
import 'package:meridian/ui/screens/dashboard_screen.dart';
import 'package:meridian/ui/screens/dns_query_screen.dart';
import 'package:meridian/ui/screens/logs_screen.dart';
import 'package:meridian/ui/screens/nodes_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/active_listenable_builder.dart';

/// 统计 `saveSubscriptions` 调用次数的真实 SQLite 存储替身。
class _CountingStorageService extends StorageService {
  _CountingStorageService({required super.overrideBaseDir});

  int saveSubscriptionsCount = 0;

  @override
  Future<void> saveSubscriptions(List<Subscription> subscriptions) {
    saveSubscriptionsCount++;
    return super.saveSubscriptions(subscriptions);
  }
}

/// 最小本地 Clash API 替身：额外提供 `/proxies/<tag>/delay` 响应。
class _MockDelayEngine implements SingBoxEngine {
  bool running = false;
  HttpServer? _clashServer;
  int _clashPort = 0;

  @override
  String get driverId => 'mock-delay';

  @override
  String get driverLabel => 'Mock Delay Engine';

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<String> getCoreVersion() async => 'mock-1.0';

  @override
  Future<void> checkConfig(
    String configJson, {
    required String workDir,
  }) async {}

  @override
  Future<void> start(String configJson, {required String workDir}) async {
    running = true;
    await _ensureClashServer(configJson);
  }

  @override
  Future<void> reload(String configJson, {required String workDir}) async {
    running = true;
    await _ensureClashServer(configJson);
  }

  @override
  Future<void> stop() async {
    running = false;
    await _clashServer?.close(force: true);
    _clashServer = null;
    _clashPort = 0;
  }

  @override
  Future<EngineRuntimeStatus> getStatus() async =>
      EngineRuntimeStatus(running: running, driverName: driverLabel);

  @override
  Future<List<CoreLogEntry>> drainEngineLogs() async => const [];

  Future<void> _ensureClashServer(String configJson) async {
    final decoded = jsonDecode(configJson) as Map<String, dynamic>;
    final experimental = decoded['experimental'] as Map<String, dynamic>?;
    final clashApi = experimental?['clash_api'] as Map<String, dynamic>?;
    final address = clashApi?['external_controller'] as String? ?? '';
    final port = int.tryParse(address.split(':').last) ?? 0;
    if (port <= 0) return;
    if (_clashServer != null && _clashPort == port) return;
    await _clashServer?.close(force: true);
    _clashPort = port;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _clashServer = server;
    server.listen((request) {
      final response = request.response;
      final path = request.uri.path;
      if (path == '/version') {
        response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write('{"version":"mock-1.0"}');
      } else if (path == '/proxies') {
        response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write('{"proxies":{}}');
      } else if (path.startsWith('/proxies/') && path.endsWith('/delay')) {
        response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write('{"delay":42}');
      } else if (path == '/connections') {
        response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write('{"connections":[],"uploadTotal":0,"downloadTotal":0}');
      } else if (path == '/configs') {
        response.statusCode = 204;
      } else {
        response.statusCode = 404;
      }
      response.close();
    });
  }
}

/// 构造 300 节点 / 22 策略组 / ~150KB 原生直通配置。
({String rawJson, List<ProxyNode> nodes, List<String> tags})
_buildHeavyRawConfig({int nodeCount = 300, int groupCount = 22}) {
  final nodes = <ProxyNode>[];
  final tags = <String>[];
  final outbounds = <Map<String, dynamic>>[];

  final nodeOutbounds = <Map<String, dynamic>>[];
  for (var i = 0; i < nodeCount; i++) {
    final region = switch (i % 6) {
      0 => 'HK',
      1 => 'JP',
      2 => 'SG',
      3 => 'TW',
      4 => 'US',
      _ => 'DE',
    };
    final tag = '$region-Node-${i.toString().padLeft(3, '0')}';
    tags.add(tag);
    final server = 'node-$i.region-$region.meridian-bench.example.net';
    final padding =
        '${region.toLowerCase()}-stream-path-segment-${i.toString().padLeft(4, '0')}-'
        '${'x' * 120}';
    final outbound = <String, dynamic>{
      'type': 'vless',
      'tag': tag,
      'server': server,
      'server_port': 443 + (i % 20),
      'uuid': '00000000-0000-4000-8000-${i.toString().padLeft(12, '0')}',
      'flow': 'xtls-rprx-vision',
      'tls': {
        'enabled': true,
        'server_name': server,
        'utls': {'enabled': true, 'fingerprint': 'chrome'},
        'reality': {
          'enabled': true,
          'public_key': 'mK7vR2xP9qL4wN8zB5tY1cF6hJ3dG0sA7uE2iO4pQ8A',
          'short_id': '6ba85179e30d4fc2',
        },
      },
      'transport': {
        'type': 'ws',
        'path': '/ws/$padding',
        'headers': {'Host': server},
      },
    };
    nodeOutbounds.add(outbound);
    nodes.add(
      ProxyNode(
        tag: tag,
        protocol: 'vless',
        server: server,
        serverPort: 443 + (i % 20),
        tlsEnabled: true,
        realityEnabled: true,
        transport: 'ws',
        outboundConfig: outbound,
      ),
    );
  }

  // 22 个策略组：主 selector `connect` 含全部 300 节点，保证展开时有真实 300 成员压力。
  outbounds.add({
    'type': 'selector',
    'tag': 'connect',
    'outbounds': [...tags, 'direct'],
    'default': tags.first,
  });
  for (var g = 1; g < groupCount; g++) {
    final start = ((g - 1) * 14) % nodeCount;
    final slice = <String>[
      for (var k = 0; k < 25; k++) tags[(start + k) % nodeCount],
    ];
    outbounds.add({
      'type': g.isEven ? 'urltest' : 'selector',
      'tag': 'group-${g.toString().padLeft(2, '0')}',
      'outbounds': slice,
    });
  }
  outbounds.add({'type': 'direct', 'tag': 'direct'});
  outbounds.addAll(nodeOutbounds);

  final config = <String, dynamic>{
    'log': {'level': 'warn', 'timestamp': true},
    'dns': {
      'servers': [
        {'tag': 'dns-direct', 'type': 'udp', 'server': '223.5.5.5'},
        {
          'tag': 'dns-remote',
          'type': 'https',
          'server': '1.1.1.1',
          'detour': 'connect',
        },
      ],
      'final': 'dns-remote',
    },
    'inbounds': [
      {
        'type': 'mixed',
        'tag': 'mixed-in',
        'listen': '127.0.0.1',
        'listen_port': 17890,
      },
    ],
    'outbounds': outbounds,
    'route': {
      'final': 'connect',
      'rules': [
        {'action': 'sniff'},
      ],
    },
    'experimental': {
      'clash_api': {'external_controller': '127.0.0.1:19190', 'secret': ''},
    },
  };

  return (rawJson: jsonEncode(config), nodes: nodes, tags: tags);
}

Future<AppController> _initRawController(
  Directory dir, {
  required String rawJson,
  List<Subscription> subscriptions = const [],
  StorageService? storageOverride,
  SingBoxEngine? engineOverride,
}) async {
  final storage = storageOverride ?? StorageService(overrideBaseDir: dir.path);
  final now = DateTime(2026, 12, 26);
  final rawConfig = KernelConfig(
    id: 'bench-raw-300',
    name: 'bench-raw-300',
    mode: KernelConfigMode.rawPassthrough,
    raw: RawKernelSpec(rawJson: rawJson),
    updatedAt: now,
  );
  await storage.saveKernelConfigs(
    [rawConfig],
    activeConfigId: rawConfig.id,
  );
  if (subscriptions.isNotEmpty) {
    await storage.saveSubscriptions(subscriptions);
  }
  await storage.saveSettings(
    const AppSettings(enginePreference: EngineDriverPreference.externalProcess),
  );
  final controller = AppController(
    storage: storage,
    engineOverride: engineOverride,
  );
  await controller.initialize();
  return controller;
}

Directory _tempDir(String name) =>
    Directory.systemTemp.createTempSync('meridian_perf_${name}_');

void _cleanupDir(Directory dir) {
  try {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  } catch (_) {}
}

ActiveConnection _conn(String id, {int bytes = 1024}) => ActiveConnection(
  id: id,
  network: 'TCP',
  type: 'Mixed',
  destination: '$id.example.com:443',
  rule: 'Match',
  chains: const ['connect', 'HK-Node-000'],
  uploadBytes: bytes,
  downloadBytes: bytes * 2,
  uploadSpeed: 100,
  downloadSpeed: 200,
  startTime: DateTime(2026, 12, 26, 10, 0),
  processName: 'chrome.exe',
);

void main() {
  test('Gate 1: 300 节点 / 22 组 / ~150KB 配置缓存命中且 < 50ms', () async {
    final dir = _tempDir('gate1');
    addTearDown(() => _cleanupDir(dir));

    final heavy = _buildHeavyRawConfig(nodeCount: 300, groupCount: 22);
    final rawSizeKb = utf8.encode(heavy.rawJson).length / 1024;
    // ignore: avoid_print
    print('[perf] Gate 1 rawJson size: ${rawSizeKb.toStringAsFixed(1)} KB');
    expect(rawSizeKb, greaterThan(140));

    final controller = await _initRawController(dir, rawJson: heavy.rawJson);
    addTearDown(controller.dispose);

    // 预热首次解析缓存
    final firstNodes = controller.activeNodes;
    final firstGroups = controller.displayGroups;
    expect(firstNodes.length, 300);
    expect(firstGroups.length, 22);
    expect(identical(controller.activeNodes, firstNodes), isTrue);
    expect(identical(controller.displayGroups, firstGroups), isTrue);

    final sw = Stopwatch()..start();
    for (var round = 0; round < 50; round++) {
      final nodes = controller.activeNodes;
      final groups = controller.displayGroups;
      expect(nodes.length, 300);
      expect(groups.length, 22);
      for (final tag in heavy.tags) {
        controller.latencyForTag(tag);
        controller.isTestingTag(tag);
      }
    }
    sw.stop();

    // ignore: avoid_print
    print(
      '[perf] Gate 1 (50x activeNodes/displayGroups + 15000x latency/testing): '
      '${sw.elapsedMilliseconds} ms',
    );
    expect(
      sw.elapsedMilliseconds,
      lessThan(50),
      reason: '重复读取 300 节点缓存与延迟查找应 < 50ms，实际 ${sw.elapsedMilliseconds}ms',
    );
  });

  testWidgets('Gate 2: NodesScreen 展开 300 节点组视口虚拟化 (< 60 member widgets)', (
    tester,
  ) async {
    final dir = _tempDir('gate2');
    addTearDown(() => _cleanupDir(dir));

    final heavy = _buildHeavyRawConfig(nodeCount: 300, groupCount: 22);
    final controller = await tester.runAsync(
      () => _initRawController(dir, rawJson: heavy.rawJson),
    );
    addTearDown(controller!.dispose);

    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(body: NodesScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    final builtMembers = find.byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> && key.value.startsWith('member-');
    });
    final count = builtMembers.evaluate().length;
    // ignore: avoid_print
    print('[perf] Gate 2 built member-* widgets at 1280x820: $count');
    expect(count, greaterThan(0), reason: '默认展开主策略组应至少渲染首屏可见成员');
    expect(
      count,
      lessThan(60),
      reason: '300 节点展开组必须视口虚拟化 (< 60 个 member-* widget)，实际 $count',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Gate 3: ConnectionsScreen 跨通道隔离 (50 流量 + 50 DNS => 0 重建)', (
    tester,
  ) async {
    final dir = _tempDir('gate3');
    addTearDown(() => _cleanupDir(dir));
    final controller = AppController(
      storage: StorageService(overrideBaseDir: dir.path),
    );
    addTearDown(controller.dispose);
    controller.telemetry.replaceConnections([_conn('c-1'), _conn('c-2')]);

    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(body: ConnectionsScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    var connRevNotifications = 0;
    var closedRevNotifications = 0;
    var trafficNotifications = 0;
    var dnsNotifications = 0;
    void onConn() => connRevNotifications++;
    void onClosed() => closedRevNotifications++;
    void onTraffic() => trafficNotifications++;
    void onDns() => dnsNotifications++;
    controller.telemetry.connectionsRevisionListenable.addListener(onConn);
    controller.telemetry.closedConnectionsRevisionListenable.addListener(
      onClosed,
    );
    controller.telemetry.trafficTickListenable.addListener(onTraffic);
    controller.telemetry.dnsRevisionListenable.addListener(onDns);
    addTearDown(() {
      controller.telemetry.connectionsRevisionListenable.removeListener(onConn);
      controller.telemetry.closedConnectionsRevisionListenable.removeListener(
        onClosed,
      );
      controller.telemetry.trafficTickListenable.removeListener(onTraffic);
      controller.telemetry.dnsRevisionListenable.removeListener(onDns);
    });

    var connectionsScreenRebuilds = 0;
    final prevCallback = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget is ConnectionsScreen) {
        connectionsScreenRebuilds++;
      }
      prevCallback?.call(element, builtOnce);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = prevCallback);

    for (var i = 0; i < 50; i++) {
      controller.telemetry.recordTrafficSample(1000 + i * 10, 2000 + i * 20);
      controller.telemetry.ingestLog(
        '[dns-$i 2ms] dns: lookup succeed for host$i.example.com: 1.1.1.1',
      );
    }
    await tester.pump();

    // ignore: avoid_print
    print(
      '[perf] Gate 3 trafficTicks=$trafficNotifications dnsTicks=$dnsNotifications '
      'connRev=$connRevNotifications closedRev=$closedRevNotifications '
      'screenRebuilds=$connectionsScreenRebuilds',
    );
    expect(trafficNotifications, 50);
    expect(dnsNotifications, 50);
    expect(connRevNotifications, 0);
    expect(closedRevNotifications, 0);
    expect(connectionsScreenRebuilds, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Gate 4: Offstage (TickerMode=false) 零重建隔离', (tester) async {
    final dir = _tempDir('gate4');
    addTearDown(() => _cleanupDir(dir));
    final controller = AppController(
      storage: StorageService(overrideBaseDir: dir.path),
    );
    addTearDown(controller.dispose);
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);

    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final activeKey = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(
          body: Stack(
            children: [
              Offstage(
                offstage: true,
                child: TickerMode(
                  enabled: false,
                  child: DashboardScreen(
                    controller: controller,
                    onOpenNodes: () {},
                    onOpenProfiles: () {},
                  ),
                ),
              ),
              Offstage(
                offstage: true,
                child: TickerMode(
                  enabled: false,
                  child: DnsQueryScreen(controller: controller),
                ),
              ),
              Offstage(
                offstage: true,
                child: TickerMode(
                  enabled: false,
                  child: LogsScreen(controller: controller),
                ),
              ),
              Offstage(
                offstage: true,
                child: TickerMode(
                  enabled: false,
                  child: ConnectionsScreen(controller: controller),
                ),
              ),
              SizedBox(key: activeKey, child: const Text('active-tab')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    var offstageRebuilds = 0;
    final prevCallback = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      final w = element.widget;
      if (w is ActiveListenableBuilder ||
          w is DashboardScreen ||
          w is DnsQueryScreen ||
          w is LogsScreen ||
          w is ConnectionsScreen) {
        offstageRebuilds++;
      }
      prevCallback?.call(element, builtOnce);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = prevCallback);

    for (var i = 0; i < 10; i++) {
      controller.telemetry.recordTrafficSample(100 + i * 50, 500 + i * 100);
      controller.telemetry.applyPollingSnapshot(
        connections: [_conn('conn-$i', bytes: 1000 + i * 500)],
        sessionUploadBytes: 1024 * (i + 1),
        sessionDownloadBytes: 4096 * (i + 1),
        coreMemoryBytes: 32 * 1024 * 1024,
        appMemoryBytes: 64 * 1024 * 1024,
      );
      controller.telemetry.recordDnsEvent(
        DnsConnectionRecord(
          id: 'dns-offstage-$i',
          timestamp: DateTime(2026, 12, 26, 10, 0, i),
          domain: 'offstage-$i.example.com',
          queryType: 'A',
          status: DnsRecordStatus.resolved,
          answers: const ['1.1.1.1'],
          server: 'dns-remote',
        ),
      );
      controller.coreLogs.addAll([
        CoreLogEntry(
          sequence: i + 1,
          timestamp: DateTime(2026, 12, 26, 10, 0, i),
          level: 'info',
          message: 'offstage-log-$i',
          source: 'sing-box',
        ),
      ]);
    }
    await tester.pump();

    // ignore: avoid_print
    print('[perf] Gate 4 offstage rebuilds: $offstageRebuilds');
    expect(offstageRebuilds, 0);
    expect(tester.takeException(), isNull);
  });

  test('Gate 5: 50 节点 testGroupDelay / testAllNodesDelay 仅写盘 1 次', () async {
    final prevHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevHttpOverrides);

    final dir = _tempDir('gate5');
    addTearDown(() => _cleanupDir(dir));

    final nodes = <ProxyNode>[
      for (var i = 0; i < 50; i++)
        ProxyNode(
          tag: 'batch-node-${i.toString().padLeft(2, '0')}',
          protocol: 'vless',
          server: 'batch-$i.example.net',
          serverPort: 443,
        ),
    ];
    final tags = nodes.map((n) => n.tag).toList(growable: false);
    final rawJson = jsonEncode({
      'log': {'level': 'warn'},
      'inbounds': [
        {
          'type': 'mixed',
          'tag': 'mixed-in',
          'listen': '127.0.0.1',
          'listen_port': 17990,
        },
      ],
      'outbounds': [
        {
          'type': 'selector',
          'tag': 'connect',
          'outbounds': [...tags, 'direct'],
          'default': tags.first,
        },
        {'type': 'direct', 'tag': 'direct'},
        for (final node in nodes)
          {
            'type': 'vless',
            'tag': node.tag,
            'server': node.server,
            'server_port': node.serverPort,
          },
      ],
      'route': {'final': 'connect'},
      'experimental': {
        'clash_api': {'external_controller': '127.0.0.1:19290', 'secret': ''},
      },
    });
    final sub = Subscription(
      id: 'sub-batch-50',
      name: 'sub-batch-50',
      kind: SubscriptionKind.localNodes,
      enabled: true,
      updatedAt: DateTime(2026, 12, 26),
      nodes: nodes,
    );

    final storage = _CountingStorageService(overrideBaseDir: dir.path);
    final engine = _MockDelayEngine();
    final controller = await _initRawController(
      dir,
      rawJson: rawJson,
      subscriptions: [sub],
      storageOverride: storage,
      engineOverride: engine,
    );
    addTearDown(() async {
      await controller.stopTunnel();
      controller.dispose();
    });

    await controller.startTunnel();
    expect(controller.isConnected, isTrue);

    storage.saveSubscriptionsCount = 0;
    final group = controller.displayGroups.firstWhere((g) => g.name == 'connect');
    await controller.testGroupDelay(group);
    // ignore: avoid_print
    print(
      '[perf] Gate 5 testGroupDelay(50) saveSubscriptionsCount: '
      '${storage.saveSubscriptionsCount}',
    );
    expect(storage.saveSubscriptionsCount, 1);

    storage.saveSubscriptionsCount = 0;
    await controller.testAllNodesDelay(tags);
    // ignore: avoid_print
    print(
      '[perf] Gate 5 testAllNodesDelay(50) saveSubscriptionsCount: '
      '${storage.saveSubscriptionsCount}',
    );
    expect(storage.saveSubscriptionsCount, 1);
  });

  test('Gate 6: CoreLogNotifier 零拷贝视图与批量单次通知', () {
    final notifier = CoreLogNotifier();
    addTearDown(notifier.dispose);

    var notifications = 0;
    notifier.addListener(() => notifications++);

    final firstView = notifier.logs;
    final entries = <CoreLogEntry>[
      for (var i = 0; i < 100; i++)
        CoreLogEntry(
          sequence: i + 1,
          timestamp: DateTime(2026, 12, 26, 10, 0, i % 60),
          level: 'info',
          message: 'batch-line-$i',
          source: 'sing-box',
        ),
    ];
    notifier.addAll(entries);

    expect(identical(notifier.logs, firstView), isTrue);
    expect(identical(notifier.logs, notifier.logs), isTrue);
    expect(notifier.length, 100);
    expect(notifications, 1);
    // ignore: avoid_print
    print('[perf] Gate 6 CoreLogNotifier.addAll(100) notifications=$notifications');
  });

  test('Gate 7: 字体子集总大小 < 12 MB 且覆盖 lib/ 中文/常用 UI 字符', () {
    final fontDir = Directory('assets/fonts');
    final fontFiles = fontDir
        .listSync()
        .whereType<File>()
        .where(
          (f) =>
              f.path.contains('SarasaUiSC-') && f.path.toLowerCase().endsWith('.ttf'),
        )
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    expect(fontFiles, hasLength(3));

    var totalBytes = 0;
    for (final file in fontFiles) {
      final size = file.lengthSync();
      totalBytes += size;
      // ignore: avoid_print
      print(
        '[perf] Gate 7 ${file.uri.pathSegments.last}: '
        '${(size / (1024 * 1024)).toStringAsFixed(2)} MiB',
      );
    }
    final totalMbDecimal = totalBytes / (1000 * 1000);
    final totalMiB = totalBytes / (1024 * 1024);
    // ignore: avoid_print
    print(
      '[perf] Gate 7 total: ${totalMiB.toStringAsFixed(2)} MiB '
      '(${totalMbDecimal.toStringAsFixed(2)} MB)',
    );
    expect(
      totalMbDecimal,
      lessThan(12.0),
      reason: 'SarasaUiSC-*.ttf 总大小必须 < 12 MB，实际 ${totalMbDecimal.toStringAsFixed(2)} MB',
    );

    // 验证 SarasaUiSC-Regular.ttf 的 cmap 覆盖了 lib/ 中所有中文与常见 UI 字符。
    final regularBytes = File('assets/fonts/SarasaUiSC-Regular.ttf').readAsBytesSync();
    final coveredCodePoints = _parseTtfCmapCodePoints(regularBytes);
    expect(coveredCodePoints.length, greaterThan(5000));

    final libCodePoints = <int>{};
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final content = entity.readAsStringSync();
      for (final rune in content.runes) {
        // 聚焦 CJK 统一表意文字（核心中文 UI 字符）；排除 Emoji 与国旗区域指示符。
        if (rune >= 0x4E00 && rune <= 0x9FFF) {
          libCodePoints.add(rune);
        }
      }
    }
    final missing = libCodePoints.where((cp) => !coveredCodePoints.contains(cp)).toList()
      ..sort();
    // ignore: avoid_print
    print(
      '[perf] Gate 7 cmap=${coveredCodePoints.length} glyphs, '
      'lib CJK=${libCodePoints.length}, missing=${missing.length}',
    );
    expect(
      missing,
      isEmpty,
      reason: '缺失字形: ${missing.take(20).map(String.fromCharCode).join()}',
    );
  });
}

/// 解析 TrueType `cmap` 表（支持 format 4 与 format 12）。
Set<int> _parseTtfCmapCodePoints(List<int> bytes) {
  int u16(int o) => (bytes[o] << 8) | bytes[o + 1];
  int u32(int o) =>
      (bytes[o] << 24) |
      (bytes[o + 1] << 16) |
      (bytes[o + 2] << 8) |
      bytes[o + 3];

  final numTables = u16(4);
  int? cmapOffset;
  for (var i = 0; i < numTables; i++) {
    final base = 12 + i * 16;
    final tag = String.fromCharCodes(bytes.sublist(base, base + 4));
    if (tag == 'cmap') {
      cmapOffset = u32(base + 8);
      break;
    }
  }
  if (cmapOffset == null) {
    throw StateError('TTF 缺少 cmap 表');
  }

  final subtableCount = u16(cmapOffset + 2);
  final codePoints = <int>{};
  for (var i = 0; i < subtableCount; i++) {
    final rec = cmapOffset + 4 + i * 8;
    final platformId = u16(rec);
    final encodingId = u16(rec + 2);
    final subOffset = cmapOffset + u32(rec + 4);
    final isUnicode = platformId == 0 || (platformId == 3 && (encodingId == 1 || encodingId == 10));
    if (!isUnicode) continue;

    final format = u16(subOffset);
    if (format == 4) {
      final segCount = u16(subOffset + 6) ~/ 2;
      final endCodes = subOffset + 14;
      final startCodes = endCodes + segCount * 2 + 2;
      for (var s = 0; s < segCount; s++) {
        final end = u16(endCodes + s * 2);
        final start = u16(startCodes + s * 2);
        if (start == 0xFFFF && end == 0xFFFF) continue;
        for (var cp = start; cp <= end; cp++) {
          codePoints.add(cp);
        }
      }
    } else if (format == 12) {
      final numGroups = u32(subOffset + 12);
      var g = subOffset + 16;
      for (var n = 0; n < numGroups; n++) {
        final start = u32(g);
        final end = u32(g + 4);
        for (var cp = start; cp <= end; cp++) {
          codePoints.add(cp);
        }
        g += 12;
      }
    }
  }
  return codePoints;
}
