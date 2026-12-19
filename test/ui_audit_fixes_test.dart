import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/kernel_config.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/kernel_configs_screen.dart';
import 'package:meridian/ui/screens/substore_screen.dart';
import 'package:meridian/ui/screens/template_deploy/openwrt_deploy_tab.dart';
import 'package:meridian/ui/shell/meridian_shell.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/dns_settings_panel.dart';
import 'package:meridian/ui/widgets/meridian_components.dart';

void main() {
  late Directory tempDir;
  late AppController controller;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('meridian-ui-audit-');
    controller = AppController(
      storage: StorageService(overrideBaseDir: tempDir.path),
    );
    await controller.initialize();
  });

  tearDown(() async {
    controller.dispose();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  Widget wrap(Widget child) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: MeridianTheme.build(dark: false),
    home: Scaffold(body: child),
  );

  testWidgets('DnsSettingsPanel disables top DNS switches in raw passthrough mode', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await controller.saveKernelConfig(
        KernelConfig(
          id: 'raw-audit-test',
          name: 'Raw Passthrough Test',
          description: 'test',
          isBuiltIn: false,
          mode: KernelConfigMode.rawPassthrough,
          scenario: KernelConfigScenario.custom,
          updatedAt: DateTime(2026, 1, 1),
          raw: const RawKernelSpec(
            rawJson: '''
{
  "dns": {
    "servers": [
      {"tag": "dns-direct", "type": "udp", "server": "223.5.5.5"}
    ]
  },
  "outbounds": [
    {"type": "direct", "tag": "direct"}
  ],
  "route": {"final": "direct"}
}
''',
          ),
        ),
        activate: true,
        reloadCore: false,
      );
    });

    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      wrap(
        DnsSettingsPanel(
          controller: controller,
          dnsFinalOptions: (s) => [s.effectiveDnsRemoteServerTag, s.effectiveDnsDirectServerTag],
          dnsFinalLabel: (s, tag) => tag,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(controller.activeKernelConfig?.isRawPassthrough, isTrue);

    final enabledDnsSwitch = tester.widget<Switch>(
      find.descendant(
        of: find.ancestor(
          of: find.text('启用自定义 DNS'),
          matching: find.byType(Row),
        ).first,
        matching: find.byType(Switch),
      ),
    );
    final cacheSwitch = tester.widget<Switch>(
      find.descendant(
        of: find.ancestor(
          of: find.text('独立 DNS 缓存'),
          matching: find.byType(Row),
        ).first,
        matching: find.byType(Switch),
      ),
    );

    expect(enabledDnsSwitch.onChanged, isNull);
    expect(cacheSwitch.onChanged, isNull);
    expect(tester.takeException(), isNull);
  });

  test('AppController emits app logs with source meridian (not merdian)', () {
    controller.clearLogs();
    controller.debugAppendLog('audit log check');

    expect(controller.logs, isNotEmpty);
    expect(controller.logs.last.source, 'meridian');
    expect(controller.logs.last.source, isNot('merdian'));
  });

  testWidgets('OpenWrtDeployTab hides internal symbols and avoids duplicate password hint', (
    tester,
  ) async {
    final hostCtrl = TextEditingController();
    final portCtrl = TextEditingController(text: '22');
    final userCtrl = TextEditingController(text: 'root');
    final passwordCtrl = TextEditingController();
    final pathCtrl = TextEditingController(text: '/etc/sing-box/config.json');
    final serviceCtrl = TextEditingController(text: 'sing-box');
    addTearDown(() {
      hostCtrl.dispose();
      portCtrl.dispose();
      userCtrl.dispose();
      passwordCtrl.dispose();
      pathCtrl.dispose();
      serviceCtrl.dispose();
    });

    for (final size in const [Size(360, 800), Size(1400, 900)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        wrap(
          OpenWrtDeployTab(
            hostController: hostCtrl,
            portController: portCtrl,
            userController: userCtrl,
            passwordController: passwordCtrl,
            pathController: pathCtrl,
            serviceController: serviceCtrl,
            enabled: true,
            deploying: false,
            outcome: null,
            presets: const [],
            activePresetId: '',
            autoBackup: true,
            onAutoBackupChanged: (_) {},
            onSelectPreset: (_) {},
            onSavePreset: () {},
            onDeletePreset: (_) {},
            onSaveSettings: () {},
            onTestConnection: () {},
            onPushAndStart: () {},
            onPushConfig: () {},
            onPreview: () {},
            onStart: () {},
            onStop: () {},
            onRestart: () {},
            onStatus: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('deployAndStart'), findsNothing);
      expect(find.textContaining('cp 备份'), findsNothing);
      expect(find.text('推送前自动备份路由器原配置'), findsOneWidget);
      expect(find.text('关闭后推送配置将直接覆盖远端文件，不保留备份'), findsOneWidget);

      final helperTexts = find.text('仅保存在本机，请勿在公共设备保存');
      expect(helperTexts, findsOneWidget);

      final passwordField = tester.widget<TextField>(
        find.byWidgetPredicate(
          (w) => w is TextField && w.controller == passwordCtrl,
        ),
      );
      expect(passwordField.decoration?.hintText, '留空则使用 SSH 密钥认证');
      expect(passwordField.decoration?.helperText, '仅保存在本机，请勿在公共设备保存');
      expect(tester.takeException(), isNull);
    }

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('KernelConfigsScreen highlights only the active config card', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(wrap(KernelConfigsScreen(controller: controller)));
    await tester.pumpAndSettle();

    final cards = tester.widgetList<MeridianCard>(find.byType(MeridianCard)).toList();
    expect(cards.length, controller.kernelConfigs.length);

    final activeCards = cards.where((c) => c.highlighted).toList();
    expect(activeCards, hasLength(1));

    final activeCard = tester.widget<MeridianCard>(
      find.ancestor(
        of: find.text('当前生效'),
        matching: find.byType(MeridianCard),
      ).first,
    );
    expect(activeCard.highlighted, isTrue);
    expect(controller.activeKernelConfigId, KernelConfigCatalog.defaultManagedId);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Desktop sidebar strategy group badge matches displayGroups length', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MeridianTheme.build(dark: false),
        home: MeridianShell(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    final groupCount = controller.displayGroups.length;
    expect(groupCount, greaterThan(0));
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.text('策略组'),
          matching: find.byType(InkWell),
        ).first,
        matching: find.text('$groupCount'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('SubStoreScreen empty state renders cleanly without overflow', (
    tester,
  ) async {
    for (final size in const [Size(360, 800), Size(1400, 900)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(wrap(SubStoreScreen(controller: controller)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
