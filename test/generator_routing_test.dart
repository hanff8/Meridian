import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/config/config_compatibility.dart';
import 'package:meridian/core/config/config_document.dart';
import 'package:meridian/core/config/config_generator.dart';
import 'package:meridian/core/config/dns_route_builder.dart';
import 'package:meridian/core/engine/ffi_engine.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/config_generator_recipe.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';

const _overlap = 'video.example.cn';
const _unknown = 'unlisted.test';
const _custom = CustomGeneratorGroup(
  id: 'special',
  tag: 'special',
  domainSuffixes: ['example.cn', 'special.test', 'google.com', 'lan'],
);
final _local = InternetAddress.loopbackIPv4;

ProfileEntry _profile({String host = 'edge.google.com', int port = 8080}) =>
    ProfileEntry(
      id: 'fixture',
      name: 'fixture',
      kind: ProfileKind.subscription,
      updatedAt: DateTime(2026),
      nodes: [
        ProxyNode(
          tag: 'test-node',
          protocol: 'http',
          server: host,
          serverPort: port,
          outboundConfig: {
            'type': 'http',
            'tag': 'test-node',
            'server': host,
            'server_port': port,
          },
        ),
      ],
    );

Map<String, dynamic> _generate(
  ConfigGeneratorRecipe recipe, {
  AppSettings settings = const AppSettings(),
  ProfileEntry? profile,
  bool empty = false,
}) {
  final result = const ConfigGenerator().generate(
    recipe: recipe,
    settings: settings,
    profiles: empty ? [] : [profile ?? _profile()],
  );
  ConfigDocument.parse(result.configJson).validate();
  return result.configMap;
}

// 只解释用例涉及的条件。用首条终止规则的结果断言，避免只检查两条规则的下标。
String _first(
  Map block,
  String host, {
  bool dns = false,
  String query = 'A',
  String mode = 'rule',
  bool private = false,
  String protocol = 'http',
  Set<String> sets = const {},
}) {
  for (final rule in (block['rules'] as List).cast<Map>()) {
    if (rule.containsKey('clash_mode') && rule['clash_mode'] != mode) continue;
    if (rule.containsKey('protocol') && rule['protocol'] != protocol) continue;
    if (rule['ip_is_private'] == true && !private) continue;
    if (rule.containsKey('ip_cidr')) continue; // 样本仅用域名和私网标志。
    if (rule.containsKey('domain') &&
        !(rule['domain'] as List).contains(host)) {
      continue;
    }
    if (rule.containsKey('domain_suffix') &&
        !(rule['domain_suffix'] as List).cast<String>().any(
          (s) => host == s || host.endsWith(s.startsWith('.') ? s : '.$s'),
        )) {
      continue;
    }
    if (rule.containsKey('rule_set') && !sets.contains(rule['rule_set'])) {
      continue;
    }
    if (rule.containsKey('query_type') &&
        !(rule['query_type'] as List).contains(query)) {
      continue;
    }
    final action = rule['action'] ?? 'route';
    if (const [
      'sniff',
      'route-options',
      'resolve',
      'evaluate',
    ].contains(action)) {
      continue;
    }
    return action == 'route'
        ? rule[dns ? 'server' : 'outbound'] as String
        : action as String;
  }
  return block['final'] as String;
}

