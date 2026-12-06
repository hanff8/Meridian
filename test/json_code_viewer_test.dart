import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/json_code_viewer.dart';

const String _sampleJson = '''{
  "log": {"level": "info", "timestamp": true},
  "outbounds": [
    {"type": "selector", "tag": "proxy", "outbounds": ["auto", "{all}"]},
    {"type": "direct", "tag": "direct"}
  ],
  "enabled": true,
  "count": 3,
  "empty": null
}''';

Widget _app(Widget child) {
  return MaterialApp(
    theme: MeridianTheme.build(dark: false),
    home: Scaffold(
      body: Padding(padding: const EdgeInsets.all(16), child: child),
    ),
  );
}

void main() {
  testWidgets('渲染行号、语法高亮与模板占位符', (tester) async {
    await tester.pumpWidget(_app(const JsonCodeViewer(json: _sampleJson)));

    expect(find.text('1'), findsOneWidget, reason: '应显示行号');
    expect(find.textContaining('"outbounds"', findRichText: true), findsWidgets);
    expect(find.textContaining('{all}', findRichText: true), findsWidgets);
    expect(find.textContaining('null', findRichText: true), findsWidgets);
    expect(find.byTooltip('全部展开'), findsOneWidget);
    expect(find.byTooltip('全部折叠'), findsOneWidget);
  });

  testWidgets('全部折叠显示摘要，全部展开恢复内容', (tester) async {
    await tester.pumpWidget(_app(const JsonCodeViewer(json: _sampleJson)));

    await tester.tap(find.byTooltip('全部折叠'));
    await tester.pumpAndSettle();

    expect(find.textContaining('… ', findRichText: true), findsWidgets);
    expect(
      find.textContaining('"enabled"', findRichText: true),
      findsNothing,
      reason: '根块折叠后内部行应隐藏',
    );

    await tester.tap(find.byTooltip('全部展开'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('"enabled"', findRichText: true),
      findsWidgets,
      reason: '展开后内容应恢复',
    );
  });

  testWidgets('点击折叠箭头可折叠单个块', (tester) async {
    await tester.pumpWidget(_app(const JsonCodeViewer(json: _sampleJson)));

    final arrows = find.text('▾');
    expect(arrows, findsWidgets);
    await tester.tap(arrows.first);
    await tester.pumpAndSettle();

    expect(find.text('▸'), findsWidgets);
    expect(find.textContaining('… ', findRichText: true), findsWidgets);
  });

  testWidgets('非法 JSON 优雅回退为纯文本', (tester) async {
    await tester.pumpWidget(_app(const JsonCodeViewer(json: '{ not json')));

    expect(find.textContaining('不是合法 JSON'), findsOneWidget);
    expect(
      find.textContaining('not json', findRichText: true),
      findsOneWidget,
      reason: '原文仍应可读',
    );
    expect(find.byTooltip('全部折叠'), findsOneWidget);
  });

  testWidgets('空文本显示占位提示', (tester) async {
    await tester.pumpWidget(_app(const JsonCodeViewer(json: '   ')));

    expect(find.text('（暂无 JSON 内容）'), findsOneWidget);
  });

  testWidgets('JsonSyntaxEditingController 保留完整文本并分色', (tester) async {
    final controller = JsonSyntaxEditingController(
      text: '{\n  "tag": "proxy",\n  "outbounds": ["{all}"],\n'
          '  "port": 8080,\n  "enabled": true,\n  "empty": null\n}',
    );
    await tester.pumpWidget(_app(TextField(controller: controller)));

    final context = tester.element(find.byType(TextField));
    final span = controller.buildTextSpan(
      context: context,
      style: const TextStyle(),
      withComposing: false,
    );

    expect(span.toPlainText(), controller.text);

    final colors = <Color>{};
    span.visitChildren((child) {
      if (child is TextSpan && child.style?.color != null) {
        colors.add(child.style!.color!);
      }
      return true;
    });
    expect(colors.length, greaterThanOrEqualTo(3), reason: 'Key / 字符串 / 数字等应分色');

    // 文本、样式与主题未变时，重复 buildTextSpan 命中缓存返回同一实例。
    final cachedSpan = controller.buildTextSpan(
      context: context,
      style: const TextStyle(),
      withComposing: false,
    );
    expect(identical(span, cachedSpan), isTrue, reason: '相同内容应复用已缓存的 TextSpan');

    // 文本变化后缓存失效并重新生成。
    controller.text = '{"tag": "updated"}';
    final updatedSpan = controller.buildTextSpan(
      context: context,
      style: const TextStyle(),
      withComposing: false,
    );
    expect(identical(span, updatedSpan), isFalse);
    expect(updatedSpan.toPlainText(), '{"tag": "updated"}');

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('JsonSyntaxEditingController 超长 JSON 退回单段纯文本避免卡顿', (tester) async {
    final longJson = '{"data": "${'a' * 120}"}';
    final controller = JsonSyntaxEditingController(
      text: longJson,
      maxHighlightLength: 64,
    );
    await tester.pumpWidget(_app(TextField(controller: controller)));

    final context = tester.element(find.byType(TextField));
    final span = controller.buildTextSpan(
      context: context,
      style: const TextStyle(),
      withComposing: false,
    );

    expect(span.toPlainText(), longJson);
    expect(span.children, isNull, reason: '超过上限应退回单段 TextSpan');

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('JsonCodeViewer 对超长 JSON 虚拟化渲染且折叠摘要准确', (tester) async {
    final items = List.generate(
      400,
      (i) => '    {"type": "direct", "tag": "node-$i"}',
    ).join(',\n');
    final largeJson = '{\n  "outbounds": [\n$items\n  ]\n}';

    await tester.pumpWidget(
      _app(
        JsonCodeViewer(
          json: largeJson,
          maxHeight: 260,
          isPreformatted: true,
        ),
      ),
    );

    // 虚拟化：首屏只渲染可见窗口附近的行，不会一次性把第 399 个节点建出来。
    expect(find.textContaining('"node-0"', findRichText: true), findsWidgets);
    expect(
      find.textContaining('"node-399"', findRichText: true),
      findsNothing,
      reason: '大 JSON 应按需虚拟化渲染，不在首屏 eager 构建全部行',
    );

    // 全部折叠应快速折叠整个根节点，并保留单趟 O(N) 算出的折叠摘要。
    await tester.tap(find.byTooltip('全部折叠'));
    await tester.pumpAndSettle();
    expect(find.textContaining('… ', findRichText: true), findsWidgets);
    expect(find.textContaining('"node-0"', findRichText: true), findsNothing);

    await tester.tap(find.byTooltip('全部展开'));
    await tester.pumpAndSettle();
    expect(find.textContaining('"node-0"', findRichText: true), findsWidgets);
  });
}
