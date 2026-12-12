import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/dns_route_builder.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/dns_rule_editor_dialog.dart';
import 'package:meridian/ui/widgets/meridian_dialog.dart';
import 'package:meridian/ui/widgets/route_rule_editor_dialog.dart';
import 'package:meridian/ui/widgets/rule_set_picker.dart';

void main() {
  group('RouteRuleAction / DnsRuleAction 官方英文枚举', () {
    test('label 与 id 一致，不做中文翻译', () {
      for (final action in RouteRuleAction.values) {
        expect(action.label, action.id);
      }
      for (final action in DnsRuleAction.values) {
        expect(action.label, action.id);
      }
      expect(
        RouteRuleAction.values.map((e) => e.id).toList(),
        [
          'route',
          'route-options',
          'bypass',
          'reject',
          'hijack-dns',
          'sniff',
          'resolve',
        ],
      );
      expect(
        DnsRuleAction.values.map((e) => e.id).toList(),
        [
          'route',
          'route-options',
          'reject',
          'predefined',
          'evaluate',
          'respond',
        ],
      );
    });

    test('旧 settings.json 的动作迁移', () {
      expect(
        RouteRule.fromJson({'id': 'r', 'name': 'r', 'action': 'proxy'}).action,
        RouteRuleAction.route,
      );
      expect(
        RouteRule.fromJson({'id': 'r', 'name': 'r', 'action': 'proxy'}).outbound,
        'proxy',
      );
      expect(
        RouteRule.fromJson({'id': 'r', 'name': 'r', 'action': 'direct'})
            .outbound,
        'direct',
      );
      expect(
        RouteRule.fromJson({'id': 'r', 'name': 'r', 'action': 'block'}).action,
        RouteRuleAction.reject,
      );
      expect(
        RouteRule.fromJson({'id': 'r', 'name': 'r', 'sniff': true}).action,
        RouteRuleAction.sniff,
      );
      expect(
        RouteRule.fromJson({'id': 'r', 'name': 'r', 'hijackDns': true}).action,
        RouteRuleAction.hijackDns,
      );
      expect(DnsRuleAction.fromId('route_server'), DnsRuleAction.route);
      expect(DnsRuleAction.fromId('direct'), DnsRuleAction.route);
    });
  });

  group('buildRouteRules 动作输出', () {
    test('route 无附加选项时只写 outbound，并映射真实 tag', () {
      final built = buildRouteRules(
        const [
          RouteRule(
            id: 'a',
            domainSuffixes: ['.cn'],
            action: RouteRuleAction.route,
            outbound: 'proxy',
          ),
          RouteRule(
            id: 'b',
            domainSuffixes: ['.cn'],
            action: RouteRuleAction.route,
            outbound: 'direct',
          ),
        ],
        proxyTag: 'connect',
        directTag: '直连',
      );
      expect(built[0], {
        'domain_suffix': ['.cn'],
        'outbound': 'connect',
      });
      expect(built[1], {
        'domain_suffix': ['.cn'],
        'outbound': '直连',
      });
    });

    test('route 带 override 参数时写出 action: route', () {
      final built = buildRouteRules(
        const [
          RouteRule(
            id: 'r',
            domainSuffixes: ['a.example'],
            action: RouteRuleAction.route,
            outbound: 'proxy',
            overrideAddress: '1.2.3.4',
            overridePort: 8443,
          ),
        ],
      );
      expect(built.single, {
        'domain_suffix': ['a.example'],
        'action': 'route',
        'outbound': 'proxy',
        'override_address': '1.2.3.4',
        'override_port': 8443,
      });
    });

    test('route-options 空参数被跳过，带参数正常输出', () {
      expect(
        buildRouteRules(const [
          RouteRule(
            id: 'r',
            domainSuffixes: ['a.example'],
            action: RouteRuleAction.routeOptions,
          ),
        ]),
        isEmpty,
      );
      final built = buildRouteRules(const [
        RouteRule(
          id: 'r',
          domainSuffixes: ['a.example'],
          action: RouteRuleAction.routeOptions,
          udpConnect: true,
          tlsFragment: true,
          tlsRecordFragment: true,
        ),
      ]);
      expect(built.single['action'], 'route-options');
      expect(built.single['udp_connect'], isTrue);
      // tls_fragment 与 tls_record_fragment 互斥，优先前者。
      expect(built.single['tls_fragment'], isTrue);
      expect(built.single.containsKey('tls_record_fragment'), isFalse);
    });

    test('bypass / reject / hijack-dns / sniff / resolve', () {
      final built = buildRouteRules(
        const [
          RouteRule(
            id: 'bypass',
            domainSuffixes: ['a.example'],
            action: RouteRuleAction.bypass,
            outbound: 'direct',
          ),
          RouteRule(
            id: 'reject',
            domainSuffixes: ['b.example'],
            action: RouteRuleAction.reject,
            rejectMethod: 'drop',
          ),
          RouteRule(
            id: 'hijack',
            inboundTags: ['mixed-in'],
            action: RouteRuleAction.hijackDns,
          ),
          RouteRule(
            id: 'sniff',
            inboundTags: ['tun-in'],
            action: RouteRuleAction.sniff,
            sniffers: ['tls', 'http'],
            sniffTimeout: '300ms',
          ),
          RouteRule(
            id: 'resolve',
            domainSuffixes: ['c.example'],
            action: RouteRuleAction.resolve,
            resolveServer: 'dns-remote',
            resolveStrategy: 'prefer_ipv4',
            resolveDisableCache: true,
          ),
        ],
        directTag: '直连',
      );
      expect(built[0], {
        'domain_suffix': ['a.example'],
        'action': 'bypass',
        'outbound': '直连',
      });
      expect(built[1], {
        'domain_suffix': ['b.example'],
        'action': 'reject',
        'method': 'drop',
      });
      expect(built[2], {
        'inbound': ['mixed-in'],
        'protocol': 'dns',
        'action': 'hijack-dns',
      });
      expect(built[3], {
        'inbound': ['tun-in'],
        'action': 'sniff',
        'sniffer': ['tls', 'http'],
        'timeout': '300ms',
      });
      expect(built[4], {
        'domain_suffix': ['c.example'],
        'action': 'resolve',
        'server': 'dns-remote',
        'strategy': 'prefer_ipv4',
        'disable_cache': true,
      });
    });

    test('reject method=drop 时不再写 no_drop', () {
      final built = buildRouteRules(const [
        RouteRule(
          id: 'r',
          domainSuffixes: ['a.example'],
          action: RouteRuleAction.reject,
          rejectMethod: 'drop',
          rejectNoDrop: true,
        ),
      ]);
      expect(built.single.containsKey('no_drop'), isFalse);
    });

    test('旧 sniff / hijackDns 布尔字段仍然生效', () {
      final built = buildRouteRules(const [
        RouteRule(id: 's', sniff: true),
        RouteRule(id: 'h', hijackDns: true),
      ]);
      expect(built[0], {'action': 'sniff'});
      expect(built[1], {'protocol': 'dns', 'action': 'hijack-dns'});
    });
  });

  group('buildDnsRules 动作输出', () {
    test('route 无选项只写 server（内置规则逐字节兼容）', () {
      final built = buildDnsRules(const [
        DnsRule(
          id: 'd',
          domainSuffixes: ['.cn'],
          server: 'dns-direct',
        ),
      ]);
      expect(built.single, {
        'domain_suffix': ['.cn'],
        'server': 'dns-direct',
      });
    });

    test('route 带选项写出 action: route', () {
      final built = buildDnsRules(const [
        DnsRule(
          id: 'd',
          domainSuffixes: ['a.example'],
          server: 'dns-remote',
          strategy: 'prefer_ipv4',
          rewriteTtl: 60,
        ),
      ]);
      expect(built.single, {
        'domain_suffix': ['a.example'],
        'action': 'route',
        'server': 'dns-remote',
        'strategy': 'prefer_ipv4',
        'rewrite_ttl': 60,
      });
    });

    test('route-options / reject / predefined / evaluate / respond', () {
      final built = buildDnsRules(const [
        DnsRule(
          id: 'ro',
          domainSuffixes: ['a.example'],
          action: DnsRuleAction.routeOptions,
          disableCache: true,
        ),
        DnsRule(
          id: 'reject',
          domainSuffixes: ['b.example'],
          action: DnsRuleAction.reject,
          rejectMethod: 'drop',
        ),
        DnsRule(
          id: 'pre',
          domainSuffixes: ['c.example'],
          action: DnsRuleAction.predefined,
          predefinedRcode: 'NXDOMAIN',
          predefinedAnswers: ['localhost. IN A 127.0.0.1'],
        ),
        DnsRule(
          id: 'eval',
          domainSuffixes: ['d.example'],
          action: DnsRuleAction.evaluate,
          server: 'dns-remote',
        ),
        DnsRule(
          id: 'respond',
          domainSuffixes: ['e.example'],
          action: DnsRuleAction.respond,
        ),
      ]);
      expect(built[0]['action'], 'route-options');
      expect(built[0]['disable_cache'], isTrue);
      expect(built[1], {
        'domain_suffix': ['b.example'],
        'action': 'reject',
        'method': 'drop',
      });
      expect(built[2], {
        'domain_suffix': ['c.example'],
        'action': 'predefined',
        'rcode': 'NXDOMAIN',
        'answer': ['localhost. IN A 127.0.0.1'],
      });
      expect(built[3], {
        'domain_suffix': ['d.example'],
        'action': 'evaluate',
        'server': 'dns-remote',
      });
      expect(built[4], {
        'domain_suffix': ['e.example'],
        'action': 'respond',
      });
    });

    test('空 route-options 不生成规则', () {
      expect(
        buildDnsRules(const [
          DnsRule(
            id: 'd',
            domainSuffixes: ['a.example'],
            action: DnsRuleAction.routeOptions,
          ),
        ]),
        isEmpty,
      );
    });

    test('rule_set 只在已知 tag 集合里输出，未知引用被剔除', () {
      const rule = DnsRule(
        id: 'd',
        domainSuffixes: ['a.example'],
        ruleSets: ['geosite-cn', 'missing-set'],
        server: 'dns-direct',
      );
      // 默认不输出 rule_set，避免精简配置 rule-set not found。
      expect(buildDnsRules(const [rule]).single.containsKey('rule_set'), isFalse);
      final built = buildDnsRules(
        const [rule],
        knownRuleSetTags: const {'geosite-cn'},
      );
      expect(built.single['rule_set'], ['geosite-cn']);
    });

    test('只有被剔除的 rule_set 时整条跳过，不会退化成匹配全部', () {
      expect(
        buildDnsRules(const [
          DnsRule(
            id: 'd',
            ruleSets: ['missing-set'],
            server: 'dns-direct',
          ),
        ]),
        isEmpty,
      );
    });
  });

  group('规则摘要使用英文动作名', () {
    test('DNS / 路由摘要', () {
      expect(
        formatDnsRuleSummary(const DnsRule(
          id: 'd',
          domainSuffixes: ['.cn'],
          server: 'dns-direct',
        )),
        'domain_suffix .cn → route (dns-direct)',
      );
      expect(
        formatRouteRuleSummary(const RouteRule(
          id: 'r',
          domainSuffixes: ['.cn'],
          action: RouteRuleAction.route,
          outbound: 'direct',
        )),
        'domain_suffix .cn → route (direct)',
      );
      expect(
        formatRouteRuleSummary(const RouteRule(
          id: 'r',
          action: RouteRuleAction.reject,
        )),
        '匹配全部 → reject',
      );
      expect(
        formatRouteRuleSummary(const RouteRule(
          id: 'r',
          action: RouteRuleAction.sniff,
        )),
        '匹配全部 → sniff',
      );
    });
  });

  group('DNS 规则编辑器', () {
    testWidgets('动作面板联动，英文动作可选，route-options 空参数被拦截', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      DnsRule? captured;
      await tester.pumpWidget(
        _dialogHost<DnsRule>(
          onOpen: (context) => showDialog<DnsRule>(
            context: context,
            builder: (_) => const DnsRuleEditorDialog(
              title: '新增 DNS 规则',
              initial: DnsRule(id: 'd'),
            ),
          ),
          onResult: (value) => captured = value,
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      expect(find.text('规则名称'), findsNothing);
      for (final action in const [
        'route',
        'route-options',
        'reject',
        'predefined',
        'evaluate',
        'respond',
      ]) {
        expect(find.widgetWithText(ChoiceChip, action), findsOneWidget);
      }

      // route-options 无参数时保存被拦截。
      await tester.tap(find.widgetWithText(ChoiceChip, 'route-options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('route-options 至少需要一项参数'), findsOneWidget);
      expect(captured, isNull);

      // reject 显示 method 选项。
      await tester.tap(find.widgetWithText(ChoiceChip, 'reject'));
      await tester.pumpAndSettle();
      expect(find.text('method'), findsOneWidget);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(captured?.action, DnsRuleAction.reject);
      expect(tester.takeException(), isNull);
    });

    testWidgets('按分类添加匹配条件，枚举字段用 Chip 选择', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      DnsRule? captured;
      await tester.pumpWidget(
        _dialogHost<DnsRule>(
          onOpen: (context) => showDialog<DnsRule>(
            context: context,
            builder: (_) => const DnsRuleEditorDialog(
              title: '编辑 DNS 规则',
              initial: DnsRule(
                id: 'd',
                domainSuffixes: ['.cn'],
                server: 'dns-direct',
              ),
            ),
          ),
          onResult: (value) => captured = value,
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      // 已配置字段自动展开。
      expect(find.text('.cn'), findsOneWidget);

      await tester.ensureVisible(find.text('添加匹配条件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加匹配条件'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.widgetWithText(ActionChip, '查询类型 query_type'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, '查询类型 query_type'));
      await tester.pumpAndSettle();

      // 枚举字段渲染成 FilterChip。
      expect(find.widgetWithText(FilterChip, 'AAAA'), findsOneWidget);
      await tester.ensureVisible(find.widgetWithText(FilterChip, 'AAAA'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, 'AAAA'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(captured?.queryTypes, ['AAAA']);
      expect(captured?.domainSuffixes, ['.cn']);
      expect(tester.takeException(), isNull);
    });
  });

  group('路由规则编辑器', () {
    testWidgets('7 种英文动作联动不同参数面板', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      RouteRule? captured;
      await tester.pumpWidget(
        _dialogHost<RouteRule>(
          onOpen: (context) => showDialog<RouteRule>(
            context: context,
            builder: (_) => const RouteRuleEditorDialog(
              title: '新增路由规则',
              initial: RouteRule(id: 'r'),
            ),
          ),
          onResult: (value) => captured = value,
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      expect(find.text('规则名称'), findsNothing);
      for (final action in const [
        'route',
        'route-options',
        'bypass',
        'reject',
        'hijack-dns',
        'sniff',
        'resolve',
      ]) {
        expect(find.widgetWithText(ChoiceChip, action), findsOneWidget);
      }

      // route 默认显示 outbound 选择器。
      expect(find.text('目标 outbound'), findsOneWidget);

      // sniff 显示 sniffer 枚举。
      await tester.tap(find.widgetWithText(ChoiceChip, 'sniff'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilterChip, 'tls'), findsOneWidget);

      // resolve 显示 strategy 枚举。
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'resolve'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'resolve'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ChoiceChip, 'prefer_ipv4'), findsOneWidget);

      // reject 显示 method。
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'reject'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'reject'));
      await tester.pumpAndSettle();
      expect(find.text('method'), findsOneWidget);

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(captured?.action, RouteRuleAction.reject);
      expect(tester.takeException(), isNull);
    });

    testWidgets('添加 rule_set 条件时基于已有规则集展示下拉选择并写入列表', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      RouteRule? captured;
      await tester.pumpWidget(
        _dialogHost<RouteRule>(
          onOpen: (context) => showDialog<RouteRule>(
            context: context,
            builder: (_) => const RouteRuleEditorDialog(
              title: '编辑路由规则',
              initial: RouteRule(id: 'r', outbound: 'proxy'),
              availableRuleSets: ['geosite-cn', 'geosite-openai'],
            ),
          ),
          onResult: (value) => captured = value,
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.byType(MeridianDialog), findsOneWidget);

      await tester.ensureVisible(find.text('添加匹配条件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加匹配条件'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.widgetWithText(ActionChip, '规则集 rule_set'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, '规则集 rule_set'));
      await tester.pumpAndSettle();

      expect(find.byType(MultiRuleSetDropdown), findsOneWidget);
      await tester.ensureVisible(find.byType(MultiRuleSetDropdown));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('geosite-openai').last);
      await tester.pumpAndSettle();

      expect(find.widgetWithText(InputChip, 'geosite-openai'), findsOneWidget);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(captured?.ruleSets, ['geosite-openai']);
      expect(tester.takeException(), isNull);
    });
  });
}

/// 打开对话框的最小宿主：点击按钮后 showDialog，结果通过 [onResult] 回传。
Widget _dialogHost<T>({
  required Future<T?> Function(BuildContext context) onOpen,
  required ValueChanged<T?> onResult,
}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: MeridianTheme.build(dark: false),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: ElevatedButton(
            onPressed: () async {
              final value = await onOpen(context);
              onResult(value);
            },
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
}
