import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/theme/meridian_glass.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/kernel_config_inspector_dialog.dart';
import 'package:meridian/ui/widgets/kernel_config_section_cards.dart';

import 'support/fake_engine.dart';

void main() {
  late Directory tempDir;
  late AppController controller;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('meridian-inspector-ui-');
    controller = AppController(
      storage: StorageService(overrideBaseDir: tempDir.path),
      engineOverride: FakeEngine(),
    );
    await controller.initialize();
  });

  tearDown(() async {
    controller.dispose();
    for (var attempt = 0; attempt < 5; attempt++) {
      if (!tempDir.existsSync()) break;
      try {
        await tempDir.delete(recursive: true);
        break;
      } on FileSystemException {
        if (attempt == 4) break;
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
    }
  });

  Widget wrap(Widget child, {AppVisualStyle style = AppVisualStyle.material3}) {
    final glass = style == AppVisualStyle.liquidGlass;
    return MaterialApp(
      theme: MeridianTheme.build(dark: false, liquidGlass: glass),
      home: Scaffold(body: child),
    );
  }

  Future<void> openInspector(
    WidgetTester tester, {
    required AppController ctrl,
    required String configId,
    Size size = const Size(1280, 900),
    AppVisualStyle style = AppVisualStyle.material3,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final config = ctrl.kernelConfigs.firstWhere((c) => c.id == configId);
    await tester.pumpWidget(
      wrap(
        Builder(
          builder: (context) => Center(
            child: FilledButton(
              key: const ValueKey('open-inspector'),
              onPressed: () => showKernelConfigInspectorDialog(
                context,
                controller: ctrl,
                config: config,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
        style: style,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('open-inspector')));
    await tester.pumpAndSettle();
  }

  Future<void> tapSaveAndWait(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('config-inspector-save')));
    for (var i = 0; i < 20; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      if (find.byKey(const ValueKey('config-inspector-save')).evaluate().isEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();
  }

  testWidgets('defaults to card view with all standard sing-box section cards', (
    tester,
  ) async {
    await openInspector(
      tester,
      ctrl: controller,
      configId: controller.activeKernelConfigId,
    );

    expect(find.byType(KernelConfigLogCard), findsOneWidget);
    expect(find.byType(KernelConfigExperimentalCard), findsOneWidget);
    expect(find.byKey(const ValueKey('config-inspector-mode-cards')), findsOneWidget);
    expect(find.byKey(const ValueKey('config-inspector-mode-json')), findsOneWidget);

    for (final entry in <String, Type>{
      'inbounds': KernelConfigInboundsCard,
      'dns': KernelConfigDnsCard,
      'outbounds': KernelConfigOutboundsCard,
      'route': KernelConfigRouteCard,
    }.entries) {
      await tester.tap(find.byKey(ValueKey('config-inspector-filter-${entry.key}')));
      await tester.pumpAndSettle();
      expect(find.byType(entry.value), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('editing log level in managed config persists minimal Merge Patch override', (
    tester,
  ) async {
    await openInspector(
      tester,
      ctrl: controller,
      configId: controller.activeKernelConfigId,
    );

    final logCard = find.byType(KernelConfigLogCard);
    await tester.tap(find.descendant(of: logCard, matching: find.text('debug')));
    await tester.pumpAndSettle();

    expect(find.textContaining('已覆写'), findsOneWidget);

    await tapSaveAndWait(tester);

    final updated = controller.activeKernelConfig!;
    expect(updated.managed.overrides['log'], equals({'level': 'debug'}));
    final recompiled = jsonDecode(
      controller.compileKernelConfig(updated).configJson,
    ) as Map<String, dynamic>;
    expect((recompiled['log'] as Map)['level'], 'debug');
    expect(tester.takeException(), isNull);
  });

  testWidgets('raw passthrough config edits sync cleanly between card view and JSON source', (
    tester,
  ) async {
    final raw = await tester.runAsync(
      () => controller.importRawKernelConfig(
        name: 'Raw Inspector Test',
        rawJson: jsonEncode({
          'log': {'level': 'info', 'timestamp': true},
          'inbounds': [
            {
              'type': 'mixed',
              'tag': 'mixed-in',
              'listen': '127.0.0.1',
              'listen_port': 7890,
            },
          ],
          'outbounds': [
            {'type': 'direct', 'tag': 'direct'},
          ],
        }),
        takeoverLocalInbounds: false,
        activate: false,
      ),
    );

    await openInspector(tester, ctrl: controller, configId: raw!.id);

    final logCard = find.byType(KernelConfigLogCard);
    await tester.tap(find.descendant(of: logCard, matching: find.text('warn')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('config-inspector-mode-json')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('config-inspector-json-edit')));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('config-inspector-json-field')),
    );
    expect(field.controller!.text, contains('"level": "warn"'));

    await tapSaveAndWait(tester);

    final saved = controller.kernelConfigs.firstWhere((c) => c.id == raw.id);
    final decoded = jsonDecode(saved.raw.rawJson) as Map<String, dynamic>;
    expect((decoded['log'] as Map)['level'], 'warn');
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders cleanly in Liquid Glass mode without nested MeridianGlassSurface', (
    tester,
  ) async {
    await tester.runAsync(
      () => controller.updatePreferences(
        controller.preferences.copyWith(visualStyle: AppVisualStyle.liquidGlass),
      ),
    );

    await openInspector(
      tester,
      ctrl: controller,
      configId: controller.activeKernelConfigId,
      style: AppVisualStyle.liquidGlass,
    );

    expect(find.byType(KernelConfigLogCard), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(MeridianGlassChromePanel),
        matching: find.byType(MeridianGlassSurface),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders cleanly on narrow mobile viewport without overflow', (
    tester,
  ) async {
    await openInspector(
      tester,
      ctrl: controller,
      configId: controller.activeKernelConfigId,
      size: const Size(412, 915),
    );

    expect(find.byType(KernelConfigLogCard), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
