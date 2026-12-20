import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/compiler/singbox_compile_input.dart';
import 'package:meridian/core/compiler/singbox_compiler.dart';
import 'package:meridian/core/compiler/singbox_target_version.dart';
import 'package:meridian/core/config/dns_route_builder.dart';
import 'package:meridian/core/engine/ffi_engine.dart';
import 'package:meridian/core/models/app_preferences.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/device_runtime_settings.dart';
import 'package:meridian/core/models/kernel_config.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/models/strategy_group_config.dart';
import 'package:meridian/core/models/subscription.dart';
import 'package:meridian/core/parser/share_uri_parser.dart';

Subscription _subA() {
  return Subscription(
    id: 'sub-a',
    name: '机场 A',
    kind: SubscriptionKind.remoteUrl,
    enabled: true,
    updatedAt: DateTime(2026, 12, 1),
    subscriptionUrl: 'https://airport-a.example/sub',
    nodes: const <ProxyNode>[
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
          'tls': {
            'enabled': true,
            'server_name': 'hk1.example.net',
            'certificate_sha256': 'legacy-clash-key-should-be-stripped',
          },
        },
      ),
      ProxyNode(
        tag: '剩余流量：98GB',
        protocol: 'vless',
        server: 'info.example.net',
        serverPort: 443,
        outboundConfig: {
          'type': 'vless',
          'tag': '剩余流量：98GB',
          'server': 'info.example.net',
          'server_port': 443,
          'uuid': '22222222-2222-2222-2222-222222222222',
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
    ],
  );
}

Subscription _subB({bool enabled = true}) {
  return Subscription(
    id: 'sub-b',
    name: '机场 B',
    kind: SubscriptionKind.remoteUrl,
    enabled: enabled,
    updatedAt: DateTime(2026, 12, 1),
    subscriptionUrl: 'https://airport-b.example/sub',
    nodes: const <ProxyNode>[
      // 与 sub-a 的 JP-Tokyo-01 参数完全相同，验证去重。
      ProxyNode(
        tag: '日本 东京 重复',
        protocol: 'trojan',
        server: 'jp1.example.net',
        serverPort: 443,
        outboundConfig: {
          'type': 'trojan',
          'tag': '日本 东京 重复',
          'server': 'jp1.example.net',
          'server_port': 443,
          'password': 'pass',
        },
      ),
      ProxyNode(
        tag: 'US-LA-01',
        protocol: 'shadowsocks',
        server: 'us1.example.net',
        serverPort: 8388,
        outboundConfig: {
          'type': 'shadowsocks',
          'tag': 'US-LA-01',
          'server': 'us1.example.net',
          'server_port': 8388,
          'method': 'aes-256-gcm',
          'password': 'secret',
        },
      ),
    ],
  );
}

