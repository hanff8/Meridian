import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/app_preferences.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/dashboard_screen.dart';
import 'package:meridian/ui/screens/nodes_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/region_flag_badge.dart';
import 'package:meridian/ui/widgets/strategy_group_avatar.dart';

Future<AppController> _initGroupController(
  String dirPath, {
  required ProfileEntry profile,
}) async {
  final storage = StorageService(overrideBaseDir: dirPath);
  await storage.saveSettings(
    const AppSettings(enginePreference: EngineDriverPreference.externalProcess),
  );
  await storage.saveProfiles([profile]);
  await storage.saveActiveProfileId(profile.id);

  final controller = AppController(
    storage: StorageService(overrideBaseDir: dirPath),
  );
  await controller.initialize();
  return controller;
}

ProfileEntry _multiGroupProfile() => ProfileEntry(
  id: 'multi-groups',
  name: 'multi-groups',
  kind: ProfileKind.localConfig,
  updatedAt: DateTime(2026, 12, 26),
  rawSingBoxJson: jsonEncode({
    'outbounds': [
      {
        'type': 'selector',
        'tag': 'connect',
        'outbounds': ['🇯🇵 日本', '🇭🇰 香港', 'direct'],
        'default': '🇯🇵 日本',
      },
      {
        'type': 'urltest',
        'tag': '🇯🇵 日本',
        'outbounds': ['jp-1'],
      },
      {
        'type': 'urltest',
        'tag': '🇭🇰 香港',
        'outbounds': ['hk-1'],
      },
      {
        'type': 'urltest',
        'tag': 'auto',
        'outbounds': ['jp-1', 'hk-1'],
      },
      {'type': 'direct', 'tag': 'direct'},
      {'type': 'vless', 'tag': 'jp-1', 'server': 'jp.example.net'},
      {'type': 'trojan', 'tag': 'hk-1', 'server': 'hk.example.net'},
    ],
  }),
);

