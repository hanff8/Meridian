import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/config_generator.dart';
import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/config/outbound_graph.dart';
import 'package:meridian/core/engine/ffi_engine.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/config_generator_recipe.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/storage/storage_service.dart';

ProxyNode _vless(String tag, String server, {int port = 443}) => ProxyNode(
  tag: tag,
  protocol: 'vless',
  server: server,
  serverPort: port,
  outboundConfig: {
    'type': 'vless',
    'tag': tag,
    'server': server,
    'server_port': port,
    'uuid': '11111111-1111-1111-1111-111111111111',
  },
);

ProxyNode _trojan(String tag, String server, {int port = 443}) => ProxyNode(
  tag: tag,
  protocol: 'trojan',
  server: server,
  serverPort: port,
  outboundConfig: {
    'type': 'trojan',
    'tag': tag,
    'server': server,
    'server_port': port,
    'password': 'secret',
  },
);

ProfileEntry _profileA() => ProfileEntry(
  id: 'sub-a',
  name: '主力机场',
  kind: ProfileKind.subscription,
  updatedAt: DateTime(2026, 1, 1),
  nodes: [
    _vless('香港 IEPL 01', 'hk1.example.net'),
    _vless('香港 IEPL 02', 'hk2.example.net'),
    _trojan('日本 东京 01', 'jp1.example.net'),
    _trojan('美国 洛杉矶 01', 'us1.example.net'),
    _vless('剩余流量：88 GB', 'info.example.net'),
    _vless('套餐到期：2027-01-01', 'expire.example.net'),
  ],
);

ProfileEntry _profileB() => ProfileEntry(
  id: 'sub-b',
  name: '备用机场',
  kind: ProfileKind.subscription,
  updatedAt: DateTime(2026, 1, 1),
  nodes: [
    _vless('香港 IEPL 01', 'hk1.example.net'), // 与 sub-a 完全重复
    _trojan('新加坡 狮城 01', 'sg1.example.net'),
    _trojan('台湾 台北 Emby', 'tw1.example.net'),
  ],
);

List<Map<String, dynamic>> _outbounds(Map<String, dynamic> cfg) =>
    (cfg['outbounds'] as List).cast<Map<String, dynamic>>();

Map<String, dynamic> _outbound(Map<String, dynamic> cfg, String tag) =>
    _outbounds(cfg).firstWhere((o) => o['tag'] == tag);

List<String> _tags(Map<String, dynamic> cfg) =>
    _outbounds(cfg).map((o) => o['tag'] as String).toList();

