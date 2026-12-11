import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/engine/ffi_engine.dart';
import 'package:meridian/core/engine/subprocess_engine.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/connections_screen.dart';
import 'package:meridian/ui/screens/core_download_screen.dart';
import 'package:meridian/ui/screens/dashboard_screen.dart';
import 'package:meridian/ui/screens/logs_screen.dart';
import 'package:meridian/ui/screens/nodes_screen.dart';
import 'package:meridian/ui/screens/profiles_screen.dart';
import 'package:meridian/ui/screens/routing_screen.dart';
import 'package:meridian/ui/screens/settings_screen.dart';
import 'package:meridian/ui/screens/substore_screen.dart';
import 'package:meridian/ui/screens/template_deploy_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

/// 页面视觉回归测试。
///
/// 每个页面在浅色与深色主题下各渲染一张基准图，输出到
/// `test/golden/pages/<page>_<theme>.png`。布局、间距、字号、配色或
/// 文案的意外变化都会让对应用例失败。
///
/// 有意改动 UI 后重建基准图：
///   flutter test test/ui_snapshot_test.dart --update-goldens

/// flutter test 环境只有测量用的测试字体，汉字会画成方块。
/// 这里把系统字体注册到主题实际引用的家族名下，让基准图可读。
const _cjkFonts = <String>[
  r'C:\Windows\Fonts\NotoSansSC-VF.ttf',
  r'C:\Windows\Fonts\msyh.ttc',
  r'C:\Windows\Fonts\Deng.ttf',
];

/// 每个页面在两种主题下各用一份独立目录，避免互相污染。
const _caseDirs = <String>[
  'dashboard_light',
  'dashboard_dark',
  'nodes_light',
  'nodes_dark',
  'profiles_light',
  'profiles_dark',
  'connections_light',
  'connections_dark',
  'logs_light',
  'logs_dark',
  'routing_light',
  'routing_dark',
  'settings_light',
  'settings_dark',
  'template_deploy_light',
  'template_deploy_dark',
  'substore_light',
  'substore_dark',
  'core_download_light',
  'core_download_dark',
  'narrow_light',
  'android_light',
  'android_dark',
];

const _monoFonts = <String>[
  r'C:\Windows\Fonts\consola.ttf',
  r'C:\Windows\Fonts\consolab.ttf',
];

/// 日志页的每一行都带 `HH:mm:ss` 时间戳，而 controller 初始化时会写入
/// “当前时间”的启动日志。跨天 / 跨秒运行时这几列像素必然不同，属于
/// 噪声而非回归。给日志页放宽到 0.5% 的像素容差，其余页面仍严格比对。
class _TolerantGoldenComparator extends LocalFileComparator {
  _TolerantGoldenComparator(super.testFile);

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    if (!golden.path.contains('logs_')) {
      return super.compare(imageBytes, golden);
    }
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      await getGoldenBytes(golden),
    );
    if (result.passed || result.diffPercent <= 0.005) {
      return true;
    }
    throw FlutterError(
      'Golden "$golden": ${(result.diffPercent * 100).toStringAsFixed(2)}% '
      'pixels differ, above the 0.5% tolerance for log timestamps.',
    );
  }
}

/// 图标字体来自 Flutter SDK 自带的 MaterialIcons 文件。
/// 不注册的话所有 Icon 都会画成方块。
List<String> _iconFontPaths() {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '';
  final candidates = <String>[
    if (flutterRoot.isNotEmpty)
      '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    if (flutterRoot.isNotEmpty)
      '$flutterRoot/bin/cache/dart-sdk/bin/resources/devtools/assets/fonts/MaterialIcons-Regular.otf',
    r'E:\MyDevEnv\flutter\bin\cache\artifacts\material_fonts\MaterialIcons-Regular.otf',
    r'E:\MyDevEnv\flutter\bin\cache\dart-sdk\bin\resources\devtools\assets\fonts\MaterialIcons-Regular.otf',
  ];
  return candidates.where((p) => File(p).existsSync()).toList();
}

/// 主题里 sans 家族会回退到这些名字，正文则走默认家族，
/// 所以全部注册同一份中文字体。
const _sansFamilies = <String>[
  'Roboto',
  'Segoe UI',
  'Microsoft YaHei UI',
  'Microsoft YaHei',
  'Noto Sans CJK SC',
  'Noto Sans SC',
  'sans-serif',
];

