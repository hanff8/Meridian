import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/connections/connection_badges.dart';
import 'package:meridian/ui/screens/connections/connection_facet_sidebar.dart';
import 'package:meridian/ui/screens/connections/connection_models.dart';
import 'package:meridian/ui/screens/connections_screen.dart';
import 'package:meridian/ui/screens/dns_query_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

class _FakeConnectedController extends AppController {
  _FakeConnectedController({super.storage, bool connected = true})
    : _connected = connected;

  bool _connected;
  final List<String> closedIds = [];
  bool closedAll = false;

  set connected(bool value) {
    _connected = value;
    notifyListeners();
  }

  @override
  bool get isConnected => _connected;

  @override
  Future<void> closeConnection(String id) async {
    closedIds.add(id);
    telemetry.replaceConnections(
      connections.where((c) => c.id != id).toList(),
    );
  }

  @override
  Future<void> closeAllConnections() async {
    closedAll = true;
    telemetry.replaceConnections(const []);
  }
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

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Widget _wrapScreen(AppController controller, {bool dark = false}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: MeridianTheme.build(dark: dark),
    home: Scaffold(body: ConnectionsScreen(controller: controller)),
  );
}

List<String> _visibleRowDestinationsByY(
  WidgetTester tester,
  List<String> destinations,
) {
  final found = <(String, double)>[];
  for (final dest in destinations) {
    final finder = find.text(dest);
    expect(finder, findsOneWidget, reason: '未找到唯一目标行 $dest');
    found.add((dest, tester.getCenter(finder).dy));
  }
  found.sort((a, b) => a.$2.compareTo(b.$2));
  return found.map((e) => e.$1).toList();
}

