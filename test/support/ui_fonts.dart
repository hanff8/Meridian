import 'dart:io';

import 'package:flutter/services.dart';

/// flutter test 环境只有测量用的测试字体，汉字会画成方块。
/// 这里优先注册仓库内置的 Sarasa UI SC（带 hinting 的 TrueType）静态字重，
/// 缺失时回退系统字体，保持测试与 Golden 渲染同实机字体一致。
const _bundledSansFonts = <String>[
  'assets/fonts/SarasaUiSC-Regular.ttf',
  'assets/fonts/SarasaUiSC-SemiBold.ttf',
  'assets/fonts/SarasaUiSC-Bold.ttf',
];

const _cjkFonts = <String>[
  r'C:\Windows\Fonts\Noto Sans SC (TrueType).otf',
  r'C:\Windows\Fonts\NotoSansSC-VF.ttf',
  r'C:\Windows\Fonts\msyh.ttc',
  r'C:\Windows\Fonts\Deng.ttf',
];

const _monoFonts = <String>[
  r'C:\Windows\Fonts\consola.ttf',
  r'C:\Windows\Fonts\consolab.ttf',
];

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
  'MeridianSans',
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
  final loadedBytes = <Uint8List>[];
  for (final path in paths) {
    final file = File(path);
    if (!file.existsSync()) continue;
    loadedBytes.add(await file.readAsBytes());
  }
  if (loadedBytes.isEmpty) return;
  for (final family in families) {
    final loader = FontLoader(family);
    for (final bytes in loadedBytes) {
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
}

Future<void> loadSystemFonts() async {
  final bundled = _bundledSansFonts.where((p) => File(p).existsSync()).toList();
  if (bundled.isNotEmpty) {
    await _register(_sansFamilies, bundled);
  } else {
    final fallback = _cjkFonts.where((p) => File(p).existsSync()).take(1).toList();
    await _register(_sansFamilies, fallback);
  }
  await _register(_monoFamilies, _monoFonts);
  final icons = _iconFontPaths();
  if (icons.isNotEmpty) {
    await _register(const ['MaterialIcons'], icons);
  }
}
