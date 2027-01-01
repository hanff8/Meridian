import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/models/strategy_group_config.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/nodes_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/strategy_group_editor_dialog.dart';

/// 自定义策略组编辑器（F1）的 Widget 回归。
///
/// 覆盖：新增 selector / urltest 的成员候选差异、编辑、删除（含引用提示）、
/// 重名与成环校验、360×800 窄屏零溢出。
///
/// 与 nodes_screen_layout_test 一样注入临时目录 + 外部进程引擎，不触碰真实内核。

const _settings = AppSettings(
  enginePreference: EngineDriverPreference.externalProcess,
);

ProfileEntry _profile() {
  const nodeA = ProxyNode(
    tag: 'a',
    protocol: 'vless',
    server: 'a.example.net',
    serverPort: 443,
    outboundConfig: {
      'type': 'vless',
      'tag': 'a',
      'server': 'a.example.net',
      'server_port': 443,
      'uuid': '11111111-1111-1111-1111-111111111111',
    },
  );
  const nodeB = ProxyNode(
    tag: 'b',
    protocol: 'trojan',
    server: 'b.example.net',
    serverPort: 443,
    outboundConfig: {
      'type': 'trojan',
      'tag': 'b',
      'server': 'b.example.net',
      'server_port': 443,
      'password': 'pw',
    },
  );
  return ProfileEntry(
    id: 'nodes',
    name: 'nodes',
    kind: ProfileKind.localConfig,
    updatedAt: DateTime(2026, 12, 5),
    nodes: const [nodeA, nodeB],
  );
}

