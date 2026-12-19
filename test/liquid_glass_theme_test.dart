import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'package:meridian/core/models/app_preferences.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/settings_screen.dart';
import 'package:meridian/ui/screens/theme_gallery_screen.dart';
import 'package:meridian/ui/theme/meridian_glass.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/meridian_components.dart';

Future<AppController> _createController(Directory dir) async {
  final storage = StorageService(overrideBaseDir: dir.path);
  final controller = AppController(storage: storage);
  await controller.initialize();
  return controller;
}

void main() {
  group('AppVisualStyle & LiquidGlassBackdrop 模型序列化', () {
    test('AppPreferences round-trip 与非法值安全回退', () {
      const prefs = AppPreferences(
        visualStyle: AppVisualStyle.liquidGlass,
        glassBackdrop: LiquidGlassBackdrop.amethyst,
      );
      final restored = AppPreferences.fromJson(prefs.toJson());
      expect(restored.visualStyle, AppVisualStyle.liquidGlass);
      expect(restored.glassBackdrop, LiquidGlassBackdrop.amethyst);

      final fallback = AppPreferences.fromJson(const {
        'visualStyle': 'unknown_style',
        'glassBackdrop': 'unknown_backdrop',
      });
      expect(fallback.visualStyle, AppVisualStyle.material3);
      expect(fallback.glassBackdrop, LiquidGlassBackdrop.aurora);
    });

    test('AppSettings round-trip 与缺失字段默认值', () {
      const settings = AppSettings(
        visualStyle: AppVisualStyle.liquidGlass,
        glassBackdrop: LiquidGlassBackdrop.ocean,
      );
      final restored = AppSettings.fromJson(settings.toJson());
      expect(restored.visualStyle, AppVisualStyle.liquidGlass);
      expect(restored.glassBackdrop, LiquidGlassBackdrop.ocean);

      final empty = AppSettings.fromJson(const <String, dynamic>{});
      expect(empty.visualStyle, AppVisualStyle.material3);
      expect(empty.glassBackdrop, LiquidGlassBackdrop.aurora);
    });
  });

  group('AppController 主题风格与背景持久化', () {
    test('setVisualStyle 与 setGlassBackdrop 通知监听者并跨重启持久化', () async {
      final dir = Directory.systemTemp.createTempSync('meridian_lg_ctrl_');
      addTearDown(() {
        try {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        } catch (_) {}
      });

      final ctrl = await _createController(dir);
      addTearDown(ctrl.dispose);

      final styleEvents = <AppVisualStyle>[];
      final backdropEvents = <LiquidGlassBackdrop>[];
      ctrl.visualStyleListenable.addListener(
        () => styleEvents.add(ctrl.visualStyleListenable.value),
      );
      ctrl.glassBackdropListenable.addListener(
        () => backdropEvents.add(ctrl.glassBackdropListenable.value),
      );

      await ctrl.setVisualStyle(AppVisualStyle.liquidGlass);
      await ctrl.setGlassBackdrop(LiquidGlassBackdrop.slate);

      expect(ctrl.visualStyle, AppVisualStyle.liquidGlass);
      expect(ctrl.glassBackdrop, LiquidGlassBackdrop.slate);
      expect(styleEvents, [AppVisualStyle.liquidGlass]);
      expect(backdropEvents, [LiquidGlassBackdrop.slate]);

      final reloaded = await _createController(dir);
      addTearDown(reloaded.dispose);
      expect(reloaded.visualStyle, AppVisualStyle.liquidGlass);
      expect(reloaded.glassBackdrop, LiquidGlassBackdrop.slate);
    });
  });

  group('Liquid Glass 组件与主题页渲染', () {
    late Directory tempDir;
    late AppController controller;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('meridian_lg_ui_');
      controller = await _createController(tempDir);
    });

    tearDown(() async {
      await testerSafeCleanup(controller, tempDir);
    });

    testWidgets('MeridianTheme 圆角令牌统一且缓存单例保持不变', (tester) async {
      expect(MeridianTheme.radiusFloatingRail, 20.0);
      expect(MeridianTheme.radiusStage, 18.0);
      expect(MeridianTheme.radiusCard, 16.0);
      expect(MeridianTheme.radiusControl, 12.0);
      expect(MeridianTheme.radiusBadge, 8.0);

      final a = MeridianTheme.build(dark: false);
      final b = MeridianTheme.build(dark: false);
      expect(identical(a, b), isTrue);
    });

    for (final dark in const [false, true]) {
      testWidgets(
        'MeridianGlassChromePanel 在 ${dark ? '深色' : '浅色'} 模式下渲染单一 AdaptiveLiquidGlassLayer 且零异常',
        (tester) async {
          await tester.pumpWidget(
            LiquidGlassWidgets.wrap(
              adaptiveQuality: false,
              theme: MeridianGlassTheme.themeData(),
              child: MeridianThemeStyleScope(
                visualStyle: AppVisualStyle.liquidGlass,
                glassBackdrop: LiquidGlassBackdrop.aurora,
                child: MaterialApp(
                  theme: MeridianTheme.build(dark: false),
                  darkTheme: MeridianTheme.build(dark: true),
                  themeMode: dark ? ThemeMode.dark : ThemeMode.light,
                  home: Scaffold(
                    body: MeridianGlassBackground(
                      backdrop: LiquidGlassBackdrop.aurora,
                      dark: dark,
                      child: const Center(
                        child: MeridianGlassChromePanel(
                          child: Text('悬浮工具栏内容'),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(MeridianGlassChromePanel), findsOneWidget);
          expect(find.byType(AdaptiveLiquidGlassLayer), findsOneWidget);
          expect(find.byType(MeridianSpecularRim), findsOneWidget);
          expect(find.text('悬浮工具栏内容'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('MeridianCard 在 Liquid Glass 模式下渲染 MeridianGlassSurface 且零异常', (
      tester,
    ) async {
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          child: MeridianThemeStyleScope(
            visualStyle: AppVisualStyle.liquidGlass,
            glassBackdrop: LiquidGlassBackdrop.aurora,
            child: MaterialApp(
              theme: MeridianTheme.build(dark: false),
              home: const Scaffold(
                body: MeridianGlassBackground(
                  backdrop: LiquidGlassBackdrop.aurora,
                  dark: false,
                  child: Center(
                    child: MeridianCard(child: Text('玻璃卡片内容')),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MeridianGlassSurface), findsOneWidget);
      expect(find.byType(GlassCard), findsOneWidget);
      expect(find.text('玻璃卡片内容'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final size in const [Size(1400, 900), Size(360, 800)]) {
      testWidgets(
        'ThemeGalleryScreen 在 ${size.width.toInt()}x${size.height.toInt()} 可切换风格与背景且零溢出',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          await tester.pumpWidget(
            ListenableBuilder(
              listenable: Listenable.merge([
                controller.darkModeListenable,
                controller.visualStyleListenable,
                controller.glassBackdropListenable,
              ]),
              builder: (context, _) => LiquidGlassWidgets.wrap(
                child: MeridianThemeStyleScope(
                  visualStyle: controller.visualStyle,
                  glassBackdrop: controller.glassBackdrop,
                  child: MaterialApp(
                    theme: MeridianTheme.build(dark: false),
                    darkTheme: MeridianTheme.build(dark: true),
                    themeMode: controller.darkModeListenable.value
                        ? ThemeMode.dark
                        : ThemeMode.light,
                    home: ThemeGalleryScreen(controller: controller),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Material 3'), findsWidgets);
          expect(find.text('Liquid Glass'), findsWidgets);
          expect(find.text('实时 Liquid Glass 组件预览台'), findsOneWidget);
          expect(
            find.text('静态浮层 Premium 折光 · 滚动卡片 Standard 轻量着色器'),
            findsOneWidget,
          );
          expect(find.byType(AdaptiveLiquidGlassLayer), findsOneWidget);
          expect(find.byType(GlassSegmentedControl), findsOneWidget);
          expect(find.byType(GlassSwitch), findsOneWidget);
          expect(tester.takeException(), isNull);

          // 交互测试：切换分段控件与开关均不阻塞 pumpAndSettle 且零异常
          final segGlobal = find.text('全局');
          await tester.ensureVisible(segGlobal);
          await tester.tap(segGlobal);
          await tester.pumpAndSettle();
          expect(find.textContaining('模式：全局'), findsOneWidget);
          expect(tester.takeException(), isNull);

          final glassSwitch = find.byType(GlassSwitch);
          await tester.ensureVisible(glassSwitch);
          await tester.tap(glassSwitch);
          await tester.pumpAndSettle();
          expect(find.textContaining('代理已关闭'), findsOneWidget);
          expect(tester.takeException(), isNull);

          // 切换到 Liquid Glass 风格
          await tester.ensureVisible(find.text('Liquid Glass').first);
          await tester.tap(find.text('Liquid Glass').first);
          await tester.pumpAndSettle();
          expect(controller.visualStyle, AppVisualStyle.liquidGlass);
          expect(tester.takeException(), isNull);

          // 切换背景氛围到暮光紫韵
          final amethyst = find.text('暮光紫韵');
          await tester.ensureVisible(amethyst);
          await tester.tap(amethyst);
          await tester.pumpAndSettle();
          expect(controller.glassBackdrop, LiquidGlassBackdrop.amethyst);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('SettingsScreen 展示外观与主题入口并可跳转到 ThemeGalleryScreen', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          child: MeridianThemeStyleScope(
            visualStyle: controller.visualStyle,
            glassBackdrop: controller.glassBackdrop,
            child: MaterialApp(
              theme: MeridianTheme.build(dark: false),
              home: Scaffold(body: SettingsScreen(controller: controller)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('外观与主题'), findsOneWidget);
      final openBtn = find.text('打开主题页');
      await tester.ensureVisible(openBtn);
      await tester.tap(openBtn);
      await tester.pumpAndSettle();

      expect(find.byType(ThemeGalleryScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

Future<void> testerSafeCleanup(AppController controller, Directory tempDir) async {
  controller.dispose();
  try {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  } catch (_) {}
}
