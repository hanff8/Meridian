import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/strategy_group_config.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/routing_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

/// 带原生 JSON 配置的控制器：初始化会反向导入，unsupported 列表非空。
///
/// 必须在 setUpAll 里建：`testWidgets` 的 fake-async 不会推进真实文件 IO。
late AppController _unsupportedController;

/// 同一份带原生 JSON 的配置，但已打开「覆盖原配置」——用于验证下拉可编辑。
late AppController _overrideController;

/// 只打开「覆盖原配置的 DNS」：DNS 规则可编辑，路由规则仍只读。
late AppController _dnsOnlyController;

/// 只打开「覆盖原配置的路由」：路由规则可编辑，DNS 规则仍只读。
late AppController _routeOnlyController;

/// 带一个自定义策略组的控制器：用于验证它出现在路由页的出站候选里。
late AppController _customGroupController;

void main() {
  setUpAll(() async {
    final dir = Directory(
      '${Directory.systemTemp.path}/merdian_routing_unsupported',
    );
    if (!dir.existsSync()) dir.createSync(recursive: true);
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
            'rules': [
              // DnsRule 没有 type 字段。
              {
                'type': 'host',
                'domain_suffix': ['pinned.example'],
                'server': 'dns-direct',
              },
            ],
            'final': 'dns-direct',
          },
          'route': {
            'rules': [
              {'domain_suffix': ['ok.example'], 'outbound': 'node'},
              // type: logical 是界面无法表达的逻辑规则。
              {
                'type': 'logical',
                'mode': 'and',
                'rules': <Map<String, dynamic>>[],
                'outbound': 'node',
              },
            ],
            'final': 'node',
          },
        }),
      ),
    ]);
    await storage.saveActiveProfileId('raw');
    _unsupportedController = AppController(storage: storage);
    await _unsupportedController.initialize();

    // 同一份配置 + 「覆盖原配置」开启：只有这个开关决定是否只读。
    final overrideDir = Directory(
      '${Directory.systemTemp.path}/merdian_routing_override',
    );
    if (!overrideDir.existsSync()) overrideDir.createSync(recursive: true);
    final overrideStorage = StorageService(overrideBaseDir: overrideDir.path);
    await overrideStorage.saveProfiles(await storage.loadProfiles());
    await overrideStorage.saveActiveProfileId('raw');
    _overrideController = AppController(storage: overrideStorage);
    await _overrideController.initialize();
    // 导入配置会把覆盖开关强制关掉（以配置文件为准），所以要在 initialize
    // 之后才打开它，模拟用户手动拨开开关。
    await _overrideController.updateSettings(
      _overrideController.settings.copyWith(
        overrideProfileDns: true,
        overrideProfileRoute: true,
      ),
    );

    Future<AppController> partialOverride(
      String name, {
      required bool dns,
      required bool route,
    }) async {
      final dir = Directory('${Directory.systemTemp.path}/$name');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final partialStorage = StorageService(overrideBaseDir: dir.path);
      await partialStorage.saveProfiles(await storage.loadProfiles());
      await partialStorage.saveActiveProfileId('raw');
      final controller = AppController(storage: partialStorage);
      await controller.initialize();
      // 导入配置会强制关掉两个开关，initialize 之后才模拟用户分别打开。
      await controller.updateSettings(
        controller.settings.copyWith(
          overrideProfileDns: dns,
          overrideProfileRoute: route,
        ),
      );
      return controller;
    }

    _dnsOnlyController = await partialOverride(
      'merdian_routing_dns_only',
      dns: true,
      route: false,
    );
    _routeOnlyController = await partialOverride(
      'merdian_routing_route_only',
      dns: false,
      route: true,
    );

    // 自定义策略组：raw 配置只有 direct + node 两个 outbound，没有
    // profile.nodes，所以候选成员只能用 direct（availableMembers 只认
    // displayGroups + direct）。
    final customDir = Directory(
      '${Directory.systemTemp.path}/merdian_routing_custom_group',
    );
    if (!customDir.existsSync()) customDir.createSync(recursive: true);
    final customStorage = StorageService(overrideBaseDir: customDir.path);
    await customStorage.saveProfiles(await storage.loadProfiles());
    await customStorage.saveActiveProfileId('raw');
    _customGroupController = AppController(storage: customStorage);
    await _customGroupController.initialize();
    await _customGroupController.updateSettings(
      _customGroupController.settings.copyWith(overrideProfileRoute: true),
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
    _unsupportedController.dispose();
    _overrideController.dispose();
    _dnsOnlyController.dispose();
    _routeOnlyController.dispose();
    _customGroupController.dispose();
  });

  testWidgets('RoutingScreen renders five tabs without error', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final controller = AppController(
      storage: StorageService(overrideBaseDir: '/tmp/merdian-routing-smoke'),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(body: RoutingScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    // Tab 1: DNS 设置
    expect(find.text('DNS 设置'), findsWidgets);
    // 顶部说明这里的作用域是「客户端全局覆写」。
    expect(find.textContaining('客户端全局覆写（Override）'), findsOneWidget);

    // Tab 2: DNS 规则
    await tester.tap(find.text('DNS 规则').first);
    await tester.pumpAndSettle();

    // Tab 3: 路由策略
    await tester.tap(find.text('路由策略').first);
    await tester.pumpAndSettle();

    // Tab 4: 路由规则
    await tester.tap(find.text('路由规则').first);
    await tester.pumpAndSettle();

    // Tab 5: 规则集
    await tester.tap(find.text('规则集').first);
    await tester.pumpAndSettle();
    expect(find.text('规则集状态'), findsOneWidget);

    // 路由编辑页签已迁到「模板与部署」，本页共五个页签。
    expect(find.text('路由编辑'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DNS 设置页签只提供「覆盖原配置的 DNS」开关并独立写回设置', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final controller = AppController(
      storage: StorageService(overrideBaseDir: '/tmp/merdian-routing-smoke'),
    );
    addTearDown(controller.dispose);
    expect(controller.settings.overrideProfileDns, isFalse);
    expect(controller.settings.overrideProfileRoute, isFalse);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(body: RoutingScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('覆盖原配置的 DNS'), findsOneWidget);
    // 路由开关不在 DNS 页签里。
    expect(find.text('覆盖原配置的路由'), findsNothing);

    await tester.tap(find.byType(Switch).first);
    // updateSettings 里有真实文件 IO，testWidgets 的 fake-async 不会推进它。
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();

    expect(controller.settings.overrideProfileDns, isTrue);
    expect(controller.settings.overrideProfileRoute, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('配置文件自带但界面无法编辑的规则会提示用户', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final controller = _unsupportedController;
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(body: RoutingScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('DNS 规则').first);
    await tester.pumpAndSettle();
    expect(
      find.text('有 1 条配置文件自带的规则无法在界面中编辑，运行时仍按原配置生效'),
      findsOneWidget,
    );

    await tester.tap(find.text('路由规则').first);
    await tester.pumpAndSettle();
    expect(
      find.text('有 1 条配置文件自带的规则无法在界面中编辑，运行时仍按原配置生效'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  // -------------------------------------------------------------------------
  // 混合模式（未覆盖原配置 + 当前配置是导入的原生 JSON）只读
  // -------------------------------------------------------------------------

  /// 渲染路由页并把「路由策略」页签切到前台。
  Future<void> pumpRouteStrategy(
    WidgetTester tester,
    AppController controller,
  ) async {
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
        home: Scaffold(body: RoutingScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('路由策略').first);
    await tester.pumpAndSettle();
  }

  /// 「最终出站」下拉是否可交互。
  bool routeFinalEnabled(WidgetTester tester) {
    final field = tester.widget<DropdownButtonFormField<String>>(
      find.byWidgetPredicate(
        (w) =>
            w is DropdownButtonFormField<String> &&
            w.decoration.labelText == '最终出站',
      ),
    );
    return field.onChanged != null;
  }

  testWidgets('混合模式下「最终出站」下拉只读并提示', (tester) async {
    // _unsupportedController 的当前配置带 rawSingBoxJson，且默认不覆盖原配置。
    final controller = _unsupportedController;
    expect(controller.settings.overrideProfileDnsRoute, isFalse);
    expect(controller.activeProfile?.hasRawJson, isTrue);

    await pumpRouteStrategy(tester, controller);

    expect(routeFinalEnabled(tester), isFalse);
    expect(find.textContaining('当前以配置文件为准'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  Future<void> pumpDnsSettings(
    WidgetTester tester,
    AppController controller,
  ) async {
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
        home: Scaffold(body: RoutingScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    // 「DNS 设置」是第一个页签，默认就在前台。
  }

  /// 规则工具栏里的按钮是否可点（传 null 表示只读）。
  bool toolbarButtonEnabled(WidgetTester tester, String label) {
    final button = tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
    );
    return button.onPressed != null;
  }

  testWidgets('「覆盖原配置的 DNS」只解锁 DNS 规则，「覆盖原配置的路由」只解锁路由规则',
      (tester) async {
    // 只打开 DNS 覆盖。
    await pumpDnsSettings(tester, _dnsOnlyController);
    await tester.tap(find.text('DNS 规则').first);
    await tester.pumpAndSettle();
    expect(toolbarButtonEnabled(tester, '新增 DNS 规则'), isTrue);
    expect(find.textContaining('当前以配置文件为准，打开「覆盖原配置的 DNS」'), findsNothing);

    await tester.tap(find.text('路由规则').first);
    await tester.pumpAndSettle();
    // 混合模式下「恢复默认」锁定，但统一后的「新增路由规则」仍可用于添加置顶规则。
    expect(toolbarButtonEnabled(tester, '恢复默认'), isFalse);
    expect(toolbarButtonEnabled(tester, '新增路由规则'), isTrue);
    expect(
      find.textContaining('当前以配置文件为准，打开「覆盖原配置的路由」'),
      findsOneWidget,
    );

    // 只打开路由覆盖：结论应完全对称。
    await pumpDnsSettings(tester, _routeOnlyController);
    await tester.tap(find.text('DNS 规则').first);
    await tester.pumpAndSettle();
    expect(toolbarButtonEnabled(tester, '新增 DNS 规则'), isFalse);
    expect(
      find.textContaining('当前以配置文件为准，打开「覆盖原配置的 DNS」'),
      findsOneWidget,
    );

    await tester.tap(find.text('路由规则').first);
    await tester.pumpAndSettle();
    expect(toolbarButtonEnabled(tester, '恢复默认'), isTrue);
    expect(toolbarButtonEnabled(tester, '新增路由规则'), isTrue);
    expect(find.textContaining('当前以配置文件为准'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('混合模式下 DNS 地址显示配置文件里的实际 server，而非设置值',
      (tester) async {
    final controller = _unsupportedController;
    await pumpDnsSettings(tester, controller);

    // 标签如实说明这两项属于「生成配置」。
    expect(find.text('远程代理 DNS（生成配置）'), findsOneWidget);
    expect(find.text('国内直连 DNS（生成配置）'), findsOneWidget);

    // 配置里有 dns-direct = 223.5.5.5，直连显示它。
    expect(find.text('223.5.5.5'), findsOneWidget);
    // 配置里没有 dns-remote，设置里的默认值不该被当成「实际生效」展示。
    expect(find.text(controller.settings.remoteDns), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('生成配置模式下 DNS 地址仍显示设置里的值', (tester) async {
    final controller = _overrideController;
    expect(controller.settings.overrideProfileDnsRoute, isTrue);
    await pumpDnsSettings(tester, controller);

    // 非混合模式：这两项就是生成配置的输入，显示设置值。
    expect(find.text(controller.settings.remoteDns), findsOneWidget);
    expect(find.text(controller.settings.directDns), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('打开「覆盖原配置」后「最终出站」下拉可编辑', (tester) async {
    final controller = _overrideController;
    expect(controller.settings.overrideProfileDnsRoute, isTrue);
    expect(controller.activeProfile?.hasRawJson, isTrue);

    await pumpRouteStrategy(tester, controller);

    expect(routeFinalEnabled(tester), isTrue);
    expect(find.textContaining('当前以配置文件为准'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('自定义策略组出现在 route.final 与路由规则出站候选中', (tester) async {
    final controller = _customGroupController;
    expect(controller.findCustomStrategyGroupByTag('自定义路由组'), isNotNull);

    await pumpRouteStrategy(tester, controller);

    // 下拉展开后应能看到带「自定义策略组」前缀的候选。
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    expect(find.text('自定义策略组 (自定义路由组)'), findsWidgets);
    // 点遮罩关闭下拉，避免挡住后续页签点击。
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();

    // 路由规则对话框的出站候选同样包含自定义组。
    await tester.tap(find.text('路由规则').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增路由规则'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(ChoiceChip, '自定义路由组'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('DNS 规则对话框不再有 geosite 输入框', (tester) async {
    final controller = AppController(
      storage: StorageService(overrideBaseDir: '/tmp/merdian-routing-smoke'),
    );
    addTearDown(controller.dispose);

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
        home: Scaffold(body: RoutingScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('DNS 规则').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增 DNS 规则'));
    await tester.pumpAndSettle();

    expect(find.textContaining('geosite'), findsNothing);
    expect(find.text('规则名称'), findsNothing);
    // 动作直接展示 sing-box 官方英文枚举，不翻译成中文。
    expect(find.widgetWithText(ChoiceChip, 'route'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'route-options'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'reject'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'predefined'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'evaluate'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'respond'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, '指定服务器'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, '拒绝解析'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('路由规则对话框不含 geoip 输入框，动作无「阻断」', (tester) async {
    final controller = AppController(
      storage: StorageService(overrideBaseDir: '/tmp/merdian-routing-smoke'),
    );
    addTearDown(controller.dispose);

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
        home: Scaffold(body: RoutingScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('路由规则').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增路由规则'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('高级规则 (sing-box)'));
    await tester.pumpAndSettle();

    expect(find.textContaining('geoip'), findsNothing);
    expect(find.text('规则名称'), findsNothing);
    // 7 种官方英文动作全部可选。
    for (final action in const [
      'route',
      'route-options',
      'bypass',
      'reject',
      'hijack-dns',
      'sniff',
      'resolve',
    ]) {
      expect(
        find.widgetWithText(ChoiceChip, action),
        findsOneWidget,
        reason: '缺少动作 $action',
      );
    }
    expect(find.widgetWithText(ChoiceChip, '代理'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, '阻断'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('混合模式下 DNS / 路由规则仍展示但不可编辑', (tester) async {
    final controller = _unsupportedController;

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
        home: Scaffold(body: RoutingScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('DNS 规则').first);
    await tester.pumpAndSettle();

    // 规则照常渲染（能看到配置里有什么），但工具栏与卡片操作全部禁用。
    // 注意 FilledButton.icon / OutlinedButton.icon 返回的是私有子类，
    // find.byType 匹配不到，这里按 is 判断。
    expect(find.textContaining('共 '), findsWidgets);
    final addButton = tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text('新增 DNS 规则'),
        matching: find.byWidgetPredicate(
          (w) => w is ButtonStyleButton,
        ),
      ),
    );
    expect(addButton.onPressed, isNull);
    final restore = tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text('恢复默认'),
        matching: find.byWidgetPredicate(
          (w) => w is ButtonStyleButton,
        ),
      ),
    );
    expect(restore.onPressed, isNull);
    for (final sw in tester.widgetList<Switch>(find.byType(Switch))) {
      expect(sw.onChanged, isNull);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('360×800 混合模式路由页不溢出', (tester) async {
    final controller = _unsupportedController;

    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(body: RoutingScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    for (final tab in const ['DNS 规则', '路由策略', '路由规则']) {
      // 360 宽时页签条要横向滚动，直接点会落在屏幕外。
      await tester.ensureVisible(find.text(tab).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(tab).first, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('DNS / 路由规则卡片直接展示 sing-box 字段，无虚拟规则名称',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final controller = AppController(
      storage: StorageService(overrideBaseDir: '/tmp/merdian-routing-smoke'),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(body: RoutingScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    // Tab 2: DNS 规则
    await tester.tap(find.text('DNS 规则').first);
    await tester.pumpAndSettle();
    expect(find.text('未命名 DNS 规则'), findsNothing);
    expect(find.text('国内域名直连解析'), findsNothing);
    expect(find.text('#1'), findsOneWidget);
    expect(find.text('route (dns-direct)'), findsOneWidget);
    expect(find.text('clash_mode global'), findsOneWidget);
    expect(find.text('route (dns-remote)'), findsOneWidget);

    // Tab 4: 路由规则
    await tester.tap(find.text('路由规则').first);
    await tester.pumpAndSettle();
    expect(find.text('未命名路由规则'), findsNothing);
    expect(find.text('国内域名直连'), findsNothing);
    expect(find.text('#1'), findsOneWidget);
    expect(find.text('route (direct)'), findsOneWidget);
    expect(find.textContaining('domain_suffix .cn'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('360×800 默认规则卡片在 DNS / 路由规则页不溢出', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final controller = AppController(
      storage: StorageService(overrideBaseDir: '/tmp/merdian-routing-smoke'),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(body: RoutingScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    for (final tab in const ['DNS 规则', '路由规则']) {
      await tester.ensureVisible(find.text(tab).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(tab).first, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('#1'), findsOneWidget);
      expect(find.text('未命名 DNS 规则'), findsNothing);
      expect(find.text('未命名路由规则'), findsNothing);
      expect(tester.takeException(), isNull);
    }

    // 第五个页签在窄屏下同样不溢出。
    await tester.ensureVisible(find.text('规则集').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('规则集').first, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('规则集状态'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
