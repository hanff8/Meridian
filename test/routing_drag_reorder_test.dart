import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/dns_route_builder.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/routing_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

/// DNS / 路由规则拖拽排序（FE-2）与混合只读回归。
///
/// 真实文件 IO 的 updateSettings 在 testWidgets 的 fake-async 下不会推进，
/// 所以 controller 初始化统一放 setUpAll，拖拽后用 runAsync 等落盘完成。

late AppController _editable;
late AppController _hybrid;
late AppController _narrow;

String _tmpDir(String name) {
  final dir = Directory('${Directory.systemTemp.path}/merdian_drag_$name');
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  dir.createSync(recursive: true);
  return dir.path;
}

const _dnsRules = <DnsRule>[
  DnsRule(
    id: 'dns-a',
    domainSuffixes: ['a.example'],
    server: 'dns-remote',
  ),
  DnsRule(
    id: 'dns-b',
    domainSuffixes: ['b.example'],
    server: 'dns-direct',
  ),
  DnsRule(
    id: 'dns-c',
    domainSuffixes: ['c.example'],
    server: 'dns-local',
  ),
];

const _routeRules = <RouteRule>[
  RouteRule(
    id: 'route-a',
    domainSuffixes: ['a.example'],
    outbound: 'proxy',
  ),
  RouteRule(
    id: 'route-b',
    domainSuffixes: ['b.example'],
    outbound: 'direct',
  ),
];

/// 超长匹配条件：验证 360 宽卡片里的两行布局不会横向溢出。
const _longDnsRule = DnsRule(
  id: 'dns-long',
  domains: [
    'very-long-subdomain-alpha.example.com',
    'very-long-subdomain-beta.example.com',
    'very-long-subdomain-gamma.example.com',
  ],
  domainSuffixes: [
    'very-long-suffix-alpha.example.com',
    'very-long-suffix-beta.example.com',
    'very-long-suffix-gamma.example.com',
  ],
  domainKeywords: ['very-long-keyword-alpha', 'very-long-keyword-beta'],
  server: 'dns-remote',
);

const _longRouteRule = RouteRule(
  id: 'route-long',
  domains: [
    'very-long-subdomain-alpha.example.com',
    'very-long-subdomain-beta.example.com',
    'very-long-subdomain-gamma.example.com',
  ],
  domainSuffixes: [
    'very-long-suffix-alpha.example.com',
    'very-long-suffix-beta.example.com',
  ],
  outbound: 'proxy',
);

Map<String, dynamic> _rawConfig() => {
      'outbounds': [
        {'type': 'direct', 'tag': 'direct'},
        {
          'type': 'vless',
          'tag': 'node',
          'server': 'hk.example.net',
          'server_port': 443,
          'uuid': '11111111-1111-1111-1111-111111111111',
        },
      ],
      'dns': {
        'servers': [
          {'type': 'udp', 'tag': 'dns-direct', 'server': '223.5.5.5'},
          {'type': 'local', 'tag': 'dns-local'},
        ],
        'rules': [
          {'domain_suffix': ['pinned.example'], 'server': 'dns-direct'},
        ],
        'final': 'dns-direct',
      },
      'route': {
        'rules': [
          {'domain_suffix': ['config.example'], 'outbound': 'node'},
        ],
        'final': 'node',
      },
    };

