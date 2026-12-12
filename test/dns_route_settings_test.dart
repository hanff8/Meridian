import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/config_importer.dart';
import 'package:meridian/core/config/config_policy.dart';
import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/dns_route_options.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/routing_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/dns_settings_panel.dart';
import 'package:meridian/ui/widgets/route_strategy_panel.dart';

ProfileEntry _profile() {
  return ProfileEntry(
    id: 'p',
    name: 'demo',
    kind: ProfileKind.subscription,
    updatedAt: DateTime(2026, 1, 1),
    nodes: const [
      ProxyNode(
        tag: 'hk-01',
        protocol: 'vless',
        server: 'hk.example.net',
        serverPort: 443,
        outboundConfig: {
          'type': 'vless',
          'tag': 'hk-01',
          'server': 'hk.example.net',
          'server_port': 443,
          'uuid': '11111111-1111-1111-1111-111111111111',
        },
      ),
    ],
  );
}

Map<String, dynamic> _config(String json) =>
    jsonDecode(json) as Map<String, dynamic>;

List<Map<String, dynamic>> _servers(Map<String, dynamic> config) =>
    ((config['dns'] as Map)['servers'] as List).cast<Map<String, dynamic>>();

List<String> _serverTags(Map<String, dynamic> config) =>
    [for (final server in _servers(config)) server['tag'] as String];

