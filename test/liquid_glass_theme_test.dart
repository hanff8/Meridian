import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:window_manager/window_manager.dart';

import 'package:meridian/core/models/app_preferences.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/nodes_screen.dart';
import 'package:meridian/ui/screens/routing_screen.dart';
import 'package:meridian/ui/screens/settings_screen.dart';
import 'package:meridian/ui/screens/theme_gallery_screen.dart';
import 'package:meridian/ui/theme/meridian_glass.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/active_listenable_builder.dart';
import 'package:meridian/ui/widgets/meridian_components.dart';
import 'package:meridian/ui/widgets/meridian_dialog.dart';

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

      final lightA = MeridianTheme.build(dark: false);
      final lightB = MeridianTheme.build(dark: false);
      final darkA = MeridianTheme.build(dark: true);
      final darkB = MeridianTheme.build(dark: true);
      expect(identical(lightA, lightB), isTrue);
      expect(identical(darkA, darkB), isTrue);

      final glassDarkA = MeridianTheme.build(dark: true, liquidGlass: true);
      final glassDarkB = MeridianTheme.build(dark: true, liquidGlass: true);
      final glassLightA = MeridianTheme.build(dark: false, liquidGlass: true);
      final glassLightB = MeridianTheme.build(dark: false, liquidGlass: true);
      expect(identical(glassDarkA, glassDarkB), isTrue);
      expect(identical(glassLightA, glassLightB), isTrue);
      expect(identical(darkA, glassDarkA), isFalse);
      expect(identical(lightA, glassLightA), isFalse);

      final enabledDarkBorder =
          glassDarkA.inputDecorationTheme.enabledBorder as OutlineInputBorder;
      expect(enabledDarkBorder.borderSide.color.a, greaterThanOrEqualTo(0.18));
      final enabledLightBorder =
          glassLightA.inputDecorationTheme.enabledBorder as OutlineInputBorder;
      expect(enabledLightBorder.borderSide.color.a, greaterThanOrEqualTo(0.18));
    });

    test('MeridianGlassTheme.themeData 保留 quality==null 并镜像当前明暗状态', () {
      final autoTheme = MeridianGlassTheme.themeData();
      expect(autoTheme.light.quality, isNull);
      expect(autoTheme.dark.quality, isNull);
      expect(identical(autoTheme.light, autoTheme.dark), isFalse);

      final forcedDark = MeridianGlassTheme.themeData(dark: true);
      expect(forcedDark.light.quality, isNull);
      expect(forcedDark.dark.quality, isNull);
      expect(forcedDark.light, equals(MeridianGlassTheme.darkVariant));
      expect(forcedDark.dark, equals(MeridianGlassTheme.darkVariant));

      final forcedLight = MeridianGlassTheme.themeData(dark: false);
      expect(forcedLight.light.quality, isNull);
      expect(forcedLight.dark.quality, isNull);
      expect(forcedLight.light, equals(MeridianGlassTheme.lightVariant));
      expect(forcedLight.dark, equals(MeridianGlassTheme.lightVariant));
    });

    for (final dark in const [false, true]) {
      for (final size in const [Size(1400, 900), Size(360, 800)]) {
        testWidgets(
          'ThemeGalleryScreen 在 ${dark ? '深色' : '浅色'} ${size.width.toInt()}x${size.height.toInt()} Liquid Glass 下遵守 Rule 1/2/5 且零溢出',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(() {
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
            });

            await tester.runAsync(() async {
              await controller.setVisualStyle(AppVisualStyle.liquidGlass);
              if (controller.darkModeListenable.value != dark) {
                await controller.toggleDarkMode();
              }
            });

            await tester.pumpWidget(
              LiquidGlassWidgets.wrap(
                adaptiveQuality: false,
                theme: MeridianGlassTheme.themeData(dark: dark),
                child: MeridianThemeStyleScope(
                  visualStyle: AppVisualStyle.liquidGlass,
                  glassBackdrop: LiquidGlassBackdrop.aurora,
                  child: MaterialApp(
                    theme: MeridianTheme.build(dark: false, liquidGlass: true),
                    darkTheme: MeridianTheme.build(
                      dark: true,
                      liquidGlass: true,
                    ),
                    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
                    home: ThemeGalleryScreen(controller: controller),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            final scaffoldFinder = find.byType(Scaffold);
            expect(scaffoldFinder, findsOneWidget);
            expect(
              find.ancestor(
                of: scaffoldFinder,
                matching: find.byType(MeridianGlassBackground),
              ),
              findsWidgets,
            );
            expect(
              tester.widget<Scaffold>(scaffoldFinder).backgroundColor,
              Colors.transparent,
            );

            final isDesktop =
                !kIsWeb &&
                (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
            if (isDesktop) {
              expect(find.byType(WindowCaption), findsOneWidget);
            }

            // Rule 2: 控件直接放在 MeridianGlassControlGroup 的单一 AdaptiveLiquidGlassLayer 中，
            // 外层无 GlassContainer，也无 InheritedLiquidGlass(avoidsRefraction: false) hack。
            final controlGroupFinder = find.byType(MeridianGlassControlGroup);
            expect(controlGroupFinder, findsOneWidget);
            expect(
              find.descendant(
                of: controlGroupFinder,
                matching: find.byType(AdaptiveLiquidGlassLayer),
              ),
              findsOneWidget,
            );
            expect(
              find.ancestor(
                of: controlGroupFinder,
                matching: find.byType(GlassContainer),
              ),
              findsNothing,
            );

            final segFinder = find.byType(GlassSegmentedControl);
            final switchFinder = find.byType(GlassSwitch);
            final iconBtnFinder = find.byType(GlassIconButton);
            final customBtnFinder = find.ancestor(
              of: find.text('应用液态玻璃'),
              matching: find.byWidgetPredicate((w) => w is GlassButton),
            );
            expect(segFinder, findsOneWidget);
            expect(switchFinder, findsOneWidget);
            expect(iconBtnFinder, findsOneWidget);
            expect(customBtnFinder, findsOneWidget);
            expect(
              find.descendant(
                of: controlGroupFinder,
                matching: find.byWidgetPredicate((w) => w is GlassButton),
              ),
              // GlassIconButton 内部委托给 GlassButton.custom，连同显式按钮共 2 个
              findsNWidgets(2),
            );

            for (final controlFinder in [
              segFinder,
              switchFinder,
              iconBtnFinder,
              customBtnFinder,
            ]) {
              expect(
                find.ancestor(
                  of: controlFinder,
                  matching: find.byType(MeridianGlassControlGroup),
                ),
                findsOneWidget,
              );
              expect(
                find.ancestor(
                  of: controlFinder,
                  matching: find.byType(GlassContainer),
                ),
                findsNothing,
              );
            }

            final indicatorFinder = find.descendant(
              of: segFinder,
              matching: find.byType(AnimatedGlassIndicator),
            );
            // Rule 5: 继承 MeridianGlassControlGroup 的 premium 质量后，
            // SegmentedControlContent 会绘制背景胶囊 + 前景折射镜片共 2 个指示器。
            expect(indicatorFinder, findsNWidgets(2));
            for (final indicator in tester.widgetList<AnimatedGlassIndicator>(
              indicatorFinder,
            )) {
              expect(indicator.quality, GlassQuality.premium);
            }
            final inheritedFinder = find.ancestor(
              of: indicatorFinder.first,
              matching: find.byType(InheritedLiquidGlass),
            );
            final nearestInherited = tester.widget<InheritedLiquidGlass>(
              inheritedFinder.first,
            );
            expect(nearestInherited.avoidsRefraction, isFalse);

            // Rule 1: 默认 MeridianCard 现为 zero-shader 实色卡片（2 张风格卡 + 外观卡 + 预览台内容卡）。
            expect(find.byType(MeridianGlassSolidSurface), findsNWidgets(4));
            expect(find.byType(MeridianGlassSurface), findsNothing);
            expect(find.byType(GlassCard), findsNothing);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets(
      'NodesScreen 在 Liquid Glass 模式下策略组卡片渲染零着色器 MeridianGlassSolidSurface（Rule 1）',
      (tester) async {
        final dir = Directory.systemTemp.createTempSync('meridian_lg_nodes_');
        addTearDown(() {
          try {
            if (dir.existsSync()) dir.deleteSync(recursive: true);
          } catch (_) {}
        });
        final nodesCtrl = (await tester.runAsync(() async {
          final storage = StorageService(overrideBaseDir: dir.path);
          await storage.saveSettings(
            const AppSettings(
              enginePreference: EngineDriverPreference.externalProcess,
              visualStyle: AppVisualStyle.liquidGlass,
            ),
          );
          final profile = ProfileEntry(
            id: 'lg-nodes-profile',
            name: 'lg-nodes-profile',
            kind: ProfileKind.localConfig,
            updatedAt: DateTime(2026, 12, 19),
            rawSingBoxJson: jsonEncode({
              'outbounds': [
                {
                  'type': 'selector',
                  'tag': 'proxy',
                  'outbounds': ['n1', 'direct'],
                  'default': 'n1',
                },
                {'type': 'direct', 'tag': 'direct'},
                {'type': 'vless', 'tag': 'n1', 'server': 'n1.example.net'},
              ],
            }),
            nodes: const [
              ProxyNode(
                tag: 'n1',
                protocol: 'vless',
                server: 'n1.example.net',
                serverPort: 443,
              ),
            ],
          );
          await storage.saveProfiles([profile]);
          await storage.saveActiveProfileId(profile.id);
          final ctrl = AppController(storage: storage);
          await ctrl.initialize();
          return ctrl;
        }))!;
        addTearDown(nodesCtrl.dispose);

        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          LiquidGlassWidgets.wrap(
            adaptiveQuality: false,
            theme: MeridianGlassTheme.themeData(),
            child: MeridianThemeStyleScope(
              visualStyle: AppVisualStyle.liquidGlass,
              glassBackdrop: LiquidGlassBackdrop.aurora,
              child: MaterialApp(
                theme: MeridianTheme.build(dark: false, liquidGlass: true),
                home: Scaffold(body: NodesScreen(controller: nodesCtrl)),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final groupCardFinder = find.byKey(const ValueKey('group-card-proxy'));
        expect(groupCardFinder, findsOneWidget);
        expect(
          find.descendant(
            of: groupCardFinder,
            matching: find.byType(MeridianCard),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: groupCardFinder,
            matching: find.byType(MeridianGlassSolidSurface),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: groupCardFinder,
            matching: find.byType(GlassContainer),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: groupCardFinder,
            matching: find.byType(MeridianGlassSurface),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('RoutingScreen 渲染水平内缩的圆角 TabBar 容器', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          adaptiveQuality: false,
          theme: MeridianGlassTheme.themeData(),
          child: MeridianThemeStyleScope(
            visualStyle: AppVisualStyle.liquidGlass,
            glassBackdrop: LiquidGlassBackdrop.aurora,
            child: MaterialApp(
              theme: MeridianTheme.build(dark: true, liquidGlass: true),
              darkTheme: MeridianTheme.build(dark: true, liquidGlass: true),
              themeMode: ThemeMode.dark,
              home: Scaffold(body: RoutingScreen(controller: controller)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tabBarFinder = find.byType(TabBar);
      expect(tabBarFinder, findsOneWidget);
      final tabBarRect = tester.getRect(tabBarFinder);
      expect(tabBarRect.left, greaterThanOrEqualTo(14.0));
      expect(tabBarRect.right, lessThanOrEqualTo(1200.0 - 14.0));

      final roundedBoxFinder = find.ancestor(
        of: tabBarFinder,
        matching: find.byWidgetPredicate((w) {
          if (w is! DecoratedBox) return false;
          final d = w.decoration;
          return d is BoxDecoration &&
              d.borderRadius ==
                  BorderRadius.circular(MeridianTheme.radiusControl) &&
              d.border != null;
        }),
      );
      expect(roundedBoxFinder, findsOneWidget);
      expect(tester.takeException(), isNull);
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

    testWidgets(
      'MeridianCard 默认在 Liquid Glass 模式下使用 solid，显式指定 glass 时渲染 MeridianGlassSurface',
      (tester) async {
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
                      child: MeridianCard(child: Text('默认实色卡片')),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(MeridianGlassSolidSurface), findsOneWidget);
        expect(find.byType(MeridianGlassSurface), findsNothing);
        expect(find.byType(GlassContainer), findsNothing);
        expect(find.byType(GlassCard), findsNothing);
        expect(find.text('默认实色卡片'), findsOneWidget);
        expect(tester.takeException(), isNull);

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
                      child: MeridianCard(
                        surface: MeridianCardSurface.glass,
                        child: Text('玻璃卡片内容'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(MeridianGlassSurface), findsOneWidget);
        expect(find.byType(GlassContainer), findsOneWidget);
        expect(find.byType(GlassCard), findsNothing);
        expect(find.text('玻璃卡片内容'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'MeridianCard(surface: solid) 渲染零着色器 MeridianGlassSolidSurface',
      (tester) async {
        await tester.pumpWidget(
          LiquidGlassWidgets.wrap(
            adaptiveQuality: false,
            theme: MeridianGlassTheme.themeData(dark: true),
            child: MeridianThemeStyleScope(
              visualStyle: AppVisualStyle.liquidGlass,
              glassBackdrop: LiquidGlassBackdrop.aurora,
              child: MaterialApp(
                theme: MeridianTheme.build(dark: true, liquidGlass: true),
                darkTheme: MeridianTheme.build(dark: true, liquidGlass: true),
                themeMode: ThemeMode.dark,
                home: const Scaffold(
                  body: Center(
                    child: MeridianCard(
                      surface: MeridianCardSurface.solid,
                      child: Text('实色内容卡片'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(MeridianGlassSolidSurface), findsOneWidget);
        expect(find.byType(MeridianGlassSurface), findsNothing);
        expect(find.byType(GlassContainer), findsNothing);
        expect(find.text('实色内容卡片'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('MeridianDialog 在 Liquid Glass 模式下包裹在 MeridianGlassChromePanel 中', (
      tester,
    ) async {
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          adaptiveQuality: false,
          theme: MeridianGlassTheme.themeData(dark: false),
          child: MeridianThemeStyleScope(
            visualStyle: AppVisualStyle.liquidGlass,
            glassBackdrop: LiquidGlassBackdrop.aurora,
            child: MaterialApp(
              theme: MeridianTheme.build(dark: false, liquidGlass: true),
              home: Scaffold(
                body: MeridianDialog(
                  title: '玻璃弹窗',
                  content: const Text('弹窗正文'),
                  actions: [
                    TextButton(onPressed: () {}, child: const Text('取消')),
                    FilledButton(onPressed: () {}, child: const Text('确定')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MeridianGlassChromePanel), findsOneWidget);
      expect(find.text('玻璃弹窗'), findsOneWidget);
      expect(find.text('弹窗正文'), findsOneWidget);
      expect(find.text('确定'), findsOneWidget);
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
            find.text('控制层 Premium 共享采样 · 内容卡 Solid 零着色器'),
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

    testWidgets(
      'SettingsScreen 在 Liquid Glass 模式下渲染零着色器 MeridianGlassSolidSurface（Rule 1）',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          LiquidGlassWidgets.wrap(
            adaptiveQuality: false,
            theme: MeridianGlassTheme.themeData(),
            child: MeridianThemeStyleScope(
              visualStyle: AppVisualStyle.liquidGlass,
              glassBackdrop: LiquidGlassBackdrop.aurora,
              child: MaterialApp(
                theme: MeridianTheme.build(dark: false, liquidGlass: true),
                home: Scaffold(body: SettingsScreen(controller: controller)),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(MeridianGlassSolidSurface), findsWidgets);
        expect(find.byType(MeridianGlassSurface), findsNothing);
        expect(find.byType(GlassContainer), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'MeridianBackdropPalette.lerp 在 0/0.5/1 正确插值且 == 与 hashCode 一致',
      () {
        final a = MeridianBackdropPalette.of(
          LiquidGlassBackdrop.aurora,
          dark: false,
        );
        final aCopy = MeridianBackdropPalette.of(
          LiquidGlassBackdrop.aurora,
          dark: false,
        );
        final b = MeridianBackdropPalette.of(
          LiquidGlassBackdrop.amethyst,
          dark: true,
        );

        expect(a, equals(aCopy));
        expect(a.hashCode, equals(aCopy.hashCode));
        expect(a, isNot(equals(b)));

        expect(MeridianBackdropPalette.lerp(a, b, 0.0), equals(a));
        expect(MeridianBackdropPalette.lerp(a, b, 1.0), equals(b));

        final mid = MeridianBackdropPalette.lerp(a, b, 0.5);
        expect(mid.baseColors, hasLength(a.baseColors.length));
        for (var i = 0; i < mid.baseColors.length; i++) {
          expect(
            mid.baseColors[i],
            equals(Color.lerp(a.baseColors[i], b.baseColors[i], 0.5)),
          );
        }
        expect(
          mid.primaryGlow,
          equals(Color.lerp(a.primaryGlow, b.primaryGlow, 0.5)),
        );
        expect(
          mid.secondaryGlow,
          equals(Color.lerp(a.secondaryGlow, b.secondaryGlow, 0.5)),
        );
        expect(
          mid.tertiaryGlow,
          equals(Color.lerp(a.tertiaryGlow, b.tertiaryGlow, 0.5)),
        );
      },
    );

    testWidgets(
      'MeridianGlassSolidSurface 渲染 MeridianSpecularRim 且保持零着色器（Rule 1）',
      (tester) async {
        for (final dark in const [false, true]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: MeridianTheme.build(dark: false, liquidGlass: true),
              darkTheme: MeridianTheme.build(dark: true, liquidGlass: true),
              themeMode: dark ? ThemeMode.dark : ThemeMode.light,
              home: const Scaffold(
                body: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MeridianGlassSolidSurface(child: Text('默认磨砂卡片')),
                      MeridianGlassSolidSurface(
                        highlighted: true,
                        radius: 999,
                        child: Text('胶囊高亮'),
                      ),
                      MeridianGlassSolidSurface(
                        backgroundColor: Color(0xFF223344),
                        child: Text('显式纯色'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final solidFinder = find.byType(MeridianGlassSolidSurface);
          expect(solidFinder, findsNWidgets(3));
          expect(
            find.descendant(
              of: solidFinder,
              matching: find.byType(MeridianSpecularRim),
            ),
            findsNWidgets(3),
          );
          expect(
            find.descendant(
              of: solidFinder,
              matching: find.byType(GlassContainer),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: solidFinder,
              matching: find.byType(BackdropFilter),
            ),
            findsNothing,
          );
          // 显式指定 backgroundColor 时保留纯色，不使用默认渐变。
          final explicitDecorated = tester.widget<DecoratedBox>(
            find.descendant(
              of: find.ancestor(
                of: find.text('显式纯色'),
                matching: solidFinder,
              ),
              matching: find.byType(DecoratedBox),
            ),
          );
          final explicitBox = explicitDecorated.decoration as BoxDecoration;
          expect(explicitBox.color, const Color(0xFF223344));
          expect(explicitBox.gradient, isNull);
          expect(explicitBox.border, isNull);
          expect(explicitBox.boxShadow, isNotEmpty);

          // 默认卡片使用 3 段磨砂渐变且无平直 Border.all。
          final defaultDecorated = tester.widget<DecoratedBox>(
            find.descendant(
              of: find.ancestor(
                of: find.text('默认磨砂卡片'),
                matching: solidFinder,
              ),
              matching: find.byType(DecoratedBox),
            ),
          );
          final defaultBox = defaultDecorated.decoration as BoxDecoration;
          expect(defaultBox.color, isNull);
          expect(defaultBox.gradient, isA<LinearGradient>());
          expect((defaultBox.gradient as LinearGradient).colors, hasLength(3));
          expect(defaultBox.border, isNull);
          expect(defaultBox.boxShadow, isNotEmpty);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'MeridianGlassBackground 在氛围与明暗切换时平滑插值并正常 settle',
      (tester) async {
        Widget buildBackdrop(LiquidGlassBackdrop backdrop, bool dark) {
          return MaterialApp(
            theme: MeridianTheme.build(dark: dark, liquidGlass: true),
            home: Scaffold(
              body: MeridianGlassBackground(
                backdrop: backdrop,
                dark: dark,
                child: const Center(child: Text('背景测试')),
              ),
            ),
          );
        }

        await tester.pumpWidget(buildBackdrop(LiquidGlassBackdrop.aurora, false));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 切换氛围并推进到过渡中段。
        await tester.pumpWidget(buildBackdrop(LiquidGlassBackdrop.ocean, false));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          find.byType(TweenAnimationBuilder<MeridianBackdropPalette>),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 同时切换氛围与明暗模式并推进到过渡中段，随后确认 settle 完成。
        await tester.pumpWidget(
          buildBackdrop(LiquidGlassBackdrop.amethyst, true),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(find.text('背景测试'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    for (final dark in const [false, true]) {
      for (final radius in const [MeridianTheme.radiusCard, 999.0]) {
        testWidgets(
          'MeridianGlassSurface 与 MeridianGlassChromePanel 在 ${dark ? '深色' : '浅色'} radius=${radius.toInt()} 下正常渲染',
          (tester) async {
            final cardSettings = MeridianGlassSurface.settingsFor(
              dark: dark,
              accent: Colors.blueAccent,
            );
            expect(cardSettings.blur, dark ? 15 : 17);
            expect(cardSettings.thickness, 18);
            expect(cardSettings.refractiveIndex, 1.18);
            expect(cardSettings.lightIntensity, dark ? 0.72 : 0.86);
            expect(cardSettings.ambientStrength, dark ? 0.22 : 0.30);
            expect(cardSettings.chromaticAberration, 0.025);
            expect(
              cardSettings.specularSharpness,
              GlassSpecularSharpness.sharp,
            );
            expect(
              MeridianGlassSurface.settingsFor(
                dark: dark,
                accent: Colors.blueAccent,
                highlighted: true,
              ).thickness,
              22,
            );
            final chromeSettings = MeridianGlassSurface.chromeSettingsFor(
              dark: dark,
              accent: Colors.blueAccent,
            );
            expect(chromeSettings.blur, dark ? 11 : 13);
            expect(chromeSettings.thickness, 34);
            expect(chromeSettings.refractiveIndex, 1.32);
            expect(chromeSettings.saturation, dark ? 1.58 : 1.44);
            expect(chromeSettings.lightIntensity, dark ? 0.84 : 0.94);
            expect(chromeSettings.ambientStrength, dark ? 0.18 : 0.24);
            expect(chromeSettings.chromaticAberration, 0.038);
            expect(chromeSettings.glassColor.a, lessThan(0.45));

            await tester.pumpWidget(
              LiquidGlassWidgets.wrap(
                adaptiveQuality: false,
                theme: MeridianGlassTheme.themeData(dark: dark),
                child: MeridianThemeStyleScope(
                  visualStyle: AppVisualStyle.liquidGlass,
                  glassBackdrop: LiquidGlassBackdrop.aurora,
                  child: MaterialApp(
                    theme: MeridianTheme.build(dark: false, liquidGlass: true),
                    darkTheme: MeridianTheme.build(
                      dark: true,
                      liquidGlass: true,
                    ),
                    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
                    home: Scaffold(
                      body: MeridianGlassBackground(
                        backdrop: LiquidGlassBackdrop.aurora,
                        dark: dark,
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              MeridianGlassSurface(
                                radius: radius,
                                highlighted: true,
                                child: const SizedBox(
                                  width: 180,
                                  height: 44,
                                  child: Center(child: Text('折射玻璃')),
                                ),
                              ),
                              const SizedBox(height: 16),
                              MeridianGlassChromePanel(
                                radius: radius,
                                child: const SizedBox(
                                  width: 180,
                                  height: 44,
                                  child: Center(child: Text('控制层玻璃')),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(find.byType(MeridianGlassSurface), findsOneWidget);
            expect(find.byType(MeridianGlassChromePanel), findsOneWidget);
            expect(find.byType(MeridianSpecularRim), findsNWidgets(2));
            expect(find.text('折射玻璃'), findsOneWidget);
            expect(find.text('控制层玻璃'), findsOneWidget);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets(
      'MeridianGlassTheme.resolveAdaptiveQuality 按 GlassAdaptiveScope 上限只降不升',
      (tester) async {
        expect(MeridianGlassTheme.shouldUseAdaptiveQuality, isFalse);

        for (final ceiling in const [
          GlassQuality.premium,
          GlassQuality.standard,
          GlassQuality.minimal,
        ]) {
          GlassQuality? fromPremium;
          GlassQuality? fromStandard;
          GlassQuality? fromMinimal;

          await tester.pumpWidget(
            GlassAdaptiveScope(
              key: ValueKey(ceiling),
              initialQuality: ceiling,
              minQuality: GlassQuality.minimal,
              maxQuality: GlassQuality.premium,
              child: Builder(
                builder: (context) {
                  fromPremium = MeridianGlassTheme.resolveAdaptiveQuality(
                    context,
                    desired: GlassQuality.premium,
                  );
                  fromStandard = MeridianGlassTheme.resolveAdaptiveQuality(
                    context,
                    desired: GlassQuality.standard,
                  );
                  fromMinimal = MeridianGlassTheme.resolveAdaptiveQuality(
                    context,
                    desired: GlassQuality.minimal,
                  );
                  return const SizedBox.shrink();
                },
              ),
            ),
          );

          switch (ceiling) {
            case GlassQuality.premium:
              expect(fromPremium, GlassQuality.premium);
              expect(fromStandard, GlassQuality.standard);
              expect(fromMinimal, GlassQuality.minimal);
            case GlassQuality.standard:
              expect(fromPremium, GlassQuality.standard);
              expect(fromStandard, GlassQuality.standard);
              expect(fromMinimal, GlassQuality.minimal);
            case GlassQuality.minimal:
              expect(fromPremium, GlassQuality.minimal);
              expect(fromStandard, GlassQuality.minimal);
              expect(fromMinimal, GlassQuality.minimal);
          }
          expect(tester.takeException(), isNull);
        }

        // 无 GlassAdaptiveScope 时原样返回 desired。
        GlassQuality? unscoped;
        await tester.pumpWidget(
          Builder(
            builder: (context) {
              unscoped = MeridianGlassTheme.resolveAdaptiveQuality(
                context,
                desired: GlassQuality.premium,
              );
              return const SizedBox.shrink();
            },
          ),
        );
        expect(unscoped, GlassQuality.premium);
      },
    );

    testWidgets(
      'MeridianGlassSolidSurface primary 与 secondary 分级保持零着色器并具备独立光学层次',
      (tester) async {
        for (final dark in const [false, true]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: MeridianTheme.build(dark: false, liquidGlass: true),
              darkTheme: MeridianTheme.build(dark: true, liquidGlass: true),
              themeMode: dark ? ThemeMode.dark : ThemeMode.light,
              home: const Scaffold(
                body: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MeridianGlassSolidSurface(
                        key: ValueKey('tier-primary'),
                        tier: MeridianGlassTier.primary,
                        child: Text('主级磨砂'),
                      ),
                      MeridianGlassSolidSurface(
                        key: ValueKey('tier-secondary'),
                        tier: MeridianGlassTier.secondary,
                        child: Text('次级磨砂'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final primaryFinder = find.byKey(const ValueKey('tier-primary'));
          final secondaryFinder = find.byKey(const ValueKey('tier-secondary'));

          for (final finder in [primaryFinder, secondaryFinder]) {
            expect(
              find.descendant(
                of: finder,
                matching: find.byType(MeridianSpecularRim),
              ),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: finder,
                matching: find.byType(GlassContainer),
              ),
              findsNothing,
            );
            expect(
              find.descendant(
                of: finder,
                matching: find.byType(BackdropFilter),
              ),
              findsNothing,
            );
          }

          final primaryRim = tester.widget<MeridianSpecularRim>(
            find.descendant(
              of: primaryFinder,
              matching: find.byType(MeridianSpecularRim),
            ),
          );
          final secondaryRim = tester.widget<MeridianSpecularRim>(
            find.descendant(
              of: secondaryFinder,
              matching: find.byType(MeridianSpecularRim),
            ),
          );
          expect(primaryRim.intensity, 1.0);
          expect(secondaryRim.intensity, 0.78);
          expect(secondaryRim.strokeWidth, 1.0);

          final primaryBox =
              tester
                      .widget<DecoratedBox>(
                        find.descendant(
                          of: primaryFinder,
                          matching: find.byType(DecoratedBox),
                        ),
                      )
                      .decoration
                  as BoxDecoration;
          final secondaryBox =
              tester
                      .widget<DecoratedBox>(
                        find.descendant(
                          of: secondaryFinder,
                          matching: find.byType(DecoratedBox),
                        ),
                      )
                      .decoration
                  as BoxDecoration;

          final primaryGrad = primaryBox.gradient! as LinearGradient;
          final secondaryGrad = secondaryBox.gradient! as LinearGradient;
          expect(primaryGrad.colors, isNot(equals(secondaryGrad.colors)));
          expect(
            primaryGrad.colors.first.a,
            greaterThan(secondaryGrad.colors.first.a),
          );
          expect(primaryBox.boxShadow!.single.blurRadius, 16);
          expect(secondaryBox.boxShadow!.single.blurRadius, 12);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'MeridianGlassChromePanel 使用高透低不透明度折射参数（glassColor.a < 0.45）',
      (tester) async {
        for (final dark in const [false, true]) {
          await tester.pumpWidget(
            LiquidGlassWidgets.wrap(
              adaptiveQuality: false,
              theme: MeridianGlassTheme.themeData(dark: dark),
              child: MeridianThemeStyleScope(
                visualStyle: AppVisualStyle.liquidGlass,
                glassBackdrop: LiquidGlassBackdrop.aurora,
                child: MaterialApp(
                  theme: MeridianTheme.build(dark: false, liquidGlass: true),
                  darkTheme: MeridianTheme.build(dark: true, liquidGlass: true),
                  themeMode: dark ? ThemeMode.dark : ThemeMode.light,
                  home: const Scaffold(
                    body: Center(
                      child: MeridianGlassChromePanel(
                        child: Text('重折射悬浮栏'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final layer = tester.widget<AdaptiveLiquidGlassLayer>(
            find.descendant(
              of: find.byType(MeridianGlassChromePanel),
              matching: find.byType(AdaptiveLiquidGlassLayer),
            ),
          );
          expect(layer.settings!.glassColor.a, lessThan(0.45));
          expect(layer.settings!.refractiveIndex, 1.32);
          expect(layer.settings!.thickness, 34);
          expect(layer.quality, GlassQuality.premium);

          final overlayBox =
              tester
                      .widget<DecoratedBox>(
                        find.descendant(
                          of: find.byType(GlassContainer),
                          matching: find.byType(DecoratedBox),
                        ),
                      )
                      .decoration
                  as BoxDecoration;
          final overlayGradient = overlayBox.gradient! as LinearGradient;
          expect(
            overlayGradient.colors.first.a,
            closeTo(dark ? 0.04 : 0.14, 0.005),
          );
          expect(
            overlayGradient.colors.last.a,
            closeTo(dark ? 0.05 : 0.06, 0.005),
          );
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'MeridianGlassLightHost 与 MeridianSpecularRim 响应悬停、按压与远距离指针且零重建',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        MeridianGlassLightController? lightCtrl;
        var cardBuildCount = 0;

        await tester.pumpWidget(
          MeridianThemeStyleScope(
            visualStyle: AppVisualStyle.liquidGlass,
            glassBackdrop: LiquidGlassBackdrop.aurora,
            child: MaterialApp(
              theme: MeridianTheme.build(dark: true, liquidGlass: true),
              home: Scaffold(
                body: MeridianGlassLightHost(
                  child: Stack(
                    children: [
                      Positioned(
                        left: 100,
                        top: 100,
                        width: 240,
                        height: 120,
                        child: Builder(
                          builder: (context) {
                            lightCtrl = MeridianGlassLightScope.maybeOf(context);
                            cardBuildCount++;
                            return const MeridianSpecularRim(
                              key: ValueKey('rim-card-near'),
                              dark: true,
                              child: SizedBox.expand(child: Text('动态追光卡片')),
                            );
                          },
                        ),
                      ),
                      const Positioned(
                        left: 800,
                        top: 600,
                        width: 200,
                        height: 100,
                        child: MeridianSpecularRim(
                          key: ValueKey('rim-card-far'),
                          dark: true,
                          child: SizedBox.expand(child: Text('远端静态卡片')),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(lightCtrl, isNotNull);
        expect(cardBuildCount, 1);
        expect(lightCtrl!.pointerPosition, isNull);
        expect(lightCtrl!.strength, 0.0);
        expect(lightCtrl!.isPressed, isFalse);

        final nearCenter = tester.getCenter(
          find.byKey(const ValueKey('rim-card-near')),
        );
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: nearCenter);
        await gesture.moveTo(nearCenter);
        await tester.pumpAndSettle();

        expect(lightCtrl!.pointerPosition, nearCenter);
        expect(lightCtrl!.strength, closeTo(1.0, 0.001));
        expect(lightCtrl!.isPressed, isFalse);
        expect(cardBuildCount, 1);
        expect(tester.takeException(), isNull);

        // 移动到远端（超出近场卡片 260px 门控范围）同样零异常、零重建。
        final farPoint = const Offset(1050, 750);
        await gesture.moveTo(farPoint);
        await tester.pumpAndSettle();
        expect(lightCtrl!.pointerPosition, farPoint);
        expect(lightCtrl!.strength, closeTo(1.0, 0.001));
        expect(cardBuildCount, 1);
        expect(tester.takeException(), isNull);

        // 回到近场卡片验证按下/抬起光泽增益与归位。
        await gesture.moveTo(nearCenter);
        await gesture.down(nearCenter);
        await tester.pumpAndSettle();
        expect(lightCtrl!.isPressed, isTrue);
        expect(lightCtrl!.strength, closeTo(1.0, 0.001));

        await gesture.up();
        await tester.pumpAndSettle();
        expect(lightCtrl!.isPressed, isFalse);
        expect(lightCtrl!.strength, closeTo(1.0, 0.001));
        expect(cardBuildCount, 1);

        // 鼠标退出后平滑衰减并清空指针，且无无限 Ticker。
        await gesture.removePointer();
        await tester.pumpAndSettle();
        expect(lightCtrl!.pointerPosition, isNull);
        expect(lightCtrl!.isPressed, isFalse);
        expect(lightCtrl!.strength, 0.0);
        expect(cardBuildCount, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'MeridianGlassLightHost 在 Material 3 模式下直接透传 child 且无监听',
      (tester) async {
        MeridianGlassLightController? lightCtrl;
        await tester.pumpWidget(
          MeridianThemeStyleScope(
            visualStyle: AppVisualStyle.material3,
            glassBackdrop: LiquidGlassBackdrop.aurora,
            child: MaterialApp(
              theme: MeridianTheme.build(dark: false),
              home: Scaffold(
                body: MeridianGlassLightHost(
                  child: Builder(
                    builder: (context) {
                      lightCtrl = MeridianGlassLightScope.maybeOf(context);
                      return const Text('M3内容');
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(lightCtrl, isNull);
        expect(
          find.descendant(
            of: find.byType(MeridianGlassLightHost),
            matching: find.byType(MouseRegion),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(MeridianGlassLightHost),
            matching: find.byType(Listener),
          ),
          findsNothing,
        );
        expect(find.text('M3内容'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    test('MeridianGlassLightController.updatePointer 忽略小于 2.5px 的抖动位移', () {
      final ctrl = MeridianGlassLightController();
      addTearDown(ctrl.dispose);
      var notifications = 0;
      ctrl.addListener(() => notifications++);

      ctrl.updatePointer(const Offset(100, 100), pressed: false, strength: 1.0);
      expect(notifications, 1);
      expect(ctrl.pointerPosition, const Offset(100, 100));

      // 2.0px 位移（distanceSquared = 4.0 < 6.25），应忽略。
      ctrl.updatePointer(const Offset(102, 100), pressed: false, strength: 1.0);
      expect(notifications, 1);
      expect(ctrl.pointerPosition, const Offset(100, 100));

      // 再移动 1.0px，相对上次基准位移为 3.0px（distanceSquared = 9.0 >= 6.25），应触发。
      ctrl.updatePointer(const Offset(103, 100), pressed: false, strength: 1.0);
      expect(notifications, 2);
      expect(ctrl.pointerPosition, const Offset(103, 100));

      // 按压态变化即使位移为 0 也立即通知。
      ctrl.updatePointer(const Offset(103, 100), pressed: true, strength: 1.0);
      expect(notifications, 3);
      expect(ctrl.isPressed, isTrue);
    });

    testWidgets(
      'ActiveListenableBuilder 仅在 TickerMode 激活时订阅并同步状态',
      (tester) async {
        final counter = ValueNotifier<int>(0);
        final other = ValueNotifier<int>(10);
        addTearDown(counter.dispose);
        addTearDown(other.dispose);
        var buildCount = 0;

        Widget buildHost({
          required bool active,
          required ValueNotifier<int> target,
        }) {
          return MaterialApp(
            home: TickerMode(
              enabled: active,
              child: ActiveListenableBuilder(
                listenable: target,
                builder: (context, _) {
                  buildCount++;
                  return Text('val=${target.value}');
                },
              ),
            ),
          );
        }

        await tester.pumpWidget(buildHost(active: true, target: counter));
        expect(buildCount, 1);
        expect(find.text('val=0'), findsOneWidget);

        counter.value = 1;
        await tester.pump();
        expect(buildCount, 2);
        expect(find.text('val=1'), findsOneWidget);

        // 切到后台：立即取消订阅，后续更新零重建。
        await tester.pumpWidget(buildHost(active: false, target: counter));
        final pausedBuilds = buildCount;
        counter.value = 2;
        counter.value = 3;
        await tester.pump();
        expect(buildCount, pausedBuilds);
        expect(find.text('val=1'), findsOneWidget);

        // 切回前台：重新订阅并触发单次重建同步最新值。
        await tester.pumpWidget(buildHost(active: true, target: counter));
        expect(buildCount, pausedBuilds + 1);
        expect(find.text('val=3'), findsOneWidget);

        // 切换 listenable 实例：旧实例不再触发，新实例正常触发。
        await tester.pumpWidget(buildHost(active: true, target: other));
        final swappedBuilds = buildCount;
        expect(find.text('val=10'), findsOneWidget);
        counter.value = 99;
        await tester.pump();
        expect(buildCount, swappedBuilds);
        other.value = 11;
        await tester.pump();
        expect(buildCount, swappedBuilds + 1);
        expect(find.text('val=11'), findsOneWidget);
      },
    );
  });
}

Future<void> testerSafeCleanup(AppController controller, Directory tempDir) async {
  controller.dispose();
  try {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  } catch (_) {}
}
