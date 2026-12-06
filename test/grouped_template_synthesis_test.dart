import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/outbound_graph.dart';
import 'package:meridian/core/config/subscribe_template.dart';
import 'package:meridian/core/engine/ffi_engine.dart';
import 'package:meridian/core/config/subscribe_template_synthesizer.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/storage/storage_service.dart';

/// 分组增强模板在「模板与部署」页的接入测试。
///
/// 覆盖三件事：
///   1. 模板出现在内置目录里，能被下拉框选到；
///   2. 选择后能合成出带地区组与应用组的配置；
///   3. 旧版本落盘的 templates.json 能补上新模板。

ProfileEntry _profile() {
  const nodes = <ProxyNode>[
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
      },
    ),
    ProxyNode(
      tag: '日本 东京 01',
      protocol: 'trojan',
      server: 'jp1.example.net',
      serverPort: 443,
      outboundConfig: {
        'type': 'trojan',
        'tag': '日本 东京 01',
        'server': 'jp1.example.net',
        'server_port': 443,
        'password': 'p',
      },
    ),
    ProxyNode(
      tag: '美国 洛杉矶 01',
      protocol: 'vmess',
      server: 'us1.example.net',
      serverPort: 443,
      outboundConfig: {
        'type': 'vmess',
        'tag': '美国 洛杉矶 01',
        'server': 'us1.example.net',
        'server_port': 443,
        'uuid': '22222222-2222-2222-2222-222222222222',
      },
    ),
  ];

  return ProfileEntry(
    id: 'p',
    name: 'demo',
    kind: ProfileKind.subscription,
    updatedAt: DateTime(2026, 1, 1),
    nodes: nodes,
  );
}

String _tmpDir(String name) {
  final dir = Directory('${Directory.systemTemp.path}/merdian_test_$name');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir.path;
}

