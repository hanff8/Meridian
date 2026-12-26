import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';

Future<AppController> _initNestedController(
  String dirPath, {
  required int port,
  int? altPort,
}) async {
  final storage = StorageService(overrideBaseDir: dirPath);
  await storage.saveSettings(
    const AppSettings(
      enginePreference: EngineDriverPreference.externalProcess,
      latencyTimeoutMs: 1200,
    ),
  );
  final p2 = altPort ?? port;
  final profile = ProfileEntry(
    id: 'nested-groups',
    name: 'nested-groups',
    kind: ProfileKind.localConfig,
    updatedAt: DateTime(2026, 12, 26),
    rawSingBoxJson: jsonEncode({
      'outbounds': [
        {
          'type': 'selector',
          'tag': 'app-social',
          'outbounds': ['connect', '🇭🇰 香港', '🇹🇼 台湾', '🇸🇬 新加坡', '🇯🇵 日本'],
          'default': 'connect',
        },
        {
          'type': 'selector',
          'tag': 'connect',
          'outbounds': ['🇭🇰 香港', '🇹🇼 台湾', '🇸🇬 新加坡', '🇯🇵 日本', 'direct'],
          'default': '🇭🇰 香港',
        },
        {
          'type': 'urltest',
          'tag': '🇭🇰 香港',
          'outbounds': ['hk-1', 'hk-2'],
        },
        {
          'type': 'urltest',
          'tag': '🇹🇼 台湾',
          'outbounds': ['tw-1'],
        },
        {
          'type': 'urltest',
          'tag': '🇸🇬 新加坡',
          'outbounds': ['sg-1'],
        },
        {
          'type': 'urltest',
          'tag': '🇯🇵 日本',
          'outbounds': ['jp-1'],
        },
        {'type': 'direct', 'tag': 'direct'},
        {
          'type': 'vless',
          'tag': 'hk-1',
          'server': '127.0.0.1',
          'server_port': port,
        },
        {
          'type': 'vless',
          'tag': 'hk-2',
          'server': '127.0.0.1',
          'server_port': p2,
        },
        {
          'type': 'trojan',
          'tag': 'tw-1',
          'server': '127.0.0.1',
          'server_port': port,
        },
        {
          'type': 'trojan',
          'tag': 'sg-1',
          'server': '127.0.0.1',
          'server_port': port,
        },
        {
          'type': 'vless',
          'tag': 'jp-1',
          'server': '127.0.0.1',
          'server_port': port,
        },
      ],
    }),
  );
  await storage.saveProfiles([profile]);
  await storage.saveActiveProfileId(profile.id);

  final controller = AppController(
    storage: StorageService(overrideBaseDir: dirPath),
  );
  await controller.initialize();
  return controller;
}

