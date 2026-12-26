import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/dashboard_screen.dart';
import 'package:meridian/ui/screens/settings_screen.dart';
import 'package:meridian/ui/shell/meridian_shell.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

/// 安卓端 / 移动端适配测试。
///
/// 三层覆盖：
///   1. 断点判定 —— 移动布局在什么宽度下生效；
///   2. 移动布局 —— 底部导航、无侧边栏、页面可滚动不溢出；
///   3. 平台分支 —— 通过 [AppSettings.debugPlatformOverride] 注入安卓，
///      验证系统代理禁用、TUN 恒开、引擎选择走 MethodChannel 等逻辑。
///
/// 说明：这里测的是"安卓上会走哪条代码路径 + 那个布局长什么样"，
/// 不替代真机 / 模拟器上的端到端验证（VpnService 需要在真实 Android
/// 运行时才有意义）。

const _phone = Size(412, 915); // Pixel 7 逻辑尺寸
const _smallPhone = Size(360, 800); // 最窄的主流安卓机
const _tablet = Size(800, 1280); // 平板竖屏

const _cjkFonts = <String>[
  r'C:\Windows\Fonts\NotoSansSC-VF.ttf',
  r'C:\Windows\Fonts\msyh.ttc',
];

const _sansFamilies = <String>[
  'Roboto',
  'Segoe UI',
  'Microsoft YaHei',
  'Noto Sans CJK SC',
  'Noto Sans SC',
  'sans-serif',
];

Future<void> _register(List<String> families, List<String> paths) async {
  for (final path in paths) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final bytes = await file.readAsBytes();
    for (final family in families) {
      final loader = FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
  }
}

List<String> _iconFontPaths() {
  final root = Platform.environment['FLUTTER_ROOT'] ?? '';
  return <String>[
    if (root.isNotEmpty)
      '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    if (root.isNotEmpty)
      '$root/bin/cache/dart-sdk/bin/resources/devtools/assets/fonts/MaterialIcons-Regular.otf',
    r'E:\MyDevEnv\flutter\bin\cache\artifacts\material_fonts\MaterialIcons-Regular.otf',
    r'E:\MyDevEnv\flutter\bin\cache\dart-sdk\bin\resources\devtools\assets\fonts\MaterialIcons-Regular.otf',
  ].where((p) => File(p).existsSync()).toList();
}

ProfileEntry _demoProfile() => ProfileEntry(
      id: 'demo-profile',
      name: '主力机场 · 季度订阅',
      kind: ProfileKind.subscription,
      updatedAt: DateTime(2026, 12, 3, 9, 30),
      nodes: [
        ProxyNode(
          tag: 'HK-01 香港',
          protocol: 'vless',
          server: 'hk01.example.net',
          serverPort: 443,
          tlsEnabled: true,
          realityEnabled: true,
        ),
        ProxyNode(
          tag: 'JP-02 东京',
          protocol: 'hysteria2',
          server: 'jp02.example.net',
          serverPort: 8443,
          tlsEnabled: true,
        ),
        ProxyNode(
          tag: 'SG-03 新加坡',
          protocol: 'trojan',
          server: 'sg03.example.net',
          serverPort: 443,
          tlsEnabled: true,
        ),
      ],
    );

Widget _app(Widget child, {required bool dark}) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: MeridianTheme.build(dark: dark),
      home: child,
    );

