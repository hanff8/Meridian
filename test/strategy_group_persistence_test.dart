import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/config/strategy_groups.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/parser/share_uri_parser.dart';
import 'package:meridian/core/parser/subscription_fetcher.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';

const _settings = AppSettings(
  enginePreference: EngineDriverPreference.externalProcess,
);

Future<Directory> _prepare(List<ProfileEntry> profiles, String activeId) async {
  final dir = Directory.systemTemp.createTempSync('merdian_group_persist_');
  final storage = StorageService(overrideBaseDir: dir.path);
  await storage.saveSettings(_settings);
  await storage.saveProfiles(profiles);
  await storage.saveActiveProfileId(activeId);
  return dir;
}

Future<AppController> _open(
  Directory dir, {
  SubscriptionFetcher? fetcher,
}) async {
  final controller = AppController(
    storage: StorageService(overrideBaseDir: dir.path),
    subscriptionFetcher: fetcher,
  );
  await controller.initialize();
  return controller;
}

List<Map<String, Object?>> _groupedOutbounds() => [
  {
    'type': 'selector',
    'tag': 'final',
    'outbounds': ['connect', 'auto', 'region-hk', 'direct'],
    'default': 'connect',
  },
  {
    'type': 'selector',
    'tag': 'connect',
    'outbounds': ['auto', 'region-hk', 'direct'],
    'default': 'region-hk',
  },
  {
    'type': 'selector',
    'tag': 'app-chat',
    'outbounds': ['connect', 'region-hk', 'direct'],
  },
  {
    'type': 'selector',
    'tag': '自定义组',
    'outbounds': ['a', 'b', 'direct'],
    'default': 'a',
  },
  {
    'type': 'urltest',
    'tag': 'auto',
    'outbounds': ['a', 'b'],
  },
  {
    'type': 'urltest',
    'tag': 'region-hk',
    'outbounds': ['a', 'b'],
  },
  {'type': 'direct', 'tag': 'direct'},
  {'type': 'vless', 'tag': 'a'},
  {'type': 'vless', 'tag': 'b'},
];

ProfileEntry _groupedRawProfile({
  String id = 'grouped',
  Map<String, String> selectedByGroup = const {},
  String selectedTag = '',
}) {
  return ProfileEntry(
    id: id,
    name: id,
    kind: ProfileKind.localConfig,
    updatedAt: DateTime(2026, 1, 1),
    selectedOutboundTag: selectedTag,
    selectedOutboundsByGroup: selectedByGroup,
    rawSingBoxJson: jsonEncode({'outbounds': _groupedOutbounds()}),
  );
}

ProfileEntry _simpleProfile() {
  return ProfileEntry(
    id: 'simple',
    name: 'simple',
    kind: ProfileKind.localConfig,
    updatedAt: DateTime(2026, 1, 1),
    nodes: const [
      ProxyNode(
        tag: 'a',
        protocol: 'vless',
        outboundConfig: {'type': 'vless', 'tag': 'a'},
      ),
      ProxyNode(
        tag: 'b',
        protocol: 'vless',
        outboundConfig: {'type': 'vless', 'tag': 'b'},
      ),
    ],
  );
}

Map<String, String> _selectorDefaults(ProfileEntry profile) {
  final decoded = jsonDecode(
    ConfigSynthesizer.synthesize(profile: profile, settings: _settings),
  );
  final outbounds = (decoded as Map<String, dynamic>)['outbounds'] as List;
  final defaults = <String, String>{};
  for (final raw in outbounds.whereType<Map>()) {
    final type = (raw['type'] as String?)?.toLowerCase();
    if (type != 'selector' && type != 'select') continue;
    final tag = raw['tag'];
    if (tag is! String || tag.isEmpty || tag == 'GLOBAL') continue;
    defaults[tag] = (raw['default'] as String?) ?? '';
  }
  return defaults;
}

ProxyGroup _groupByName(AppController controller, String name) {
  return controller.displayGroups.firstWhere((group) => group.name == name);
}

class _FakeFetcher extends SubscriptionFetcher {
  _FakeFetcher(this.result);

  final FetchedSubscriptionResult result;

  @override
  Future<FetchedSubscriptionResult> fetchFromUrl(String url) async => result;
}

