import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/rule_set_catalog.dart';
import 'package:meridian/core/config/rule_set_service.dart';
import 'package:meridian/core/models/app_preferences.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/app_settings_bundle.dart';
import 'package:meridian/core/models/dns_route_options.dart';
import 'package:meridian/core/models/kernel_config.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/rule_set_panel.dart';

/// 「规则集」页签（FE-3）的 Widget 回归。
///
/// 覆盖：生效配置 / 用户自定义规则集状态、URL 模板实时预览与保存、
/// 多源自增删改排序、预设快捷开关、360×800 窄屏无溢出。
///
/// 注意：测试里不触发真正的网络下载，预设开关只操作已存在的条目。

late AppController _controller;

String _tmpDir(String name) {
  final dir = Directory('${Directory.systemTemp.path}/merdian_ruleset_$name');
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  dir.createSync(recursive: true);
  return dir.path;
}

const _jsdelivrTemplate =
    'https://cdn.jsdelivr.net/gh/SagerNet/sing-{kind}@rule-set/{tag}.{ext}';

Map<String, dynamic> _rawConfig() => {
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
        ],
        'rules': <Map<String, dynamic>>[],
        'final': 'dns-direct',
      },
      'route': {
        'rule_set': [
          {
            'type': 'remote',
            'tag': 'geosite-cn',
            'format': 'binary',
            'url': 'https://example.com/geosite-cn.srs',
          },
        ],
        'rules': <Map<String, dynamic>>[],
        'final': 'node',
      },
    };