void main() {
  // ---------------------------------------------------------------------------
  // 模型
  // ---------------------------------------------------------------------------

  group('CustomDnsServer 模型', () {
    test('toJson / fromJson 往返保持一致', () {
      const server = CustomDnsServer(
        id: 'c1',
        tag: 'dns-google',
        type: CustomDnsServerType.https,
        server: 'dns.google',
        serverPort: 443,
        path: '/dns-query',
        tlsServerName: 'dns.google',
        detour: 'proxy',
        domainResolver: 'dns-direct',
        enabled: false,
      );
      final restored = CustomDnsServer.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(jsonEncode(server.toJson())) as Map,
        ),
      );
      expect(restored.tag, 'dns-google');
      expect(restored.type, CustomDnsServerType.https);
      expect(restored.server, 'dns.google');
      expect(restored.serverPort, 443);
      expect(restored.path, '/dns-query');
      expect(restored.tlsServerName, 'dns.google');
      expect(restored.detour, 'proxy');
      expect(restored.domainResolver, 'dns-direct');
      expect(restored.enabled, isFalse);
    });

    test('旧 JSON 缺字段时回退默认值', () {
      final restored = CustomDnsServer.fromJson(const {'tag': 'x'});
      expect(restored.type, CustomDnsServerType.udp);
      expect(restored.inet4Range, CustomDnsServer.defaultInet4Range);
      expect(restored.inet6Range, CustomDnsServer.defaultInet6Range);
      expect(restored.enabled, isTrue);
    });

    test('copyWith 可以显式清空 serverPort', () {
      const server = CustomDnsServer(id: 'c', tag: 'x', serverPort: 53);
      expect(server.copyWith(serverPort: null).serverPort, isNull);
      expect(server.copyWith(tag: 'y').serverPort, 53);
    });

    test('isUsable 要求 tag 与联网类型地址', () {
      expect(
        const CustomDnsServer(id: 'c', tag: 'a', server: '1.1.1.1').isUsable,
        isTrue,
      );
      expect(
        const CustomDnsServer(id: 'c', tag: '', server: '1.1.1.1').isUsable,
        isFalse,
      );
      expect(
        const CustomDnsServer(id: 'c', tag: 'a').isUsable,
        isFalse,
        reason: 'udp 服务器没有地址时内核会拒绝整份配置',
      );
      expect(
        const CustomDnsServer(
          id: 'c',
          tag: 'local',
          type: CustomDnsServerType.local,
        ).isUsable,
        isTrue,
      );
    });
  });

  group('buildCustomDnsServerEntry', () {
    test('udp 输出 type/tag/server/port，且不写 strategy 或 address', () {
      final entry = buildCustomDnsServerEntry(
        const CustomDnsServer(
          id: 'c',
          tag: 'dns-google',
          server: '8.8.8.8',
          serverPort: 53,
        ),
      );
      expect(entry, {
        'type': 'udp',
        'tag': 'dns-google',
        'server': '8.8.8.8',
        'server_port': 53,
      });
      // sing-box 1.14 typed server 没有 strategy / address 字段，写进去
      // 会被真实内核拒绝。
      expect(entry.containsKey('strategy'), isFalse);
      expect(entry.containsKey('address'), isFalse);
    });

    test('detour 指向空 direct 出站时省略', () {
      final entry = buildCustomDnsServerEntry(
        const CustomDnsServer(
          id: 'c',
          tag: 'dns-google',
          server: '8.8.8.8',
          detour: 'direct',
        ),
        outbounds: const [
          {'type': 'direct', 'tag': 'direct'},
          {'type': 'selector', 'tag': 'proxy'},
        ],
      );
      expect(entry.containsKey('detour'), isFalse);
    });

    test('detour 指向有效出站时保留', () {
      final entry = buildCustomDnsServerEntry(
        const CustomDnsServer(
          id: 'c',
          tag: 'dns-google',
          server: '8.8.8.8',
          detour: 'proxy',
        ),
        outbounds: const [
          {'type': 'direct', 'tag': 'direct'},
          {'type': 'selector', 'tag': 'proxy'},
        ],
      );
      expect(entry['detour'], 'proxy');
    });

    test('domain_resolver 不在 serverTags 时省略', () {
      const server = CustomDnsServer(
        id: 'c',
        tag: 'dns-google',
        server: 'dns.google',
        domainResolver: 'dns-direct',
      );
      expect(
        buildCustomDnsServerEntry(
          server,
          serverTags: const {'dns-direct'},
        )['domain_resolver'],
        'dns-direct',
      );
      expect(
        buildCustomDnsServerEntry(
          server,
          serverTags: const {'other'},
        ).containsKey('domain_resolver'),
        isFalse,
      );
    });

    test('https 默认 path 与 TLS SNI 推断', () {
      final domain = buildCustomDnsServerEntry(
        const CustomDnsServer(
          id: 'c',
          tag: 'doh',
          type: CustomDnsServerType.https,
          server: 'dns.google',
        ),
      );
      expect(domain['path'], '/dns-query');
      expect((domain['tls'] as Map)['server_name'], 'dns.google');

      final knownIp = buildCustomDnsServerEntry(
        const CustomDnsServer(
          id: 'c',
          tag: 'doh',
          type: CustomDnsServerType.https,
          server: '8.8.8.8',
        ),
      );
      expect((knownIp['tls'] as Map)['server_name'], 'dns.google');

      // 未知裸 IP 不猜 SNI，交给内核按 IP 校验证书。
      final unknownIp = buildCustomDnsServerEntry(
        const CustomDnsServer(
          id: 'c',
          tag: 'doh',
          type: CustomDnsServerType.https,
          server: '203.0.113.7',
        ),
      );
      expect((unknownIp['tls'] as Map).containsKey('server_name'), isFalse);
    });

    test('fakeip 输出地址池，dhcp 把 server 当接口名', () {
      final fakeip = buildCustomDnsServerEntry(
        const CustomDnsServer(
          id: 'c',
          tag: 'fakeip',
          type: CustomDnsServerType.fakeip,
        ),
      );
      expect(fakeip['inet4_range'], CustomDnsServer.defaultInet4Range);
      expect(fakeip['inet6_range'], CustomDnsServer.defaultInet6Range);

      final dhcp = buildCustomDnsServerEntry(
        const CustomDnsServer(
          id: 'c',
          tag: 'dhcp',
          type: CustomDnsServerType.dhcp,
          server: 'eth0',
        ),
      );
      expect(dhcp['interface'], 'eth0');
    });
  });

  group('buildRouteRuleSetEntry', () {
    test('remote 输出 url 与 update_interval，download_detour 过滤空 direct', () {
      final entry = buildRouteRuleSetEntry(
        const RouteRuleSetEntry(
          id: 'r',
          tag: 'geosite-cn',
          url: 'https://example.com/cn.srs',
          updateInterval: '1d',
          downloadDetour: 'direct',
        ),
        outbounds: const [
          {'type': 'direct', 'tag': 'direct'},
          {'type': 'selector', 'tag': 'proxy'},
        ],
      );
      expect(entry, isNotNull);
      expect(entry!['type'], 'remote');
      expect(entry['tag'], 'geosite-cn');
      expect(entry['url'], 'https://example.com/cn.srs');
      expect(entry['update_interval'], '1d');
      expect(entry.containsKey('download_detour'), isFalse);
    });

    test('download_detour 指向不存在的出站时省略', () {
      final entry = buildRouteRuleSetEntry(
        const RouteRuleSetEntry(
          id: 'r',
          tag: 'rs',
          url: 'https://example.com/cn.srs',
          downloadDetour: '我的节点',
        ),
        outbounds: const [
          {'type': 'direct', 'tag': 'direct'},
        ],
      );
      expect(entry, isNotNull);
      expect(entry!.containsKey('download_detour'), isFalse);
    });

    test('local 必须有 path，remote 必须有 url', () {
      expect(
        buildRouteRuleSetEntry(
          const RouteRuleSetEntry(
            id: 'r',
            tag: 'local',
            type: RouteRuleSetType.local,
          ),
        ),
        isNull,
      );
      expect(
        buildRouteRuleSetEntry(
          const RouteRuleSetEntry(id: 'r', tag: 'remote'),
        ),
        isNull,
      );
      expect(
        buildRouteRuleSetEntry(
          const RouteRuleSetEntry(
            id: 'r',
            tag: 'local',
            type: RouteRuleSetType.local,
            path: '/tmp/rules.json',
          ),
        )!['path'],
        '/tmp/rules.json',
      );
    });
  });

  // ---------------------------------------------------------------------------
  // 合成
  // ---------------------------------------------------------------------------

  group('buildGeneratedDnsBlock 自定义服务器', () {
    test('追加启用的自定义服务器，最终出口可指向它', () {
      const settings = AppSettings(
        dnsFinal: 'dns-google',
        customDnsServers: [
          CustomDnsServer(
            id: 'c1',
            tag: 'dns-google',
            type: CustomDnsServerType.https,
            server: '8.8.8.8',
          ),
        ],
      );
      final dns = buildGeneratedDnsBlock(
        settings,
        hasNodes: true,
        proxyTag: 'proxy',
        requireExistingTags: true,
      );
      expect(
        (dns['servers'] as List).map((s) => s['tag']),
        ['dns-direct', 'dns-remote', 'dns-local', 'dns-google'],
      );
      // requireExistingTags 必须把自定义 tag 算作存在，否则 final 会被
      // 退回 dns-direct。
      expect(dns['final'], 'dns-google');
    });

    test('与内置 tag 重名时以内置为准且不产生重复 tag', () {
      const settings = AppSettings(
        customDnsServers: [
          CustomDnsServer(id: 'c1', tag: 'dns-direct', server: '9.9.9.9'),
          CustomDnsServer(id: 'c2', tag: 'dns-extra', server: '9.9.9.9'),
        ],
      );
      final dns = buildGeneratedDnsBlock(
        settings,
        hasNodes: true,
        proxyTag: 'proxy',
      );
      final tags = (dns['servers'] as List).map((s) => s['tag']).toList();
      expect(tags, ['dns-direct', 'dns-remote', 'dns-local', 'dns-extra']);
      final direct =
          (dns['servers'] as List).firstWhere((s) => s['tag'] == 'dns-direct');
      expect(direct['server'], '223.5.5.5');
    });

    test('禁用或不可用的自定义服务器不输出', () {
      const settings = AppSettings(
        customDnsServers: [
          CustomDnsServer(id: 'c1', tag: 'off', server: '9.9.9.9', enabled: false),
          CustomDnsServer(id: 'c2', tag: 'no-address'),
        ],
      );
      final dns = buildGeneratedDnsBlock(
        settings,
        hasNodes: true,
        proxyTag: 'proxy',
      );
      expect(
        (dns['servers'] as List).map((s) => s['tag']),
        ['dns-direct', 'dns-remote', 'dns-local'],
      );
    });

    test('自定义服务器 detour 指向空 direct 时省略（真实内核会拒绝）', () {
      const settings = AppSettings(
        customDnsServers: [
          CustomDnsServer(
            id: 'c1',
            tag: 'dns-google',
            server: '8.8.8.8',
            detour: 'direct',
          ),
        ],
      );
      final dns = buildGeneratedDnsBlock(
        settings,
        hasNodes: true,
        proxyTag: 'proxy',
      );
      final custom =
          (dns['servers'] as List).firstWhere((s) => s['tag'] == 'dns-google');
      expect((custom as Map).containsKey('detour'), isFalse);
    });
  });

  group('buildGeneratedRouteBlock 扩展 route 字段', () {
    test('默认设置不输出新增字段（精简合成输出不变）', () {
      final route = buildGeneratedRouteBlock(
        const AppSettings(),
        hasNodes: true,
        proxyTag: 'proxy',
      );
      for (final key in const [
        'find_process',
        'override_android_vpn',
        'default_interface',
        'default_mark',
        'default_network_strategy',
        'default_network_type',
        'default_fallback_network_type',
        'default_fallback_delay',
        'rule_set',
      ]) {
        expect(route.containsKey(key), isFalse, reason: key);
      }
      expect(route['default_domain_resolver'], 'dns-direct');
    });

    test('非默认值写入 route', () {
      const settings = AppSettings(
        routeFindProcess: true,
        routeOverrideAndroidVpn: true,
        routeDefaultMark: 255,
        routeDefaultNetworkStrategy: 'fallback',
        routeDefaultNetworkType: ['wifi', 'cellular'],
        routeDefaultFallbackNetworkType: ['ethernet'],
        routeDefaultFallbackDelay: '300ms',
      );
      final route = buildGeneratedRouteBlock(
        settings,
        hasNodes: true,
        proxyTag: 'proxy',
      );
      expect(route['find_process'], isTrue);
      expect(route['override_android_vpn'], isTrue);
      expect(route['default_mark'], 255);
      expect(route['default_network_strategy'], 'fallback');
      expect(route['default_network_type'], ['wifi', 'cellular']);
      expect(route['default_fallback_network_type'], ['ethernet']);
      expect(route['default_fallback_delay'], '300ms');
    });

    test('default_interface 与 default_network_strategy 互斥', () {
      const settings = AppSettings(
        routeDefaultInterface: 'eth0',
        routeDefaultNetworkStrategy: 'hybrid',
      );
      final route = buildGeneratedRouteBlock(
        settings,
        hasNodes: true,
        proxyTag: 'proxy',
      );
      expect(route['default_interface'], 'eth0');
      // 内核拒绝同时出现这两个字段，指定网卡时省略策略。
      expect(route.containsKey('default_network_strategy'), isFalse);
    });

    test('default_domain_resolver 只在服务器存在时使用设置值', () {
      const custom = AppSettings(
        customDnsServers: [
          CustomDnsServer(id: 'c', tag: 'dns-google', server: '8.8.8.8'),
        ],
        routeDefaultDomainResolver: 'dns-google',
      );
      expect(
        buildGeneratedRouteBlock(
          custom,
          hasNodes: true,
          proxyTag: 'proxy',
        )['default_domain_resolver'],
        'dns-google',
      );

      const missing = AppSettings(routeDefaultDomainResolver: 'nope');
      expect(
        buildGeneratedRouteBlock(
          missing,
          hasNodes: true,
          proxyTag: 'proxy',
        )['default_domain_resolver'],
        'dns-direct',
      );

      const disabled = AppSettings(
        dnsEnabled: false,
        routeDefaultDomainResolver: 'dns-google',
      );
      expect(
        buildGeneratedRouteBlock(
          disabled,
          hasNodes: true,
          proxyTag: 'proxy',
        ).containsKey('default_domain_resolver'),
        isFalse,
      );
    });

    test('rule_set 输出启用的条目并清洗 download_detour', () {
      const settings = AppSettings(
        routeRuleSets: [
          RouteRuleSetEntry(
            id: 'r1',
            tag: 'geosite-cn',
            url: 'https://example.com/cn.srs',
            downloadDetour: 'proxy',
          ),
          RouteRuleSetEntry(
            id: 'r2',
            tag: 'bad-direct',
            url: 'https://example.com/x.srs',
            downloadDetour: 'direct',
          ),
          RouteRuleSetEntry(id: 'r3', tag: 'off', url: 'u', enabled: false),
        ],
      );
      final route = buildGeneratedRouteBlock(
        settings,
        hasNodes: true,
        proxyTag: 'proxy',
        outbounds: const [
          {'type': 'direct', 'tag': 'direct'},
          {'type': 'selector', 'tag': 'proxy'},
        ],
      );
      final sets = (route['rule_set'] as List).cast<Map<String, dynamic>>();
      expect(sets.map((s) => s['tag']), ['geosite-cn', 'bad-direct']);
      expect(sets.first['download_detour'], 'proxy');
      expect(sets[1].containsKey('download_detour'), isFalse);
    });
  });

  group('精简合成集成', () {
    test('自定义 DNS 与 route 字段进入运行配置', () {
      const settings = AppSettings(
        dnsFinal: 'dns-google',
        customDnsServers: [
          CustomDnsServer(
            id: 'c',
            tag: 'dns-google',
            type: CustomDnsServerType.https,
            server: '8.8.8.8',
            domainResolver: 'dns-direct',
          ),
        ],
        routeFindProcess: true,
        routeDefaultNetworkStrategy: 'fallback',
        routeDefaultNetworkType: ['wifi'],
        routeDefaultFallbackNetworkType: ['cellular'],
        routeDefaultFallbackDelay: '300ms',
        routeRuleSets: [
          RouteRuleSetEntry(
            id: 'r',
            tag: 'geosite-cn',
            url: 'https://example.com/cn.srs',
          ),
        ],
      );
      final cfg = _config(
        ConfigSynthesizer.synthesize(profile: _profile(), settings: settings),
      );
      expect(_serverTags(cfg), contains('dns-google'));
      expect((cfg['dns'] as Map)['final'], 'dns-google');
      final route = cfg['route'] as Map;
      expect(route['find_process'], isTrue);
      expect(route['default_network_strategy'], 'fallback');
      expect(route['default_network_type'], ['wifi']);
      expect(route['default_fallback_network_type'], ['cellular']);
      expect(route['default_fallback_delay'], '300ms');
      expect((route['rule_set'] as List).single['tag'], 'geosite-cn');
      expect(route['default_domain_resolver'], 'dns-direct');
    });
  });

  // ---------------------------------------------------------------------------
  // 反向导入
  // ---------------------------------------------------------------------------

  group('importDnsRouteFromConfig 扩展字段', () {
    Map<String, dynamic> nativeConfig() => {
          'outbounds': [
            {'type': 'direct', 'tag': 'direct'},
            {
              'type': 'selector',
              'tag': 'proxy',
              'outbounds': ['direct'],
            },
          ],
          'dns': {
            'servers': [
              {'type': 'udp', 'tag': 'dns-direct', 'server': '223.5.5.5'},
              {
                'type': 'https',
                'tag': 'dns-google',
                'server': '8.8.8.8',
                'path': '/dns-query',
                'tls': {'enabled': true, 'server_name': 'dns.google'},
              },
              {
                'type': 'fakeip',
                'tag': 'fakeip',
                'inet4_range': '198.18.0.0/15',
                'inet6_range': 'fc00::/18',
              },
            ],
            'rules': <Map<String, dynamic>>[],
            'final': 'dns-direct',
          },
          'route': {
            'find_process': true,
            'override_android_vpn': true,
            'default_interface': 'eth0',
            'default_mark': 255,
            'default_domain_resolver': 'dns-direct',
            'default_network_strategy': 'fallback',
            'default_network_type': ['wifi', 'cellular'],
            'default_fallback_network_type': ['ethernet'],
            'default_fallback_delay': '300ms',
            'rule_set': [
              {
                'type': 'remote',
                'tag': 'geosite-cn',
                'format': 'binary',
                'url': 'https://example.com/cn.srs',
                'download_detour': 'proxy',
              },
            ],
            'rules': <Map<String, dynamic>>[],
            'final': 'proxy',
          },
        };

    test('归不进三角色的服务器进入 customDnsServers', () {
      final result =
          importDnsRouteFromConfig(nativeConfig(), const AppSettings());
      expect(
        result.settings.customDnsServers.map((s) => s.tag),
        ['dns-google', 'fakeip'],
      );
      final google = result.settings.customDnsServers.first;
      expect(google.type, CustomDnsServerType.https);
      expect(google.tlsServerName, 'dns.google');
      expect(google.path, '/dns-query');
      // 角色 tag 仍然被正确识别。
      expect(result.settings.dnsDirectServerTag, 'dns-direct');
    });

    test('route 扩展字段与 rule_set 反向导入', () {
      final result =
          importDnsRouteFromConfig(nativeConfig(), const AppSettings());
      final imported = result.settings;
      expect(imported.routeFindProcess, isTrue);
      expect(imported.routeOverrideAndroidVpn, isTrue);
      expect(imported.routeDefaultInterface, 'eth0');
      expect(imported.routeDefaultMark, 255);
      expect(imported.routeDefaultDomainResolver, 'dns-direct');
      expect(imported.routeDefaultNetworkStrategy, 'fallback');
      expect(imported.routeDefaultNetworkType, ['wifi', 'cellular']);
      expect(imported.routeDefaultFallbackNetworkType, ['ethernet']);
      expect(imported.routeDefaultFallbackDelay, '300ms');
      expect(imported.routeRuleSets.single.tag, 'geosite-cn');
      expect(imported.routeRuleSets.single.url, 'https://example.com/cn.srs');
      expect(imported.routeRuleSets.single.downloadDetour, 'proxy');
    });

    test('导入 → 合成 → 再导入保持稳定', () {
      final first =
          importDnsRouteFromConfig(nativeConfig(), const AppSettings()).settings;
      final synthesized = _config(
        ConfigSynthesizer.synthesize(
          profile: _profile(),
          settings: first.copyWith(overrideProfileDnsRoute: true),
        ),
      );
      final second =
          importDnsRouteFromConfig(synthesized, first).settings;
      expect(
        second.customDnsServers.map((s) => s.toJson()),
        first.customDnsServers.map((s) => s.toJson()),
      );
      expect(second.routeFindProcess, first.routeFindProcess);
      expect(
        second.routeRuleSets.map((s) => s.tag),
        first.routeRuleSets.map((s) => s.tag),
      );
    });
  });

  group('resetDnsRouteTagsToGenerated 扩展字段', () {
    test('清空指向导入出站的 detour / domain_resolver', () {
      const imported = AppSettings(
        routeProxyOutboundTag: '我的节点',
        dnsDirectServerTag: 'orig-dns',
        routeDefaultDomainResolver: 'orig-dns',
        customDnsServers: [
          CustomDnsServer(
            id: 'c1',
            tag: 'dns-google',
            server: '8.8.8.8',
            detour: '我的节点',
            domainResolver: 'orig-dns',
          ),
          CustomDnsServer(
            id: 'c2',
            tag: 'dns-x',
            server: '9.9.9.9',
            detour: '不存在',
          ),
        ],
        routeRuleSets: [
          RouteRuleSetEntry(
            id: 'r',
            tag: 'geosite-cn',
            url: 'https://example.com/cn.srs',
            downloadDetour: '我的节点',
          ),
        ],
      );
      final reset = resetDnsRouteTagsToGenerated(imported);
      expect(reset.routeProxyOutboundTag, 'proxy');
      expect(reset.customDnsServers.first.detour, 'proxy');
      expect(reset.customDnsServers.first.domainResolver, 'dns-direct');
      // 指向生成配置里不存在的出站：清空而不是留下悬空引用。
      expect(reset.customDnsServers.last.detour, '');
      expect(reset.routeRuleSets.single.downloadDetour, 'proxy');
      expect(reset.routeDefaultDomainResolver, 'dns-direct');
    });

    test('无需复位时返回同一实例（避免无谓的落盘）', () {
      const settings = AppSettings();
      expect(identical(resetDnsRouteTagsToGenerated(settings), settings), isTrue);
    });
  });

  group('AppSettings 持久化', () {
    test('自定义服务器与 route 字段 round-trip', () {
      const settings = AppSettings(
        routeFindProcess: true,
        routeOverrideAndroidVpn: true,
        routeDefaultInterface: 'eth0',
        routeDefaultMark: 255,
        routeDefaultDomainResolver: 'dns-direct',
        routeDefaultNetworkStrategy: 'fallback',
        routeDefaultNetworkType: ['wifi'],
        routeDefaultFallbackNetworkType: ['cellular'],
        routeDefaultFallbackDelay: '300ms',
        customDnsServers: [
          CustomDnsServer(
            id: 'c1',
            tag: 'dns-google',
            type: CustomDnsServerType.https,
            server: '8.8.8.8',
          ),
        ],
        routeRuleSets: [
          RouteRuleSetEntry(
            id: 'r1',
            tag: 'geosite-cn',
            url: 'https://example.com/cn.srs',
          ),
        ],
      );
      final restored = AppSettings.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(jsonEncode(settings.toJson())) as Map,
        ),
      );
      expect(restored.routeFindProcess, isTrue);
      expect(restored.routeOverrideAndroidVpn, isTrue);
      expect(restored.routeDefaultInterface, 'eth0');
      expect(restored.routeDefaultMark, 255);
      expect(restored.routeDefaultNetworkType, ['wifi']);
      expect(restored.routeDefaultFallbackNetworkType, ['cellular']);
      expect(restored.routeDefaultFallbackDelay, '300ms');
      expect(restored.customDnsServers.single.tag, 'dns-google');
      expect(restored.routeRuleSets.single.tag, 'geosite-cn');
    });

    test('旧 settings.json 没有新键时回退默认值', () {
      final restored = AppSettings.fromJson(const {'mixedPort': 7890});
      expect(restored.customDnsServers, isEmpty);
      expect(restored.routeRuleSets, isEmpty);
      expect(restored.routeFindProcess, isFalse);
      expect(restored.routeDefaultInterface, '');
      expect(restored.routeDefaultMark, 0);
    });
  });

  // ---------------------------------------------------------------------------
  // 页面
  // ---------------------------------------------------------------------------

  group('路由与 DNS 页扩展 UI', () {
    late AppController editable;
    late AppController hybrid;

    Map<String, dynamic> rawConfig() => {
          'outbounds': [
            {'type': 'direct', 'tag': 'direct'},
            {
              'type': 'vless',
              'tag': 'node',
              'server': 'hk.example.net',
              'server_port': 443,
              'uuid': '11111111-1111-1111-1111-111111111111',
            },
          ],
          'dns': {
            'servers': [
              {'type': 'udp', 'tag': 'dns-direct', 'server': '223.5.5.5'},
              {'type': 'local', 'tag': 'dns-local'},
            ],
            'rules': <Map<String, dynamic>>[],
            'final': 'dns-direct',
          },
          'route': {
            'rules': <Map<String, dynamic>>[],
            'final': 'node',
          },
        };

    Future<AppController> buildController(String name) async {
      final dir = Directory('${Directory.systemTemp.path}/$name');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final storage = StorageService(overrideBaseDir: dir.path);
      await storage.saveProfiles([
        ProfileEntry(
          id: 'raw',
          name: 'raw',
          kind: ProfileKind.localConfig,
          updatedAt: DateTime(2026, 1, 1),
          rawSingBoxJson: jsonEncode(rawConfig()),
        ),
      ]);
      await storage.saveActiveProfileId('raw');
      final controller = AppController(storage: storage);
      await controller.initialize();
      return controller;
    }

    setUpAll(() async {
      editable = await buildController('merdian_dns_route_ui_editable');
      // 导入配置会强制关闭覆盖开关，必须在 initialize 之后手动打开。
      await editable.updateSettings(
        editable.settings.copyWith(
          overrideProfileDns: true,
          overrideProfileRoute: true,
          routeFindProcess: true,
          customDnsServers: const [
            CustomDnsServer(
              id: 'c1',
              tag: 'dns-google',
              type: CustomDnsServerType.https,
              server: '8.8.8.8',
            ),
          ],
          routeRuleSets: const [
            RouteRuleSetEntry(
              id: 'r1',
              tag: 'geosite-cn',
              url: 'https://example.com/cn.srs',
            ),
          ],
        ),
      );
      hybrid = await buildController('merdian_dns_route_ui_hybrid');
    });

    tearDownAll(() {
      editable.dispose();
      hybrid.dispose();
    });

    Future<void> pumpScreen(
      WidgetTester tester,
      AppController controller, {
      Size size = const Size(1200, 900),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: MeridianTheme.build(dark: false),
          home: Scaffold(body: RoutingScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();
    }

    ButtonStyleButton buttonWithText(WidgetTester tester, String text) {
      return tester.widget<ButtonStyleButton>(
        find.ancestor(
          of: find.text(text),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
      );
    }

    /// 路由策略页是懒加载 ListView，规则集卡片在首屏之外，先滚动到目标。
    Future<void> scrollRoutePanelTo(
      WidgetTester tester,
      Finder target,
    ) async {
      final scrollable = find
          .descendant(
            of: find.byType(RouteStrategyPanel),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(target, 300, scrollable: scrollable);
      await tester.pumpAndSettle();
    }

    testWidgets('可编辑模式下远程 / 直连 DNS 是输入框，并可管理自定义服务器',
        (tester) async {
      await pumpScreen(tester, editable);

      expect(find.text('远程代理 DNS'), findsOneWidget);
      expect(find.text('国内直连 DNS'), findsOneWidget);
      expect(find.text(editable.settings.remoteDns), findsOneWidget);
      expect(find.text(editable.settings.directDns), findsOneWidget);

      expect(find.text('自定义 DNS 服务器'), findsOneWidget);
      expect(find.text('dns-google'), findsWidgets);
      expect(buttonWithText(tester, '新增 DNS 服务器').onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('最终 DNS 出口候选包含自定义服务器 tag', (tester) async {
      await pumpScreen(tester, editable);

      final panel = tester.widget<DnsSettingsPanel>(
        find.byType(DnsSettingsPanel),
      );
      expect(
        panel.dnsFinalOptions(editable.settings),
        contains('dns-google'),
      );
      // 下拉框本身可交互（非混合模式）。
      final dropdown = tester.widget<DropdownButtonFormField<String>>(
        find.byWidgetPredicate(
          (w) =>
              w is DropdownButtonFormField<String> &&
              w.decoration.labelText == '最终 DNS 出口',
        ),
      );
      expect(dropdown.onChanged, isNotNull);
    });

    testWidgets('混合模式下自定义服务器与新增按钮只读', (tester) async {
      expect(hybrid.settings.overrideProfileDnsRoute, isFalse);
      await pumpScreen(tester, hybrid);

      expect(find.textContaining('当前以配置文件为准'), findsOneWidget);
      expect(find.text('自定义 DNS 服务器'), findsOneWidget);
      expect(buttonWithText(tester, '新增 DNS 服务器').onPressed, isNull);
      // 混合模式不展示可编辑的远程 / 直连输入框。
      expect(find.text('远程代理 DNS'), findsNothing);
      expect(find.text('远程代理 DNS（生成配置）'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('路由策略页展示进程 / 多网络配置并引导到规则集页签', (tester) async {
      await pumpScreen(tester, editable);
      await tester.tap(find.text('路由策略').first);
      await tester.pumpAndSettle();

      // 顶部是独立的「覆盖原配置的路由」开关卡片。
      expect(find.text('原配置的路由'), findsOneWidget);
      expect(find.text('覆盖原配置的路由'), findsOneWidget);

      // 最终出站下拉仍可编辑（兼容既有测试的 labelText 约定）。必须在
      // 滚动之前取，滚出视口后懒加载列表会把它回收掉。
      final finalDropdown = tester.widget<DropdownButtonFormField<String>>(
        find.byWidgetPredicate(
          (w) =>
              w is DropdownButtonFormField<String> &&
              w.decoration.labelText == '最终出站',
        ),
      );
      expect(finalDropdown.onChanged, isNotNull);

      expect(find.text('进程与系统网络接口'), findsOneWidget);
      expect(find.text('进程匹配'), findsOneWidget);
      expect(find.text('覆盖 Android VPN'), findsOneWidget);

      await scrollRoutePanelTo(tester, find.text('多网络策略与回退'));
      expect(find.text('多网络策略与回退'), findsOneWidget);

      // 规则集编辑已迁到「规则集」页签，这里只剩引导卡片。
      await scrollRoutePanelTo(tester, find.text('规则集 (rule_set)'));
      expect(find.text('规则集 (rule_set)'), findsOneWidget);
      expect(
        find.textContaining('已移至顶部「规则集」页签集中管理'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('混合模式下路由策略只读，但「覆盖原配置的路由」开关仍可点', (tester) async {
      await pumpScreen(tester, hybrid);
      await tester.tap(find.text('路由策略').first);
      await tester.pumpAndSettle();

      final finalDropdown = tester.widget<DropdownButtonFormField<String>>(
        find.byWidgetPredicate(
          (w) =>
              w is DropdownButtonFormField<String> &&
              w.decoration.labelText == '最终出站',
        ),
      );
      expect(finalDropdown.onChanged, isNull);

      // 页面上开关不少，但混合模式下只有「覆盖原配置的路由」这一把钥匙可用。
      final switches = tester.widgetList<Switch>(find.byType(Switch));
      final editableSwitches =
          switches.where((widget) => widget.onChanged != null).length;
      expect(editableSwitches, 1);
      expect(find.text('覆盖原配置的路由'), findsOneWidget);
      expect(
        find.textContaining('当前以配置文件为准，打开「覆盖原配置的路由」'),
        findsOneWidget,
      );

      await scrollRoutePanelTo(tester, find.text('网络类型'));
      final chips = tester.widgetList<FilterChip>(find.byType(FilterChip));
      expect(chips, isNotEmpty);
      for (final chip in chips) {
        expect(chip.onSelected, isNull);
      }

      await scrollRoutePanelTo(tester, find.text('规则集 (rule_set)'));
      expect(
        find.textContaining('已移至顶部「规则集」页签集中管理'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('360×800 可编辑模式两个页签都不溢出', (tester) async {
      await pumpScreen(tester, editable, size: const Size(360, 800));
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('路由策略').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('路由策略').first, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