Future<void> _selectDropdownValue(
  WidgetTester tester,
  String keyName,
  String label,
) async {
  await tester.tap(find.byKey(ValueKey<String>(keyName)));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('merdian_conn_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  _FakeConnectedController createController({bool connected = true}) {
    final ctrl = _FakeConnectedController(
      storage: StorageService(overrideBaseDir: tempDir.path),
      connected: connected,
    );
    if (connected) {
      ctrl.telemetry.replaceConnections(_sampleConnections());
    }
    addTearDown(ctrl.dispose);
    return ctrl;
  }

  testWidgets('桌面宽屏 1280x800 渲染一级页签、子页签、双栏分组侧栏与独立表头', (tester) async {
    _setViewport(tester, const Size(1280, 800));
    final controller = createController();

    await tester.pumpWidget(_wrapScreen(controller));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    // 一级页签：连接 / DNS 查询
    expect(find.byKey(const ValueKey<String>('requests-tab-connections')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('requests-tab-dns')), findsOneWidget);

    // 连接子页签：活动连接 / 已关闭连接，且已移除旧「保留已关闭」按钮
    expect(find.byKey(const ValueKey<String>('conn-subtab-active')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('conn-subtab-closed')), findsOneWidget);
    expect(find.text('保留已关闭'), findsNothing);

    // 下拉筛选器
    expect(find.byKey(const ValueKey<String>('conn-filter-network-dropdown')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('conn-filter-policy-dropdown')), findsOneWidget);

    // 左侧分组侧栏（默认「按客户端」）
    expect(find.text('按客户端'), findsOneWidget);
    expect(find.text('按主机名'), findsOneWidget);
    expect(find.text('所有客户端'), findsOneWidget);
    expect(find.text('本地程序'), findsOneWidget);

    // 全部独立表头列，默认按「时间」降序
    final headerFinders = <String, Finder>{
      '时间': find.text('时间 ▼'),
      '客户端': find.text('客户端'),
      '目标': find.text('目标'),
      '规则': find.text('规则'),
      '策略': find.text('策略'),
      '上传': find.text('上传'),
      '下载': find.text('下载'),
      '时长': find.text('时长'),
      '方法': find.text('方法'),
    };
    final headerPositions = <String, Offset>{};
    for (final entry in headerFinders.entries) {
      expect(entry.value, findsOneWidget, reason: '缺少独立列头 ${entry.key}');
      headerPositions[entry.key] = tester.getCenter(entry.value);
    }

    final orderedKeys = const [
      '时间',
      '客户端',
      '目标',
      '规则',
      '策略',
      '上传',
      '下载',
      '时长',
      '方法',
    ];
    final baseY = headerPositions[orderedKeys.first]!.dy;
    for (var i = 0; i < orderedKeys.length; i++) {
      final pos = headerPositions[orderedKeys[i]]!;
      expect((pos.dy - baseY).abs(), lessThan(2.0), reason: '列头 ${orderedKeys[i]} 不在同一行');
      if (i > 0) {
        expect(pos.dx, greaterThan(headerPositions[orderedKeys[i - 1]]!.dx));
      }
    }

    // 结构化规则标签与载荷
    expect(find.text('RULE-SET'), findsOneWidget);
    expect(find.text('zeta'), findsOneWidget);
    expect(find.text('DOMAIN-SUFFIX'), findsOneWidget);
    expect(find.text('alpha.org'), findsOneWidget);
    expect(find.text('FINAL'), findsOneWidget);

    // 彩色方法胶囊（HTTPS / UDP / HTTP）
    expect(find.text('HTTPS'), findsOneWidget);
    expect(find.text('UDP'), findsWidgets);
    expect(find.text('HTTP'), findsOneWidget);

    // 进程为空显示占位符「—」
    expect(find.text('—'), findsOneWidget);
  });

  testWidgets('左侧栏支持按客户端与按主机名筛选及复位', (tester) async {
    _setViewport(tester, const Size(1280, 800));
    final controller = createController();

    await tester.pumpWidget(_wrapScreen(controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('chrome.exe').first);
    await tester.pumpAndSettle();
    expect(find.text('alpha.example.com:443'), findsOneWidget);
    expect(find.text('zeta.example.com:443'), findsNothing);
    expect(find.text('mid.example.com:80'), findsNothing);

    await tester.tap(find.text('所有客户端'));
    await tester.pumpAndSettle();
    expect(find.text('zeta.example.com:443'), findsOneWidget);
    expect(find.text('mid.example.com:80'), findsOneWidget);

    await tester.tap(find.text('按主机名'));
    await tester.pumpAndSettle();
    expect(find.text('所有主机'), findsOneWidget);
    expect(find.text('目标主机'), findsOneWidget);

    await tester.tap(find.text('mid.example.com'));
    await tester.pumpAndSettle();
    expect(find.text('mid.example.com:80'), findsOneWidget);
    expect(find.text('zeta.example.com:443'), findsNothing);

    await tester.tap(find.text('所有主机'));
    await tester.pumpAndSettle();
    expect(find.text('zeta.example.com:443'), findsOneWidget);
  });

  testWidgets('断开后仍可在「已关闭连接」回溯归档历史、侧栏筛选并清空', (tester) async {
    _setViewport(tester, const Size(1280, 800));
    final controller = createController();

    await tester.pumpWidget(_wrapScreen(controller));
    await tester.pumpAndSettle();

    // 模拟代理断开：endSession 归档所有连接
    controller.telemetry.endSession();
    controller.connected = false;
    await tester.pumpAndSettle();

    // 活动连接页签显示未连接与快捷入口
    expect(find.text('当前未连接代理'), findsOneWidget);
    expect(find.text('查看已关闭历史 (3)'), findsOneWidget);

    // 点击快捷入口切到「已关闭连接」，即使未连接仍渲染表格与侧栏
    await tester.tap(find.byKey(const ValueKey<String>('conn-view-closed-history')));
    await tester.pumpAndSettle();

    expect(find.text('按客户端'), findsOneWidget);
    expect(find.text('zeta.example.com:443'), findsOneWidget);
    expect(find.text('alpha.example.com:443'), findsOneWidget);
    expect(find.text('mid.example.com:80'), findsOneWidget);
    expect(find.text('已关闭'), findsNWidgets(3));
    expect(tester.takeException(), isNull);

    // 下拉筛选在断开的历史视图仍可用
    await _selectDropdownValue(tester, 'conn-filter-policy-dropdown', 'Direct');
    expect(find.text('mid.example.com:80'), findsOneWidget);
    expect(find.text('zeta.example.com:443'), findsNothing);

    // 清空历史
    await tester.tap(find.byKey(const ValueKey<String>('conn-clear-closed')));
    await tester.pumpAndSettle();
    expect(find.text('暂无已关闭连接记录'), findsOneWidget);
  });

  testWidgets('切换一级页签「DNS 查询」嵌入 DnsQueryScreen', (tester) async {
    _setViewport(tester, const Size(1280, 800));
    final controller = createController();
    controller.ingestTelemetryLog(
      '[1 3ms] dns: lookup succeed for example.com: 93.184.216.34',
    );

    await tester.pumpWidget(_wrapScreen(controller));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('requests-tab-dns')));
    await tester.pumpAndSettle();

    expect(find.byType(DnsQueryScreen), findsOneWidget);
    expect(find.text('example.com'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dns-subtab-active')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dns-subtab-closed')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('支持全列排序与升降序切换', (tester) async {
    _setViewport(tester, const Size(1280, 800));
    final controller = createController();
    const allDestinations = [
      'zeta.example.com:443',
      'alpha.example.com:443',
      'mid.example.com:80',
    ];

    await tester.pumpWidget(_wrapScreen(controller));
    await tester.pumpAndSettle();

    expect(
      _visibleRowDestinationsByY(tester, allDestinations),
      equals(['zeta.example.com:443', 'mid.example.com:80', 'alpha.example.com:443']),
    );

    await tester.tap(find.text('规则'));
    await tester.pumpAndSettle();
    expect(find.text('规则 ▲'), findsOneWidget);
    expect(
      _visibleRowDestinationsByY(tester, allDestinations),
      equals(['alpha.example.com:443', 'mid.example.com:80', 'zeta.example.com:443']),
    );

    await tester.tap(find.text('规则 ▲'));
    await tester.pumpAndSettle();
    expect(find.text('规则 ▼'), findsOneWidget);
    expect(
      _visibleRowDestinationsByY(tester, allDestinations),
      equals(['zeta.example.com:443', 'mid.example.com:80', 'alpha.example.com:443']),
    );

    await tester.tap(find.text('策略'));
    await tester.pumpAndSettle();
    expect(find.text('策略 ▲'), findsOneWidget);
    expect(
      _visibleRowDestinationsByY(tester, allDestinations),
      equals(['alpha.example.com:443', 'mid.example.com:80', 'zeta.example.com:443']),
    );

    await tester.tap(find.text('上传'));
    await tester.pumpAndSettle();
    expect(find.text('上传 ▼'), findsOneWidget);
    expect(
      _visibleRowDestinationsByY(tester, allDestinations),
      equals(['alpha.example.com:443', 'mid.example.com:80', 'zeta.example.com:443']),
    );

    await tester.tap(find.text('下载'));
    await tester.pumpAndSettle();
    expect(find.text('下载 ▼'), findsOneWidget);
    await tester.tap(find.text('下载 ▼'));
    await tester.pumpAndSettle();
    expect(find.text('下载 ▲'), findsOneWidget);
    expect(
      _visibleRowDestinationsByY(tester, allDestinations),
      equals(['zeta.example.com:443', 'mid.example.com:80', 'alpha.example.com:443']),
    );

    await tester.tap(find.text('方法'));
    await tester.pumpAndSettle();
    expect(find.text('方法 ▲'), findsOneWidget);
    expect(
      _visibleRowDestinationsByY(tester, allDestinations).last,
      equals('alpha.example.com:443'),
    );
  });

  testWidgets('窄屏手机 360x800 亮/暗双主题渲染无溢出并支持底部筛选弹窗', (tester) async {
    _setViewport(tester, const Size(360, 800));
    final controller = createController();

    for (final dark in [false, true]) {
      await tester.pumpWidget(_wrapScreen(controller, dark: dark));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('目标'), findsNothing);
      expect(find.text('时间 ▼'), findsNothing);
      expect(find.text('zeta.example.com:443'), findsOneWidget);
      expect(find.text('alpha.example.com:443'), findsOneWidget);
      expect(find.text('mid.example.com:80'), findsOneWidget);
    }

    await tester.tap(find.widgetWithText(ActionChip, '按客户端'));
    await tester.pumpAndSettle();
    expect(find.text('所有客户端'), findsOneWidget);
    await tester.tap(find.text('chrome.exe').last);
    await tester.pumpAndSettle();

    expect(find.text('alpha.example.com:443'), findsOneWidget);
    expect(find.text('zeta.example.com:443'), findsNothing);
    expect(find.text('筛选 1 项'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('conn-filter-reset')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey<String>('conn-filter-reset')));
    await tester.pumpAndSettle();
    expect(find.text('zeta.example.com:443'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('conn-filter-reset')), findsNothing);
    expect(tester.takeException(), isNull);

    expect(
      find.byWidgetPredicate(
        (w) =>
            w is SingleChildScrollView &&
            w.scrollDirection == Axis.horizontal,
      ),
      findsNothing,
    );
  });

  testWidgets('暗色主题下拉筛选协议与策略、详情弹窗、关闭连接正常', (tester) async {
    _setViewport(tester, const Size(1280, 800));
    final controller = createController();

    await tester.pumpWidget(_wrapScreen(controller, dark: true));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('zeta.example.com:443'));
    await tester.pumpAndSettle();
    expect(find.text('连接详情'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();

    await _selectDropdownValue(tester, 'conn-filter-network-dropdown', 'UDP');
    expect(find.text('alpha.example.com:443'), findsOneWidget);
    expect(find.text('zeta.example.com:443'), findsNothing);
    expect(find.text('筛选 1 项'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('conn-filter-reset')), findsOneWidget);

    await _selectDropdownValue(tester, 'conn-filter-network-dropdown', '全部协议');
    await _selectDropdownValue(tester, 'conn-filter-policy-dropdown', 'Direct');
    expect(find.text('mid.example.com:80'), findsOneWidget);
    expect(find.text('zeta.example.com:443'), findsNothing);

    await tester.enterText(find.byType(TextField), 'mid');
    await tester.pumpAndSettle();
    expect(find.text('筛选 2 项'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('conn-search-clear')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('conn-filter-reset')));
    await tester.pumpAndSettle();
    expect(find.text('zeta.example.com:443'), findsOneWidget);
    expect(find.text('mid.example.com:80'), findsOneWidget);
    expect(find.textContaining('筛选 '), findsNothing);
    expect(find.byKey(const ValueKey<String>('conn-filter-reset')), findsNothing);

    await tester.enterText(find.byType(TextField), 'RuleSet');
    await tester.pumpAndSettle();
    expect(find.text('zeta.example.com:443'), findsOneWidget);
    expect(find.text('alpha.example.com:443'), findsNothing);
    expect(find.text('筛选 1 项'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('conn-search-clear')));
    await tester.pumpAndSettle();
    expect(find.text('alpha.example.com:443'), findsOneWidget);
    expect(find.textContaining('筛选 '), findsNothing);
    await tester.tap(find.byTooltip('终止此连接').first);
    await tester.pumpAndSettle();
    expect(controller.closedIds, equals(['c-1']));
    expect(controller.telemetry.closedConnections.map((c) => c.id), ['c-1']);

    await tester.tap(find.text('断开全部'));
    await tester.pumpAndSettle();
    expect(controller.closedAll, isTrue);
    expect(find.text('当前暂无活动连接'), findsOneWidget);
  });

  testWidgets('tabSelector 外部控制切换一级页签', (tester) async {
    _setViewport(tester, const Size(1280, 800));
    final controller = createController();
    final selector = ValueNotifier<RequestsPrimaryTab>(
      RequestsPrimaryTab.connections,
    );
    addTearDown(selector.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(
          body: ConnectionsScreen(
            controller: controller,
            tabSelector: selector,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DnsQueryScreen), findsNothing);

    selector.value = RequestsPrimaryTab.dns;
    await tester.pumpAndSettle();
    expect(find.byType(DnsQueryScreen), findsOneWidget);
  });

  group('parseConnectionRule 兼容 Clash 与 sing-box 原生规则格式', () {
    test('解析 sing-box rule_set / domain_suffix 数组 / final 与动作后缀', () {
      final r1 = parseConnectionRule('rule_set=geosite-cn => route');
      expect(r1.type, 'RULE-SET');
      expect(r1.payload, 'geosite-cn');

      final r2 = parseConnectionRule(
        'domain_suffix=[google.com googleapis.com gstatic.com youtube.com ytimg.com] => route',
      );
      expect(r2.type, 'DOMAIN-SUFFIX');
      expect(r2.payload, 'google.com 等 5 项');

      final r3 = parseConnectionRule(
        'domain_suffix=[a.com, b.com] => reject',
      );
      expect(r3.type, 'DOMAIN-SUFFIX');
      expect(r3.payload, 'a.com, b.com');

      final r4 = parseConnectionRule('domain_suffix=[only.com] => route');
      expect(r4.type, 'DOMAIN-SUFFIX');
      expect(r4.payload, 'only.com');

      final r5 = parseConnectionRule(
        'domain_suffix=[a.com b.com c.com] network=tcp => route',
      );
      expect(r5.type, 'DOMAIN-SUFFIX');
      expect(r5.payload, 'a.com 等 3 项');

      final r6 = parseConnectionRule(
        'ip_cidr=[192.168.0.0/16 10.0.0.0/8 172.16.0.0/12] => route',
      );
      expect(r6.type, 'IP-CIDR');
      expect(r6.payload, '192.168.0.0/16 等 3 项');

      final r7 = parseConnectionRule('final => route');
      expect(r7.type, 'FINAL');
      expect(r7.payload, isEmpty);

      final r8 = parseConnectionRule('match => hijack-dns');
      expect(r8.type, 'FINAL');
      expect(r8.payload, isEmpty);

      final r9 = parseConnectionRule('RuleSet (adg.list)');
      expect(r9.type, 'RULE-SET');
      expect(r9.payload, 'adg.list');
    });

    testWidgets('桌面 1280x800 渲染超长 sing-box 原生规则不重叠相邻列', (tester) async {
      _setViewport(tester, const Size(1280, 800));
      final now = DateTime.now();
      final controller = _FakeConnectedController(
        storage: StorageService(overrideBaseDir: tempDir.path),
      );
      controller.telemetry.replaceConnections([
        ActiveConnection(
          id: 'sb-1',
          network: 'TCP',
          type: 'Mixed',
          destination: 'www.baidu.com:443',
          rule: 'rule_set=geosite-cn => route',
          chains: const ['direct'],
          uploadBytes: 1234,
          downloadBytes: 5678,
          startTime: now.subtract(const Duration(seconds: 5)),
          processName: 'chrome.exe',
        ),
        ActiveConnection(
          id: 'sb-2',
          network: 'TCP',
          type: 'Tun',
          destination: 'www.google.com:443',
          rule:
              'domain_suffix=[google.com googleapis.com gstatic.com youtube.com ytimg.com] => route',
          chains: const ['HK-01', 'proxy'],
          uploadBytes: 2048,
          downloadBytes: 4096,
          startTime: now.subtract(const Duration(seconds: 15)),
          processName: 'chrome.exe',
        ),
        ActiveConnection(
          id: 'sb-3',
          network: 'UDP',
          type: 'Tun',
          destination: '1.1.1.1:53',
          rule: 'final => route',
          chains: const ['SG-02', 'proxy'],
          uploadBytes: 512,
          downloadBytes: 1024,
          startTime: now.subtract(const Duration(seconds: 25)),
          processName: 'curl.exe',
        ),
      ]);
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrapScreen(controller));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('RULE-SET'), findsOneWidget);
      expect(find.text('geosite-cn'), findsOneWidget);
      expect(find.text('DOMAIN-SUFFIX'), findsOneWidget);
      expect(find.text('google.com 等 5 项'), findsOneWidget);
      expect(find.text('FINAL'), findsOneWidget);

      final policyHeaderRect = tester.getRect(find.text('策略'));
      final uploadHeaderRect = tester.getRect(find.text('上传'));
      final downloadHeaderRect = tester.getRect(find.text('下载'));

      final badges = find.byType(ConnectionRuleBadge);
      expect(badges, findsNWidgets(3));
      for (final element in badges.evaluate()) {
        final badgeRect = tester.getRect(find.byWidget(element.widget));
        expect(
          badgeRect.right,
          lessThanOrEqualTo(policyHeaderRect.left),
          reason: '规则徽章不应向右压盖策略列',
        );
        expect(badgeRect.right, lessThanOrEqualTo(uploadHeaderRect.left));
        expect(badgeRect.right, lessThanOrEqualTo(downloadHeaderRect.left));
      }
    });
  });

  testWidgets('未连接时切换活动连接与已关闭连接保持双栏骨架与工具条位置完全一致', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final controller = AppController(
      storage: StorageService(overrideBaseDir: tempDir.path),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(_wrapScreen(controller));
    await tester.pumpAndSettle();

    expect(find.byType(ConnectionFacetSidebar), findsOneWidget);
    final activeSubTabRect = tester.getRect(
      find.byKey(const ValueKey<String>('conn-subtab-active')),
    );
    final activeSearchRect = tester.getRect(
      find.byType(TextField).first,
    );

    await tester.tap(find.byKey(const ValueKey<String>('conn-subtab-closed')));
    await tester.pumpAndSettle();

    expect(find.byType(ConnectionFacetSidebar), findsOneWidget);
    final closedSubTabRect = tester.getRect(
      find.byKey(const ValueKey<String>('conn-subtab-active')),
    );
    final closedSearchRect = tester.getRect(
      find.byType(TextField).first,
    );

    expect(closedSubTabRect.left, activeSubTabRect.left);
    expect(closedSubTabRect.top, activeSubTabRect.top);
    expect(closedSearchRect.left, activeSearchRect.left);
    expect(closedSearchRect.top, activeSearchRect.top);
    expect(tester.takeException(), isNull);
  });
}
