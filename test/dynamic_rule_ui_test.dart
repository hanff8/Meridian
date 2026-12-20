import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/dynamic_rule_parser.dart';
import 'package:meridian/core/engine/ffi_engine.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/app_settings_bundle.dart';
import 'package:meridian/core/models/dns_route_options.dart';
import 'package:meridian/core/models/kernel_config.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/subscription.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/connections_screen.dart';
import 'package:meridian/ui/screens/routing_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/dynamic_rule_dialog.dart';
import 'package:meridian/ui/widgets/meridian_dialog.dart';
import 'package:meridian/ui/widgets/route_strategy_panel.dart';
import 'package:meridian/ui/widgets/rule_set_picker.dart';

/// 动态规则的状态层 + UI 入口测试。
///
/// 状态层用普通 `test`（真实文件 IO 可直接 await）；Widget 测试只渲染与
/// 交互，不依赖已构建的内核库。

late AppController _hybridController;

AppController _newController([String prefix = 'merdian_dyn_']) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  return AppController(storage: StorageService(overrideBaseDir: dir.path));
}

/// 不落盘的存储：Widget 测试的 fake-async 不推进真实文件 IO，
/// 提交路径只关心「设置被更新并热重载」，写盘由普通 test 覆盖。
class _NoIoStorage extends StorageService {
  _NoIoStorage()
      : super(
          overrideBaseDir:
              Directory.systemTemp.createTempSync('merdian_dyn_noio_').path,
        );

  @override
  Future<void> saveSettings(AppSettings settings) async {}

  @override
  Future<void> saveAppSettingsBundle(AppSettingsBundle bundle) async {}

  @override
  Future<void> saveSubscriptions(List<Subscription> subscriptions) async {}

  @override
  Future<void> saveKernelConfigs(
    List<KernelConfig> configs, {
    required String activeConfigId,
  }) async {}
}

