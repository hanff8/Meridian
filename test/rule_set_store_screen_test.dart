import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/rule_set_service.dart';
import 'package:meridian/core/models/kernel_config.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/rule_set_store_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/rule_set_panel.dart';

String _tmpDir(String name) {
  final dir =
      Directory('${Directory.systemTemp.path}/merdian_ruleset_store_$name');
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  dir.createSync(recursive: true);
  return dir.path;
}

RuleSetService _fakeService(Directory cacheDir) {
  return RuleSetService(
    cacheDir: cacheDir,
    fetcher: (Uri uri, {Duration timeout = const Duration(seconds: 1)}) async {
      if (uri.host == 'data.jsdelivr.com' &&
          uri.path.contains('sing-geosite')) {
        return utf8.encode(
          jsonEncode({
            'files': [
              {'name': '/geosite-openai.srs'},
              {'name': '/geosite-synced-demo.srs'},
            ],
          }),
        );
      }
      if (uri.host == 'data.jsdelivr.com' && uri.path.contains('sing-geoip')) {
        return utf8.encode(
          jsonEncode({
            'files': [
              {'name': '/geoip-cn.srs'},
              {'name': '/geoip-synced-demo.srs'},
            ],
          }),
        );
      }
      if (uri.path.endsWith('.srs')) {
        // 合法 .srs 魔数前缀 "SRS" + 任意字节
        return <int>[0x53, 0x52, 0x53, 0x01, 0x02, 0x03];
      }
      throw SocketException('unexpected uri: $uri');
    },
  );
}

void main() {
  Future<({AppController controller, RuleSetService service})> createHarness(
    WidgetTester tester,
    String name,
  ) async {
    final dirPath = _tmpDir(name);
    final cacheDir = Directory('$dirPath/rulesets')..createSync(recursive: true);
    final storage = StorageService(overrideBaseDir: dirPath);
    final service = _fakeService(cacheDir);
    late AppController controller;
    await tester.runAsync(() async {
      controller = AppController(
        storage: storage,
        ruleSetService: service,
      );
      await controller.initialize();
      await controller.selectKernelConfig(KernelConfigCatalog.ruleLiteId);
    });
    addTearDown(controller.dispose);
    return (controller: controller, service: service);
  }

  Widget wrap(Widget child) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(body: child),
      );

  testWidgets('支持浏览、搜索、分类筛选与同步官方完整库', (tester) async {
    final harness = await createHarness(tester, 'browse_sync');
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      wrap(
        RuleSetStoreScreen(
          controller: harness.controller,
          ruleSetService: harness.service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('ruleset-store-grid')), findsOneWidget);
    expect(find.byKey(const ValueKey('ruleset-store-sync')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 分类筛选：点击「AI 服务」只展示 AI 相关规则集
    final aiChip = find.byKey(const ValueKey('ruleset-store-cat-AI 服务'));
    await tester.ensureVisible(aiChip);
    await tester.tap(aiChip);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('ruleset-store-card-geosite-openai')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('ruleset-store-card-geoip-cn')),
      findsNothing,
    );

    // 重置分类后按关键字搜索
    await tester.tap(find.byKey(const ValueKey('ruleset-store-cat-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('ruleset-store-search')),
      'openai',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('ruleset-store-card-geosite-openai')),
      findsOneWidget,
    );

    // 同步官方完整库并搜索新同步的 tag
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('ruleset-store-sync')));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.text('已同步 4 项官方规则集'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('ruleset-store-search')),
      'synced-demo',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('ruleset-store-card-geosite-synced-demo')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('ruleset-store-card-geoip-synced-demo')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('一键添加与移除更新 controller.settings.routeRuleSets', (tester) async {
    final harness = await createHarness(tester, 'add_remove');
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      wrap(
        RuleSetStoreScreen(
          controller: harness.controller,
          ruleSetService: harness.service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('ruleset-store-search')),
      'geosite-openai',
    );
    await tester.pumpAndSettle();

    expect(
      harness.controller.settings.routeRuleSets
          .any((e) => e.tag == 'geosite-openai'),
      isFalse,
    );

    Future<void> waitForFinder(Finder finder) async {
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (DateTime.now().isBefore(deadline)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (finder.evaluate().isNotEmpty &&
            find.byType(CircularProgressIndicator).evaluate().isEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();
    }

    // 点击添加
    await tester.tap(
      find.byKey(const ValueKey('ruleset-store-add-geosite-openai')),
    );
    await tester.pump();
    await waitForFinder(
      find.byKey(const ValueKey('ruleset-store-remove-geosite-openai')),
    );

    expect(
      harness.controller.settings.routeRuleSets
          .any((e) => e.tag == 'geosite-openai' && e.enabled),
      isTrue,
    );
    expect(
      find.byKey(const ValueKey('ruleset-store-remove-geosite-openai')),
      findsOneWidget,
    );
    expect(find.text('已添加'), findsWidgets);
    expect(find.text('已缓存'), findsWidgets);

    // 点击移除
    await tester.tap(
      find.byKey(const ValueKey('ruleset-store-remove-geosite-openai')),
    );
    await tester.pump();
    await waitForFinder(
      find.byKey(const ValueKey('ruleset-store-add-geosite-openai')),
    );

    expect(
      harness.controller.settings.routeRuleSets
          .any((e) => e.tag == 'geosite-openai'),
      isFalse,
    );
    expect(
      find.byKey(const ValueKey('ruleset-store-add-geosite-openai')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('切换到「已安装与缓存」渲染 RuleSetPanel', (tester) async {
    final harness = await createHarness(tester, 'switch_installed');
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      wrap(
        RuleSetStoreScreen(
          controller: harness.controller,
          ruleSetService: harness.service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(RuleSetPanel), findsNothing);
    await tester.tap(find.byKey(const ValueKey('ruleset-store-tab-installed')));
    await tester.pumpAndSettle();

    expect(find.byType(RuleSetPanel), findsOneWidget);
    expect(find.text('规则集状态'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('360×800 窄屏渲染零溢出', (tester) async {
    final harness = await createHarness(tester, 'mobile_360');
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      wrap(
        RuleSetStoreScreen(
          controller: harness.controller,
          ruleSetService: harness.service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('ruleset-store-tab-installed')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
