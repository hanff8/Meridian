import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/main.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/shell/meridian_shell.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

import 'support/ui_fonts.dart';

AppController _controller() => AppController(
  storage: StorageService(overrideBaseDir: '/tmp/merdian-font-theme-test'),
);

void main() {
  setUpAll(loadSystemFonts);

  for (final dark in [false, true]) {
    test('MeridianTheme.build(dark: $dark) 的文字样式统一使用 MeridianSans', () {
      final theme = MeridianTheme.build(dark: dark);
      expect(theme.textTheme.bodyMedium?.fontFamily, 'MeridianSans');
      final styles = <String, TextStyle?>{
        'titleLarge': theme.textTheme.titleLarge,
        'titleMedium': theme.textTheme.titleMedium,
        'titleSmall': theme.textTheme.titleSmall,
        'bodyLarge': theme.textTheme.bodyLarge,
        'bodyMedium': theme.textTheme.bodyMedium,
        'bodySmall': theme.textTheme.bodySmall,
        'labelLarge': theme.textTheme.labelLarge,
        'labelMedium': theme.textTheme.labelMedium,
        'labelSmall': theme.textTheme.labelSmall,
      };
      styles.forEach((name, style) {
        expect(style, isNotNull, reason: name);
        expect(style!.fontFamily, 'MeridianSans', reason: name);
        expect(
          style.fontFamilyFallback,
          isNotEmpty,
          reason: '$name 需要保留回退链',
        );
      });
    });
  }

  testWidgets('桌面侧边栏导航文字保留 MeridianSans 字体族', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = _controller();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: MeridianTheme.build(dark: false),
        home: MeridianShell(controller: controller),
      ),
    );
    await tester.pump();

    final label = find.text('策略组');
    expect(label, findsWidgets);
    final styled = find.ancestor(
      of: label.first,
      matching: find.byType(AnimatedDefaultTextStyle),
    );
    expect(styled, findsWidgets);
    final style = tester.widget<AnimatedDefaultTextStyle>(styled.first).style;
    expect(style.fontFamily, 'MeridianSans');
    expect(style.fontSize, 13.5);

    final rendered = tester.widget<RichText>(
      find
          .descendant(of: styled.first, matching: find.byType(RichText))
          .first,
    );
    expect(rendered.text.style?.fontFamily, 'MeridianSans');
  });

  testWidgets('MeridianApp 固定 zh-CN 区域设置且不触发本地化异常', (tester) async {
    final controller = _controller();
    addTearDown(controller.dispose);

    await tester.pumpWidget(MeridianApp(controller: controller));
    await tester.pump();

    expect(tester.takeException(), isNull);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.locale, const Locale('zh', 'CN'));
    expect(app.supportedLocales, contains(const Locale('zh', 'CN')));
    expect(app.supportedLocales, contains(const Locale('en', 'US')));
    final context = tester.element(find.byType(Scaffold).first);
    expect(Localizations.localeOf(context), const Locale('zh', 'CN'));
    expect(
      Localizations.of<MaterialLocalizations>(context, MaterialLocalizations),
      isNotNull,
    );

    // 卸载应用，让 AppLifecycleListener / ProcessSignalGuard 释放。
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('pubspec 中 MeridianSans 声明的字体文件存在且是 TrueType（非 CFF）', () {
    final lines = File('pubspec.yaml').readAsLinesSync();
    final start = lines.indexWhere((l) => l.contains('family: MeridianSans'));
    expect(start, isNonNegative, reason: 'pubspec 必须声明 MeridianSans');

    final assets = <String>[];
    for (var i = start + 1; i < lines.length; i++) {
      final line = lines[i];
      if (line.trim().startsWith('- family:')) break;
      final m = RegExp(r'asset:\s*(\S+)').firstMatch(line);
      if (m != null) assets.add(m.group(1)!);
    }
    expect(assets, isNotEmpty);

    for (final path in assets) {
      final file = File(path);
      expect(file.existsSync(), isTrue, reason: '$path 不存在');
      expect(path.endsWith('.ttf'), isTrue, reason: '$path 应为 .ttf');
      final head = file.openSync()
        ..setPositionSync(0);
      final bytes = head.readSync(4);
      head.closeSync();
      expect(bytes, <int>[0x00, 0x01, 0x00, 0x00], reason: '$path 不是 TrueType');
    }
  });
}