void main() {
  late Directory tempDir;
  late ServerSocket loopback;
  late AppController controller;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('meridian_nested_latency_');
    loopback = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    controller = await _initNestedController(tempDir.path, port: loopback.port);
  });

  tearDown(() async {
    controller.dispose();
    await loopback.close();
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('resolveEffectiveLeafTag', () {
    test('递归沿 now 展开多层嵌套策略组，空 now 时回退首个非空成员', () {
      const groups = <String, ProxyGroup>{
        'app-social': ProxyGroup(
          name: 'app-social',
          type: 'Selector',
          now: 'connect',
          all: ['connect', '🇯🇵 日本'],
        ),
        'connect': ProxyGroup(
          name: 'connect',
          type: 'Selector',
          now: '',
          all: ['   ', '🇭🇰 香港', '🇹🇼 台湾'],
        ),
        '🇭🇰 香港': ProxyGroup(
          name: '🇭🇰 香港',
          type: 'URLTest',
          now: 'hk-1',
          all: ['hk-1', 'hk-2'],
        ),
      };

      expect(
        controller.resolveEffectiveLeafTag('app-social', groupsByName: groups),
        'hk-1',
      );
      expect(
        controller.resolveEffectiveLeafTag('connect', groupsByName: groups),
        'hk-1',
      );
      expect(
        controller.resolveEffectiveLeafTag('hk-1', groupsByName: groups),
        'hk-1',
      );
    });

    test('遇到环路或自引用时安全终止不死循环', () {
      const cycleGroups = <String, ProxyGroup>{
        'group-a': ProxyGroup(
          name: 'group-a',
          type: 'Selector',
          now: 'group-b',
          all: ['group-b'],
        ),
        'group-b': ProxyGroup(
          name: 'group-b',
          type: 'Selector',
          now: 'group-a',
          all: ['group-a'],
        ),
        'self': ProxyGroup(
          name: 'self',
          type: 'Selector',
          now: 'self',
          all: ['self'],
        ),
        'empty': ProxyGroup(
          name: 'empty',
          type: 'Selector',
          now: '',
          all: [],
        ),
      };

      expect(
        controller.resolveEffectiveLeafTag('group-a', groupsByName: cycleGroups),
        'group-a',
      );
      expect(
        controller.resolveEffectiveLeafTag('self', groupsByName: cycleGroups),
        'self',
      );
      expect(
        controller.resolveEffectiveLeafTag('empty', groupsByName: cycleGroups),
        'empty',
      );
    });
  });

  group('latencyForTag 与 isTestingTag', () {
    test('优先返回直接正延迟，缺失时先取 now 叶子延迟再回退最小正延迟', () {
      expect(controller.latencyForTag('app-social'), isNull);
      expect(controller.latencyForTag('connect'), isNull);
      expect(controller.latencyForTag('🇭🇰 香港'), isNull);

      // 叶子 hk-1 有效 -> 嵌套组逐层继承 hk-1
      controller.nodeLatency.setDelay('hk-1', 48);
      controller.nodeLatency.setDelay('hk-2', 20);
      controller.nodeLatency.setDelay('tw-1', 35);
      expect(controller.latencyForTag('🇭🇰 香港'), 48);
      expect(controller.latencyForTag('connect'), 48);
      expect(controller.latencyForTag('app-social'), 48);

      // now 叶子 hk-1 缺失或 <= 0 -> 回退到可测成员的最小正延迟
      controller.nodeLatency.setDelay('hk-1', 0);
      expect(controller.latencyForTag('🇭🇰 香港'), 20);
      expect(controller.latencyForTag('connect'), 20);
      expect(controller.latencyForTag('app-social'), 20);

      // 组自身有正延迟时优先返回组自身的直接值
      controller.nodeLatency.setDelay('connect', 99);
      expect(controller.latencyForTag('connect'), 99);
    });

    test('isTestingTag 覆盖组测速标记与 now 叶子测速标记', () {
      expect(controller.isTestingTag('app-social'), isFalse);
      expect(controller.isTestingTag('connect'), isFalse);
      expect(controller.isTestingTag('🇭🇰 香港'), isFalse);

      controller.nodeLatency.beginTest('hk-1');
      expect(controller.isTestingTag('hk-1'), isTrue);
      expect(controller.isTestingTag('🇭🇰 香港'), isTrue);
      expect(controller.isTestingTag('connect'), isTrue);
      expect(controller.isTestingTag('app-social'), isTrue);
      controller.nodeLatency.endTest('hk-1');

      controller.nodeLatency.beginGroupTest('🇹🇼 台湾');
      expect(controller.isTestingTag('🇹🇼 台湾'), isTrue);
      expect(controller.isTestingTag('app-social'), isFalse);
      controller.nodeLatency.endGroupTest('🇹🇼 台湾');
    });
  });

  group('嵌套出站延迟测速传播', () {
    test('testNodeDelay 对嵌套组 🇭🇰 香港 与 connect 返回并回填有效延迟', () async {
      final hkDelay = await controller.testNodeDelay('🇭🇰 香港');
      expect(hkDelay, isNotNull);
      expect(hkDelay!, greaterThan(0));
      expect(controller.nodeLatency.latencyForTag('hk-1'), greaterThan(0));
      expect(controller.nodeLatency.latencyForTag('hk-2'), greaterThan(0));
      expect(controller.nodeLatency.latencyForTag('🇭🇰 香港'), hkDelay);
      expect(controller.isTestingTag('🇭🇰 香港'), isFalse);

      final connectDelay = await controller.testNodeDelay('connect');
      expect(connectDelay, isNotNull);
      expect(connectDelay!, greaterThan(0));
      for (final tag in ['connect', '🇭🇰 香港', '🇹🇼 台湾', '🇸🇬 新加坡', '🇯🇵 日本']) {
        final stored = controller.nodeLatency.latencyForTag(tag);
        expect(stored, isNotNull, reason: '组 $tag 应写入有效延迟');
        expect(stored!, greaterThan(0), reason: '组 $tag 延迟应为正数');
      }
      expect(controller.nodeLatency.latencyForTag('connect'), connectDelay);
      expect(controller.isTestingTag('connect'), isFalse);
    });

    test('testGroupDelay(app-social) 同步回填全部可达嵌套子组延迟', () async {
      final appSocial = controller.findDisplayGroupByTag('app-social')!;
      await controller.testGroupDelay(appSocial);

      for (final tag in [
        'app-social',
        'connect',
        '🇭🇰 香港',
        '🇹🇼 台湾',
        '🇸🇬 新加坡',
        '🇯🇵 日本',
      ]) {
        final stored = controller.nodeLatency.latencyForTag(tag);
        expect(stored, isNotNull, reason: '子组 $tag 应被同步写入延迟');
        expect(stored!, greaterThan(0), reason: '子组 $tag 延迟应大于 0');
        expect(controller.latencyForTag(tag), stored);
        expect(controller.isTestingTag(tag), isFalse);
      }
    });
  });
}
