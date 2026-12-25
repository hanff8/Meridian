import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/ui/theme/meridian_glass.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/kernel_config_section_cards.dart';
import 'package:meridian/ui/widgets/region_flag_badge.dart';

Widget _wrapTestApp(
  Widget child, {
  required double width,
  bool dark = false,
  bool liquidGlass = false,
}) {
  final content = MaterialApp(
    theme: MeridianTheme.build(dark: dark, liquidGlass: liquidGlass),
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(width: width - 24, child: child),
        ),
      ),
    ),
  );
  if (!liquidGlass) return content;
  return MeridianThemeStyleScope(
    visualStyle: AppVisualStyle.liquidGlass,
    glassBackdrop: LiquidGlassBackdrop.aurora,
    child: content,
  );
}

Map<String, dynamic> _sampleLogConfig() => <String, dynamic>{
  'level': 'info',
  'timestamp': true,
  'disabled': false,
  'output': 'box.log',
};

List<Map<String, dynamic>> _sampleInbounds() => <Map<String, dynamic>>[
  <String, dynamic>{
    'type': 'mixed',
    'tag': 'mixed-in',
    'listen': '127.0.0.1',
    'listen_port': 7890,
    'sniff': true,
  },
  <String, dynamic>{
    'type': 'tun',
    'tag': 'tun-in',
    'interface_name': 'utun99',
    'address': <String>['172.19.0.1/30'],
    'mtu': 9000,
    'stack': 'mixed',
    'auto_route': true,
    'strict_route': true,
  },
];

Map<String, dynamic> _sampleDnsConfig({int ruleCount = 3}) => <String, dynamic>{
  'final': 'dns-remote',
  'strategy': 'prefer_ipv4',
  'independent_cache': true,
  'disable_cache': false,
  'reverse_mapping': true,
  'servers': <Map<String, dynamic>>[
    <String, dynamic>{
      'tag': 'dns-remote',
      'type': 'https',
      'server': '1.1.1.1',
      'server_port': 443,
      'path': '/dns-query',
      'detour': 'proxy',
    },
    <String, dynamic>{
      'tag': 'dns-direct',
      'type': 'udp',
      'server': '223.5.5.5',
      'server_port': 53,
    },
    <String, dynamic>{
      'tag': 'dns-fakeip',
      'type': 'fakeip',
      'inet4_range': '198.18.0.0/15',
      'inet6_range': 'fc00::/18',
    },
  ],
  'rules': <Map<String, dynamic>>[
    for (var i = 0; i < ruleCount; i++)
      <String, dynamic>{
        'rule_set': <String>['geosite-cn-$i'],
        'server': i.isEven ? 'dns-direct' : 'dns-remote',
      },
  ],
};

List<Map<String, dynamic>> _sampleOutbounds({int nodeCount = 4}) =>
    <Map<String, dynamic>>[
      <String, dynamic>{
        'tag': 'direct',
        'type': 'direct',
      },
      <String, dynamic>{
        'tag': '🇭🇰 香港',
        'type': 'urltest',
        'outbounds': <String>['hk-0', 'hk-1', 'hk-2', 'hk-3', 'hk-4'],
        'url': 'https://www.gstatic.com/generate_204',
      },
      <String, dynamic>{
        'tag': 'proxy',
        'type': 'selector',
        'default': '🇭🇰 香港',
        'outbounds': <String>['🇭🇰 香港', 'direct', 'hk-0'],
      },
      for (var i = 0; i < nodeCount; i++)
        <String, dynamic>{
          'tag': 'hk-$i',
          'type': i.isEven ? 'vless' : 'trojan',
          'server': 'edge-$i.example.com',
          'server_port': 443 + i,
        },
      <String, dynamic>{
        'tag': 'block',
        'type': 'block',
      },
    ];

Map<String, dynamic> _sampleRouteConfig({int ruleCount = 3}) =>
    <String, dynamic>{
      'final': 'proxy',
      'default_domain_resolver': 'dns-direct',
      'auto_detect_interface': true,
      'find_process': false,
      'override_android_vpn': true,
      'rule_set': <Map<String, dynamic>>[
        <String, dynamic>{
          'tag': 'geosite-cn',
          'type': 'remote',
          'format': 'binary',
          'url':
              'https://testingcf.jsdelivr.net/gh/SagerNet/sing-geosite@rule-set/geosite-cn.srs',
        },
        <String, dynamic>{
          'tag': 'custom-local',
          'type': 'local',
          'format': 'source',
          'path': '/etc/sing-box/rules/custom.json',
        },
      ],
      'rules': <Map<String, dynamic>>[
        <String, dynamic>{'action': 'sniff'},
        for (var i = 1; i < ruleCount; i++)
          <String, dynamic>{
            'domain_suffix': <String>['example-$i.com'],
            'outbound': i.isEven ? 'direct' : 'proxy',
          },
      ],
    };