void main() {
  group('模板目录', () {
    test('分组模板已注册且排在内置列表里', () {
      final ids = SubscribeTemplateCatalog.builtIns.map((t) => t.id).toList();
      expect(ids, contains('grouped'));
      expect(ids.length, greaterThanOrEqualTo(3));
    });

    test('模板名称与描述可直接展示在下拉框', () {
      final t = SubscribeTemplateCatalog.builtIns.firstWhere(
        (x) => x.id == 'grouped',
      );
      expect(t.name, isNotEmpty);
      expect(t.description, isNotEmpty);
      expect(t.isBuiltIn, isTrue);
    });

    test('模板体只存标记，不含静态节点', () {
      final t = SubscribeTemplateCatalog.builtIns.firstWhere(
        (x) => x.id == 'grouped',
      );
      final decoded = jsonDecode(t.configJson) as Map<String, dynamic>;
      // 动态模板不该带 outbounds，否则会被当成静态模板处理
      expect(decoded.containsKey('outbounds'), isFalse);
      expect(t.configJson, contains('__builtin_grouped__'));
    });
  });

  group('合成', () {
    SubscribeTemplateSynthesizer synth() => SubscribeTemplateSynthesizer();

    test('生成配置包含地区组', () {
      final t = SubscribeTemplateCatalog.builtIns.firstWhere(
        (x) => x.id == 'grouped',
      );
      final r = synth().synthesize(
        template: t,
        profile: _profile(),
        settings: const AppSettings(),
        groups: const {},
      );
      final map = jsonDecode(r.configJson) as Map<String, dynamic>;
      final tags = (map['outbounds'] as List).map((e) => e['tag']).toList();
      expect(tags, contains('region-hk'));
      expect(tags, contains('region-jp'));
      expect(tags, contains('region-us'));
      expect(tags, contains('connect'));
      expect(tags, contains('final'));
      expect(tags, isNot(contains('proxy')));
      expect(findOutboundGraphIssues(map), isEmpty);
    });

    test('生成配置包含应用组', () {
      final t = SubscribeTemplateCatalog.builtIns.firstWhere(
        (x) => x.id == 'grouped',
      );
      final r = synth().synthesize(
        template: t,
        profile: _profile(),
        settings: const AppSettings(),
        groups: const {},
      );
      expect(r.groupTags, contains('app-streaming'));
      expect(r.groupTags, contains('app-ai'));
      expect(r.groupTags, contains('app-dev'));
    });

    test('节点数统计与实际节点一致', () {
      final t = SubscribeTemplateCatalog.builtIns.firstWhere(
        (x) => x.id == 'grouped',
      );
      final r = synth().synthesize(
        template: t,
        profile: _profile(),
        settings: const AppSettings(),
        groups: const {},
      );
      expect(r.nodeCount, 3);
      expect(r.warnings, isEmpty);
    });

    test('订阅分组里的节点会被合并进来且按 tag 去重', () {
      final t = SubscribeTemplateCatalog.builtIns.firstWhere(
        (x) => x.id == 'grouped',
      );
      const extra = ProxyNode(
        tag: '新加坡 01',
        protocol: 'trojan',
        server: 'sg.example.net',
        serverPort: 443,
        outboundConfig: {
          'type': 'trojan',
          'tag': '新加坡 01',
          'server': 'sg.example.net',
          'server_port': 443,
          'password': 'p',
        },
      );
      final r = synth().synthesize(
        template: t,
        profile: _profile(),
        settings: const AppSettings(),
        // 同一个 tag 出现在两个分组里，只应保留一份
        groups: {
          '机场A': [extra, _profile().nodes.first],
          '机场B': [extra],
        },
      );
      // 3 个原始节点 + 1 个新节点
      expect(r.nodeCount, 4);
      expect(r.configJson, contains('新加坡 01'));
    });

    test('显式绑定 {all} 到其他订阅时只使用该订阅的节点', () {
      final t = SubscribeTemplateCatalog.builtIns.firstWhere(
        (x) => x.id == 'grouped',
      );
      const other = ProxyNode(
        tag: '新加坡 01',
        protocol: 'trojan',
        server: 'sg.example.net',
        serverPort: 443,
        outboundConfig: {
          'type': 'trojan',
          'tag': '新加坡 01',
          'server': 'sg.example.net',
          'server_port': 443,
          'password': 'p',
        },
      );
      final r = synth().synthesize(
        template: t,
        profile: _profile(),
        settings: const AppSettings(),
        // groups['all'] 表示用户显式把 {all} 绑到了另一个订阅。
        groups: {
          'all': [other],
        },
      );
      final map = jsonDecode(r.configJson) as Map<String, dynamic>;
      final tags =
          (map['outbounds'] as List).map((e) => e['tag']).toList();

      expect(tags, contains('region-sg'));
      // 当前配置里的三个节点不能被悄悄混入。
      expect(tags, isNot(contains('香港 IEPL 01')));
      expect(tags, isNot(contains('region-hk')));
      expect(r.nodeCount, 1);
      expect(findOutboundGraphIssues(map), isEmpty);
    });

    test('显式绑定 {all} 为空时生成无节点配置而不是回退当前配置', () {
      final t = SubscribeTemplateCatalog.builtIns.firstWhere(
        (x) => x.id == 'grouped',
      );
      final r = synth().synthesize(
        template: t,
        profile: _profile(),
        settings: const AppSettings(),
        groups: const {'all': <ProxyNode>[]},
      );
      final map = jsonDecode(r.configJson) as Map<String, dynamic>;
      final tags =
          (map['outbounds'] as List).map((e) => e['tag']).toList();

      expect(r.nodeCount, 0);
      expect(tags, isNot(contains('region-hk')));
      expect(tags, isNot(contains('香港 IEPL 01')));
      expect(tags, contains('direct'));
      expect(findOutboundGraphIssues(map), isEmpty);
    });

    test('生成的配置能通过真实内核校验', () async {
      final t = SubscribeTemplateCatalog.builtIns.firstWhere(
        (x) => x.id == 'grouped',
      );
      final r = synth().synthesize(
        template: t,
        profile: _profile(),
        settings: const AppSettings(),
        groups: const {},
      );

      // 复用项目自带内核做 check config
      final engine = FfiSingBoxEngine();
      if (!await engine.isAvailable()) return; // 无内核时跳过
      final dir = Directory.systemTemp.createTempSync('sb_grouped_check');
      try {
        await engine.checkConfig(r.configJson, workDir: dir.path);
      } finally {
        dir.deleteSync(recursive: true);
      }
    }, timeout: const Timeout(Duration(seconds: 120)));
  });

  group('旧模板文件迁移', () {
    test('已落盘的模板会补齐缺失的内置项', () async {
      final dir = _tmpDir('grouped_migrate');
      final storage = StorageService(overrideBaseDir: dir);

      // 模拟旧版本：只有 tun-full，没有 grouped
      await storage.saveTemplates([
        const SubscribeTemplate(
          id: 'tun-full',
          name: 'TUN 完整模板（sing-box 1.14）',
          description: '旧版本留下的',
          configJson: '{}',
          isBuiltIn: true,
        ),
        const SubscribeTemplate(
          id: 'my-custom',
          name: '我的自定义模板',
          description: '用户自建，必须保留',
          configJson: '{"outbounds":[]}',
        ),
      ]);

      final loaded = await storage.loadTemplates();
      final ids = loaded.map((t) => t.id).toList();

      expect(ids, contains('grouped'), reason: '新增的内置模板应被补上');
      expect(ids, contains('my-custom'), reason: '用户模板不能丢');
      expect(ids, contains('tun-full'), reason: '原有内置模板要保留');

      // 补全后应已写回磁盘，下次不会重复合并
      final again = await storage.loadTemplates();
      expect(again.length, loaded.length);
    });
  });
}
