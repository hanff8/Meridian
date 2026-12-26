import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/core/util/structured_log_parser.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/logs_screen.dart';
import 'package:meridian/ui/theme/meridian_glass.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/meridian_dialog.dart';
import 'package:meridian/ui/widgets/structured_log_widgets.dart';

const String _hkTag = '🇭🇰 香港 | HK 01';

CoreLogEntry _entry(
  int seq,
  String message, {
  String level = 'info',
  String source = 'sing-box',
}) {
  return CoreLogEntry(
    sequence: seq,
    timestamp: DateTime(2026, 12, 6, 17, 30, 0),
    level: level,
    message: message,
    source: source,
  );
}

/// 两个会话（1001 走代理、2002 直连）交错的真实 sing-box 日志 + 一条纯文本日志。
List<CoreLogEntry> _sampleEntries() => [
  _entry(
    1,
    '[1001 0ms] inbound/mixed[mixed-in]: inbound connection from 127.0.0.1:50000',
  ),
  _entry(2, '[1001 1ms] dns: lookup domain github.com', level: 'debug'),
  _entry(
    3,
    '[1001 2ms] router: match[3] domain_suffix=github.com => route(🚀 Proxy)',
  ),
  _entry(
    4,
    '[1001 30ms] outbound/vless[$_hkTag]: outbound connection to github.com:443',
  ),
  _entry(
    5,
    '[2002 0ms] inbound/mixed[mixed-in]: inbound connection from 127.0.0.1:50001',
  ),
  _entry(6, '[2002 1ms] dns: lookup domain example.org', level: 'debug'),
  _entry(7, '[2002 2ms] router: match[1] domain_suffix=example.org => direct'),
  _entry(
    8,
    '[2002 3ms] outbound/direct[direct]: outbound connection to example.org:443',
  ),
  _entry(9, 'plain-line-09'),
];

Future<AppController> _makeController(
  WidgetTester tester,
  List<CoreLogEntry> entries,
) async {
  final dir = Directory(
    '${Directory.systemTemp.path}/meridian_logs_structured_'
    '${DateTime.now().microsecondsSinceEpoch}',
  )..createSync(recursive: true);
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  final ctrl = AppController(
    storage: StorageService(overrideBaseDir: dir.path),
  );
  addTearDown(ctrl.dispose);
  await tester.runAsync(() async {
    await ctrl.updateSettings(
      ctrl.settings.copyWith(
        logLevel: 'debug',
        enginePreference: EngineDriverPreference.externalProcess,
      ),
    );
  });
  for (final e in entries) {
    ctrl.coreLogs.add(e);
  }
  return ctrl;
}

