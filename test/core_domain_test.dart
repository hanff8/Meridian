import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/parser/share_uri_parser.dart';

void main() {
  group('ShareUriParser', () {
    test('parses native sing-box JSON outbounds into nodes', () {
      final json = jsonEncode({
        'outbounds': [
          {
            'type': 'vless',
            'tag': 'jp-01',
            'server': 'jp.example.com',
            'server_port': 443,
            'uuid': 'b831381d-6324-4d53-ad4f-8cda48b30811',
            'tls': {'enabled': true, 'server_name': 'jp.example.com'},
          },
          {'type': 'direct', 'tag': 'direct'},
        ],
      });
      final parsed = ShareUriParser.parsePayload(json);
      expect(parsed.nodes, hasLength(1));
      expect(parsed.nodes.first.tag, 'jp-01');
      expect(parsed.nodes.first.displayProtocol, 'VLESS');
      expect(parsed.nodes.first.server, 'jp.example.com');
      expect(parsed.nodes.first.tlsEnabled, isTrue);
    });

    test('parses VLESS Reality share URI', () {
      const uri =
          'vless://b831381d-6324-4d53-ad4f-8cda48b30811@cf.example.com:443'
          '?security=reality&flow=xtls-rprx-vision&sni=cf.example.com'
          '&pbk=abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZAA'
          '&type=ws&path=%2Fws#%E7%BE%8E%E5%9B%BD%20Reality';
      final node = ShareUriParser.parseSingleUri(uri);
      expect(node, isNotNull);
      expect(node!.displayProtocol, 'VLESS Reality');
      expect(node.tlsEnabled, isTrue);
      expect(node.realityEnabled, isTrue);
      expect(node.server, 'cf.example.com');
      expect(node.serverPort, 443);
    });

    test('parses Shadowsocks SIP002 URI', () {
      const uri =
          'ss://YWVzLTI1Ni1nY206cGFzc3dvcmQ@ss.example.com:8388#SS%20Node';
      final node = ShareUriParser.parseSingleUri(uri);
      expect(node, isNotNull);
      expect(node!.displayProtocol, 'Shadowsocks');
      expect(node.server, 'ss.example.com');
      expect(node.serverPort, 8388);
    });

    test('parses Hysteria2 and TUIC URIs', () {
      final hy2 = ShareUriParser.parseSingleUri(
        'hysteria2://password@hy.example.com:443?obfs= Salamander #HY2',
      );
      expect(hy2?.displayProtocol, 'Hysteria2');

      final tuic = ShareUriParser.parseSingleUri(
        'tuic://uuid:password123@tuic.example.com:443?congestion_control=cubic#TUIC',
      );
      expect(tuic?.displayProtocol, 'TUIC');
    });

    test('parses Base64 subscription blob into multiple nodes', () {
      final raw = [
        'trojan://pwd@tr.example.com:443?sni=tr.example.com#Trojan-1',
        'vless://b831381d-6324-4d53-ad4f-8cda48b30811@vl.example.com:443?security=tls#VL-1',
      ].join('\n');
      final b64 = base64Encode(utf8.encode(raw));
      final parsed = ShareUriParser.parsePayload(b64);
      expect(parsed.nodes, hasLength(2));
      expect(
        parsed.nodes.map((n) => n.tag).toList(),
        containsAll(['Trojan-1', 'VL-1']),
      );
    });
  });

  group('ConfigSynthesizer', () {
    test('synthesizes a valid v1.14 config with typed DNS and clash api', () {
      const settings = AppSettings();
      final profile = ProfileEntry(
        id: 'test',
        name: 'test',
        kind: ProfileKind.builtIn,
        nodes: const [
          ProxyNode(
            tag: 'jp-01',
            protocol: 'vless',
            server: 'jp.example.com',
            serverPort: 443,
            outboundConfig: {
              'type': 'vless',
              'tag': 'jp-01',
              'server': 'jp.example.com',
              'server_port': 443,
              'uuid': 'b831381d-6324-4d53-ad4f-8cda48b30811',
            },
          ),
        ],
        updatedAt: DateTime(2026, 1, 1),
      );
      final cfg = ConfigSynthesizer.buildConfigMap(
        profile: profile,
        settings: settings,
      );

      expect(cfg['inbounds'], isA<List>());
      final inbounds = cfg['inbounds'] as List;
      expect(
        inbounds.any((i) => i['type'] == 'mixed'),
        isTrue,
      );
      expect(
        inbounds.any((i) => i['type'] == 'tun'),
        isFalse,
      );
      expect(cfg['experimental']['clash_api']['external_controller'],
          '127.0.0.1:19090');
      final dns = cfg['dns'] as Map<String, dynamic>;
      final servers = dns['servers'] as List;
      expect(
        servers.any((s) => s['type'] == 'https'),
        isTrue,
      );
      final routes = (cfg['route'] as Map)['rules'] as List;
      expect(
        routes.any((r) => r['action'] == 'sniff'),
        isTrue,
      );
      expect(
        routes.any((r) => r['action'] == 'hijack-dns'),
        isTrue,
      );
    });

    test('toggles tun inbound in raw JSON profiles', () {
      final profile = ProfileEntry(
        id: 'raw-1',
        name: 'raw',
        kind: ProfileKind.localConfig,
        updatedAt: DateTime.now(),
        rawSingBoxJson: jsonEncode({
          'inbounds': [
            {'type': 'mixed', 'tag': 'mixed-in', 'listen_port': 7890},
          ],
          'outbounds': [
            {'type': 'direct', 'tag': 'direct'},
          ],
        }),
      );

      final enabled = jsonDecode(ConfigSynthesizer.synthesize(
        profile: profile,
        settings: const AppSettings(tunEnabled: true),
      )) as Map<String, dynamic>;
      final inbounds = enabled['inbounds'] as List;
      expect(inbounds.any((i) => i['type'] == 'tun'), isTrue);
      expect(inbounds.any((i) => i['type'] == 'mixed'), isTrue);

      final disabled = jsonDecode(ConfigSynthesizer.synthesize(
        profile: profile,
        settings: const AppSettings(tunEnabled: false),
      )) as Map<String, dynamic>;
      final disabledInbounds = disabled['inbounds'] as List;
      expect(disabledInbounds.any((i) => i['type'] == 'tun'), isFalse);
    });

    test('strips clash-only tls keys (certificate_sha256) from outbounds', () {
      // Regression: a real Clash-Meta style subscription shipped
      // `tls.certificate_sha256`, which sing-box v1.14 rejects with
      // `json: unknown field "certificate_sha256"`.
      final node = ProxyNode.fromSingBoxOutbound({
        'type': 'tuic',
        'tag': 'aries',
        'server': 'hk.example.com',
        'server_port': 52892,
        'uuid': 'u',
        'password': 'p',
        'tls': {
          'enabled': true,
          'server_name': 'www.bing.com',
          'alpn': ['h3'],
          'certificate_sha256': ['hMhVtKCbug/1GMd4wFQNqHrLmHHdOubcXo94Qj5+3gU='],
        },
      });
      final tls = node.outboundConfig['tls'] as Map<String, dynamic>;
      expect(tls.containsKey('certificate_sha256'), isFalse);
      expect(tls['server_name'], 'www.bing.com');
      expect(tls['alpn'], ['h3']);

      // Raw-JSON profile path must sanitize too.
      final profile = ProfileEntry(
        id: 'raw-tls',
        name: 'raw-tls',
        kind: ProfileKind.localConfig,
        updatedAt: DateTime.now(),
        rawSingBoxJson: jsonEncode({
          'outbounds': [
            {
              'type': 'tuic',
              'tag': 'aries',
              'server': 'hk.example.com',
              'server_port': 52892,
              'tls': {
                'enabled': true,
                'certificate_sha256': ['abc='],
              },
            },
          ],
        }),
      );
      final config = jsonDecode(ConfigSynthesizer.synthesize(
        profile: profile,
        settings: const AppSettings(),
      )) as Map<String, dynamic>;
      final outbounds = (config['outbounds'] as List).cast<Map>();
      final tuic = outbounds.firstWhere((o) => o['tag'] == 'aries');
      expect((tuic['tls'] as Map).containsKey('certificate_sha256'), isFalse);
    });
  });

  group('AppSettings 序列化', () {
    test('旧 settings.json 里残留的 groupedTemplate 键被忽略', () {
      // 「启用分组增强模板」开关已从核心设置移除；升级用户的 settings.json
      // 里仍可能有该键，读取时必须容忍而不是抛异常。
      final legacy = {
        ...const AppSettings().toJson(),
        'groupedTemplate': true,
      };

      final restored = AppSettings.fromJson(legacy);
      expect(restored.toJson().containsKey('groupedTemplate'), isFalse);
    });
  });
}