void main() {
  group('ConfigGenerator 核心生成逻辑', () {
    test('去重忽略名称与字典顺序，保留不同传输配置，避免与内置出站重名', () {
      final node = _vless('region-hk', 'hk.example.net');
      final profile = _profileA().copyWith(nodes: [
        node,
        node.copyWith(outboundConfig: {
          ...Map.fromEntries(node.outboundConfig.entries.toList().reversed),
          'tag': '别名',
        }),
        node.copyWith(outboundConfig: {
          ...node.outboundConfig,
          'tag': 'app-streaming',
          'transport': {'type': 'ws', 'path': '/test'},
        }),
        node.copyWith(outboundConfig: const {}),
      ]);
      final result = ConfigSynthesizer.generateFromRecipe(
        recipe: ConfigGeneratorCatalog.tunGrouped,
        profiles: [profile],
        settings: const AppSettings(),
      );
      expect(result.nodeCount, 2);
      expect(result.filteredOutCount, 2);
      expect(result.duplicateCount, 1);
      expect(result.warnings.single, contains('跳过 1 条'));
      expect(findOutboundGraphIssues(result.configMap), isEmpty);
      expect(_tags(result.configMap), containsAll(['node-region-hk', 'node-app-streaming']));
      expect(node.outboundConfig['tag'], 'region-hk');
    });

    test('默认本机 TUN 分流方案：自动滤除无效节点、地区与应分组健康无环', () {
      final result = const ConfigGenerator().generate(
        recipe: ConfigGeneratorCatalog.tunGrouped,
        profiles: [_profileA()],
        activeProfile: _profileA(),
        settings: const AppSettings(),
      );
      final cfg = result.configMap;

      expect(result.nodeCount, 4);
      expect(result.filteredOutCount, 2);
      expect(result.warnings, isEmpty);
      expect(findOutboundGraphIssues(cfg), isEmpty);

      final tags = _tags(cfg);
      expect(tags, containsAll(['app-streaming', 'app-ai', 'region-hk', 'region-jp', 'region-us', 'auto', 'connect', 'final', 'direct']));
      expect(tags, isNot(contains('剩余流量：88 GB')));
      expect(tags, isNot(contains('套餐到期：2027-01-01')));

      final inbounds = (cfg['inbounds'] as List).cast<Map>();
      expect(inbounds.map((i) => i['type']), containsAll(['mixed', 'tun']));
      expect((cfg['route'] as Map)['final'], 'final');
    });

    test('合并全部订阅：支持订阅名前缀、去重相同节点、并按地区归类', () {
      final recipe = ConfigGeneratorCatalog.tunGrouped.copyWith(
        profileIds: const [ConfigGeneratorRecipe.allProfilesToken],
        prefixWithProfileName: true,
        deduplicateNodes: true,
      );
      final result = const ConfigGenerator().generate(
        recipe: recipe,
        profiles: [_profileA(), _profileB()],
        activeProfile: _profileA(),
        settings: const AppSettings(),
      );
      final cfg = result.configMap;

      // sub-a 4 有效节点 + sub-b 2 有效非重复节点（hk1 重复被去重）= 6
      expect(result.nodeCount, 6);
      expect(result.filteredOutCount, 3); // 2 噪声 + 1 重复
      expect(findOutboundGraphIssues(cfg), isEmpty);

      final tags = _tags(cfg);
      expect(tags, contains('主力机场 | 香港 IEPL 01'));
      expect(tags, contains('备用机场 | 新加坡 狮城 01'));
      expect(tags, containsAll(['region-hk', 'region-jp', 'region-us', 'region-sg', 'region-tw']));
    });

    test('OpenWrt 网关方案：0.0.0.0 监听、TUN system、FakeIP、.srs 规则集与去广告', () {
      final result = const ConfigGenerator().generate(
        recipe: ConfigGeneratorCatalog.openwrtGateway,
        profiles: [_profileA()],
        activeProfile: _profileA(),
        settings: const AppSettings(),
      );
      final cfg = result.configMap;

      expect(findOutboundGraphIssues(cfg), isEmpty);

      final inbounds = (cfg['inbounds'] as List).cast<Map>();
      final mixed = inbounds.firstWhere((i) => i['type'] == 'mixed');
      final tun = inbounds.firstWhere((i) => i['type'] == 'tun');
      expect(mixed['listen'], '0.0.0.0');
      expect(tun['stack'], 'system');
      expect(tun['mtu'], 1500);

      final dns = cfg['dns'] as Map;
      final dnsServers = (dns['servers'] as List).cast<Map>();
      expect(dnsServers.any((s) => s['type'] == 'fakeip' && s['tag'] == 'dns-fakeip'), isTrue);
      final cacheFile = ((cfg['experimental'] as Map)['cache_file'] as Map);
      expect(cacheFile['store_fakeip'], isTrue);

      final ruleSets = ((cfg['route'] as Map)['rule_set'] as List).cast<Map>();
      final rsTags = ruleSets.map((r) => r['tag']).toSet();
      expect(rsTags, containsAll(['category-ads-all', 'geosite-cn', 'geoip-cn', 'geosite-geolocation-!cn']));
    });

    test('轻量规则模式：仅保留 Mixed + proxy/auto + 无地区与应用组', () {
      final result = const ConfigGenerator().generate(
        recipe: ConfigGeneratorCatalog.ruleLite,
        profiles: [_profileA()],
        activeProfile: _profileA(),
        settings: const AppSettings(),
      );
      final cfg = result.configMap;

      expect(findOutboundGraphIssues(cfg), isEmpty);
      final inbounds = (cfg['inbounds'] as List).cast<Map>();
      expect(inbounds.map((i) => i['type']), ['mixed']);
      final tags = _tags(cfg);
      expect(tags, containsAll(['proxy', 'auto', 'direct']));
      expect(tags.where((t) => t.startsWith('region-') || t.startsWith('app-')), isEmpty);
      expect((cfg['route'] as Map)['final'], 'proxy');
    });

    test('自定义关键词过滤策略组 + 域名后缀分流路由', () {
      final recipe = ConfigGeneratorCatalog.tunGrouped.copyWith(
        profileIds: const [ConfigGeneratorRecipe.allProfilesToken],
        customGroups: const [
          CustomGeneratorGroup(
            id: 'emby',
            tag: 'Emby 专线',
            type: GeneratorGroupType.selector,
            includeKeywords: ['Emby', '新加坡'],
            includeDirect: true,
            domainSuffixes: ['emby.example.com'],
          ),
          CustomGeneratorGroup(
            id: 'empty',
            tag: '不存在的组',
            includeKeywords: ['Mars'],
          ),
        ],
      );
      final result = const ConfigGenerator().generate(
        recipe: recipe,
        profiles: [_profileA(), _profileB()],
        activeProfile: _profileA(),
        settings: const AppSettings(),
      );
      final cfg = result.configMap;

      expect(findOutboundGraphIssues(cfg), isEmpty);
      final emby = _outbound(cfg, 'Emby 专线');
      expect(emby['type'], 'selector');
      expect(emby['outbounds'], containsAll(['新加坡 狮城 01', '台湾 台北 Emby', 'direct']));
      expect(_tags(cfg), isNot(contains('不存在的组')));
      expect(result.warnings.any((w) => w.contains('不存在的组')), isTrue);

      final rules = ((cfg['route'] as Map)['rules'] as List).cast<Map>();
      expect(
        rules.any(
          (r) =>
              r['outbound'] == 'Emby 专线' &&
              (r['domain_suffix'] as List?)?.contains('emby.example.com') == true,
        ),
        isTrue,
      );
    });

    test('零节点退化：不生成空组或悬空 dns-remote，引用图保持健康', () {
      final emptyProfile = ProfileEntry(
        id: 'empty',
        name: '空订阅',
        kind: ProfileKind.subscription,
        updatedAt: DateTime(2026, 1, 1),
        nodes: const [],
      );
      final result = const ConfigGenerator().generate(
        recipe: ConfigGeneratorCatalog.tunGrouped,
        profiles: [emptyProfile],
        activeProfile: emptyProfile,
        settings: const AppSettings(),
      );
      final cfg = result.configMap;

      expect(result.nodeCount, 0);
      expect(result.warnings, isNotEmpty);
      expect(findOutboundGraphIssues(cfg), isEmpty);
      expect(_tags(cfg), isNot(contains('auto')));
      final dnsServers = ((cfg['dns'] as Map)['servers'] as List).cast<Map>();
      expect(dnsServers.any((s) => s['tag'] == 'dns-remote'), isFalse);
      expect((cfg['dns'] as Map)['final'], 'dns-direct');
    });

    test('Recipe JSON 往返与 StorageService 原子持久化', () async {
      final dir = Directory(
        '${Directory.systemTemp.path}/merdian_recipe_store_${DateTime.now().millisecondsSinceEpoch}',
      )..createSync(recursive: true);
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });

      final storage = StorageService(overrideBaseDir: dir.path);
      final initial = await storage.loadGeneratorRecipes();
      expect(initial.map((r) => r.id), containsAll(['tun-grouped', 'openwrt-gateway', 'rule-lite']));

      final custom = ConfigGeneratorCatalog.openwrtGateway.copyWith(
        id: 'my-router',
        name: '客厅旁路由',
        isBuiltIn: false,
        mixedPort: 7895,
        customGroups: const [
          CustomGeneratorGroup(
            id: 'cg1',
            tag: '低倍率',
            type: GeneratorGroupType.urltest,
            includeKeywords: ['香港'],
          ),
        ],
      );
      await storage.saveGeneratorRecipes([...initial, custom]);

      final reloaded = await storage.loadGeneratorRecipes();
      final match = reloaded.firstWhere((r) => r.id == 'my-router');
      expect(match.name, '客厅旁路由');
      expect(match.isBuiltIn, isFalse);
      expect(match.mixedPort, 7895);
      expect(match.customGroups.single.tag, '低倍率');
      expect(match.customGroups.single.type, GeneratorGroupType.urltest);
    });
  });

  group('真实内核校验（ConfigGenerator 输出）', () {
    final engine = FfiSingBoxEngine();
    final hasNativeCore = File(
      '${Directory.current.path}${Platform.pathSeparator}native'
      '${Platform.pathSeparator}windows${Platform.pathSeparator}boxcore.dll',
    ).existsSync();

    test(
      '所有内置场景（含 FakeIP / 自定义组 / 零节点退化）均可通过真实内核 check 与 start',
      () async {
        if (!hasNativeCore) return;
        expect(await engine.isAvailable(), isTrue);

        final dir = Directory(
          '${Directory.systemTemp.path}${Platform.pathSeparator}merdian_gen_core_start',
        )..createSync(recursive: true);

        final cases = <({String name, ConfigGeneratorRecipe recipe, List<ProfileEntry> profiles})>[
          (
            name: 'tun-grouped（关闭 TUN 避免无管理员权限失败）',
            recipe: ConfigGeneratorCatalog.tunGrouped.copyWith(
              enableTunInbound: false,
              mixedPort: 48891,
              clashApiListen: '127.0.0.1:49891',
            ),
            profiles: [_profileA()],
          ),
          (
            name: 'openwrt-gateway（FakeIP + 离线模式验证 FakeIP 语法）',
            recipe: ConfigGeneratorCatalog.openwrtGateway.copyWith(
              enableTunInbound: false,
              mixedListen: '127.0.0.1',
              mixedPort: 48892,
              clashApiListen: '127.0.0.1:49892',
              clashApiExternalUi: '',
              ruleSource: GeneratorRuleSource.builtinOffline,
            ),
            profiles: [_profileA(), _profileB()],
          ),
          (
            name: 'rule-lite + 自定义策略组',
            recipe: ConfigGeneratorCatalog.ruleLite.copyWith(
              mixedPort: 48893,
              clashApiListen: '127.0.0.1:49893',
              customGroups: const [
                CustomGeneratorGroup(
                  id: 'hk',
                  tag: '香港专线',
                  type: GeneratorGroupType.urltest,
                  includeKeywords: ['香港'],
                  domainSuffixes: ['hk-only.example'],
                ),
              ],
            ),
            profiles: [_profileA()],
          ),
          (
            name: '订阅节点引用旧 DNS 服务器时清除悬空引用',
            recipe: ConfigGeneratorCatalog.ruleLite.copyWith(
              mixedPort: 48895,
              clashApiListen: '127.0.0.1:49895',
            ),
            profiles: [
              _profileA().copyWith(nodes: [
                for (final node in _profileA().nodes)
                  node.copyWith(outboundConfig: {
                    ...node.outboundConfig,
                    'domain_resolver': 'removed-dns',
                  }),
              ]),
            ],
          ),
          (
            name: '零节点退化配置',
            recipe: ConfigGeneratorCatalog.tunGrouped.copyWith(
              enableTunInbound: false,
              mixedPort: 48894,
              clashApiListen: '127.0.0.1:49894',
            ),
            profiles: [
              ProfileEntry(
                id: 'empty',
                name: '空',
                kind: ProfileKind.subscription,
                updatedAt: DateTime(2026, 1, 1),
                nodes: const [],
              ),
            ],
          ),
        ];

        for (final item in cases) {
          final json = ConfigSynthesizer.synthesize(
            profile: item.profiles.first,
            profiles: item.profiles,
            settings: const AppSettings(clashApiSecret: 'meridian-test-secret'),
            recipe: item.recipe,
          );
          await engine.checkConfig(json, workDir: dir.path);

          await engine.start(json, workDir: dir.path);
          expect((await engine.getStatus()).running, isTrue, reason: '${item.name} start 失败');
          await engine.stop();
        }
      },
      timeout: const Timeout(Duration(seconds: 180)),
    );
  });
}
