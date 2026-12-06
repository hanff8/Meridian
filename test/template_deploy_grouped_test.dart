import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/subscribe_template.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/template_deploy_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

/// 「模板与部署」页的分组模板接入测试。
///
/// 验证两件用户可见的行为：
///   1. 分组模板出现在下拉框里，能选中；
///   2. 选中后配置预览自动刷新，无需手动点「生成配置」。
///
/// 页面在 initState 里读磁盘，fake-async 不会推进真实 IO，
/// 所以用 runAsync + 多次 pump 把异步链走完。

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

/// 推进页面里的真实文件 IO 与异步生成。
Future<void> _settle(WidgetTester tester, {int rounds = 12}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  late AppController controller;

  setUpAll(() async {
    final dir = Directory('${Directory.systemTemp.path}/merdian_deploy_grouped');
    dir.createSync(recursive: true);
    final storage = StorageService(overrideBaseDir: dir.path);
    final settings = await storage.loadSettings();
    await storage.saveSettings(
      settings.copyWith(
        enginePreference: EngineDriverPreference.externalProcess,
      ),
    );
    await storage.saveTemplates(SubscribeTemplateCatalog.builtIns);
    await storage.saveProfiles([_profile()]);
    await storage.saveActiveProfileId('p');

    controller = AppController(
      storage: StorageService(overrideBaseDir: dir.path),
    );
    await controller.initialize();
  });

  tearDownAll(() => controller.dispose());

  testWidgets('分组模板出现在模板下拉框里', (tester) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(MaterialApp(
      theme: MeridianTheme.build(dark: false),
      home: Scaffold(body: TemplateDeployScreen(controller: controller)),
    ));
    await _settle(tester);

    // 打开下拉框
    await tester.tap(find.textContaining('内置 · TUN 完整模板'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('分组增强模板'),
      findsWidgets,
      reason: '下拉框里应能选到分组增强模板',
    );
  });

  testWidgets('选中分组模板后预览自动生成，含地区组与应用组', (tester) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(MaterialApp(
      theme: MeridianTheme.build(dark: false),
      home: Scaffold(body: TemplateDeployScreen(controller: controller)),
    ));
    await _settle(tester);

    await tester.tap(find.textContaining('内置 · TUN 完整模板'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('分组增强模板').last);
    await _settle(tester);

    final preview = tester
        .widgetList<TextField>(find.byType(TextField))
        .map((field) => field.controller?.text ?? '')
        .firstWhere(
          (text) => text.contains('"outbounds"'),
          orElse: () => '',
        );

    expect(
      preview,
      contains('region-hk'),
      reason: '预览应包含香港地区组',
    );
    expect(
      preview,
      contains('app-ai'),
      reason: '预览应包含 AI 应用组',
    );
    expect(
      preview,
      contains('region-jp'),
      reason: '预览应包含日本地区组',
    );
    expect(
      preview,
      contains('"connect"'),
      reason: '预览应包含新的默认出站 connect',
    );
  });

  testWidgets('进入页面即有预览，无需手动点生成', (tester) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(MaterialApp(
      theme: MeridianTheme.build(dark: false),
      home: Scaffold(body: TemplateDeployScreen(controller: controller)),
    ));
    await _settle(tester);

    final texts = find
        .byType(Text)
        .evaluate()
        .map((e) => (e.widget as Text).data)
        .whereType<String>()
        .toList();

    // 默认选中第一个模板，预览区不应还是空状态
    expect(
      texts.any((t) => t.contains('尚未生成配置')),
      isFalse,
      reason: '进入页面应自动渲染预览',
    );
    // 节点数徽章应显示实际数量
    expect(texts.contains('2'), isTrue, reason: '节点数应显示 2');
  });
}
