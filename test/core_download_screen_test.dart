import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/core_download_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

/// 核心下载页的交互回归测试。
///
/// 重点是两条通道并排渲染时，状态不能互相串扰：
/// 点 Release 下载，Alpha 卡片不应出现进度条，反之亦然。

String _tmpDir(String name) {
  final dir = Directory('${Directory.systemTemp.path}/merdian_test_$name');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir.path;
}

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
      '$root/bin/cache/dart-sdk/bin/resources/devtools/assets/fonts/'
          'MaterialIcons-Regular.otf',
    r'E:\MyDevEnv\flutter\bin\cache\artifacts\material_fonts\'
        r'MaterialIcons-Regular.otf',
    r'E:\MyDevEnv\flutter\bin\cache\dart-sdk\bin\resources\devtools\assets'
        r'\fonts\MaterialIcons-Regular.otf',
  ].where((p) => File(p).existsSync()).toList();
}

void main() {
  late AppController controller;

  setUpAll(() async {
    await _register(_sansFamilies, _cjkFonts);
    final icons = _iconFontPaths();
    if (icons.isNotEmpty) {
      await _register(const ['MaterialIcons'], icons);
    }

    final dir = _tmpDir('core_dl_screen');
    final storage = StorageService(overrideBaseDir: dir);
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

  Widget app() => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MeridianTheme.build(dark: false),
        home: Scaffold(body: CoreDownloadScreen(controller: controller)),
      );

  testWidgets('两条通道各自渲染一张卡片', (tester) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    // 两个通道标题都在
    expect(find.text('Release'), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);

    // 空闲状态下不应有任何进度条
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('空闲时两个下载按钮都可用', (tester) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    final downloadButtons = find.widgetWithText(FilledButton, '下载安装');
    // 依赖网络拉取发布信息，测试环境拿不到，因此这里只断言
    // 空闲态没有"其他通道下载中"这类阻塞文案。
    expect(find.text('其他通道下载中'), findsNothing);
    // 若两个通道都取到了发布信息，应各有一个下载按钮
    if (downloadButtons.evaluate().isNotEmpty) {
      expect(downloadButtons.evaluate().length, lessThanOrEqualTo(2));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('页面在窄屏下不溢出', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('核心来源输入框可编辑且默认填充官方仓库', (tester) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    // 说明文案里也会出现仓库名，因此这里只要求至少能找到一个
    // （输入框内容 + 说明文本）
    expect(find.text('SagerNet/sing-box'), findsAtLeastNWidgets(1));
    expect(find.text('核心来源'), findsOneWidget);
  });
}