/// 测试用临时目录。
///
/// 不能用字面量 `/tmp/...`：在 Windows 上 Dart 进程会把它解析成
/// `C:	mp\...`，目录不存在时会让 initialize 里的目录创建挂住。
String _tmpDir(String name) {
  final dir = Directory('${Directory.systemTemp.path}/merdian_test_$name');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir.path;
}

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  late AppController controller;

  setUpAll(() async {
    await _register(_sansFamilies, _cjkFonts);
    final icons = _iconFontPaths();
    if (icons.isNotEmpty) {
      await _register(const ['MaterialIcons'], icons);
    }

    final dir = _tmpDir('android');
    final storage = StorageService(overrideBaseDir: dir);
    await storage.saveProfiles([_demoProfile()]);
    await storage.saveActiveProfileId('demo-profile');
    final settings = await storage.loadSettings();
    await storage.saveSettings(
      settings.copyWith(
        enginePreference: EngineDriverPreference.externalProcess,
      ),
    );

    controller = AppController(
      storage: StorageService(overrideBaseDir: dir),
    );
    await controller.initialize();
  });

  tearDownAll(() => controller.dispose());

  // 每个用例结束后恢复平台判定，避免污染其他测试。
  tearDown(() => AppSettings.debugPlatformOverride = null);

  group('移动断点判定', () {
    testWidgets('手机宽度走底部导航布局', (tester) async {
      _setSize(tester, _phone);
      await tester.pumpWidget(_app(MeridianShell(controller: controller), dark: false));
      await tester.pumpAndSettle();

      // 移动端标志：底部 NavigationBar 存在。
      expect(find.byType(NavigationBar), findsOneWidget);
      // 桌面侧边栏不应出现。
      expect(find.text('运行监控'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('平板宽度同样落在移动布局（<820 断点）', (tester) async {
      _setSize(tester, _tablet);
      await tester.pumpWidget(_app(MeridianShell(controller: controller), dark: false));
      await tester.pumpAndSettle();

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('桌面宽度不渲染底部导航', (tester) async {
      _setSize(tester, const Size(1280, 900));
      await tester.pumpWidget(_app(MeridianShell(controller: controller), dark: false));
      await tester.pumpAndSettle();

      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('运行监控'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('移动布局不溢出', () {
    testWidgets('412x915 底部导航恰好四项高频入口', (tester) async {
      _setSize(tester, _phone);
      await tester.pumpWidget(_app(MeridianShell(controller: controller), dark: false));
      await tester.pumpAndSettle();

      final bar = find.byType(NavigationBar);
      expect(bar, findsOneWidget);

      // 恰好 4 个 destination：控制台/策略组/配置/工具。
      for (final label in const ['控制台', '策略组', '配置', '工具']) {
        expect(
          find.descendant(of: bar, matching: find.text(label)),
          findsWidgets,
          reason: '底部导航缺少 $label',
        );
      }
      for (final label in const ['日志', '路由', '模板与部署', '设置']) {
        expect(
          find.descendant(of: bar, matching: find.text(label)),
          findsNothing,
          reason: '底部导航不应再出现 $label',
        );
      }
      expect(
        tester.widget<NavigationBar>(bar).destinations.length,
        4,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('360x800 最窄安卓机不溢出', (tester) async {
      _setSize(tester, _smallPhone);
      await tester.pumpWidget(_app(MeridianShell(controller: controller), dark: false));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('手机宽度下逐个切页都不报错', (tester) async {
      AppSettings.debugPlatformOverride = TargetPlatform.android;
      _setSize(tester, _phone);
      await tester.pumpWidget(_app(MeridianShell(controller: controller), dark: false));
      await tester.pumpAndSettle();

      final bar = find.byType(NavigationBar);
      for (final label in const ['策略组', '配置', '工具', '控制台']) {
        await tester.tap(find.descendant(of: bar, matching: find.text(label)).first);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '切到 $label 时抛异常');
      }
      // 工具页收纳了二级入口。
      await tester.tap(find.descendant(of: bar, matching: find.text('工具')).first);
      await tester.pumpAndSettle();
      expect(find.text('诊断与监控'), findsOneWidget);
      expect(find.text('核心版本信息'), findsOneWidget);
    });
  });

  group('安卓平台分支', () {
    setUp(() => AppSettings.debugPlatformOverride = TargetPlatform.android);

    test('移动端宿主判定为真', () {
      expect(AppSettings.isMobileHost, isTrue);
      expect(AppSettings.effectiveMobilePlatform, TargetPlatform.android);
      expect(const AppSettings().isMobilePlatform, isTrue);
    });

    testWidgets('安卓端首页不显示桌面系统代理开关文案', (tester) async {
      _setSize(tester, _phone);
      await tester.pumpWidget(_app(
        Scaffold(
          body: DashboardScreen(
            controller: controller,
            onOpenNodes: () {},
            onOpenProfiles: () {},
          ),
        ),
        dark: false,
      ));
      await tester.pumpAndSettle();

      // 移动端提示语为「VPN 自动注入」，桌面端为「HTTP / SOCKS5 :7890」
      expect(find.textContaining('VPN 自动注入'), findsOneWidget);
      expect(find.textContaining('HTTP / SOCKS5'), findsNothing);
      // TUN 在移动端显示为三层隧道接管
      expect(find.textContaining('三层隧道接管'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('安卓端设置页切换为移动视图', (tester) async {
      _setSize(tester, _phone);
      await tester.pumpWidget(_app(
        Scaffold(body: SettingsScreen(controller: controller)),
        dark: false,
      ));
      await tester.pumpAndSettle();

      // 移动端隐藏桌面专属的引擎/动态库路径选择
      expect(find.textContaining('内嵌 Go 核心'), findsNothing);
      expect(find.textContaining('外部 sing-box 进程'), findsNothing);
      // 只读内核摘要替代下载/替换入口。
      expect(find.text('移动端内核（只读）'), findsOneWidget);
      expect(find.text('管理内核版本'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('360×800 设置页与 DNS 归口提示不溢出', (tester) async {
      _setSize(tester, _smallPhone);
      await tester.pumpWidget(_app(
        Scaffold(body: SettingsScreen(controller: controller)),
        dark: false,
      ));
      await tester.pumpAndSettle();

      expect(find.text('前往路由与 DNS 设置'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('360×800 工具页进入全部二级页面不溢出且不出现重复标题', (tester) async {
      _setSize(tester, _smallPhone);
      await tester.pumpWidget(
        _app(MeridianShell(controller: controller), dark: false),
      );
      await tester.pumpAndSettle();

      // 首页不再堆叠重复的底部端口胶囊与流量图五连指标条。
      expect(find.text('实时下行'), findsNothing);
      expect(find.text('并发连接'), findsNothing);
      expect(find.textContaining('Clash API 127.0.0.1'), findsNothing);

      // 进入「工具」并逐个打开二级页面（AppBar 已展示标题，页面内不再重复大标题）。
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('工具'),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(find.text('实时连接'), findsNothing);
      expect(find.text('DNS 查询'), findsNothing);
      for (final entry in const [
        '请求',
        '内核日志',
        '路由与 DNS',
        '规则集',
        'Sub-Store',
        '设置',
      ]) {
        final tile = find.text(entry).first;
        await tester.ensureVisible(tile);
        await tester.tap(tile);
        await tester.pumpAndSettle();
        // AppBar 里有且仅有一个标题，不再在正文顶部重复渲染同名大标题。
        expect(
          find.descendant(of: find.byType(AppBar), matching: find.text(entry)),
          findsOneWidget,
          reason: '二级页面 $entry 应在 AppBar 显示标题',
        );
        expect(tester.takeException(), isNull, reason: '二级页面 $entry 在 360×800 溢出');
        // 路由页额外校验「路由」页签滚动与绕过开关不溢出。
        if (entry == '路由与 DNS') {
          await tester.tap(find.text('路由').first);
          await tester.pumpAndSettle();
          expect(find.textContaining('绕过局域网与中国大陆地址'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
    });

    test('注入 iOS 也应判定为移动端', () {
      AppSettings.debugPlatformOverride = TargetPlatform.iOS;
      expect(AppSettings.isMobileHost, isTrue);
      expect(AppSettings.effectiveMobilePlatform, TargetPlatform.iOS);
    });

    test('注入桌面平台时不走移动分支', () {
      AppSettings.debugPlatformOverride = TargetPlatform.windows;
      expect(AppSettings.isMobileHost, isFalse);
      expect(AppSettings.effectiveMobilePlatform, isNull);
      expect(const AppSettings().isMobilePlatform, isFalse);
    });

    test('resolvedSubStoreRemoteUrl 支持合服直连与官方前端拼接', () {
      const merged = AppSettings(
        substoreRemoteUrl: 'http://192.168.1.10:3001',
        substoreRemoteUseOfficialUi: false,
      );
      expect(merged.resolvedSubStoreRemoteUrl, 'http://192.168.1.10:3001');

      const apiOnly = AppSettings(
        substoreRemoteUrl: 'https://api.example.com/secret',
        substoreRemoteUseOfficialUi: true,
      );
      expect(
        apiOnly.resolvedSubStoreRemoteUrl,
        'https://sub-store.vercel.app/?api=https%3A%2F%2Fapi.example.com%2Fsecret',
      );
    });
  });
}
