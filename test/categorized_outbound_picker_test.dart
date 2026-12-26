import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/engine/ffi_engine.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/app_settings_bundle.dart';
import 'package:meridian/core/models/dns_route_options.dart';
import 'package:meridian/core/models/kernel_config.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/models/subscription.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/categorized_outbound_picker.dart';
import 'package:meridian/ui/widgets/dynamic_rule_dialog.dart';
import 'package:meridian/ui/widgets/rule_set_picker.dart';
import 'package:meridian/ui/widgets/strategy_group_avatar.dart';

class _NoIoStorage extends StorageService {
  _NoIoStorage({this.initialSubscriptions = const []})
    : super(
        overrideBaseDir: Directory.systemTemp
            .createTempSync('meridian_outbound_picker_')
            .path,
      );

  final List<Subscription> initialSubscriptions;

  @override
  Future<List<Subscription>> loadSubscriptions() async => initialSubscriptions;

  @override
  Future<void> saveSettings(AppSettings settings) async {}

  @override
  Future<void> saveAppSettingsBundle(AppSettingsBundle bundle) async {}

  @override
  Future<void> saveSubscriptions(List<Subscription> subscriptions) async {}

  @override
  Future<void> saveKernelConfigs(
    List<KernelConfig> configs, {
    required String activeConfigId,
  }) async {}
}

Widget _wrap(Widget child, {bool dark = false}) {
  return MaterialApp(
    theme: MeridianTheme.build(dark: dark),
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );
}