const _monoFamilies = <String>[
  'Consolas',
  'JetBrains Mono',
  'Menlo',
  'monospace',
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

Future<void> _loadSystemFonts() async {
  await _register(_sansFamilies, _cjkFonts);
  await _register(_monoFamilies, _monoFonts);
  final icons = _iconFontPaths();
  if (icons.isNotEmpty) {
    await _register(const ['MaterialIcons'], icons);
  }
}

/// 构造一份有内容的配置，让节点页、订阅页、首页不是空态。
ProfileEntry _demoProfile() {
  const nodes = <ProxyNode>[
    ProxyNode(
      tag: 'HK-01 香港 IEPL',
      protocol: 'vless',
      server: 'hk01.example.net',
      serverPort: 443,
      tlsEnabled: true,
      realityEnabled: true,
    ),
    ProxyNode(
      tag: 'JP-02 东京 BGP',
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
    ProxyNode(
      tag: 'US-04 洛杉矶',
      protocol: 'vmess',
      server: 'us04.example.net',
      serverPort: 443,
    ),
    ProxyNode(
      tag: 'TW-05 台北',
      protocol: 'tuic',
      server: 'tw05.example.net',
      serverPort: 443,
    ),
    ProxyNode(
      tag: 'KR-06 首尔',
      protocol: 'shadowsocks',
      server: 'kr06.example.net',
      serverPort: 8388,
    ),
  ];

  return ProfileEntry(
    id: 'demo-profile',
    name: '主力机场 · 季度订阅',
    kind: ProfileKind.subscription,
    updatedAt: DateTime(2026, 12, 3, 9, 30),
    subscriptionUrl: 'https://example.com/api/v1/client/subscribe?token=xxx',
    nodes: nodes,
    selectedOutboundTag: 'auto',
    quota: const SubscriptionQuota(
      uploadBytes: 42 * 1024 * 1024 * 1024,
      downloadBytes: 178 * 1024 * 1024 * 1024,
      totalBytes: 500 * 1024 * 1024 * 1024,
      // 2027-01-01 12:00:00 UTC：在 UTC 与 UTC+8 均格式化为 2027-01-01，
      // 避免 GitHub Actions（UTC）与本机（UTC+8）日期差一天导致 golden 失败。
      expireEpochSec: 1798804800,
    ),
  );
}

/// 预先写入配置与选中的配置项。
///
/// 注意：不能调用 `AppController.initialize()`。`testWidgets` 运行在
/// fake-async 时区里，真实文件 IO 和 `Isolate.run` 不会推进，initialize
/// 会永久挂起。所以这里只在**测试体外**（`setUpAll` 里）把存储写好，
/// 页面本身靠 controller 的懒加载 getter 渲染。
Future<void> _seedStorage(String dir) async {
  final storage = StorageService(overrideBaseDir: dir);
  await storage.saveProfiles([_demoProfile()]);
  await storage.saveActiveProfileId('demo-profile');
}

Future<void> _ensureSeeded(String dir) async {
  if (File('$dir/profiles.json').existsSync()) return;
  await _seedStorage(dir);
}

/// 预先建好的 controller，key 与页面名对应。
///
/// `_profiles` 是纯内存字段，只能由 `initialize()` 填入，而 initialize
/// 在 fake-async 里跑不完。所以统一在 `setUpAll`（真实异步环境）里
/// 初始化好，测试体内直接拿去渲染。
final _controllers = <String, AppController>{};

Future<AppController> _buildController(String dir) async {
  final storage = StorageService(overrideBaseDir: dir);
  final settings = await storage.loadSettings();
  await storage.saveSettings(
    settings.copyWith(enginePreference: EngineDriverPreference.externalProcess),
  );
  final controller = AppController(
    storage: StorageService(overrideBaseDir: dir),
  );
  await controller.initialize();
  return controller;
}

/// 测试用临时目录。
///
/// 不能用字面量 `/tmp/...`：在 Windows 上 Dart 进程会把它解析成
/// `C:	mp\...`，目录不存在时会让 initialize 里的目录创建挂住。
String _tmpDir(String name) {
  final dir = Directory('${Directory.systemTemp.path}/merdian_test_$name');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir.path;
}

Widget _wrap(Widget page, {required bool dark}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: MeridianTheme.build(dark: dark),
    home: Scaffold(body: page),
  );
}

void main() {
  setUpAll(() async {
    AppController.debugAppMemoryBytesOverride = 96 * 1024 * 1024;
    FfiSingBoxEngine.debugSimulateMissingLibrary = true;
    SubprocessSingBoxEngine.debugSimulateMissingBinary = true;
    goldenFileComparator = _TolerantGoldenComparator(
      Uri.file('${Directory.current.path}/test/ui_snapshot_test.dart'),
    );
    await _loadSystemFonts();
    // 文件 IO 与 initialize 必须在测试体外完成：
    // testWidgets 的 fake-async 不推进真实 IO / Isolate。
    for (final name in _caseDirs) {
      final dir = _tmpDir(name);
      await _ensureSeeded(dir);
      _controllers[name] = await _buildController(dir);
    }
  });

  tearDownAll(() {
    AppController.debugAppMemoryBytesOverride = null;
    FfiSingBoxEngine.debugSimulateMissingLibrary = false;
    SubprocessSingBoxEngine.debugSimulateMissingBinary = false;
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    _controllers.clear();
  });

  final pages = <String, Widget Function(AppController)>{
    'dashboard': (c) => DashboardScreen(
          controller: c,
          onOpenNodes: () {},
          onOpenProfiles: () {},
        ),
    'nodes': (c) => NodesScreen(controller: c),
    'profiles': (c) => ProfilesScreen(controller: c),
    'connections': (c) => ConnectionsScreen(controller: c),
    'logs': (c) => LogsScreen(controller: c),
    'routing': (c) => RoutingScreen(controller: c),
    'settings': (c) => SettingsScreen(controller: c),
    'template_deploy': (c) => TemplateDeployScreen(controller: c),
    'substore': (c) => SubStoreScreen(controller: c),
    'core_download': (c) => CoreDownloadScreen(controller: c),
  };

  for (final entry in pages.entries) {
    for (final dark in const [false, true]) {
      final themeName = dark ? 'dark' : 'light';
      testWidgets('${entry.key} renders ($themeName)', (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final controller = _controllers['${entry.key}_$themeName']!;

        // 设置页的「内嵌动态库 / 外部可执行文件」状态行会进 golden，而真实探测
        // 结果取决于开发机上有没有 native/*/boxcore.dll 或托管核心。不钉死就
        // 「有库的机器红、没库的机器绿」。基准图拍的是「未找到」，这里照此模拟。
        FfiSingBoxEngine.debugSimulateMissingLibrary = true;
        SubprocessSingBoxEngine.debugSimulateMissingBinary = true;
        addTearDown(() {
          FfiSingBoxEngine.debugSimulateMissingLibrary = false;
          SubprocessSingBoxEngine.debugSimulateMissingBinary = false;
        });

        await tester.pumpWidget(_wrap(entry.value(controller), dark: dark));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('golden/pages/${entry.key}_$themeName.png'),
        );
      });
    }
  }

  testWidgets('narrow viewport keeps dashboard stacked without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(760, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final controller = _controllers['narrow_light']!;

    await tester.pumpWidget(_wrap(
      DashboardScreen(
        controller: controller,
        onOpenNodes: () {},
        onOpenProfiles: () {},
      ),
      dark: false,
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('golden/pages/dashboard_narrow_light.png'),
    );
  });

  // 安卓手机竖屏（412x915，Pixel 7 逻辑尺寸）的整体外观，
  // 覆盖底部导航 + 上下堆叠布局这一组合。
  for (final dark in const [false, true]) {
    final themeName = dark ? 'dark' : 'light';
    testWidgets('android phone shell renders ($themeName)', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final controller = _controllers['android_$themeName']!;

      await tester.pumpWidget(_wrap(
        Scaffold(body: DashboardScreen(
          controller: controller,
          onOpenNodes: () {},
          onOpenProfiles: () {},
        )),
        dark: dark,
      ));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('golden/pages/android_$themeName.png'),
      );
    });
  }
}