Map<String, dynamic> _sampleExperimentalConfig() => <String, dynamic>{
  'clash_api': <String, dynamic>{
    'external_controller': '127.0.0.1:19090',
    'secret': 'super-secret-token',
    'default_mode': 'rule',
    'external_ui': 'ui',
  },
  'cache_file': <String, dynamic>{
    'enabled': true,
    'path': 'cache.db',
    'store_fakeip': true,
    'store_rdrc': false,
  },
};

Map<String, dynamic> _sampleNtpConfig() => <String, dynamic>{
  'enabled': true,
  'server': 'time.apple.com',
  'server_port': 123,
  'interval': '30m',
  'detour': 'direct',
  'domain_resolver': 'dns-direct',
};

Widget _allCards({int dnsRules = 3, int routeRules = 3, int nodes = 4}) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      KernelConfigLogCard(
        config: _sampleLogConfig(),
        onChanged: ({level, timestamp, disabled, output}) {},
        onDeleteSection: () {},
      ),
      const SizedBox(height: 12),
      KernelConfigInboundsCard(
        inbounds: _sampleInbounds(),
        takeoverNote: '本机入站将由设置接管',
        onAdd: () {},
        onEdit: (_) {},
        onDelete: (_) {},
      ),
      const SizedBox(height: 12),
      KernelConfigDnsCard(
        config: _sampleDnsConfig(ruleCount: dnsRules),
        dnsServerTags: const ['dns-remote', 'dns-direct', 'dns-fakeip'],
        onGlobalChanged:
            ({
              finalServer,
              strategy,
              independentCache,
              disableCache,
              reverseMapping,
            }) {},
        onAddServer: () {},
        onEditServer: (_) {},
        onDeleteServer: (_) {},
        onAddRule: () {},
        onEditRule: (_) {},
        onDeleteRule: (_) {},
        onReorderRule: (_, _) {},
      ),
      const SizedBox(height: 12),
      KernelConfigOutboundsCard(
        outbounds: _sampleOutbounds(nodeCount: nodes),
        onAdd: () {},
        onEdit: (_) {},
        onDelete: (_) {},
      ),
      const SizedBox(height: 12),
      KernelConfigRouteCard(
        config: _sampleRouteConfig(ruleCount: routeRules),
        outboundTags: const ['proxy', 'direct', 'block'],
        dnsServerTags: const ['dns-remote', 'dns-direct'],
        onGlobalChanged:
            ({
              finalOutbound,
              defaultDomainResolver,
              autoDetectInterface,
              findProcess,
              overrideAndroidVpn,
            }) {},
        onAddRuleSet: () {},
        onEditRuleSet: (_) {},
        onDeleteRuleSet: (_) {},
        onAddRule: () {},
        onEditRule: (_) {},
        onDeleteRule: (_) {},
        onReorderRule: (_, _) {},
      ),
      const SizedBox(height: 12),
      KernelConfigExperimentalCard(
        config: _sampleExperimentalConfig(),
        onClashApiChanged:
            ({externalController, secret, defaultMode, externalUi}) {},
        onCacheFileChanged: ({enabled, path, storeFakeip, storeRdrc}) {},
      ),
      const SizedBox(height: 12),
      KernelConfigNtpCard(
        config: _sampleNtpConfig(),
        outboundTags: const ['direct', 'proxy'],
        dnsServerTags: const ['dns-direct', 'dns-remote'],
        onChanged:
            ({enabled, server, serverPort, interval, detour, domainResolver}) {},
        onDeleteSection: () {},
      ),
      const SizedBox(height: 12),
      KernelConfigGenericSectionCard(
        jsonKey: 'endpoints',
        value: const <Map<String, dynamic>>[
          <String, dynamic>{'tag': 'wg-ep', 'type': 'wireguard'},
        ],
        onEdit: () {},
        onDelete: () {},
      ),
      const SizedBox(height: 12),
      KernelConfigGenericSectionCard(
        jsonKey: 'certificate',
        value: const <String, dynamic>{
          'store': 'system',
          'certificate_path': <String>['/etc/ssl/cert.pem'],
        },
        onEdit: () {},
        onDelete: () {},
      ),
    ],
  );
}

