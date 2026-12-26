import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/models/kernel_config.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/strategy_group_config.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/routing_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

late AppController _rawController;
late AppController _managedController;
late AppController _customGroupController;

void main() {
  setUpAll(() async {
    final rawDir = Directory.systemTemp.createTempSync('merdian_routing_raw_');
    final rawStorage = StorageService(overrideBaseDir: rawDir.path);
    await rawStorage.saveProfiles([
      ProfileEntry(
        id: 'raw',
        name: '原生配置样本',
        kind: ProfileKind.localConfig,
        updatedAt: DateTime(2026, 1, 1),
        rawSingBoxJson: jsonEncode({
          'outbounds': [
            {'type': 'direct', 'tag': 'direct'},
            {
              'type': 'vless',
              'tag': 'node',
              'server': 'hk.example.net',
              'server_port': 443,
              'uuid': '11111111-1111-1111-1111-111111111111',
            },
          ],
          'dns': {
            'servers': [
              {'type': 'udp', 'tag': 'dns-direct', 'server': '223.5.5.5'},
              {'type': 'local', 'tag': 'dns-local'},
            ],
            'final': 'dns-direct',
          },
          'route': {
            'rules': [
              {
                'domain_suffix': ['ok.example'],
                'outbound': 'node',
              },
            ],
            'final': 'node',
          },
        }),
      ),
    ]);
    await rawStorage.saveActiveProfileId('raw');
    _rawController = AppController(storage: rawStorage);
    await _rawController.initialize();

    final managedDir = Directory.systemTemp.createTempSync(
      'merdian_routing_managed_',
    );
    _managedController = AppController(
      storage: StorageService(overrideBaseDir: managedDir.path),
    );
    await _managedController.initialize();
    await _managedController.selectKernelConfig(KernelConfigCatalog.ruleLiteId);

    final customDir = Directory.systemTemp.createTempSync(
      'merdian_routing_custom_',
    );
    _customGroupController = AppController(
      storage: StorageService(overrideBaseDir: customDir.path),
    );
    await _customGroupController.initialize();
    await _customGroupController.selectKernelConfig(
      KernelConfigCatalog.ruleLiteId,
    );
    await _customGroupController.saveCustomStrategyGroup(
      const CustomStrategyGroup(
        id: 'cg-route',
        tag: '自定义路由组',
        members: ['direct'],
      ),
    );
  });

  tearDownAll(() {
    _rawController.dispose();
    _managedController.dispose();
    _customGroupController.dispose();
  });

  Future<void> pumpRouting(
    WidgetTester tester,
    AppController controller, {
    VoidCallback? onOpenRuleSets,
  }) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(
          body: RoutingScreen(
            controller: controller,
            onOpenRuleSets: onOpenRuleSets,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('托管配置下 2 个页签正常渲染、支持规则集商店入口且可编辑 DNS 与最终出站', (tester) async {
    var openedRuleSets = false;
    await pumpRouting(
      tester,
      _managedController,
      onOpenRuleSets: () => openedRuleSets = true,
    );

    expect(find.text('DNS'), findsWidgets);
    expect(find.textContaining('当前托管配置'), findsOneWidget);
    expect(find.text('远程代理 DNS'), findsOneWidget);
    expect(find.text('国内直连 DNS'), findsOneWidget);
    expect(find.text(_managedController.settings.remoteDns), findsOneWidget);

    // 规则集页签已迁为独立一级页面，页头提供「规则集商店」快捷入口。
    expect(find.text('规则集'), findsNothing);
    expect(find.text('规则集商店'), findsOneWidget);
    await tester.tap(find.text('规则集商店'));
    await tester.pumpAndSettle();
    expect(openedRuleSets, isTrue);

    await tester.tap(find.text('路由').first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '切到 路由 异常');
    final dropdown = tester.widget<DropdownButtonFormField<String>>(
      find.byWidgetPredicate(
        (w) =>
            w is DropdownButtonFormField<String> &&
            w.decoration.labelText == '最终出站',
      ),
    );
    expect(dropdown.onChanged, isNotNull);
  });

  testWidgets('原生直通配置下 DNS 与路由策略均为只读并提示切换托管配置', (tester) async {
    await pumpRouting(tester, _rawController);

    expect(find.textContaining('当前为原生直通配置'), findsWidgets);

    await tester.tap(find.text('路由').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('当前为原生直通配置'), findsWidgets);
    final dropdown = tester.widget<DropdownButtonFormField<String>>(
      find.byWidgetPredicate(
        (w) =>
            w is DropdownButtonFormField<String> &&
            w.decoration.labelText == '最终出站',
      ),
    );
    expect(dropdown.onChanged, isNull);
  });

  testWidgets('托管配置中的自定义策略组出现在 route.final 候选中', (tester) async {
    await pumpRouting(tester, _customGroupController);

    await tester.tap(find.text('路由').first);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate(
        (w) =>
            w is DropdownButtonFormField<String> &&
            w.decoration.labelText == '最终出站',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('自定义路由组'), findsWidgets);
  });
}
