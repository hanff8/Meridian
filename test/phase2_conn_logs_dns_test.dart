import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import 'package:meridian/core/config/dns_route_builder.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/dns_query_result.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/connections_screen.dart';
import 'package:meridian/ui/screens/dns_query_screen.dart';
import 'package:meridian/ui/screens/logs_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

// -----------------------------------------------------------------------------
// 测试替身
// -----------------------------------------------------------------------------

class _FakeConnectionsController extends AppController {
  _FakeConnectionsController({super.storage});

  final List<List<RouteRule>> addedRuleBatches = [];

  @override
  bool get isConnected => true;

  @override
  Future<void> closeConnection(String id) async {
    telemetry.replaceConnections(
      connections.where((c) => c.id != id).toList(),
    );
  }

  @override
  Future<void> closeAllConnections() async {
    telemetry.replaceConnections(const []);
  }

  @override
  Future<DynamicRuleAddResult> addDynamicRouteRules(
    List<RouteRule> rules, {
    bool prepend = true,
    String? closeConnectionId,
  }) async {
    addedRuleBatches.add(List<RouteRule>.of(rules));
    return DynamicRuleAddResult(
      added: rules.length,
      updated: 0,
      skipped: 0,
      total: rules.length,
    );
  }

  @override
  Future<void> reloadTunnelIfRunning() async {}
}

class _FakeDnsController extends AppController {
  _FakeDnsController({super.storage});

  DnsQueryResult? _result;
  String? _error;
  bool _querying = false;
  String lastQueryName = '';

  @override
  bool get isConnected => true;

  @override
  DnsQueryResult? get dnsQueryResult => _result;

  @override
  String? get dnsQueryError => _error;

  @override
  bool get isQueryingDns => _querying;

  @override
  String get dnsQueryLastDomain => lastQueryName;

  @override
  Future<void> runDnsQuery({required String name, required String type}) async {
    lastQueryName = name;
    _querying = true;
    notifyListeners();
    _result = DnsQueryResult(
      status: 'NOERROR',
      questionName: name,
      questionType: type,
      server: '',
      answers: [
        DnsQueryAnswer(
          name: name,
          type: type,
          ttl: 60,
          data: '198.18.0.9',
        ),
      ],
      authority: const [],
      additional: const [],
    );
    _error = null;
    _querying = false;
    notifyListeners();
  }
}

// -----------------------------------------------------------------------------
// 工具
// -----------------------------------------------------------------------------

Directory _tempDir(String tag) {
  final dir = Directory(
    '${Directory.systemTemp.path}/merdian_phase2_${tag}_${DateTime.now().microsecondsSinceEpoch}',
  );
  dir.createSync(recursive: true);
  return dir;
}

/// Windows 上存储层可能短暂持有文件句柄，清理失败不应让用例失败。
void _cleanupDir(Directory dir) {
  try {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  } catch (_) {
    // 忽略残留测试目录。
  }
}

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Widget _wrapScreen(Widget child, {bool dark = false}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: MeridianTheme.build(dark: dark),
    home: Scaffold(body: child),
  );
}

List<ActiveConnection> _sampleConnections() {
  final now = DateTime.now();
  return [
    ActiveConnection(
      id: 'c-1',
      network: 'TCP',
      type: 'Mixed',
      destination: 'zeta.example.com:443',
      rule: 'RuleSet (zeta)',
      chains: const ['HK-01', 'proxy'],
      uploadBytes: 1024,
      downloadBytes: 2048,
      uploadSpeed: 500,
      downloadSpeed: 1000,
      startTime: now.subtract(const Duration(seconds: 10)),
      processName: 'safari.exe',
    ),
    ActiveConnection(
      id: 'c-2',
      network: 'UDP',
      type: 'Tun',
      destination: 'alpha.example.com:443',
      rule: 'DomainSuffix (alpha.org)',
      chains: const ['US-02', 'auto'],
      uploadBytes: 50000,
      downloadBytes: 100000,
      uploadSpeed: 100,
      downloadSpeed: 200,
      startTime: now.subtract(const Duration(minutes: 5)),
      processName: 'chrome.exe',
    ),
    ActiveConnection(
      id: 'c-3',
      network: 'TCP',
      type: 'Mixed',
      destination: 'mid.example.com:80',
      rule: 'Match',
      chains: const ['direct'],
      uploadBytes: 10000,
      downloadBytes: 20000,
      uploadSpeed: 8000,
      downloadSpeed: 12000,
      startTime: now.subtract(const Duration(minutes: 2)),
      processName: '',
    ),
  ];
}

