import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/kernel_config.dart';
import 'package:meridian/core/parser/share_uri_parser.dart';
import 'package:meridian/core/parser/subscription_fetcher.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';

class _StubSubscriptionFetcher extends SubscriptionFetcher {
  _StubSubscriptionFetcher(this.responses);

  final Map<String, String> responses;

  @override
  Future<FetchedSubscriptionResult> fetchFromUrl(String url) async {
    final body = responses[url] ?? '';
    return FetchedSubscriptionResult(
      payload: ShareUriParser.parsePayload(body),
      suggestedName: '测试机场',
    );
  }
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('meridian-stage2-test-');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('3-layer AppController separates subscriptions, kernel configs, and device runtime cleanly', () async {
    const fullSubJson = '''
    {
      "dns": {"servers": [{"type": "udp", "tag": "airport-old-dns", "server": "8.8.8.8"}]},
      "outbounds": [
        {"type": "selector", "tag": "AirportSelect", "outbounds": ["HK-Airport-01", "direct"]},
        {"type": "trojan", "tag": "HK-Airport-01", "server": "hk.airport.example", "server_port": 443, "password": "pw"},
        {"type": "direct", "tag": "direct"}
      ],
      "route": {"final": "AirportSelect"}
    }
    ''';

    final fetcher = _StubSubscriptionFetcher({
      'https://sub.example/full.json': fullSubJson,
    });
    final controller = AppController(
      storage: StorageService(overrideBaseDir: tempDir.path),
      subscriptionFetcher: fetcher,
    );
    await controller.initialize();

    // 1. Fresh init seeds starter subscription + 3 built-in kernel configs
    expect(controller.subscriptions, hasLength(1));
    expect(controller.kernelConfigs.length, greaterThanOrEqualTo(3));
    expect(
      controller.activeKernelConfigId,
      KernelConfigCatalog.defaultManagedId,
    );

    // 2. Adding a full-JSON remote subscription extracts pure nodes only and NEVER pollutes DNS/route
    final addedSub = await controller.addSubscriptionUrl(
      url: 'https://sub.example/full.json',
      customName: '香港机场',
    );
    expect(addedSub.nodes, hasLength(1));
    expect(addedSub.nodes.first.tag, 'HK-Airport-01');
    final compiled = jsonDecode(controller.buildActiveConfigJson()) as Map;
    final dnsServers = ((compiled['dns'] as Map)['servers'] as List)
        .cast<Map>();
    expect(dnsServers.any((s) => s['tag'] == 'airport-old-dns'), isFalse);

    // 3. Updating DeviceRuntimeSettings persists independently across KernelConfig switches
    await controller.updateRuntimeSettings(
      controller.runtimeSettings.copyWith(mixedPort: 18888, logLevel: 'warn'),
    );
    await controller.selectKernelConfig(KernelConfigCatalog.ruleLiteId);
    expect(controller.activeKernelConfigId, KernelConfigCatalog.ruleLiteId);
    final liteCompiled = jsonDecode(controller.buildActiveConfigJson()) as Map;
    final liteInbounds = (liteCompiled['inbounds'] as List).cast<Map>();
    expect(liteInbounds.first['listen_port'], 18888);
    expect((liteCompiled['log'] as Map)['level'], 'warn');

    // 4. Strategy group selection is stored on KernelConfig and survives subscription refresh
    await controller.selectOutbound(
      groupName: 'proxy',
      outboundTag: 'HK-Airport-01',
    );
    expect(
      controller.activeKernelConfig!.selectedOutboundForGroup('proxy'),
      'HK-Airport-01',
    );
    await controller.refreshSubscriptionById(addedSub.id);
    expect(
      controller.activeKernelConfig!.selectedOutboundForGroup('proxy'),
      'HK-Airport-01',
    );

    // 5. Disabling a subscription immediately removes its nodes from allEnabled managed config
    await controller.toggleSubscriptionEnabled(addedSub.id, false);
    final withoutSub = jsonDecode(controller.buildActiveConfigJson()) as Map;
    final outboundsAfterDisable = (withoutSub['outbounds'] as List).cast<Map>();
    expect(
      outboundsAfterDisable.any((o) => o['tag'] == 'HK-Airport-01'),
      isFalse,
    );

    // 6. Importing a Raw Passthrough config keeps its DNS/route untouched and does NOT reverse-import into managed configs
    final rawConfig = await controller.importRawKernelConfig(
      name: '手写原生配置',
      rawJson: fullSubJson,
      activate: true,
    );
    expect(rawConfig.mode, KernelConfigMode.rawPassthrough);
    expect(controller.unsupportedDnsRules, isEmpty);
    expect(controller.unsupportedRouteRules, isEmpty);
    final rawCompiled = jsonDecode(controller.buildActiveConfigJson()) as Map;
    expect(
      ((rawCompiled['dns'] as Map)['servers'] as List).first['tag'],
      'airport-old-dns',
    );

    // Switching back to managed config restores managed DNS intact
    await controller.selectKernelConfig(KernelConfigCatalog.defaultManagedId);
    final restoredManaged = jsonDecode(controller.buildActiveConfigJson()) as Map;
    expect(
      ((restoredManaged['dns'] as Map)['servers'] as List)
          .any((s) => (s as Map)['tag'] == 'airport-old-dns'),
      isFalse,
    );

    controller.dispose();
  });
}