void main() {
  setUpAll(() async {
    final storage = StorageService(overrideBaseDir: _tmpDir('panel'));
    await storage.saveProfiles([
      ProfileEntry(
        id: 'raw',
        name: 'raw',
        kind: ProfileKind.localConfig,
        updatedAt: DateTime(2026, 1, 1),
        rawSingBoxJson: jsonEncode(_rawConfig()),
      ),
    ]);
    await storage.saveActiveProfileId('raw');

    _controller = AppController(storage: storage);
    await _controller.initialize();
    await _controller.selectKernelConfig(KernelConfigCatalog.ruleLiteId);
    await _controller.updateSettings(
      _controller.settings.copyWith(
        routeRuleSets: [
          const RouteRuleSetEntry(
            id: 'active-geosite-cn',
            tag: 'geosite-cn',
            url: 'https://example.com/geosite-cn.srs',
          ),
          const RouteRuleSetEntry(
            id: 'user-set',
            tag: 'custom-set',
            url: 'https://example.com/custom-set.srs',
          ),
        ],
        ruleSetSources: const [
          RuleSetSource(
            id: 's1',
            name: '主源',
            urlTemplate: 'https://primary.example/{tag}.{ext}',
          ),
          RuleSetSource(
            id: 's2',
            name: '备用源',
            urlTemplate: 'https://backup.example/{tag}.{ext}',
            enabled: false,
          ),
        ],
        ruleSetHubTemplate:
            'https://raw.githubusercontent.com/SagerNet/sing-{kind}/rule-set/{tag}.{ext}',
        ruleSetDownloadViaProxy: false,
      ),
    );
    await _controller.refreshRuleSetStatuses();
  });

  tearDownAll(() => _controller.dispose());

  Future<void> pumpPanel(
    WidgetTester tester, {
    Size size = const Size(1200, 900),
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
        home: Scaffold(body: RuleSetPanel(controller: _controller)),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 等待持久化与随后的 UI 通知。
  ///
  /// `updateSettings` 在通知监听者之前还会查询内核版本（FFI 走独立 isolate），
  /// 固定 350ms 在整份用例连跑时可能不够；传入 [until] 时反复让出真实异步
  /// 时间直到条件满足，避免读到尚未重建的旧 widget。
  Future<void> settlePersistence(
    WidgetTester tester, {
    bool Function()? until,
  }) async {
    for (var attempt = 0; attempt < 25; attempt++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpAndSettle();
      if (until == null) {
        if (attempt >= 2) return;
      } else if (until()) {
        return;
      }
    }
  }

  Finder switchInCard(String text) {
    // 名称文字在源卡片的横向 Row 内；用最近的 Row 限定，避免把外层
    // 区块卡片（也含多个 Switch）算进祖先集合。
    return find.descendant(
      of: find.ancestor(
        of: find.text(text),
        matching: find.byType(Row),
      ).first,
      matching: find.byType(Switch),
    );
  }

  testWidgets('展示生效配置与用户自定义规则集的状态', (tester) async {
    await pumpPanel(tester);

    expect(find.text('规则集状态'), findsOneWidget);
    expect(find.text('geosite-cn'), findsWidgets);
    expect(find.text('custom-set'), findsWidgets);
    expect(find.text('用户自定义'), findsWidgets);
    // 未下载的条目显示「未下载」。
    expect(find.text('未下载'), findsWidgets);
    // 两个状态都来自当前托管配置，不是空状态。
    expect(find.textContaining('共 2 个 · 已缓存'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('URL 模板实时预览、保存并支持预设快捷填入', (tester) async {
    await pumpPanel(tester);

    // 默认官方模板展开后的预览。
    expect(
      find.text(
        'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs',
      ),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField).first, _jsdelivrTemplate);
    await tester.pump();
    expect(
      find.text(
        'https://cdn.jsdelivr.net/gh/SagerNet/sing-geosite@rule-set/geosite-cn.srs',
      ),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('保存模板'));
    await settlePersistence(tester);
    expect(_controller.settings.ruleSetHubTemplate, _jsdelivrTemplate);

    // 预设 Chip 一键填入（GitHub 镜像）。
    await tester.tap(find.widgetWithText(ActionChip, 'GitHub 镜像'));
    await settlePersistence(tester);
    expect(
      _controller.settings.ruleSetHubTemplate,
      kRuleSetHubTemplates
          .firstWhere((preset) => preset.name == 'GitHub 镜像')
          .template,
    );

    // 通过本机代理下载开关。
    await tester.tap(find.byType(Switch).first);
    await settlePersistence(tester);
    expect(_controller.settings.ruleSetDownloadViaProxy, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('自定义规则集源支持新增、排序、启停与删除', (tester) async {
    await pumpPanel(tester);

    expect(find.text('主源'), findsOneWidget);
    expect(find.text('备用源'), findsOneWidget);

    // 新增第三个源。
    await tester.tap(find.text('新增规则集源'));
    await tester.pumpAndSettle();
    final dialogFields = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    expect(dialogFields, findsNWidgets(2));
    await tester.enterText(dialogFields.at(0), '第三源');
    await tester.enterText(
      dialogFields.at(1),
      'https://third.example/{tag}.{ext}',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await settlePersistence(tester);
    expect(
      _controller.settings.ruleSetSources.map((s) => s.name).toList(),
      ['主源', '备用源', '第三源'],
    );

    // 把「主源」下移一位（s1 与 s2 交换）。
    await tester.ensureVisible(find.text('主源'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('下移').first);
    await settlePersistence(tester);
    expect(
      _controller.settings.ruleSetSources.map((s) => s.name).toList(),
      ['备用源', '主源', '第三源'],
    );

    // 停用「主源」。
    await tester.ensureVisible(find.text('主源'));
    await tester.pumpAndSettle();
    await tester.tap(switchInCard('主源'));
    await settlePersistence(tester);
    expect(
      _controller.settings.ruleSetSources
          .firstWhere((source) => source.id == 's1')
          .enabled,
      isFalse,
    );

    // 删除「主源」。
    await tester.ensureVisible(find.text('主源'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.ancestor(
          of: find.text('主源'),
          matching: find.byType(Row),
        ).first,
        matching: find.byTooltip('删除'),
      ),
    );
    await settlePersistence(tester);
    expect(
      _controller.settings.ruleSetSources.map((s) => s.name).toList(),
      ['备用源', '第三源'],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('常用 .srs 预设可快捷启用 / 停用', (tester) async {
    await pumpPanel(tester);

    // 定义区块在页面下部，先滚动到可见位置再操作预设 Chip。
    await tester.scrollUntilVisible(
      find.text('规则集定义 (route.rule_set)'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    final chip = find.widgetWithText(FilterChip, 'geosite-cn');
    expect(chip, findsOneWidget);
    bool chipSelected() =>
        tester.widget<FilterChip>(chip).selected;

    await tester.tap(chip);
    await settlePersistence(tester, until: () => !chipSelected());
    expect(
      _controller.settings.routeRuleSets
          .firstWhere((entry) => entry.tag == 'geosite-cn')
          .enabled,
      isFalse,
    );

    await tester.tap(chip);
    await settlePersistence(tester, until: chipSelected);
    expect(
      _controller.settings.routeRuleSets
          .firstWhere((entry) => entry.tag == 'geosite-cn')
          .enabled,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('360×800 规则集页四个区块滚动无溢出', (tester) async {
    await pumpPanel(tester, size: const Size(360, 800));

    expect(find.text('规则集状态'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final scrollable = find.byType(Scrollable).first;
    for (final target in const [
      '规则集中心 URL 模板',
      '自定义规则集源',
      '规则集定义 (route.rule_set)',
    ]) {
      await tester.scrollUntilVisible(
        find.text(target),
        260,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text(target), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$target 区块溢出');
    }
  });

  testWidgets('重启后从磁盘 .srs/.meta.json 重建的缓存条目正常展示', (tester) async {
    final dirPath = _tmpDir('restart_cache');
    final rulesets = Directory('$dirPath/rulesets')
      ..createSync(recursive: true);
    // 合法 .srs 魔数 + 完整 meta：模拟上次下载成功后重启。
    File('${rulesets.path}/geosite-cn.srs').writeAsBytesSync(
      const [0x53, 0x52, 0x53, 0, 1, 2],
    );
    File('${rulesets.path}/geosite-cn.meta.json').writeAsStringSync(
      jsonEncode({
        'tag': 'geosite-cn',
        'sourceUrl': 'https://example.com/geosite-cn.srs',
        'format': 'binary',
        'updatedAt': '2026-01-02T03:04:05.000Z',
        'sizeBytes': 6,
      }),
    );

    final storage = StorageService(overrideBaseDir: dirPath);
    late AppController controller;
    await tester.runAsync(() async {
      await storage.saveProfiles([
        ProfileEntry(
          id: 'raw',
          name: 'raw',
          kind: ProfileKind.localConfig,
          updatedAt: DateTime(2026, 1, 1),
          rawSingBoxJson: jsonEncode(_rawConfig()),
        ),
      ]);
      await storage.saveActiveProfileId('raw');
      controller = AppController(storage: storage);
      await controller.initialize();
      await controller.refreshRuleSetStatuses();
    });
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
        home: Scaffold(body: RuleSetPanel(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('已缓存'), findsWidgets);
    expect(
      find.byKey(const ValueKey('rule-set-source-geosite-cn')),
      findsOneWidget,
    );
    expect(
      find.textContaining('来源 https://example.com/geosite-cn.srs'),
      findsOneWidget,
    );
    final meta = tester.widget<Text>(
      find.byKey(const ValueKey('rule-set-meta-geosite-cn')),
    );
    expect(meta.data, contains('更新于'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('数据目录写入失败时规则集页显示轻量告警', (tester) async {
    // 用一个普通文件当数据目录：目录创建与 settings.json 写入都会失败，
    // StorageService 只记录 lastWriteError，界面必须给出可关闭的提示。
    final blocker = File('${_tmpDir('write_blocked')}/not_a_dir');
    blocker.writeAsStringSync('x');
    final storage = StorageService(overrideBaseDir: blocker.path);
    await tester.runAsync(() => storage.saveSettings(const AppSettings()));
    expect(storage.lastWriteError, isNotNull);

    final controller = AppController(storage: storage);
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
        home: Scaffold(body: RuleSetPanel(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('rule-set-write-warning')),
      findsOneWidget,
    );
    expect(find.textContaining('本地写入失败'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面宽屏规则集卡片多列并排显示，窄屏自动回退单列', (tester) async {
    await pumpPanel(tester, size: const Size(1200, 900));

    final cnCard = tester.getTopLeft(
      find.byKey(const ValueKey('rule-set-status-card-geosite-cn')),
    );
    final customCard = tester.getTopLeft(
      find.byKey(const ValueKey('rule-set-status-card-custom-set')),
    );
    // 桌面宽屏按多列并排：两张卡片处于同一行（y 坐标一致，x 坐标不同）。
    expect(cnCard.dy, closeTo(customCard.dy, 1.0));
    expect((cnCard.dx - customCard.dx).abs(), greaterThan(150));

    // 360px 移动端回退单列纵向堆叠，不溢出。
    await pumpPanel(tester, size: const Size(360, 800));
    final cnMobile = tester.getTopLeft(
      find.byKey(const ValueKey('rule-set-status-card-geosite-cn')),
    );
    final customMobile = tester.getTopLeft(
      find.byKey(const ValueKey('rule-set-status-card-custom-set')),
    );
    expect(cnMobile.dx, closeTo(customMobile.dx, 1.0));
    expect((cnMobile.dy - customMobile.dy).abs(), greaterThan(40));
    expect(tester.takeException(), isNull);
  });

  testWidgets('rawPassthrough 模式下通过面板新增规则集不会报错「未找到规则集」', (tester) async {
    final dirPath = _tmpDir('panel_raw_add');
    final storage = StorageService(overrideBaseDir: dirPath);
    final rawConfig = KernelConfig(
      id: 'raw-panel',
      name: 'raw-panel',
      mode: KernelConfigMode.rawPassthrough,
      updatedAt: DateTime(2026, 1, 1),
      raw: RawKernelSpec(rawJson: jsonEncode(_rawConfig())),
    );
    final srsBytes = <int>[...utf8.encode('SRS'), 0, 0, 0, 1];
    late AppController controller;
    await tester.runAsync(() async {
      await storage.saveKernelConfigs([rawConfig], activeConfigId: rawConfig.id);
      await storage.saveAppSettingsBundle(
        const AppSettingsBundle(
          preferences: AppPreferences(
            ruleSetHubTemplate: 'https://good.example/{tag}.{ext}',
          ),
        ),
      );
      controller = AppController(
        storage: storage,
        ruleSetService: RuleSetService(
          fetcher: (uri, {timeout = const Duration(seconds: 1)}) async {
            if (uri.host == 'good.example') return srsBytes;
            throw SocketException('unexpected host: ${uri.host}');
          },
        ),
      );
      await controller.initialize();
    });
    addTearDown(controller.dispose);
    expect(controller.activeKernelConfig?.isRawPassthrough, isTrue);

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
        home: Scaffold(body: RuleSetPanel(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('新增规则集'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增规则集'));
    await tester.pumpAndSettle();

    final tagField = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(tagField.first, '  panel-raw-rs  ');
    await tester.tap(find.text('保存'));
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      if (controller.ruleSetStatuses.any(
        (s) => s.tag == 'panel-raw-rs' && s.state == RuleSetDownloadState.cached,
      ) &&
          controller.downloadingRuleSetTags.isEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();

    expect(find.byType(SnackBar), findsNothing);
    expect(find.textContaining('未找到规则集'), findsNothing);
    expect(
      controller.settings.routeRuleSets.any((e) => e.tag == 'panel-raw-rs'),
      isTrue,
    );
    expect(controller.availableRuleSetTags, contains('panel-raw-rs'));
    expect(
      controller.ruleSetStatuses
          .firstWhere((s) => s.tag == 'panel-raw-rs')
          .state,
      RuleSetDownloadState.cached,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('新增规则集弹窗支持实时检索目录、预览模板 URL、点击填入并禁用已添加项', (tester) async {
    final dirPath = _tmpDir('panel_search_dialog');
    final rulesets = Directory('$dirPath/rulesets')
      ..createSync(recursive: true);
    final srsBytes = <int>[...utf8.encode('SRS'), 0, 0, 0, 1];
    // 预置一条已缓存的非目录自定义规则集，验证空查询置顶与「已缓存」标识。
    File('${rulesets.path}/cached-custom.srs').writeAsBytesSync(srsBytes);

    final storage = StorageService(overrideBaseDir: dirPath);
    final rawConfig = KernelConfig(
      id: 'raw-search',
      name: 'raw-search',
      mode: KernelConfigMode.rawPassthrough,
      updatedAt: DateTime(2026, 1, 1),
      raw: RawKernelSpec(rawJson: jsonEncode(_rawConfig())),
    );
    late AppController controller;
    await tester.runAsync(() async {
      await storage.saveKernelConfigs([rawConfig], activeConfigId: rawConfig.id);
      await storage.saveAppSettingsBundle(
        const AppSettingsBundle(
          preferences: AppPreferences(
            ruleSetHubTemplate: 'https://good.example/sing-{kind}/{tag}.{ext}',
            routeRuleSets: [
              RouteRuleSetEntry(
                id: 'existing-cn',
                tag: 'geosite-cn',
                url: 'https://good.example/sing-geosite/geosite-cn.srs',
              ),
              RouteRuleSetEntry(
                id: 'cached-custom',
                tag: 'cached-custom',
                url: 'https://good.example/sing-geosite/cached-custom.srs',
              ),
            ],
          ),
        ),
      );
      controller = AppController(
        storage: storage,
        ruleSetService: RuleSetService(
          fetcher: (uri, {timeout = const Duration(seconds: 1)}) async {
            if (uri.host == 'good.example') return srsBytes;
            throw SocketException('unexpected host: ${uri.host}');
          },
        ),
      );
      await controller.initialize();
      await controller.refreshRuleSetStatuses();
    });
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
        home: Scaffold(body: RuleSetPanel(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('新增规则集'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增规则集'));
    await tester.pumpAndSettle();

    // 虚拟化建议列表存在，且已缓存条目置顶。
    final listFinder = find.byKey(const ValueKey('rule-set-suggestions-list'));
    expect(listFinder, findsOneWidget);
    expect(
      find.byKey(const ValueKey('rule-set-suggestion-cached-custom')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('rule-set-suggestion-cached-custom')),
        matching: find.text('已缓存'),
      ),
      findsOneWidget,
    );

    final tagField = find
        .descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        )
        .first;

    // 搜索已添加的 geosite-cn：显示「已添加」且不可点击填入。
    await tester.enterText(tagField, 'geosite-cn');
    await tester.pumpAndSettle();
    final cnTile = find.byKey(const ValueKey('rule-set-suggestion-geosite-cn'));
    expect(cnTile, findsOneWidget);
    expect(
      find.descendant(of: cnTile, matching: find.text('已添加')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<InkWell>(
            find.descendant(of: cnTile, matching: find.byType(InkWell)),
          )
          .onTap,
      isNull,
    );

    // 搜索 geoip 前缀并验证过滤结果。
    await tester.enterText(tagField, 'geoip');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('rule-set-suggestion-geoip-cn')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('rule-set-suggestion-geosite-openai')),
      findsNothing,
    );

    // 搜索 openai，点击建议自动填入并更新模板 URL 预览，然后保存。
    await tester.enterText(tagField, 'openai');
    await tester.pumpAndSettle();
    final openaiTile =
        find.byKey(const ValueKey('rule-set-suggestion-geosite-openai'));
    expect(openaiTile, findsOneWidget);
    await tester.tap(openaiTile);
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(tagField).controller?.text,
      'geosite-openai',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('rule-set-hub-preview')))
          .data,
      'https://good.example/sing-geosite/geosite-openai.srs',
    );

    await tester.tap(find.text('保存'));
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      if (controller.ruleSetStatuses.any(
        (s) =>
            s.tag == 'geosite-openai' && s.state == RuleSetDownloadState.cached,
      ) &&
          controller.downloadingRuleSetTags.isEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();

    expect(
      controller.settings.routeRuleSets.any((e) => e.tag == 'geosite-openai'),
      isTrue,
    );
    expect(
      controller.ruleSetStatuses
          .firstWhere((s) => s.tag == 'geosite-openai')
          .state,
      RuleSetDownloadState.cached,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('360×800 窄屏打开新增规则集弹窗含搜索建议无溢出', (tester) async {
    await pumpPanel(tester, size: const Size(360, 800));

    await tester.scrollUntilVisible(
      find.text('新增规则集'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增规则集'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('rule-set-suggestions-list')),
      findsOneWidget,
    );
    final tagField = find
        .descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        )
        .first;
    await tester.enterText(tagField, '流媒体');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('rule-set-suggestion-geosite-hbo')),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('rule-set-suggestion-geosite-netflix')),
      104,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('rule-set-suggestions-list')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(
      find.byKey(const ValueKey('rule-set-suggestion-geosite-netflix')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('新增规则集弹窗展示全量目录、分类筛选并支持同步官方完整库', (tester) async {
    final dirPath = _tmpDir('panel_full_catalog_sync');
    final cacheDir = Directory('$dirPath/rulesets')..createSync(recursive: true);
    final storage = StorageService(overrideBaseDir: dirPath);
    final syncService = RuleSetService(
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
        throw SocketException('unexpected uri: $uri');
      },
    );

    late AppController controller;
    await tester.runAsync(() async {
      controller = AppController(
        storage: storage,
        ruleSetService: syncService,
      );
      await controller.initialize();
    });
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
        home: Scaffold(
          body: RuleSetPanel(
            controller: controller,
            ruleSetService: syncService,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('新增规则集'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增规则集'));
    await tester.pumpAndSettle();

    // 空查询展示全部内置目录（>= 80，而非截断 24 项）。
    final countText = tester
        .widget<Text>(find.byKey(const ValueKey('rule-set-suggestions-count')))
        .data!;
    final initialMatch = RegExp(r'共 (\d+) / (\d+) 项').firstMatch(countText);
    expect(initialMatch, isNotNull, reason: 'unexpected count text: $countText');
    final initialTotal = int.parse(initialMatch!.group(2)!);
    expect(initialTotal, greaterThanOrEqualTo(80));
    expect(int.parse(initialMatch.group(1)!), initialTotal);

    // 分类筛选 chip：「AI 服务」仅展示 AI 分类规则集。
    await tester.tap(find.byKey(const ValueKey('rule-set-category-AI 服务')));
    await tester.pumpAndSettle();
    final aiCountText = tester
        .widget<Text>(find.byKey(const ValueKey('rule-set-suggestions-count')))
        .data!;
    expect(aiCountText, contains('匹配 '));
    expect(
      find.byKey(const ValueKey('rule-set-suggestion-geosite-openai')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('rule-set-suggestion-geosite-netflix')),
      findsNothing,
    );

    // 切回「全部」。
    await tester.tap(find.byKey(const ValueKey('rule-set-category-all')));
    await tester.pumpAndSettle();

    // 同步官方完整库。
    await tester.tap(find.byKey(const ValueKey('rule-set-sync-catalog')));
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      if (find
          .byKey(const ValueKey('rule-set-sync-feedback'))
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('rule-set-sync-feedback')))
          .data,
      '已同步 4 项官方规则集',
    );
    final updatedCountText = tester
        .widget<Text>(find.byKey(const ValueKey('rule-set-suggestions-count')))
        .data!;
    expect(
      updatedCountText,
      contains('共 ${initialTotal + 2} / ${initialTotal + 2} 项'),
    );

    final tagField = find
        .descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        )
        .first;
    await tester.enterText(tagField, 'synced-demo');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('rule-set-suggestion-geosite-synced-demo')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('rule-set-suggestion-geoip-synced-demo')),
      findsOneWidget,
    );

    // 关闭并重新打开弹窗：应自动从本地缓存加载已同步条目。
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增规则集'));
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      final reopened = tester
              .widget<Text>(
                find.byKey(const ValueKey('rule-set-suggestions-count')),
              )
              .data ??
          '';
      if (reopened.contains('${initialTotal + 2}')) break;
    }
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('rule-set-suggestions-count')),
          )
          .data,
      contains('共 ${initialTotal + 2} / ${initialTotal + 2} 项'),
    );
    expect(tester.takeException(), isNull);
  });
}