void main() {
  setUpAll(() async {
    final storage = StorageService(overrideBaseDir: _tmpDir('editable'));
    _editable = AppController(storage: storage);
    await _editable.initialize();
    await _editable.updateSettings(
      _editable.settings.copyWith(
        dnsRules: _dnsRules,
        routeRules: _routeRules,
      ),
    );

    final hybridStorage = StorageService(overrideBaseDir: _tmpDir('hybrid'));
    await hybridStorage.saveProfiles([
      ProfileEntry(
        id: 'raw',
        name: 'raw',
        kind: ProfileKind.localConfig,
        updatedAt: DateTime(2026, 1, 1),
        rawSingBoxJson: jsonEncode(_rawConfig()),
      ),
    ]);
    await hybridStorage.saveActiveProfileId('raw');
    _hybrid = AppController(storage: hybridStorage);
    await _hybrid.initialize();
    // 导入配置会强制关闭覆盖开关；这里保持关闭，模拟混合只读。
    await _hybrid.updateSettings(
      _hybrid.settings.copyWith(
        overrideProfileDns: false,
        overrideProfileRoute: false,
        dnsRules: _dnsRules,
        routeRules: _routeRules,
      ),
    );

    final narrowStorage = StorageService(overrideBaseDir: _tmpDir('narrow'));
    _narrow = AppController(storage: narrowStorage);
    await _narrow.initialize();
    await _narrow.updateSettings(
      _narrow.settings.copyWith(
        dnsRules: const [_longDnsRule, ..._dnsRules],
        routeRules: const [_longRouteRule, ..._routeRules],
      ),
    );
  });

  tearDownAll(() {
    _editable.dispose();
    _hybrid.dispose();
    _narrow.dispose();
  });

  Future<void> pumpScreen(
    WidgetTester tester,
    AppController controller, {
    Size size = const Size(1200, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(body: RoutingScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).first);
    await tester.pumpAndSettle();
  }

  /// 拖拽后等待 controller 的落盘 / 热重载逻辑完成。
  Future<void> settlePersistence(WidgetTester tester) async {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 350)),
    );
    await tester.pumpAndSettle();
  }

  List<String> idsOf(Iterable<String> values) => List<String>.of(values);

  /// 抓着手柄分步拖动：一次性大位移在 Reorderable 手势竞技场里可能被滚动
  /// 识别器抢走，分步 move + pump 更接近真实拖拽。
  Future<void> dragHandleBy(
    WidgetTester tester,
    Finder handle,
    double dy,
  ) async {
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 60));
    const steps = 12;
    for (var i = 0; i < steps; i++) {
      await gesture.moveBy(Offset(0, dy / steps));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Future<void> scrollToRuleHandles(
    WidgetTester tester, {
    String targetBadge = '#1',
  }) async {
    final scrollable = find
        .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .first;
    await tester.scrollUntilVisible(
      find.text(targetBadge),
      300,
      scrollable: scrollable,
    );
    // 再向下滚动一小段，让规则卡片完整位于视口内并留出拖拽空间。
    await tester.drag(scrollable, const Offset(0, -240));
    await tester.pumpAndSettle();
  }

  testWidgets('DNS 规则可通过手柄拖拽排序并持久化', (tester) async {
    await pumpScreen(tester, _editable);
    await openTab(tester, 'DNS');
    await scrollToRuleHandles(tester, targetBadge: '#3');

    final before = idsOf(_editable.settings.dnsRules.map((r) => r.id));
    expect(before, ['dns-a', 'dns-b', 'dns-c']);
    expect(find.byIcon(Icons.drag_indicator_rounded), findsNWidgets(3));

    // 把第一条向下拖到第二条之后。
    await dragHandleBy(
      tester,
      find.byIcon(Icons.drag_indicator_rounded).first,
      70,
    );
    await settlePersistence(tester);

    expect(
      idsOf(_editable.settings.dnsRules.map((r) => r.id)),
      ['dns-b', 'dns-a', 'dns-c'],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('路由规则可通过手柄拖拽排序并持久化', (tester) async {
    await pumpScreen(tester, _editable);
    await openTab(tester, '路由');
    await scrollToRuleHandles(tester, targetBadge: '#2');

    expect(
      idsOf(_editable.settings.routeRules.map((r) => r.id)),
      ['route-a', 'route-b'],
    );

    await dragHandleBy(
      tester,
      find.byIcon(Icons.drag_indicator_rounded).first,
      120,
    );
    await settlePersistence(tester);

    expect(
      idsOf(_editable.settings.routeRules.map((r) => r.id)),
      ['route-b', 'route-a'],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('原生直通只读态提示且禁止拖拽', (tester) async {
    await pumpScreen(tester, _hybrid);
    await openTab(tester, 'DNS');
    await scrollToRuleHandles(tester, targetBadge: 'DNS 规则');

    expect(find.textContaining('当前为原生直通配置'), findsWidgets);
    final listeners = tester.widgetList<ReorderableDragStartListener>(
      find.byType(ReorderableDragStartListener),
    );
    for (final listener in listeners) {
      expect(listener.enabled, isFalse);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('360×800 超长匹配条件规则卡片零溢出', (tester) async {
    await pumpScreen(tester, _narrow, size: const Size(360, 800));

    for (final tab in const ['DNS', '路由']) {
      await tester.ensureVisible(find.text(tab).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(tab).first, warnIfMissed: false);
      await tester.pumpAndSettle();
      await scrollToRuleHandles(tester, targetBadge: '#1');
      expect(find.text('#1'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$tab 页出现溢出或异常');
    }
  });
}
