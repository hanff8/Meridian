import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:meridian/core/models/app_preferences.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/dashboard_layout.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/kernel_configs_screen.dart';
import 'package:meridian/ui/screens/mobile_config_hub_screen.dart';
import 'package:meridian/ui/screens/nodes_screen.dart';
import 'package:meridian/ui/shell/meridian_shell.dart';
import 'package:meridian/ui/theme/meridian_glass.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/meridian_components.dart';
import 'package:meridian/ui/widgets/meridian_globe.dart';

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

  test('MeridianGlobe.shouldRepaint 响应 colors / glass / connected / 坐标与标签变化', () {
    const base = MeridianGlobe(MeridianColors.light);
    expect(
      base.shouldRepaint(const MeridianGlobe(MeridianColors.light)),
      isFalse,
    );
    expect(
      base.shouldRepaint(const MeridianGlobe(MeridianColors.dark)),
      isTrue,
    );
    expect(
      base.shouldRepaint(const MeridianGlobe(MeridianColors.light, glass: true)),
      isTrue,
    );
    expect(
      base.shouldRepaint(
        const MeridianGlobe(MeridianColors.light, connected: true),
      ),
      isTrue,
    );
    expect(
      base.shouldRepaint(
        const MeridianGlobe(MeridianColors.light, latitude: 35.7),
      ),
      isTrue,
    );
    expect(
      base.shouldRepaint(
        const MeridianGlobe(MeridianColors.light, longitude: 139.7),
      ),
      isTrue,
    );
    expect(
      base.shouldRepaint(
        const MeridianGlobe(
          MeridianColors.light,
          locationLabel: 'JP · Tokyo',
        ),
      ),
      isTrue,
    );
  });

  group('DashboardTileConfig 与 AppPreferences 序列化', () {
    test('normalizeDashboardLayout 去重并补齐缺失磁贴', () {
      final normalized = normalizeDashboardLayout(const [
        DashboardTileConfig(
          id: DashboardTileId.ip,
          visible: false,
          size: DashboardTileSize.wide,
        ),
        DashboardTileConfig(
          id: DashboardTileId.ip,
          visible: true,
          size: DashboardTileSize.compact,
        ),
        DashboardTileConfig(
          id: DashboardTileId.outlet,
          size: DashboardTileSize.compact,
        ),
      ]);
      expect(normalized.length, DashboardTileId.values.length);
      expect(normalized.first.id, DashboardTileId.ip);
      expect(normalized.first.visible, isFalse);
      expect(normalized.first.size, DashboardTileSize.wide);
      expect(normalized[1].id, DashboardTileId.outlet);
      expect(
        normalized.map((e) => e.id).toSet(),
        DashboardTileId.values.toSet(),
      );
    });

    test('AppPreferences toJson 空时省略自定义字段，有值时完整往返', () {
      const empty = AppPreferences();
      final emptyJson = empty.toJson();
      expect(emptyJson.containsKey('dashboardTiles'), isFalse);
      expect(emptyJson.containsKey('gridViewModes'), isFalse);

      final custom = empty.copyWith(
        dashboardTiles: const [
          DashboardTileConfig(
            id: DashboardTileId.traffic,
            visible: false,
            size: DashboardTileSize.compact,
          ),
        ],
        gridViewModes: const {'nodes': true},
      );
      final roundTrip = AppPreferences.fromJson(custom.toJson());
      expect(roundTrip.dashboardTiles, custom.dashboardTiles);
      expect(roundTrip.gridViewModes, {'nodes': true});
    });

    test('AppController 持久化自定义磁贴与网格视图，并在 updateSettings 后保留', () async {
      expect(controller.hasCustomDashboardLayout, isFalse);
      expect(controller.dashboardTiles, kDefaultDashboardLayout);
      expect(controller.isGridView('nodes'), isFalse);

      final nextTiles = [
        kDefaultDashboardLayout[1],
        kDefaultDashboardLayout[0].copyWith(size: DashboardTileSize.wide),
        ...kDefaultDashboardLayout.skip(2),
      ];
      await controller.updateDashboardTiles(nextTiles);
      await controller.setGridView('nodes', true);
      expect(controller.hasCustomDashboardLayout, isTrue);
      expect(controller.isGridView('nodes'), isTrue);

      await controller.updateSettings(
        controller.settings.copyWith(darkMode: true),
      );
      expect(controller.hasCustomDashboardLayout, isTrue);
      expect(controller.dashboardTiles.first.id, DashboardTileId.controls);
      expect(controller.isGridView('nodes'), isTrue);

      final reloaded = AppController(
        storage: StorageService(overrideBaseDir: temp.path),
      );
      addTearDown(reloaded.dispose);
      await reloaded.initialize();
      expect(reloaded.hasCustomDashboardLayout, isTrue);
      expect(reloaded.dashboardTiles.first.id, DashboardTileId.controls);
      expect(reloaded.isGridView('nodes'), isTrue);

      await reloaded.resetDashboardTiles();
      expect(reloaded.hasCustomDashboardLayout, isFalse);
      expect(reloaded.dashboardTiles, kDefaultDashboardLayout);
    });
  });

  group('控制台磁贴自定义编辑模式', () {
    testWidgets('常态隐藏编辑按钮，长按磁贴进入编辑模式并支持隐藏、恢复、调整尺寸与恢复默认', (tester) async {
      await showDashboard(tester, 1280, height: 900);

      // 常态不渲染「编辑磁贴」按钮
      expect(find.text('编辑磁贴'), findsNothing);
      expect(find.byKey(const ValueKey('dashboard-edit-tiles')), findsNothing);
      expect(find.byKey(const ValueKey('dashboard-edit-done')), findsNothing);

      // 长按任意磁贴进入编辑模式
      await tester.longPress(find.text('当前出口'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dashboard-edit-done')), findsOneWidget);
      expect(find.text('完成'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 隐藏「出口 IP 信息」磁贴
      final hideIp = find.byKey(const ValueKey('tile-hide-ip'));
      await tester.ensureVisible(hideIp);
      await tester.pumpAndSettle();
      await tester.tap(hideIp);
      await tester.pumpAndSettle();

      expect(find.text('已隐藏磁贴'), findsOneWidget);
      expect(find.byKey(const ValueKey('tile-restore-ip')), findsOneWidget);
      expect(find.byKey(const ValueKey('tile-hide-ip')), findsNothing);
      expect(controller.hasCustomDashboardLayout, isTrue);
      expect(
        controller.dashboardTiles
            .firstWhere((t) => t.id == DashboardTileId.ip)
            .visible,
        isFalse,
      );

      // 恢复隐藏磁贴
      final restoreIp = find.byKey(const ValueKey('tile-restore-ip'));
      await tester.ensureVisible(restoreIp);
      await tester.pumpAndSettle();
      await tester.tap(restoreIp);
      await tester.pumpAndSettle();

      expect(find.text('已隐藏磁贴'), findsNothing);
      expect(find.byKey(const ValueKey('tile-hide-ip')), findsOneWidget);

      // 调整「当前出口」尺寸：中 -> 宽 -> 小
      final sizeOutlet = find.byKey(const ValueKey('tile-size-outlet'));
      await tester.ensureVisible(sizeOutlet);
      await tester.pumpAndSettle();
      expect(
        controller.dashboardTiles
            .firstWhere((t) => t.id == DashboardTileId.outlet)
            .size,
        DashboardTileSize.medium,
      );
      await tester.tap(sizeOutlet);
      await tester.pumpAndSettle();
      expect(
        controller.dashboardTiles
            .firstWhere((t) => t.id == DashboardTileId.outlet)
            .size,
        DashboardTileSize.wide,
      );
      await tester.tap(sizeOutlet);
      await tester.pumpAndSettle();
      expect(
        controller.dashboardTiles
            .firstWhere((t) => t.id == DashboardTileId.outlet)
            .size,
        DashboardTileSize.compact,
      );

      // 自定义布局下退出编辑后再长按仍能重新进入编辑模式
      final doneBeforeRelong = find.byKey(const ValueKey('dashboard-edit-done'));
      await tester.ensureVisible(doneBeforeRelong);
      await tester.pumpAndSettle();
      await tester.tap(doneBeforeRelong);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dashboard-edit-done')), findsNothing);
      expect(find.text('编辑磁贴'), findsNothing);
      final metricsTile = find.text('内存占用');
      await tester.ensureVisible(metricsTile);
      await tester.pumpAndSettle();
      await tester.longPress(metricsTile);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dashboard-edit-done')), findsOneWidget);

      // 恢复默认
      final resetBtn = find.byKey(const ValueKey('dashboard-reset-tiles'));
      await tester.ensureVisible(resetBtn);
      await tester.pumpAndSettle();
      await tester.tap(resetBtn);
      await tester.pumpAndSettle();
      expect(controller.hasCustomDashboardLayout, isFalse);
      expect(controller.dashboardTiles, kDefaultDashboardLayout);

      // 完成退出编辑模式后头部恢复精简
      final doneAfterReset = find.byKey(const ValueKey('dashboard-edit-done'));
      await tester.ensureVisible(doneAfterReset);
      await tester.pumpAndSettle();
      await tester.tap(doneAfterReset);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dashboard-edit-done')), findsNothing);
      expect(find.text('编辑磁贴'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('拖拽重排磁贴顺序', (tester) async {
      await showDashboard(tester, 1280, height: 960);

      await tester.longPress(find.text('当前出口'));
      await tester.pumpAndSettle();

      final initialOrder = controller.dashboardTiles.map((t) => t.id).toList();
      expect(initialOrder.first, DashboardTileId.hero);
      expect(initialOrder[1], DashboardTileId.controls);

      final dragHandle = find.byKey(const ValueKey('tile-drag-controls'));
      final target = find.byKey(const ValueKey('tile-drag-hero'));
      final start = tester.getCenter(dragHandle);
      final end = tester.getCenter(target);

      final gesture = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.moveTo(end);
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.up();
      await tester.pumpAndSettle();

      final reordered = controller.dashboardTiles.map((t) => t.id).toList();
      expect(reordered.first, DashboardTileId.controls);
      expect(reordered[1], DashboardTileId.hero);
      expect(tester.takeException(), isNull);
    });

    for (final width in [360.0, 768.0, 1280.0]) {
      testWidgets('编辑模式在宽度 $width 下零溢出', (tester) async {
        await showDashboard(tester, width, height: 900);
        await tester.longPress(find.text('当前出口'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('dashboard-edit-done')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  for (final glass in [false, true]) {
    for (final dark in [false, true]) {
      for (final connected in [false, true]) {
        final modeLabel =
            '${glass ? 'Liquid Glass' : 'Material 3'} · ${dark ? '暗色' : '亮色'} · ${connected ? '已连接' : '未连接'}';
        testWidgets('Hero 背景 MeridianGlobe 在 $modeLabel 下无异常渲染', (
          tester,
        ) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1280, 820);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          controller.debugSetLifecycleState(
            connected
                ? TunnelLifecycleState.connected
                : TunnelLifecycleState.disconnected,
          );

          final app = MaterialApp(
            theme: MeridianTheme.build(dark: false, liquidGlass: glass),
            darkTheme: MeridianTheme.build(dark: true, liquidGlass: glass),
            themeMode: dark ? ThemeMode.dark : ThemeMode.light,
            home: MeridianShell(controller: controller),
          );

          await tester.pumpWidget(
            glass
                ? LiquidGlassWidgets.wrap(
                    adaptiveQuality: false,
                    theme: MeridianGlassTheme.themeData(dark: dark),
                    child: MeridianThemeStyleScope(
                      visualStyle: AppVisualStyle.liquidGlass,
                      glassBackdrop: LiquidGlassBackdrop.aurora,
                      child: app,
                    ),
                  )
                : app,
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(
            find.text(connected ? '断开连接' : '启动代理').hitTestable(),
            findsOneWidget,
          );

          final globePaints = tester
              .widgetList<CustomPaint>(find.byType(CustomPaint))
              .where((w) => w.painter is MeridianGlobe)
              .toList();
          expect(globePaints, hasLength(1));
          final painter = globePaints.single.painter! as MeridianGlobe;
          expect(painter.glass, glass);
          expect(painter.connected, connected);
          expect(
            painter.colors.canvas,
            (dark ? MeridianColors.dark : MeridianColors.light).canvas,
          );
        });
      }
    }
  }
}
