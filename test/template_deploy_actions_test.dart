import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/config_generator_recipe.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/template_deploy_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/json_code_viewer.dart';

import 'support/fake_engine.dart';

class _VersionedEngine extends FakeEngine {
  String version = '1.14.6';
  String? checked;
  @override
  Future<String> getCoreVersion() async => version;

  @override
  Future<void> checkConfig(String configJson, {required String workDir}) async {
    checked = configJson;
  }
}

ProfileEntry _profile() => ProfileEntry(
  id: 'p',
  name: 'demo',
  kind: ProfileKind.subscription,
  updatedAt: DateTime(2026, 1, 1),
  nodes: const [
    ProxyNode(
      tag: '香港 IEPL 01',
      protocol: 'vless',
      server: 'hk1.example.net',
      serverPort: 443,
      outboundConfig: {
        'type': 'vless',
        'tag': '香港 IEPL 01',
        'server': 'hk1.example.net',
        'server_port': 443,
        'uuid': '11111111-1111-1111-1111-111111111111',
      },
    ),
    ProxyNode(
      tag: '日本 东京 01',
      protocol: 'trojan',
      server: 'jp1.example.net',
      serverPort: 443,
      outboundConfig: {
        'type': 'trojan',
        'tag': '日本 东京 01',
        'server': 'jp1.example.net',
        'server_port': 443,
        'password': 'p',
      },
    ),
  ],
);

ProfileEntry _otherProfile() => ProfileEntry(
  id: 'p2',
  name: '备用订阅',
  kind: ProfileKind.subscription,
  updatedAt: DateTime(2026, 1, 1),
  nodes: const [
    ProxyNode(
      tag: '新加坡 01',
      protocol: 'trojan',
      server: 'sg.example.net',
      serverPort: 443,
      outboundConfig: {
        'type': 'trojan',
        'tag': '新加坡 01',
        'server': 'sg.example.net',
        'server_port': 443,
        'password': 'p',
      },
    ),
  ],
);

Future<void> _settle(WidgetTester tester, {int rounds = 10}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pumpPageAtSize(
  WidgetTester tester,
  AppController controller,
  Size size,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: MeridianTheme.build(dark: false),
      home: Scaffold(body: TemplateDeployScreen(controller: controller)),
    ),
  );
  await _settle(tester);
}

Future<void> _pumpPage(WidgetTester tester, AppController controller) =>
    _pumpPageAtSize(tester, controller, const Size(1400, 1200));

String _previewText(WidgetTester tester) {
  return tester
      .widgetList<TextField>(find.byType(TextField))
      .map((field) => field.controller?.text ?? '')
      .firstWhere((text) => text.contains('"outbounds"'), orElse: () => '');
}