void main() {
  group('applyStrategyGroupOrder', () {
    const groups = <ProxyGroup>[
      ProxyGroup(name: 'connect', type: 'Selector', now: 'auto', all: ['auto']),
      ProxyGroup(name: 'auto', type: 'URLTest', now: 'jp-1', all: ['jp-1']),
      ProxyGroup(name: '🇭🇰 香港', type: 'URLTest', now: 'hk-1', all: ['hk-1']),
      ProxyGroup(name: '🇯🇵 日本', type: 'URLTest', now: 'jp-1', all: ['jp-1']),
    ];

    test('空顺序时返回原始顺序', () {
      final result = applyStrategyGroupOrder(groups, const []);
      expect(result.map((g) => g.name).toList(), [
        'connect',
        'auto',
        '🇭🇰 香港',
        '🇯🇵 日本',
      ]);
    });

    test('部分自定义顺序置前，其余保留相对顺序，忽略不存在与重复 tag', () {
      final result = applyStrategyGroupOrder(groups, const [
        ' 🇯🇵 日本 ',
        'non-existent',
        '',
        'auto',
        '🇯🇵 日本',
      ]);
      expect(result.map((g) => g.name).toList(), [
        '🇯🇵 日本',
        'auto',
        'connect',
        '🇭🇰 香港',
      ]);
    });
  });

  group('AppPreferences.strategyGroupOrder 序列化', () {
    test('为空时 toJson 省略，非空时完整往返并清洗非法项', () {
      const empty = AppPreferences();
      expect(empty.toJson().containsKey('strategyGroupOrder'), isFalse);

      final custom = empty.copyWith(
        strategyGroupOrder: const ['🇯🇵 日本', 'connect'],
      );
      final encoded = custom.toJson();
      expect(encoded['strategyGroupOrder'], ['🇯🇵 日本', 'connect']);
      expect(
        AppPreferences.fromJson(encoded).strategyGroupOrder,
        ['🇯🇵 日本', 'connect'],
      );

      final sanitized = AppPreferences.fromJson({
        'strategyGroupOrder': ['  auto ', '', 'connect', 'auto', null, '🇭🇰 香港'],
      });
      expect(sanitized.strategyGroupOrder, ['auto', 'connect', '🇭🇰 香港']);

      final invalid = AppPreferences.fromJson({'strategyGroupOrder': 'oops'});
      expect(invalid.strategyGroupOrder, isEmpty);
    });
  });

  group('AppController 策略组顺序持久化', () {
    late Directory tempDir;
    late AppController controller;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('meridian_group_order_');
      controller = await _initGroupController(
        tempDir.path,
        profile: _multiGroupProfile(),
      );
    });

    tearDown(() {
      controller.dispose();
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('setStrategyGroupOrder / updateSettings / reload / reset 完整链路', () async {
      expect(controller.strategyGroupOrder, isEmpty);
      expect(controller.displayGroups.map((g) => g.name).toList(), [
        'connect',
        '🇯🇵 日本',
        '🇭🇰 香港',
        'auto',
      ]);
      expect(controller.findDisplayGroupByTag('🇯🇵 日本')?.type, 'URLTest');
      expect(controller.findDisplayGroupByTag('missing'), isNull);

      await controller.setStrategyGroupOrder(const [
        ' auto ',
        '',
        '🇭🇰 香港',
        'auto',
      ]);
      expect(controller.strategyGroupOrder, ['auto', '🇭🇰 香港']);
      expect(controller.displayGroups.map((g) => g.name).toList(), [
        'auto',
        '🇭🇰 香港',
        'connect',
        '🇯🇵 日本',
      ]);

      await controller.updateSettings(
        controller.settings.copyWith(darkMode: true),
      );
      expect(controller.strategyGroupOrder, ['auto', '🇭🇰 香港']);

      final reloaded = AppController(
        storage: StorageService(overrideBaseDir: tempDir.path),
      );
      addTearDown(reloaded.dispose);
      await reloaded.initialize();
      expect(reloaded.strategyGroupOrder, ['auto', '🇭🇰 香港']);
      expect(reloaded.displayGroups.map((g) => g.name).toList(), [
        'auto',
        '🇭🇰 香港',
        'connect',
        '🇯🇵 日本',
      ]);

      await reloaded.resetStrategyGroupOrder();
      expect(reloaded.strategyGroupOrder, isEmpty);
      expect(reloaded.displayGroups.map((g) => g.name).toList(), [
        'connect',
        '🇯🇵 日本',
        '🇭🇰 香港',
        'auto',
      ]);
    });
  });

  group('NodesScreen 排序模式', () {
    late Directory tempDir;
    late AppController controller;

    setUpAll(() async {
      tempDir = Directory.systemTemp.createTempSync('meridian_nodes_reorder_');
      controller = await _initGroupController(
        tempDir.path,
        profile: _multiGroupProfile(),
      );
    });

    tearDownAll(() {
      controller.dispose();
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<void> pumpNodes(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: controller,
              builder: (context, _) => NodesScreen(controller: controller),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('常态隐藏调整顺序按钮，长按卡片头部进入排序模式并支持上移/下移、拖拽重排与恢复默认', (tester) async {
      await tester.runAsync(() => controller.resetStrategyGroupOrder());
      await tester.runAsync(() => controller.setGridView('nodes', false));
      await pumpNodes(tester, const Size(1280, 900));

      // 常态不渲染「调整顺序」按钮
      expect(find.text('调整顺序'), findsNothing);
      expect(find.byKey(const ValueKey('nodes-reorder-toggle')), findsNothing);
      expect(find.byKey(const ValueKey('nodes-reorder-done')), findsNothing);
      expect(find.byKey(const ValueKey('nodes-reorder-reset')), findsNothing);

      // 长按策略组卡片头部进入排序模式
      await tester.longPress(find.byKey(const ValueKey('group-header-connect')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nodes-reorder-done')), findsOneWidget);
      expect(find.text('完成排序'), findsOneWidget);
      expect(find.byType(ReorderableListView), findsOneWidget);
      expect(
        find.byType(ReorderableDelayedDragStartListener),
        findsWidgets,
      );

      // 将「auto」上移一位（从 index 3 到 2）
      await tester.tap(find.byKey(const ValueKey('move-group-up-auto')));
      await tester.pumpAndSettle();
      expect(controller.displayGroups.map((g) => g.name).toList(), [
        'connect',
        '🇯🇵 日本',
        'auto',
        '🇭🇰 香港',
      ]);
      expect(
        find.byKey(const ValueKey('nodes-reorder-reset')),
        findsOneWidget,
      );

      // 将「connect」下移一位（从 index 0 到 1）
      await tester.tap(find.byKey(const ValueKey('move-group-down-connect')));
      await tester.pumpAndSettle();
      expect(controller.displayGroups.map((g) => g.name).toList(), [
        '🇯🇵 日本',
        'connect',
        'auto',
        '🇭🇰 香港',
      ]);

      // 拖拽重排：通过 ReorderableListView.onReorder 验证拖拽回调
      final reorderable = tester.widget<ReorderableListView>(
        find.byType(ReorderableListView),
      );
      reorderable.onReorder(3, 0);
      await tester.pumpAndSettle();
      expect(controller.displayGroups.map((g) => g.name).toList(), [
        '🇭🇰 香港',
        '🇯🇵 日本',
        'connect',
        'auto',
      ]);

      // 恢复默认
      await tester.tap(find.byKey(const ValueKey('nodes-reorder-reset')));
      await tester.pumpAndSettle();
      expect(controller.strategyGroupOrder, isEmpty);
      expect(controller.displayGroups.map((g) => g.name).toList(), [
        'connect',
        '🇯🇵 日本',
        '🇭🇰 香港',
        'auto',
      ]);
      expect(
        find.byKey(const ValueKey('nodes-reorder-reset')),
        findsNothing,
      );

      // 退出排序模式
      await tester.tap(find.byKey(const ValueKey('nodes-reorder-done')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nodes-reorder-done')), findsNothing);
      expect(find.text('调整顺序'), findsNothing);
      expect(find.byType(ReorderableListView), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('网格模式下长按策略组卡片头部同样进入排序模式', (tester) async {
      await tester.runAsync(() => controller.setGridView('nodes', true));
      await pumpNodes(tester, const Size(1280, 900));

      expect(find.text('调整顺序'), findsNothing);
      await tester.longPress(find.byKey(const ValueKey('group-header-connect')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nodes-reorder-done')), findsOneWidget);
      expect(find.byType(ReorderableListView), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('nodes-reorder-done')));
      await tester.pumpAndSettle();
      await tester.runAsync(() => controller.setGridView('nodes', false));
    });

    testWidgets('360×800 窄屏排序模式零溢出', (tester) async {
      await pumpNodes(tester, const Size(360, 800));
      expect(find.text('调整顺序'), findsNothing);
      await tester.longPress(find.byKey(const ValueKey('group-header-connect')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nodes-reorder-done')), findsOneWidget);
      expect(find.byType(ReorderableListView), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('DashboardScreen 当前出口图标继承', () {
    late Directory tempDir;
    late AppController controller;

    setUpAll(() async {
      tempDir = Directory.systemTemp.createTempSync('meridian_dash_icon_');
      controller = await _initGroupController(
        tempDir.path,
        profile: _multiGroupProfile(),
      );
    });

    tearDownAll(() {
      controller.dispose();
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<void> pumpDashboard(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: controller,
              builder: (context, _) => DashboardScreen(
                controller: controller,
                onOpenNodes: () {},
                onOpenProfiles: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('🇯🇵 日本 默认展示矢量国旗，设置自定义图标后优先显示自定义图标', (tester) async {
      expect(controller.currentPrimaryOutboundTag, '🇯🇵 日本');
      await pumpDashboard(tester);

      final avatarFinder = find.byType(StrategyGroupAvatar);
      expect(avatarFinder, findsOneWidget);
      expect(
        find.descendant(
          of: avatarFinder,
          matching: find.byType(RegionFlagBadge),
        ),
        findsOneWidget,
      );
      final flag = tester.widget<RegionFlagBadge>(
        find.descendant(
          of: avatarFinder,
          matching: find.byType(RegionFlagBadge),
        ),
      );
      expect(flag.regionCode, 'jp');
      expect(find.text('🇯🇵 日本'), findsWidgets);

      await tester.runAsync(
        () => controller.setStrategyGroupIcon('🇯🇵 日本', 'flight'),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: avatarFinder,
          matching: find.byType(RegionFlagBadge),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: avatarFinder,
          matching: find.byIcon(Icons.flight_takeoff_rounded),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
