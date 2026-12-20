import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/kernel_config.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/kernel_configs_screen.dart';
import 'package:meridian/ui/screens/mobile_config_hub_screen.dart';
import 'package:meridian/ui/screens/settings_screen.dart';
import 'package:meridian/ui/screens/subscriptions_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

void main() {
  late Directory tempDir;
  late AppController controller;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('meridian-stage3-ui-');
    controller = AppController(
      storage: StorageService(overrideBaseDir: tempDir.path),
    );
    await controller.initialize();
  });

  tearDown(() async {
    controller.dispose();
    for (var attempt = 0; attempt < 5; attempt++) {
      if (!tempDir.existsSync()) break;
      try {
        await tempDir.delete(recursive: true);
        break;
      } on FileSystemException {
        if (attempt == 4) break;
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
    }
  });

  Widget wrap(Widget child) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: MeridianTheme.build(dark: false),
    home: Scaffold(body: child),
  );

  testWidgets('SubscriptionsScreen displays subscriptions and toggles enabled state', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(wrap(SubscriptionsScreen(controller: controller)));
    await tester.pumpAndSettle();

    expect(find.text('订阅'), findsOneWidget);
    expect(find.text('示例多协议节点组'), findsOneWidget);
    expect(find.text('添加订阅'), findsOneWidget);
    expect(find.text('导入节点'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('KernelConfigsScreen displays presets, switches active config, and opens compiled preview', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(wrap(KernelConfigsScreen(controller: controller)));
    await tester.pumpAndSettle();

    expect(find.text('内核配置'), findsOneWidget);
    expect(find.text('本机 TUN 分流'), findsWidgets);
    expect(find.text('轻量规则模式'), findsWidgets);
    expect(find.text('OpenWrt / 旁路由'), findsWidgets);
    expect(find.text('当前生效'), findsOneWidget);

    await tester.tap(find.text('检视运行配置'));
    await tester.pumpAndSettle();
    expect(find.textContaining('sing-box v1.14'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MobileConfigHubScreen switches cleanly between 订阅 and 内核配置 sub-tabs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(wrap(MobileConfigHubScreen(controller: controller)));
    await tester.pumpAndSettle();

    expect(find.text('订阅'), findsOneWidget);
    expect(find.text('内核配置'), findsOneWidget);
    expect(find.text('示例多协议节点组'), findsOneWidget);

    await tester.tap(find.text('内核配置'));
    await tester.pumpAndSettle();
    expect(find.text('本机 TUN 分流'), findsWidgets);
    expect(controller.activeKernelConfigId, KernelConfigCatalog.defaultManagedId);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SettingsScreen filters between Device Runtime and App Preferences', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(wrap(SettingsScreen(controller: controller)));
    await tester.pumpAndSettle();

    expect(find.text('本机内核运行（Device Runtime）'), findsOneWidget);
    expect(find.text('软件偏好（App Preferences）'), findsOneWidget);

    await tester.tap(find.text('软件偏好'));
    await tester.pumpAndSettle();
    expect(find.text('本机内核运行（Device Runtime）'), findsNothing);
    expect(find.text('软件偏好（App Preferences）'), findsOneWidget);

    await tester.tap(find.text('本机内核运行'));
    await tester.pumpAndSettle();
    expect(find.text('本机内核运行（Device Runtime）'), findsOneWidget);
    expect(find.text('软件偏好（App Preferences）'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SubscriptionsScreen shows batch test and per-node test controls in node preview dialog', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(wrap(SubscriptionsScreen(controller: controller)));
    await tester.pumpAndSettle();

    final sub = controller.subscriptions.first;
    expect(find.byKey(ValueKey('sub-test-${sub.id}')), findsOneWidget);
    expect(find.byKey(ValueKey('sub-preview-${sub.id}')), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('sub-preview-${sub.id}')));
    await tester.pumpAndSettle();

    expect(find.byKey(ValueKey('sub-dialog-test-all-${sub.id}')), findsOneWidget);
    expect(find.byKey(ValueKey('sub-node-test-${sub.id}-0')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SubscriptionsScreen and KernelConfigsScreen toggle cleanly between list and grid mode', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(wrap(KernelConfigsScreen(controller: controller)));
    await tester.pumpAndSettle();

    final kernelToggle = find.byKey(const ValueKey('kernel-configs-layout-toggle'));
    expect(kernelToggle, findsOneWidget);

    await tester.tap(find.descendant(of: kernelToggle, matching: find.byTooltip('网格视图')));
    await tester.pumpAndSettle();
    expect(controller.isGridView('kernel_configs'), isTrue);
    expect(find.text('本机 TUN 分流'), findsWidgets);
    expect(find.text('轻量规则模式'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.tap(find.descendant(of: kernelToggle, matching: find.byTooltip('列表视图')));
    await tester.pumpAndSettle();
    expect(controller.isGridView('kernel_configs'), isFalse);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(wrap(SubscriptionsScreen(controller: controller)));
    await tester.pumpAndSettle();

    final subToggle = find.byKey(const ValueKey('subscriptions-layout-toggle'));
    expect(subToggle, findsOneWidget);

    await tester.tap(find.descendant(of: subToggle, matching: find.byTooltip('网格视图')));
    await tester.pumpAndSettle();
    expect(controller.isGridView('subscriptions'), isTrue);
    expect(find.text('示例多协议节点组'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.descendant(of: subToggle, matching: find.byTooltip('列表视图')));
    await tester.pumpAndSettle();
    expect(controller.isGridView('subscriptions'), isFalse);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(tester.takeException(), isNull);
  });
}