Future<void> _scrollAndTap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  for (final width in <double>[380, 900]) {
    for (final dark in <bool>[false, true]) {
      testWidgets(
        'renders all section cards cleanly (${dark ? "dark" : "light"}, ${width.toInt()}px)',
        (tester) async {
          tester.view.physicalSize = Size(width, 2400);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            _wrapTestApp(_allCards(), width: width, dark: dark),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.text('日志'), findsOneWidget);
          expect(find.text('入站'), findsOneWidget);
          expect(find.text('DNS'), findsOneWidget);
          expect(find.text('出站与策略组'), findsOneWidget);
          expect(find.text('路由'), findsOneWidget);
          expect(find.text('实验性功能'), findsOneWidget);
          expect(find.text('NTP 时间同步'), findsOneWidget);
          expect(find.text('端点'), findsOneWidget);
          expect(find.text('证书'), findsOneWidget);
        },
      );
    }
  }

  testWidgets('liquid glass mode uses zero nested MeridianGlassSurface', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _wrapTestApp(_allCards(), width: 900, dark: true, liquidGlass: true),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(MeridianGlassSurface), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('KernelConfigLogCard invokes inline edit callbacks', (
    tester,
  ) async {
    String? nextLevel;
    bool? nextTimestamp;
    bool? nextDisabled;
    String? nextOutput;
    var deleted = false;

    await tester.pumpWidget(
      _wrapTestApp(
        KernelConfigLogCard(
          config: _sampleLogConfig(),
          onChanged: ({level, timestamp, disabled, output}) {
            if (level != null) nextLevel = level;
            if (timestamp != null) nextTimestamp = timestamp;
            if (disabled != null) nextDisabled = disabled;
            if (output != null) nextOutput = output;
          },
          onDeleteSection: () => deleted = true,
        ),
        width: 720,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('log-level-debug')));
    await tester.pump();
    expect(nextLevel, 'debug');

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('log-timestamp-switch')),
        matching: find.byType(Switch),
      ),
    );
    await tester.pump();
    expect(nextTimestamp, isFalse);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('log-disabled-switch')),
        matching: find.byType(Switch),
      ),
    );
    await tester.pump();
    expect(nextDisabled, isTrue);

    final outputField = find.descendant(
      of: find.byKey(const ValueKey('log-output-field')),
      matching: find.byType(TextField),
    );
    await tester.enterText(outputField, '/var/log/sing-box.log');
    await tester.pump();
    await tester.tap(find.byTooltip('应用修改'));
    await tester.pump();
    expect(nextOutput, '/var/log/sing-box.log');

    await tester.tap(find.text('删除字段'));
    await tester.pump();
    expect(deleted, isTrue);
  });

  testWidgets('KernelConfigInboundsCard shows takeover note and callbacks', (
    tester,
  ) async {
    var added = false;
    int? edited;
    int? deleted;

    await tester.pumpWidget(
      _wrapTestApp(
        KernelConfigInboundsCard(
          inbounds: _sampleInbounds(),
          takeoverNote: '由本机设置接管',
          onAdd: () => added = true,
          onEdit: (i) => edited = i,
          onDelete: (i) => deleted = i,
        ),
        width: 720,
      ),
    );

    expect(find.text('由本机设置接管'), findsOneWidget);
    expect(find.text('127.0.0.1:7890'), findsOneWidget);
    expect(find.textContaining('MTU 9000'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('inbounds-add-btn')));
    await tester.tap(find.byKey(const ValueKey('inbound-edit-1')));
    await tester.tap(find.byKey(const ValueKey('inbound-delete-0')));
    expect(added, isTrue);
    expect(edited, 1);
    expect(deleted, 0);
  });

  testWidgets('KernelConfigDnsCard handles globals, fakeip, reorder, and cap', (
    tester,
  ) async {
    String? nextFinal;
    String? nextStrategy;
    bool? nextIndepCache;
    (int, int)? reordered;
    int? editedServer;
    int? deletedRule;

    await tester.pumpWidget(
      _wrapTestApp(
        KernelConfigDnsCard(
          config: _sampleDnsConfig(ruleCount: 25),
          dnsServerTags: const ['dns-remote', 'dns-direct', 'dns-fakeip'],
          onGlobalChanged:
              ({
                finalServer,
                strategy,
                independentCache,
                disableCache,
                reverseMapping,
              }) {
                if (finalServer != null) nextFinal = finalServer;
                if (strategy != null) nextStrategy = strategy;
                if (independentCache != null) nextIndepCache = independentCache;
              },
          onAddServer: () {},
          onEditServer: (i) => editedServer = i,
          onDeleteServer: (_) {},
          onAddRule: () {},
          onEditRule: (_) {},
          onDeleteRule: (i) => deletedRule = i,
          onReorderRule: (a, b) => reordered = (a, b),
          summarizeRule: (rule) => 'custom:${rule['server']}',
        ),
        width: 820,
      ),
    );

    expect(find.text('FakeIP 198.18.0.0/15'), findsOneWidget);
    expect(find.text('custom:dns-direct'), findsWidgets);
    expect(find.text('展开全部 25 条'), findsOneWidget);
    expect(find.byKey(const ValueKey('dns-rule-edit-24')), findsNothing);

    await _scrollAndTap(tester, find.byKey(const ValueKey('dns-rules-expand-toggle')));
    expect(find.byKey(const ValueKey('dns-rule-edit-24')), findsOneWidget);

    await _scrollAndTap(tester, find.byKey(const ValueKey('dns-rule-down-0')));
    expect(reordered, (0, 1));

    await _scrollAndTap(tester, find.byKey(const ValueKey('dns-server-edit-2')));
    expect(editedServer, 2);

    await _scrollAndTap(tester, find.byKey(const ValueKey('dns-rule-delete-1')));
    expect(deletedRule, 1);

    await _scrollAndTap(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('dns-independent-cache-switch')),
        matching: find.byType(Switch),
      ),
    );
    expect(nextIndepCache, isFalse);

    await _scrollAndTap(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('dns-final-dropdown')),
        matching: find.byType(DropdownButtonFormField<String>),
      ),
    );
    await tester.tap(find.text('dns-direct').last);
    await tester.pumpAndSettle();
    expect(nextFinal, 'dns-direct');

    await _scrollAndTap(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('dns-strategy-dropdown')),
        matching: find.byType(DropdownButtonFormField<String>),
      ),
    );
    await tester.tap(find.text('ipv4_only').last);
    await tester.pumpAndSettle();
    expect(nextStrategy, 'ipv4_only');
  });

  testWidgets(
    'KernelConfigOutboundsCard partitions, preserves original indices, flags, searches, and caps',
    (tester) async {
      int? editedIndex;
      int? deletedIndex;
      final outbounds = _sampleOutbounds(nodeCount: 20);
      // Indices: 0=direct, 1=🇭🇰 香港 (group), 2=proxy (group), 3..22=hk-0..hk-19, 23=block

      await tester.pumpWidget(
        _wrapTestApp(
          KernelConfigOutboundsCard(
            outbounds: outbounds,
            onAdd: () {},
            onEdit: (i) => editedIndex = i,
            onDelete: (i) => deletedIndex = i,
          ),
          width: 820,
        ),
      );

      expect(find.byType(RegionFlagBadge), findsWidgets);
      expect(find.text('展开全部 22 个节点'), findsOneWidget);
      expect(find.byKey(const ValueKey('outbound-edit-23')), findsNothing);

      // Edit region group -> original index 1
      await tester.tap(find.byKey(const ValueKey('outbound-edit-1')));
      expect(editedIndex, 1);

      // Edit first node (hk-0) -> original index 3
      await tester.tap(find.byKey(const ValueKey('outbound-delete-3')));
      expect(deletedIndex, 3);

      // Search filters to block -> original index 23
      await tester.enterText(
        find.byKey(const ValueKey('outbounds-search-field')),
        'block',
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('outbound-edit-23')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('outbound-edit-23')));
      expect(editedIndex, 23);

      // Clear search and expand all
      await _scrollAndTap(tester, find.byTooltip('清空搜索'));
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('outbounds-nodes-expand-toggle')),
      );
      expect(find.byKey(const ValueKey('outbound-edit-23')), findsOneWidget);
    },
  );

  testWidgets('KernelConfigRouteCard handles rule sets, rules cap, and reorder', (
    tester,
  ) async {
    int? editedRuleSet;
    (int, int)? reordered;
    bool? nextFindProcess;

    await tester.pumpWidget(
      _wrapTestApp(
        KernelConfigRouteCard(
          config: _sampleRouteConfig(ruleCount: 24),
          outboundTags: const ['proxy', 'direct', 'block'],
          dnsServerTags: const ['dns-remote', 'dns-direct'],
          onGlobalChanged:
              ({
                finalOutbound,
                defaultDomainResolver,
                autoDetectInterface,
                findProcess,
                overrideAndroidVpn,
              }) {
                if (findProcess != null) nextFindProcess = findProcess;
              },
          onAddRuleSet: () {},
          onEditRuleSet: (i) => editedRuleSet = i,
          onDeleteRuleSet: (_) {},
          onAddRule: () {},
          onEditRule: (_) {},
          onDeleteRule: (_) {},
          onReorderRule: (a, b) => reordered = (a, b),
        ),
        width: 820,
      ),
    );

    expect(find.text('geosite-cn'), findsOneWidget);
    expect(find.text('展开全部 24 条'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('ruleset-edit-1')));
    expect(editedRuleSet, 1);

    await tester.tap(find.byKey(const ValueKey('route-rule-down-0')));
    expect(reordered, (0, 1));

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('route-find-process-switch')),
        matching: find.byType(Switch),
      ),
    );
    await tester.pump();
    expect(nextFindProcess, isTrue);

    await _scrollAndTap(
      tester,
      find.byKey(const ValueKey('route-rules-expand-toggle')),
    );
    expect(find.byKey(const ValueKey('route-rule-edit-23')), findsOneWidget);
  });

  testWidgets('KernelConfigExperimentalCard toggles secret visibility & modes', (
    tester,
  ) async {
    String? nextMode;
    bool? nextStoreRdrc;

    await tester.pumpWidget(
      _wrapTestApp(
        KernelConfigExperimentalCard(
          config: _sampleExperimentalConfig(),
          onClashApiChanged:
              ({externalController, secret, defaultMode, externalUi}) {
                if (defaultMode != null) nextMode = defaultMode;
              },
          onCacheFileChanged: ({enabled, path, storeFakeip, storeRdrc}) {
            if (storeRdrc != null) nextStoreRdrc = storeRdrc;
          },
        ),
        width: 780,
      ),
    );

    final secretTextField = find.descendant(
      of: find.byKey(const ValueKey('exp-clash-secret-field')),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(secretTextField).obscureText, isTrue);

    await tester.tap(find.byTooltip('显示密钥'));
    await tester.pump();
    expect(tester.widget<TextField>(secretTextField).obscureText, isFalse);

    await tester.tap(find.byKey(const ValueKey('exp-mode-global')));
    await tester.pump();
    expect(nextMode, 'global');

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('exp-cache-rdrc-switch')),
        matching: find.byType(Switch),
      ),
    );
    await tester.pump();
    expect(nextStoreRdrc, isTrue);
  });

  testWidgets('KernelConfigNtpCard & GenericSectionCard invoke callbacks', (
    tester,
  ) async {
    bool? nextEnabled;
    int? nextPort;
    var ntpDeleted = false;
    var genericEdited = false;
    var genericDeleted = false;

    await tester.pumpWidget(
      _wrapTestApp(
        Column(
          children: [
            KernelConfigNtpCard(
              config: _sampleNtpConfig(),
              onChanged:
                  ({
                    enabled,
                    server,
                    serverPort,
                    interval,
                    detour,
                    domainResolver,
                  }) {
                    if (enabled != null) nextEnabled = enabled;
                    if (serverPort != null) nextPort = serverPort;
                  },
              onDeleteSection: () => ntpDeleted = true,
            ),
            const SizedBox(height: 12),
            KernelConfigGenericSectionCard(
              jsonKey: 'certificate',
              value: const <String, dynamic>{'store': 'system'},
              onEdit: () => genericEdited = true,
              onDelete: () => genericDeleted = true,
            ),
          ],
        ),
        width: 760,
      ),
    );

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('ntp-enabled-switch')),
        matching: find.byType(Switch),
      ),
    );
    await tester.pump();
    expect(nextEnabled, isFalse);

    final portField = find.descendant(
      of: find.byKey(const ValueKey('ntp-port-field')),
      matching: find.byType(TextField),
    );
    await tester.enterText(portField, '1234');
    await tester.pump();
    await tester.tap(find.byTooltip('应用修改'));
    await tester.pump();
    expect(nextPort, 1234);

    await tester.tap(find.text('删除字段').first);
    expect(ntpDeleted, isTrue);

    await tester.tap(find.byKey(const ValueKey('generic-edit-certificate')));
    expect(genericEdited, isTrue);

    await tester.tap(find.text('删除字段').last);
    expect(genericDeleted, isTrue);
  });
}
