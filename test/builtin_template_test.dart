import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/app_grouper.dart';
import 'package:meridian/core/config/builtin_template.dart';
import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/config/dns_route_builder.dart';
import 'package:meridian/core/config/node_grouper.dart';
import 'package:meridian/core/config/outbound_graph.dart';
import 'package:meridian/core/engine/ffi_engine.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';

/// 内置模板的结构与合法性测试。
///
/// 关键一条：用真实的 boxcore 内核跑 `check config`。模板是给 sing-box
/// 直接吃的，字段写错不会在 Dart 层暴露，只有内核能判定。

ProfileEntry _profile() {
  const nodes = <ProxyNode>[
    ProxyNode(
      tag: '香港 IEPL 01',
      protocol: 'vless',
      server: 'hk1.example.net',
      serverPort: 443,
      outboundConfig: {
        'type': 'vless',
        'tag': '香港 IEPL 01',
        'server': 'hk1.example.net',
        'server_port': 443,
        'uuid': '11111111-1111-1111-1111-111111111111',
      },
    ),
    ProxyNode(
      tag: '香港 IEPL 02',
      protocol: 'vless',
      server: 'hk2.example.net',
      serverPort: 443,
      outboundConfig: {
        'type': 'vless',
        'tag': '香港 IEPL 02',
        'server': 'hk2.example.net',
        'server_port': 443,
        'uuid': '11111111-1111-1111-1111-111111111112',
      },
    ),
    ProxyNode(
      tag: 'JP-Tokyo-01',
      protocol: 'trojan',
      server: 'jp1.example.net',
      serverPort: 443,
      outboundConfig: {
        'type': 'trojan',
        'tag': 'JP-Tokyo-01',
        'server': 'jp1.example.net',
        'server_port': 443,
        'password': 'pass',
      },
    ),
    ProxyNode(
      tag: 'US-LA-01',
      protocol: 'vmess',
      server: 'us1.example.net',
      serverPort: 443,
      outboundConfig: {
        'type': 'vmess',
        'tag': 'US-LA-01',
        'server': 'us1.example.net',
        'server_port': 443,
        'uuid': '22222222-2222-2222-2222-222222222222',
      },
    ),
    ProxyNode(
      tag: '未识别节点 X',
      protocol: 'shadowsocks',
      server: 'x.example.net',
      serverPort: 8388,
      outboundConfig: {
        'type': 'shadowsocks',
        'tag': '未识别节点 X',
        'server': 'x.example.net',
        'server_port': 8388,
        'method': 'aes-256-gcm',
        'password': 'p',
      },
    ),
  ];

  return ProfileEntry(
    id: 'p',
    name: 'demo',
    kind: ProfileKind.subscription,
    updatedAt: DateTime(2026, 1, 1),
    nodes: nodes,
  );
}

Map<String, dynamic> _build({bool tun = false, String? remoteDns}) {
  final cfg = BuiltinTemplate.synthesize(
    profile: _profile(),
    settings: AppSettings(
      tunEnabled: tun,
      remoteDns: remoteDns ?? 'https://1.1.1.1/dns-query',
    ),
  );
  return jsonDecode(cfg) as Map<String, dynamic>;
}

List<String> _tags(Map<String, dynamic> m) =>
    (m['outbounds'] as List).map((e) => e['tag'] as String).toList();

Map<String, dynamic> _outbound(Map<String, dynamic> m, String tag) =>
    (m['outbounds'] as List).firstWhere((e) => e['tag'] == tag)
        as Map<String, dynamic>;

List<String> _members(Map<String, dynamic> m, String tag) =>
    (_outbound(m, tag)['outbounds'] as List).cast<String>();