void main() {
  group('ProfileEntry 策略组选择持久化', () {
    test('toJson/fromJson 往返保留 selectedOutboundsByGroup', () {
      final entry = _groupedRawProfile(
        selectedByGroup: const {
          'proxy': 'b',
          'connect': 'auto',
          '自定义组': 'direct',
        },
        selectedTag: 'b',
      );

      final decoded = ProfileEntry.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(jsonEncode(entry.toJson())) as Map,
        ),
      );

      expect(decoded.selectedOutboundsByGroup, {
        'proxy': 'b',
        'connect': 'auto',
        '自定义组': 'direct',
      });
      expect(decoded.selectedOutboundTag, 'b');
      expect(decoded.selectedOutboundForGroup('proxy'), 'b');
      expect(decoded.selectedOutboundForGroup('自定义组'), 'direct');
    });

    test('旧版无 selectedOutboundsByGroup 时兼容并回退标量字段', () {
      final legacy = ProfileEntry.fromJson({
        'id': 'legacy',
        'name': 'legacy',
        'kind': 'local',
        'updatedAt': '2026-01-01T00:00:00.000',
        'selectedOutboundTag': '旧节点',
      });

      expect(legacy.selectedOutboundsByGroup, isEmpty);
      expect(legacy.selectedOutboundForGroup('proxy'), '旧节点');
      expect(legacy.selectedOutboundForGroup('connect'), '旧节点');
      expect(legacy.selectedOutboundForGroup('final'), isNull);
    });

    test('非法 map 项（空 key/value、非字符串）被安全忽略', () {
      final decoded = ProfileEntry.fromJson({
        'id': 'dirty',
        'name': 'dirty',
        'kind': 'local',
        'updatedAt': '2026-01-01T00:00:00.000',
        'selectedOutboundsByGroup': {
          '': 'a',
          'proxy': '',
          'final': 42,
          'app-chat': 'b',
        },
      });

      expect(decoded.selectedOutboundsByGroup, {'app-chat': 'b'});
    });
  });

  group('strategyGroupsFromConfig 按组名还原选择', () {
    test('selectedByGroup 优先，未记录的组回退 selectedTag', () {
      final groups = strategyGroupsFromConfig(
        {
          'outbounds': [
            {
              'type': 'selector',
              'tag': 'proxy',
              'outbounds': ['a', 'b'],
              'default': 'a',
            },
            {
              'type': 'selector',
              'tag': 'final',
              'outbounds': ['a', 'b'],
              'default': 'a',
            },
          ],
        },
        selectedTag: 'b',
        selectedByGroup: const {'proxy': 'a'},
      );

      expect(groups.firstWhere((g) => g.name == 'proxy').now, 'a');
      // final 没有组级记录，沿用旧标量行为。
      expect(groups.firstWhere((g) => g.name == 'final').now, 'b');
    });

    test('组级记录失效时不把 selectedTag 误套到该组', () {
      final groups = strategyGroupsFromConfig(
        {
          'outbounds': [
            {
              'type': 'selector',
              'tag': 'proxy',
              'outbounds': ['a', 'b'],
              'default': 'a',
            },
          ],
        },
        selectedTag: 'b',
        selectedByGroup: const {'proxy': 'gone'},
      );

      expect(groups.single.now, 'a');
    });
  });

  group('重启后策略组选择保持', () {
    test('精简配置：proxy 选择重启后仍写入 default 与 displayGroups', () async {
      final dir = await _prepare([_simpleProfile()], 'simple');
      var controller = await _open(dir);
      addTearDown(() {
        controller.dispose();
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });

      await controller.selectOutbound(groupName: 'proxy', outboundTag: 'b');
      expect(controller.activeProfile?.selectedOutboundForGroup('proxy'), 'b');
      expect(controller.activeProfile?.selectedOutboundTag, 'b');

      controller.dispose();
      controller = await _open(dir);

      expect(_groupByName(controller, 'proxy').now, 'b');
      expect(_selectorDefaults(controller.activeProfile!)['proxy'], 'b');
    });

    test('raw JSON 多策略组：connect/final/app-chat/自定义组全部保持', () async {
      final dir = await _prepare([_groupedRawProfile()], 'grouped');
      var controller = await _open(dir);
      addTearDown(() {
        controller.dispose();
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });

      await controller.selectOutbound(
        groupName: 'connect',
        outboundTag: 'auto',
      );
      await controller.selectOutbound(
        groupName: 'final',
        outboundTag: 'direct',
      );
      await controller.selectOutbound(
        groupName: 'app-chat',
        outboundTag: 'region-hk',
      );
      await controller.selectOutbound(groupName: '自定义组', outboundTag: 'b');

      expect(controller.activeProfile?.selectedOutboundsByGroup, {
        'connect': 'auto',
        'final': 'direct',
        'app-chat': 'region-hk',
        '自定义组': 'b',
      });
      // connect 兼容旧标量字段。
      expect(controller.activeProfile?.selectedOutboundTag, 'auto');

      controller.dispose();
      controller = await _open(dir);

      expect(_groupByName(controller, 'connect').now, 'auto');
      expect(_groupByName(controller, 'final').now, 'direct');
      expect(_groupByName(controller, 'app-chat').now, 'region-hk');
      expect(_groupByName(controller, '自定义组').now, 'b');

      final defaults = _selectorDefaults(controller.activeProfile!);
      expect(defaults['connect'], 'auto');
      expect(defaults['final'], 'direct');
      expect(defaults['app-chat'], 'region-hk');
      expect(defaults['自定义组'], 'b');
    });

    test('保存的 tag 已不在成员列表时安全忽略，不生成悬空 default', () {
      final profile = _groupedRawProfile(
        selectedByGroup: const {
          'connect': '已下线节点',
          'final': 'gone',
          '自定义组': 'gone',
        },
      );

      final defaults = _selectorDefaults(profile);
      // 原配置里的 default 保留，绝不写入不存在的 tag。
      expect(defaults['connect'], 'region-hk');
      expect(defaults['final'], 'connect');
      expect(defaults['自定义组'], 'a');
      expect(defaults.values, isNot(contains('gone')));
      expect(defaults.values, isNot(contains('已下线节点')));

      final groups = strategyGroupsFromConfig(
        jsonDecode(
              ConfigSynthesizer.synthesize(
                profile: profile,
                settings: _settings,
              ),
            )
            as Map<String, dynamic>,
        selectedTag: profile.selectedOutboundTag,
        selectedByGroup: profile.selectedOutboundsByGroup,
      );
      expect(groups.firstWhere((g) => g.name == 'connect').now, 'region-hk');
      expect(groups.firstWhere((g) => g.name == 'final').now, 'connect');
    });
  });

  group('不可持久化的策略组', () {
    test('URLTest 组点击不写入 selectedOutboundsByGroup', () async {
      final dir = await _prepare([_groupedRawProfile()], 'grouped');
      final controller = await _open(dir);
      addTearDown(() {
        controller.dispose();
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });

      expect(_groupByName(controller, 'auto').type, 'URLTest');
      await controller.selectOutbound(groupName: 'auto', outboundTag: 'b');

      expect(
        controller.activeProfile?.selectedOutboundsByGroup.containsKey('auto'),
        isFalse,
      );
      expect(controller.activeProfile?.selectedOutboundTag, '');
      expect(_groupByName(controller, 'auto').now, 'a');
    });

    test('GLOBAL 组选择被直接忽略', () async {
      final dir = await _prepare([_groupedRawProfile()], 'grouped');
      final controller = await _open(dir);
      addTearDown(() {
        controller.dispose();
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });

      await controller.selectOutbound(
        groupName: 'GLOBAL',
        outboundTag: 'direct',
      );

      expect(
        controller.activeProfile?.selectedOutboundsByGroup.containsKey(
          'GLOBAL',
        ),
        isFalse,
      );
    });
  });

  group('订阅刷新', () {
    test('refreshSubscription 后多组选择保留并继续生效', () async {
      final rawJson = jsonEncode({'outbounds': _groupedOutbounds()});
      final profile = ProfileEntry(
        id: 'sub',
        name: 'sub',
        kind: ProfileKind.subscription,
        updatedAt: DateTime(2026, 1, 1),
        subscriptionUrl: 'https://example.com/sub',
        selectedOutboundTag: 'a',
        selectedOutboundsByGroup: const {
          'connect': 'auto',
          'final': 'direct',
          '自定义组': 'b',
        },
        rawSingBoxJson: rawJson,
      );
      final fetcher = _FakeFetcher(
        FetchedSubscriptionResult(
          payload: ParsedSubscriptionPayload(
            nodes: const [
              ProxyNode(tag: 'a', protocol: 'vless'),
              ProxyNode(tag: 'b', protocol: 'vless'),
            ],
            rawSingBoxJson: rawJson,
          ),
        ),
      );

      final dir = await _prepare([profile], 'sub');
      final controller = await _open(dir, fetcher: fetcher);
      addTearDown(() {
        controller.dispose();
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });

      await controller.refreshSubscription('sub');

      expect(controller.activeProfile?.selectedOutboundsByGroup, {
        'connect': 'auto',
        'final': 'direct',
        '自定义组': 'b',
      });
      expect(_groupByName(controller, 'connect').now, 'auto');
      expect(_groupByName(controller, 'final').now, 'direct');
      expect(_groupByName(controller, '自定义组').now, 'b');

      final defaults = _selectorDefaults(controller.activeProfile!);
      expect(defaults['connect'], 'auto');
      expect(defaults['final'], 'direct');
      expect(defaults['自定义组'], 'b');
    });
  });
}
