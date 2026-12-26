import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/core/util/log_level.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/state/core_log_notifier.dart';
import 'package:meridian/ui/screens/logs_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

Directory _freshTempDir(String tag) {
  final dir = Directory(
    '${Directory.systemTemp.path}/merdian_log_filter_${tag}_${DateTime.now().microsecondsSinceEpoch}',
  );
  dir.createSync(recursive: true);
  return dir;
}

CoreLogEntry _entry(String level, String message, {int seq = 1, String source = 'sing-box'}) {
  return CoreLogEntry(
    sequence: seq,
    timestamp: DateTime(2026, 12, 6, 17, 30, 0),
    level: level,
    message: message,
    source: source,
  );
}

void main() {
  group('CoreLogLevel 严重度比较与归一化', () {
    test('完整级别矩阵：trace < debug < info < warn/warning < error < fatal < panic', () {
      const allLevels = [
        'trace',
        'debug',
        'info',
        'warn',
        'warning',
        'error',
        'fatal',
        'panic',
      ];

      expect(
        allLevels.where((l) => shouldIncludeLogLevel(l, minLevel: 'trace')),
        equals(allLevels),
      );
      expect(
        allLevels.where((l) => shouldIncludeLogLevel(l, minLevel: 'debug')),
        equals(['debug', 'info', 'warn', 'warning', 'error', 'fatal', 'panic']),
      );
      expect(
        allLevels.where((l) => shouldIncludeLogLevel(l, minLevel: 'info')),
        equals(['info', 'warn', 'warning', 'error', 'fatal', 'panic']),
      );
      expect(
        allLevels.where((l) => shouldIncludeLogLevel(l, minLevel: 'warn')),
        equals(['warn', 'warning', 'error', 'fatal', 'panic']),
      );
      expect(
        allLevels.where((l) => shouldIncludeLogLevel(l, minLevel: 'warning')),
        equals(['warn', 'warning', 'error', 'fatal', 'panic']),
      );
      expect(
        allLevels.where((l) => shouldIncludeLogLevel(l, minLevel: 'error')),
        equals(['error', 'fatal', 'panic']),
      );
      expect(
        allLevels.where((l) => shouldIncludeLogLevel(l, minLevel: 'fatal')),
        equals(['fatal', 'panic']),
      );
      expect(
        allLevels.where((l) => shouldIncludeLogLevel(l, minLevel: 'panic')),
        equals(['panic']),
      );
    });

    test('支持大小写、空白、别名与未知值回退', () {
      expect(normalizeLogLevel('WARNING'), 'warn');
      expect(normalizeLogLevel('  Warn '), 'warn');
      expect(normalizeLogLevel('ERR'), 'error');
      expect(normalizeLogLevel('FATAL'), 'fatal');
      expect(normalizeLogLevel('TRACE'), 'trace');
      expect(normalizeLogLevel(''), 'info');
      expect(normalizeLogLevel('nonsense'), 'info');

      expect(formatLogLevelLabel('trace'), 'Trace');
      expect(formatLogLevelLabel('debug'), 'Debug');
      expect(formatLogLevelLabel('info'), 'Info');
      expect(formatLogLevelLabel('warning'), 'Warn');
      expect(formatLogLevelLabel('error'), 'Error');
      expect(formatLogLevelLabel('fatal'), 'Fatal');
      expect(formatLogLevelLabel('panic'), 'Panic');
    });
  });

  group('parseSubprocessLogLevel', () {
    test('准确解析 sing-box 三种输出格式而不被正文关键字误导', () {
      expect(
        parseSubprocessLogLevel(
          '+0800 2026-12-06 17:30:00 INFO [123 1ms] inbound/mixed: connection closed without error',
        ),
        'info',
      );
      expect(
        parseSubprocessLogLevel(
          '+0800 2026-12-06 17:30:00 DEBUG [123 1ms] dns: lookup error.example.com',
        ),
        'debug',
      );
      expect(
        parseSubprocessLogLevel(
          '+0800 2026-12-06 17:30:00 TRACE [123 1ms] router: match debug rule',
        ),
        'trace',
      );
      expect(
        parseSubprocessLogLevel(
          '-0700 2026-12-06 17:30:00 WARN router: fallback',
        ),
        'warn',
      );
      expect(
        parseSubprocessLogLevel('ERROR[0001] dial tcp failed'),
        'error',
      );
      expect(
        parseSubprocessLogLevel('FATAL[0000] bind port failed'),
        'fatal',
      );
      expect(
        parseSubprocessLogLevel('PANIC[0000] runtime crash'),
        'panic',
      );
      expect(
        parseSubprocessLogLevel('\x1B[33mWARN\x1B[0m dns timeout'),
        'warn',
      );
      expect(
        parseSubprocessLogLevel('unformatted stdout line', fallback: 'info'),
        'info',
      );
    });
  });

  group('CoreLogNotifier 级别过滤与动态裁剪', () {
    test('入队按 minLevel 过滤，且切换阈值立即裁剪旧日志并通知', () {
      final notifier = CoreLogNotifier();
      addTearDown(notifier.dispose);

      var notifications = 0;
      notifier.addListener(() => notifications++);

      notifier.setMinLevel('debug');
      expect(notifications, 1);

      notifier.add(_entry('trace', 't1', seq: 1));
      notifier.add(_entry('debug', 'd1', seq: 2));
      notifier.add(_entry('info', 'i1', seq: 3));
      notifier.add(_entry('warning', 'w1', seq: 4));
      notifier.add(_entry('error', 'e1', seq: 5));
      notifier.add(_entry('fatal', 'f1', seq: 6));

      // trace 被拒不触发通知；其余 5 条入队
      expect(notifier.logs.map((e) => e.message).toList(), ['d1', 'i1', 'w1', 'e1', 'f1']);
      expect(notifications, 6);

      // 提高阈值到 warn：debug/info 立即被裁剪
      notifier.setMinLevel('warn');
      expect(notifier.logs.map((e) => e.message).toList(), ['w1', 'e1', 'f1']);
      expect(notifications, 7);

      // 再次设置相同阈值且无裁剪时不重复通知
      notifier.setMinLevel('warning');
      expect(notifications, 7);

      // 提高到 error：warn 也被裁剪，仅留 error/fatal
      notifier.setMinLevel('error');
      expect(notifier.logs.map((e) => e.message).toList(), ['e1', 'f1']);
      expect(notifications, 8);
    });
  });

  group('AppController 日志级别过滤与遥测兼容', () {
    test('initialize 恢复持久化 logLevel=error 后，不输出启动期 info 日志', () async {
      final dir = _freshTempDir('init_error');
      addTearDown(() => dir.deleteSync(recursive: true));

      final storage = StorageService(overrideBaseDir: dir.path);
      await storage.saveSettings(
        const AppSettings(
          logLevel: 'error',
          enginePreference: EngineDriverPreference.externalProcess,
        ),
      );

      final ctrl = AppController(storage: storage);
      addTearDown(ctrl.dispose);
      await ctrl.initialize();

      expect(ctrl.settings.logLevel, 'error');
      expect(ctrl.coreLogs.minLevel, 'error');
      expect(
        ctrl.logs.where((e) => e.level == 'info' || e.level == 'debug'),
        isEmpty,
        reason: 'logLevel=error 时启动期的 info 日志不应出现在内核日志中',
      );
    });

    test('调整 logLevel 立即过滤已有日志，且低于阈值的日志仍可喂给遥测计数', () async {
      final dir = _freshTempDir('switch_level');
      addTearDown(() => dir.deleteSync(recursive: true));

      final ctrl = AppController(
        storage: StorageService(overrideBaseDir: dir.path),
      );
      addTearDown(ctrl.dispose);

      await ctrl.updateSettings(
        ctrl.settings.copyWith(
          logLevel: 'debug',
          enginePreference: EngineDriverPreference.externalProcess,
        ),
      );

      ctrl.debugAppendLog('trace msg', level: 'trace');
      ctrl.debugAppendLog('debug msg', level: 'debug');
      ctrl.debugAppendLog('info msg', level: 'info');
      ctrl.debugAppendLog('warn msg', level: 'warning');
      ctrl.debugAppendLog('error msg', level: 'error');
      ctrl.debugAppendLog('fatal msg', level: 'fatal');

      expect(
        ctrl.logs.map((e) => '${e.level}:${e.message}').toList(),
        [
          'debug:debug msg',
          'info:info msg',
          'warn:warn msg',
          'error:error msg',
          'fatal:fatal msg',
        ],
      );

      await ctrl.setLogLevel('warn');
      expect(ctrl.settings.logLevel, 'warn');
      expect(
        ctrl.logs.map((e) => '${e.level}:${e.message}').toList(),
        ['warn:warn msg', 'error:error msg', 'fatal:fatal msg'],
      );

      // 切到 error 后，低于 error 的 inbound/dns 日志不进入日志列表，但仍更新遥测计数。
      await ctrl.setLogLevel('error');
      expect(
        ctrl.logs.map((e) => '${e.level}:${e.message}').toList(),
        ['error:error msg', 'fatal:fatal msg'],
      );

      ctrl.debugAppendLog(
        '[1001 1ms] inbound/mixed[mixed-in]: inbound connection from 127.0.0.1:50000',
        level: 'info',
      );
      ctrl.debugAppendLog(
        '[1002 1ms] dns: exchanged example.com A',
        level: 'debug',
      );

      expect(ctrl.logs, hasLength(2), reason: 'info/debug 不得进入 error 级别日志流');
      expect(ctrl.totalRequests, 1);
      expect(ctrl.totalDnsQueries, 1);
    });

    test('ConfigSynthesizer 在生成与 raw 路径均准确写入 log.level', () {
      const settings = AppSettings(logLevel: 'error');
      final generatedProfile = ProfileEntry(
        id: 'gen',
        name: 'gen',
        kind: ProfileKind.builtIn,
        updatedAt: DateTime(2026, 12, 6),
      );
      final rawProfile = ProfileEntry(
        id: 'raw',
        name: 'raw',
        kind: ProfileKind.localConfig,
        rawSingBoxJson: jsonEncode({
          'log': {'level': 'debug'},
          'outbounds': [
            {'type': 'direct', 'tag': 'direct'},
          ],
        }),
        updatedAt: DateTime(2026, 12, 6),
      );

      final genMap = jsonDecode(
        ConfigSynthesizer.synthesize(profile: generatedProfile, settings: settings),
      ) as Map<String, dynamic>;
      final rawMap = jsonDecode(
        ConfigSynthesizer.synthesize(profile: rawProfile, settings: settings),
      ) as Map<String, dynamic>;

      expect((genMap['log'] as Map)['level'], 'error');
      expect((rawMap['log'] as Map)['level'], 'error');
    });
  });

  group('LogsScreen 按日志级别实时过滤展示', () {
    testWidgets('切换 logLevel 立即隐藏低级别日志并刷新工具条级别文案', (tester) async {
      final dir = _freshTempDir('screen');
      addTearDown(() => dir.deleteSync(recursive: true));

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

      ctrl.debugAppendLog('debug-line-01', level: 'debug');
      ctrl.debugAppendLog('info-line-02', level: 'info');
      ctrl.debugAppendLog('warn-line-03', level: 'warn');
      ctrl.debugAppendLog('error-line-04', level: 'error');

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(body: LogsScreen(controller: ctrl)),
        ),
      );
      await tester.pump();

      expect(
        tester
            .widget<DropdownButton<String>>(
              find.byKey(const ValueKey<String>('logs-kernel-level-dropdown')),
            )
            .value,
        'debug',
      );
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.byKey(const ValueKey<String>('logs-filter-level-dropdown')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('logs-filter-source-dropdown')), findsOneWidget);
      expect(find.text('4 条记录'), findsOneWidget);
      expect(find.text('debug-line-01'), findsOneWidget);
      expect(find.text('info-line-02'), findsOneWidget);
      expect(find.text('warn-line-03'), findsOneWidget);
      expect(find.text('error-line-04'), findsOneWidget);

      // 切换到 Warn：debug 与 info 立即消失，仅剩 warn 与 error。
      await tester.runAsync(() => ctrl.setLogLevel('warn'));
      await tester.pump();

      expect(
        tester
            .widget<DropdownButton<String>>(
              find.byKey(const ValueKey<String>('logs-kernel-level-dropdown')),
            )
            .value,
        'warn',
      );
      expect(find.text('2 条记录'), findsOneWidget);
      expect(find.text('debug-line-01'), findsNothing);
      expect(find.text('info-line-02'), findsNothing);
      expect(find.text('warn-line-03'), findsOneWidget);
      expect(find.text('error-line-04'), findsOneWidget);

      // 切换到 Error：再追加 info/warn 日志也不展示，仅追加 fatal 可见。
      await tester.runAsync(() => ctrl.setLogLevel('error'));
      ctrl.debugAppendLog('late-info-ignored', level: 'info');
      ctrl.debugAppendLog('late-warn-ignored', level: 'warn');
      ctrl.debugAppendLog('late-fatal-shown', level: 'fatal');
      await tester.pump();

      expect(
        tester
            .widget<DropdownButton<String>>(
              find.byKey(const ValueKey<String>('logs-kernel-level-dropdown')),
            )
            .value,
        'error',
      );
      expect(find.text('2 条记录'), findsOneWidget);
      expect(find.text('warn-line-03'), findsNothing);
      expect(find.text('late-info-ignored'), findsNothing);
      expect(find.text('late-warn-ignored'), findsNothing);
      expect(find.text('error-line-04'), findsOneWidget);
      expect(find.text('late-fatal-shown'), findsOneWidget);
    });

    testWidgets('筛选栏支持级别下拉、动态来源下拉、搜索清除与一键重置', (tester) async {
      final dir = _freshTempDir('filter_bar');
      addTearDown(() => dir.deleteSync(recursive: true));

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

      ctrl.coreLogs.add(_entry('debug', 'd-core', seq: 1, source: 'sing-box'));
      ctrl.coreLogs.add(_entry('info', 'i-dns', seq: 2, source: 'dns'));
      ctrl.coreLogs.add(_entry('warn', 'w-router', seq: 3, source: 'router'));
      ctrl.coreLogs.add(_entry('error', 'e-core', seq: 4, source: 'sing-box'));

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(body: LogsScreen(controller: ctrl)),
        ),
      );
      await tester.pumpAndSettle();

      // 初始无筛选：不显示徽章与重置按钮，无 ChoiceChip
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.byKey(const ValueKey<String>('logs-filter-reset')), findsNothing);
      expect(find.textContaining('筛选 '), findsNothing);

      // 级别下拉筛选 Warn+
      await tester.tap(find.byKey(const ValueKey<String>('logs-filter-level-dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Warn+').last);
      await tester.pumpAndSettle();

      expect(find.text('w-router'), findsOneWidget);
      expect(find.text('e-core'), findsOneWidget);
      expect(find.text('d-core'), findsNothing);
      expect(find.text('i-dns'), findsNothing);
      expect(find.text('筛选 1 项'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('logs-filter-reset')), findsOneWidget);

      // 来源下拉动态包含 sing-box / dns / router，选 sing-box
      await tester.tap(find.byKey(const ValueKey<String>('logs-filter-source-dropdown')));
      await tester.pumpAndSettle();
      expect(find.text('dns'), findsWidgets);
      expect(find.text('router'), findsWidgets);
      await tester.tap(find.text('sing-box').last);
      await tester.pumpAndSettle();

      expect(find.text('e-core'), findsOneWidget);
      expect(find.text('w-router'), findsNothing);
      expect(find.text('d-core'), findsNothing);
      expect(find.text('筛选 2 项'), findsOneWidget);

      // 搜索关键字并点清除按钮
      await tester.enterText(find.byType(TextField), 'e-core');
      await tester.pumpAndSettle();
      expect(find.text('筛选 3 项'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('logs-search-clear')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('logs-search-clear')));
      await tester.pumpAndSettle();
      expect(find.text('筛选 2 项'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('logs-search-clear')), findsNothing);

      // 一键重置清空全部筛选条件
      await tester.tap(find.byKey(const ValueKey<String>('logs-filter-reset')));
      await tester.pumpAndSettle();
      expect(find.text('d-core'), findsOneWidget);
      expect(find.text('i-dns'), findsOneWidget);
      expect(find.text('w-router'), findsOneWidget);
      expect(find.text('e-core'), findsOneWidget);
      expect(find.textContaining('筛选 '), findsNothing);
      expect(find.byKey(const ValueKey<String>('logs-filter-reset')), findsNothing);
    });

    testWidgets('窄屏 360x800 与桌面 1280x800 亮/暗双主题渲染无溢出', (tester) async {
      final dir = _freshTempDir('overflow');
      addTearDown(() => dir.deleteSync(recursive: true));

      final ctrl = AppController(
        storage: StorageService(overrideBaseDir: dir.path),
      );
      addTearDown(ctrl.dispose);
      ctrl.coreLogs.add(_entry('info', 'sample-log-entry', seq: 1, source: 'very-long-source-tag-name'));

      for (final size in const [Size(360, 800), Size(1280, 800)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        for (final dark in const [false, true]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: MeridianTheme.build(dark: dark),
              home: Scaffold(body: LogsScreen(controller: ctrl)),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      }

      // 激活筛选后在 360x800 暗色下检查徽章+重置按钮不溢出
      tester.view.physicalSize = const Size(360, 800);
      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: true),
          home: Scaffold(body: LogsScreen(controller: ctrl)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'sample');
      await tester.pumpAndSettle();
      expect(find.text('筛选 1 项'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('logs-filter-reset')), findsOneWidget);
      expect(tester.takeException(), isNull);

      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
    });
  });
}
