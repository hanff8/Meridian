import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:window_manager/window_manager.dart';

import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/connections/connection_facet_sidebar.dart';
import 'package:meridian/ui/screens/connections_screen.dart';
import 'package:meridian/ui/screens/nodes_screen.dart';
import 'package:meridian/ui/screens/settings_screen.dart';
import 'package:meridian/ui/screens/theme_gallery_screen.dart';
import 'package:meridian/ui/shell/app_title_bar.dart';
import 'package:meridian/ui/shell/meridian_shell.dart';
import 'package:meridian/ui/theme/meridian_glass.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

class _FakeConnectedController extends AppController {
  _FakeConnectedController({super.storage});

  @override
  bool get isConnected => true;
}

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Widget _wrapApp({
  required Widget child,
  required bool dark,
  required AppVisualStyle visualStyle,
  LiquidGlassBackdrop backdrop = LiquidGlassBackdrop.aurora,
}) {
  return LiquidGlassWidgets.wrap(
    adaptiveQuality: false,
    theme: MeridianGlassTheme.themeData(dark: dark),
    child: MeridianThemeStyleScope(
      visualStyle: visualStyle,
      glassBackdrop: backdrop,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MeridianTheme.build(
          dark: dark,
          liquidGlass: visualStyle == AppVisualStyle.liquidGlass,
        ),
        home: child,
      ),
    ),
  );
}

