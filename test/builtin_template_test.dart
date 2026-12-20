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
import 'package:meridian/core/models/dns_route_options.dart';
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

/// 生成一个内核真正能解析的空 `.srs`。
///
/// 格式：`SRS` 魔数 + 版本号 1 + zlib 压缩的规则数量（uvarint 0）。
/// 测试只关心 `type: local` 是否让内核零网络 I/O 启动，不需要真实规则。
List<int> _validSrsBytes() {
  final payload = zlib.encode(<int>[0]);
  return <int>[0x53, 0x52, 0x53, 1, ...payload];
}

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
      expect(tags, contains('🇭🇰 香港'));
      expect(tags, contains('🇯🇵 日本'));
      expect(tags, contains('🇺🇸 美国'));
      // 旧结构里的 region-*-auto 是组套组，已移除。
      expect(tags, isNot(contains('region-hk-auto')));
      expect(_outbound(m, '🇭🇰 香港')['type'], 'urltest');
      expect(_members(m, '🇭🇰 香港'), ['香港 IEPL 01', '香港 IEPL 02']);
      expect(
        tags.where((t) => t.contains('region-') && t.contains('null')),
        isEmpty,
      );
    });

    test('auto / 地区组都只包含真实节点', () {
      final m = _build();
      final groupTags = _tags(m).where(
        (t) =>
            isRegionGroupTag(t) ||
            t.startsWith('app-') ||
            const {'auto', 'connect', 'final', 'direct'}.contains(t),
      );
      final nodeTags = _tags(m).where((t) => !groupTags.contains(t));
      expect(_members(m, 'auto').toSet(), nodeTags.toSet());
      for (final tag in ['🇭🇰 香港', '🇯🇵 日本', '🇺🇸 美国']) {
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
      final firstRegion = tags.indexWhere(isRegionGroupTag);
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
        '🇭🇰 香港',
        '🇯🇵 日本',
        '🇺🇸 美国',
        'direct',
      ]);
      expect(_outbound(m, 'app-streaming')['default'], 'connect');

      final connect = _outbound(m, 'connect');
      expect(connect['type'], 'selector');
      expect(_members(m, 'connect'), [
        'auto',
        '🇭🇰 香港',
        '🇯🇵 日本',
        '🇺🇸 美国',
        'direct',
      ]);
      expect(connect['default'], 'auto');

      final finalGroup = _outbound(m, 'final');
      expect(finalGroup['type'], 'selector');
      expect(_members(m, 'final'), [
        'connect',
        'auto',
        '🇭🇰 香港',
        '🇯🇵 日本',
        '🇺🇸 美国',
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
        '🇭🇰 香港',
        '🇯🇵 日本',
        '🇺🇸 美国',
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

  // 没有本机内核库时整组跳过（CI 的 dart-test job 不构建 Go 内核，
  // 真实内核用例由 real-core job 在 build_core.sh 之后运行）。
  final kernelLibraryPath = FfiSingBoxEngine.resolveLibraryPath();

  group('真实内核校验', () {
    // 内核 start 会让 Go 侧 chdir(workDir) 且 stop 后不切回，之后新建的
    // engine 用相对路径就找不到动态库。这里在测试声明阶段（仓库根目录）
    // 先解析出绝对路径，整个组复用同一个 engine。
    final engine = FfiSingBoxEngine(
      customLibraryPath: kernelLibraryPath ?? '',
    );

    test(
      '普通模式与 TUN 模式都能通过 sing-box check',
      () async {
        expect(
          await engine.isAvailable(),
          isTrue,
          reason: '缺少本机内核库，先执行 bash scripts/build_core.sh host',
        );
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
        expect(
          await engine.isAvailable(),
          isTrue,
          reason: '缺少本机内核库，先执行 bash scripts/build_core.sh host',
        );
        // 避开默认端口，防止与本机正在运行的 Meridian 实例冲突。
        const settings = AppSettings(
          mixedPort: 47890,
          clashApiPort: 49090,
          clashApiSecret: 'meridian-test-secret',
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
        expect(
          await engine.isAvailable(),
          isTrue,
          reason: '缺少本机内核库，先执行 bash scripts/build_core.sh host',
        );
        // 避开默认端口，防止与本机正在运行的 Meridian 实例冲突。
        const settings = AppSettings(
          mixedPort: 47890,
          clashApiPort: 49090,
          clashApiSecret: 'meridian-test-secret',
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

    test(
      '4 种 DNS / 路由独立覆盖组合都能真实 start 与 stop',
      // 覆盖开关拆分后，四种正交组合都必须能被真实内核接受：只覆盖 DNS
      // 时不能留下指向旧服务器的 domain_resolver / resolve 规则，只覆盖
      // 路由时 default_domain_resolver 必须基于原配置实际保留的 DNS tag。
      () async {
        expect(
          await engine.isAvailable(),
          isTrue,
          reason: '缺少本机内核库，先执行 bash scripts/build_core.sh host',
        );
        const base = AppSettings(
          mixedPort: 47892,
          clashApiPort: 49092,
          clashApiSecret: 'meridian-test-secret',
        );
        final profile = ProfileEntry(
          id: 'raw-combos',
          name: 'raw-combos',
          kind: ProfileKind.localConfig,
          updatedAt: DateTime(2026, 1, 1),
          rawSingBoxJson: jsonEncode({
            'outbounds': [
              {'type': 'direct', 'tag': 'direct'},
              {
                'type': 'vless',
                'tag': 'proxy',
                'server': 'hk.example.net',
                'server_port': 443,
                'uuid': '11111111-1111-1111-1111-111111111111',
              },
            ],
            'dns': {
              'servers': [
                {'type': 'udp', 'tag': 'dns-direct', 'server': '223.5.5.5'},
              ],
              'rules': [
                {'domain_suffix': ['orig.example'], 'server': 'dns-direct'},
              ],
              'final': 'dns-direct',
            },
            'route': {
              'rules': [
                {'domain_suffix': ['orig.example'], 'outbound': 'direct'},
              ],
              'final': 'proxy',
            },
          }),
        );
        final dir = Directory(
          '${Directory.systemTemp.path}${Platform.pathSeparator}merdian_test_core_start',
        );
        if (!dir.existsSync()) dir.createSync(recursive: true);
        for (final combo in const [
          (dns: false, route: false),
          (dns: true, route: false),
          (dns: false, route: true),
          (dns: true, route: true),
        ]) {
          final settings = base.copyWith(
            overrideProfileDns: combo.dns,
            overrideProfileRoute: combo.route,
          );
          final cfg = ConfigSynthesizer.synthesize(
            profile: profile,
            settings: settings,
          );
          await engine.start(cfg, workDir: dir.path);
          expect(
            (await engine.getStatus()).running,
            isTrue,
            reason: '组合 DNS=${combo.dns} / 路由=${combo.route} 启动失败',
          );
          await engine.stop();
        }
      },
      timeout: const Timeout(Duration(seconds: 180)),
    );

    test(
      '本地 .srs 同时被 DNS 与路由规则引用：三条合成路径都零网络 start',
      // 规则集 URL 故意指向不可达域名。只要本地化失败，内核 start 就会
      // 尝试联网并超时，因此这个用例能真正守住「本地缓存优先」。
      () async {
        expect(
          await engine.isAvailable(),
          isTrue,
          reason: '缺少本机内核库，先执行 bash scripts/build_core.sh host',
        );
        final rulesetsDir =
            Directory.systemTemp.createTempSync('merdian_rulesets');
        final srsFile = File('${rulesetsDir.path}/geosite-cn.srs')
          ..writeAsBytesSync(_validSrsBytes());

        const settings = AppSettings(
          mixedPort: 47893,
          clashApiPort: 49093,
          clashApiSecret: 'meridian-test-secret',
          routeRuleSets: [
            RouteRuleSetEntry(
              id: 'rs-cn',
              tag: 'geosite-cn',
              type: RouteRuleSetType.remote,
              format: RouteRuleSetFormat.binary,
              url: 'https://rule-set.invalid/geosite-cn.srs',
            ),
          ],
          dnsRules: [
            DnsRule(
              id: 'dns-cn-set',
              ruleSets: ['geosite-cn'],
              server: 'dns-direct',
            ),
          ],
          routeRules: [
            RouteRule(
              id: 'route-cn-set',
              ruleSets: ['geosite-cn'],
              action: RouteRuleAction.route,
              outbound: 'direct',
            ),
          ],
        );
        final raw = ProfileEntry(
          id: 'raw-local-srs',
          name: 'raw-local-srs',
          kind: ProfileKind.localConfig,
          updatedAt: DateTime(2026, 1, 1),
          rawSingBoxJson: jsonEncode({
            'outbounds': [
              {'type': 'direct', 'tag': 'direct'},
              {
                'type': 'vless',
                'tag': 'proxy',
                'server': 'hk.example.net',
                'server_port': 443,
                'uuid': '11111111-1111-1111-1111-111111111111',
              },
            ],
            'dns': {
              'servers': [
                {'type': 'udp', 'tag': 'dns-direct', 'server': '223.5.5.5'},
              ],
              'final': 'dns-direct',
            },
            'route': {'final': 'proxy'},
          }),
        );

        final localPaths = <String, String>{'geosite-cn': srsFile.path};
        final configs = <String>[
          // 1) 精简合成
          ConfigSynthesizer.synthesize(
            profile: _profile(),
            settings: settings,
            localRuleSetPaths: localPaths,
            skipUncachedRemoteRuleSets: true,
          ),
          // 2) 原生 JSON（混合模式）
          ConfigSynthesizer.synthesize(
            profile: raw,
            settings: settings,
            localRuleSetPaths: localPaths,
            skipUncachedRemoteRuleSets: true,
          ),
          // 3) 分组增强模板
          BuiltinTemplate.synthesize(
            profile: _profile(),
            settings: settings,
            localRuleSetPaths: localPaths,
            skipUncachedRemoteRuleSets: true,
          ),
        ];

        final dir = Directory(
          '${Directory.systemTemp.path}${Platform.pathSeparator}merdian_test_core_start',
        );
        if (!dir.existsSync()) dir.createSync(recursive: true);
        try {
          for (var i = 0; i < configs.length; i++) {
            final map = jsonDecode(configs[i]) as Map<String, dynamic>;
            final ruleSets =
                ((map['route'] as Map)['rule_set'] as List).cast<Map>();
            expect(ruleSets, hasLength(1), reason: '路径 $i 规则集条目数');
            expect(ruleSets.single['type'], 'local', reason: '路径 $i');
            expect(ruleSets.single['path'], srsFile.path, reason: '路径 $i');
            expect(ruleSets.single.containsKey('url'), isFalse);
            expect(ruleSets.single.containsKey('download_detour'), isFalse);
            await engine.start(configs[i], workDir: dir.path);
            expect((await engine.getStatus()).running, isTrue, reason: '路径 $i');
            await engine.stop();
          }
        } finally {
          if (rulesetsDir.existsSync()) {
            rulesetsDir.deleteSync(recursive: true);
          }
        }
      },
      timeout: const Timeout(Duration(seconds: 180)),
    );

    test(
      'experimental.cache_file 开启时连续两次 reload 成功',
      () async {
        expect(
          await engine.isAvailable(),
          isTrue,
          reason: '缺少本机内核库，先执行 bash scripts/build_core.sh host',
        );
        const settings = AppSettings(
          mixedPort: 47894,
          clashApiPort: 49094,
          clashApiSecret: 'meridian-test-secret',
        );
        final cfg = ConfigSynthesizer.synthesize(
          profile: _profile(),
          settings: settings,
        );
        final map = jsonDecode(cfg) as Map<String, dynamic>;
        final cacheFile = (map['experimental'] as Map)['cache_file'] as Map;
        expect(cacheFile['enabled'], isTrue);
        expect(cacheFile['path'], 'cache.db');

        final dir = Directory(
          '${Directory.systemTemp.path}${Platform.pathSeparator}merdian_test_core_start',
        );
        if (!dir.existsSync()) dir.createSync(recursive: true);
        await engine.start(cfg, workDir: dir.path);
        await engine.reload(cfg, workDir: dir.path);
        await engine.reload(cfg, workDir: dir.path);
        expect((await engine.getStatus()).running, isTrue);
        await engine.stop();
      },
      timeout: const Timeout(Duration(seconds: 180)),
    );
  }, skip: kernelLibraryPath == null ? '缺少本机内核库，先执行 bash scripts/build_core.sh host' : null);
}