void main() {
  setUpAll(() async {
    // 混合模式：当前配置是导入的原生 JSON，路由规则页应为只读，但动态规则
    // 入口必须仍然可用。
    final dir = Directory.systemTemp.createTempSync('merdian_dyn_hybrid_');
    final storage = StorageService(overrideBaseDir: dir.path);
    await storage.saveProfiles([
      ProfileEntry(
        id: 'raw',
        name: 'raw',
        kind: ProfileKind.localConfig,
        updatedAt: DateTime(2026, 1, 1),
        rawSingBoxJson: jsonEncode({
          'outbounds': [
            {'type': 'direct', 'tag': 'direct'},
            {
              'type': 'selector',
              'tag': 'proxy',
              'outbounds': ['direct'],
            },
          ],
          'route': {
            'rules': [
              {
                'domain_suffix': ['broad.example'],
                'outbound': 'proxy',
              },
            ],
            'final': 'proxy',
          },
        }),
      ),
    ]);
    await storage.saveActiveProfileId('raw');
    _hybridController = AppController(storage: storage);
    await _hybridController.initialize();
  });

  tearDownAll(() {
    _hybridController.dispose();
  });

  group('AppController.addDynamicRouteRules', () {
    test('默认插入顶部并持久化', () async {
      final controller = _newController();
      addTearDown(controller.dispose);
      final before = controller.settings.routeRules.length;

      final result = await controller.addDynamicRouteRules([
        parseDynamicRuleLine('DOMAIN-SUFFIX,openai.com,PROXY'),
      ]);

      expect(result.added, 1);
      expect(result.total, before + 1);
      final first = controller.settings.routeRules.first;
      expect(first.id, startsWith('dyn-'));
      expect(first.domainSuffixes, ['openai.com']);
      expect(first.outbound, 'proxy');
    });

    test('相同匹配条件重复添加只保留一条', () async {
      final controller = _newController();
      addTearDown(controller.dispose);

      await controller.addDynamicRouteRules([
        parseDynamicRuleLine('DOMAIN-SUFFIX,openai.com,PROXY'),
      ]);
      final length = controller.settings.routeRules.length;
      final second = await controller.addDynamicRouteRules([
        parseDynamicRuleLine('DOMAIN-SUFFIX,openai.com,PROXY'),
      ]);

      expect(second.added, 0);
      expect(second.skipped, 1);
      expect(controller.settings.routeRules.length, length);
    });

    test('相同匹配条件但目标不同时原地更新', () async {
      final controller = _newController();
      addTearDown(controller.dispose);

      await controller.addDynamicRouteRules([
        parseDynamicRuleLine('DOMAIN-SUFFIX,openai.com,PROXY'),
      ]);
      final length = controller.settings.routeRules.length;
      final result = await controller.addDynamicRouteRules([
        parseDynamicRuleLine('DOMAIN-SUFFIX,openai.com,DIRECT'),
      ]);

      expect(result.updated, 1);
      expect(result.added, 0);
      expect(controller.settings.routeRules.length, length);
      final rule = controller.settings.routeRules.firstWhere(
        (item) => item.domainSuffixes.contains('openai.com'),
      );
      expect(rule.outbound, 'direct');
    });

    test('prepend=false 时追加到末尾', () async {
      final controller = _newController();
      addTearDown(controller.dispose);

      await controller.addDynamicRouteRules(
        [parseDynamicRuleLine('DOMAIN,append.example,DIRECT')],
        prepend: false,
      );

      expect(
        controller.settings.routeRules.last.domainSuffixes,
        isEmpty,
      );
      expect(
        controller.settings.routeRules.last.domains,
        ['append.example'],
      );
    });

    test('目标出站不存在时跳过，避免悬空引用', () async {
      final controller = _newController();
      addTearDown(controller.dispose);
      final before = controller.settings.routeRules.length;

      final result = await controller.addDynamicRouteRules([
        parseDynamicRuleLine('DOMAIN,x.example,my-unknown-tag'),
      ]);

      expect(result.added, 0);
      expect(result.skipped, 1);
      expect(controller.settings.routeRules.length, before);
    });

    test('availableRoutePolicyTags 含代理 / 直连 / 拒绝', () async {
      final controller = _newController();
      addTearDown(controller.dispose);
      expect(
        controller.availableRoutePolicyTags,
        containsAll(['proxy', 'direct', 'reject']),
      );
    });
  });

  group('DynamicRuleDialog', () {
    testWidgets('连接入口预填智能候选并显示语法预览', (tester) async {
      final controller = _newController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDynamicRuleDialog(
                  context,
                  controller: controller,
                  destination: 'api.chat.openai.com:443',
                  processName: 'chrome.exe',
                  connectionId: 'conn-1',
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.byType(MeridianDialog), findsOneWidget);
      expect(find.text('新增路由规则'), findsOneWidget);
      expect(find.text('DOMAIN-SUFFIX · openai.com'), findsOneWidget);
      expect(find.text('DOMAIN · api.chat.openai.com'), findsOneWidget);
      expect(find.text('PROCESS-NAME · chrome.exe'), findsOneWidget);
      // 实时预览：默认取父域名 + PROXY。
      expect(find.text('DOMAIN-SUFFIX,openai.com,PROXY'), findsOneWidget);
      expect(find.text('插入顶部（最高优先）'), findsOneWidget);
      expect(find.text('添加后断开当前连接以立即生效'), findsOneWidget);
    });

    testWidgets('批量模式实时显示识别数量与逐行错误', (tester) async {
      final controller = _newController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    showDynamicRuleDialog(context, controller: controller),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Loon / Surge 语法'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        'DOMAIN,a.com,PROXY\nBAD,x,PROXY\nDOMAIN,b.com,DIRECT',
      );
      await tester.pump();

      expect(find.textContaining('已识别 2 条规则'), findsOneWidget);
      expect(find.textContaining('1 行有误'), findsOneWidget);
      expect(find.textContaining('不支持的规则类型：BAD'), findsOneWidget);
      expect(find.text('添加 2 条规则'), findsOneWidget);
    });

    testWidgets('提交后规则写入设置并关闭对话框', (tester) async {
      // 有本地 boxcore.dll 时 updateSettings 会通过 FFI Isolate.run 探测核心版本，
      // testWidgets fake-async 不推进 Isolate；测试期模拟无库以聚焦对话框交互。
      FfiSingBoxEngine.debugSimulateMissingLibrary = true;
      addTearDown(() => FfiSingBoxEngine.debugSimulateMissingLibrary = false);
      final controller = AppController(storage: _NoIoStorage());
      addTearDown(controller.dispose);
      final before = controller.settings.routeRules.length;

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDynamicRuleDialog(
                  context,
                  controller: controller,
                  destination: 'api.chat.openai.com:443',
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('添加规则'));
      await tester.pumpAndSettle();

      expect(find.byType(MeridianDialog), findsNothing);
      expect(controller.settings.routeRules.length, before + 1);
      expect(
        controller.settings.routeRules.first.domainSuffixes,
        ['openai.com'],
      );
    });

    testWidgets('选择 RULE-SET 类型时基于当前已有规则集展示下拉框', (tester) async {
      FfiSingBoxEngine.debugSimulateMissingLibrary = true;
      addTearDown(() => FfiSingBoxEngine.debugSimulateMissingLibrary = false);
      final controller = AppController(storage: _NoIoStorage());
      addTearDown(controller.dispose);
      await controller.updateSettings(
        controller.settings.copyWith(
          routeRuleSets: const [
            RouteRuleSetEntry(
              id: 'rs-1',
              tag: 'geosite-openai',
              type: RouteRuleSetType.remote,
              format: RouteRuleSetFormat.binary,
              url: 'https://example.com/geosite-openai.srs',
            ),
            RouteRuleSetEntry(
              id: 'rs-2',
              tag: 'geosite-cn',
              type: RouteRuleSetType.remote,
              format: RouteRuleSetFormat.binary,
              url: 'https://example.com/geosite-cn.srs',
            ),
          ],
        ),
        reloadCore: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    showAddRouteRuleDialog(context, controller: controller),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      // 切换规则类型为 RULE-SET（菜单项较多，需滚动可见再点击）。
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('RULE-SET'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('RULE-SET').last);
      await tester.pumpAndSettle();

      expect(find.byType(SingleRuleSetDropdown), findsOneWidget);
      expect(find.text('RULE-SET,geosite-openai,PROXY'), findsOneWidget);

      // 通过下拉框切换到第二个已有规则集并提交。
      await tester.tap(find.byType(SingleRuleSetDropdown));
      await tester.pumpAndSettle();
      await tester.tap(find.text('geosite-cn').last);
      await tester.pumpAndSettle();
      expect(find.text('RULE-SET,geosite-cn,PROXY'), findsOneWidget);

      await tester.tap(find.text('添加规则'));
      await tester.pumpAndSettle();
      expect(controller.settings.routeRules.first.ruleSets, ['geosite-cn']);
      expect(tester.takeException(), isNull);
    });
  });

  group('实时连接页入口', () {
    Future<AppController> pumpConnections(
      WidgetTester tester, {
      required Size size,
    }) async {
      final controller = _newController();
      addTearDown(controller.dispose);
      controller.debugSetLifecycleState(TunnelLifecycleState.connected);
      controller.telemetry.replaceConnections([
        ActiveConnection(
          id: 'conn-1',
          network: 'TCP',
          type: 'HTTPS',
          destination: 'api.chat.openai.com:443',
          rule: 'match',
          chains: const ['proxy'],
          uploadBytes: 1024,
          downloadBytes: 2048,
          startTime: DateTime(2026, 1, 1, 12),
          processName: 'chrome.exe',
        ),
      ]);

      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(body: ConnectionsScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();
      return controller;
    }

    testWidgets('行内按钮与工具条「快速规则」都能打开对话框', (tester) async {
      await pumpConnections(tester, size: const Size(1200, 900));

      expect(find.text('快速规则'), findsOneWidget);
      expect(find.byTooltip('快速添加分流规则'), findsOneWidget);

      await tester.tap(find.byTooltip('快速添加分流规则'));
      await tester.pumpAndSettle();

      expect(find.byType(MeridianDialog), findsOneWidget);
      expect(find.text('新增路由规则'), findsOneWidget);
      expect(find.text('DOMAIN-SUFFIX · openai.com'), findsOneWidget);
      expect(find.text('添加后断开当前连接以立即生效'), findsOneWidget);
    });

    testWidgets('360×800 不溢出', (tester) async {
      await pumpConnections(tester, size: const Size(360, 800));
      expect(find.text('快速规则'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('路由与 DNS 页入口', () {
    testWidgets('路由规则页统一为单个「新增路由规则」按钮，无重复动态规则入口', (tester) async {
      final controller = _newController();
      addTearDown(controller.dispose);

      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(body: RoutingScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('路由').first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('新增路由规则'),
        300,
        scrollable: find
            .ancestor(
              of: find.byType(RouteStrategyPanel),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();

      expect(find.text('动态规则 (Loon/Surge)'), findsNothing);
      expect(find.text('新增路由规则'), findsOneWidget);
      final button = tester.widget<ButtonStyleButton>(
        find.ancestor(
          of: find.text('新增路由规则'),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
      );
      expect(button.onPressed, isNotNull);

      // 点击后打开统一对话框，支持快速规则 / Loon·Surge 语法 / 高级规则三模式切换。
      await tester.tap(find.text('新增路由规则'));
      await tester.pumpAndSettle();
      expect(find.byType(MeridianDialog), findsOneWidget);
      expect(find.text('快速规则'), findsOneWidget);
      expect(find.text('Loon / Surge 语法'), findsOneWidget);
      expect(find.text('高级规则 (sing-box)'), findsOneWidget);
    });

    testWidgets('原生直通模式下统一「新增路由规则」仍可用且自动置顶', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(body: RoutingScreen(controller: _hybridController)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('路由').first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('新增路由规则'),
        300,
        scrollable: find
            .ancestor(
              of: find.byType(RouteStrategyPanel),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('当前为原生直通配置'), findsWidgets);
      final button = tester.widget<ButtonStyleButton>(
        find.ancestor(
          of: find.text('新增路由规则'),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
      );
      expect(button.onPressed, isNotNull, reason: '原生直通模式也允许新增置顶路由规则');
    });
  });
}