void main() {
  late AppController controller;
  late Directory dir;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('merdian_sg_editor_');
    final storage = StorageService(overrideBaseDir: dir.path);
    await storage.saveSettings(_settings);
    await storage.saveProfiles([_profile()]);
    await storage.saveActiveProfileId('nodes');
    controller = AppController(
      storage: StorageService(overrideBaseDir: dir.path),
    );
    await controller.initialize();
  });

  tearDown(() {
    controller.dispose();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> pumpHost(
    WidgetTester tester, {
    Size size = const Size(1000, 900),
    CustomStrategyGroup? initial,
  }) async {
    tester.view.physicalSize = size;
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
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                key: const ValueKey('open-editor'),
                onPressed: () => showDialog<bool>(
                  context: context,
                  builder: (_) => StrategyGroupEditorDialog(
                    controller: controller,
                    initial: initial,
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-editor')));
    await tester.pumpAndSettle();
  }

  /// 保存 / 删除会走真实文件 IO，fake-async 不会推进，必须 runAsync。
  ///
  /// 保存期间按钮里有持续旋转的进度圈，不能在中途调用 pumpAndSettle
  /// （会一直推进 fake 时钟直到超时）；这里用有界 pump 轮询条件，成功后再
  /// 收尾一次 pumpAndSettle。
  Future<void> settleIo(WidgetTester tester, {bool Function()? until}) async {
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pump();
      // 编辑器在保存成功前一直显示进度圈；只有对话框真正关闭后才能安全
      // pumpAndSettle，否则会推进 fake 时钟直到超时。
      final editorOpen = find
          .byType(StrategyGroupEditorDialog)
          .evaluate()
          .isNotEmpty;
      final ready = !editorOpen && (until?.call() ?? true);
      if (ready) {
        await tester.pumpAndSettle();
        return;
      }
    }
  }

  CustomStrategyGroup? byTag(String tag) {
    for (final group in controller.customStrategyGroups) {
      if (group.tag == tag) return group;
    }
    return null;
  }

  testWidgets('新增 selector：可选真实节点、已有组与 direct', (tester) async {
    await pumpHost(tester);

    expect(find.text('新增策略组'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('strategy-group-tag')),
      'hk-selector',
    );
    await tester.pump();

    // selector 候选：节点 a/b、已有组 proxy、direct。
    expect(
      find.byKey(const ValueKey('strategy-group-member-a')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('strategy-group-member-b')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('strategy-group-member-proxy')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('strategy-group-member-direct')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('strategy-group-member-a')));
    await tester.tap(
      find.byKey(const ValueKey('strategy-group-member-direct')),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('strategy-group-save')));
    await settleIo(tester, until: () => byTag('hk-selector') != null);

    final group = byTag('hk-selector');
    expect(group, isNotNull);
    expect(group!.type, StrategyGroupType.selector);
    expect(group.members, containsAll(<String>['a', 'direct']));
    expect(tester.takeException(), isNull);
  });

  testWidgets('新增 urltest：候选只剩真实节点，不能选组或 direct', (tester) async {
    await pumpHost(tester);

    await tester.enterText(
      find.byKey(const ValueKey('strategy-group-tag')),
      'hk-urltest',
    );
    await tester.tap(find.byKey(const ValueKey('strategy-group-type-urltest')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('strategy-group-member-a')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('strategy-group-member-b')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('strategy-group-member-proxy')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('strategy-group-member-direct')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('strategy-group-member-a')));
    await tester.tap(find.byKey(const ValueKey('strategy-group-member-b')));
    await tester.enterText(
      find.byKey(const ValueKey('strategy-group-url')),
      'https://www.gstatic.com/generate_204',
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('strategy-group-save')));
    await settleIo(tester, until: () => byTag('hk-urltest') != null);

    final group = byTag('hk-urltest');
    expect(group, isNotNull);
    expect(group!.type, StrategyGroupType.urltest);
    expect(group.members, containsAll(<String>['a', 'b']));
    expect(group.url, 'https://www.gstatic.com/generate_204');
    expect(tester.takeException(), isNull);
  });

  testWidgets('自定义组卡片展示徽章，可编辑与删除', (tester) async {
    final saved = await tester.runAsync(
      () => controller.saveCustomStrategyGroup(
        const CustomStrategyGroup(id: 'cg-hk', tag: '自定义香港', members: ['a']),
      ),
    );
    final created = saved!;
    expect(created.ok, isTrue, reason: created.error);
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
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => NodesScreen(controller: controller),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('custom-badge-自定义香港')), findsOneWidget);
    expect(find.byKey(const ValueKey('edit-group-自定义香港')), findsOneWidget);
    expect(find.byKey(const ValueKey('delete-group-自定义香港')), findsOneWidget);

    // 编辑：加入节点 b。
    await tester.tap(find.byKey(const ValueKey('edit-group-自定义香港')));
    await tester.pumpAndSettle();
    expect(find.text('编辑策略组'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('strategy-group-member-b')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('strategy-group-save')));
    await settleIo(
      tester,
      until: () => byTag('自定义香港')?.members.contains('b') ?? false,
    );

    expect(byTag('自定义香港')!.members, containsAll(<String>['a', 'b']));

    // 删除：有路由 / 组引用时先弹确认。
    await tester.tap(find.byKey(const ValueKey('delete-group-自定义香港')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('delete-strategy-group-confirm')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('delete-strategy-group-confirm')),
    );
    await settleIo(tester, until: () => byTag('自定义香港') == null);

    expect(byTag('自定义香港'), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('重名与成环由 validateCustomStrategyGroup 拦截', (tester) async {
    // 重名：先建一个同名组。真实落盘 IO 必须放在 runAsync 里。
    final dup = await tester.runAsync(
      () => controller.saveCustomStrategyGroup(
        const CustomStrategyGroup(id: 'cg-dup', tag: 'dup', members: ['a']),
      ),
    );
    final dupResult = dup!;
    expect(dupResult.ok, isTrue, reason: dupResult.error);

    await pumpHost(tester);
    await tester.enterText(
      find.byKey(const ValueKey('strategy-group-tag')),
      'dup',
    );
    await tester.tap(find.byKey(const ValueKey('strategy-group-member-a')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('strategy-group-save')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('strategy-group-errors')), findsOneWidget);
    expect(
      controller.customStrategyGroups.where((g) => g.tag == 'dup').length,
      1,
    );

    // 关掉重名对话框，再开编辑对话框。
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    // 成环：B 引用 A，再把 A 编辑成引用 B，形成 A→B→A。
    final savedA = await tester.runAsync(
      () => controller.saveCustomStrategyGroup(
        const CustomStrategyGroup(id: 'cg-a', tag: 'A', members: ['direct']),
      ),
    );
    final resultA = savedA!;
    expect(resultA.ok, isTrue, reason: resultA.error);
    final savedB = await tester.runAsync(
      () => controller.saveCustomStrategyGroup(
        const CustomStrategyGroup(id: 'cg-b', tag: 'B', members: ['A']),
      ),
    );
    final resultB = savedB!;
    expect(resultB.ok, isTrue, reason: resultB.error);

    final groupA = byTag('A')!;
    await pumpHost(tester, initial: groupA);
    // 编辑 A：把 B 加入成员。
    await tester.tap(find.byKey(const ValueKey('strategy-group-member-B')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('strategy-group-save')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('strategy-group-errors')), findsOneWidget);
    expect(byTag('A')!.members, isNot(contains('B')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('360×800 策略组编辑器不溢出', (tester) async {
    await pumpHost(tester, size: const Size(360, 800));

    expect(find.text('新增策略组'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('strategy-group-type-urltest')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('360×800 策略组页含自定义组卡片不溢出', (tester) async {
    final saved = await tester.runAsync(
      () => controller.saveCustomStrategyGroup(
        const CustomStrategyGroup(
          id: 'cg-mobile',
          tag: '移动自定义',
          members: ['a'],
        ),
      ),
    );
    final created = saved!;
    expect(created.ok, isTrue, reason: created.error);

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
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => NodesScreen(controller: controller),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final badgeFinder = find.byKey(const ValueKey('custom-badge-移动自定义'));
    final listScrollable = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      badgeFinder,
      200,
      scrollable: listScrollable,
    );
    await tester.pumpAndSettle();
    expect(badgeFinder, findsOneWidget);
    // 窄卡片把编辑 / 删除收进菜单，避免挤占标题列。
    final menuButton = find.byKey(const ValueKey('custom-group-menu-移动自定义'));
    await tester.ensureVisible(menuButton);
    await tester.pumpAndSettle();
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edit-group-移动自定义')), findsOneWidget);
    expect(find.byKey(const ValueKey('delete-group-移动自定义')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击策略组卡片图标可弹出图标选择器并保存图标', (tester) async {
    tester.view.physicalSize = const Size(1000, 800);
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
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => NodesScreen(controller: controller),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final firstGroup = controller.displayGroups.first.name;
    final iconButton = find.byKey(ValueKey('group-icon-$firstGroup'));
    expect(iconButton, findsOneWidget);

    await tester.tap(iconButton);
    await tester.pumpAndSettle();
    expect(find.text('设置策略组图标 · $firstGroup'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('icon-option-movie')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
    });
    expect(controller.strategyGroupIconKey(firstGroup), 'movie');
    expect(tester.takeException(), isNull);
  });
}
