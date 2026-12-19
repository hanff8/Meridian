import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/kernel_configs_screen.dart';
import 'package:meridian/ui/screens/mobile_config_hub_screen.dart';
import 'package:meridian/ui/screens/nodes_screen.dart';
import 'package:meridian/ui/shell/meridian_shell.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/meridian_components.dart';

import 'support/ui_fonts.dart';

void main() {
  setUpAll(loadSystemFonts);
  late AppController controller;
  late Directory temp;
  setUp(() {
    temp = Directory.systemTemp.createTempSync('meridian-dashboard-');
    controller = AppController(
      storage: StorageService(overrideBaseDir: temp.path),
    );
  });
  tearDown(() {
    AppSettings.debugPlatformOverride = null;
    controller.dispose();
    temp.deleteSync(recursive: true);
  });

  Future<void> showDashboard(
    WidgetTester tester,
    double width, {
    double height = 800,
    double scale = 1,
  }) async {
    if (width < 820) AppSettings.debugPlatformOverride = TargetPlatform.android;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, height);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: MeridianTheme.build(dark: false),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: MeridianShell(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final width in [
    320.0,
    360.0,
    768.0,
    820.0,
    920.0,
    1024.0,
    1280.0,
    1920.0,
  ]) {
    testWidgets('控制台在宽度 $width 下布局正常', (tester) async {
      await showDashboard(
        tester,
        width,
        scale: width == 360 || width == 1280 ? 1.3 : 1,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('启动代理').hitTestable(), findsOneWidget);
      expect(
        find.byType(NavigationBar),
        width < 820 ? findsOneWidget : findsNothing,
      );
    });
  }

  for (final width in [360.0, 1280.0]) {
    testWidgets('宽度 $width 时点击当前出口打开策略组', (tester) async {
      await showDashboard(tester, width);
      await tester.tap(find.text('当前出口'));
      await tester.pumpAndSettle();
      expect(find.byType(NodesScreen), findsOneWidget);
    });
    testWidgets('宽度 $width 时点击选择配置打开配置入口', (tester) async {
      await showDashboard(tester, width);
      await tester.tap(find.text(controller.activeKernelConfig!.name).first);
      await tester.pumpAndSettle();
      expect(
        find.byType(
          width < 820 ? MobileConfigHubScreen : KernelConfigsScreen,
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets('1280×820 展开侧边栏下 4 张底部遥测 KPI 磁贴完整落入首屏视口', (tester) async {
    await showDashboard(tester, 1280, height: 820);
    expect(tester.takeException(), isNull);
    expect(find.text('启动代理').hitTestable(), findsOneWidget);

    for (final label in const ['内存占用', '连接与请求', 'DNS 解析', '流量统计']) {
      final cardFinder = find.ancestor(
        of: find.text(label),
        matching: find.byType(MeridianCard),
      );
      expect(
        cardFinder,
        findsOneWidget,
        reason: 'KPI 磁贴「$label」应对应唯一 MeridianCard',
      );
      final rect = tester.getRect(cardFinder);
      expect(
        rect.bottom,
        lessThanOrEqualTo(820.0),
        reason: 'KPI 磁贴「$label」底边 ${rect.bottom} 超出 820px 首屏视口',
      );
    }
  });
}
