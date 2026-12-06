import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/strategy_groups.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';

/// 构建一个不触碰真实内核的 AppController：注入临时目录，外部进程驱动
/// 在没有核心二进制时 `getCoreVersion` 直接返回空串。
Future<AppController> _initController({
  required List<ProfileEntry> profiles,
  required String activeId,
  AppSettings settings = const AppSettings(
    enginePreference: EngineDriverPreference.externalProcess,
  ),
}) async {
  final dir = Directory.systemTemp.createTempSync('merdian_strategy_groups_');
  final storage = StorageService(overrideBaseDir: dir.path);
  await storage.saveSettings(settings);
  await storage.saveProfiles(profiles);
  await storage.saveActiveProfileId(activeId);

  final controller = AppController(
    storage: StorageService(overrideBaseDir: dir.path),
  );
  await controller.initialize();
  addTearDown(() {
    controller.dispose();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  return controller;
}

ProfileEntry _rawProfile({
  required String id,
  required String defaultTag,
  String selectedTag = '',
  List<Map<String, Object?>>? outbounds,
}) {
  return ProfileEntry(
    id: id,
    name: id,
    kind: ProfileKind.localConfig,
    updatedAt: DateTime(2026, 1, 1),
    selectedOutboundTag: selectedTag,
    rawSingBoxJson: jsonEncode({
      'outbounds': outbounds ??
          [
            {
              'type': 'selector',
              'tag': 'proxy',
              'outbounds': ['a', 'b', 'direct'],
              'default': defaultTag,
            },
            {
              'type': 'urltest',
              'tag': 'auto',
              'outbounds': ['a', 'b'],
            },
            {'type': 'direct', 'tag': 'direct'},
          ],
    }),
  );
}

/// 分组模板新出站模型：app-* → connect/region-*/direct；
/// connect → auto/region-*/direct；final → connect/auto/region-*/direct；
/// auto 与 region-* 只含真实节点；不再有 proxy。
List<Map<String, Object?>> _groupedTemplateOutbounds() => [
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

void main() {
  group('strategyGroupsFromConfig', () {
    test('提取 selector/urltest，类型、成员与 now 正确', () {
      final groups = strategyGroupsFromConfig(
        {
          'outbounds': [
            {
              'type': 'selector',
              'tag': 'proxy',
              'outbounds': ['a', 'b', 'direct'],
              'default': 'b',
            },
            {
              'type': 'urltest',
              'tag': 'auto',
              'outbounds': ['a', 'b'],
            },
            {'type': 'direct', 'tag': 'direct'},
            {'type': 'vless', 'tag': 'a'},
            {'type': 'vless', 'tag': 'b'},
          ],
        },
        selectedTag: 'a',
      );

      expect(groups.map((g) => g.name).toList(), ['proxy', 'auto']);
      expect(groups[0].type, 'Selector');
      expect(groups[0].all, ['a', 'b', 'direct']);
      // selectedTag 命中成员时优先于 default。
      expect(groups[0].now, 'a');
      expect(groups[1].type, 'URLTest');
      expect(groups[1].all, ['a', 'b']);
      expect(groups[1].now, 'a');
    });

    test('selectedTag 不在成员中时用 default，再退首个成员', () {
      final config = {
        'outbounds': [
          {
            'type': 'selector',
            'tag': 'proxy',
            'outbounds': ['a', 'b'],
            'default': 'b',
          },
          {
            'type': 'selector',
            'tag': 'other',
            'outbounds': ['x', 'y'],
          },
        ],
      };
      final withDefault = strategyGroupsFromConfig(
        config,
        selectedTag: 'missing',
      );
      expect(withDefault[0].now, 'b');
      expect(withDefault[1].now, 'x');
    });

    test('过滤 GLOBAL、空 tag 与空成员，proxy 置顶', () {
      final groups = strategyGroupsFromConfig({
        'outbounds': [
          {'type': 'urltest', 'tag': 'auto', 'outbounds': ['a']},
          {'type': 'selector', 'tag': 'GLOBAL', 'outbounds': ['a']},
          {'type': 'selector', 'tag': '', 'outbounds': ['a']},
          {'type': 'selector', 'tag': 'empty', 'outbounds': <String>[]},
          {'type': 'selector', 'tag': 'proxy', 'outbounds': ['a', 'direct']},
        ],
      });

      expect(groups.map((g) => g.name).toList(), ['proxy', 'auto']);
    });

    test('兼容 select / url-test 别名类型', () {
      final groups = strategyGroupsFromConfig({
        'outbounds': [
          {'type': 'select', 'tag': 'proxy', 'outbounds': ['a']},
          {'type': 'url-test', 'tag': 'auto', 'outbounds': ['a']},
        ],
      });

      expect(groups.map((g) => g.type).toList(), ['Selector', 'URLTest']);
      expect(groups.every((g) => g.all.isNotEmpty), isTrue);
    });

    test('没有任何策略组时返回空列表', () {
      expect(
        strategyGroupsFromConfig({
          'outbounds': [
            {'type': 'direct', 'tag': 'direct'},
          ],
        }),
        isEmpty,
      );
      expect(strategyGroupsFromConfig(const {}), isEmpty);
    });
  });

  group('AppController.displayGroups（未连接）', () {
    test('raw JSON profile 跟随配置里的 selector/urltest', () async {
      final controller = await _initController(
        profiles: [_rawProfile(id: 'p1', defaultTag: 'b', selectedTag: 'a')],
        activeId: 'p1',
      );

      final groups = controller.displayGroups;
      expect(groups.map((g) => g.name).toList(), ['proxy', 'auto']);
      expect(groups[0].type, 'Selector');
      expect(groups[0].all, ['a', 'b', 'direct']);
      expect(groups[0].now, 'a');
      expect(groups[1].type, 'URLTest');
      expect(groups[1].now, 'a');
    });

    test('raw JSON 携带 app-*/region-* 分组时展示地区组与应用组', () async {
      // 分组增强模板现在是「模板与部署」页的内置模板，不再是核心设置里的
      // 运行时开关；分组仍会随 raw JSON / 模板生成的生效配置进入策略组页。
      final controller = await _initController(
        profiles: [
          _rawProfile(
            id: 'grouped-raw',
            defaultTag: 'region-hk',
            outbounds: _groupedTemplateOutbounds(),
          ),
        ],
        activeId: 'grouped-raw',
      );

      final groups = controller.displayGroups;
      expect(groups.length, greaterThan(2));
      final names = groups.map((g) => g.name).toList();
      expect(
        names,
        containsAll(['connect', 'final', 'app-chat', 'region-hk']),
      );
      expect(
        names.any((name) => name.startsWith('app-')),
        isTrue,
        reason: '应包含应用组',
      );
      expect(
        names.any((name) => name.startsWith('region-')),
        isTrue,
        reason: '应包含地区组',
      );
      // 新出站模型：app 分组排在 region 分组之前，proxy 已被 connect/final 取代。
      expect(names.indexOf('app-chat'), lessThan(names.indexOf('region-hk')));
      expect(names, isNot(contains('proxy')));
    });

    test('配置里没有 selector/urltest 时回退为固定组且不崩', () async {
      const raw = '{"outbounds":[{"type":"direct","tag":"direct"}]}';
      final controller = await _initController(
        profiles: [
          ProfileEntry(
            id: 'plain',
            name: 'plain',
            kind: ProfileKind.localConfig,
            updatedAt: DateTime(2026, 1, 3),
            rawSingBoxJson: raw,
          ),
        ],
        activeId: 'plain',
      );

      final groups = controller.displayGroups;
      expect(groups, isNotEmpty);
      expect(groups.first.name, 'proxy');
      expect(groups.first.now, 'direct');
    });

    test('切换 profile 后结果跟随新配置，缓存按需失效', () async {
      final controller = await _initController(
        profiles: [
          _rawProfile(id: 'p1', defaultTag: 'a'),
          _rawProfile(id: 'p2', defaultTag: 'b'),
        ],
        activeId: 'p1',
      );

      final first = controller.displayGroups;
      expect(first[0].now, 'a');
      // 未变更时命中缓存，返回同一实例（避免高频重建时重复合成 JSON）。
      expect(identical(first, controller.displayGroups), isTrue);

      await controller.selectProfile('p2');
      final afterSwitch = controller.displayGroups;
      expect(afterSwitch[0].now, 'b');
      expect(identical(first, afterSwitch), isFalse);
    });

    test('节点缺少 outboundConfig 时回退按节点展示', () async {
      // 旧数据 / golden demo profile 的节点没有 outboundConfig，
      // ConfigSynthesizer 会把它们过滤掉，合成配置只剩 proxy:[direct]。
      // 此时必须回退到按 profile.nodes 合成，否则仪表盘会误报直连。
      final controller = await _initController(
        profiles: [
          ProfileEntry(
            id: 'no-outbound',
            name: 'no-outbound',
            kind: ProfileKind.subscription,
            updatedAt: DateTime(2026, 1, 4),
            nodes: const [
              ProxyNode(tag: '香港 01', protocol: 'vless'),
              ProxyNode(tag: '日本 02', protocol: 'trojan'),
            ],
          ),
        ],
        activeId: 'no-outbound',
      );

      final groups = controller.displayGroups;
      expect(groups.first.name, 'proxy');
      expect(groups.first.all, containsAll(['香港 01', '日本 02']));
      expect(groups.first.now, '香港 01');
    });

    test('节点带 outboundConfig 时仍以配置组为准', () async {
      final controller = await _initController(
        profiles: [
          ProfileEntry(
            id: 'custom',
            name: 'custom',
            kind: ProfileKind.localConfig,
            updatedAt: DateTime(2026, 1, 5),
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
            rawSingBoxJson: jsonEncode({
              'outbounds': [
                {
                  'type': 'selector',
                  'tag': 'custom-group',
                  'outbounds': ['a', 'b'],
                },
                {'type': 'direct', 'tag': 'direct'},
              ],
            }),
          ),
        ],
        activeId: 'custom',
      );

      final groups = controller.displayGroups;
      expect(groups.single.name, 'custom-group');
      expect(groups.single.all, ['a', 'b']);
    });
  });

  group('AppController.currentPrimaryOutboundTag', () {
    test('分组模板含 connect 时返回 connect 的 now', () async {
      final controller = await _initController(
        profiles: [
          _rawProfile(
            id: 'grouped-raw',
            defaultTag: 'region-hk',
            outbounds: _groupedTemplateOutbounds(),
          ),
        ],
        activeId: 'grouped-raw',
      );

      expect(
        controller.displayGroups.map((g) => g.name),
        containsAll(['connect', 'final', 'app-chat', 'auto', 'region-hk']),
      );
      expect(controller.currentPrimaryOutboundTag, 'region-hk');
    });

    test('只有 proxy 的普通配置仍返回 proxy 的 now', () async {
      final controller = await _initController(
        profiles: [_rawProfile(id: 'p1', defaultTag: 'b')],
        activeId: 'p1',
      );

      expect(controller.currentPrimaryOutboundTag, 'b');
    });

    test('connect/proxy/final 都不存在时返回第一组的 now', () async {
      final controller = await _initController(
        profiles: [
          _rawProfile(
            id: 'first-group',
            defaultTag: '',
            outbounds: [
              {
                'type': 'selector',
                'tag': 'custom',
                'outbounds': ['a', 'b'],
                'default': 'b',
              },
              {
                'type': 'selector',
                'tag': 'final',
                'outbounds': ['a'],
              },
            ],
          ),
        ],
        activeId: 'first-group',
      );

      // final 优先级高于第一组 custom。
      expect(controller.currentPrimaryOutboundTag, 'a');
    });

    test('没有任何已知组名时回退第一组', () async {
      final controller = await _initController(
        profiles: [
          _rawProfile(
            id: 'no-known',
            defaultTag: '',
            outbounds: [
              {
                'type': 'selector',
                'tag': 'custom',
                'outbounds': ['a', 'b'],
                'default': 'b',
              },
            ],
          ),
        ],
        activeId: 'no-known',
      );

      expect(controller.currentPrimaryOutboundTag, 'b');
    });
  });

  group('AppController.selectOutbound 写回 profile', () {
    test("groupName == 'connect' 时也更新 selectedOutboundTag", () async {
      final controller = await _initController(
        profiles: [
          _rawProfile(
            id: 'grouped-raw',
            defaultTag: 'region-hk',
            outbounds: _groupedTemplateOutbounds(),
          ),
        ],
        activeId: 'grouped-raw',
      );

      await controller.selectOutbound(
        groupName: 'connect',
        outboundTag: 'auto',
      );

      expect(controller.activeProfile?.selectedOutboundTag, 'auto');
    });
  });
}
