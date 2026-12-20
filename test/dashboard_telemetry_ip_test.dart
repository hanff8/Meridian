import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/net/outbound_ip_detector.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/dashboard_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/meridian_components.dart';
import 'package:meridian/ui/widgets/meridian_globe.dart';

String _tmpDir(String name) {
  final dir = Directory('${Directory.systemTemp.path}/merdian_test_$name');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir.path;
}

AppController _controller(String name, {OutboundIpDetector? detector}) {
  return AppController(
    storage: StorageService(overrideBaseDir: _tmpDir(name)),
    outboundIpDetector: detector,
  );
}

OutboundIpDetector _fakeDetector({
  String ip = '203.0.113.42',
  Object? error,
}) {
  return OutboundIpDetector(
    mixedPort: 7890,
    probe: (tag) async {
      if (error != null) throw error;
      return OutboundIpInfo(
        ip: ip,
        country: '日本',
        countryCode: 'JP',
        city: '东京',
        asn: 'AS13335',
        org: 'Cloudflare, Inc.',
        latencyMs: 42,
        checkedAt: DateTime(2026, 12, 5, 10, 30, 0),
        outboundTag: tag,
      );
    },
  );
}

Widget _wrap(AppController controller, {bool dark = false}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: MeridianTheme.build(dark: dark),
    home: Scaffold(
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => DashboardScreen(
          controller: controller,
          onOpenNodes: () {},
          onOpenProfiles: () {},
        ),
      ),
    ),
  );
}

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  group('OutboundIpInfo 格式化', () {
    final info = OutboundIpInfo(
      ip: '203.0.113.42',
      country: '日本',
      countryCode: 'JP',
      region: '东京都',
      city: '东京',
      isp: 'Cloudflare, Inc.',
      asn: 'AS13335',
      org: 'Cloudflare, Inc.',
      latencyMs: 42,
      checkedAt: DateTime(2026, 12, 5),
      outboundTag: 'JP-02 东京',
    );

    test('归属地与运营商拼装', () {
      expect(info.locationLabel, '日本 · 东京');
      expect(info.ispLabel, 'AS13335 Cloudflare, Inc.');
    });

    test('IPv4 脱敏保留前两段', () {
      expect(info.maskedIp, '203.0.*.*');
      expect(info.displayIp(masked: true), '203.0.*.*');
      expect(info.displayIp(), '203.0.113.42');
    });

    test('IPv6 脱敏保留前两组', () {
      final v6 = OutboundIpInfo(
        ip: '2001:db8:85a3::8a2e:370:7334',
        checkedAt: DateTime(2026, 12, 5),
      );
      expect(v6.maskedIp, '2001:db8:*');
    });

    test('字段缺失时给出可读兜底', () {
      final empty = OutboundIpInfo(
        ip: '1.2.3.4',
        checkedAt: DateTime(2026, 12, 5),
      );
      expect(empty.locationLabel, '未知地区');
      expect(empty.ispLabel, '未知运营商');
      expect(empty.hasCoordinates, isFalse);
      expect(empty.resolvedCoordinates, isNull);
    });

    test('精确坐标优先于国家中心点回退', () {
      final exact = OutboundIpInfo(
        ip: '203.0.113.42',
        countryCode: 'JP',
        latitude: 34.6937,
        longitude: 135.5023,
        checkedAt: DateTime(2026, 12, 5),
      );
      expect(exact.hasCoordinates, isTrue);
      expect(exact.resolvedLatitude, closeTo(34.6937, 0.0001));
      expect(exact.resolvedLongitude, closeTo(135.5023, 0.0001));

      final fallback = OutboundIpInfo(
        ip: '203.0.113.43',
        countryCode: 'sg',
        checkedAt: DateTime(2026, 12, 5),
      );
      expect(fallback.hasCoordinates, isFalse);
      expect(fallback.resolvedLatitude, closeTo(1.35, 0.01));
      expect(fallback.resolvedLongitude, closeTo(103.82, 0.01));
    });

    test('toJson / fromJson / == / hashCode 往返一致', () {
      final withCoords = OutboundIpInfo(
        ip: '203.0.113.42',
        country: '日本',
        countryCode: 'JP',
        region: '东京都',
        city: '东京',
        isp: 'Cloudflare, Inc.',
        asn: 'AS13335',
        org: 'Cloudflare, Inc.',
        latencyMs: 42,
        checkedAt: DateTime(2026, 12, 5, 10, 30),
        outboundTag: 'JP-02',
        latitude: 35.6895,
        longitude: 139.6917,
      );
      final roundTrip = OutboundIpInfo.fromJson(withCoords.toJson());
      expect(roundTrip, withCoords);
      expect(roundTrip.hashCode, withCoords.hashCode);
    });
  });

  group('探测源解析', () {
    final checkedAt = DateTime(2026, 12, 5, 10, 0, 0);

    test('api.ip.sb', () {
      final info = OutboundIpDetector.parseIpSb(
        '{"ip":"203.0.113.7","country":"Japan","country_code":"JP",'
        '"region":"Tokyo","city":"Tokyo","isp":"Cloudflare, Inc.",'
        '"asn":13335,"organization":"Cloudflare, Inc.",'
        '"latitude":35.6895,"longitude":"139.6917"}',
        88,
        checkedAt,
        'auto',
      );
      expect(info, isNotNull);
      expect(info!.ip, '203.0.113.7');
      expect(info.locationLabel, 'Japan · Tokyo');
      expect(info.asn, 'AS13335');
      expect(info.latencyMs, 88);
      expect(info.outboundTag, 'auto');
      expect(info.hasCoordinates, isTrue);
      expect(info.latitude, closeTo(35.6895, 0.0001));
      expect(info.longitude, closeTo(139.6917, 0.0001));
    });

    test('ipwho.is', () {
      final info = OutboundIpDetector.parseIpWhoIs(
        '{"ip":"198.51.100.9","success":true,"country":"Singapore",'
        '"country_code":"SG","region":"Singapore","city":"Singapore",'
        '"latitude":1.3521,"longitude":103.8198,'
        '"connection":{"asn":13335,"org":"Cloudflare","isp":"Cloudflare"}}',
        61,
        checkedAt,
        'SG-03',
      );
      expect(info, isNotNull);
      expect(info!.ip, '198.51.100.9');
      expect(info.countryCode, 'SG');
      expect(info.ispLabel, 'AS13335 Cloudflare');
      expect(info.hasCoordinates, isTrue);
      expect(info.latitude, closeTo(1.3521, 0.0001));
      expect(info.longitude, closeTo(103.8198, 0.0001));
    });

    test('ip-api.com 的 as 字段拆出 ASN 与组织', () {
      final info = OutboundIpDetector.parseIpApi(
        '{"status":"success","query":"192.0.2.55","country":"美国",'
        '"countryCode":"US","regionName":"加利福尼亚","city":"洛杉矶",'
        '"isp":"Cloudflare, Inc.","org":"Cloudflare, Inc.",'
        '"as":"AS13335 Cloudflare, Inc.","lat":34.0522,"lon":-118.2437}',
        120,
        checkedAt,
        'US-01',
      );
      expect(info, isNotNull);
      expect(info!.ip, '192.0.2.55');
      expect(info.locationLabel, '美国 · 洛杉矶');
      expect(info.asn, 'AS13335');
      expect(info.ispLabel, 'AS13335 Cloudflare, Inc.');
      expect(info.hasCoordinates, isTrue);
      expect(info.latitude, closeTo(34.0522, 0.0001));
      expect(info.longitude, closeTo(-118.2437, 0.0001));
    });

    test('Cloudflare trace 的 key=value', () {
      final info = OutboundIpDetector.parseCloudflareTrace(
        'fl=123f\nh=1.1.1.1\nip=203.0.113.99\nts=1700000000\n'
        'visit_scheme=https\nloc=JP\n',
        33,
        checkedAt,
        'auto',
      );
      expect(info, isNotNull);
      expect(info!.ip, '203.0.113.99');
      expect(info.countryCode, 'JP');
      expect(info.locationLabel, 'JP');
      expect(info.hasCoordinates, isFalse);
      expect(info.resolvedLatitude, closeTo(35.68, 0.01));
      expect(info.resolvedLongitude, closeTo(139.69, 0.01));
    });

    test('失败/非法响应返回 null', () {
      expect(
        OutboundIpDetector.parseIpApi(
          '{"status":"fail"}',
          1,
          checkedAt,
          '',
        ),
        isNull,
      );
      expect(
        OutboundIpDetector.parseIpSb('not-json', 1, checkedAt, ''),
        isNull,
      );
    });
  });

  group('OutboundIpDetector', () {
    test('注入探针时把出站 tag 透传并返回结果', () async {
      final detector = _fakeDetector();
      final info = await detector.detect(outboundTag: 'JP-02 东京');
      expect(info.ip, '203.0.113.42');
      expect(info.outboundTag, 'JP-02 东京');
      expect(info.latencyMs, 42);
    });

    test('本地代理端口不可达时抛出可展示的异常', () async {
      final detector = OutboundIpDetector(
        mixedPort: 1,
        timeout: const Duration(milliseconds: 150),
      );
      await expectLater(
        detector.detect(),
        throwsA(isA<OutboundIpDetectionException>()),
      );
    });
  });

  group('AppController 运行遥测', () {
    late AppController controller;

    setUp(() {
      AppController.debugAppMemoryBytesOverride = null;
      controller = _controller('telemetry');
    });

    tearDown(() {
      controller.dispose();
      AppController.debugAppMemoryBytesOverride = null;
    });

    test('冷启动应用内存为 0，覆盖值优先', () {
      expect(controller.appMemoryBytes, 0);
      AppController.debugAppMemoryBytesOverride = 123456;
      expect(controller.appMemoryBytes, 123456);
    });

    test('未连接时检测 IP 给出友好提示', () async {
      await controller.detectOutboundIp();
      expect(controller.outboundIpInfo, isNull);
      expect(
        controller.outboundIpError,
        '请先启动代理后再检测出站节点 IP',
      );
    });

    test('同一上下文 id 的 from/to 两行只计一次请求', () {
      controller.ingestTelemetryLog(
        '[42 0.1ms] inbound/mixed[mixed-in]: inbound connection from '
        '127.0.0.1:5000',
      );
      controller.ingestTelemetryLog(
        '[42 0.2ms] inbound/mixed[mixed-in]: inbound connection to '
        'example.com:443',
      );
      expect(controller.totalRequests, 1);

      controller.ingestTelemetryLog(
        '[43 0.1ms] inbound/mixed[mixed-in]: inbound connection from '
        '127.0.0.1:5001',
      );
      expect(controller.totalRequests, 2);
    });

    test('无上下文 id 时只数 connection from，避免 from/to 翻倍', () {
      controller.ingestTelemetryLog(
        'inbound/mixed[mixed-in]: inbound connection from 127.0.0.1:5000',
      );
      controller.ingestTelemetryLog(
        'inbound/mixed[mixed-in]: inbound connection to example.com:443',
      );
      expect(controller.totalRequests, 1);
    });

    test('同一 DNS 查询的 A/AAAA 多条日志只计一次', () {
      controller.ingestTelemetryLog(
        '[77 0ms] dns: exchanged example.com A 1.2ms',
      );
      controller.ingestTelemetryLog(
        '[77 0ms] dns: exchanged example.com AAAA 1.1ms',
      );
      expect(controller.totalDnsQueries, 1);

      controller.ingestTelemetryLog(
        '[78 0ms] dns: exchanged example.org A 0.9ms',
      );
      expect(controller.totalDnsQueries, 2);
    });

    test('无上下文 id 的 DNS 日志逐条计数', () {
      controller.ingestTelemetryLog('dns: cached example.com A');
      controller.ingestTelemetryLog('dns: cached example.com AAAA');
      expect(controller.totalDnsQueries, 2);
    });

    test('已连接时通过注入探针完成检测并记录出站 tag', () async {
      controller.dispose();
      controller = _controller('telemetry-detect', detector: _fakeDetector());
      controller.debugSetLifecycleState(TunnelLifecycleState.connected);

      await controller.detectOutboundIp();

      expect(controller.isDetectingOutboundIp, isFalse);
      expect(controller.outboundIpError, isNull);
      final info = controller.outboundIpInfo;
      expect(info, isNotNull);
      expect(info!.ip, '203.0.113.42');
      expect(info.outboundTag, controller.currentPrimaryOutboundTag);
      expect(controller.isOutboundIpStale, isFalse);
    });

    test('探针失败时保留错误文案', () async {
      controller.dispose();
      controller = _controller(
        'telemetry-error',
        detector: _fakeDetector(
          error: const OutboundIpDetectionException('探测源全部超时'),
        ),
      );
      controller.debugSetLifecycleState(TunnelLifecycleState.connected);

      await controller.detectOutboundIp();

      expect(controller.outboundIpInfo, isNull);
      expect(controller.outboundIpError, '探测源全部超时');
    });

    test('会话流量合计与峰值默认归零', () {
      expect(controller.totalSessionTrafficBytes, 0);
      expect(controller.peakDownBps, 0);
      expect(controller.peakUpBps, 0);
      expect(controller.activeConnectionsCount, 0);
      expect(controller.coreMemoryBytes, 0);
    });
  });

  group('控制台 Widget', () {
    late AppController controller;

    setUp(() {
      AppController.debugAppMemoryBytesOverride = 0;
      controller = _controller('dashboard-widget');
    });

    tearDown(() {
      controller.dispose();
      AppController.debugAppMemoryBytesOverride = null;
    });

    testWidgets('展示出站节点 IP 检测卡片并移除旧出站节点卡片', (tester) async {
      _setSize(tester, const Size(1440, 900));
      await tester.pumpWidget(_wrap(controller));
      await tester.pumpAndSettle();

      expect(find.text('出站节点 IP 检测'), findsOneWidget);
      expect(find.text('出站节点'), findsNothing);
      expect(find.text('检测 IP'), findsOneWidget);
      expect(find.text('实时流量'), findsOneWidget);
      expect(find.text('最近 60 秒'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('7 项遥测指标都有明确中文标签', (tester) async {
      _setSize(tester, const Size(1440, 900));
      await tester.pumpWidget(_wrap(controller));
      await tester.pumpAndSettle();

      expect(find.text('内核内存'), findsOneWidget);
      expect(find.textContaining('应用内存'), findsOneWidget);
      expect(find.text('连接个数'), findsOneWidget);
      expect(find.textContaining('总计请求'), findsOneWidget);
      expect(find.text('DNS 查询'), findsOneWidget);
      expect(find.text('总计流量'), findsOneWidget);
      expect(find.text('上下行峰值'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('遥测卡片可跳转：连接与请求 / DNS 解析', (tester) async {
      _setSize(tester, const Size(1440, 900));
      var connections = 0;
      var dns = 0;
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: controller,
              builder: (context, _) => DashboardScreen(
                controller: controller,
                onOpenNodes: () {},
                onOpenProfiles: () {},
                onOpenConnections: () => connections++,
                onOpenDns: () => dns++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final connectionsCard = find.text('连接与请求');
      await tester.ensureVisible(connectionsCard);
      await tester.pumpAndSettle();
      await tester.tap(connectionsCard);
      await tester.pumpAndSettle();
      expect(connections, 1);

      final dnsCard = find.text('DNS 解析');
      await tester.ensureVisible(dnsCard);
      await tester.pumpAndSettle();
      await tester.tap(dnsCard);
      await tester.pumpAndSettle();
      expect(dns, 1);

      // 回调缺省（null）时卡片仍渲染，点击不产生动作也不抛异常。
      await tester.pumpWidget(_wrap(controller));
      await tester.pumpAndSettle();
      await tester.ensureVisible(connectionsCard);
      await tester.pumpAndSettle();
      await tester.tap(connectionsCard);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(connections, 1);
      expect(dns, 1);
    });

    testWidgets('多尺寸下零溢出', (tester) async {
      for (final size in const [
        Size(360, 800),
        Size(412, 915),
        Size(800, 1280),
        Size(1440, 900),
      ]) {
        _setSize(tester, size);
        await tester.pumpWidget(_wrap(controller));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: '尺寸 $size 出现布局异常',
        );
      }
    });

    testWidgets('检测成功后展示出口 IP，并可打码切换', (tester) async {
      controller.dispose();
      controller = _controller(
        'dashboard-detect',
        detector: _fakeDetector(),
      );
      controller.debugSetLifecycleState(TunnelLifecycleState.connected);

      _setSize(tester, const Size(1440, 900));
      await tester.pumpWidget(_wrap(controller));
      await tester.pumpAndSettle();

      expect(find.text('尚未检测出站节点 IP'), findsOneWidget);

      await tester.tap(find.text('检测 IP'));
      await tester.pumpAndSettle();

      expect(find.text('203.0.113.42'), findsOneWidget);
      expect(find.text('日本 · 东京'), findsOneWidget);
      expect(find.text('AS13335 Cloudflare, Inc.'), findsOneWidget);
      expect(find.text('42 ms'), findsOneWidget);
      expect(find.text('重新检测'), findsOneWidget);
      final globePaint = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .where((w) => w.painter is MeridianGlobe)
          .single;
      final globe = globePaint.painter! as MeridianGlobe;
      expect(globe.latitude, closeTo(35.68, 0.01));
      expect(globe.longitude, closeTo(139.69, 0.01));
      expect(globe.locationLabel, 'JP · 东京');
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('隐藏 IP'));
      await tester.pumpAndSettle();
      expect(find.text('203.0.*.*'), findsOneWidget);
      expect(find.text('203.0.113.42'), findsNothing);

      await tester.tap(find.byTooltip('显示完整 IP'));
      await tester.pumpAndSettle();
      expect(find.text('203.0.113.42'), findsOneWidget);
    });

    testWidgets('未连接时检测按钮触发友好错误提示', (tester) async {
      _setSize(tester, const Size(1440, 900));
      await tester.pumpWidget(_wrap(controller));
      await tester.pumpAndSettle();

      await tester.tap(find.text('检测 IP'));
      await tester.pumpAndSettle();

      expect(find.text('检测未完成'), findsOneWidget);
      expect(find.text('请先启动代理后再检测出站节点 IP'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('4 项遥测与桌面 5 项快捷控制均为独立圆角 Bento 磁贴', (tester) async {
      _setSize(tester, const Size(1440, 900));
      await tester.pumpWidget(_wrap(controller));
      await tester.pumpAndSettle();

      final telemetryCards = <Element>{};
      for (final label in const ['内存占用', '连接与请求', 'DNS 解析', '流量统计']) {
        final ancestors = find
            .ancestor(
              of: find.text(label),
              matching: find.byType(MeridianCard),
            )
            .evaluate()
            .toList();
        expect(
          ancestors.length,
          1,
          reason: '遥测磁贴「$label」应直接对应唯一独立 MeridianCard',
        );
        telemetryCards.add(ancestors.single);
      }
      expect(telemetryCards.length, 4);

      final controlCards = <Element>{};
      for (final label in const ['系统代理', 'TUN 网卡', '路由模式', '最小化到托盘', '开机自启']) {
        final ancestors = find
            .ancestor(
              of: find.text(label),
              matching: find.byType(MeridianCard),
            )
            .evaluate()
            .toList();
        expect(
          ancestors.length,
          1,
          reason: '桌面控制磁贴「$label」应直接对应唯一独立 MeridianCard',
        );
        controlCards.add(ancestors.single);
      }
      expect(controlCards.length, 5);

      // 点击分段控制器可直接切换路由模式
      expect(controller.settings.routingMode, RoutingMode.rule);
      await tester.tap(find.text('全局代理'));
      await tester.pumpAndSettle();
      expect(controller.settings.routingMode, RoutingMode.global);
      expect(tester.takeException(), isNull);
    });
  });
}
