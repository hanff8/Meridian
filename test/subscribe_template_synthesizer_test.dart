import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/subscribe_template.dart';
import 'package:meridian/core/config/subscribe_template_synthesizer.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';

String _template(Map<String, dynamic> config) => jsonEncode(config);

ProxyNode _node(
  String tag, {
  Map<String, dynamic>? extra,
}) {
  return ProxyNode(
    tag: tag,
    protocol: 'direct',
    outboundConfig: <String, dynamic>{
      'type': 'direct',
      'tag': tag,
      if (extra != null) ...extra,
    },
  );
}

ProfileEntry _profile(List<ProxyNode> nodes) {
  return ProfileEntry(
    id: 'p1',
    name: '测试订阅',
    kind: ProfileKind.subscription,
    updatedAt: DateTime(2026, 1, 1),
    nodes: nodes,
  );
}

Map<String, dynamic> _config(TemplateSynthesizeResult result) =>
    jsonDecode(result.configJson) as Map<String, dynamic>;

List<Map<String, dynamic>> _outbounds(Map<String, dynamic> config) =>
    (config['outbounds'] as List).cast<Map<String, dynamic>>();

void main() {
  const synthesizer = SubscribeTemplateSynthesizer();
  const settings = AppSettings();

  test('{all} 展开为全部节点并按 tag 去重', () {
    final template = SubscribeTemplate(
      id: 't',
      name: 't',
      description: '',
      configJson: _template({
        'outbounds': [
          {'type': 'selector', 'tag': 'proxy', 'outbounds': ['auto', '{all}']},
          {'type': 'direct', 'tag': 'direct'},
        ],
      }),
    );
    final result = synthesizer.synthesize(
      template: template,
      profile: _profile([
        _node('hk-01'),
        _node('hk-01'),
        _node('jp-01'),
      ]),
      settings: settings,
    );
    final config = _config(result);
    final proxy = _outbounds(config).firstWhere((o) => o['tag'] == 'proxy');

    expect(proxy['outbounds'], ['auto', 'hk-01', 'jp-01']);
    expect(result.nodeCount, 2);
    expect(result.groupTags, ['all']);
    expect(result.warnings, isEmpty);
  });

  test('多订阅分组占位符、include/exlude 过滤与前缀生效', () {
    final template = SubscribeTemplate(
      id: 't',
      name: 't',
      description: '',
      configJson: _template({
        'outbounds': [
          {
            'type': 'selector',
            'tag': 'netflix',
            'outbounds': ['{机场1}', '{机场2|❤️ }'],
            'filter': [
              {'action': 'include', 'keywords': ['sg', '台湾']},
              {
                'action': 'exlude',
                'keywords': ['ˣ²'],
                'for': ['机场1'],
              },
            ],
          },
        ],
      }),
    );
    final result = synthesizer.synthesize(
      template: template,
      profile: _profile(const []),
      settings: settings,
      groups: {
        '机场1': [
          _node('sg-01'),
          _node('台湾ˣ²'),
          _node('us-01'),
        ],
        '机场2': [
          _node('sg-02'),
          _node('jp-01'),
        ],
      },
    );
    final config = _config(result);
    final netflix = _outbounds(config).firstWhere((o) => o['tag'] == 'netflix');

    expect(netflix['outbounds'], ['sg-01', '❤️ sg-02']);
    expect(netflix.containsKey('filter'), isFalse);
    expect(result.groupTags, ['机场1', '机场2']);
    expect(
      _outbounds(config).map((o) => o['tag']),
      containsAll(['sg-01', '台湾ˣ²', 'us-01', '❤️ sg-02', '❤️ jp-01']),
    );
  });

  test('auto_set_outbounds_dns 从 route.rules 派生 dns.rules 并去重', () {
    final template = SubscribeTemplate(
      id: 't',
      name: 't',
      description: '',
      configJson: _template({
        'dns': {
          'servers': [
            {
              'type': 'https',
              'tag': 'remote_cf',
              'server': '1.0.0.1',
              'tls': {'enabled': true},
            },
            {'type': 'udp', 'tag': 'local', 'server': '114.114.114.114'},
          ],
          'rules': [
            {'clash_mode': 'direct', 'server': 'local'},
          ],
        },
        'outbounds': [
          {'type': 'selector', 'tag': 'proxy', 'outbounds': ['{all}']},
          {'type': 'direct', 'tag': 'direct'},
        ],
        'route': {
          'rules': [
            {'domain_suffix': ['google.com'], 'outbound': 'proxy'},
            {'domain_suffix': ['google.com'], 'outbound': 'proxy'},
            {'clash_mode': 'direct', 'outbound': 'direct'},
            {'protocol': 'dns', 'outbound': 'dns-out'},
          ],
          'final': 'proxy',
        },
        'providers': {
          'auto_set_outbounds_dns': {'proxy': 'remote_cf', 'direct': 'local'},
        },
      }),
    );
    final result = synthesizer.synthesize(
      template: template,
      profile: _profile([_node('hk-01')]),
      settings: settings,
    );
    final config = _config(result);
    final dns = config['dns'] as Map<String, dynamic>;
    final dnsRules = (dns['rules'] as List).cast<Map<String, dynamic>>();
    final dnsServers = (dns['servers'] as List).cast<Map<String, dynamic>>();
    final googleRules = dnsRules.where(
      (rule) => rule['domain_suffix']?.toString() == '[google.com]',
    );

    expect(googleRules.length, 1);
    expect(googleRules.single['server'], 'proxy_dns');
    expect(
      dnsRules.any((rule) =>
          rule['clash_mode'] == 'direct' && rule['server'] == 'local'),
      isTrue,
    );
    expect(dnsRules.any((rule) => rule['protocol'] == 'dns'), isFalse);
    expect(
      dnsServers.any((server) =>
          server['tag'] == 'proxy_dns' &&
          server['detour'] == 'proxy' &&
          server['type'] == 'https'),
      isTrue,
    );
    expect(config.containsKey('providers'), isFalse);
  });

  test('auto_set_outbounds_dns 不为空的 direct 出站生成 detour', () {
    // 模板把 direct 出站命名为「直连」，规则直接指向它。内核会拒绝
    // detour 指向空 direct 出站的 DNS server，所以派生出的 DNS 不写 detour；
    // 带 bind_interface 的 direct 出站则保留 detour。
    SubscribeTemplate build(Map<String, dynamic> directOutbound) {
      return SubscribeTemplate(
        id: 't',
        name: 't',
        description: '',
        configJson: _template({
          'dns': {
            'servers': [
              {
                'type': 'https',
                'tag': 'remote_cf',
                'server': '1.0.0.1',
                'tls': {'enabled': true},
                'detour': 'proxy',
              },
              {'type': 'udp', 'tag': 'local', 'server': '114.114.114.114'},
            ],
            'rules': [
              {'clash_mode': 'direct', 'server': 'local'},
            ],
          },
          'outbounds': [
            {'type': 'selector', 'tag': 'proxy', 'outbounds': ['{all}']},
            directOutbound,
          ],
          'route': {
            'rules': [
              {'domain_suffix': ['google.com'], 'outbound': '直连'},
              {'domain_suffix': ['github.com'], 'outbound': 'proxy'},
            ],
            'final': 'proxy',
          },
          'providers': {
            'auto_set_outbounds_dns': {'proxy': 'remote_cf', 'direct': 'local'},
          },
        }),
      );
    }

    Map<String, dynamic> generatedServer(
      TemplateSynthesizeResult result,
      String tag,
    ) {
      final servers = (_config(result)['dns'] as Map)['servers'] as List;
      return servers
          .cast<Map<String, dynamic>>()
          .firstWhere((s) => s['tag'] == tag);
    }

    final empty = synthesizer.synthesize(
      template: build({'type': 'direct', 'tag': '直连'}),
      profile: _profile([_node('hk-01')]),
      settings: settings,
    );
    final emptyServer = generatedServer(empty, '直连_dns');
    expect(emptyServer.containsKey('detour'), isFalse);
    expect(generatedServer(empty, 'proxy_dns')['detour'], 'proxy');

    final bound = synthesizer.synthesize(
      template: build({
        'type': 'direct',
        'tag': '直连',
        'bind_interface': 'en0',
      }),
      profile: _profile([_node('hk-01')]),
      settings: settings,
    );
    expect(generatedServer(bound, '直连_dns')['detour'], '直连');
  });

  test('clash_api 使用 AppSettings 覆盖并保留模板其他字段', () {
    final customSettings = AppSettings(
      clashApiPort: 20123,
      clashApiSecret: 'unit-test-secret',
      routingMode: RoutingMode.global,
    );
    final template = SubscribeTemplate(
      id: 't',
      name: 't',
      description: '',
      configJson: _template({
        'experimental': {
          'clash_api': {
            'external_controller': '127.0.0.1:9090',
            'external_ui': 'ui',
            'secret': 'old',
            'default_mode': 'rule',
            'store_selected': true,
          },
        },
      }),
    );
    final config = _config(
      synthesizer.synthesize(
        template: template,
        profile: _profile(const []),
        settings: customSettings,
      ),
    );
    final api = ((config['experimental'] as Map)['clash_api'] as Map)
        .cast<String, dynamic>();

    expect(api['external_controller'], '127.0.0.1:20123');
    expect(api['secret'], 'unit-test-secret');
    expect(api['default_mode'], 'global');
    expect(api['external_ui'], 'ui');
    expect(api['store_selected'], isTrue);
  });

  test('非法模板 JSON 抛出中文 FormatException', () {
    const template = SubscribeTemplate(
      id: 'bad',
      name: 'bad',
      description: '',
      configJson: '{ not json',
    );
    expect(
      () => synthesizer.synthesize(
        template: template,
        profile: _profile(const []),
        settings: settings,
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('订阅模板'),
        ),
      ),
    );
  });

  test('未知占位符被移除并记录 warning', () {
    final template = SubscribeTemplate(
      id: 't',
      name: 't',
      description: '',
      configJson: _template({
        'outbounds': [
          {
            'type': 'selector',
            'tag': 'proxy',
            'outbounds': ['{不存在}', 'direct'],
          },
        ],
      }),
    );
    final result = synthesizer.synthesize(
      template: template,
      profile: _profile(const []),
      settings: settings,
    );
    final proxy = _outbounds(_config(result))
        .firstWhere((outbound) => outbound['tag'] == 'proxy');

    expect(proxy['outbounds'], ['direct']);
    expect(
      result.warnings.any((warning) => warning.contains('未知占位符')),
      isTrue,
    );
  });

  test('已知分组为空时保留原占位符并给出 warning', () {
    final template = SubscribeTemplate(
      id: 't',
      name: 't',
      description: '',
      configJson: _template({
        'outbounds': [
          {
            'type': 'selector',
            'tag': 'proxy',
            'outbounds': ['{empty}'],
          },
        ],
      }),
    );
    final result = synthesizer.synthesize(
      template: template,
      profile: _profile(const []),
      settings: settings,
      groups: {'empty': const []},
    );
    final proxy = _outbounds(_config(result))
        .firstWhere((outbound) => outbound['tag'] == 'proxy');

    expect(proxy['outbounds'], ['{empty}']);
    expect(
      result.warnings.any((warning) => warning.contains('展开后为空')),
      isTrue,
    );
  });

  test('未修改的上游模板片段被归一化为 sing-box 1.14 字段', () {
    final template = SubscribeTemplate(
      id: 'legacy',
      name: 'legacy',
      description: '',
      configJson: _template({
        'dns': {
          'servers': [
            {
              'tag': 'remote_cf',
              'address': 'https://1.0.0.1/dns-query',
              'strategy': 'prefer_ipv4',
            },
            {
              'tag': 'nodedns',
              'address': 'https://doh.pub/dns-query',
              'address_resolver': 'local',
              'address_strategy': 'prefer_ipv4',
              'detour': 'direct',
            },
            {'tag': 'local', 'address': '114.114.114.114', 'detour': 'direct'},
            {'tag': 'block', 'address': 'rcode://success'},
          ],
          'rules': [
            {'outbound': ['any'], 'server': 'nodedns'},
            {'outbound': ['nodedns'], 'server': 'local'},
          ],
        },
        'inbounds': [
          {
            'type': 'tun',
            'inet4_address': '172.19.0.1/30',
            'auto_route': true,
            'strict_route': false,
            'sniff': true,
          },
        ],
        'outbounds': [
          {
            'type': 'selector',
            'tag': 'proxy',
            'outbounds': ['auto', '{all}'],
          },
          {'type': 'direct', 'tag': 'direct'},
        ],
        'route': {
          'rules': [
            {'clash_mode': 'direct', 'outbound': 'direct'},
          ],
          'final': 'proxy',
        },
        'providers': {
          'auto_set_outbounds_dns': {'proxy': 'remote_cf', 'direct': 'local'},
        },
      }),
    );
    final result = synthesizer.synthesize(
      template: template,
      profile: _profile([_node('hk-01')]),
      // 入站由 App 设置统一覆盖，开启 TUN 才能校验旧字段归一化后的结果。
      settings: const AppSettings(tunEnabled: true),
    );
    final config = _config(result);
    final dns = config['dns'] as Map<String, dynamic>;
    final servers = (dns['servers'] as List).cast<Map<String, dynamic>>();
    final remote = servers.firstWhere((s) => s['tag'] == 'remote_cf');
    final nodeDns = servers.firstWhere((s) => s['tag'] == 'nodedns');
    final dnsRules = (dns['rules'] as List).cast<Map<String, dynamic>>();
    final inbounds = (config['inbounds'] as List).cast<Map<String, dynamic>>();
    final tun = inbounds.firstWhere((i) => i['type'] == 'tun');

    expect(result.configJson.contains('inet4_address'), isFalse);
    expect(result.configJson.contains('address_resolver'), isFalse);
    expect(remote.containsKey('address'), isFalse);
    expect(remote['type'], 'https');
    expect(remote['server'], '1.0.0.1');
    expect(remote['path'], '/dns-query');
    expect((remote['tls'] as Map)['server_name'], '1.0.0.1');
    expect(nodeDns['domain_resolver'], 'local');
    expect(dnsRules.any((rule) => rule['server'] == 'nodedns'), isTrue);
    expect(tun['address'], contains('172.19.0.1/30'));
    expect(
      result.warnings.any((warning) => warning.contains('旧格式归一化')),
      isTrue,
    );
  });

  test('extractPlaceholders 识别节点组占位符并包含 {all}', () {
    final template = SubscribeTemplateCatalog.byId('tun-full');
    expect(template, isNotNull);
    final keys = SubscribeTemplateSynthesizer.extractPlaceholders(
      template!.configJson,
    );

    // {all} 现在是可显示、可绑定的变量，顺序按模板里首次出现的位置。
    expect(keys, ['all', '机场1', '机场2']);
  });

  test('extractPlaceholders 对分组增强模板返回 {all}', () {
    final template = SubscribeTemplateCatalog.byId('grouped');
    expect(template, isNotNull);
    expect(
      SubscribeTemplateSynthesizer.extractPlaceholders(template!.configJson),
      ['all'],
    );
  });

  test('extractPlaceholders 对规则精简模板也包含 {all}', () {
    final template = SubscribeTemplateCatalog.byId('rule-lite');
    expect(template, isNotNull);
    expect(
      SubscribeTemplateSynthesizer.extractPlaceholders(template!.configJson),
      contains('all'),
    );
  });

  test('extractPlaceholders 大小写不敏感去重', () {
    final keys = SubscribeTemplateSynthesizer.extractPlaceholders(
      '{"outbounds":[{"outbounds":["{all}","{All}","{机场1}"]}]}',
    );
    expect(keys, ['all', '机场1']);
  });

  test('显式绑定 groups[all] 时 {all} 只使用绑定的节点', () {
    final template = SubscribeTemplate(
      id: 't',
      name: 't',
      description: '',
      configJson: _template({
        'outbounds': [
          {'type': 'selector', 'tag': 'proxy', 'outbounds': ['{all}']},
          {'type': 'direct', 'tag': 'direct'},
        ],
      }),
    );
    final result = synthesizer.synthesize(
      template: template,
      profile: _profile([_node('hk-01')]),
      settings: settings,
      // 用户把 {all} 绑到了另一个订阅：不能再混入当前配置的节点。
      groups: {
        'all': [_node('jp-01')],
      },
    );
    final config = _config(result);
    final proxy = _outbounds(config)
        .firstWhere((outbound) => outbound['tag'] == 'proxy');

    expect(proxy['outbounds'], ['jp-01']);
    // 当前配置的节点仍会作为出站追加，但不应进入 {all} 的展开结果。
    expect(
      _outbounds(config).map((outbound) => outbound['tag']),
      contains('hk-01'),
    );
  });

  test('groups 非空且没有 all 键时 {all} 仍汇总全部节点', () {
    final template = SubscribeTemplate(
      id: 't',
      name: 't',
      description: '',
      configJson: _template({
        'outbounds': [
          {'type': 'selector', 'tag': 'proxy', 'outbounds': ['{all}']},
          {'type': 'direct', 'tag': 'direct'},
        ],
      }),
    );
    final hk = _node('hk-01');
    final jp = _node('jp-01');
    final result = synthesizer.synthesize(
      template: template,
      profile: _profile([hk]),
      settings: settings,
      // 页面按订阅前缀分组时没有显式的 all 键。
      groups: {
        '默认分组': [hk],
        '机场1': [jp],
      },
    );
    final proxy = _outbounds(_config(result))
        .firstWhere((outbound) => outbound['tag'] == 'proxy');

    expect(proxy['outbounds'], ['hk-01', 'jp-01']);
    expect(
      result.warnings.any((warning) => warning.contains('未知占位符')),
      isFalse,
    );
  });

  test('文本型变量替换字符串占位符，节点组占位符不受影响', () {
    final template = SubscribeTemplate(
      id: 't',
      name: 't',
      description: '',
      configJson: _template({
        'dns': {
          'servers': [
            {'type': 'udp', 'tag': 'custom', 'server': '{custom_dns}'},
          ],
          'final': 'custom',
        },
        'outbounds': [
          {'type': 'selector', 'tag': 'proxy', 'outbounds': ['{机场1}']},
          {'type': 'direct', 'tag': 'direct'},
        ],
      }),
    );
    final result = synthesizer.synthesize(
      template: template,
      profile: _profile(const []),
      settings: settings,
      groups: {
        '机场1': [_node('hk-01')],
      },
      customTextVariables: {'custom_dns': '9.9.9.9'},
    );
    final config = _config(result);
    final servers = ((config['dns'] as Map)['servers'] as List)
        .cast<Map<String, dynamic>>();
    final proxy = _outbounds(config)
        .firstWhere((outbound) => outbound['tag'] == 'proxy');

    expect(servers.firstWhere((s) => s['tag'] == 'custom')['server'], '9.9.9.9');
    expect(proxy['outbounds'], ['hk-01']);
    expect(result.warnings.any((w) => w.contains('未知占位符')), isFalse);
  });

  test('内置模板至少两个且 JSON 合法', () {
    expect(SubscribeTemplateCatalog.builtIns.length, greaterThanOrEqualTo(2));
    for (final id in ['tun-full', 'rule-lite']) {
      final template = SubscribeTemplateCatalog.byId(id);
      expect(template, isNotNull);
      expect(template!.isBuiltIn, isTrue);
      expect(() => jsonDecode(template.configJson), returnsNormally);
    }
    expect(SubscribeTemplateCatalog.byId('does-not-exist'), isNull);
  });

  test('extractPlaceholders 全量扫描嵌套 JSON 节点、嵌入文本与特殊字符且不误判 JSON 花括号', () {
    final json = _template({
      'dns': {
        'servers': [
          {
            'type': 'https',
            'tag': 'doh',
            'server': 'https://{doh.host}:{doh_port}/dns-query',
            'headers': {
              '{header_key}': 'Bearer {auth token}',
            },
          },
        ],
      },
      'inbounds': [
        {'type': 'mixed', 'tag': 'prefix-{in-tag}-suffix'},
      ],
      'outbounds': [
        {
          'type': 'selector',
          'tag': 'proxy',
          'outbounds': [
            '{all}',
            '{ALL}',
            '{Default}',
            '{默认}',
            '{all|❤️ }',
            '{机场1|❤️ }',
            '{my var}',
            '{sub/hk}',
            '{🚀 节点}',
            '{123}',
            '{sub_1}',
            '{"quoted"}',
            '{}',
            '{   }',
            '{|prefix}',
          ],
        },
      ],
      'route': {
        'rules': [
          {
            'domain': ['{a}/{b}', '{host:port}'],
            'outbound': 'proxy',
          },
        ],
      },
      'experimental': {
        'cache_file': {'path': '{cache_dir}/cache.db'},
      },
      'ntp': {'enabled': true, 'server': '{ntp_server}'},
    });

    final keys = SubscribeTemplateSynthesizer.extractPlaceholders(json);

    expect(
      keys,
      [
        'doh.host',
        'doh_port',
        'header_key',
        'auth token',
        'in-tag',
        'all',
        'Default',
        '默认',
        '机场1',
        'my var',
        'sub/hk',
        '🚀 节点',
        '123',
        'sub_1',
        '"quoted"',
        'a',
        'b',
        'host:port',
        'cache_dir',
        'ntp_server',
      ],
    );
    // 同一模板文本再次扫描命中缓存，返回同一只读列表实例。
    final again = SubscribeTemplateSynthesizer.extractPlaceholders(json);
    expect(identical(keys, again), isTrue);
  });

  test('extractPlaceholders 支持 JSON Unicode 转义与非法 JSON 回退扫描', () {
    const unicodeTemplate =
        r'{"dns":{"server":"\u007buni_dns\u007d","tag":"{\u673a\u573a1}"}}';
    expect(
      SubscribeTemplateSynthesizer.extractPlaceholders(unicodeTemplate),
      ['uni_dns', '机场1'],
    );

    const draftWithComment = '''
{
  // 非严格 JSON 草稿，回退正则扫描仍应跳过 JSON 对象花括号
  "outbounds": [
    {"type": "selector", "tag": "proxy", "outbounds": ["{机场A|⚡ }", "{my_var}", "{all}"]}
  ],
  "dns": {"server": "https://{dns_host}/dns-query"}
}
''';
    expect(
      SubscribeTemplateSynthesizer.extractPlaceholders(draftWithComment),
      ['机场A', 'my_var', 'all', 'dns_host'],
    );
  });

  test('文本变量支持嵌入文本、内部空白、|后缀、JSON 键名且避免二次替换', () {
    final template = SubscribeTemplate(
      id: 't',
      name: 't',
      description: '',
      configJson: _template({
        'dns': {
          'servers': [
            {
              'type': 'https',
              'tag': 'doh',
              'server': '{ doh_host }',
              'path': '/{doh_path|default}',
              'headers': {'{hdr_key}': 'v={a}/{b}'},
            },
          ],
          'final': 'doh',
        },
        'outbounds': [
          {
            'type': 'selector',
            'tag': 'proxy',
            'outbounds': ['{ALL}', '{机场1|❤️ }'],
          },
          {'type': 'direct', 'tag': 'direct'},
        ],
        'ntp': {'enabled': true, 'server': '{ntp_host}'},
      }),
    );

    final result = synthesizer.synthesize(
      template: template,
      profile: _profile([_node('hk-01')]),
      settings: settings,
      groups: {
        '机场1': [_node('sg-01')],
      },
      customTextVariables: {
        'doh_host': 'dns.example.com',
        'doh_path': 'custom-query',
        'hdr_key': 'X-Token',
        // {a} 的值里含 {b}，单趟替换不应把 {a} 的结果再替换一次。
        'a': 'literal-{b}',
        'b': 'second',
        'ntp_host': 'time.cloudflare.com',
      },
    );

    final config = _config(result);
    final dnsServers =
        ((config['dns'] as Map)['servers'] as List).cast<Map<String, dynamic>>();
    final doh = dnsServers.firstWhere((s) => s['tag'] == 'doh');
    final proxy = _outbounds(config).firstWhere((o) => o['tag'] == 'proxy');

    expect(doh['server'], 'dns.example.com');
    expect(doh['path'], '/custom-query');
    expect((doh['headers'] as Map)['X-Token'], 'v=literal-{b}/second');
    expect((config['ntp'] as Map)['server'], 'time.cloudflare.com');
    expect(proxy['outbounds'], containsAll(['hk-01', '❤️ sg-01']));
    expect(result.warnings.any((w) => w.contains('未知占位符')), isFalse);
  });
}
