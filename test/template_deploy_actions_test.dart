import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/subscribe_template.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/models/template_variable.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/template_deploy_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/json_code_viewer.dart';

/// 「模板与部署」页的模板预览与「导入为当前配置」测试。
///
/// 覆盖两条用户可见需求：
///   1. 预览模板本体（名称 / 描述 / 来源 / 字节数 / 完整 JSON）；
///   2. 把生成后的配置导入「订阅与配置」并自动生效。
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

/// 第二个订阅：用于验证 `{all}` 改绑到其他订阅后只使用该订阅的节点。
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

Future<void> _settle(WidgetTester tester, {int rounds = 12}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _pumpPage(WidgetTester tester, AppController controller) async {
  tester.view.physicalSize = const Size(1400, 1200);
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

/// 以指定视口渲染页面，用于窄屏 / 宽屏的响应式与溢出验证。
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

/// 读取预览区（含 outbounds 的文本框）里的生成结果。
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
      '${Directory.systemTemp.path}/merdian_deploy_actions_'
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
    await storage.saveTemplates([
      ...SubscribeTemplateCatalog.builtIns,
      const SubscribeTemplate(
        id: 'custom-placeholders',
        name: '自定义占位模板',
        description: '测试自定义占位符是否原样保留',
        configJson:
            '{"dns":{"servers":[{"type":"https","tag":"doh",'
            '"server":"https://{doh_host}/dns-query"}]},'
            '"outbounds":[{"type":"selector","tag":"proxy",'
            '"outbounds":["{机场1}","{机场2|❤️ }","{custom_tag}","{my var}","{123}"]},'
            '{"type":"direct","tag":"direct"}],'
            '"providers":{"auto_set_outbounds_dns":'
            '{"proxy":"remote","direct":"local"}}}',
      ),
    ]);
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

  testWidgets('路由草稿编辑已并入本页三页签', (tester) async {
    await _pumpPage(tester, controller);

    expect(find.text('模板生成'), findsOneWidget);
    // 冗余的四步胶囊栏已合并进一体化三段页签，标题只出现一次。
    expect(find.text('路由草稿编辑'), findsOneWidget);
    expect(find.text('OpenWrt 部署'), findsOneWidget);
    expect(find.text('路由编辑'), findsNothing);

    await tester.tap(find.text('路由草稿编辑'));
    await tester.pumpAndSettle();
    // 页面会先说明编辑对象是草稿，再渲染编辑器（可能是引导或已有草稿）。
    expect(find.textContaining('不直接影响当前运行配置'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('路由草稿编辑共享模板生成的配置草稿', (tester) async {
    await _pumpPage(tester, controller);

    controller.templateConfig.controller.text =
        const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
          'outbounds': [
            {
              'type': 'selector',
              'tag': 'proxy',
              'outbounds': ['direct'],
            },
            {'type': 'direct', 'tag': 'direct'},
          ],
          'route': {
            'rules': [
              {
                'domain_suffix': ['.cn'],
                'outbound': 'direct',
              },
            ],
          },
        });

    await tester.tap(find.text('路由草稿编辑').last);
    await tester.pumpAndSettle();

    expect(find.text('策略组'), findsOneWidget);
    expect(find.text('proxy'), findsWidgets);
    expect(find.textContaining('domain_suffix: .cn'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('预览模板展示名称、描述、来源、字节数与完整 JSON', (tester) async {
    await _pumpPage(tester, controller);

    await tester.tap(find.text('预览模板'));
    await tester.pumpAndSettle();

    expect(find.textContaining('模板预览 · TUN 完整模板'), findsOneWidget);
    expect(find.text('内置模板'), findsOneWidget);
    expect(find.textContaining('字节数'), findsOneWidget);
    // 预览展示模板本体：TUN 入站字段与 {all} / {机场1} 占位符都要保留，
    // 不能被展开后的运行配置替换。JsonCodeViewer 对长 JSON 做虚拟化渲染，
    // 这里同时校验传入的完整文本与滚动后的实际渲染行。
    final viewer = tester.widget<JsonCodeViewer>(find.byType(JsonCodeViewer));
    expect(viewer.json, contains('"tun-in"'));
    expect(viewer.json, contains('{all}'));
    expect(viewer.json, contains('{机场1}'));
    expect(viewer.json, contains('"filter"'));

    final viewerFinder = find.byType(JsonCodeViewer);
    final viewerScrollable = find.descendant(
      of: viewerFinder,
      matching: find.byType(Scrollable),
    );
    Finder inViewer(String text) => find.descendant(
      of: viewerFinder,
      matching: find.textContaining(text, findRichText: true),
    );

    await tester.scrollUntilVisible(
      inViewer('"tun-in"'),
      200,
      scrollable: viewerScrollable,
    );
    expect(inViewer('"tun-in"'), findsWidgets, reason: '预览应展示模板本体的完整 JSON');
    await tester.scrollUntilVisible(
      inViewer('{机场1}'),
      200,
      scrollable: viewerScrollable,
    );
    expect(inViewer('{all}'), findsWidgets, reason: '模板占位符 {all} 必须保留');
    expect(inViewer('{机场1}'), findsWidgets, reason: '模板占位符 {机场1} 必须保留');
    expect(inViewer('"filter"'), findsWidgets, reason: '模板扩展字段 filter 必须保留');

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
  });

  testWidgets('分组模板预览展示带 {all} 占位符的模板骨架', (tester) async {
    await _pumpPage(tester, controller);

    await tester.tap(find.textContaining('内置 · TUN 完整模板'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('分组增强模板').last);
    await _settle(tester);

    await tester.tap(find.text('预览模板'));
    await tester.pumpAndSettle();

    expect(find.textContaining('分组增强模板按当前订阅动态生成地区组与应用组'), findsOneWidget);
    expect(
      find.textContaining('region-hk', findRichText: true),
      findsWidgets,
      reason: '骨架应包含地区组',
    );
    expect(
      find.textContaining('{all}', findRichText: true),
      findsWidgets,
      reason: '地区组与 auto 必须保留 {all} 占位符',
    );
    // 弹窗内不应出现当前订阅的真实节点实例。
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('香港 IEPL 01', findRichText: true),
      ),
      findsNothing,
      reason: '预览模板不能展示展开后的运行配置',
    );

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
  });

  testWidgets('自定义模板预览原样保留占位符与扩展字段', (tester) async {
    controller.templateConfig.reset();
    await _pumpPage(tester, controller);

    await tester.tap(find.textContaining('内置 · TUN 完整模板'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('自定义 · 自定义占位模板').last);
    await _settle(tester);

    await tester.tap(find.text('预览模板'));
    await tester.pumpAndSettle();

    expect(find.textContaining('{机场1}', findRichText: true), findsWidgets);
    expect(
      find.textContaining('{机场2|❤️ }', findRichText: true),
      findsWidgets,
      reason: '带前缀的占位符要原样展示',
    );
    expect(
      find.textContaining('{custom_tag}', findRichText: true),
      findsWidgets,
      reason: '自定义占位符要原样展示',
    );
    expect(
      find.textContaining('"providers"', findRichText: true),
      findsWidgets,
      reason: '模板扩展字段 providers 要保留',
    );

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
  });

  testWidgets('占位符变量面板自动列出模板占位符', (tester) async {
    // 草稿在多个用例间共享；先复位，保证从内置 TUN 模板开始。
    controller.templateConfig.reset();
    await _pumpPage(tester, controller);

    expect(find.text('占位符变量'), findsOneWidget);
    // 占位符徽章与变量行各渲染一次，数量不固定。
    expect(find.text('{机场1}'), findsWidgets);
    expect(find.text('{机场2}'), findsWidgets);
    expect(find.text('新增变量'), findsOneWidget);

    // 切到自定义占位模板后，非出站段（dns URL）与含空格/数字的占位符也应全部扫出。
    await tester.tap(find.textContaining('内置 · TUN 完整模板'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('自定义 · 自定义占位模板').last);
    await _settle(tester);

    expect(find.text('{doh_host}'), findsWidgets);
    expect(find.text('{custom_tag}'), findsWidgets);
    expect(find.text('{my var}'), findsWidgets);
    expect(find.text('{123}'), findsWidgets);
  });

  testWidgets('切走再切回模板与部署页时从缓存零闪烁即时恢复', (tester) async {
    controller.templateConfig.reset();
    await _pumpPage(tester, controller);
    expect(controller.templateConfig.hasCachedResources, isTrue);
    expect(controller.templateConfig.hasConfig, isTrue);

    // 模拟切到其他导航页（销毁 TemplateDeployScreen），再切回。
    await tester.pumpWidget(
      MaterialApp(
        theme: MeridianTheme.build(dark: false),
        home: const Scaffold(body: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    await tester.pumpWidget(
      MaterialApp(
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(body: TemplateDeployScreen(controller: controller)),
      ),
    );
    // 仅 pump 一帧（不触发任何异步磁盘 IO）：应直接展示已缓存的模板和预览，无加载闪烁。
    await tester.pump();

    expect(find.text('正在读取本机模板…'), findsNothing);
    expect(find.text('尚未生成配置'), findsNothing);
    expect(find.text('占位符变量'), findsOneWidget);
  });

  testWidgets('分组增强模板在占位符变量面板立即显示 {all}', (tester) async {
    controller.templateConfig.reset();
    await _pumpPage(tester, controller);

    await tester.tap(find.textContaining('内置 · TUN 完整模板'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('分组增强模板').last);
    await _settle(tester);

    expect(
      find.byKey(const ValueKey<String>('variable-all')),
      findsOneWidget,
      reason: '分组模板必须出现 {all} 变量行',
    );
    expect(find.text('{all}'), findsWidgets);
    // 分组模板没有 {机场1} 这类静态占位符。
    expect(find.text('{机场1}'), findsNothing);
  });

  testWidgets('分组模板把 {all} 改绑到其他订阅后只用该订阅节点', (tester) async {
    controller.templateConfig.reset();
    await _pumpPage(tester, controller);

    await tester.tap(find.textContaining('内置 · TUN 完整模板'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('分组增强模板').last);
    await _settle(tester);

    final allRow = find.byKey(const ValueKey<String>('variable-all'));
    expect(allRow, findsOneWidget);
    await tester.tap(
      find.descendant(
        of: allRow,
        matching: find.byType(DropdownButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('备用订阅').last);
    await _settle(tester);

    final preview = _previewText(tester);
    expect(preview, contains('新加坡 01'));
    expect(
      preview,
      isNot(contains('香港 IEPL 01')),
      reason: '显式绑定其他订阅后不能混入当前配置的节点',
    );

    // 再改成「合并全部订阅」：两个订阅的节点都应进入分组。
    await tester.tap(
      find.descendant(
        of: allRow,
        matching: find.byType(DropdownButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('合并全部订阅').last);
    await _settle(tester);

    final merged = _previewText(tester);
    expect(merged, contains('新加坡 01'));
    expect(merged, contains('香港 IEPL 01'));
  });

  testWidgets('TUN 模板把 {all} 改绑到其他订阅后 auto 只含该订阅节点', (tester) async {
    controller.templateConfig.reset();
    await _pumpPage(tester, controller);

    // 默认选中的就是内置 TUN 完整模板。
    final allRow = find.byKey(const ValueKey<String>('variable-all'));
    expect(allRow, findsOneWidget);
    await tester.tap(
      find.descendant(
        of: allRow,
        matching: find.byType(DropdownButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('备用订阅').last);
    await _settle(tester);

    final preview = jsonDecode(_previewText(tester)) as Map<String, dynamic>;
    final outbounds = (preview['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final auto = outbounds.firstWhere((outbound) => outbound['tag'] == 'auto');
    expect(auto['outbounds'], ['新加坡 01']);
  });

  testWidgets('规则精简模板也显示 {all} 并遵循绑定', (tester) async {
    controller.templateConfig.reset();
    await _pumpPage(tester, controller);

    await tester.tap(find.textContaining('内置 · TUN 完整模板'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('规则模式精简模板').last);
    await _settle(tester);

    final allRow = find.byKey(const ValueKey<String>('variable-all'));
    expect(allRow, findsOneWidget, reason: 'rule-lite 也必须显示 {all}');

    await tester.tap(
      find.descendant(
        of: allRow,
        matching: find.byType(DropdownButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('备用订阅').last);
    await _settle(tester);

    final preview = jsonDecode(_previewText(tester)) as Map<String, dynamic>;
    final outbounds = (preview['outbounds'] as List)
        .cast<Map<String, dynamic>>();
    final auto = outbounds.firstWhere((outbound) => outbound['tag'] == 'auto');
    expect(auto['outbounds'], ['新加坡 01']);
  });

  testWidgets('窄屏 360×800 模板工作台单列堆叠且无溢出', (tester) async {
    controller.templateConfig.reset();
    await _pumpPageAtSize(tester, controller, const Size(360, 800));

    expect(find.text('模板生成'), findsOneWidget);
    // 单列布局下预览卡片在下方，滚动到它确认能正常渲染。
    await tester.dragUntilVisible(
      find.text('配置预览'),
      find.byType(ListView).first,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    expect(find.text('配置预览'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 三段页签在窄屏下横向滚动，部署页的输入与按钮分组应换行而不是溢出。
    await tester.ensureVisible(find.text('OpenWrt 部署'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenWrt 部署'));
    await _settle(tester);

    expect(find.text('设备预设'), findsOneWidget);
    await tester.dragUntilVisible(
      find.text('部署与服务控制'),
      find.byType(ListView).first,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    expect(find.text('部署与服务控制'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('宽屏 1440×900 模板工作台双栏且无溢出', (tester) async {
    controller.templateConfig.reset();
    await _pumpPageAtSize(tester, controller, const Size(1440, 900));

    expect(find.text('模板生成'), findsOneWidget);
    expect(find.text('配置预览'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('OpenWrt 部署'));
    await _settle(tester);

    expect(find.text('部署与服务控制'), findsOneWidget);
    expect(find.text('执行结果'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('导入为当前配置写入订阅与配置并设为当前', (tester) async {
    await _pumpPage(tester, controller);

    final before = controller.profiles.length;
    // 占位符变量面板把按钮推到了视口下方，先滚动到可见区域。
    final importButton = find.text('导入为当前配置');
    await tester.ensureVisible(importButton);
    await tester.pumpAndSettle();
    await tester.tap(importButton);
    await _settle(tester);

    expect(controller.profiles.length, before + 1);
    final imported = controller.profiles.last;
    expect(imported.name, contains('模板配置'));
    expect(controller.activeProfile?.id, imported.id);
    expect(find.textContaining('并设为当前配置'), findsOneWidget, reason: '导入成功应给出提示');
  });

  test('内置模板的旧落盘副本会被代码中的最新定义替换', () async {
    final dir = Directory.systemTemp.createTempSync('merdian_builtin_merge');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final storage = StorageService(overrideBaseDir: dir.path);
    await storage.saveTemplates(const [
      SubscribeTemplate(
        id: 'tun-full',
        name: '旧内置模板',
        description: '旧版本落盘的副本',
        configJson: '{"outbounds":[]}',
        isBuiltIn: true,
      ),
      SubscribeTemplate(
        id: 'custom-x',
        name: '自定义模板',
        description: '',
        configJson: '{}',
      ),
    ]);

    final loaded = await storage.loadTemplates();
    final tun = loaded.firstWhere((template) => template.id == 'tun-full');

    expect(tun.name, isNot('旧内置模板'));
    expect(tun.configJson, contains('{机场1}'));
    expect(
      loaded.map((template) => template.id),
      containsAll(['tun-full', 'grouped', 'rule-lite']),
      reason: '缺失的内置模板也要补齐',
    );
    expect(
      loaded.any((template) => template.id == 'custom-x'),
      isTrue,
      reason: '用户自定义模板必须保留',
    );
  });

  test('模板占位符变量以 .tmp 原子写入并可读回', () async {
    final dir = Directory.systemTemp.createTempSync(
      'merdian_template_variables',
    );
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final storage = StorageService(overrideBaseDir: dir.path);
    expect(await storage.loadTemplateVariables(), isEmpty);

    await storage.saveTemplateVariables(const [
      TemplateVariable(
        key: '机场1',
        profileId: TemplateVariable.allProfilesToken,
      ),
      TemplateVariable(
        key: 'custom_dns',
        kind: TemplateVariableKind.text,
        textValue: '9.9.9.9',
      ),
    ]);

    final loaded = await storage.loadTemplateVariables();
    expect(loaded.length, 2);
    expect(loaded.first.key, '机场1');
    expect(loaded.first.profileId, TemplateVariable.allProfilesToken);
    expect(loaded.last.kind, TemplateVariableKind.text);
    expect(loaded.last.textValue, '9.9.9.9');
    expect(
      File('${dir.path}/template_variables.json.tmp').existsSync(),
      isFalse,
      reason: '临时文件应在 rename 后消失',
    );
  });
}