void main() {
  group('isFakeIp 识别 FakeIP 网段', () {
    test('IPv4 RFC 2544 198.18.0.0/15', () {
      expect(isFakeIp('198.18.0.1'), isTrue);
      expect(isFakeIp('198.18.255.255'), isTrue);
      expect(isFakeIp('198.19.0.1'), isTrue);
      expect(isFakeIp('198.19.255.254'), isTrue);
      expect(isFakeIp('198.17.0.1'), isFalse);
      expect(isFakeIp('198.20.0.1'), isFalse);
      expect(isFakeIp('93.184.216.34'), isFalse);
    });

    test('IPv6 fc00::/18 与其它文本', () {
      expect(isFakeIp('fc00::1'), isTrue);
      expect(isFakeIp('fc00:0:0:0:0:0:0:1'), isTrue);
      expect(isFakeIp('fc00:3fff::1'), isTrue);
      expect(isFakeIp('FC00::2'), isTrue);
      expect(isFakeIp('fc00:4000::1'), isFalse);
      expect(isFakeIp('fd00::1'), isFalse);
      expect(isFakeIp('2001:db8::1'), isFalse);
      expect(isFakeIp('example.com'), isFalse);
      expect(isFakeIp(''), isFalse);
    });
  });

  group('DnsQueryHistory 去重与容量', () {
    test('同域名+类型只保留最新一条，最多 10 条且最新在前', () {
      final history = DnsQueryHistory();
      for (var i = 0; i < 12; i++) {
        history.record(
          DnsQueryHistoryEntry(
            domain: 'host$i.example.com',
            recordType: 'A',
            status: 'NOERROR',
            elapsedMs: i,
          ),
        );
      }
      expect(history.entries, hasLength(10));
      expect(history.entries.first.domain, 'host11.example.com');

      history.record(
        const DnsQueryHistoryEntry(
          domain: 'host11.example.com',
          recordType: 'A',
          status: 'NXDOMAIN',
          elapsedMs: 99,
        ),
      );
      expect(history.entries, hasLength(10));
      expect(history.entries.first.status, 'NXDOMAIN');
      expect(
        history.entries.where((e) => e.domain == 'host11.example.com'),
        hasLength(1),
      );

      history.record(
        const DnsQueryHistoryEntry(
          domain: 'host11.example.com',
          recordType: 'AAAA',
          status: 'NOERROR',
          elapsedMs: 1,
        ),
      );
      expect(history.entries.first.recordType, 'AAAA');
    });
  });

  group('destinationHost 提取主机名', () {
    test('兼容 host:port、IPv6 与裸主机', () {
      expect(destinationHost('example.com:443'), 'example.com');
      expect(destinationHost('[2001:db8::1]:443'), '2001:db8::1');
      expect(destinationHost('93.184.216.34:443'), '93.184.216.34');
      expect(destinationHost('example.com'), 'example.com');
      expect(destinationHost(''), '');
    });
  });

  group('日志导出纯 Dart 助手', () {
    test('文件名带时间戳，内容按时间正序', () {
      expect(
        logExportFileName(DateTime(2026, 12, 7, 9, 5, 3)),
        'meridian-logs-20261207-090503.log',
      );

      final fmt = DateFormat('HH:mm:ss');
      final entries = [
        CoreLogEntry(
          sequence: 2,
          timestamp: DateTime(2026, 12, 7, 9, 0, 2),
          level: 'warn',
          message: 'second',
          source: 'sing-box',
        ),
        CoreLogEntry(
          sequence: 1,
          timestamp: DateTime(2026, 12, 7, 9, 0, 1),
          level: 'info',
          message: 'first',
          source: 'merdian',
        ),
      ];
      final text = buildLogExportText(entries, fmt);
      expect(
        text,
        '[09:00:01] [INFO] (merdian) first\n[09:00:02] [WARN] (sing-box) second',
      );
    });

    test('写入临时目录并读回', () async {
      final dir = _tempDir('export');
      addTearDown(() => _cleanupDir(dir));
      final file = await writeLogExportFile(
        directory: dir,
        fileName: 'meridian-logs-test.log',
        content: 'line-1\nline-2',
      );
      expect(file.existsSync(), isTrue);
      expect(file.readAsStringSync(), 'line-1\nline-2');
    });
  });

  group('ConnectionsScreen 双行卡片 / 抓包控制 / 一键规则', () {
    _FakeConnectionsController createController() {
      final dir = _tempDir('conn');
      addTearDown(() => _cleanupDir(dir));
      final ctrl = _FakeConnectionsController(
        storage: StorageService(overrideBaseDir: dir.path),
      );
      ctrl.telemetry.replaceConnections(_sampleConnections());
      addTearDown(ctrl.dispose);
      return ctrl;
    }

    testWidgets('420x900 窄屏渲染双行卡片且无桌面表头', (tester) async {
      _setSize(tester, const Size(420, 900));
      final controller = createController();

      await tester.pumpWidget(
        _wrapScreen(ConnectionsScreen(controller: controller)),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('目标'), findsNothing);
      expect(find.text('时长 ▼'), findsNothing);
      expect(find.text('zeta.example.com:443'), findsOneWidget);
      expect(find.text('safari.exe'), findsOneWidget);
      expect(find.text('RULE-SET'), findsOneWidget);
      expect(find.text('zeta'), findsOneWidget);
      expect(find.text('proxy › HK-01'), findsOneWidget);
      expect(find.byTooltip('终止此连接'), findsNWidgets(3));
    });

    testWidgets('暂停刷新冻结快照，继续刷新恢复实时', (tester) async {
      _setSize(tester, const Size(1000, 900));
      final controller = createController();

      await tester.pumpWidget(
        _wrapScreen(ConnectionsScreen(controller: controller)),
      );
      await tester.pumpAndSettle();
      expect(find.text('zeta.example.com:443'), findsOneWidget);

      await tester.tap(find.text('暂停刷新'));
      await tester.pumpAndSettle();
      expect(find.text('继续刷新'), findsOneWidget);

      controller.telemetry.replaceConnections([
        ActiveConnection(
          id: 'c-new',
          network: 'TCP',
          type: 'Mixed',
          destination: 'new.example.com:443',
          rule: 'Match',
          chains: const ['proxy'],
          uploadBytes: 1,
          downloadBytes: 1,
          startTime: DateTime.now(),
        ),
      ]);
      await tester.pumpAndSettle();

      expect(find.text('zeta.example.com:443'), findsOneWidget);
      expect(find.text('new.example.com:443'), findsNothing);

      await tester.tap(find.text('继续刷新'));
      await tester.pumpAndSettle();
      expect(find.text('new.example.com:443'), findsOneWidget);
      expect(find.text('zeta.example.com:443'), findsNothing);
    });

    testWidgets('已关闭连接历史自动归档并支持手动清空', (tester) async {
      _setSize(tester, const Size(1000, 900));
      final controller = createController();

      await tester.pumpWidget(
        _wrapScreen(ConnectionsScreen(controller: controller)),
      );
      await tester.pumpAndSettle();

      controller.telemetry.replaceConnections(
        _sampleConnections().where((c) => c.id != 'c-1').toList(),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('conn-subtab-closed')));
      await tester.pumpAndSettle();

      expect(find.text('zeta.example.com:443'), findsOneWidget);
      expect(find.text('已关闭'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('conn-clear-closed')));
      await tester.pumpAndSettle();
      expect(find.text('zeta.example.com:443'), findsNothing);
    });

    testWidgets('出站策略下拉筛选 Proxy / Direct / Block', (tester) async {
      _setSize(tester, const Size(1000, 900));
      final controller = createController();

      await tester.pumpWidget(
        _wrapScreen(ConnectionsScreen(controller: controller)),
      );
      await tester.pumpAndSettle();

      Future<void> selectPolicy(String label) async {
        await tester.tap(
          find.byKey(const ValueKey('conn-filter-policy-dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      await selectPolicy('Direct');
      expect(find.text('mid.example.com:80'), findsOneWidget);
      expect(find.text('zeta.example.com:443'), findsNothing);
      expect(find.text('alpha.example.com:443'), findsNothing);
      expect(find.text('筛选 1 项'), findsOneWidget);
      expect(find.byKey(const ValueKey('conn-filter-reset')), findsOneWidget);

      await selectPolicy('Proxy');
      expect(find.text('zeta.example.com:443'), findsOneWidget);
      expect(find.text('alpha.example.com:443'), findsOneWidget);
      expect(find.text('mid.example.com:80'), findsNothing);

      await selectPolicy('Block');
      expect(find.text('当前暂无活动连接'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('conn-filter-reset')));
      await tester.pumpAndSettle();
      expect(find.text('zeta.example.com:443'), findsOneWidget);
      expect(find.text('mid.example.com:80'), findsOneWidget);
      expect(find.textContaining('筛选 '), findsNothing);
      expect(find.byKey(const ValueKey('conn-filter-reset')), findsNothing);
    });

    testWidgets('详情弹窗一键写入域名 / 进程规则并提示重载', (tester) async {
      _setSize(tester, const Size(1000, 1000));
      final controller = createController();

      await tester.pumpWidget(
        _wrapScreen(ConnectionsScreen(controller: controller)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('zeta.example.com:443'));
      await tester.pumpAndSettle();
      expect(find.text('连接详情'), findsOneWidget);
      expect(find.text('域名加入直连'), findsOneWidget);
      expect(find.text('域名加入代理'), findsOneWidget);
      expect(find.text('进程加入直连'), findsOneWidget);

      await tester.ensureVisible(find.text('域名加入直连'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('域名加入直连'));
      await tester.pumpAndSettle();

      expect(controller.addedRuleBatches, hasLength(1));
      final rule = controller.addedRuleBatches.single.single;
      expect(rule.domainSuffixes, ['zeta.example.com']);
      expect(rule.outbound, 'direct');
      expect(find.text('立即重载'), findsOneWidget);

      await tester.ensureVisible(find.text('进程加入直连'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('进程加入直连'));
      await tester.pumpAndSettle();

      expect(controller.addedRuleBatches, hasLength(2));
      expect(controller.addedRuleBatches.last.single.processName, 'safari.exe');
    });
  });

  group('LogsScreen 页内筛选 / 动态调级 / 回到最新 / 导出', () {
    Future<AppController> createController(WidgetTester tester) async {
      final dir = _tempDir('logs');
      addTearDown(() => _cleanupDir(dir));
      final ctrl = AppController(
        storage: StorageService(overrideBaseDir: dir.path),
      );
      addTearDown(ctrl.dispose);
      // 真实文件 IO 必须放进 runAsync，否则 testWidgets 的 fake-async 会挂起。
      await tester.runAsync(() async {
        await ctrl.updateSettings(
          ctrl.settings.copyWith(
            logLevel: 'debug',
            enginePreference: EngineDriverPreference.externalProcess,
          ),
        );
      });
      return ctrl;
    }

    testWidgets('级别芯片过滤展示，下拉直接切换内核日志级别', (tester) async {
      final ctrl = await createController(tester);
      ctrl.debugAppendLog('debug-line', level: 'debug');
      ctrl.debugAppendLog('info-line', level: 'info');
      ctrl.debugAppendLog('warn-line', level: 'warn');
      ctrl.debugAppendLog('error-line', level: 'error');

      _setSize(tester, const Size(1000, 900));
      await tester.pumpWidget(_wrapScreen(LogsScreen(controller: ctrl)));
      await tester.pumpAndSettle();

      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.text('debug-line'), findsOneWidget);
      expect(find.text('info-line'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('logs-filter-level-dropdown')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Debug+').last);
      await tester.pumpAndSettle();
      expect(find.text('debug-line'), findsOneWidget);
      expect(find.text('info-line'), findsOneWidget);
      expect(find.text('warn-line'), findsOneWidget);
      expect(find.text('error-line'), findsOneWidget);
      expect(find.text('筛选 1 项'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('logs-filter-level-dropdown')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Warn+').last);
      await tester.pumpAndSettle();
      expect(find.text('warn-line'), findsOneWidget);
      expect(find.text('error-line'), findsOneWidget);
      expect(find.text('debug-line'), findsNothing);
      expect(find.text('info-line'), findsNothing);

      // 一键重置页内筛选。
      await tester.tap(find.byKey(const ValueKey('logs-filter-reset')));
      await tester.pumpAndSettle();
      expect(find.text('debug-line'), findsOneWidget);
      expect(find.byKey(const ValueKey('logs-filter-reset')), findsNothing);

      // 页内下拉调级：双向同步到 AppController。
      await tester.tap(
        find.byKey(const ValueKey('logs-kernel-level-dropdown')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Error').last);
      await tester.pumpAndSettle();

      expect(ctrl.settings.logLevel, 'error');
      expect(find.text('error-line'), findsOneWidget);
      expect(find.text('warn-line'), findsNothing);
    });

    testWidgets('滚动离开实时边缘出现「回到最新」，点击恢复跟随', (tester) async {
      final ctrl = await createController(tester);
      for (var i = 0; i < 40; i++) {
        ctrl.debugAppendLog('scroll-line-$i', level: 'info');
      }

      _setSize(tester, const Size(900, 700));
      await tester.pumpWidget(_wrapScreen(LogsScreen(controller: ctrl)));
      await tester.pumpAndSettle();

      expect(find.text('回到最新（恢复实时跟随）'), findsNothing);

      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();

      expect(find.text('回到最新（恢复实时跟随）'), findsOneWidget);

      await tester.tap(find.text('回到最新（恢复实时跟随）'));
      await tester.pumpAndSettle();
      expect(find.text('回到最新（恢复实时跟随）'), findsNothing);
    });

    testWidgets('导出 .log 通过注入写盘并提示路径', (tester) async {
      final ctrl = await createController(tester);
      ctrl.debugAppendLog('export-line', level: 'info');

      String? captured;
      _setSize(tester, const Size(1000, 900));
      await tester.pumpWidget(
        _wrapScreen(
          LogsScreen(
            controller: ctrl,
            logExportOverride: (content) async {
              captured = content;
              return r'C:\exports\meridian-logs-test.log';
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('导出 .log'));
      await tester.pumpAndSettle();

      expect(captured, isNotNull);
      expect(captured, contains('export-line'));
      expect(
        find.textContaining(r'已导出 1 条日志：C:\exports\meridian-logs-test.log'),
        findsOneWidget,
      );
      expect(find.text('复制路径'), findsOneWidget);
    });
  });

  group('DnsQueryScreen FakeIP 与手动解析诊断', () {
    testWidgets('实时记录命中 FakeIP 时展示醒目徽章', (tester) async {
      final dir = _tempDir('dns_live');
      addTearDown(() => _cleanupDir(dir));
      final ctrl = AppController(
        storage: StorageService(overrideBaseDir: dir.path),
      );
      addTearDown(ctrl.dispose);
      ctrl.debugSetLifecycleState(TunnelLifecycleState.connected);
      ctrl.ingestTelemetryLog(
        '[1 3ms] dns: lookup succeed for fake.example: 198.18.0.9',
      );

      _setSize(tester, const Size(1280, 800));
      await tester.pumpWidget(_wrapScreen(DnsQueryScreen(controller: ctrl)));
      await tester.pump();

      expect(find.text('fake.example'), findsOneWidget);
      expect(find.text('198.18.0.9'), findsOneWidget);
      expect(find.text('FakeIP'), findsOneWidget);
    });

    testWidgets('手动解析展示耗时 / 服务器规则兜底 / FakeIP 与快捷芯片', (tester) async {
      final dir = _tempDir('dns_manual');
      addTearDown(() => _cleanupDir(dir));
      final ctrl = _FakeDnsController(
        storage: StorageService(overrideBaseDir: dir.path),
      );
      addTearDown(ctrl.dispose);

      _setSize(tester, const Size(900, 1000));
      await tester.pumpWidget(_wrapScreen(DnsQueryScreen(controller: ctrl)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('手动解析'));
      await tester.pumpAndSettle();

      // 常用测试域名芯片。
      for (final domain in const [
        'google.com',
        'github.com',
        'baidu.com',
        'bilibili.com',
      ]) {
        expect(find.widgetWithText(ActionChip, domain), findsOneWidget);
      }

      await tester.enterText(find.byType(TextField).last, 'example.com');
      await tester.tap(find.text('查询'));
      await tester.pumpAndSettle();

      expect(ctrl.lastQueryName, 'example.com');
      expect(find.textContaining('解析耗时'), findsOneWidget);
      expect(find.text('FakeIP'), findsOneWidget);
      expect(find.text('服务器 -'), findsOneWidget);
      expect(find.text('规则 -'), findsOneWidget);
      expect(find.text('最近查询'), findsOneWidget);

      // 点击快捷芯片回填并立即重查。
      await tester.tap(find.widgetWithText(ActionChip, 'github.com'));
      await tester.pumpAndSettle();
      expect(ctrl.lastQueryName, 'github.com');
    });
  });
}