void main() {
  for (final policy in GeneratorFinalPolicy.values) {
    final direct = policy == GeneratorFinalPolicy.direct;
    final recipe = ConfigGeneratorCatalog.tunGrouped.copyWith(
      finalPolicy: policy,
      customGroups: const [_custom],
      blockAds: true,
    );
    test('${policy.id} · 离线规则的首次终止匹配、私网、Clash 与兜底', () {
      final cfg = _generate(recipe);
      final dns = cfg['dns'] as Map;
      final route = cfg['route'] as Map;
      expect((route['rules'] as List).take(3), [
        {'action': 'sniff'},
        {'protocol': 'dns', 'action': 'hijack-dns'},
        {'ip_is_private': true, 'outbound': 'direct'},
      ]);
      expect(
        _first(route, _unknown, protocol: 'dns', private: true),
        'hijack-dns',
      );
      expect(_first(route, _unknown, private: true, mode: 'global'), 'direct');
      expect(_first(route, 'github.com', mode: 'direct'), 'direct');
      expect(
        _first(dns, 'edge.google.com', dns: true, mode: 'global'),
        direct ? 'dns-direct' : 'dns-remote',
      );
      expect(_first(dns, 'sub.edge.google.com', dns: true), 'dns-remote');
      expect(route['default_domain_resolver'], 'dns-direct');
      if (!direct) {
        final dnsRules = (dns['rules'] as List).cast<Map>();
        expect(
          dnsRules.any(
            (r) =>
                r['domain'] is List &&
                (r['domain'] as List).contains('edge.google.com'),
          ),
          isFalse,
          reason: '白名单模式不应再输出代理节点域名引导 DNS 规则',
        );
      }
      final fallback = switch (policy) {
        GeneratorFinalPolicy.direct => 'direct',
        GeneratorFinalPolicy.proxy => 'connect',
        GeneratorFinalPolicy.selector => 'final',
      };
      for (final (host, server, outbound) in [
        (
          _overlap,
          direct ? 'dns-remote' : 'dns-direct',
          direct ? 'special' : 'direct',
        ),
        ('special.test', 'dns-remote', 'special'),
        ('www.google.com', 'dns-remote', 'special'),
        ('github.com', 'dns-remote', 'app-dev'),
        ('ad.qq.com', 'reject', 'reject'),
        ('ads.youtube.com', 'reject', 'reject'),
        ('router.lan', 'dns-local', 'direct'),
        ('office.internal', 'dns-local', 'direct'),
        ('mail.qq.com', 'dns-direct', 'direct'),
        (_unknown, direct ? 'dns-direct' : 'dns-remote', fallback),
      ]) {
        expect(_first(dns, host, dns: true), server, reason: host);
        expect(_first(route, host), outbound, reason: host);
      }
    });

    test('${policy.id} · 国内外规则集重叠、应用重叠与 FakeIP', () {
      final cfg = _generate(
        recipe.copyWith(
          ruleSource: GeneratorRuleSource.srsRuleSets,
          enableFakeIp: true,
        ),
      );
      final dns = cfg['dns'] as Map;
      final route = cfg['route'] as Map;
      const both = {'geosite-cn', 'geosite-geolocation-!cn'};
      for (final (host, proxy) in [
        (_unknown, 'connect'),
        ('github.com', 'app-dev'),
        (_overlap, 'special'),
      ]) {
        expect(_first(route, host, sets: both), direct ? proxy : 'direct');
        expect(
          _first(dns, host, dns: true, sets: both),
          direct ? 'dns-fakeip' : 'dns-direct',
        );
        expect(
          _first(dns, host, dns: true, sets: both, query: 'TXT'),
          direct ? 'dns-remote' : 'dns-direct',
        );
      }
      expect(
        _first(dns, _unknown, dns: true),
        direct ? 'dns-direct' : 'dns-fakeip',
      );
      expect(
        _first(dns, _unknown, dns: true, query: 'TXT'),
        direct ? 'dns-direct' : 'dns-remote',
      );
      expect(
        _first(dns, 'edge.google.com', dns: true),
        direct ? 'dns-direct' : 'dns-fakeip',
      );
      expect(_first(dns, 'router.local', dns: true), 'dns-local');
      expect(_first(route, 'router.local', sets: both), 'direct');
    });

    test('${policy.id} · 用户动作、手动顺序、关闭绕过与高级 JSON', () {
      const settings = AppSettings(
        dnsRules: [
          DnsRule(
            id: 'prepare',
            domains: [_overlap],
            action: DnsRuleAction.routeOptions,
            disableCache: true,
          ),
          DnsRule(
            id: 'dns-cn-direct',
            domains: [_overlap],
            server: 'dns-local',
          ),
          DnsRule(id: 'last', domains: [_overlap], server: 'dns-direct'),
        ],
        routeRules: [
          RouteRule(
            id: 'prepare',
            domains: [_overlap],
            action: RouteRuleAction.resolve,
          ),
          RouteRule(
            id: 'route-cn-direct',
            domains: [_overlap],
            action: RouteRuleAction.reject,
          ),
          RouteRule(id: 'last', domains: [_overlap], outbound: 'direct'),
        ],
      );
      final cfg = _generate(recipe, settings: settings);
      expect(_first(cfg['dns'], _overlap, dns: true), 'dns-local');
      expect(_first(cfg['route'], _overlap), 'reject');
      expect(
        (cfg['route']['rules'] as List)
            .where((r) => r['domain'] != null)
            .map((r) => r['action'] ?? 'route'),
        ['resolve', 'reject', 'route'],
      );
      expect(
        (cfg['dns']['rules'] as List)
            .where((r) => r['domain']?.contains(_overlap) == true)
            .map((r) => r['action'] ?? r['server']),
        ['route-options', 'dns-local', 'dns-direct'],
      );
      final bypassOff = _generate(recipe.copyWith(bypassLanAndChina: false));
      expect(_first(bypassOff['route'], _overlap), 'special');
      expect(_first(bypassOff['dns'], _overlap, dns: true), 'dns-remote');
      const patch = {
        'dns': {
          'rules': [
            {'server': 'dns-direct'},
            {'server': 'dns-remote'},
          ],
          'final': 'dns-local',
        },
        'route': {
          'rules': [
            {'outbound': 'connect'},
            {'outbound': 'direct'},
          ],
          'final': 'direct',
        },
      };
      final overridden = _generate(recipe.copyWith(overrides: patch));
      for (final key in patch.keys) {
        for (final field in ['rules', 'final']) {
          expect(overridden[key][field], patch[key]![field]);
        }
      }
    });

    test('${policy.id} · 零节点、禁用 DNS 和旧方案', () {
      final old = ConfigGeneratorRecipe.fromJson({'finalPolicy': policy.id});
      expect(old.finalPolicy, policy);
      final empty = _generate(recipe.copyWith(enableFakeIp: true), empty: true);
      expect(empty['dns']['final'], 'dns-direct');
      expect(_first(empty['dns'], _unknown, dns: true), 'dns-direct');
      expect(jsonEncode(empty['dns']['rules']), isNot(contains('dns-remote')));
      final noDns = _generate(recipe.copyWith(enableDns: false));
      expect(noDns.containsKey('dns'), isFalse);
      expect(noDns['route'].containsKey('default_domain_resolver'), isFalse);
    });
  }
  test('旧方案缺少 finalPolicy 时保留独立 final 和 connect 默认成员', () {
    final old = ConfigGeneratorRecipe.fromJson(
      ConfigGeneratorCatalog.tunGrouped.toJson()..remove('finalPolicy'),
    );
    final config = _generate(old);
    expect(config['route']['final'], 'final');
    expect(
      (config['outbounds'] as List).firstWhere(
        (item) => item['tag'] == 'final',
      )['default'],
      'connect',
    );
  });

  for (final mode in [
    GeneratorFinalPolicy.proxy,
    GeneratorFinalPolicy.direct,
  ]) {
    test('真实内核 ${mode.id} · 重叠域名及未命中域名的 DNS 回答与 TCP 去向', () async {
      await _verifyCore(mode);
    });
  }
}

