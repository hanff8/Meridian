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
      final indicator = find.descendant(
        of: navPanel,
        matching: find.byType(AnimatedAlign),
      );
      final initial = tester.widget<AnimatedAlign>(indicator).alignment;

      await tester.tap(
        find.descendant(of: navPanel, matching: find.text('策略组')),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(NodesScreen), findsOneWidget);
      expect(tester.widget<AnimatedAlign>(indicator).alignment, isNot(initial));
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
}
