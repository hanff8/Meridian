import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meridian/core/clash_api/clash_api_client.dart';
import 'package:meridian/core/clash_api/clash_api_secret.dart';
import 'package:meridian/core/deploy/deploy_config_sanitizer.dart';
import 'package:meridian/core/models/app_settings.dart';

void main() {
  group('ClashApiSecret', () {
    test('旧常量与空值都需要轮换', () {
      expect(ClashApiSecret.needsRotation(null), isTrue);
      expect(ClashApiSecret.needsRotation(''), isTrue);
      expect(ClashApiSecret.needsRotation('   '), isTrue);
      expect(ClashApiSecret.needsRotation(ClashApiSecret.legacyDefault), isTrue);
      expect(
        ClashApiSecret.needsRotation(ClashApiSecret.legacyDefaultRenamed),
        isTrue,
      );
    });

    test('已生成的随机凭据不需要轮换', () {
      final secret = ClashApiSecret.generate();
      expect(ClashApiSecret.needsRotation(secret), isFalse);
      expect(ClashApiSecret.isUsable(secret), isTrue);
    });

    test('每次生成的凭据互不相同且长度足够', () {
      final secrets = List.generate(20, (_) => ClashApiSecret.generate());
      expect(secrets.toSet(), hasLength(20));
      for (final secret in secrets) {
        expect(secret.length, greaterThanOrEqualTo(40));
        // URL-safe base64 不含需要转义的字符，可直接放进 header 与 query。
        expect(RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(secret), isTrue);
      }
    });
  });

  group('pingStatus', () {
    Future<ClashPingStatus> pingWith(int statusCode) {
      final client = ClashApiClient(
        address: '127.0.0.1:19090',
        secret: 's3cret',
        httpClient: MockClient((_) async => http.Response('{}', statusCode)),
      );
      return client.pingStatus();
    }

    test('200 视为 ok', () async {
      expect(await pingWith(200), ClashPingStatus.ok);
    });

    test('401 与 403 视为 unauthorized', () async {
      expect(await pingWith(401), ClashPingStatus.unauthorized);
      expect(await pingWith(403), ClashPingStatus.unauthorized);
    });

    test('其他状态码视为 unreachable', () async {
      expect(await pingWith(500), ClashPingStatus.unreachable);
      expect(await pingWith(404), ClashPingStatus.unreachable);
    });

    test('连接失败视为 unreachable', () async {
      final client = ClashApiClient(
        address: '127.0.0.1:1',
        secret: 's3cret',
        httpClient: MockClient((_) async => throw const SocketException('x')),
      );
      expect(await client.pingStatus(), ClashPingStatus.unreachable);
    });

    test('ping() 只有鉴权通过才为 true', () async {
      final ok = ClashApiClient(
        address: '127.0.0.1:19090',
        secret: 's3cret',
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(await ok.ping(), isTrue);

      final denied = ClashApiClient(
        address: '127.0.0.1:19090',
        secret: 'wrong',
        httpClient: MockClient((_) async => http.Response('{}', 401)),
      );
      expect(await denied.ping(), isFalse);
    });
  });

  group('全接口鉴权头注入', () {
    test('每个 HTTP 请求都带 Authorization', () async {
      final seen = <String>[];
      final client = ClashApiClient(
        address: '127.0.0.1:19090',
        secret: 's3cret',
        httpClient: MockClient((request) async {
          seen.add('${request.method} ${request.url.path}');
          expect(request.headers['Authorization'], 'Bearer s3cret');
          if (request.url.path == '/proxies') {
            return http.Response(jsonEncode({'proxies': {}}), 200);
          }
          if (request.url.path == '/connections') {
            return http.Response(
              jsonEncode({
                'uploadTotal': 0,
                'downloadTotal': 0,
                'connections': const [],
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      );

      await client.pingStatus();
      await client.fetchVersion();
      await client.fetchProxies();
      await client.selectOutbound(groupName: 'proxy', outboundName: 'direct');
      await client.setRoutingMode(RoutingMode.rule);
      await client.fetchConnections();
      await client.testDelay('node-a', testUrl: 'http://x');
      await client.closeConnection('conn-1');
      await client.closeAllConnections();

      expect(seen, containsAll(<String>[
        'GET /version',
        'GET /proxies',
        'PUT /proxies/proxy',
        'PATCH /configs',
        'GET /connections',
        'GET /proxies/node-a/delay',
        'DELETE /connections/conn-1',
        'DELETE /connections',
      ]));
    });

    test('secret 为空时不注入 Authorization', () async {
      final client = ClashApiClient(
        address: '127.0.0.1:19090',
        secret: '',
        httpClient: MockClient((request) async {
          expect(request.headers.containsKey('Authorization'), isFalse);
          return http.Response('{}', 200);
        }),
      );
      await client.pingStatus();
    });
  });

  group('fetchConnections 鉴权失败', () {
    test('401 抛 ClashUnauthorizedException 而不是静默返回空快照', () async {
      final client = ClashApiClient(
        address: '127.0.0.1:19090',
        secret: 'wrong',
        httpClient: MockClient((_) async => http.Response('unauthorized', 401)),
      );
      await expectLater(
        client.fetchConnections(),
        throwsA(isA<ClashUnauthorizedException>()),
      );
    });

    test('非鉴权错误仍返回空快照', () async {
      final client = ClashApiClient(
        address: '127.0.0.1:19090',
        secret: 's3cret',
        httpClient: MockClient((_) async => http.Response('boom', 500)),
      );
      final snapshot = await client.fetchConnections();
      expect(snapshot.connections, isEmpty);
    });
  });

  group('applyDeployClashApiOverride', () {
    test('替换本机凭据与监听地址', () {
      const input = '''
{
  "experimental": {
    "clash_api": {
      "external_controller": "127.0.0.1:19090",
      "secret": "LOCAL-SECRET",
      "default_mode": "rule"
    }
  }
}''';

      final output = applyDeployClashApiOverride(
        input,
        secret: 'REMOTE-SECRET',
        listen: kDeployClashApiListen,
      );

      final decoded = jsonDecode(output) as Map<String, dynamic>;
      final clashApi = ((decoded['experimental'] as Map)['clash_api']) as Map;
      expect(clashApi['secret'], 'REMOTE-SECRET');
      expect(clashApi['external_controller'], '127.0.0.1:9090');
      // App 管理的其他字段保持原样。
      expect(clashApi['default_mode'], 'rule');
      // 本机凭据绝不外泄。
      expect(output.contains('LOCAL-SECRET'), isFalse);
    });

    test('secret 为空时保留原值，只改监听地址', () {
      const input = '''
{"experimental":{"clash_api":{"external_controller":"127.0.0.1:19090","secret":"KEEP"}}}''';

      final output = applyDeployClashApiOverride(
        input,
        secret: '',
        listen: kDeployClashApiListen,
      );
      final decoded = jsonDecode(output) as Map<String, dynamic>;
      final clashApi = ((decoded['experimental'] as Map)['clash_api']) as Map;
      expect(clashApi['secret'], 'KEEP');
      expect(clashApi['external_controller'], '127.0.0.1:9090');
    });

    test('没有 clash_api 块时补出一个', () {
      const input = '{"outbounds":[]}';
      final output = applyDeployClashApiOverride(
        input,
        secret: 'REMOTE',
        listen: kDeployClashApiListen,
      );
      final decoded = jsonDecode(output) as Map<String, dynamic>;
      final clashApi = ((decoded['experimental'] as Map)['clash_api']) as Map;
      expect(clashApi['secret'], 'REMOTE');
      expect(decoded['outbounds'], isA<List>());
    });

    test('保留 experimental 下的其他扩展项', () {
      const input = '''
{"experimental":{"cache_file":{"enabled":true},"clash_api":{"secret":"LOCAL"}}}''';
      final output = applyDeployClashApiOverride(input, secret: 'REMOTE');
      final decoded = jsonDecode(output) as Map<String, dynamic>;
      final experimental = decoded['experimental'] as Map;
      expect(experimental['cache_file'], isA<Map>());
      expect((experimental['clash_api'] as Map)['secret'], 'REMOTE');
    });

    test('非法 JSON 原样返回，交给远端校验报错', () {
      const broken = '{not json';
      expect(applyDeployClashApiOverride(broken, secret: 'X'), broken);
      expect(applyDeployClashApiOverride('[1,2]', secret: 'X'), '[1,2]');
    });

    test('部署监听地址固定回环，不暴露给 LAN', () {
      expect(kDeployClashApiListen.startsWith('127.0.0.1:'), isTrue);
    });
  });
}