void main() {
  group('partitionOutboundsFromConfigList', () {
    test('separates strategy/base types from protocol nodes and dedupes', () {
      final partitions = partitionOutboundsFromConfigList(
        const <Map<String, dynamic>>[
          {'tag': 'proxy', 'type': 'selector'},
          {'tag': 'auto', 'type': 'urltest'},
          {'tag': 'direct', 'type': 'direct'},
          {'tag': 'block', 'type': 'block'},
          {'tag': 'dns-out', 'type': 'dns'},
          {'tag': 'hk-vless', 'type': 'vless'},
          {'tag': 'jp-trojan', 'type': 'trojan'},
          {'tag': 'sg-hy2', 'type': 'hysteria2'},
          {'tag': 'us-wg', 'type': 'wireguard'},
          {'tag': 'proxy', 'type': 'vless'}, // duplicate of group tag
          {'tag': 'hk-vless', 'type': 'vless'}, // duplicate node tag
          {'tag': '  ', 'type': 'vmess'},
        ],
      );

      expect(
        partitions.strategyGroups,
        equals(['proxy', 'auto', 'direct', 'block', 'dns-out']),
      );
      expect(
        partitions.proxyNodes,
        equals(['hk-vless', 'jp-trojan', 'sg-hy2', 'us-wg']),
      );
    });
  });

  group('partitionOutboundsFromController', () {
    test('excludes strategy groups and reserved base tags from proxyNodes', () async {
      final dir = Directory.systemTemp.createTempSync('meridian_part_ctrl_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final storage = StorageService(overrideBaseDir: dir.path);
      final controller = AppController(storage: storage);
      addTearDown(controller.dispose);
      await controller.initialize();

      await controller.importRawKernelConfig(
        name: 'Raw Test',
        rawJson: jsonEncode({
          'outbounds': [
            {'tag': 'direct', 'type': 'direct'},
            {'tag': 'block', 'type': 'block'},
            {'tag': 'dns-out', 'type': 'dns'},
            {
              'tag': 'proxy',
              'type': 'selector',
              'outbounds': ['HK-01', 'JP-02', 'direct'],
            },
            {
              'tag': 'HK-01',
              'type': 'vless',
              'server': '1.2.3.4',
              'server_port': 443,
              'uuid': '11111111-1111-1111-1111-111111111111',
            },
            {
              'tag': 'JP-02',
              'type': 'trojan',
              'server': '5.6.7.8',
              'server_port': 443,
              'password': 'secret',
            },
          ],
        }),
        activate: true,
      );

      final partitions = partitionOutboundsFromController(controller);
      expect(partitions.strategyGroups, containsAll(['proxy', 'direct']));
      expect(partitions.proxyNodes, containsAll(['HK-01', 'JP-02']));
      expect(partitions.proxyNodes, isNot(contains('direct')));
      expect(partitions.proxyNodes, isNot(contains('block')));
      expect(partitions.proxyNodes, isNot(contains('dns-out')));
      for (final groupTag in partitions.strategyGroups) {
        expect(partitions.proxyNodes, isNot(contains(groupTag)));
      }
    });
  });

  group('CategorizedOutboundPicker', () {
    testWidgets('auto-selects nodes tab when initial value is a pure node', (
      tester,
    ) async {
      String? picked = 'JP-02';
      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (context, setState) => CategorizedOutboundPicker(
              value: picked,
              strategyGroups: const ['proxy', 'direct'],
              proxyNodes: const ['HK-01', 'JP-02'],
              onChanged: (value) => setState(() => picked = value),
            ),
          ),
        ),
      );

      expect(find.text('策略组 (2)'), findsOneWidget);
      expect(find.text('纯节点 (2)'), findsOneWidget);
      expect(find.text('HK-01'), findsOneWidget);
      expect(find.text('JP-02'), findsOneWidget);
      expect(find.byType(StrategyGroupAvatar), findsWidgets);
      final avatar = tester.widget<StrategyGroupAvatar>(
        find.byType(StrategyGroupAvatar).first,
      );
      expect(avatar.size, 18);
      expect(avatar.borderRadius, 4);

      await tester.tap(find.byKey(const ValueKey('outbound-tab-groups')));
      await tester.pumpAndSettle();
      expect(find.text('proxy'), findsOneWidget);
      await tester.tap(find.text('direct'));
      await tester.pumpAndSettle();
      expect(picked, 'direct');
    });

    testWidgets('shows inline search when options exceed 8 and filters list', (
      tester,
    ) async {
      final nodes = List<String>.generate(15, (i) => 'Node-${i + 1}');
      String? picked;
      await tester.pumpWidget(
        _wrap(
          CategorizedOutboundPicker(
            value: null,
            strategyGroups: const ['proxy', 'direct'],
            proxyNodes: nodes,
            onChanged: (value) => picked = value,
          ),
        ),
      );

      // Groups tab has 2 items -> no search box.
      expect(find.byKey(const ValueKey('outbound-search-field')), findsNothing);

      // Nodes tab has 15 items -> search box appears.
      await tester.tap(find.byKey(const ValueKey('outbound-tab-nodes')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('outbound-search-field')), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('outbound-search-field')),
        'Node-13',
      );
      await tester.pumpAndSettle();

      final listView = find.byType(ListView);
      expect(
        find.descendant(of: listView, matching: find.text('Node-13')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: listView, matching: find.text('Node-1')),
        findsNothing,
      );

      await tester.tap(
        find.descendant(of: listView, matching: find.text('Node-13')),
      );
      await tester.pumpAndSettle();
      expect(picked, 'Node-13');
    });
  });

  group('showRuleSetStorePickerDialog', () {
    testWidgets('shows empty hint without custom creation fields', (
      tester,
    ) async {
      RouteRuleSetEntry? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showRuleSetStorePickerDialog(
                    context,
                    storeEntries: const [],
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('引用已添加的规则集'), findsOneWidget);
      expect(
        find.text('尚未在「规则集」商店添加规则集，请先前往侧边栏「规则集」添加'),
        findsOneWidget,
      );
      expect(find.byType(TextField), findsNothing);
      final confirmBtn = tester.widget<FilledButton>(
        find.byKey(const ValueKey('ruleset-store-picker-confirm')),
      );
      expect(confirmBtn.onPressed, isNull);
      expect(result, isNull);
    });

    testWidgets('filters existingTags and returns chosen store entry', (
      tester,
    ) async {
      RouteRuleSetEntry? result;
      const entries = <RouteRuleSetEntry>[
        RouteRuleSetEntry(
          id: '1',
          tag: 'geosite-cn',
          type: RouteRuleSetType.remote,
          format: RouteRuleSetFormat.binary,
          url: 'https://example.com/cn.srs',
        ),
        RouteRuleSetEntry(
          id: '2',
          tag: 'geosite-ai',
          type: RouteRuleSetType.remote,
          format: RouteRuleSetFormat.source,
          url: 'https://example.com/ai.json',
          updateInterval: '12h',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showRuleSetStorePickerDialog(
                    context,
                    storeEntries: entries,
                    existingTags: const {'geosite-cn'},
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('geosite-ai'), findsOneWidget);
      expect(find.text('geosite-cn'), findsNothing);
      expect(find.text('remote · source · 12h'), findsOneWidget);
      expect(find.text('https://example.com/ai.json'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey('ruleset-store-picker-confirm')),
      );
      await tester.pumpAndSettle();

      expect(result?.tag, 'geosite-ai');
    });
  });

  group('DynamicRuleDialog categorized outbound picker', () {
    testWidgets('quick mode keeps PROXY/DIRECT/REJECT and selects pure node', (
      tester,
    ) async {
      FfiSingBoxEngine.debugSimulateMissingLibrary = true;
      addTearDown(() => FfiSingBoxEngine.debugSimulateMissingLibrary = false);
      final storage = _NoIoStorage(
        initialSubscriptions: [
          Subscription(
            id: 'sub-test',
            name: 'Test Sub',
            kind: SubscriptionKind.localNodes,
            enabled: true,
            updatedAt: DateTime(2026, 1, 1),
            nodes: const [
              ProxyNode(
                tag: 'HK-Node-1',
                protocol: 'vless',
                server: '1.2.3.4',
                serverPort: 443,
              ),
              ProxyNode(
                tag: 'JP-Node-2',
                protocol: 'trojan',
                server: '5.6.7.8',
                serverPort: 443,
              ),
            ],
          ),
        ],
      );
      final controller = AppController(storage: storage);
      addTearDown(controller.dispose);
      await tester.runAsync(() => controller.initialize());

      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showAddRouteRuleDialog(
                  context,
                  controller: controller,
                  destination: 'api.example.com:443',
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ChoiceChip, 'PROXY'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'DIRECT'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'REJECT'), findsOneWidget);
      expect(find.byType(CategorizedOutboundPicker), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('outbound-tab-nodes')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('HK-Node-1'));
      await tester.pumpAndSettle();
      expect(find.text('DOMAIN-SUFFIX,example.com,HK-Node-1'), findsOneWidget);

      // Verify Advanced mode also wires CategorizedOutboundPicker with both tabs.
      await tester.tap(find.text('高级规则 (sing-box)'));
      await tester.pumpAndSettle();
      expect(find.byType(CategorizedOutboundPicker), findsOneWidget);
      expect(find.byKey(const ValueKey('outbound-tab-groups')), findsOneWidget);
      expect(find.byKey(const ValueKey('outbound-tab-nodes')), findsOneWidget);
      await tester.tap(find.text('快速规则'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('添加规则'));
      await tester.pumpAndSettle();

      expect(controller.settings.routeRules.first.outbound, 'HK-Node-1');
    });
  });
}