void main() {
  late AppController controller;
  late Directory tempDir;

  setUpAll(() async {
    tempDir = Directory(
      '${Directory.systemTemp.path}/merdian_generator_ui_'
      '${DateTime.now().millisecondsSinceEpoch}',
    );
    tempDir.createSync(recursive: true);
    final storage = StorageService(overrideBaseDir: tempDir.path);
    final settings = await storage.loadSettings();
    await storage.saveSettings(
      settings.copyWith(
        enginePreference: EngineDriverPreference.externalProcess,
      ),
    );
    await storage.saveProfiles([_profile(), _otherProfile()]);
    await storage.saveActiveProfileId('p');

    controller = AppController(
      storage: StorageService(overrideBaseDir: tempDir.path),
    );
    await controller.initialize();
  });

  tearDownAll(() async {
    controller.dispose();
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('手机选择白名单与黑名单模式，同时刷新规则顺序可视化、两张规则表与兜底', (tester) async {
    final draft = controller.templateConfig;
    final original = draft.activeRecipe;
    draft.reset();
    draft.activeRecipe = ConfigGeneratorCatalog.tunGrouped;
    addTearDown(() {
      draft.reset();
      draft.activeRecipe = original;
    });
    await _pumpPageAtSize(tester, controller, const Size(360, 800));
    await tester.tap(find.text('路由配置'));
    await tester.pumpAndSettle();
    for (final policy in [
      GeneratorFinalPolicy.direct,
      GeneratorFinalPolicy.proxy,
    ]) {
      final direct = policy == GeneratorFinalPolicy.direct;
      final modeFinder = find.text(direct ? '黑名单模式' : '白名单模式');
      await Scrollable.ensureVisible(
        tester.element(modeFinder),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(modeFinder);
      await tester.pumpAndSettle();
      if (!direct) {
        final proxyChip = find.text(GeneratorFinalPolicy.proxy.label);
        await Scrollable.ensureVisible(
          tester.element(proxyChip),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(proxyChip);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('配置预览'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('规则顺序'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(direct ? '黑名单排序' : '白名单排序'),
        findsOneWidget,
      );
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      final preview = jsonDecode(_previewText(tester));
      expect(preview['dns']['final'], direct ? 'dns-direct' : 'dns-remote');
      expect(preview['route']['final'], direct ? 'direct' : 'connect');
      final routeRules = preview['route']['rules'] as List;
      final routeCn = routeRules.indexWhere(
        (r) => r['domain_suffix']?.contains('.cn') == true,
      );
      final routeApp = routeRules.indexWhere(
        (r) => r['domain_suffix']?.contains('google.com') == true,
      );
      expect(routeCn, greaterThanOrEqualTo(0));
      expect(routeApp, greaterThanOrEqualTo(0));
      expect(routeApp < routeCn, direct);

      final dnsRules = preview['dns']['rules'] as List;
      final dnsCn = dnsRules.indexWhere(
        (r) => r['domain_suffix']?.contains('.cn') == true,
      );
      final dnsApp = dnsRules.indexWhere(
        (r) => r['domain_suffix']?.contains('google.com') == true,
      );
      expect(dnsCn, greaterThanOrEqualTo(0));
      if (direct) {
        // 黑名单模式下，代理域名必须显式排在国内直连 DNS 规则之前
        expect(dnsApp, greaterThanOrEqualTo(0));
        expect(dnsApp < dnsCn, isTrue);
      } else {
        // 白名单模式下 dns.final == dns-remote 已兜底，不再冗余输出代理域名 DNS 规则
        expect(dnsApp, -1);
      }
      await tester.tap(find.text('方案参数'));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面切换白名单与黑名单模式，实时翻转 DNS 与路由规则自上而下顺序', (tester) async {
    final draft = controller.templateConfig;
    final original = draft.activeRecipe;
    draft.reset();
    draft.activeRecipe = ConfigGeneratorCatalog.tunGrouped;
    addTearDown(() {
      draft.reset();
      draft.activeRecipe = original;
    });
    await _pumpPageAtSize(tester, controller, const Size(1400, 1000));

    // 切换到「路由配置」查看模式选项
    await tester.tap(find.text('路由配置'));
    await tester.pumpAndSettle();

    // 初始为白名单模式：普通桌面预览区为宽敞分段标签（>= 760px 才双列并排）。
    final pipeline = find.byKey(const ValueKey('rule-pipeline-view'));
    expect(find.text('dns.rules → dns.final'), findsOneWidget);
    expect(find.textContaining('路由规则 ('), findsOneWidget);

    // 切到「路由规则」查看路由链路并展开应用分流
    await tester.tap(find.textContaining('路由规则 ('));
    await tester.pumpAndSettle();
    expect(find.text('route.rules → route.final'), findsOneWidget);
    final cnRouteWhite = tester.getTopLeft(
      find.descendant(of: pipeline, matching: find.text('国内域名')),
    ).dy;
    final appRouteWhite = tester.getTopLeft(
      find.descendant(of: pipeline, matching: find.textContaining('应用分流（')),
    ).dy;
    expect(cnRouteWhite, lessThan(appRouteWhite));

    // 点击应用分流阶段可展开查看单条应用规则。
    await tester.tap(
      find.descendant(of: pipeline, matching: find.textContaining('应用分流（')).first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('流媒体'), findsWidgets);

    // 切换黑名单模式：路由栏中「应用分流」跃升到「国内域名」上方。
    await tester.tap(find.text('黑名单模式'));
    await tester.pumpAndSettle();
    final cnRouteBlack = tester.getTopLeft(
      find.descendant(of: pipeline, matching: find.text('国内域名')),
    ).dy;
    final appRouteBlack = tester.getTopLeft(
      find.descendant(of: pipeline, matching: find.textContaining('应用分流（')),
    ).dy;
    expect(appRouteBlack, lessThan(cnRouteBlack));
    expect(find.text('→ direct'), findsWidgets);
    // 切回 DNS 规则也验证黑名单下应用分流在最前且存在 dns-direct。
    await tester.tap(find.textContaining('DNS 规则 ('));
    await tester.pumpAndSettle();
    expect(find.text('→ dns-direct'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('高级覆盖预览后合并，切换参数和重新生成保留覆盖', (tester) async {
    final draft = controller.templateConfig;
    final original = draft.activeRecipe;
    draft.reset();
    addTearDown(() {
      draft.reset();
      draft.activeRecipe = original;
    });
    await _pumpPage(tester, controller);
    Future<void> tap(String label) async {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await tap('DNS 与入站');
    expect(find.text('直连 DNS（国内域名）'), findsOneWidget);
    expect(find.text('Mixed 端口'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('切换容差（ms）'),
      250,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey<int>(3)),
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(find.text('切换容差（ms）'), findsOneWidget);
    await tap('高级覆盖');
    await tap('高级 JSON');
    await tester.enterText(
      find.byKey(const ValueKey('document-input')),
      '{"log":{"level":"warn"},"future":[4,1]}',
    );
    await tester.tap(find.text('预览变更'));
    await _settle(tester);
    expect(find.textContaining('log.level'), findsOneWidget);
    expect(jsonDecode(draft.text)['future'], isNull);
    await tap('应用覆盖');
    await tap('重新生成');
    expect(jsonDecode(draft.text)['future'], [4, 1]);
    expect(jsonDecode(draft.text)['log']['level'], 'warn');
    expect(draft.manual, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('手机从原文载入、目标版本变更拒绝应用、迁移、回退', (tester) async {
    final engine = _VersionedEngine();
    final local = AppController(
      storage: StorageService(overrideBaseDir: tempDir.path),
      engineOverride: engine,
    );
    addTearDown(local.dispose);
    await tester.runAsync(local.initialize);
    await _pumpPageAtSize(tester, local, const Size(360, 800));
    Future<void> tap(String label) async {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    const source =
        '{"dns":{"servers":[{"tag":"a","address":"local"}]},"future":[2,1]}\n';
    await tap('载入 JSON');
    await tester.enterText(
      find.byKey(const ValueKey('document-input')),
      source,
    );
    await tap('预览变更');
    await tap('载入草稿');
    expect(local.templateConfig.text, source);
    await tap('检查与迁移');
    await tap('迁移后');
    engine.version = '1.15.0';
    await tap('校验并迁移');
    expect(find.textContaining('目标版本与当前内核不一致'), findsOneWidget);
    expect(local.templateConfig.text, source);
    expect(engine.checked, isNull);
    engine.version = '1.14.6';
    await tester.tap(find.text('校验并迁移'));
    await _settle(tester);
    final migrated = jsonDecode(local.templateConfig.text);
    expect(migrated['dns']['servers'][0]['type'], 'local');
    expect(migrated['future'], [2, 1]);
    expect(engine.checked, local.templateConfig.text);
    expect(engine.startedConfigs, isEmpty);
    await tap('回退原文');
    await tap('确认回退');
    expect(local.templateConfig.text, source);
    expect(tester.takeException(), isNull);
  });

  testWidgets('三段一体化导航展示配置生成器 / 路由草稿编辑 / OpenWrt 部署', (tester) async {
    await _pumpPage(tester, controller);

    expect(find.text('配置生成器'), findsOneWidget);
    expect(find.text('路由草稿编辑'), findsOneWidget);
    expect(find.text('OpenWrt 部署'), findsOneWidget);
    expect(find.text('占位符变量'), findsNothing);

    await tester.tap(find.text('路由草稿编辑'));
    await tester.pumpAndSettle();
    expect(find.textContaining('不直接影响当前运行配置'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('进入页面自动按默认方案生成 sing-box 配置，支持规则顺序、编辑与折叠视图与合并多订阅', (
    tester,
  ) async {
    controller.templateConfig.reset();
    await _pumpPage(tester, controller);

    expect(find.text('规则顺序'), findsOneWidget);
    expect(find.text('dns.rules → dns.final'), findsOneWidget);
    await tester.tap(find.textContaining('路由规则 ('));
    await tester.pumpAndSettle();
    expect(find.text('route.rules → route.final'), findsOneWidget);

    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();

    final initialJson = _previewText(tester);
    expect(initialJson, contains('"🇭🇰 香港"'));
    expect(initialJson, contains('"🇯🇵 日本"'));
    expect(initialJson, contains('"app-streaming"'));
    expect(initialJson, isNot(contains('新加坡 01')));

    // 勾选「合并全部 (2)」后立即纳入备用订阅的节点。
    await tester.tap(find.text('合并全部 (2)'));
    await _settle(tester, rounds: 6);
    final mergedJson = _previewText(tester);
    expect(mergedJson, contains('新加坡 01'));
    expect(mergedJson, contains('"🇸🇬 新加坡"'));

    // 切换折叠视图正常渲染 JsonCodeViewer。
    await tester.tap(find.text('折叠视图'));
    await tester.pumpAndSettle();
    expect(find.byType(JsonCodeViewer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('新增自定义策略组并立即生效于生成配置', (tester) async {
    controller.templateConfig.reset();
    await _pumpPage(tester, controller);
    await tester.tap(find.text('策略组'));
    await tester.pumpAndSettle();

    final addBtn = find.text('新增自定义组');
    await tester.ensureVisible(addBtn);
    await tester.tap(addBtn);
    await tester.pumpAndSettle();

    expect(find.text('新增自定义策略组'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, '策略组名称 (tag)'),
      '香港专线',
    );
    await tester.enterText(
      find.widgetWithText(TextField, '节点包含关键词（逗号分隔，留空匹配全部）'),
      '香港',
    );
    await tester.enterText(
      find.widgetWithText(TextField, '自动分流域名后缀（可选，逗号分隔）'),
      'hk.custom.test',
    );
    await tester.tap(find.text('添加'));
    await _settle(tester, rounds: 6);

    // 白名单模式下切换到「路由规则」查看自定义分流阶段（DNS 由 dns-remote 兜底省略）
    await tester.tap(find.textContaining('路由规则 ('));
    await tester.pumpAndSettle();
    expect(find.text('自定义组 · 香港专线'), findsOneWidget);
    final jsonText = controller.templateConfig.text;
    final decoded = jsonDecode(jsonText) as Map<String, dynamic>;
    final outbounds = (decoded['outbounds'] as List).cast<Map>();
    expect(outbounds.any((o) => o['tag'] == '香港专线'), isTrue);
    final rules = ((decoded['route'] as Map)['rules'] as List).cast<Map>();
    expect(rules.any((r) => r['outbound'] == '香港专线'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('手动草稿受保护，确认重新生成后采用新参数', (tester) async {
    controller.templateConfig.reset();
    await _pumpPage(tester, controller);
    final draft = controller.templateConfig;
    const edited = '{"outbounds":[{"type":"direct","tag":"custom"}]}';
    draft.controller.text = edited;
    await tester.pumpAndSettle();
    await tester.tap(find.text('当前订阅'));
    await tester.pumpAndSettle();
    expect(draft.text, edited);
    await tester.tap(find.text('重新生成'));
    await tester.pumpAndSettle();
    expect(find.text('替换手动编辑的草稿？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(draft.text, edited);
    await tester.tap(find.text('重新生成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新生成').last);
    await tester.pumpAndSettle();
    expect(draft.manual, isFalse);
    expect(draft.nodeCount, 2);
    expect(draft.text, isNot(contains('新加坡 01')));
  });

  testWidgets('重置内置方案需确认，恢复默认参数后刷新预览并保存', (tester) async {
    final draft = controller.templateConfig;
    draft.reset();
    const original = ConfigGeneratorCatalog.tunGrouped;
    final modified = original.copyWith(
      includeKeywords: const ['香港'],
      mixedPort: 9999,
    );
    await tester.runAsync(
      () => draft.saveRecipes(controller.storage, [
        for (final recipe in ConfigGeneratorCatalog.builtIns)
          if (recipe.id == modified.id) modified else recipe,
      ]),
    );
    draft.activeRecipe = modified;
    await _pumpPage(tester, controller);
    expect(draft.nodeCount, 1);
    await tester.tap(find.text('重置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(draft.activeRecipe, same(modified));
    expect(draft.nodeCount, 1);
    await tester.tap(find.text('重置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认重置'));
    await _settle(tester);
    expect(draft.activeRecipe!.toJson(), original.toJson());
    expect(draft.nodeCount, 2);
    final recipes = await tester.runAsync(
      controller.storage.loadGeneratorRecipes,
    );
    expect(
      recipes!.firstWhere((r) => r.id == original.id).toJson(),
      original.toJson(),
    );
    expect(controller.activeProfileId, 'p');
  });

  testWidgets('手机重置自定义方案恢复保存版本并保留手动草稿', (tester) async {
    final draft = controller.templateConfig;
    final saved = ConfigGeneratorCatalog.ruleLite.copyWith(
      id: 'saved-copy',
      name: '我的方案',
      isBuiltIn: false,
      mixedPort: 8888,
    );
    final previousRecipes = draft.cachedRecipes;
    final previousRecipe = draft.activeRecipe;
    addTearDown(() {
      draft.reset();
      draft.cachedRecipes = previousRecipes;
      draft.activeRecipe = previousRecipe;
    });
    draft.cachedRecipes = [...ConfigGeneratorCatalog.builtIns, saved];
    draft.activeRecipe = saved.copyWith(mixedPort: 9999);
    const manual = '{"outbounds":[{"type":"direct","tag":"edited"}]}';
    draft.controller.text = manual;
    await _pumpPageAtSize(tester, controller, const Size(360, 800));
    await tester.tap(find.text('重置'));
    await tester.pumpAndSettle();
    expect(find.textContaining('上次保存的版本'), findsOneWidget);
    await tester.tap(find.text('确认重置'));
    await tester.pumpAndSettle();
    expect(draft.activeRecipe, same(saved));
    expect(draft.manual, isTrue);
    expect(draft.text, manual);
    expect(tester.takeException(), isNull);
  });

  testWidgets('导入为当前配置：弹出命名窗口（placeholder 为默认名），支持留空默认与自定义名', (tester) async {
    await _pumpPage(tester, controller);
    final beforeCount = controller.profiles.length;

    final importBtn = find.text('导入为当前配置');
    await tester.ensureVisible(importBtn);
    await tester.tap(importBtn);
    await _settle(tester, rounds: 4);

    // 弹窗出现，输入框默认为空且 placeholder 为默认配置名
    expect(find.widgetWithText(FilledButton, '导入'), findsOneWidget);
    final nameField = tester.widget<TextField>(
      find.widgetWithText(TextField, '配置名称'),
    );
    expect(nameField.controller?.text ?? '', isEmpty);
    expect(nameField.decoration?.hintText, startsWith('生成配置 · '));

    // 留空直接点击「导入」使用默认名
    await tester.tap(find.widgetWithText(FilledButton, '导入'));
    await _settle(tester, rounds: 8);

    expect(controller.profiles.length, beforeCount + 1);
    expect(controller.activeProfile?.hasRawJson, isTrue);
    expect(controller.activeProfile?.name, startsWith('生成配置 · '));

    // 再次导入并输入自定义名称
    await tester.tap(importBtn);
    await _settle(tester, rounds: 4);
    await tester.enterText(
      find.widgetWithText(TextField, '配置名称'),
      '我的定制配置',
    );
    await tester.tap(find.widgetWithText(FilledButton, '导入'));
    await _settle(tester, rounds: 8);

    expect(controller.activeProfile?.name, '我的定制配置');
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面 / 平板 / 手机 360px 窄屏均无渲染溢出异常', (tester) async {
    for (final size in const [
      Size(1280, 800),
      Size(760, 900),
      Size(360, 800),
    ]) {
      await _pumpPageAtSize(tester, controller, size);
      expect(find.text('配置生成器'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'size $size overflowed');
    }
  });

  testWidgets('Tab 2 草稿精编工作台：折叠策略组、DNS 规则切换、实时搜索与快捷流转', (tester) async {
    controller.templateConfig.reset();
    await _pumpPageAtSize(tester, controller, const Size(1400, 1200));
    await tester.tap(find.text('路由草稿编辑'));
    await tester.pumpAndSettle();

    expect(find.textContaining('不直接影响当前运行配置'), findsOneWidget);
    expect(find.text('默认兜底策略'), findsOneWidget);
    expect(find.text('导入为当前配置'), findsWidgets);
    expect(find.text('前往 OpenWrt 部署'), findsOneWidget);

    // 策略组卡片默认折叠，点击展开后显示「成员」标签。
    expect(find.text('成员'), findsNothing);
    final groupCard = find.byKey(const ValueKey('group-card-connect'));
    await Scrollable.ensureVisible(
      tester.element(groupCard),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(groupCard);
    await tester.pumpAndSettle();
    expect(find.text('成员'), findsOneWidget);

    // 切换至 DNS 规则并验证搜索过滤。
    await tester.tap(find.textContaining('DNS 规则 (').last);
    await tester.pumpAndSettle();
    final searchField = find.widgetWithText(TextField, '搜索 DNS 条件 / 服务器');
    expect(searchField, findsOneWidget);
    await tester.enterText(searchField, 'cn');
    await tester.pumpAndSettle();
    expect(find.text('筛选中（清除筛选后可拖拽排序）'), findsOneWidget);

    // 点击「前往 OpenWrt 部署」快捷切换至 Tab 3。
    await tester.tap(find.text('前往 OpenWrt 部署'));
    await tester.pumpAndSettle();
    expect(find.text('待推送配置'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tab 3 OpenWrt 部署：待推送配置摘要卡、密码显隐与 360px/1400px 零溢出', (
    tester,
  ) async {
    controller.templateConfig.reset();
    for (final size in const [Size(1400, 1200), Size(360, 800)]) {
      await _pumpPageAtSize(tester, controller, size);
      await tester.tap(find.text('OpenWrt 部署'));
      await tester.pumpAndSettle();

      expect(find.text('设备预设'), findsOneWidget);
      expect(find.text('待推送配置'), findsOneWidget);
      expect(find.text('JSON 合法'), findsOneWidget);
      expect(find.textContaining('节点 '), findsWidgets);
      expect(find.text('TUN'), findsOneWidget);

      // 密码框支持显隐切换。
      final showPwdBtn = find.byTooltip('显示密码');
      expect(showPwdBtn, findsOneWidget);
      await Scrollable.ensureVisible(
        tester.element(showPwdBtn),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(showPwdBtn);
      await tester.pumpAndSettle();
      expect(find.byTooltip('隐藏密码'), findsOneWidget);

      expect(tester.takeException(), isNull, reason: 'Tab 3 size $size');
    }
  });
}
