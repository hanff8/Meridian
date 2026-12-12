import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/template_deploy_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/json_code_viewer.dart';

ProfileEntry _profile() => ProfileEntry(
  id: 'p',
  name: 'demo',
  kind: ProfileKind.subscription,
  updatedAt: DateTime(2026, 1, 1),
  nodes: const [
    ProxyNode(
      tag: '香港 IEPL 01',
      protocol: 'vless',
      server: 'hk1.example.net',
      serverPort: 443,
      outboundConfig: {
        'type': 'vless',
        'tag': '香港 IEPL 01',
        'server': 'hk1.example.net',
        'server_port': 443,
        'uuid': '11111111-1111-1111-1111-111111111111',
      },
    ),
    ProxyNode(
      tag: '日本 东京 01',
      protocol: 'trojan',
      server: 'jp1.example.net',
      serverPort: 443,
      outboundConfig: {
        'type': 'trojan',
        'tag': '日本 东京 01',
        'server': 'jp1.example.net',
        'server_port': 443,
        'password': 'p',
      },
    ),
  ],
);

ProfileEntry _otherProfile() => ProfileEntry(
  id: 'p2',
  name: '备用订阅',
  kind: ProfileKind.subscription,
  updatedAt: DateTime(2026, 1, 1),
  nodes: const [
    ProxyNode(
      tag: '新加坡 01',
      protocol: 'trojan',
      server: 'sg.example.net',
      serverPort: 443,
      outboundConfig: {
        'type': 'trojan',
        'tag': '新加坡 01',
        'server': 'sg.example.net',
        'server_port': 443,
        'password': 'p',
      },
    ),
  ],
);

Future<void> _settle(WidgetTester tester, {int rounds = 10}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pumpPageAtSize(
  WidgetTester tester,
  AppController controller,
  Size size,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: MeridianTheme.build(dark: false),
      home: Scaffold(body: TemplateDeployScreen(controller: controller)),
    ),
  );
  await _settle(tester);
}

Future<void> _pumpPage(WidgetTester tester, AppController controller) =>
    _pumpPageAtSize(tester, controller, const Size(1400, 1200));

String _previewText(WidgetTester tester) {
  return tester
      .widgetList<TextField>(find.byType(TextField))
      .map((field) => field.controller?.text ?? '')
      .firstWhere((text) => text.contains('"outbounds"'), orElse: () => '');
}

void main() {
  late AppController controller;
  late Directory tempDir;

  setUpAll(() async {
    tempDir = Directory(
      '${Directory.systemTemp.path}/merdian_generator_ui_'
      '${DateTime.now().millisecondsSinceEpoch}',
    );
    tempDir.createSync(recursive: true);
    final storage = StorageService(overrideBaseDir: tempDir.path);
    final settings = await storage.loadSettings();
    await storage.saveSettings(
      settings.copyWith(
        enginePreference: EngineDriverPreference.externalProcess,
      ),
    );
    await storage.saveProfiles([_profile(), _otherProfile()]);
    await storage.saveActiveProfileId('p');

    controller = AppController(
      storage: StorageService(overrideBaseDir: tempDir.path),
    );
    await controller.initialize();
  });

  tearDownAll(() async {
    controller.dispose();
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('三段一体化导航展示配置生成器 / 路由草稿编辑 / OpenWrt 部署', (tester) async {
    await _pumpPage(tester, controller);

    expect(find.text('配置生成器'), findsOneWidget);
    expect(find.text('路由草稿编辑'), findsOneWidget);
    expect(find.text('OpenWrt 部署'), findsOneWidget);
    expect(find.text('占位符变量'), findsNothing);

    await tester.tap(find.text('路由草稿编辑'));
    await tester.pumpAndSettle();
    expect(find.textContaining('不直接影响当前运行配置'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('进入页面自动按默认方案生成 sing-box 配置，支持折叠视图与合并多订阅', (tester) async {
    controller.templateConfig.reset();
    await _pumpPage(tester, controller);

    final initialJson = _previewText(tester);
    expect(initialJson, contains('"region-hk"'));
    expect(initialJson, contains('"region-jp"'));
    expect(initialJson, contains('"app-streaming"'));
    expect(initialJson, isNot(contains('新加坡 01')));

    // 勾选「合并全部 (2)」后立即纳入备用订阅的节点。
    await tester.tap(find.text('合并全部 (2)'));
    await _settle(tester, rounds: 6);
    final mergedJson = _previewText(tester);
    expect(mergedJson, contains('新加坡 01'));
    expect(mergedJson, contains('"region-sg"'));

    // 切换折叠视图正常渲染 JsonCodeViewer。
    await tester.tap(find.text('折叠视图'));
    await tester.pumpAndSettle();
    expect(find.byType(JsonCodeViewer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('新增自定义策略组并立即生效于生成配置', (tester) async {
    controller.templateConfig.reset();
    await _pumpPage(tester, controller);

    await tester.tap(find.text('新增自定义组'));
    await tester.pumpAndSettle();

    expect(find.text('新增自定义策略组'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, '策略组名称 (tag)'),
      '香港专线',
    );
    await tester.enterText(
      find.widgetWithText(TextField, '节点包含关键词（逗号分隔，留空匹配全部）'),
      '香港',
    );
    await tester.enterText(
      find.widgetWithText(TextField, '自动分流域名后缀（可选，逗号分隔）'),
      'hk.custom.test',
    );
    await tester.tap(find.text('添加'));
    await _settle(tester, rounds: 6);

    final jsonText = _previewText(tester);
    final decoded = jsonDecode(jsonText) as Map<String, dynamic>;
    final outbounds = (decoded['outbounds'] as List).cast<Map>();
    expect(outbounds.any((o) => o['tag'] == '香港专线'), isTrue);
    final rules = ((decoded['route'] as Map)['rules'] as List).cast<Map>();
    expect(rules.any((r) => r['outbound'] == '香港专线'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('导入为当前配置：生成结果写入订阅列表并激活', (tester) async {
    await _pumpPage(tester, controller);
    final beforeCount = controller.profiles.length;

    final importBtn = find.text('导入为当前配置');
    await tester.ensureVisible(importBtn);
    await tester.tap(importBtn);
    await _settle(tester, rounds: 8);

    expect(controller.profiles.length, beforeCount + 1);
    expect(controller.activeProfile?.hasRawJson, isTrue);
    expect(controller.activeProfile?.name, startsWith('生成配置 · '));
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面 / 平板 / 手机 360px 窄屏均无渲染溢出异常', (tester) async {
    for (final size in const [
      Size(1280, 800),
      Size(760, 900),
      Size(360, 800),
    ]) {
      await _pumpPageAtSize(tester, controller, size);
      expect(find.text('配置生成器'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'size $size overflowed');
    }
  });
}