Future<void> _pump(
  WidgetTester tester,
  AppController ctrl, {
  Size size = const Size(1280, 800),
  bool dark = false,
  bool glass = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  Widget app = MaterialApp(
    theme: MeridianTheme.build(dark: dark, liquidGlass: glass),
    home: Scaffold(body: LogsScreen(controller: ctrl)),
  );
  if (glass) {
    app = MeridianThemeStyleScope(
      visualStyle: AppVisualStyle.liquidGlass,
      glassBackdrop: LiquidGlassBackdrop.aurora,
      child: app,
    );
  }
  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

Finder _inDialog(Finder matching) =>
    find.descendant(of: find.byType(MeridianDialog), matching: matching);

String _pillText(WidgetTester tester, String key) {
  final text = find.descendant(of: _key(key), matching: find.byType(Text));
  return tester.widget<Text>(text.first).data ?? '';
}

void main() {
  group('结构化字段胶囊渲染', () {
    testWidgets('inbound / outbound / router / dns 行展示模块、标签、会话与去向胶囊', (
      tester,
    ) async {
      final ctrl = await _makeController(tester, _sampleEntries());
      await _pump(tester, ctrl);

      expect(find.text('9 条记录'), findsOneWidget);

      expect(_pillText(tester, 'logs-row-module-1'), 'inbound/mixed');
      expect(_pillText(tester, 'logs-row-module-2'), 'dns');
      expect(_pillText(tester, 'logs-row-module-3'), 'router');
      expect(_pillText(tester, 'logs-row-module-4'), 'outbound/vless');
      expect(_pillText(tester, 'logs-row-module-8'), 'outbound/direct');

      // emoji + CJK + 竖线标签完整保留。
      expect(_pillText(tester, 'logs-row-tag-4'), _hkTag);
      expect(_pillText(tester, 'logs-row-tag-1'), 'mixed-in');

      expect(_pillText(tester, 'logs-row-context-4'), '#1001 · 30ms');
      expect(_pillText(tester, 'logs-row-context-6'), '#2002 · 1ms');
      expect(_pillText(tester, 'logs-row-route-3'), '→ route(🚀 Proxy)');
      expect(_pillText(tester, 'logs-row-route-7'), '→ direct');

      // 正文为剥离前缀后的可读消息。
      expect(
        find.text('inbound connection from 127.0.0.1:50000'),
        findsOneWidget,
      );
      expect(find.text('lookup domain github.com'), findsOneWidget);
      expect(
        find.text('outbound connection to github.com:443'),
        findsOneWidget,
      );

      // 纯文本日志保持原样：无胶囊、无详情按钮。
      expect(find.text('plain-line-09'), findsOneWidget);
      expect(_key('logs-row-module-9'), findsNothing);
      expect(_key('logs-row-context-9'), findsNothing);
      expect(_key('logs-row-detail-9'), findsNothing);
      expect(_key('logs-row-detail-4'), findsOneWidget);

      // 性能约束：行内无 Opacity / 模糊 / 玻璃表面，仍是单个 SelectionArea。
      expect(find.byType(SelectionArea), findsOneWidget);
      expect(find.byType(SelectableText), findsNothing);
      expect(find.byType(MeridianGlassSurface), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(
        find.descendant(
          of: _key('logs-row-module-4'),
          matching: find.byType(Opacity),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('logModuleColors 按模块返回语义配色', (tester) async {
      const mc = MeridianColors.light;
      expect(logModuleColors('inbound', mc).fg, mc.accent);
      expect(logModuleColors('inbound', mc).bg, mc.accentSoft);
      expect(logModuleColors('outbound', mc).fg, mc.signalUp);
      expect(logModuleColors('outbound', mc).bg, mc.signalUpSoft);
      expect(logModuleColors('router', mc).fg, mc.accentEnd);
      expect(logModuleColors('dns', mc).fg, mc.warning);
      expect(logModuleColors('dns', mc).bg, mc.warningSoft);
      expect(logModuleColors('clash-api', mc).fg, mc.inkSecondary);
      expect(logModuleColors('network', mc).bg, mc.surfaceRecessed);
    });

    testWidgets('纯文本日志不显示模块 / 标签下拉', (tester) async {
      final ctrl = await _makeController(tester, [
        _entry(1, 'debug-line-01', level: 'debug'),
        _entry(2, 'info-line-02'),
      ]);
      await _pump(tester, ctrl);
      expect(_key('logs-filter-module-dropdown'), findsNothing);
      expect(_key('logs-filter-tag-dropdown'), findsNothing);
      expect(_key('logs-filter-source-dropdown'), findsOneWidget);
      expect(find.text('debug-line-01'), findsOneWidget);
    });
  });

  group('结构化筛选', () {
    testWidgets('模块 / 标签下拉筛选并计入筛选数量', (tester) async {
      final ctrl = await _makeController(tester, _sampleEntries());
      await _pump(tester, ctrl);

      expect(_key('logs-filter-module-dropdown'), findsOneWidget);
      expect(_key('logs-filter-tag-dropdown'), findsOneWidget);
      expect(find.textContaining('筛选 '), findsNothing);

      await tester.tap(_key('logs-filter-module-dropdown'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('dns').last);
      await tester.pumpAndSettle();

      expect(find.text('2 条记录'), findsOneWidget);
      expect(find.text('lookup domain github.com'), findsOneWidget);
      expect(find.text('lookup domain example.org'), findsOneWidget);
      expect(find.text('plain-line-09'), findsNothing);
      expect(find.text('筛选 1 项'), findsOneWidget);
      expect(_key('logs-filter-reset'), findsOneWidget);

      // 叠加标签筛选后 dns（无标签）全部排除。
      await tester.tap(_key('logs-filter-tag-dropdown'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_hkTag).last);
      await tester.pumpAndSettle();
      expect(find.text('筛选 2 项'), findsOneWidget);
      expect(find.text('0 条记录'), findsOneWidget);

      // 重置后恢复全部日志。
      await tester.tap(_key('logs-filter-reset'));
      await tester.pumpAndSettle();
      expect(find.text('9 条记录'), findsOneWidget);
      expect(find.textContaining('筛选 '), findsNothing);
      expect(_key('logs-filter-reset'), findsNothing);
    });

    testWidgets('点击标签胶囊按标签筛选', (tester) async {
      final ctrl = await _makeController(tester, _sampleEntries());
      await _pump(tester, ctrl);

      await tester.tap(_key('logs-row-tag-4'));
      await tester.pumpAndSettle();
      expect(find.text('1 条记录'), findsOneWidget);
      expect(
        find.text('outbound connection to github.com:443'),
        findsOneWidget,
      );
      expect(find.text('筛选 1 项'), findsOneWidget);
    });

    testWidgets('点击会话胶囊追踪 inbound/dns/router/outbound 全链路并可清除', (tester) async {
      final ctrl = await _makeController(tester, _sampleEntries());
      await _pump(tester, ctrl);

      await tester.tap(_key('logs-row-context-2'));
      await tester.pumpAndSettle();

      expect(find.text('4 条记录'), findsOneWidget);
      expect(_key('logs-filter-context-chip'), findsOneWidget);
      expect(find.text('会话 #1001 ×'), findsOneWidget);
      expect(find.text('筛选 1 项'), findsOneWidget);
      for (final seq in [1, 2, 3, 4]) {
        expect(_key('logs-row-module-$seq'), findsOneWidget);
      }
      for (final seq in [5, 6, 7, 8, 9]) {
        expect(_key('logs-row-module-$seq'), findsNothing);
      }
      expect(find.text('plain-line-09'), findsNothing);

      await tester.tap(_key('logs-filter-context-chip'));
      await tester.pumpAndSettle();
      expect(_key('logs-filter-context-chip'), findsNothing);
      expect(find.text('9 条记录'), findsOneWidget);
      expect(find.textContaining('筛选 '), findsNothing);
    });

    testWidgets('结构化搜索语法：module:/target:/tag:"..." 与自由文本', (tester) async {
      final ctrl = await _makeController(tester, _sampleEntries());
      await _pump(tester, ctrl);

      await tester.enterText(
        find.byType(TextField),
        'module:dns target:github.com',
      );
      await tester.pumpAndSettle();
      expect(find.text('1 条记录'), findsOneWidget);
      expect(find.text('lookup domain github.com'), findsOneWidget);
      expect(find.text('筛选 1 项'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'tag:"HK 01"');
      await tester.pumpAndSettle();
      expect(find.text('1 条记录'), findsOneWidget);
      expect(
        find.text('outbound connection to github.com:443'),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField), 'id:2002 route:direct');
      await tester.pumpAndSettle();
      expect(find.text('1 条记录'), findsOneWidget);
      expect(
        find.text('match[1] domain_suffix=example.org => direct'),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField), 'example.org');
      await tester.pumpAndSettle();
      expect(find.text('3 条记录'), findsOneWidget);

      // 下拉 + 搜索组合：2 项筛选，再一键重置。
      await tester.tap(_key('logs-filter-module-dropdown'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('dns').last);
      await tester.pumpAndSettle();
      expect(find.text('1 条记录'), findsOneWidget);
      expect(find.text('筛选 2 项'), findsOneWidget);

      await tester.tap(_key('logs-filter-reset'));
      await tester.pumpAndSettle();
      expect(find.text('9 条记录'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '',
      );
    });

    testWidgets('已选模块在日志清空后自动回落为全部', (tester) async {
      final ctrl = await _makeController(tester, _sampleEntries());
      await _pump(tester, ctrl);

      await tester.tap(_key('logs-row-module-2'));
      await tester.pumpAndSettle();
      expect(find.text('2 条记录'), findsOneWidget);

      ctrl.clearLogs();
      ctrl.coreLogs.add(_entry(20, 'fresh-plain-line'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('fresh-plain-line'), findsOneWidget);
      expect(_key('logs-filter-module-dropdown'), findsNothing);
      expect(find.text('1 条记录'), findsOneWidget);
    });
  });

  group('结构化详情弹窗', () {
    testWidgets('展示全部字段并支持快捷筛选与复制 JSON', (tester) async {
      final ctrl = await _makeController(tester, _sampleEntries());
      await _pump(tester, ctrl);

      String? clipboard;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await tester.tap(_key('logs-row-detail-4'));
      await tester.pumpAndSettle();

      expect(find.byType(MeridianDialog), findsOneWidget);
      expect(find.text('日志详情'), findsOneWidget);
      expect(_key('log-detail-time'), findsOneWidget);
      expect(find.text('17:30:00'), findsWidgets);
      expect(_inDialog(find.text('INFO')), findsOneWidget);
      for (final label in [
        '上下文 ID',
        '耗时',
        '模块',
        '协议',
        '标签',
        '目标地址',
        '来源',
        '原始消息',
      ]) {
        expect(_inDialog(find.text(label)), findsOneWidget, reason: label);
      }
      expect(_inDialog(find.text('1001')), findsOneWidget);
      expect(_inDialog(find.text('30ms')), findsOneWidget);
      expect(_inDialog(find.text('vless')), findsOneWidget);
      expect(_inDialog(find.text(_hkTag)), findsOneWidget);
      expect(_inDialog(find.text('github.com:443')), findsOneWidget);
      expect(_key('log-detail-raw'), findsOneWidget);

      // 该行有模块 / 标签 / 会话 ID，三个快捷筛选都在。
      expect(find.text('按此模块筛选'), findsOneWidget);
      expect(find.text('按此标签筛选'), findsOneWidget);
      expect(find.text('追踪此会话 ID'), findsOneWidget);

      await tester.tap(_key('log-detail-copy-json'));
      await tester.pump();
      final decoded = jsonDecode(clipboard!) as Map<String, dynamic>;
      expect(decoded['module'], 'outbound');
      expect(decoded['protocol'], 'vless');
      expect(decoded['tag'], _hkTag);
      expect(decoded['contextId'], '1001');
      expect(decoded['elapsed'], '30ms');
      expect(decoded['target'], 'github.com:443');
      expect(decoded['level'], 'info');
      expect(decoded['time'], '17:30:00');
      expect(decoded.containsKey('ruleMatch'), isFalse);

      await tester.tap(_key('log-detail-copy-标签'));
      await tester.pump();
      expect(clipboard, _hkTag);

      // 追踪会话：弹窗关闭并出现会话 chip。
      await tester.tap(find.text('追踪此会话 ID'));
      await tester.pumpAndSettle();
      expect(find.byType(MeridianDialog), findsNothing);
      expect(find.text('会话 #1001 ×'), findsOneWidget);
      expect(find.text('4 条记录'), findsOneWidget);
    });

    testWidgets('按此模块筛选与缺失字段时隐藏对应按钮', (tester) async {
      final ctrl = await _makeController(tester, _sampleEntries());
      await _pump(tester, ctrl);

      // dns 行没有标签：不出现「按此标签筛选」。
      await tester.tap(_key('logs-row-detail-2'));
      await tester.pumpAndSettle();
      expect(find.text('按此标签筛选'), findsNothing);
      expect(find.text('按此模块筛选'), findsOneWidget);
      expect(find.text('追踪此会话 ID'), findsOneWidget);

      await tester.tap(find.text('按此模块筛选'));
      await tester.pumpAndSettle();
      expect(find.byType(MeridianDialog), findsNothing);
      expect(find.text('2 条记录'), findsOneWidget);
      expect(find.text('筛选 1 项'), findsOneWidget);
      expect(
        tester
            .widget<DropdownButton<String>>(_key('logs-filter-module-dropdown'))
            .value,
        'dns',
      );
    });

    testWidgets('未提供回调时不显示快捷筛选按钮', (tester) async {
      final entry = _entry(
        1,
        '[1001 0ms] inbound/mixed[mixed-in]: inbound connection from 127.0.0.1:1',
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showStructuredLogDetailDialog(
                  context,
                  log: StructuredLogParser.parse(entry),
                  formattedTime: '17:30:00',
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('日志详情'), findsOneWidget);
      expect(find.text('按此模块筛选'), findsNothing);
      expect(find.text('按此标签筛选'), findsNothing);
      expect(find.text('追踪此会话 ID'), findsNothing);
      expect(find.text('复制 JSON'), findsOneWidget);
    });
  });

  group('布局矩阵', () {
    for (final size in const [Size(360, 800), Size(1280, 800)]) {
      for (final dark in const [false, true]) {
        for (final glass in const [false, true]) {
          final label =
              '${size.width.toInt()}x${size.height.toInt()} '
              '${dark ? '暗色' : '亮色'} ${glass ? 'Liquid Glass' : 'M3'} 无溢出且无玻璃表面';
          testWidgets(label, (tester) async {
            final ctrl = await _makeController(tester, _sampleEntries());
            await _pump(tester, ctrl, size: size, dark: dark, glass: glass);

            expect(tester.takeException(), isNull);
            expect(find.byType(MeridianGlassSurface), findsNothing);
            expect(find.byType(BackdropFilter), findsNothing);
            expect(find.byType(SelectionArea), findsOneWidget);
            expect(find.text('plain-line-09'), findsOneWidget);
            expect(find.text('9 条记录'), findsOneWidget);

            // 最新在前：纯文本之后依次是 outbound / router 行。
            expect(_key('logs-row-module-8'), findsOneWidget);
            expect(_key('logs-row-tag-8'), findsOneWidget);
            expect(_key('logs-row-detail-8'), findsOneWidget);

            // 激活会话追踪 + 搜索后工具栏仍无溢出。
            await tester.tap(_key('logs-row-context-8'));
            await tester.pumpAndSettle();
            await tester.enterText(find.byType(TextField), 'module:outbound');
            await tester.pumpAndSettle();
            expect(_key('logs-filter-context-chip'), findsOneWidget);
            expect(find.text('筛选 2 项'), findsOneWidget);
            expect(tester.takeException(), isNull);

            // 详情弹窗在窄屏 / 玻璃主题下同样不溢出。
            await tester.tap(_key('logs-row-detail-8'));
            await tester.pumpAndSettle();
            expect(find.text('日志详情'), findsOneWidget);
            expect(tester.takeException(), isNull);
          });
        }
      }
    }
  });
}
