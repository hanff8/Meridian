import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/models/dns_connection_record.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/dns_query_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

String _tmpDir(String name) {
  final dir = Directory('${Directory.systemTemp.path}/merdian_dns_live_$name');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir.path;
}

AppController _controller(String name) {
  return AppController(
    storage: StorageService(overrideBaseDir: _tmpDir(name)),
  );
}

Widget _wrap(
  AppController controller, {
  bool dark = false,
  bool embedded = false,
}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: MeridianTheme.build(dark: dark),
    home: Scaffold(
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => DnsQueryScreen(
          controller: controller,
          embedded: embedded,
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

Future<void> _selectDropdown(
  WidgetTester tester,
  String keyName,
  String label,
) async {
  await tester.tap(find.byKey(ValueKey<String>(keyName)));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

/// 通过真实的 ingestTelemetryLog 入口灌入 DNS 日志，覆盖解析 → 记录的完整链路。
void _seedRecords(AppController controller) {
  final now = DateTime.now();
  controller.telemetry.recordDnsEvent(
    DnsConnectionRecord(
      id: 'r-1',
      timestamp: now,
      domain: 'example.com',
      queryType: 'A',
      status: DnsRecordStatus.resolved,
      answers: const ['93.184.216.34'],
      server: 'dns-remote',
      rule: 'domain_suffix=example.com',
      latencyMs: 3,
      rawDetail: '[1 3ms] dns: lookup succeed for example.com: 93.184.216.34',
    ),
  );
  controller.ingestTelemetryLog(
    '[2 0ms] dns: cached example.org NOERROR 300',
  );
  controller.ingestTelemetryLog(
    '[3 5ms] dns: exchange failed for broken.test. IN A: i/o timeout',
  );
  controller.ingestTelemetryLog(
    '[4 0ms] dns: rejected A ads.example. 60 IN A 0.0.0.0',
  );
  controller.ingestTelemetryLog(
    '[5 0ms] dns: match[1] domain_suffix=cn => route(dns-direct)',
  );
}

void main() {
  testWidgets('未连接且无记录时显示「隧道尚未启动」空态与下拉筛选器', (tester) async {
    final controller = _controller('empty_idle');
    addTearDown(controller.dispose);
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    expect(find.text('隧道尚未启动'), findsOneWidget);
    expect(find.textContaining('启动 sing-box 后将实时显示'), findsOneWidget);
    expect(find.text('DNS 查询'), findsOneWidget);
    expect(find.text('手动解析'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dns-subtab-active')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dns-subtab-closed')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dns-filter-status-dropdown')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dns-filter-type-dropdown')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dns-filter-server-dropdown')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('已连接但无记录时显示「暂无 DNS 解析记录」', (tester) async {
    final controller = _controller('empty_connected');
    addTearDown(controller.dispose);
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    expect(find.text('暂无 DNS 解析记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('未连接但存在已关闭 DNS 记录时默认展示历史表格', (tester) async {
    final controller = _controller('disconnected_history');
    addTearDown(controller.dispose);
    controller.ingestTelemetryLog(
      '[1 3ms] dns: lookup succeed for history.example: 1.1.1.1',
    );
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    expect(find.text('隧道尚未启动'), findsNothing);
    expect(find.text('history.example'), findsOneWidget);
    expect(find.text('1.1.1.1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面宽度下切换「活动 DNS / 已关闭 DNS」渲染完整独立列', (tester) async {
    final controller = _controller('desktop');
    addTearDown(controller.dispose);
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);
    _seedRecords(controller);
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    // 默认存在 1 条活跃 querying 记录，因此处于「活动 DNS」
    expect(find.text('domain_suffix=cn'), findsOneWidget);
    expect(find.text('example.com'), findsNothing);

    // 切到「已关闭 DNS」查看 4 条已落定记录
    await tester.tap(find.byKey(const ValueKey<String>('dns-subtab-closed')));
    await tester.pump();

    for (final header in const [
      '时间',
      '域名 / 目标',
      '类型',
      '状态',
      '解析结果',
      'DNS 服务器',
      '规则',
      '来源',
      '耗时',
    ]) {
      expect(
        find.textContaining(header),
        findsWidgets,
        reason: '缺少列 $header',
      );
    }

    expect(find.text('example.com'), findsOneWidget);
    expect(find.text('93.184.216.34'), findsOneWidget);
    expect(find.text('example.org'), findsOneWidget);
    expect(find.text('broken.test'), findsOneWidget);
    expect(find.text('ads.example'), findsOneWidget);
    expect(find.text('dns-remote'), findsOneWidget);
    expect(find.text('成功'), findsWidgets);
    expect(find.text('缓存'), findsWidgets);
    expect(find.text('失败'), findsWidgets);
    expect(find.text('拒绝'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('360x800 窄屏嵌入式与独立模式在亮/暗主题均无溢出', (tester) async {
    final controller = _controller('narrow');
    addTearDown(controller.dispose);
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);
    _seedRecords(controller);
    _setSize(tester, const Size(360, 800));

    for (final dark in [false, true]) {
      for (final embedded in [false, true]) {
        await tester.pumpWidget(_wrap(controller, dark: dark, embedded: embedded));
        await tester.pump();
        expect(find.byType(DnsQueryScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }

    await tester.tap(find.byKey(const ValueKey<String>('dns-subtab-closed')));
    await tester.pump();
    expect(find.byType(SingleChildScrollView), findsWidgets);
    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(-200, 0),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'example');
    await tester.pump();
    expect(find.text('筛选 1 项'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dns-filter-reset')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('下拉筛选支持状态、类型、服务器过滤', (tester) async {
    final controller = _controller('filter');
    addTearDown(controller.dispose);
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);
    _seedRecords(controller);
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey<String>('dns-subtab-closed')));
    await tester.pumpAndSettle();

    await _selectDropdown(tester, 'dns-filter-status-dropdown', '失败/拒绝');
    expect(find.text('broken.test'), findsOneWidget);
    expect(find.text('ads.example'), findsOneWidget);
    expect(find.text('example.com'), findsNothing);
    expect(find.text('筛选 1 项'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dns-filter-reset')), findsOneWidget);

    await _selectDropdown(tester, 'dns-filter-status-dropdown', '成功');
    expect(find.text('example.com'), findsOneWidget);
    expect(find.text('broken.test'), findsNothing);
    expect(find.text('ads.example'), findsNothing);

    await _selectDropdown(tester, 'dns-filter-status-dropdown', '全部状态');
    await _selectDropdown(tester, 'dns-filter-server-dropdown', 'dns-remote');
    expect(find.text('example.com'), findsOneWidget);
    expect(find.text('broken.test'), findsNothing);

    await _selectDropdown(tester, 'dns-filter-type-dropdown', 'A');
    expect(find.text('example.com'), findsOneWidget);
    expect(find.text('example.org'), findsNothing);
    expect(find.text('筛选 2 项'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('dns-filter-reset')));
    await tester.pumpAndSettle();
    expect(find.text('example.com'), findsOneWidget);
    expect(find.text('example.org'), findsOneWidget);
    expect(find.text('broken.test'), findsOneWidget);
    expect(find.textContaining('筛选 '), findsNothing);
    expect(find.byKey(const ValueKey<String>('dns-filter-reset')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('搜索框按域名 / 结果 / 服务器过滤并支持清除与重置', (tester) async {
    final controller = _controller('search');
    addTearDown(controller.dispose);
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);
    _seedRecords(controller);
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey<String>('dns-subtab-closed')));
    await tester.pump();

    await tester.enterText(find.byType(TextField), 'ads');
    await tester.pump();
    expect(find.text('ads.example'), findsOneWidget);
    expect(find.text('example.com'), findsNothing);
    expect(find.text('筛选 1 项'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dns-search-clear')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('dns-search-clear')));
    await tester.pump();
    expect(find.text('example.com'), findsOneWidget);
    expect(find.textContaining('筛选 '), findsNothing);
    expect(find.byKey(const ValueKey<String>('dns-search-clear')), findsNothing);

    await tester.enterText(find.byType(TextField), 'dns-remote');
    await tester.pump();
    expect(find.text('example.com'), findsOneWidget);
    expect(find.text('ads.example'), findsNothing);
    expect(find.text('筛选 1 项'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('dns-filter-reset')));
    await tester.pump();
    expect(find.text('ads.example'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dns-filter-reset')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击表头切换排序方向与打开详情弹窗', (tester) async {
    final controller = _controller('sort_detail');
    addTearDown(controller.dispose);
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);
    _seedRecords(controller);
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey<String>('dns-subtab-closed')));
    await tester.pump();

    await tester.tap(find.text('域名 / 目标'));
    await tester.pump();
    expect(find.text('域名 / 目标 ▲'), findsOneWidget);

    await tester.tap(find.text('域名 / 目标 ▲'));
    await tester.pump();
    expect(find.text('域名 / 目标 ▼'), findsOneWidget);

    await tester.tap(find.text('example.com'));
    await tester.pumpAndSettle();
    expect(find.text('DNS 解析详情'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('DNS 解析详情'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('手动解析弹窗保留 dig 式查询，未连接时提示先启动代理', (tester) async {
    final controller = _controller('manual');
    addTearDown(controller.dispose);
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    await tester.tap(find.text('手动解析'));
    await tester.pumpAndSettle();

    expect(find.text('手动 DNS 解析'), findsOneWidget);
    expect(find.text('请先启动代理后再查询 DNS'), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('手动 DNS 解析'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('清空按钮移除全部实时记录', (tester) async {
    final controller = _controller('clear');
    addTearDown(controller.dispose);
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);
    _seedRecords(controller);
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey<String>('dns-subtab-closed')));
    await tester.pump();
    expect(find.text('example.com'), findsOneWidget);

    await tester.tap(find.text('清空'));
    await tester.pump();
    expect(find.text('example.com'), findsNothing);
    expect(find.text('暂无已关闭 DNS 记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
