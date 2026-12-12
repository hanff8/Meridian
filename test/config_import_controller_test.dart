import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/config/config_importer.dart';
import 'package:meridian/core/config/outbound_graph.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/dns_route_options.dart';
import 'package:meridian/core/models/profile_entry.dart';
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
}