void main() {
  group('节点地区识别', () {
    test('中文名与缩写都能识别', () {
      expect(regionOfTag('香港 IEPL 01'), 'hk');
      expect(regionOfTag('HK-01'), 'hk');
      expect(regionOfTag('JP-Tokyo-01'), 'jp');
      expect(regionOfTag('美国 洛杉矶'), 'us');
      expect(regionOfTag('Singapore 02'), 'sg');
    });

    test('短缩写不会误命中长单词', () {
      // russia 里含 "us"，不能判成美国
      expect(regionOfTag('Russia Moscow'), 'ru');
      expect(regionOfTag('Turin'), isNot('tr'));
    });

    test('无法识别的节点返回 null', () {
      expect(regionOfTag('未识别节点 X'), isNull);
      expect(regionOfTag('node-01'), isNull);
    });

    test('分组按地区聚合且保持顺序', () {
      final groups = groupByRegion([
        '香港 IEPL 01',
        'JP-Tokyo-01',
        '香港 IEPL 02',
        '未识别节点 X',
      ]);
      final labels = groups.keys.map((g) => g.label).toList();
      expect(labels, ['香港', '日本']);
      expect(groups.values.first.length, 2);
    });
  });

  group('应用分组', () {
    test('常见服务都有覆盖', () {
      final ids = appCatalog.map((a) => a.id).toList();
      for (final expected in ['streaming', 'ai', 'social', 'dev', 'google']) {
        expect(ids, contains(expected));
      }
    });

    test('每个分组都有域名且不重复', () {
      final seen = <String>{};
      for (final group in appCatalog) {
        expect(group.domains, isNotEmpty, reason: '${group.id} 没有域名');
        expect(group.label, isNotEmpty);
        for (final d in group.domains) {
          expect(seen.add(d), isTrue, reason: '$d 在多个分组重复');
        }
      }
    });
  });

  group('模板结构', () {
    test('每个识别出的地区都是只含真实节点的 urltest', () {
      final m = _build();
      final tags = _tags(m);
      expect(tags, contains('region-hk'));
      expect(tags, contains('region-jp'));
      expect(tags, contains('region-us'));
      // 旧结构里的 region-*-auto 是组套组，已移除。
      expect(tags, isNot(contains('region-hk-auto')));
      expect(_outbound(m, 'region-hk')['type'], 'urltest');
      expect(_members(m, 'region-hk'), ['香港 IEPL 01', '香港 IEPL 02']);
      expect(
        tags.where((t) => t.contains('region-') && t.contains('null')),
        isEmpty,
      );
    });

    test('auto / region-* 都只包含真实节点', () {
      final m = _build();
      final groupTags = _tags(m).where(
        (t) =>
            t.startsWith('region-') ||
            t.startsWith('app-') ||
            const {'auto', 'connect', 'final', 'direct'}.contains(t),
      );
      final nodeTags = _tags(m).where((t) => !groupTags.contains(t));
      expect(_members(m, 'auto').toSet(), nodeTags.toSet());
      for (final tag in ['region-hk', 'region-jp', 'region-us']) {
        final members = _members(m, tag);
        expect(members, isNotEmpty);
        expect(members.where(groupTags.contains), isEmpty, reason: tag);
      }
    });

    test('每个应用分组都有 selector', () {
      final tags = _tags(_build());
      for (final app in appCatalog) {
        expect(tags, contains('app-${app.id}'));
      }
    });

    test('出站顺序为 app-* → region-* → auto → connect → final → 节点 → direct', () {
      final m = _build();
      final tags = _tags(m);
      final firstApp = tags.indexWhere((t) => t.startsWith('app-'));
      final firstRegion = tags.indexWhere((t) => t.startsWith('region-'));
      final autoIndex = tags.indexOf('auto');
      final connectIndex = tags.indexOf('connect');
      final finalIndex = tags.indexOf('final');
      final nodeIndex = tags.indexOf('香港 IEPL 01');
      final directIndex = tags.indexOf('direct');

      expect(firstApp, greaterThanOrEqualTo(0));
      expect(firstRegion, greaterThan(firstApp));
      expect(autoIndex, greaterThan(firstRegion));
      expect(connectIndex, greaterThan(autoIndex));
      expect(finalIndex, greaterThan(connectIndex));
      expect(nodeIndex, greaterThan(finalIndex));
      expect(directIndex, greaterThan(nodeIndex));
      expect(tags, isNot(contains('proxy')));
    });

    test('分组引用保持单向：app → connect → auto / region-*', () {
      final m = _build();
      final appMembers = _members(m, 'app-streaming');
      expect(appMembers, [
        'connect',
        'region-hk',
        'region-jp',
        'region-us',
        'direct',
      ]);
      expect(_outbound(m, 'app-streaming')['default'], 'connect');

      final connect = _outbound(m, 'connect');
      expect(connect['type'], 'selector');
      expect(_members(m, 'connect'), [
        'auto',
        'region-hk',
        'region-jp',
        'region-us',
        'direct',
      ]);
      expect(connect['default'], 'auto');

      final finalGroup = _outbound(m, 'final');
      expect(finalGroup['type'], 'selector');
      expect(_members(m, 'final'), [
        'connect',
        'auto',
        'region-hk',
        'region-jp',
        'region-us',
        'direct',
      ]);
      expect(finalGroup['default'], 'connect');

      // 任意 app / connect / final 都不能反向引用应用组。
      for (final tag in ['app-streaming', 'connect', 'final']) {
        expect(_members(m, tag).where((t) => t.startsWith('app-')), isEmpty);
      }
      expect(findOutboundGraphIssues(m), isEmpty);
    });

    test('关闭地区分组时成员相应缩减且引用图仍健康', () {
      final m = BuiltinTemplate.buildMap(
        profile: _profile(),
        settings: const AppSettings(),
        includeRegionGroups: false,
      );
      expect(_tags(m).where((t) => t.startsWith('region-')), isEmpty);
      expect(_members(m, 'app-streaming'), ['connect', 'direct']);
      expect(_members(m, 'connect'), ['auto', 'direct']);
      expect(_members(m, 'final'), ['connect', 'auto', 'direct']);
      expect(findOutboundGraphIssues(m), isEmpty);
    });

    test('关闭应用分组时不生成 app-* 且引用图仍健康', () {
      final m = BuiltinTemplate.buildMap(
        profile: _profile(),
        settings: const AppSettings(),
        includeAppGroups: false,
      );
      expect(_tags(m).where((t) => t.startsWith('app-')), isEmpty);
      expect(_members(m, 'connect'), [
        'auto',
        'region-hk',
        'region-jp',
        'region-us',
        'direct',
      ]);
      expect(findOutboundGraphIssues(m), isEmpty);
    });

    test('没有节点时不生成 auto / region-*，connect 与 final 退回 direct', () {
      final m = BuiltinTemplate.buildMap(
        profile: ProfileEntry(
          id: 'empty',
          name: 'empty',
          kind: ProfileKind.subscription,
          updatedAt: DateTime(2026, 1, 1),
          nodes: const [],
        ),
        settings: const AppSettings(),
      );
      final tags = _tags(m);
      expect(tags, isNot(contains('auto')));
      expect(tags.where((t) => t.startsWith('region-')), isEmpty);
      expect(_outbound(m, 'connect')['default'], 'direct');
      expect(_members(m, 'connect'), ['direct']);
      expect(_outbound(m, 'final')['default'], 'direct');
      expect(_members(m, 'final'), ['connect', 'direct']);
      expect(_members(m, 'app-streaming'), ['direct']);
      expect(
        (m['dns'] as Map)['servers'].toString(),
        isNot(contains('dns-remote')),
      );
      expect((m['route'] as Map)['final'], 'final');
      expect(findOutboundGraphIssues(m), isEmpty);
    });

    test('DNS 国内外分离', () {
      final servers = ((_build()['dns'] as Map)['servers'] as List).cast<Map>();
      final tags = servers.map((s) => s['tag']).toList();
      expect(tags, contains('dns-direct'));
      expect(tags, contains('dns-remote'));
      expect(tags, contains('dns-local'));
      // direct 出站没有任何拨号选项，detour 指向它会被内核拒绝。
      final direct = servers.firstWhere((s) => s['tag'] == 'dns-direct');
      expect(direct.containsKey('detour'), isFalse);
    });

    test('dns-remote 的出站 detour 是 connect', () {
      final servers = ((_build()['dns'] as Map)['servers'] as List).cast<Map>();
      final remote = servers.firstWhere((s) => s['tag'] == 'dns-remote');
      expect(remote['detour'], 'connect');
    });

    test('DoH 的 SNI 必须是域名而非裸 IP', () {
      for (final entry in {
        'https://1.1.1.1/dns-query': 'cloudflare-dns.com',
        'https://8.8.8.8/dns-query': 'dns.google',
        'https://223.5.5.5/dns-query': 'dns.alidns.com',
        'https://dns.google/dns-query': 'dns.google',
      }.entries) {
        final servers =
            ((_build(remoteDns: entry.key)['dns'] as Map)['servers'] as List)
                .cast<Map>();
        final remote = servers.firstWhere((s) => s['tag'] == 'dns-remote');
        final sni = (remote['tls'] as Map)['server_name'];
        expect(sni, entry.value, reason: '${entry.key} 的 SNI 不正确');
      }
    });

    test('路由规则包含应用分组与国内直连', () {
      final rules = ((_build()['route'] as Map)['rules'] as List).cast<Map>();
      final outbounds = rules.map((r) => r['outbound']).toList();
      expect(outbounds, contains('app-streaming'));
      expect(outbounds, contains('app-ai'));
      expect(outbounds, contains('connect'));
      expect(outbounds, contains('direct'));
      expect(outbounds, isNot(contains('proxy')));
      // 第一条必须是 sniff
      expect(rules.first['action'], 'sniff');
      expect((_build()['route'] as Map)['final'], 'final');
    });

    test('用户规则的 proxy 动作映射为 connect，route.final 映射为 final', () {
      final m = BuiltinTemplate.buildMap(
        profile: _profile(),
        settings: const AppSettings(
          routeRules: [
            RouteRule(
              id: 'custom-proxy',
              domainSuffixes: ['example.com'],
              action: RouteRuleAction.route,
              outbound: 'proxy',
            ),
          ],
        ),
      );
      final rules = ((m['route'] as Map)['rules'] as List).cast<Map>();
      final custom = rules.firstWhere(
        (r) => r['domain_suffix']?.toString() == '[example.com]',
      );
      expect(custom['outbound'], 'connect');
      expect((m['route'] as Map)['final'], 'final');
      expect(findOutboundGraphIssues(m), isEmpty);
    });

    test('关闭 DNS 时不输出 dns 块', () {
      final cfg = BuiltinTemplate.synthesize(
        profile: _profile(),
        settings: const AppSettings(dnsEnabled: false),
      );
      final m = jsonDecode(cfg) as Map<String, dynamic>;
      expect(m.containsKey('dns'), isFalse);
      // DNS 关闭后 route 不能再引用 dns-direct，否则内核校验失败。
      final route = m['route'] as Map;
      expect(route.containsKey('default_domain_resolver'), isFalse);
    });
  });

  group('真实内核校验', () {
    test(
      '普通模式与 TUN 模式都能通过 sing-box check',
      () async {
        final engine = FfiSingBoxEngine();
        if (!await engine.isAvailable()) {
          // 无内核时跳过，不把环境缺失当成失败
          return;
        }
        for (final tun in [false, true]) {
          final cfg = BuiltinTemplate.synthesize(
            profile: _profile(),
            settings: AppSettings(tunEnabled: tun),
          );
          final dir = Directory.systemTemp.createTempSync('sb_template_check');
          try {
            await engine.checkConfig(cfg, workDir: dir.path);
          } finally {
            dir.deleteSync(recursive: true);
          }
        }
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );

    test(
      '「覆盖原配置」生成的 DNS 与路由能通过真实内核 check 与 start',
      // check config 只做结构校验；DNS server 的 detour 与 domain_resolver
      // 在拨号器启动时才解析，悬空引用只有真正 start 才会暴露。
      () async {
        final engine = FfiSingBoxEngine();
        if (!await engine.isAvailable()) return;
        // 避开默认端口，防止与本机正在运行的 Meridian 实例冲突。
        const settings = AppSettings(
          mixedPort: 47890,
          clashApiPort: 49090,
          clashApiSecret: 'test-real-core-secret',
          overrideProfileDnsRoute: true,
        );
        final profile = ProfileEntry(
          id: 'raw-override',
          name: 'raw-override',
          kind: ProfileKind.localConfig,
          updatedAt: DateTime(2026, 1, 1),
          rawSingBoxJson: jsonEncode({
            'outbounds': [
              // 出站 tag 不叫 proxy / direct，检验映射是否落到真实出站。
              {'type': 'direct', 'tag': '直连'},
              {
                'type': 'vless',
                'tag': '我的节点',
                'server': 'hk.example.net',
                'server_port': 443,
                'uuid': '11111111-1111-1111-111111111111',
                // 指向被丢弃的原 DNS 服务器，必须被清理掉。
                'domain_resolver': 'orig-dns',
              },
            ],
            'dns': {
              'servers': [
                {'type': 'udp', 'tag': 'orig-dns', 'server': '9.9.9.9'},
              ],
              'rules': [
                {'domain_suffix': ['orig.example'], 'server': 'orig-dns'},
              ],
              'final': 'orig-dns',
            },
            'route': {
              'rules': [
                {'domain_suffix': ['orig.example'], 'outbound': '我的节点'},
              ],
              'final': '我的节点',
            },
          }),
        );
        final cfg = ConfigSynthesizer.synthesize(
          profile: profile,
          settings: settings,
        );
        final checkDir = Directory.systemTemp.createTempSync('sb_override_check');
        try {
          await engine.checkConfig(cfg, workDir: checkDir.path);
        } finally {
          checkDir.deleteSync(recursive: true);
        }
        // 内核启动后会 chdir 到 workDir 且 stop 后不切回，目录在本进程内
        // 无法删除；复用固定目录，交给系统临时目录清理。
        final dir = Directory(
          '${Directory.systemTemp.path}${Platform.pathSeparator}merdian_test_core_start',
        );
        if (!dir.existsSync()) dir.createSync(recursive: true);
        await engine.start(cfg, workDir: dir.path);
        await engine.stop();
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );

    test(
      '真实 start 不报「detour to an empty direct outbound」',
      // check config 只做结构校验；DNS server 的 detour 在拨号器启动时才
      // 解析，指向空 direct 出站的错误只有真正 start 才会暴露。
      () async {
        final engine = FfiSingBoxEngine();
        if (!await engine.isAvailable()) return;
        // 避开默认端口，防止与本机正在运行的 Meridian 实例冲突。
        const settings = AppSettings(
          mixedPort: 47890,
          clashApiPort: 49090,
          clashApiSecret: 'test-real-core-secret',
        );
        // 内核启动后会 chdir 到 workDir 且 stop 后不切回，目录在本进程内
        // 无法删除；复用固定目录，交给系统临时目录清理。
        final dir = Directory(
          '${Directory.systemTemp.path}${Platform.pathSeparator}merdian_test_core_start',
        );
        if (!dir.existsSync()) dir.createSync(recursive: true);
        for (final cfg in [
          ConfigSynthesizer.synthesize(profile: _profile(), settings: settings),
          BuiltinTemplate.synthesize(profile: _profile(), settings: settings),
        ]) {
          await engine.start(cfg, workDir: dir.path);
          await engine.stop();
        }
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );
  });
}