List<ActiveConnection> _sampleConnections() {
  final now = DateTime.now();
  return [
    ActiveConnection(
      id: 'wc-1',
      network: 'TCP',
      type: 'Mixed',
      destination: 'example.com:443',
      rule: 'Match',
      chains: const ['HK-01', 'proxy'],
      uploadBytes: 1024,
      downloadBytes: 4096,
      uploadSpeed: 200,
      downloadSpeed: 800,
      startTime: now.subtract(const Duration(seconds: 12)),
      processName: 'chrome.exe',
    ),
    ActiveConnection(
      id: 'wc-2',
      network: 'UDP',
      type: 'Tun',
      destination: 'dns.google:443',
      rule: 'DomainSuffix (google)',
      chains: const ['US-02', 'auto'],
      uploadBytes: 512,
      downloadBytes: 2048,
      uploadSpeed: 100,
      downloadSpeed: 400,
      startTime: now.subtract(const Duration(minutes: 1)),
      processName: 'firefox.exe',
    ),
  ];
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('meridian_window_chrome_');
  });

  tearDown(() {
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  AppController createController({bool connected = false}) {
    final storage = StorageService(overrideBaseDir: tempDir.path);
    final ctrl = connected
        ? _FakeConnectedController(storage: storage)
        : AppController(storage: storage);
    addTearDown(ctrl.dispose);
    return ctrl;
  }

  testWidgets('桌面 MeridianShell 移除侧栏 VerticalDivider 并使用统一圆角舞台容器', (
    tester,
  ) async {
    _setViewport(tester, const Size(1280, 820));
    final ctrl = createController();

    await tester.pumpWidget(
      _wrapApp(
        dark: false,
        visualStyle: AppVisualStyle.material3,
        child: MeridianShell(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(VerticalDivider), findsNothing);

    final stageFinder = find.byWidgetPredicate((widget) {
      if (widget is! DecoratedBox) return false;
      final dec = widget.decoration;
      if (dec is! BoxDecoration) return false;
      return dec.borderRadius ==
          BorderRadius.circular(MeridianTheme.radiusStage);
    });
    expect(stageFinder, findsAtLeastNWidgets(1));

    // AppTitleBar 使用透明 WindowCaption 背景且无底部硬分割边框。
    final caption = tester.widget<WindowCaption>(find.byType(WindowCaption));
    expect(caption.backgroundColor, Colors.transparent);

    final titleBarBorder = find.descendant(
      of: find.byType(AppTitleBar),
      matching: find.byWidgetPredicate((widget) {
        if (widget is! Container) return false;
        final dec = widget.decoration;
        return dec is BoxDecoration && dec.border != null;
      }),
    );
    expect(titleBarBorder, findsNothing);
  });

  testWidgets('AppTitleBar 展示外观与主题入口并跳转 ThemeGalleryScreen', (tester) async {
    _setViewport(tester, const Size(1280, 820));
    final ctrl = createController();

    await tester.pumpWidget(
      _wrapApp(
        dark: false,
        visualStyle: AppVisualStyle.material3,
        child: MeridianShell(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();

    final paletteButton = find.byTooltip('外观与主题');
    expect(paletteButton, findsOneWidget);

    await tester.tap(paletteButton);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(ThemeGalleryScreen), findsOneWidget);
  });

  testWidgets('桌面 MeridianShell 悬浮侧边栏使用圆角面板并支持平滑收起与展开', (tester) async {
    _setViewport(tester, const Size(1280, 820));
    final ctrl = createController();

    await tester.pumpWidget(
      _wrapApp(
        dark: false,
        visualStyle: AppVisualStyle.material3,
        child: MeridianShell(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    // 悬浮侧边栏默认展开且带有统一悬浮圆角并脱离窗口边缘。
    final floatingRailFinder = find.byWidgetPredicate((widget) {
      if (widget is! DecoratedBox) return false;
      final dec = widget.decoration;
      if (dec is! BoxDecoration) return false;
      return dec.borderRadius ==
          BorderRadius.circular(MeridianTheme.radiusFloatingRail);
    });
    expect(floatingRailFinder, findsOneWidget);

    final expandedRect = tester.getRect(floatingRailFinder);
    expect(expandedRect.left, 12.0);
    expect(expandedRect.bottom, 820.0 - 12.0);
    expect(expandedRect.width, 216.0);
    expect(find.text('控制台'), findsWidgets);
    expect(find.text('策略组'), findsWidgets);

    // 点击「收起侧边栏」后平滑折叠为悬浮图标坞且零溢出。
    final collapseButton = find.byTooltip('收起侧边栏');
    expect(collapseButton, findsOneWidget);
    await tester.tap(collapseButton);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final collapsedRect = tester.getRect(floatingRailFinder);
    expect(collapsedRect.width, 70.0);
    expect(collapsedRect.left, 12.0);
    expect(find.byTooltip('展开侧边栏'), findsOneWidget);

    // 再次点击「展开侧边栏」恢复完整导航文字。
    await tester.tap(find.byTooltip('展开侧边栏'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(tester.getRect(floatingRailFinder).width, 216.0);
    expect(find.text('策略组'), findsWidgets);
    expect(find.byTooltip('收起侧边栏'), findsOneWidget);
  });

  for (final style in AppVisualStyle.values) {
    for (final dark in [false, true]) {
      testWidgets('MeridianShell 桌面在 ${style.name} dark=$dark 下无异常渲染', (
        tester,
      ) async {
        _setViewport(tester, const Size(1400, 900));
        final ctrl = createController();

        await tester.pumpWidget(
          _wrapApp(
            dark: dark,
            visualStyle: style,
            child: MeridianShell(controller: ctrl),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(AppTitleBar), findsOneWidget);
        expect(find.byType(VerticalDivider), findsNothing);
        if (style == AppVisualStyle.liquidGlass) {
          expect(find.byType(MeridianGlassBackground), findsOneWidget);
          // 只有连接主卡和当前出口需要折射，遥测和开关底板不再单独采样。
          expect(find.byType(MeridianGlassSurface), findsNWidgets(2));
          expect(find.byType(GlassSwitch), findsNWidgets(4));
          for (final label in ['实时流量', '内存占用', 'DNS 解析']) {
            expect(
              find.ancestor(
                of: find.text(label),
                matching: find.byType(MeridianGlassSolidSurface),
              ),
              findsOneWidget,
            );
          }
          // 仅悬浮侧边栏使用 MeridianGlassChromePanel；标题栏动作胶囊使用
          // MeridianGlassControlGroup（无外层 GlassContainer，Rule 2）。
          final chromePanels = find.byType(MeridianGlassChromePanel);
          expect(chromePanels, findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(AppTitleBar),
              matching: find.byType(MeridianGlassChromePanel),
            ),
            findsNothing,
          );
          final titleGroup = find.descendant(
            of: find.byType(AppTitleBar),
            matching: find.byType(MeridianGlassControlGroup),
          );
          expect(titleGroup, findsOneWidget);
          expect(
            find.descendant(
              of: titleGroup,
              matching: find.byType(GlassIconButton),
            ),
            findsNWidgets(2),
          );
          expect(
            find.ancestor(
              of: find.byType(GlassIconButton),
              matching: find.byType(GlassContainer),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: find.byType(AppTitleBar),
              matching: find.byType(GlassContainer),
            ),
            findsNothing,
          );
          expect(find.byTooltip('外观与主题'), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(MeridianGlassChromePanel),
              matching: find.byType(AdaptiveLiquidGlassLayer),
            ),
            findsOneWidget,
          );
          // 悬浮侧边栏内部状态坞不得嵌套第二层 MeridianGlassSurface。
          expect(
            find.descendant(
              of: chromePanels,
              matching: find.byType(MeridianGlassSurface),
            ),
            findsNothing,
          );
        } else {
          expect(find.byType(MeridianGlassBackground), findsNothing);
          expect(find.byType(MeridianGlassChromePanel), findsNothing);
        }
      });

      testWidgets('MeridianShell 移动在 ${style.name} dark=$dark 下无异常渲染', (
        tester,
      ) async {
        _setViewport(tester, const Size(420, 900));
        final ctrl = createController();

        await tester.pumpWidget(
          _wrapApp(
            dark: dark,
            visualStyle: style,
            child: MeridianShell(controller: ctrl),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        if (style == AppVisualStyle.liquidGlass) {
          expect(find.byType(MeridianGlassBackground), findsOneWidget);
          expect(find.byType(NavigationBar), findsNothing);
          expect(find.byType(MeridianGlassChromePanel), findsOneWidget);
        } else {
          expect(find.byType(NavigationBar), findsOneWidget);
          expect(
            tester
                .widget<NavigationBar>(find.byType(NavigationBar))
                .destinations,
            hasLength(4),
          );
          expect(find.byType(MeridianGlassBackground), findsNothing);
        }
      });
    }
  }

  for (final dark in [false, true]) {
    testWidgets('移动 Liquid Glass 悬浮底栏 dark=$dark 渲染并可切换到策略组', (tester) async {
      _setViewport(tester, const Size(360, 800));
      final ctrl = createController();

      await tester.pumpWidget(
        _wrapApp(
          dark: dark,
          visualStyle: AppVisualStyle.liquidGlass,
          child: MeridianShell(controller: ctrl),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(NavigationBar), findsNothing);
      final navPanel = find.byType(MeridianGlassChromePanel);
      expect(navPanel, findsOneWidget);
      for (final label in const ['控制台', '策略组', '配置', '工具']) {
        expect(
          find.descendant(of: navPanel, matching: find.text(label)),
          findsOneWidget,
        );
      }
      expect(find.byType(NodesScreen), findsNothing);

      // 页面允许滚过底栏下方，但滚到底后末张卡片要能完整露出。
      await tester.drag(find.text('当前配置'), const Offset(0, -1500));
      await tester.pumpAndSettle();
      final lastCard = find.ancestor(
        of: find.text('出站节点 IP 检测'),
        matching: find.byType(MeridianGlassSolidSurface),
      );
      expect(
        tester.getBottomLeft(lastCard).dy,
        lessThan(tester.getTopLeft(navPanel).dy),
      );
      final indicator = find.byKey(
        const ValueKey<String>('mobile-glass-nav-indicator'),
      );
      expect(indicator, findsOneWidget);
      final initial = tester.widget<Align>(indicator).alignment;

      await tester.tap(
        find.descendant(of: navPanel, matching: find.text('策略组')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      expect(tester.takeException(), isNull);
      expect(tester.widget<Align>(indicator).alignment, isNot(initial));
      expect(find.byType(MeridianGlassChromePanel), findsOneWidget);
      expect(find.byType(MeridianGlassBackground), findsOneWidget);

      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(NodesScreen), findsOneWidget);
      expect(tester.widget<Align>(indicator).alignment, isNot(initial));
      expect(find.byType(MeridianGlassChromePanel), findsOneWidget);
      expect(find.byType(MeridianGlassBackground), findsOneWidget);
    });
  }

  for (final size in const [
    Size(360, 800),
    Size(420, 900),
    Size(820, 800),
    Size(920, 640),
    Size(1400, 900),
  ]) {
    testWidgets(
      'MeridianShell 在 ${size.width.toInt()}x${size.height.toInt()} 下零溢出',
      (tester) async {
        _setViewport(tester, size);
        final ctrl = createController();

        await tester.pumpWidget(
          _wrapApp(
            dark: true,
            visualStyle: AppVisualStyle.liquidGlass,
            child: MeridianShell(controller: ctrl),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('ConnectionsScreen 宽屏使用圆角卡片分栏且无侧栏 VerticalDivider', (
    tester,
  ) async {
    _setViewport(tester, const Size(1280, 820));
    final ctrl = createController(connected: true);
    ctrl.telemetry.replaceConnections(_sampleConnections());

    await tester.pumpWidget(
      _wrapApp(
        dark: false,
        visualStyle: AppVisualStyle.liquidGlass,
        child: Scaffold(body: ConnectionsScreen(controller: ctrl)),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(ConnectionFacetSidebar), findsOneWidget);

    final roundedCards = find.byWidgetPredicate((widget) {
      if (widget is! DecoratedBox) return false;
      final dec = widget.decoration;
      if (dec is! BoxDecoration) return false;
      return dec.borderRadius ==
          BorderRadius.circular(MeridianTheme.radiusCard);
    });
    expect(roundedCards, findsAtLeastNWidgets(2));
  });

  testWidgets('桌面 Liquid Glass 侧栏连续滑动指示器平滑切换控制台/请求/设置', (tester) async {
    _setViewport(tester, const Size(1280, 820));
    final ctrl = createController();

    await tester.pumpWidget(
      _wrapApp(
        dark: true,
        visualStyle: AppVisualStyle.liquidGlass,
        child: MeridianShell(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final sidebarPanel = find.byType(MeridianGlassChromePanel);
    expect(sidebarPanel, findsOneWidget);
    // 侧栏自身仅持有一个外层 GlassContainer，内部滚动区与指示器不得嵌套第二层玻璃（Rule 2）。
    expect(
      find.descendant(
        of: sidebarPanel,
        matching: find.byType(GlassContainer),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.descendant(
          of: sidebarPanel,
          matching: find.byType(SingleChildScrollView),
        ),
        matching: find.byType(GlassContainer),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: sidebarPanel,
        matching: find.byType(MeridianGlassSurface),
      ),
      findsNothing,
    );

    // 桌面舞台使用 AnimatedContainer 平滑过渡透明背景与边框。
    final stageAnimatedFinder = find.byWidgetPredicate((widget) {
      if (widget is! AnimatedContainer) return false;
      final dec = widget.decoration;
      return dec is BoxDecoration &&
          dec.borderRadius ==
              BorderRadius.circular(MeridianTheme.radiusStage);
    });
    expect(stageAnimatedFinder, findsOneWidget);

    final pillFinder = find.descendant(
      of: sidebarPanel,
      matching: find.byWidgetPredicate(
        (w) =>
            w is MeridianSpecularRim &&
            w.highlighted &&
            w.radius == MeridianRadius.md,
      ),
    );
    expect(pillFinder, findsOneWidget);
    final initialPillRect = tester.getRect(pillFinder);

    await tester.tap(
      find.descendant(of: sidebarPanel, matching: find.text('请求')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.takeException(), isNull);
    final midPillRect = tester.getRect(pillFinder);
    expect(midPillRect.top, greaterThan(initialPillRect.top));

    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final connectionsPillRect = tester.getRect(pillFinder);
    expect(connectionsPillRect.top, greaterThan(initialPillRect.top));
    expect(find.byType(ConnectionsScreen), findsOneWidget);

    await tester.tap(
      find.descendant(of: sidebarPanel, matching: find.text('设置')),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final settingsPillRect = tester.getRect(pillFinder);
    expect(settingsPillRect.top, greaterThan(connectionsPillRect.top));
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets('桌面 Liquid Glass 侧栏折叠与展开保持滑动胶囊对齐且零溢出', (tester) async {
    _setViewport(tester, const Size(1280, 820));
    final ctrl = createController();

    await tester.pumpWidget(
      _wrapApp(
        dark: false,
        visualStyle: AppVisualStyle.liquidGlass,
        child: MeridianShell(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();

    final sidebarPanel = find.byType(MeridianGlassChromePanel);
    final pillFinder = find.descendant(
      of: sidebarPanel,
      matching: find.byWidgetPredicate(
        (w) =>
            w is MeridianSpecularRim &&
            w.highlighted &&
            w.radius == MeridianRadius.md,
      ),
    );
    expect(tester.getRect(sidebarPanel).width, 216.0);
    final expandedPillWidth = tester.getRect(pillFinder).width;
    expect(expandedPillWidth, greaterThan(150.0));

    await tester.tap(find.byTooltip('收起侧边栏'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getRect(sidebarPanel).width, 70.0);
    final compactPillRect = tester.getRect(pillFinder);
    expect(compactPillRect.width, closeTo(44.0, 1.0));
    expect(compactPillRect.height, closeTo(40.0, 1.0));

    await tester.tap(find.byTooltip('展开侧边栏'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getRect(sidebarPanel).width, 216.0);
    expect(tester.getRect(pillFinder).width, closeTo(expandedPillWidth, 1.0));
  });

  for (final viewport in const [Size(1280, 820), Size(420, 900)]) {
    final isDesktop = viewport.width >= 820;
    testWidgets(
      '${isDesktop ? '桌面' : '移动'} Material 3 <-> Liquid Glass 切换稳定且 M3 卸载背景',
      (tester) async {
        _setViewport(tester, viewport);
        final ctrl = createController();

        await tester.pumpWidget(
          _wrapApp(
            dark: true,
            visualStyle: AppVisualStyle.material3,
            child: MeridianShell(controller: ctrl),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(MeridianGlassBackground), findsNothing);

        await tester.pumpWidget(
          _wrapApp(
            dark: true,
            visualStyle: AppVisualStyle.liquidGlass,
            child: MeridianShell(controller: ctrl),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(MeridianGlassBackground), findsOneWidget);

        await tester.pumpWidget(
          _wrapApp(
            dark: true,
            visualStyle: AppVisualStyle.material3,
            child: MeridianShell(controller: ctrl),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(MeridianGlassBackground), findsNothing);
      },
    );
  }

  testWidgets('Liquid Glass 页签切换过渡中退场页与入场页同时可见且落定后正常回收', (
    tester,
  ) async {
    _setViewport(tester, const Size(1280, 820));
    final ctrl = createController();

    await tester.pumpWidget(
      _wrapApp(
        dark: true,
        visualStyle: AppVisualStyle.liquidGlass,
        child: MeridianShell(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();

    final sidebarPanel = find.byType(MeridianGlassChromePanel);
    await tester.tap(
      find.descendant(of: sidebarPanel, matching: find.text('请求')),
    );
    // 推进到过渡中段（60ms / 280ms），此时退场页与入场页均应处于非 offstage，
    // 且玻璃背景与侧栏铬面板保持稳定挂载。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.takeException(), isNull);
    expect(find.byType(MeridianGlassChromePanel), findsOneWidget);
    expect(find.byType(MeridianGlassBackground), findsOneWidget);

    final dashboardSlot = tester.widget<Offstage>(
      find.byKey(const ValueKey<MeridianTab>(MeridianTab.dashboard)),
    );
    final connectionsSlot = tester.widget<Offstage>(
      find.byKey(const ValueKey<MeridianTab>(MeridianTab.connections)),
    );
    expect(dashboardSlot.offstage, isFalse);
    expect(connectionsSlot.offstage, isFalse);

    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(MeridianGlassChromePanel), findsOneWidget);
    expect(find.byType(MeridianGlassBackground), findsOneWidget);
    expect(
      tester
          .widget<Offstage>(
            find.byKey(const ValueKey<MeridianTab>(MeridianTab.dashboard)),
          )
          .offstage,
      isTrue,
    );
    expect(
      tester
          .widget<Offstage>(
            find.byKey(const ValueKey<MeridianTab>(MeridianTab.connections)),
          )
          .offstage,
      isFalse,
    );
  });

  testWidgets('桌面 Liquid Glass 侧栏独立 RepaintBoundary 且页签切换无横向回缩或边缘缩放闪烁', (
    tester,
  ) async {
    _setViewport(tester, const Size(1280, 820));
    final ctrl = createController();

    await tester.pumpWidget(
      _wrapApp(
        dark: true,
        visualStyle: AppVisualStyle.liquidGlass,
        child: MeridianShell(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 侧栏在桌面 Row 中必须有直接的 RepaintBoundary 包裹，隔离右侧舞台重绘。
    final sidebarPanel = find.byType(MeridianGlassChromePanel);
    expect(sidebarPanel, findsOneWidget);
    final desktopRow = find.byWidgetPredicate(
      (w) =>
          w is Row &&
          w.children.length == 2 &&
          w.children.first is RepaintBoundary &&
          w.children.last is Expanded,
    );
    expect(desktopRow, findsOneWidget);
    final sidebarBoundary = find.descendant(
      of: desktopRow,
      matching: find.byWidgetPredicate(
        (w) => identical(w, tester.widget<Row>(desktopRow).children.first),
      ),
    );
    expect(
      find.descendant(of: sidebarBoundary, matching: sidebarPanel),
      findsOneWidget,
    );

    final pillFinder = find.descendant(
      of: sidebarPanel,
      matching: find.byWidgetPredicate(
        (w) =>
            w is MeridianSpecularRim &&
            w.highlighted &&
            w.radius == MeridianRadius.md,
      ),
    );

    final transitions = <(String, MeridianTab, MeridianTab)>[
      ('策略组', MeridianTab.dashboard, MeridianTab.nodes),
      ('请求', MeridianTab.nodes, MeridianTab.connections),
      ('控制台', MeridianTab.connections, MeridianTab.dashboard),
    ];

    final stageClipRectFinder = find.byWidgetPredicate(
      (w) => w is ClipRect && w.child is Stack,
    );

    for (final (label, outgoingTab, incomingTab) in transitions) {
      final beforePillTop = tester.getRect(pillFinder).top;

      await tester.tap(
        find.descendant(of: sidebarPanel, matching: find.text(label)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.takeException(), isNull);

      // 滑块在首帧即开始随目标页签移动，而非延迟一帧。
      final midPillTop = tester.getRect(pillFinder).top;
      expect(midPillTop, isNot(closeTo(beforePillTop, 0.5)));

      final outgoingSlot = find.byKey(ValueKey<MeridianTab>(outgoingTab));
      final incomingSlot = find.byKey(ValueKey<MeridianTab>(incomingTab));
      expect(
        tester.widget<Offstage>(outgoingSlot).offstage,
        isFalse,
        reason: '$outgoingTab -> $incomingTab: outgoing should stay visible at 60ms',
      );
      expect(
        tester.widget<Offstage>(incomingSlot).offstage,
        isFalse,
        reason: '$outgoingTab -> $incomingTab: incoming should be visible at 60ms',
      );

      // 过渡中桌面舞台启用硬裁剪，防止极轻纵向落位越界。
      final clipDuring = tester.widget<ClipRect>(
        find.ancestor(of: incomingSlot, matching: stageClipRectFinder).first,
      );
      expect(clipDuring.clipBehavior, Clip.hardEdge);

      // 退场页与入场页水平边界与舞台齐平，且过渡壳无横向平移/缩放。
      for (final slot in [outgoingSlot, incomingSlot]) {
        final contentAlign = find.descendant(
          of: slot,
          matching: find.byWidgetPredicate(
            (w) => w is Align && w.alignment == Alignment.topCenter,
          ),
        );
        expect(contentAlign, findsWidgets);
        final shellTransforms = find
            .ancestor(
              of: contentAlign.first,
              matching: find.byType(Transform),
            )
            .evaluate()
            .where((el) {
              return el.findAncestorWidgetOfExactType<Offstage>() ==
                  tester.widget<Offstage>(slot);
            });
        for (final element in shellTransforms) {
          final t = element.widget as Transform;
          expect(t.transform.getTranslation().x, 0.0);
          expect(t.transform.getMaxScaleOnAxis(), closeTo(1.0, 1e-6));
        }
      }

      // 页面左右边缘严格贴合舞台容器，零横向缩边或平移。
      final stageRect = tester.getRect(
        find.ancestor(of: incomingSlot, matching: stageClipRectFinder).first,
      );
      expect(tester.getRect(outgoingSlot).left, closeTo(stageRect.left, 0.01));
      expect(tester.getRect(outgoingSlot).right, closeTo(stageRect.right, 0.01));
      expect(tester.getRect(incomingSlot).left, closeTo(stageRect.left, 0.01));
      expect(tester.getRect(incomingSlot).right, closeTo(stageRect.right, 0.01));

      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.widget<Offstage>(outgoingSlot).offstage, isTrue);
      expect(tester.widget<Offstage>(incomingSlot).offstage, isFalse);

      // 落定后关闭裁剪，避免静止页面承受多余 Clip pass。
      final clipSettled = tester.widget<ClipRect>(
        find.ancestor(of: incomingSlot, matching: stageClipRectFinder).first,
      );
      expect(clipSettled.clipBehavior, Clip.none);
    }
  });

  for (final dark in [false, true]) {
    for (final connected in [false, true]) {
      testWidgets(
        '桌面 Liquid Glass 侧栏底部状态坞使用 MeridianSpecularRim 且不嵌套玻璃 (dark=$dark, connected=$connected)',
        (tester) async {
          _setViewport(tester, const Size(1280, 820));
          final ctrl = createController(connected: connected);

          await tester.pumpWidget(
            _wrapApp(
              dark: dark,
              visualStyle: AppVisualStyle.liquidGlass,
              child: MeridianShell(controller: ctrl),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          final sidebarPanel = find.byType(MeridianGlassChromePanel);
          expect(sidebarPanel, findsOneWidget);

          final dockRimFinder = find.descendant(
            of: sidebarPanel,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is MeridianSpecularRim &&
                  w.radius == MeridianRadius.md &&
                  w.child is Container,
            ),
          );
          expect(dockRimFinder, findsOneWidget);
          final dockRim = tester.widget<MeridianSpecularRim>(dockRimFinder);
          expect(dockRim.highlighted, connected);
          expect(dockRim.dark, dark);

          // 展开态状态坞内渲染端口号玻璃胶囊，且不得嵌套第二层玻璃容器/表面。
          expect(
            find.descendant(
              of: dockRimFinder,
              matching: find.text(': ${ctrl.effectiveMixedPort}'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: dockRimFinder,
              matching: find.byType(MeridianGlassSurface),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: dockRimFinder,
              matching: find.byType(GlassContainer),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: sidebarPanel,
              matching: find.byType(MeridianGlassSurface),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: sidebarPanel,
              matching: find.byType(GlassContainer),
            ),
            findsOneWidget,
          );

          // 折叠态同样保留 MeridianSpecularRim 且无溢出或嵌套玻璃。
          await tester.tap(find.byTooltip('收起侧边栏'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(dockRimFinder, findsOneWidget);
          expect(
            find.descendant(
              of: dockRimFinder,
              matching: find.byType(MeridianGlassSurface),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: dockRimFinder,
              matching: find.byType(GlassContainer),
            ),
            findsNothing,
          );
        },
      );
    }
  }
}
