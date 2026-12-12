import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/config/dns_route_builder.dart';
import 'package:meridian/core/config/outbound_graph.dart';
import 'package:meridian/core/engine/ffi_engine.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/models/strategy_group_config.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';

const _nodes = <ProxyNode>[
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
  ProxyNode(
    tag: '日本 01',
    protocol: 'trojan',
    server: 'jp.example.net',
    serverPort: 443,
    outboundConfig: {
      'type': 'trojan',
      'tag': '日本 01',
      'server': 'jp.example.net',
      'server_port': 443,
      'password': 'p',
    },
  ),
];

ProfileEntry _profileWithDate() => ProfileEntry(
  id: 'p',
  name: 'p',
  kind: ProfileKind.subscription,
  updatedAt: DateTime(2026, 1, 1),
  nodes: _nodes,
);

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

Map<String, dynamic> _outbound(Map<String, dynamic> config, String tag) =>
    (config['outbounds'] as List)
        .firstWhere(
          (item) => item is Map && item['tag'] == tag,
        ) as Map<String, dynamic>;

void main() {
  test('模型 JSON 往返保留类型、成员与 urltest 参数', () {
    const group = CustomStrategyGroup(
      id: 'g1',
      tag: 'custom-auto',
      type: StrategyGroupType.urltest,
      members: ['香港 01', '日本 01'],
      filterKeywords: ['香港', 'HK'],
      defaultMember: '香港 01',
      interruptExistConnections: true,
      url: 'https://example.com/204',
      interval: '5m',
      tolerance: 80,
    );
    final decoded = CustomStrategyGroup.fromJson(group.toJson());
    expect(decoded.id, 'g1');
    expect(decoded.type, StrategyGroupType.urltest);
    expect(decoded.members, ['香港 01', '日本 01']);
    expect(decoded.filterKeywords, ['香港', 'HK']);
    expect(decoded.url, 'https://example.com/204');
    expect(decoded.interval, '5m');
    expect(decoded.tolerance, 80);
  });

  group('配置合成注入', () {
    const groups = [
      CustomStrategyGroup(
        id: 'u1',
        tag: 'custom-auto',
        type: StrategyGroupType.urltest,
        members: ['香港 01', '日本 01', 'custom-select'],
      ),
      CustomStrategyGroup(
        id: 's1',
        tag: 'custom-select',
        members: ['custom-auto', 'direct'],
        filterKeywords: ['日本'],
        defaultMember: 'custom-auto',
        interruptExistConnections: true,
      ),
    ];

    test('selector 可嵌套 urltest，urltest 只保留真实节点', () {
      const settings = AppSettings(
        customStrategyGroups: groups,
        routeFinal: 'custom-select',
        routeRules: [
          RouteRule(
            id: 'r1',
            domainSuffixes: ['example.com'],
            action: RouteRuleAction.route,
            outbound: 'custom-select',
          ),
        ],
      );
      final config = ConfigSynthesizer.buildConfigMap(
        profile: _profileWithDate(),
        settings: settings,
      );
      expect(findOutboundGraphIssues(config), isEmpty);

      final auto = _outbound(config, 'custom-auto');
      expect(auto['type'], 'urltest');
      expect(auto['outbounds'], ['香港 01', '日本 01']);
      expect(auto['url'], settings.latencyTestUrl);

      final selector = _outbound(config, 'custom-select');
      expect(selector['type'], 'selector');
      expect(selector['outbounds'], ['custom-auto', 'direct', '日本 01']);
      expect(selector['default'], 'custom-auto');
      expect(selector['interrupt_exist_connections'], isTrue);
      expect((config['route'] as Map)['final'], 'custom-select');
    });

    test('原生 JSON 也会注入并被路由规则引用', () {
      final raw = ProfileEntry(
        id: 'raw',
        name: 'raw',
        kind: ProfileKind.localConfig,
        updatedAt: DateTime(2026, 1, 1),
        rawSingBoxJson: jsonEncode({
          'outbounds': [
            {'type': 'direct', 'tag': 'direct'},
            _nodes.first.outboundConfig,
          ],
          'dns': {
            'servers': [
              {'type': 'local', 'tag': 'dns-local'},
            ],
            'final': 'dns-local',
          },
          'route': {
            'rules': <dynamic>[],
            'final': 'direct',
          },
        }),
      );
      const settings = AppSettings(
        customStrategyGroups: [
          CustomStrategyGroup(
            id: 's1',
            tag: 'custom-select',
            members: ['香港 01', 'direct'],
          ),
        ],
        routeFinal: 'custom-select',
        routeRules: [
          RouteRule(
            id: 'r1',
            domainSuffixes: ['raw.example'],
            action: RouteRuleAction.route,
            outbound: 'custom-select',
          ),
        ],
      );
      final config = jsonDecode(
        ConfigSynthesizer.synthesize(profile: raw, settings: settings),
      ) as Map<String, dynamic>;
      expect(findOutboundGraphIssues(config), isEmpty);
      expect(_outbound(config, 'custom-select')['outbounds'], ['香港 01', 'direct']);
      expect((config['route'] as Map)['final'], 'custom-select');
      expect(
        ((config['route'] as Map)['rules'] as List)
            .whereType<Map>()
            .any((rule) => rule['outbound'] == 'custom-select'),
        isTrue,
      );
    });
  });

  group('AppController 契约', () {
    test('候选成员、校验、保存、删除与引用清理', () async {
      final dir = Directory.systemTemp.createTempSync('merdian_custom_group_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final storage = StorageService(overrideBaseDir: dir.path);
      await storage.saveProfiles([_profileWithDate()]);
      await storage.saveActiveProfileId('p');
      final controller = AppController(storage: storage);
      addTearDown(controller.dispose);
      await controller.initialize();

      final urltestMembers = controller.availableMembersForStrategyGroup(
        StrategyGroupType.urltest,
      );
      expect(urltestMembers, ['香港 01', '日本 01']);
      final selectorMembers = controller.availableMembersForStrategyGroup(
        StrategyGroupType.selector,
      );
      expect(selectorMembers, containsAll(['香港 01', 'proxy', 'auto', 'direct']));
      expect(
        controller.matchNodesByKeywords(['香港', 'jp']),
        ['香港 01'],
      );

      expect(
        controller.validateCustomStrategyGroup(
          const CustomStrategyGroup(
            id: '',
            tag: 'direct',
            members: ['香港 01'],
          ),
        ),
        contains(contains('保留名称')),
      );
      expect(
        controller.validateCustomStrategyGroup(
          const CustomStrategyGroup(
            id: '',
            tag: 'bad-auto',
            type: StrategyGroupType.urltest,
            members: ['proxy'],
          ),
        ),
        contains(contains('不是真实节点')),
      );

      final saved = await controller.saveCustomStrategyGroup(
        const CustomStrategyGroup(
          id: '',
          tag: 'custom-auto',
          type: StrategyGroupType.urltest,
          members: ['香港 01', '日本 01'],
        ),
      );
      expect(saved.ok, isTrue, reason: saved.error);
      expect(controller.isCustomStrategyGroup('custom-auto'), isTrue);
      expect(
        controller.displayGroups.any((group) => group.name == 'custom-auto'),
        isTrue,
      );

      final savedSelector = await controller.saveCustomStrategyGroup(
        const CustomStrategyGroup(
          id: '',
          tag: 'custom-select',
          members: ['custom-auto', 'direct'],
          defaultMember: 'custom-auto',
        ),
      );
      expect(savedSelector.ok, isTrue, reason: savedSelector.error);
      final wrapper = await controller.saveCustomStrategyGroup(
        const CustomStrategyGroup(
          id: '',
          tag: 'wrapper',
          members: ['custom-select'],
        ),
      );
      expect(wrapper.ok, isTrue, reason: wrapper.error);

      await controller.updateSettings(
        controller.settings.copyWith(
          routeFinal: 'custom-select',
          routeRules: [
            const RouteRule(
              id: 'r1',
              domainSuffixes: ['example.com'],
              outbound: 'custom-select',
            ),
          ],
        ),
      );
      final selectorGroup = controller.findCustomStrategyGroupByTag(
        'custom-select',
      )!;
      final deleted = await controller.deleteCustomStrategyGroup(
        selectorGroup.id,
      );
      expect(deleted.ok, isTrue, reason: deleted.error);
      expect(controller.isCustomStrategyGroup('custom-select'), isFalse);
      expect(controller.settings.routeFinal, 'proxy');
      expect(controller.settings.routeRules.single.outbound, 'proxy');
      expect(
        controller.findCustomStrategyGroupByTag('wrapper')!.members,
        isEmpty,
      );
    });
  });

  group('真实内核校验', () {
    final engine = FfiSingBoxEngine(
      customLibraryPath: FfiSingBoxEngine.resolveLibraryPath() ?? '',
    );

    test(
      '精简合成与原生 JSON 的自定义策略组都能 check + start + stop',
      () async {
        expect(
          await engine.isAvailable(),
          isTrue,
          reason: '缺少本机内核库，先执行 bash scripts/build_core.sh host',
        );
        final settings = AppSettings(
          mixedPort: await _freePort(),
          clashApiPort: await _freePort(),
          clashApiSecret: 'custom-group-secret',
          routeFinal: 'custom-select',
          routeRules: const [
            RouteRule(
              id: 'r1',
              domainSuffixes: ['example.com'],
              outbound: 'custom-select',
            ),
          ],
          customStrategyGroups: const [
            CustomStrategyGroup(
              id: 'u1',
              tag: 'custom-auto',
              type: StrategyGroupType.urltest,
              members: ['香港 01', '日本 01'],
            ),
            CustomStrategyGroup(
              id: 's1',
              tag: 'custom-select',
              members: ['custom-auto', 'direct'],
              defaultMember: 'custom-auto',
            ),
          ],
        );
        final workDir = Directory(
          '${Directory.systemTemp.path}${Platform.pathSeparator}'
          'merdian_test_custom_groups',
        );
        if (!workDir.existsSync()) workDir.createSync(recursive: true);

        final generated = ConfigSynthesizer.synthesize(
          profile: _profileWithDate(),
          settings: settings,
        );
        await engine.checkConfig(generated, workDir: workDir.path);
        await engine.start(generated, workDir: workDir.path);
        expect((await engine.getStatus()).running, isTrue);
        await engine.stop();

        final rawProfile = ProfileEntry(
          id: 'raw',
          name: 'raw',
          kind: ProfileKind.localConfig,
          updatedAt: DateTime(2026, 1, 1),
          rawSingBoxJson: jsonEncode({
            'outbounds': [
              {'type': 'direct', 'tag': 'direct'},
              for (final node in _nodes) node.outboundConfig,
            ],
            'dns': {
              'servers': [
                {'type': 'local', 'tag': 'dns-local'},
              ],
              'final': 'dns-local',
            },
            'route': {
              'rules': <dynamic>[],
              'final': 'direct',
            },
          }),
        );
        final rawConfig = ConfigSynthesizer.synthesize(
          profile: rawProfile,
          settings: AppSettings(
            mixedPort: await _freePort(),
            clashApiPort: await _freePort(),
            clashApiSecret: 'custom-group-raw-secret',
            routeFinal: 'custom-select',
            routeRules: const [
              RouteRule(
                id: 'r1',
                domainSuffixes: ['raw.example'],
                outbound: 'custom-select',
              ),
            ],
            customStrategyGroups: const [
              CustomStrategyGroup(
                id: 's1',
                tag: 'custom-select',
                members: ['香港 01', '日本 01', 'direct'],
              ),
            ],
          ),
        );
        await engine.checkConfig(rawConfig, workDir: workDir.path);
        await engine.start(rawConfig, workDir: workDir.path);
        expect((await engine.getStatus()).running, isTrue);
        await engine.stop();
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );
  });
}
