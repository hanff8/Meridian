import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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

Widget _wrap(AppController controller, {bool dark = false}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: MeridianTheme.build(dark: dark),
    home: Scaffold(
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => DnsQueryScreen(controller: controller),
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

/// 通过真实的 ingestTelemetryLog 入口灌入 DNS 日志，覆盖解析 → 记录的完整链路。
void _seedRecords(AppController controller) {
  controller.ingestTelemetryLog(
    '[1 3ms] dns: lookup succeed for example.com: 93.184.216.34',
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
    '[5 0ms] dns: match[1] domain_suffix=cn => route(dns-remote)',
  );
}

void main() {
  testWidgets('未连接且无记录时显示「隧道尚未启动」空态', (tester) async {
    final controller = _controller('empty_idle');
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    expect(find.text('隧道尚未启动'), findsOneWidget);
    expect(find.textContaining('启动 sing-box 后将实时显示'), findsOneWidget);
    expect(find.text('DNS 查询'), findsOneWidget);
    expect(find.text('手动解析'), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('已连接但无记录时显示「暂无 DNS 解析记录」', (tester) async {
    final controller = _controller('empty_connected');
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    expect(find.text('暂无 DNS 解析记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面宽度下实时渲染独立列：域名 / 类型 / 状态 / 结果 / 服务器 / 规则', (
    tester,
  ) async {
    final controller = _controller('desktop');
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);
    _seedRecords(controller);
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    // 表头每列独立存在（当前排序列会带 ▲/▼ 指示）。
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
    // 状态徽章（筛选胶囊同名，因此至少出现两次：胶囊 + 记录行）。
    expect(find.text('成功'), findsWidgets);
    expect(find.text('缓存'), findsWidgets);
    expect(find.text('失败'), findsWidgets);
    expect(find.text('拒绝'), findsWidgets);
    // 顶部徽章统计。
    expect(find.textContaining('记录 5 / 总计'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('360x800 窄屏无溢出，表格靠横向滚动展示全部列', (tester) async {
    final controller = _controller('narrow');
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);
    _seedRecords(controller);
    _setSize(tester, const Size(360, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    expect(find.byType(DnsQueryScreen), findsOneWidget);
    // 横向滚动容器存在，且所有列仍在树中。
    expect(find.byType(SingleChildScrollView), findsWidgets);
    expect(find.text('DNS 服务器'), findsOneWidget);
    expect(find.text('耗时'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 窄屏可以拖动横向滚动，不抛异常。
    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(-200, 0),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('状态筛选：失败包含拒绝，成功只保留成功记录', (tester) async {
    final controller = _controller('filter');
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);
    _seedRecords(controller);
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    await tester.tap(
      find.descendant(
        of: find.byType(ChoiceChip),
        matching: find.text('失败'),
      ),
    );
    await tester.pump();

    expect(find.text('broken.test'), findsOneWidget);
    expect(find.text('ads.example'), findsOneWidget);
    expect(find.text('example.com'), findsNothing);

    await tester.tap(
      find.descendant(
        of: find.byType(ChoiceChip),
        matching: find.text('成功'),
      ),
    );
    await tester.pump();

    expect(find.text('example.com'), findsOneWidget);
    expect(find.text('broken.test'), findsNothing);
    expect(find.text('ads.example'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('搜索框按域名 / 结果 / 服务器过滤', (tester) async {
    final controller = _controller('search');
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);
    _seedRecords(controller);
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    await tester.enterText(find.byType(TextField), 'ads');
    await tester.pump();

    expect(find.text('ads.example'), findsOneWidget);
    expect(find.text('example.com'), findsNothing);
    expect(find.text('dns-remote'), findsNothing);

    await tester.enterText(find.byType(TextField), 'dns-remote');
    await tester.pump();

    expect(find.text('domain_suffix=cn'), findsOneWidget);
    expect(find.text('ads.example'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击表头切换排序方向', (tester) async {
    final controller = _controller('sort');
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);
    _seedRecords(controller);
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    await tester.tap(find.text('域名 / 目标'));
    await tester.pump();
    expect(find.text('域名 / 目标 ▲'), findsOneWidget);

    await tester.tap(find.text('域名 / 目标 ▲'));
    await tester.pump();
    expect(find.text('域名 / 目标 ▼'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击记录行打开可复制的详情弹窗', (tester) async {
    final controller = _controller('detail');
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);
    _seedRecords(controller);
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    await tester.tap(find.text('example.com'));
    await tester.pumpAndSettle();

    expect(find.text('DNS 解析详情'), findsOneWidget);
    expect(find.text('命中规则'), findsOneWidget);
    expect(find.text('原始日志'), findsOneWidget);
    expect(find.text('93.184.216.34'), findsWidgets);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('DNS 解析详情'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('手动解析弹窗保留 dig 式查询，未连接时提示先启动代理', (tester) async {
    final controller = _controller('manual');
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
    controller.debugSetLifecycleState(TunnelLifecycleState.connected);
    _seedRecords(controller);
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    expect(find.text('example.com'), findsOneWidget);
    await tester.tap(find.text('清空'));
    await tester.pump();

    expect(find.text('example.com'), findsNothing);
    expect(find.text('暂无 DNS 解析记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
