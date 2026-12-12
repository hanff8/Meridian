import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/config/config_importer.dart';
import 'package:meridian/core/config/dns_route_builder.dart';
import 'package:meridian/core/config/outbound_graph.dart';
import 'package:meridian/core/engine/ffi_engine.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/dns_route_options.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/models/strategy_group_config.dart';
import 'package:meridian/core/parser/share_uri_parser.dart';
import 'package:meridian/core/parser/subscription_fetcher.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';

/// 接入点回归：「应用配置文件」的几个入口都要把配置里的 DNS / 路由
/// 反向写回设置，否则「路由与 DNS」页展示的是一份和实际运行不一致的配置。
///
/// 这里用真实 StorageService（临时目录）跑 [AppController.initialize] 与
/// [AppController.selectProfile]，不碰宿主机用户目录。

String _tmpDir(String name) {
  final dir = Directory('${Directory.systemTemp.path}/merdian_test_$name');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir.path;
}

ProfileEntry _rawEntry({
  required String id,
  required String proxyTag,
}) {
  return ProfileEntry(
    id: id,
    name: id,
    kind: ProfileKind.localConfig,
    updatedAt: DateTime(2026, 1, 1),
    rawSingBoxJson: jsonEncode({
      'outbounds': [
        {'type': 'direct', 'tag': '直连'},
        {
          'type': 'vless',
          'tag': proxyTag,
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
        'rules': [
          {'domain_suffix': ['orig.example'], 'server': 'dns-direct'},
        ],
        'final': 'dns-direct',
      },
      'route': {
        'rules': [
          {'domain_suffix': ['orig.example'], 'outbound': proxyTag},
          // GUI 表达不了的字段，必须进 unsupported 提示。
          // network / protocol 等已支持，改用逻辑规则类型。
          {'type': 'logical', 'outbound': proxyTag},
        ],
        'final': proxyTag,
      },
    }),
  );
}

ProfileEntry _generatedEntry() {
  return ProfileEntry(
    id: 'generated',
    name: 'generated',
    kind: ProfileKind.subscription,
    updatedAt: DateTime(2026, 1, 1),
  );
}

void main() {
  test('导入配置保留用户规则集，配置自带条目按 tag 优先', () {
    final result = importDnsRouteFromConfig(
      {
        'outbounds': [
          {'type': 'direct', 'tag': 'direct'},
        ],
        'route': {
          'rule_set': [
            {
              'type': 'remote',
              'tag': 'geosite-cn',
              'format': 'binary',
              'url': 'https://config.example/geosite-cn.srs',
            },
          ],
          'rules': <dynamic>[],
          'final': 'direct',
        },
      },
      const AppSettings(
        routeRuleSets: [
          RouteRuleSetEntry(
            id: 'user-keep',
            tag: 'custom-set',
            url: 'https://user.example/custom-set.srs',
          ),
          RouteRuleSetEntry(
            id: 'user-same-tag',
            tag: 'geosite-cn',
            url: 'https://user.example/geosite-cn.srs',
          ),
        ],
      ),
    );

    expect(
      result.settings.routeRuleSets.map((entry) => entry.tag),
      ['geosite-cn', 'custom-set'],
    );
    // 配置文件自带的定义优先，用户同 tag 条目被去重。
    expect(
      result.settings.routeRuleSets.first.url,
      'https://config.example/geosite-cn.srs',
    );
  });

  test('切换配置时反向导入，切回生成类配置时复位真实 tag', () async {
    final base = _tmpDir('import_switch');
    final storage = StorageService(overrideBaseDir: base);
    await storage.saveProfiles([
      _rawEntry(id: 'raw-a', proxyTag: '节点A'),
      _rawEntry(id: 'raw-b', proxyTag: '节点B'),
      _generatedEntry(),
    ]);
    await storage.saveActiveProfileId('raw-a');

    final controller = AppController(storage: storage);
    addTearDown(controller.dispose);
    await controller.initialize();

    // initialize 恢复了 raw-a，导入应已发生。
    expect(controller.settings.routeProxyOutboundTag, '节点A');
    expect(controller.settings.routeFinal, '节点A');
    expect(controller.settings.overrideProfileDnsRoute, isFalse);
    expect(
      controller.settings.routeRules.any(
        (r) => r.domainSuffixes.contains('orig.example'),
      ),
      isTrue,
    );
    expect(controller.unsupportedRouteRules.length, 1);

    // 切到另一个原生配置：按它的 raw JSON 重新导入。
    await controller.selectProfile('raw-b');
    expect(controller.settings.routeProxyOutboundTag, '节点B');
    expect(controller.settings.routeFinal, '节点B');

    // 切回生成类配置：tag 复位，规则内容保留，合成后没有悬空引用。
    await controller.selectProfile('generated');
    expect(controller.settings.routeProxyOutboundTag, 'proxy');
    expect(controller.settings.dnsDirectServerTag, 'dns-direct');
    expect(controller.settings.routeFinal, 'proxy');
    expect(controller.unsupportedRouteRules, isEmpty);
    expect(controller.unsupportedDnsRules, isEmpty);

    final cfg = jsonDecode(
      ConfigSynthesizer.synthesize(
        profile: controller.activeProfile!,
        settings: controller.settings,
      ),
    ) as Map<String, dynamic>;
    expect(findOutboundGraphIssues(cfg), isEmpty);
    expect(
      ((cfg['route'] as Map)['rules'] as List)
          .cast<Map<String, dynamic>>()
          .any((r) => r['outbound'] == '节点A' || r['outbound'] == '节点B'),
      isFalse,
      reason: '生成类配置里没有这些 tag，继续引用就是悬空',
    );

    // 用户规则本身没有被丢掉（只是目标 tag 复位成 proxy）。
    expect(
      controller.settings.routeRules.any(
        (r) => r.domainSuffixes.contains('orig.example'),
      ),
      isTrue,
    );
  });

  test('端口、TUN 等非 DNS/路由设置不被导入覆盖', () async {
    final base = _tmpDir('import_keeps_ports');
    final storage = StorageService(overrideBaseDir: base);
    await storage.saveSettings(
      const AppSettings(mixedPort: 17777, tunEnabled: true, logLevel: 'warn'),
    );
    await storage.saveProfiles([_rawEntry(id: 'raw', proxyTag: '节点A')]);
    await storage.saveActiveProfileId('raw');

    final controller = AppController(storage: storage);
    addTearDown(controller.dispose);
    await controller.initialize();

    expect(controller.settings.mixedPort, 17777);
    expect(controller.settings.tunEnabled, isTrue);
    expect(controller.settings.logLevel, 'warn');
    // 导入确实生效了。
    expect(controller.settings.routeProxyOutboundTag, '节点A');
    expect(
      ConfigSynthesizer.synthesize(
        profile: controller.activeProfile!,
        settings: controller.settings,
      ),
      contains('17777'),
    );
  });

  test('启动恢复保留已持久化的 DNS / 路由覆盖开关', () async {
    final base = _tmpDir('import_startup_overrides');
    final storage = StorageService(overrideBaseDir: base);
    await storage.saveSettings(
      const AppSettings(
        overrideProfileDns: true,
        overrideProfileRoute: true,
      ),
    );
    await storage.saveProfiles([_rawEntry(id: 'raw', proxyTag: '节点A')]);
    await storage.saveActiveProfileId('raw');

    final controller = AppController(storage: storage);
    addTearDown(controller.dispose);
    await controller.initialize();

    expect(controller.settings.overrideProfileDns, isTrue);
    expect(controller.settings.overrideProfileRoute, isTrue);
  });

  test('重启后保留覆盖模式下的自定义 DNS、路由分流规则、自定义策略组与规则集', () async {
    final dir = Directory.systemTemp.createTempSync('merdian_restart_override_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final storage = StorageService(overrideBaseDir: dir.path);
    final raw = ProfileEntry(
      id: 'raw-main',
      name: 'raw-main',
      kind: ProfileKind.localConfig,
      updatedAt: DateTime(2026, 1, 1),
      nodes: const [
        ProxyNode(
          tag: '节点A',
          protocol: 'vless',
          server: 'hk.example.net',
          serverPort: 443,
        ),
        ProxyNode(
          tag: '节点B',
          protocol: 'vless',
          server: 'jp.example.net',
          serverPort: 443,
        ),
      ],
      rawSingBoxJson: jsonEncode({
        'outbounds': [
          {'type': 'direct', 'tag': 'direct'},
          {
            'type': 'vless',
            'tag': '节点A',
            'server': 'hk.example.net',
            'server_port': 443,
            'uuid': '11111111-1111-1111-1111-111111111111',
          },
          {
            'type': 'vless',
            'tag': '节点B',
            'server': 'jp.example.net',
            'server_port': 443,
            'uuid': '22222222-2222-2222-2222-222222222222',
          },
          {
            'type': 'selector',
            'tag': '主策略',
            'outbounds': ['节点A', '节点B', 'direct'],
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
            {'domain_suffix': ['orig.example'], 'outbound': '主策略'},
          ],
          'final': '主策略',
        },
      }),
    );
    await storage.saveProfiles([raw]);
    await storage.saveActiveProfileId('raw-main');

    // 写入一个已缓存的 .srs 文件，模拟重启前下载好的规则集缓存。
    final rulesetsDir = await storage.getRuleSetsDir();
    File('$rulesetsDir${Platform.pathSeparator}geosite-cn.srs')
        .writeAsBytesSync(const [0x53, 0x52, 0x53, 0x01, 0x00]);

    // 第一轮运行：用户开启 DNS/路由覆盖，配置自定义策略组、DNS 与路由分流。
    final first = AppController(storage: storage);
    addTearDown(first.dispose);
    await first.initialize();

    final groupSaved = await first.saveCustomStrategyGroup(
      const CustomStrategyGroup(
        id: '',
        tag: 'AI专线',
        members: ['节点A', '节点B', 'direct'],
        defaultMember: '节点A',
      ),
    );
    expect(groupSaved.ok, isTrue, reason: groupSaved.error);
    await first.selectOutbound(groupName: 'AI专线', outboundTag: '节点B');

    await first.updateSettings(
      first.settings.copyWith(
        overrideProfileDns: true,
        overrideProfileRoute: true,
        dnsFinal: 'dns-google',
        dnsIndependentCache: false,
        customDnsServers: const [
          CustomDnsServer(
            id: 'user-dns-1',
            tag: 'dns-google',
            type: CustomDnsServerType.udp,
            server: '8.8.8.8',
          ),
        ],
        dnsRules: const [
          DnsRule(
            id: 'dns-user-1',
            domainSuffixes: ['openai.com'],
            server: 'dns-google',
          ),
        ],
        routeFinal: 'AI专线',
        routeFindProcess: true,
        routeRuleSets: const [
          RouteRuleSetEntry(
            id: 'rs-cn',
            tag: 'geosite-cn',
            type: RouteRuleSetType.remote,
            url: 'https://example.com/geosite-cn.srs',
          ),
        ],
        routeRules: const [
          RouteRule(
            id: 'route-user-ai',
            domainSuffixes: ['openai.com'],
            action: RouteRuleAction.route,
            outbound: 'AI专线',
          ),
          RouteRule(
            id: 'route-user-cn',
            ruleSets: ['geosite-cn'],
            action: RouteRuleAction.route,
            outbound: 'direct',
          ),
        ],
      ),
    );

    // 模拟应用完全退出后重启：新建 AppController 读取同一数据目录。
    final restarted = AppController(storage: StorageService(overrideBaseDir: dir.path));
    addTearDown(restarted.dispose);
    await restarted.initialize();

    expect(restarted.settings.overrideProfileDns, isTrue);
    expect(restarted.settings.overrideProfileRoute, isTrue);
    expect(restarted.settings.dnsFinal, 'dns-google');
    expect(restarted.settings.dnsIndependentCache, isFalse);
    expect(
      restarted.settings.customDnsServers.map((s) => s.tag),
      contains('dns-google'),
    );
    expect(
      restarted.settings.dnsRules.any(
        (r) => r.domainSuffixes.contains('openai.com') && r.server == 'dns-google',
      ),
      isTrue,
    );
    expect(restarted.settings.routeFinal, 'AI专线');
    expect(restarted.settings.routeFindProcess, isTrue);
    expect(
      restarted.settings.routeRules.any(
        (r) => r.domainSuffixes.contains('openai.com') && r.outbound == 'AI专线',
      ),
      isTrue,
    );
    expect(
      restarted.settings.routeRules.any(
        (r) => r.ruleSets.contains('geosite-cn') && r.outbound == 'direct',
      ),
      isTrue,
    );
    expect(
      restarted.activeProfile?.selectedOutboundForGroup('AI专线'),
      '节点B',
    );

    // 重启后直接合成运行配置（即再次开启代理时送给内核的配置），验证全部分流生效。
    final cfg = jsonDecode(restarted.buildActiveConfigJson()) as Map<String, dynamic>;
    expect(findOutboundGraphIssues(cfg), isEmpty);
    final dns = cfg['dns'] as Map<String, dynamic>;
    expect(dns['final'], 'dns-google');
    expect(
      (dns['rules'] as List).whereType<Map>().any(
        (r) =>
            (r['domain_suffix'] as List?)?.contains('openai.com') == true &&
            r['server'] == 'dns-google',
      ),
      isTrue,
    );
    final route = cfg['route'] as Map<String, dynamic>;
    expect(route['final'], 'AI专线');
    expect(route['find_process'], isTrue);
    final routeRules = (route['rules'] as List).whereType<Map>().toList();
    expect(
      routeRules.any(
        (r) =>
            (r['domain_suffix'] as List?)?.contains('openai.com') == true &&
            r['outbound'] == 'AI专线',
      ),
      isTrue,
    );
    expect(
      routeRules.any(
        (r) =>
            (r['rule_set'] as List?)?.contains('geosite-cn') == true &&
            r['outbound'] == 'direct',
      ),
      isTrue,
    );
    final ruleSets = (route['rule_set'] as List).whereType<Map>().toList();
    final cnSet = ruleSets.firstWhere((rs) => rs['tag'] == 'geosite-cn');
    expect(cnSet['type'], 'local');
    final aiGroup = (cfg['outbounds'] as List)
        .whereType<Map>()
        .firstWhere((o) => o['tag'] == 'AI专线');
    expect(aiGroup['default'], '节点B');
  });

  test('重启后混合模式下保留动态分流规则 (dyn-*) 且本地化已缓存规则集', () async {
    final dir = Directory.systemTemp.createTempSync('merdian_restart_hybrid_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final storage = StorageService(overrideBaseDir: dir.path);
    final raw = ProfileEntry(
      id: 'raw-hybrid',
      name: 'raw-hybrid',
      kind: ProfileKind.localConfig,
      updatedAt: DateTime(2026, 1, 1),
      rawSingBoxJson: jsonEncode({
        'outbounds': [
          {'type': 'direct', 'tag': 'direct'},
          {
            'type': 'vless',
            'tag': '节点A',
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
        'route': {
          'rule_set': [
            {
              'type': 'remote',
              'tag': 'geosite-cn',
              'format': 'binary',
              'url': 'https://example.com/geosite-cn.srs',
            },
          ],
          'rules': [
            {'domain_suffix': ['orig.example'], 'outbound': '节点A'},
            {'rule_set': ['geosite-cn'], 'outbound': 'direct'},
          ],
          'final': '节点A',
        },
      }),
    );
    await storage.saveProfiles([raw]);
    await storage.saveActiveProfileId('raw-hybrid');

    final rulesetsDir = await storage.getRuleSetsDir();
    File('$rulesetsDir${Platform.pathSeparator}geosite-cn.srs')
        .writeAsBytesSync(const [0x53, 0x52, 0x53, 0x01, 0x00]);

    final first = AppController(storage: storage);
    addTearDown(first.dispose);
    await first.initialize();
    expect(first.settings.overrideProfileRoute, isFalse);

    final added = await first.addDynamicRouteRules(const [
      RouteRule(
        id: 'dyn-custom-1',
        domainSuffixes: ['chatgpt.com'],
        action: RouteRuleAction.route,
        outbound: 'direct',
      ),
    ]);
    expect(added.added, 1);

    // 模拟重启。
    final restarted = AppController(storage: StorageService(overrideBaseDir: dir.path));
    addTearDown(restarted.dispose);
    await restarted.initialize();

    expect(restarted.settings.overrideProfileRoute, isFalse);
    expect(
      restarted.settings.routeRules.any(
        (r) => r.id.startsWith('dyn-') && r.domainSuffixes.contains('chatgpt.com'),
      ),
      isTrue,
    );

    final cfg = jsonDecode(restarted.buildActiveConfigJson()) as Map<String, dynamic>;
    final route = cfg['route'] as Map<String, dynamic>;
    final rules = (route['rules'] as List).whereType<Map>().toList();
    final dynIdx = rules.indexWhere(
      (r) => (r['domain_suffix'] as List?)?.contains('chatgpt.com') == true,
    );
    final origIdx = rules.indexWhere(
      (r) => (r['domain_suffix'] as List?)?.contains('orig.example') == true,
    );
    expect(dynIdx, greaterThanOrEqualTo(0));
    expect(origIdx, greaterThan(dynIdx), reason: '动态规则重启后仍须排在原配置规则之前');

    // 混合模式下已有本地缓存的 remote 规则集也应改写为 local。
    final ruleSets = (route['rule_set'] as List).whereType<Map>().toList();
    final cnSet = ruleSets.firstWhere((rs) => rs['tag'] == 'geosite-cn');
    expect(cnSet['type'], 'local');
  });

  test('订阅刷新保留覆盖开关、自定义规则并在代理出站改名时自动对齐', () async {
    final dir = Directory.systemTemp.createTempSync('merdian_refresh_keep_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final storage = StorageService(overrideBaseDir: dir.path);

    String makeRawJson(String proxyTag) => jsonEncode({
      'outbounds': [
        {'type': 'direct', 'tag': 'direct'},
        {
          'type': 'vless',
          'tag': proxyTag,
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
      'route': {
        'rules': [
          {'domain_suffix': ['orig.example'], 'outbound': proxyTag},
        ],
        'final': proxyTag,
      },
    });

    final sub = ProfileEntry(
      id: 'sub-raw',
      name: 'sub-raw',
      kind: ProfileKind.subscription,
      updatedAt: DateTime(2026, 1, 1),
      subscriptionUrl: 'https://example.com/sub.json',
      rawSingBoxJson: makeRawJson('旧代理'),
    );
    await storage.saveProfiles([sub]);
    await storage.saveActiveProfileId('sub-raw');

    final fetcher = _StaticSubscriptionFetcher(makeRawJson('新代理'));
    final controller = AppController(storage: storage, subscriptionFetcher: fetcher);
    addTearDown(controller.dispose);
    await controller.initialize();

    await controller.updateSettings(
      controller.settings.copyWith(
        overrideProfileDns: true,
        overrideProfileRoute: true,
        dnsRules: const [
          DnsRule(
            id: 'dns-keep',
            domainSuffixes: ['keep-dns.example'],
            server: 'dns-direct',
          ),
        ],
        routeFinal: '旧代理',
        routeRules: const [
          RouteRule(
            id: 'route-keep',
            domainSuffixes: ['keep-route.example'],
            action: RouteRuleAction.route,
            outbound: '旧代理',
          ),
        ],
      ),
    );

    await controller.refreshSubscription('sub-raw');

    expect(controller.settings.overrideProfileDns, isTrue);
    expect(controller.settings.overrideProfileRoute, isTrue);
    expect(
      controller.settings.dnsRules.any(
        (r) => r.domainSuffixes.contains('keep-dns.example'),
      ),
      isTrue,
    );
    expect(controller.settings.routeProxyOutboundTag, '新代理');
    expect(controller.settings.routeFinal, '新代理');
    expect(
      controller.settings.routeRules.single.outbound,
      '新代理',
    );
    final cfg = jsonDecode(controller.buildActiveConfigJson()) as Map<String, dynamic>;
    expect(findOutboundGraphIssues(cfg), isEmpty);
  });

  test('精简订阅重启后保留指向具体节点或 auto 组的分流规则', () async {
    final dir = Directory.systemTemp.createTempSync('merdian_restart_gen_node_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final storage = StorageService(overrideBaseDir: dir.path);
    final sub = ProfileEntry(
      id: 'sub-gen',
      name: 'sub-gen',
      kind: ProfileKind.subscription,
      updatedAt: DateTime(2026, 1, 1),
      nodes: const [
        ProxyNode(
          tag: '香港 01',
          protocol: 'vless',
          server: 'hk.example.net',
          serverPort: 443,
          outboundConfig: {
            'type': 'vless',
            'tag': '香港 01',
            'server': 'hk.example.net',
            'server_port': 443,
            'uuid': '11111111-1111-1111-1111-111111111111',
          },
        ),
      ],
    );
    await storage.saveProfiles([sub]);
    await storage.saveActiveProfileId('sub-gen');

    final first = AppController(storage: storage);
    addTearDown(first.dispose);
    await first.initialize();
    await first.updateSettings(
      first.settings.copyWith(
        routeFinal: 'auto',
        routeRules: const [
          RouteRule(
            id: 'route-hk',
            domainSuffixes: ['hk.example'],
            action: RouteRuleAction.route,
            outbound: '香港 01',
          ),
        ],
      ),
    );

    final restarted = AppController(storage: StorageService(overrideBaseDir: dir.path));
    addTearDown(restarted.dispose);
    await restarted.initialize();

    expect(restarted.settings.routeFinal, 'auto');
    expect(restarted.settings.routeRules.single.outbound, '香港 01');

    final cfg = jsonDecode(restarted.buildActiveConfigJson()) as Map<String, dynamic>;
    expect(findOutboundGraphIssues(cfg), isEmpty);
    final route = cfg['route'] as Map<String, dynamic>;
    expect(route['final'], 'auto');
    expect(
      (route['rules'] as List).whereType<Map>().any(
        (r) =>
            (r['domain_suffix'] as List?)?.contains('hk.example') == true &&
            r['outbound'] == '香港 01',
      ),
      isTrue,
    );
  });

  test('重启后覆盖模式配置可通过真实内核 start 校验（有本地 boxcore 时执行）', () async {
    final engine = FfiSingBoxEngine();
    if (!await engine.isAvailable()) {
      return;
    }

    final dir = Directory.systemTemp.createTempSync('merdian_restart_real_core_');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final storage = StorageService(overrideBaseDir: dir.path);
    final mixedSocket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final mixedPort = mixedSocket.port;
    await mixedSocket.close();
    final apiSocket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final apiPort = apiSocket.port;
    await apiSocket.close();

    final raw = ProfileEntry(
      id: 'raw-real',
      name: 'raw-real',
      kind: ProfileKind.localConfig,
      updatedAt: DateTime(2026, 1, 1),
      nodes: const [
        ProxyNode(
          tag: '节点A',
          protocol: 'vless',
          server: 'hk.example.net',
          serverPort: 443,
        ),
      ],
      rawSingBoxJson: jsonEncode({
        'outbounds': [
          {'type': 'direct', 'tag': 'direct'},
          {
            'type': 'vless',
            'tag': '节点A',
            'server': 'hk.example.net',
            'server_port': 443,
            'uuid': '11111111-1111-1111-1111-111111111111',
          },
        ],
        'dns': {
          'servers': [
            {'type': 'udp', 'tag': 'orig-dns', 'server': '9.9.9.9'},
          ],
          'final': 'orig-dns',
        },
        'route': {
          'rules': [
            {'domain_suffix': ['orig.example'], 'outbound': '节点A'},
          ],
          'final': '节点A',
        },
      }),
    );
    await storage.saveProfiles([raw]);
    await storage.saveActiveProfileId('raw-real');

    final first = AppController(storage: storage);
    addTearDown(first.dispose);
    await first.initialize();
    final saved = await first.saveCustomStrategyGroup(
      const CustomStrategyGroup(
        id: '',
        tag: 'AI专线',
        members: ['节点A', 'direct'],
      ),
    );
    expect(saved.ok, isTrue, reason: saved.error);
    await first.updateSettings(
      first.settings.copyWith(
        mixedPort: mixedPort,
        clashApiPort: apiPort,
        overrideProfileDns: true,
        overrideProfileRoute: true,
        dnsRules: const [
          DnsRule(
            id: 'dns-real-1',
            domainSuffixes: ['openai.com'],
            server: 'dns-direct',
          ),
        ],
        routeFinal: 'AI专线',
        routeRules: const [
          RouteRule(
            id: 'route-real-1',
            domainSuffixes: ['openai.com'],
            action: RouteRuleAction.route,
            outbound: 'AI专线',
          ),
        ],
      ),
    );

    final restarted = AppController(storage: StorageService(overrideBaseDir: dir.path));
    addTearDown(restarted.dispose);
    await restarted.initialize();

    final workDir = await storage.getRuntimeWorkDir();
    final configJson = restarted.buildActiveConfigJson();
    try {
      await engine.start(configJson, workDir: workDir);
      final status = await engine.getStatus();
      expect(status.running, isTrue);
    } finally {
      await engine.stop();
    }
  });
}

class _StaticSubscriptionFetcher extends SubscriptionFetcher {
  _StaticSubscriptionFetcher(this._rawJson);

  final String _rawJson;

  @override
  Future<FetchedSubscriptionResult> fetchFromUrl(String url) async {
    return FetchedSubscriptionResult(
      payload: ShareUriParser.parsePayload(_rawJson),
    );
  }
}