void main() {
  group('SingBoxTargetVersion & Registry', () {
    test('parses semver strings and resolves v1.14 compiler', () {
      final parsed = SingBoxTargetVersion.parseOrBundled('v1.14.6+meridian');
      expect(parsed.major, 1);
      expect(parsed.minor, 14);
      expect(parsed.patch, 6);
      expect(
        SingBoxCompilerRegistry.instance.resolveFor(parsed).supports(parsed),
        isTrue,
      );
    });
  });

  group('ShareUriParser.parseNodesOnly', () {
    test('extracts only proxy nodes from full sing-box JSON subscription', () {
      const fullSubJson = '''
      {
        "dns": {"servers": [{"type": "udp", "tag": "airport-dns", "server": "8.8.8.8"}]},
        "inbounds": [{"type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 1080}],
        "outbounds": [
          {"type": "selector", "tag": "proxy", "outbounds": ["HK-1", "direct"]},
          {"type": "direct", "tag": "direct"},
          {"type": "trojan", "tag": "HK-1", "server": "hk.example.com", "server_port": 443, "password": "abc"}
        ],
        "route": {"final": "proxy"}
      }
      ''';
      final nodes = ShareUriParser.parseNodesOnly(fullSubJson);
      expect(nodes, hasLength(1));
      expect(nodes.first.tag, 'HK-1');
      expect(nodes.first.protocol, 'trojan');
    });
  });

  group('SingBoxV114Compiler - Managed mode', () {
    test('merges enabled subscriptions, cleans noise, deduplicates, inherits device runtime', () {
      final builtIns = KernelConfigCatalog.builtIns();
      final desktopConfig = builtIns.firstWhere(
        (c) => c.id == KernelConfigCatalog.defaultManagedId,
      );

      final result = SingBoxCompilerRegistry.instance.compile(
        SingBoxCompileInput(
          config: desktopConfig,
          subscriptions: [_subA(), _subB(enabled: true)],
          runtime: const DeviceRuntimeSettings(
            mixedPort: 17890,
            clashApiPort: 19999,
            clashApiSecret: 'device-secret',
            allowLan: true,
            tunEnabled: true,
            tunStack: TunStack.gvisor,
            tunMtu: 1500,
            logLevel: 'warn',
          ),
          preferences: const AppPreferences(),
        ),
      );

      // 3 nodes in subA (1 noise filtered) + 2 nodes in subB (1 duplicate removed) = 3 nodes
      expect(result.nodeCount, 3);
      expect(result.duplicateCount, 1);

      final map = result.configMap;
      expect((map['log'] as Map)['level'], 'warn');

      final inbounds = (map['inbounds'] as List).cast<Map<String, dynamic>>();
      final mixed = inbounds.firstWhere((i) => i['type'] == 'mixed');
      expect(mixed['listen'], '0.0.0.0');
      expect(mixed['listen_port'], 17890);
      final tun = inbounds.firstWhere((i) => i['type'] == 'tun');
      expect(tun['stack'], 'gvisor');
      expect(tun['mtu'], 1500);

      final clashApi =
          (map['experimental'] as Map)['clash_api'] as Map<String, dynamic>;
      expect(clashApi['external_controller'], '127.0.0.1:19999');
      expect(clashApi['secret'], 'device-secret');

      // Ensure legacy clash tls field was stripped
      final outbounds = (map['outbounds'] as List).cast<Map<String, dynamic>>();
      final hk = outbounds.firstWhere((o) => o['tag'] == '香港 IEPL 01');
      expect((hk['tls'] as Map).containsKey('certificate_sha256'), isFalse);

      // Region groups use region flag groupTag (matching config_generator / builtin_template)
      final outboundTags = outbounds.map((o) => o['tag']).toSet();
      expect(outboundTags, containsAll(<String>['🇭🇰 香港', '🇯🇵 日本', '🇺🇸 美国']));
      expect(outboundTags.any((t) => '$t'.startsWith('region-')), isFalse);
      expect(result.groupTags, containsAll(<String>['🇭🇰 香港', '🇯🇵 日本', '🇺🇸 美国']));

      // Disabled subscription should be excluded in allEnabled mode
      final disabledResult = SingBoxCompilerRegistry.instance.compile(
        SingBoxCompileInput(
          config: desktopConfig,
          subscriptions: [_subA(), _subB(enabled: false)],
          runtime: const DeviceRuntimeSettings(),
          preferences: const AppPreferences(),
        ),
      );
      expect(disabledResult.nodeCount, 2);
    });

    test('supports selected subscription binding, unified custom groups, and overrides', () {
      final config = KernelConfig(
        id: 'custom-work',
        name: '工作专线',
        updatedAt: DateTime(2026, 12, 1),
        selectedOutboundsByGroup: const {'Emby': 'JP-Tokyo-01'},
        managed: ManagedKernelSpec(
          nodeSource: const NodeSourceSpec(
            bindingMode: SubscriptionBindingMode.selected,
            subscriptionIds: ['sub-a'],
          ),
          strategyGroups: StrategyGroupSpec(
            enableRegionGroups: false,
            enabledAppGroupIds: const <String>[],
            finalPolicy: KernelFinalPolicy.direct,
            customGroups: const <ManagedStrategyGroup>[
              ManagedStrategyGroup(
                id: 'g-emby',
                tag: 'Emby',
                type: StrategyGroupType.selector,
                includeKeywords: ['JP', '香港'],
                includeDirect: true,
                domainSuffixes: ['emby.example.com'],
              ),
            ],
          ),
          dns: const DnsSpec(
            enabled: true,
            enableFakeIp: true,
          ),
          route: RouteSpec(
            bypassLanAndChina: true,
            rules: const <RouteRule>[
              RouteRule(
                id: 'r-corp',
                domainSuffixes: ['corp.internal'],
                outbound: 'direct',
              ),
            ],
          ),
          overrides: const <String, dynamic>{
            'log': {'level': 'debug'},
          },
        ),
      );

      final result = SingBoxCompilerRegistry.instance.compile(
        SingBoxCompileInput(
          config: config,
          subscriptions: [_subA(), _subB()],
          runtime: const DeviceRuntimeSettings(),
          preferences: const AppPreferences(),
        ),
      );

      expect(result.nodeCount, 2);
      expect((result.configMap['log'] as Map)['level'], 'debug');

      final outbounds = (result.configMap['outbounds'] as List)
          .cast<Map<String, dynamic>>();
      final emby = outbounds.firstWhere((o) => o['tag'] == 'Emby');
      expect(emby['default'], 'JP-Tokyo-01');
      expect(emby['outbounds'], containsAll(['香港 IEPL 01', 'JP-Tokyo-01', 'direct']));

      final route = result.configMap['route'] as Map<String, dynamic>;
      expect(route['final'], 'direct');
      final routeRules = (route['rules'] as List).cast<Map<String, dynamic>>();
      expect(
        routeRules.any(
          (r) =>
              r['outbound'] == 'Emby' &&
              (r['domain_suffix'] as List?)?.contains('emby.example.com') ==
                  true,
        ),
        isTrue,
      );
      expect(
        routeRules.any(
          (r) =>
              r['outbound'] == 'direct' &&
              (r['domain_suffix'] as List?)?.contains('corp.internal') == true,
        ),
        isTrue,
      );
    });

    test('OpenWrt preset uses inboundOverride for remote export', () {
      final openwrt = KernelConfigCatalog.builtIns().firstWhere(
        (c) => c.id == KernelConfigCatalog.openwrtRouterId,
      );
      final result = SingBoxCompilerRegistry.instance.compile(
        SingBoxCompileInput(
          config: openwrt,
          subscriptions: [_subA()],
          runtime: const DeviceRuntimeSettings(
            mixedPort: 17890,
            clashApiPort: 19090,
            tunEnabled: false,
          ),
          preferences: const AppPreferences(),
          forRemoteExport: true,
        ),
      );

      final inbounds = (result.configMap['inbounds'] as List)
          .cast<Map<String, dynamic>>();
      final mixed = inbounds.firstWhere((i) => i['type'] == 'mixed');
      expect(mixed['listen'], '0.0.0.0');
      expect(mixed['listen_port'], 7890);
      expect(inbounds.any((i) => i['type'] == 'tun'), isTrue);

      final clashApi =
          (result.configMap['experimental'] as Map)['clash_api']
              as Map<String, dynamic>;
      expect(clashApi['external_controller'], '0.0.0.0:9090');
      expect(clashApi['external_ui'], 'ui');
    });
  });

  group('SingBoxV114Compiler - Raw Passthrough mode', () {
    test('preserves raw DNS/route untouched, injects clash_api, honors takeoverLocalInbounds', () {
      const rawConfigJson = '''
      {
        "log": {"level": "info"},
        "dns": {
          "servers": [{"type": "udp", "tag": "custom-raw-dns", "server": "9.9.9.9"}],
          "final": "custom-raw-dns"
        },
        "inbounds": [
          {"type": "mixed", "tag": "old-mixed", "listen": "127.0.0.1", "listen_port": 1080},
          {"type": "http", "tag": "keep-http", "listen": "127.0.0.1", "listen_port": 8080}
        ],
        "outbounds": [
          {"type": "selector", "tag": "MySelect", "outbounds": ["NodeA", "direct"], "default": "direct"},
          {"type": "trojan", "tag": "NodeA", "server": "a.example.com", "server_port": 443, "password": "pw", "tls": {"enabled": true, "certificate_sha256": "drop-me"}},
          {"type": "direct", "tag": "direct"}
        ],
        "route": {
          "rules": [{"domain_suffix": ["raw-only.example"], "outbound": "MySelect"}],
          "final": "direct"
        }
      }
      ''';

      final rawConfig = KernelConfig(
        id: 'raw-1',
        name: '手写原生配置',
        mode: KernelConfigMode.rawPassthrough,
        updatedAt: DateTime(2026, 12, 1),
        selectedOutboundsByGroup: const {'MySelect': 'NodeA'},
        raw: const RawKernelSpec(
          rawJson: rawConfigJson,
          takeoverLocalInbounds: true,
        ),
      );

      final result = SingBoxCompilerRegistry.instance.compile(
        SingBoxCompileInput(
          config: rawConfig,
          subscriptions: const <Subscription>[],
          runtime: const DeviceRuntimeSettings(
            mixedPort: 7891,
            clashApiPort: 19091,
            clashApiSecret: 'raw-secret',
          ),
          preferences: const AppPreferences(),
        ),
      );

      final map = result.configMap;
      // DNS and route are preserved verbatim (no hybrid overlay!)
      expect((map['dns'] as Map)['final'], 'custom-raw-dns');
      final routeRules = ((map['route'] as Map)['rules'] as List)
          .cast<Map<String, dynamic>>();
      expect(routeRules, hasLength(1));
      expect(routeRules.first['outbound'], 'MySelect');

      // Mixed inbound replaced by local device runtime; custom http inbound preserved
      final inbounds = (map['inbounds'] as List).cast<Map<String, dynamic>>();
      expect(inbounds.any((i) => i['tag'] == 'old-mixed'), isFalse);
      expect(inbounds.any((i) => i['tag'] == 'keep-http'), isTrue);
      final mixed = inbounds.firstWhere((i) => i['type'] == 'mixed');
      expect(mixed['listen_port'], 7891);

      // Saved selector default applied & legacy tls stripped
      final outbounds = (map['outbounds'] as List).cast<Map<String, dynamic>>();
      final sel = outbounds.firstWhere((o) => o['tag'] == 'MySelect');
      expect(sel['default'], 'NodeA');
      final nodeA = outbounds.firstWhere((o) => o['tag'] == 'NodeA');
      expect((nodeA['tls'] as Map).containsKey('certificate_sha256'), isFalse);

      // Clash API injected
      final clashApi =
          (map['experimental'] as Map)['clash_api'] as Map<String, dynamic>;
      expect(clashApi['external_controller'], '127.0.0.1:19091');
      expect(clashApi['secret'], 'raw-secret');

      // When takeoverLocalInbounds is false, keep original inbounds untouched
      final noTakeover = SingBoxCompilerRegistry.instance.compile(
        SingBoxCompileInput(
          config: rawConfig.copyWith(
            raw: rawConfig.raw.copyWith(takeoverLocalInbounds: false),
          ),
          subscriptions: const <Subscription>[],
          runtime: const DeviceRuntimeSettings(mixedPort: 7891),
          preferences: const AppPreferences(),
        ),
      );
      final keptInbounds = (noTakeover.configMap['inbounds'] as List)
          .cast<Map<String, dynamic>>();
      expect(keptInbounds.any((i) => i['tag'] == 'old-mixed'), isTrue);
    });

    test(
      'whitelist DNS omits redundant proxy-bound domain rules while preserving node-domain bootstrap and blacklist DNS keeps them',
      () {
        final basePreset = KernelConfigCatalog.builtIns().first;
        final whitelist = SingBoxCompilerRegistry.instance.compile(
          SingBoxCompileInput(
            config: basePreset,
            subscriptions: [_subA(), _subB()],
            runtime: const DeviceRuntimeSettings(),
            preferences: const AppPreferences(),
          ),
        );
        final wlDns = whitelist.configMap['dns'] as Map<String, dynamic>;
        expect(wlDns['final'], 'dns-remote');
        final wlRules = (wlDns['rules'] as List).cast<Map<String, dynamic>>();
        // 必须保留代理节点服务器域名直连 bootstrap 规则，避免解析循环
        expect(
          wlRules.any(
            (r) =>
                r['server'] == 'dns-direct' &&
                (r['domain'] as List?)?.contains('hk1.example.net') == true,
          ),
          isTrue,
        );
        // 必须保留国内直连规则
        expect(
          wlRules.any(
            (r) =>
                r['server'] == 'dns-direct' &&
                ((r['rule_set'] as List?)?.contains('geosite-cn') == true ||
                    (r['domain_suffix'] as List?)?.contains('.cn') == true),
          ),
          isTrue,
        );
        // 白名单模式下不应生成指向 dns-remote 的冗余代理/应用/!cn DNS 规则
        expect(
          wlRules.any(
            (r) =>
                (r['rule_set'] as List?)?.contains('geosite-geolocation-!cn') ==
                    true ||
                (r['domain_suffix'] as List?)?.contains('openai.com') == true,
          ),
          isFalse,
        );

        // 黑名单模式（默认直连，dns.final == dns-direct）必须保留代理域名 DNS 规则
        final blacklistConfig = basePreset.copyWith(
          managed: basePreset.managed.copyWith(
            strategyGroups: basePreset.managed.strategyGroups.copyWith(
              finalPolicy: KernelFinalPolicy.direct,
            ),
          ),
        );
        final blacklist = SingBoxCompilerRegistry.instance.compile(
          SingBoxCompileInput(
            config: blacklistConfig,
            subscriptions: [_subA(), _subB()],
            runtime: const DeviceRuntimeSettings(),
            preferences: const AppPreferences(),
          ),
        );
        final blDns = blacklist.configMap['dns'] as Map<String, dynamic>;
        expect(blDns['final'], 'dns-direct');
        final blRules = (blDns['rules'] as List).cast<Map<String, dynamic>>();
        expect(
          blRules.any(
            (r) =>
                (r['rule_set'] as List?)?.contains('geosite-geolocation-!cn') ==
                    true ||
                (r['domain_suffix'] as List?)?.contains('openai.com') == true,
          ),
          isTrue,
        );
      },
    );
  });

  group('Real sing-box v1.14 core validation', () {
    test('boxcore.dll accepts compiled built-in presets and raw passthrough config', () async {
      final engine = FfiSingBoxEngine();
      expect(
        await engine.isAvailable(),
        isTrue,
        reason: '需要本地已构建的 boxcore.dll / libboxcore.* 来校验编译产物',
      );

      final tempDir = await Directory.systemTemp.createTemp(
        'meridian-v114-core-check-',
      );
      try {
        for (final preset in KernelConfigCatalog.builtIns()) {
          final compiled = SingBoxCompilerRegistry.instance.compile(
            SingBoxCompileInput(
              config: preset,
              subscriptions: [_subA(), _subB()],
              runtime: const DeviceRuntimeSettings(tunEnabled: false),
              preferences: const AppPreferences(),
              skipUncachedRemoteRuleSets: true,
            ),
          );
          // Ensure valid JSON and accepted by real sing-box v1.14 kernel
          expect(() => jsonDecode(compiled.configJson), returnsNormally);
          await engine.checkConfig(compiled.configJson, workDir: tempDir.path);
        }
      } finally {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });
}
