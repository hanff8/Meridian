import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/categorized_outbound_picker.dart';
import 'package:meridian/ui/widgets/kernel_config_item_dialogs.dart';
import 'package:meridian/ui/widgets/rule_set_picker.dart';

Widget _harness({
  required Widget Function(BuildContext context) childBuilder,
  bool dark = false,
  Size surfaceSize = const Size(900, 800),
}) {
  return MaterialApp(
    theme: MeridianTheme.build(dark: dark),
    home: MediaQuery(
      data: MediaQueryData(size: surfaceSize),
      child: Scaffold(
        body: Builder(builder: childBuilder),
      ),
    ),
  );
}

Future<void> _openDialog(WidgetTester tester, Finder trigger) async {
  await tester.tap(trigger);
  await tester.pumpAndSettle();
}

Future<void> _scrollAndTap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _scrollAndEnter(
  WidgetTester tester,
  Finder finder,
  String text,
) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.enterText(finder, text);
  await tester.pumpAndSettle();
}

void main() {
  group('showInboundEditorDialog', () {
    testWidgets('edits mixed inbound, preserves extra keys, and omits untouched sniff',
        (tester) async {
      tester.view.physicalSize = const Size(900, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? result;
      await tester.pumpWidget(
        _harness(
          childBuilder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showInboundEditorDialog(
                context,
                initial: <String, dynamic>{
                  'tag': 'mixed-in',
                  'type': 'mixed',
                  'listen': '127.0.0.1',
                  'listen_port': 7890,
                  'tcp_fast_open': true,
                },
              );
            },
            child: const Text('open'),
          ),
        ),
      );

      await _openDialog(tester, find.text('open'));
      expect(tester.takeException(), isNull);

      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('inbound-tag-field')),
        'local-mixed',
      );
      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('inbound-port-field')),
        '17890',
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('inbound-save-button')),
      );

      expect(result, isNotNull);
      expect(result!['tag'], 'local-mixed');
      expect(result!['type'], 'mixed');
      expect(result!['listen'], '127.0.0.1');
      expect(result!['listen_port'], 17890);
      expect(result!['tcp_fast_open'], true);
      expect(result!.containsKey('sniff'), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('edits tun inbound reading legacy inet4_address on narrow dark screen',
        (tester) async {
      tester.view.physicalSize = const Size(380, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? result;
      await tester.pumpWidget(
        _harness(
          dark: true,
          surfaceSize: const Size(380, 780),
          childBuilder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showInboundEditorDialog(
                context,
                initial: <String, dynamic>{
                  'tag': 'tun-in',
                  'type': 'tun',
                  'inet4_address': '172.19.0.1/30',
                  'mtu': 9000,
                  'stack': 'mixed',
                  'auto_route': false,
                  'strict_route': false,
                  'sniff': true,
                  'endpoint_independent_nat': true,
                },
              );
            },
            child: const Text('open'),
          ),
        ),
      );

      await _openDialog(tester, find.text('open'));
      expect(find.text('172.19.0.1/30'), findsOneWidget);

      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('inbound-address-field')),
        '172.19.0.1/30, fdfe:dcba:9876::1/126',
      );
      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('inbound-mtu-field')),
        '1500',
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('inbound-auto-route-switch')),
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('inbound-save-button')),
      );

      expect(result, isNotNull);
      expect(result!['address'], <String>[
        '172.19.0.1/30',
        'fdfe:dcba:9876::1/126',
      ]);
      expect(result!['mtu'], 1500);
      expect(result!['auto_route'], true);
      expect(result!['sniff'], true);
      expect(result!['endpoint_independent_nat'], true);
      expect(tester.takeException(), isNull);
    });

    testWidgets('validates invalid port before closing', (tester) async {
      tester.view.physicalSize = const Size(900, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? result;
      await tester.pumpWidget(
        _harness(
          childBuilder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showInboundEditorDialog(
                context,
                initial: <String, dynamic>{
                  'tag': 'mixed-in',
                  'type': 'mixed',
                  'listen_port': 7890,
                },
              );
            },
            child: const Text('open'),
          ),
        ),
      );

      await _openDialog(tester, find.text('open'));
      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('inbound-port-field')),
        '99999',
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('inbound-save-button')),
      );

      expect(find.text('端口须为 1-65535'), findsOneWidget);
      expect(result, isNull);
      expect(tester.takeException(), isNull);
    });
  });

  group('showDnsServerEditorDialog', () {
    testWidgets('reads legacy address fallback and preserves unknown fields',
        (tester) async {
      tester.view.physicalSize = const Size(900, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? result;
      await tester.pumpWidget(
        _harness(
          childBuilder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showDnsServerEditorDialog(
                context,
                initial: <String, dynamic>{
                  'tag': 'dns-remote',
                  'type': 'https',
                  'address': 'dns.google',
                  'path': '/dns-query',
                  'client_subnet': '1.2.3.4/24',
                },
                outboundTags: const <String>['proxy', 'direct'],
                dnsTags: const <String>['dns-local', 'dns-remote'],
              );
            },
            child: const Text('open'),
          ),
        ),
      );

      await _openDialog(tester, find.text('open'));
      expect(find.text('dns.google'), findsOneWidget);

      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('dns-server-host-field')),
        '1.1.1.1',
      );
      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('dns-server-port-field')),
        '443',
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('dns-server-detour-dropdown')),
      );
      await tester.tap(find.text('proxy').last);
      await tester.pumpAndSettle();

      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('dns-server-save-button')),
      );

      expect(result, isNotNull);
      expect(result!['tag'], 'dns-remote');
      expect(result!['type'], 'https');
      expect(result!['server'], '1.1.1.1');
      expect(result!['server_port'], 443);
      expect(result!['path'], '/dns-query');
      expect(result!['detour'], 'proxy');
      expect(result!['client_subnet'], '1.2.3.4/24');
      expect(tester.takeException(), isNull);
    });

    testWidgets('edits fakeip ranges', (tester) async {
      tester.view.physicalSize = const Size(900, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? result;
      await tester.pumpWidget(
        _harness(
          childBuilder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showDnsServerEditorDialog(
                context,
                initial: <String, dynamic>{
                  'tag': 'dns-fakeip',
                  'type': 'fakeip',
                  'inet4_range': '198.18.0.0/15',
                },
              );
            },
            child: const Text('open'),
          ),
        ),
      );

      await _openDialog(tester, find.text('open'));
      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('dns-server-inet6-range-field')),
        'fc00::/18',
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('dns-server-save-button')),
      );

      expect(result, isNotNull);
      expect(result!['type'], 'fakeip');
      expect(result!['inet4_range'], '198.18.0.0/15');
      expect(result!['inet6_range'], 'fc00::/18');
      expect(tester.takeException(), isNull);
    });
  });

  group('showSingBoxRuleEditorDialog', () {
    testWidgets('edits route rule with chips and preserves extra keys',
        (tester) async {
      tester.view.physicalSize = const Size(900, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? result;
      await tester.pumpWidget(
        _harness(
          childBuilder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showSingBoxRuleEditorDialog(
                context,
                isDns: false,
                initial: <String, dynamic>{
                  'action': 'route',
                  'outbound': 'direct',
                  'rule_set': <String>['geosite-cn'],
                  'override_address': '1.2.3.4',
                },
                outboundTags: const <String>['proxy', 'direct'],
                dnsTags: const <String>['dns-direct'],
                ruleSetTags: const <String>['geosite-cn', 'geoip-cn'],
              );
            },
            child: const Text('open'),
          ),
        ),
      );

      await _openDialog(tester, find.text('open'));
      expect(find.byType(MultiRuleSetDropdown), findsOneWidget);
      expect(find.byType(CategorizedOutboundPicker), findsOneWidget);
      expect(find.text('输入规则集标签后添加'), findsNothing);

      final ruleSetDropdown = find.descendant(
        of: find.byKey(const ValueKey('rule-ruleset-dropdown')),
        matching: find.byType(DropdownButtonFormField<String>),
      );
      await _scrollAndTap(tester, ruleSetDropdown);
      await tester.tap(find.text('geoip-cn').last);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(InputChip, 'geoip-cn'), findsOneWidget);
      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('rule-domain-suffix-field')),
        'example.com, test.org',
      );
      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('rule-port-field')),
        '80, 443',
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('rule-ip-private-switch')),
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('rule-save-button')),
      );

      expect(result, isNotNull);
      expect(result!['action'], 'route');
      expect(result!['outbound'], 'direct');
      expect(result!['rule_set'], <String>['geosite-cn', 'geoip-cn']);
      expect(result!['domain_suffix'], <String>['example.com', 'test.org']);
      expect(result!['port'], <int>[80, 443]);
      expect(result!['ip_is_private'], true);
      expect(result!['override_address'], '1.2.3.4');
      expect(tester.takeException(), isNull);
    });

    testWidgets('picks pure node via CategorizedOutboundPicker tabs', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? result;
      await tester.pumpWidget(
        _harness(
          childBuilder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showSingBoxRuleEditorDialog(
                context,
                isDns: false,
                initial: <String, dynamic>{
                  'action': 'route',
                  'outbound': 'proxy',
                },
                strategyGroupTags: const <String>['proxy', 'direct'],
                nodeTags: const <String>['HK-01', 'JP-02'],
                ruleSetTags: const <String>['geosite-cn'],
              );
            },
            child: const Text('open'),
          ),
        ),
      );

      await _openDialog(tester, find.text('open'));
      expect(find.text('策略组 (2)'), findsOneWidget);
      expect(find.text('纯节点 (2)'), findsOneWidget);
      expect(find.text('输入规则集标签后添加'), findsNothing);

      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('outbound-tab-nodes')),
      );
      await _scrollAndTap(tester, find.text('JP-02'));
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('rule-save-button')),
      );

      expect(result, isNotNull);
      expect(result!['outbound'], 'JP-02');
      expect(tester.takeException(), isNull);
    });

    testWidgets('edits DNS rule disable_cache and server target', (tester) async {
      tester.view.physicalSize = const Size(900, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? result;
      await tester.pumpWidget(
        _harness(
          childBuilder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showSingBoxRuleEditorDialog(
                context,
                isDns: true,
                initial: <String, dynamic>{
                  'action': 'route',
                  'server': 'dns-direct',
                  'strategy': 'prefer_ipv4',
                },
                dnsTags: const <String>['dns-direct', 'dns-remote'],
                ruleSetTags: const <String>['geosite-cn'],
              );
            },
            child: const Text('open'),
          ),
        ),
      );

      await _openDialog(tester, find.text('open'));
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('rule-disable-cache-switch')),
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('rule-save-button')),
      );

      expect(result, isNotNull);
      expect(result!['server'], 'dns-direct');
      expect(result!['disable_cache'], true);
      expect(result!['strategy'], 'prefer_ipv4');
      expect(tester.takeException(), isNull);
    });

    testWidgets('handles exotic logical rule raw JSON validation and save',
        (tester) async {
      tester.view.physicalSize = const Size(900, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? result;
      await tester.pumpWidget(
        _harness(
          childBuilder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showSingBoxRuleEditorDialog(
                context,
                isDns: false,
                initial: <String, dynamic>{
                  'type': 'logical',
                  'mode': 'or',
                  'rules': <dynamic>[
                    <String, dynamic>{'port': 53},
                  ],
                  'action': 'hijack-dns',
                },
              );
            },
            child: const Text('open'),
          ),
        ),
      );

      await _openDialog(tester, find.text('open'));
      final rawField = find.descendant(
        of: find.byKey(const ValueKey('rule-raw-json')),
        matching: find.byType(TextField),
      );
      expect(rawField, findsOneWidget);

      await _scrollAndEnter(tester, rawField, '{broken');
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('rule-save-button')),
      );
      expect(result, isNull);
      expect(find.textContaining('JSON 格式错误'), findsOneWidget);

      await _scrollAndEnter(
        tester,
        rawField,
        '{"type":"logical","mode":"and","rules":[{"port":443}],"action":"reject"}',
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('rule-save-button')),
      );

      expect(result, isNotNull);
      expect(result!['type'], 'logical');
      expect(result!['mode'], 'and');
      expect(result!['action'], 'reject');
      expect(tester.takeException(), isNull);
    });
  });

  group('showRuleSetItemEditorDialog', () {
    testWidgets('edits remote rule set and preserves extra fields',
        (tester) async {
      tester.view.physicalSize = const Size(900, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? result;
      await tester.pumpWidget(
        _harness(
          childBuilder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showRuleSetItemEditorDialog(
                context,
                initial: <String, dynamic>{
                  'tag': 'geoip-cn',
                  'type': 'remote',
                  'format': 'binary',
                  'url': 'https://example.com/old.srs',
                  'http_client': 'custom-client',
                },
                outboundTags: const <String>['direct', 'proxy'],
              );
            },
            child: const Text('open'),
          ),
        ),
      );

      await _openDialog(tester, find.text('open'));
      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('ruleset-url-field')),
        'https://example.com/new.srs',
      );
      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('ruleset-interval-field')),
        '12h',
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('ruleset-save-button')),
      );

      expect(result, isNotNull);
      expect(result!['tag'], 'geoip-cn');
      expect(result!['url'], 'https://example.com/new.srs');
      expect(result!['update_interval'], '12h');
      expect(result!['http_client'], 'custom-client');
      expect(tester.takeException(), isNull);
    });
  });

  group('showOutboundEditorDialog', () {
    testWidgets('edits selector group with chips, default, and extra keys',
        (tester) async {
      tester.view.physicalSize = const Size(900, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? result;
      await tester.pumpWidget(
        _harness(
          childBuilder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showOutboundEditorDialog(
                context,
                initial: <String, dynamic>{
                  'tag': 'proxy',
                  'type': 'selector',
                  'outbounds': <String>['hk-1'],
                  'default': 'hk-1',
                  'custom_group_meta': 'keep-me',
                },
                availableTags: const <String>['hk-1', 'jp-1', 'direct'],
              );
            },
            child: const Text('open'),
          ),
        ),
      );

      await _openDialog(tester, find.text('open'));
      await _scrollAndTap(tester, find.widgetWithText(FilterChip, 'jp-1'));
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('outbound-interrupt-switch')),
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('outbound-save-button')),
      );

      expect(result, isNotNull);
      expect(result!['tag'], 'proxy');
      expect(result!['type'], 'selector');
      expect(result!['outbounds'], <String>['hk-1', 'jp-1']);
      expect(result!['default'], 'hk-1');
      expect(result!['interrupt_exist_connections'], true);
      expect(result!['custom_group_meta'], 'keep-me');
      expect(tester.takeException(), isNull);
    });

    testWidgets('edits urltest group and validates tolerance', (tester) async {
      tester.view.physicalSize = const Size(900, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? result;
      await tester.pumpWidget(
        _harness(
          childBuilder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showOutboundEditorDialog(
                context,
                initial: <String, dynamic>{
                  'tag': 'auto',
                  'type': 'urltest',
                  'outbounds': <String>['hk-1'],
                  'url': 'https://www.gstatic.com/generate_204',
                  'interval': '3m',
                  'tolerance': 50,
                  'idle_timeout': '30m',
                },
                availableTags: const <String>['hk-1', 'sg-1'],
              );
            },
            child: const Text('open'),
          ),
        ),
      );

      await _openDialog(tester, find.text('open'));
      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('outbound-tolerance-field')),
        'abc',
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('outbound-save-button')),
      );
      expect(find.text('容差须为非负整数'), findsOneWidget);
      expect(result, isNull);

      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('outbound-tolerance-field')),
        '100',
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('outbound-save-button')),
      );
      expect(result, isNotNull);
      expect(result!['tolerance'], 100);
      expect(result!['idle_timeout'], '30m');
      expect(tester.takeException(), isNull);
    });

    testWidgets('edits vless outbound preserving uuid, tls, and transport JSON',
        (tester) async {
      tester.view.physicalSize = const Size(900, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? result;
      await tester.pumpWidget(
        _harness(
          childBuilder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showOutboundEditorDialog(
                context,
                initial: <String, dynamic>{
                  'tag': 'hk-vless',
                  'type': 'vless',
                  'server': 'old.example.com',
                  'server_port': 443,
                  'uuid': '11111111-2222-3333-4444-555555555555',
                  'tls': <String, dynamic>{'enabled': true, 'server_name': 'sni'},
                  'transport': <String, dynamic>{'type': 'ws', 'path': '/ws'},
                },
                availableTags: const <String>['direct'],
                dnsTags: const <String>['dns-direct'],
              );
            },
            child: const Text('open'),
          ),
        ),
      );

      await _openDialog(tester, find.text('open'));
      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('outbound-server-field')),
        'new.example.com',
      );
      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('outbound-server-port-field')),
        '8443',
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('outbound-save-button')),
      );

      expect(result, isNotNull);
      expect(result!['server'], 'new.example.com');
      expect(result!['server_port'], 8443);
      expect(result!['uuid'], '11111111-2222-3333-4444-555555555555');
      expect(result!['tls'], <String, dynamic>{
        'enabled': true,
        'server_name': 'sni',
      });
      expect(result!['transport'], <String, dynamic>{
        'type': 'ws',
        'path': '/ws',
      });
      expect(tester.takeException(), isNull);
    });
  });

  group('showTopLevelSectionEditorDialog', () {
    testWidgets('adds section via preset chip and rejects duplicate keys',
        (tester) async {
      tester.view.physicalSize = const Size(900, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      ({String key, dynamic value})? result;
      await tester.pumpWidget(
        _harness(
          childBuilder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showTopLevelSectionEditorDialog(
                context,
                existingKeys: const <String>{'log', 'endpoints'},
              );
            },
            child: const Text('open'),
          ),
        ),
      );

      await _openDialog(tester, find.text('open'));
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('toplevel-preset-endpoints')),
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('toplevel-save-button')),
      );
      expect(find.text('字段已存在：endpoints'), findsOneWidget);
      expect(result, isNull);

      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('toplevel-preset-ntp')),
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('toplevel-save-button')),
      );
      expect(result, isNotNull);
      expect(result!.key, 'ntp');
      expect(result!.value, isA<Map<String, dynamic>>());
      expect((result!.value as Map<String, dynamic>)['enabled'], true);
      expect(tester.takeException(), isNull);
    });

    testWidgets('edits existing section and validates JSON', (tester) async {
      tester.view.physicalSize = const Size(900, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      ({String key, dynamic value})? result;
      await tester.pumpWidget(
        _harness(
          childBuilder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showTopLevelSectionEditorDialog(
                context,
                initialKey: 'certificate',
                initialValue: <String, dynamic>{'store': 'system'},
                existingKeys: const <String>{'certificate'},
              );
            },
            child: const Text('open'),
          ),
        ),
      );

      await _openDialog(tester, find.text('open'));
      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('toplevel-value-field')),
        '[invalid',
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('toplevel-save-button')),
      );
      expect(find.textContaining('JSON 格式错误'), findsOneWidget);
      expect(result, isNull);

      await _scrollAndEnter(
        tester,
        find.byKey(const ValueKey('toplevel-value-field')),
        '{"store":"mozilla","extra":123}',
      );
      await _scrollAndTap(
        tester,
        find.byKey(const ValueKey('toplevel-save-button')),
      );
      expect(result, isNotNull);
      expect(result!.key, 'certificate');
      expect(result!.value, <String, dynamic>{
        'store': 'mozilla',
        'extra': 123,
      });
      expect(tester.takeException(), isNull);
    });
  });
}