// 在回环上运行两台 TCP 接收端。直连接收端由 dns-direct 解析到本机，
// HTTP 代理端本地应答 CONNECT 和隧道内的 GET，不向公网转发。
Future<void> _verifyCore(GeneratorFinalPolicy mode) async {
  final engine = FfiSingBoxEngine();
  expect(await engine.isAvailable(), isTrue);
  expect(await engine.getCoreVersion(), ConfigCompatibility.bundledVersion);
  final cwd = Directory.current;
  final dir = await Directory.systemTemp.createTemp('meridian-split-');
  final direct = await ServerSocket.bind(_local, 0);
  final proxy = await ServerSocket.bind(_local, 0);
  final hosts = [_overlap, _unknown];
  for (final server in [direct, proxy]) {
    server.listen((socket) async {
      try {
        var handshake = server == proxy;
        var request = '';
        await for (final chunk in ascii.decoder.bind(socket)) {
          request += chunk;
          if (!request.contains('\r\n\r\n')) continue;
          if (handshake) {
            expect(request, startsWith('CONNECT '));
            socket.write('HTTP/1.1 200 Connection Established\r\n\r\n');
            await socket.flush();
            request = '';
            handshake = false;
            continue;
          }
          expect(request, startsWith('GET / '));
          final body = server == direct ? 'direct' : 'proxy';
          socket.write(
            'HTTP/1.1 200 OK\r\nContent-Length: ${body.length}\r\nConnection: close\r\n\r\n$body',
          );
          await socket.flush();
          await socket.close();
          break;
        }
      } finally {
        socket.destroy();
      }
    });
  }
  final dnsSocket = await RawDatagramSocket.bind(_local, 0);
  final dnsPort = dnsSocket.port;
  dnsSocket.close();
  final listeners = <String, ServerSocket>{
    for (final host in hosts) host: await ServerSocket.bind(_local, 0),
  };
  final ports = listeners.map((host, socket) => MapEntry(host, socket.port));
  for (final socket in listeners.values) {
    await socket.close();
  }
  try {
    final config = _generate(
      ConfigGeneratorCatalog.ruleLite.copyWith(
        finalPolicy: mode,
        enableAutoGroup: false,
        customGroups: const [_custom],
        overrides: {
          // 仅替换测试端点。dns.rules、route.rules、final 和选择器均使用生成结果。
          'experimental': null,
          'dns': {
            'servers': [
              for (final tag in ['dns-direct', 'dns-remote', 'dns-local'])
                {
                  'type': 'hosts',
                  'tag': tag,
                  'predefined': {
                    for (final host in hosts)
                      host: tag == 'dns-remote' ? '127.0.0.2' : '127.0.0.1',
                  },
                },
            ],
          },
          'inbounds': [
            {
              'type': 'direct',
              'network': 'udp',
              'tag': 'dns-in',
              'listen': '127.0.0.1',
              'listen_port': dnsPort,
              'override_address': '127.0.0.1',
              'override_port': 53,
            },
            for (final host in hosts)
              {
                'type': 'direct',
                'network': 'tcp',
                'tag': host,
                'listen': '127.0.0.1',
                'listen_port': ports[host],
                'override_address': host,
                'override_port': direct.port,
              },
          ],
        },
      ),
      profile: _profile(host: '127.0.0.1', port: proxy.port),
    );
    final json = jsonEncode(config);
    await engine.checkConfig(json, workDir: dir.path);
    await engine.start(json, workDir: dir.path);
    for (final host in hosts) {
      final viaProxy = host == _overlap
          ? mode == GeneratorFinalPolicy.direct
          : mode == GeneratorFinalPolicy.proxy;
      expect(
        await _queryA(host, dnsPort),
        viaProxy ? '127.0.0.2' : '127.0.0.1',
        reason: host,
      );
      final client = await Socket.connect(_local, ports[host]!);
      try {
        client.write(
          'GET / HTTP/1.1\r\nHost: $host\r\nConnection: close\r\n\r\n',
        );
        await client.flush();
        expect(
          await ascii.decoder
              .bind(client)
              .join()
              .timeout(const Duration(seconds: 4)),
          endsWith(viaProxy ? '\r\n\r\nproxy' : '\r\n\r\ndirect'),
          reason: host,
        );
      } finally {
        client.destroy();
      }
    }
  } finally {
    await engine.stop();
    await direct.close();
    await proxy.close();
    Directory.current = cwd;
    await dir.delete(recursive: true);
  }
}

Future<String> _queryA(String host, int port) async {
  final socket = await RawDatagramSocket.bind(_local, 0);
  try {
    socket.send(
      [
        0x41,
        0x42,
        1,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        0,
        for (final label in host.split('.')) ...[
          label.length,
          ...ascii.encode(label),
        ],
        0,
        0,
        1,
        0,
        1,
      ],
      _local,
      port,
    );
    final reply = await socket
        .where((event) => event == RawSocketEvent.read)
        .map((_) => socket.receive()!)
        .first
        .timeout(const Duration(seconds: 4));
    expect(reply.data.take(2), [0x41, 0x42]);
    expect(reply.data[3] & 15, 0, reason: 'DNS rcode');
    expect(reply.data.sublist(4, 8), [0, 1, 0, 1], reason: '一条问题及一条回答');
    return reply.data.sublist(reply.data.length - 4).join('.');
  } finally {
    socket.close();
  }
}
