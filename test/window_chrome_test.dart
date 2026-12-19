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
    child: MeridianThemeStyleScope(
      visualStyle: visualStyle,
      glassBackdrop: backdrop,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MeridianTheme.build(dark: dark),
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
      return dec.borderRadius == BorderRadius.circular(MeridianTheme.radiusStage);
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

  testWidgets('AppTitleBar 展示外观与主题入口并跳转 ThemeGalleryScreen', (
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

    final paletteButton = find.byTooltip('外观与主题');
    expect(paletteButton, findsOneWidget);

    await tester.tap(paletteButton);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(ThemeGalleryScreen), findsOneWidget);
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
          expect(find.byType(MeridianGlassSurface), findsAtLeastNWidgets(1));
        } else {
          expect(find.byType(MeridianGlassBackground), findsNothing);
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
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(
          tester.widget<NavigationBar>(find.byType(NavigationBar)).destinations,
          hasLength(4),
        );
        if (style == AppVisualStyle.liquidGlass) {
          expect(find.byType(MeridianGlassBackground), findsOneWidget);
        } else {
          expect(find.byType(MeridianGlassBackground), findsNothing);
        }
      });
    }
  }

  for (final size in const [
    Size(360, 800),
    Size(420, 900),
    Size(820, 800),
    Size(920, 640),
    Size(1400, 900),
  ]) {
    testWidgets('MeridianShell 在 ${size.width.toInt()}x${size.height.toInt()} 下零溢出', (
      tester,
    ) async {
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
    });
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
      return dec.borderRadius == BorderRadius.circular(MeridianTheme.radiusCard);
    });
    expect(roundedCards, findsAtLeastNWidgets(2));
  });
}
