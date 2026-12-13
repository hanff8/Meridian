import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/nodes_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

/// 「策略组」页卡片布局测试。
///
/// 与 strategy_groups_test 一样构造一个不碰真实内核的 AppController：
/// 注入临时目录 + 外部进程引擎，未连接时 `displayGroups` 从当前生效配置
/// 推导 selector / urltest。

Future<AppController> _initController(String name, {ProfileEntry? profile}) async {
  final dir = Directory.systemTemp.createTempSync('merdian_nodes_layout_$name');
  final storage = StorageService(overrideBaseDir: dir.path);
  await storage.saveSettings(
    const AppSettings(enginePreference: EngineDriverPreference.externalProcess),
  );
  await storage.saveProfiles([profile ?? _rawProfile()]);
  await storage.saveActiveProfileId(profile?.id ?? 'raw-groups');

  final controller = AppController(
    storage: StorageService(overrideBaseDir: dir.path),
  );
  await controller.initialize();
  addTearDown(() {
    controller.dispose();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  return controller;
}

/// selector `proxy`（成员 a/b/direct）+ urltest `auto`（成员 a/b）。
/// 节点元数据同时挂在 profile.nodes 上，让成员小块能显示协议与服务器。
ProfileEntry _rawProfile() {
  const nodeA = ProxyNode(
    tag: 'a',
    protocol: 'vless',
    server: 'a.example.net',
    serverPort: 443,
  );
  const nodeB = ProxyNode(
    tag: 'b',
    protocol: 'trojan',
    server: 'b.example.net',
    serverPort: 443,
  );
  return ProfileEntry(
    id: 'raw-groups',
    name: 'raw-groups',
    kind: ProfileKind.localConfig,
    updatedAt: DateTime(2026, 12, 5),
    rawSingBoxJson: jsonEncode({
      'outbounds': [
        {
          'type': 'selector',
          'tag': 'proxy',
          'outbounds': ['a', 'b', 'direct'],
          'default': 'a',
        },
        {
          'type': 'urltest',
          'tag': 'auto',
          'outbounds': ['a', 'b'],
        },
        {'type': 'direct', 'tag': 'direct'},
        {'type': 'vless', 'tag': 'a', 'server': 'a.example.net'},
        {'type': 'trojan', 'tag': 'b', 'server': 'b.example.net'},
      ],
    }),
    nodes: const [nodeA, nodeB],
  );
}

/// 分组模板 raw 配置：final → connect/auto/region-*；connect 是主出站组，
/// 没有 proxy。默认展开应落在 connect 上。
ProfileEntry _connectProfile() {
  return ProfileEntry(
    id: 'connect-groups',
    name: 'connect-groups',
    kind: ProfileKind.localConfig,
    updatedAt: DateTime(2026, 12, 5),
    rawSingBoxJson: jsonEncode({
      'outbounds': [
        {
          'type': 'selector',
          'tag': 'final',
          'outbounds': ['connect', 'auto', 'region-hk', 'direct'],
          'default': 'connect',
        },
        {
          'type': 'selector',
          'tag': 'connect',
          'outbounds': ['auto', 'region-hk', 'direct'],
          'default': 'auto',
        },
        {
          'type': 'urltest',
          'tag': 'auto',
          'outbounds': ['a', 'b'],
        },
        {
          'type': 'urltest',
          'tag': 'region-hk',
          'outbounds': ['a', 'b'],
        },
        {'type': 'direct', 'tag': 'direct'},
        {'type': 'vless', 'tag': 'a', 'server': 'a.example.net'},
        {'type': 'trojan', 'tag': 'b', 'server': 'b.example.net'},
      ],
    }),
  );
}

Future<void> _pumpScreen(WidgetTester tester, AppController controller) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: MeridianTheme.build(dark: false),
      // main.dart 用 ListenableBuilder 包住整个 shell；这里同样跟随
      // controller 通知重建，才能验证点击成员后的选中态刷新。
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

void main() {
  late AppController layoutController;
  late AppController selectController;
  late AppController urlTestController;
  late AppController connectController;

  setUpAll(() async {
    layoutController = await _initController('layout');
    selectController = await _initController('select');
    urlTestController = await _initController('urltest');
    connectController = await _initController(
      'connect',
      profile: _connectProfile(),
    );
  });

  testWidgets('组列表含 connect 时默认展开 connect 而非第一组 final', (tester) async {
    await _pumpScreen(tester, connectController);

    expect(find.byKey(const ValueKey('group-card-connect')), findsOneWidget);
    expect(find.byKey(const ValueKey('group-card-final')), findsOneWidget);

    // connect 的 now 来自 default: auto。
    final now = tester.widget<Text>(
      find.byKey(const ValueKey('group-now-connect')),
    );
    expect(now.data, 'auto');

    // connect 展开：成员 auto/region-hk/direct 可见。
    expect(find.byKey(const ValueKey('member-connect-auto')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('member-connect-region-hk')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('member-connect-direct')),
      findsOneWidget,
    );
    // final 与 auto 未展开。
    expect(find.byKey(const ValueKey('member-final-connect')), findsNothing);
    expect(find.byKey(const ValueKey('member-auto-a')), findsNothing);

    expect(tester.takeException(), isNull);
  });

  testWidgets('渲染组名与类型，默认展开 proxy', (tester) async {
    await _pumpScreen(tester, layoutController);

    // 两张组卡片：proxy(Selector) 与 auto(URLTest)。
    expect(find.text('proxy'), findsOneWidget);
    expect(find.text('auto'), findsOneWidget);
    expect(find.text('Selector'), findsOneWidget);
    expect(find.text('URLTest'), findsOneWidget);

    // 默认只展开 proxy：成员 a/b/direct 可见，auto 的成员不可见。
    expect(find.byKey(const ValueKey('member-proxy-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('member-proxy-b')), findsOneWidget);
    expect(find.byKey(const ValueKey('member-proxy-direct')), findsOneWidget);
    expect(find.byKey(const ValueKey('member-auto-a')), findsNothing);
    expect(find.byKey(const ValueKey('member-auto-b')), findsNothing);

    expect(tester.takeException(), isNull);
  });

  testWidgets('点击成员触发 selectOutbound，选中态跟随 controller', (tester) async {
    await _pumpScreen(tester, selectController);

    final before = tester.widget<Text>(
      find.byKey(const ValueKey('group-now-proxy')),
    );
    expect(before.data, 'a');

    await tester.tap(find.byKey(const ValueKey('member-proxy-b')));
    await tester.pump();

    // 点击已同步更新 controller 内的 profile；selectOutbound 末尾的落盘与
    // notifyListeners 是真实 IO，fake-async 不会推进，所以这里用 controller
    // 状态断言点击已生效，再重新挂载页面验证 UI 读取的是最新状态。
    expect(selectController.activeProfile?.selectedOutboundTag, 'b');

    await _pumpScreen(tester, selectController);

    final proxy = selectController.displayGroups.firstWhere(
      (g) => g.name == 'proxy',
    );
    expect(proxy.now, 'b');
    expect(selectController.activeProfile?.selectedOutboundTag, 'b');

    final after = tester.widget<Text>(
      find.byKey(const ValueKey('group-now-proxy')),
    );
    expect(after.data, 'b');
    expect(tester.takeException(), isNull);
  });

  testWidgets('URLTest 组成员只读，点击不会切换出站', (tester) async {
    await _pumpScreen(tester, urlTestController);

    // 先展开 auto，再点它的成员。
    await tester.tap(find.byKey(const ValueKey('group-header-auto')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('member-auto-a')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('member-auto-a')));
    await tester.pumpAndSettle();

    final auto = urlTestController.displayGroups.firstWhere(
      (g) => g.name == 'auto',
    );
    expect(auto.now, 'a');
    expect(urlTestController.activeProfile?.selectedOutboundTag, '');
    expect(tester.takeException(), isNull);
  });

  testWidgets('每个策略组卡片头部都展示延迟测试按钮且递归解析嵌套子组目标', (tester) async {
    await _pumpScreen(tester, connectController);

    // 折叠态与展开态卡片头部均有延迟测试按钮
    expect(find.byKey(const ValueKey('test-group-connect')), findsOneWidget);
    expect(find.byKey(const ValueKey('test-group-final')), findsOneWidget);
    expect(find.byKey(const ValueKey('test-group-auto')), findsOneWidget);

    // final 仅包含子组 connect / direct，递归展开后仍能拿到真实节点 a / b
    final finalGroup = connectController.displayGroups.firstWhere(
      (g) => g.name == 'final',
    );
    expect(
      connectController.resolveTestableTagsForGroup(finalGroup),
      containsAll(['a', 'b']),
    );
    expect(tester.takeException(), isNull);
  });
}
