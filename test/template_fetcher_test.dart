import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/template_fetcher.dart';

/// 起一个本地 HttpServer，按 [responder] 处理路径并返回响应。
/// 返回服务器与基地址，调用方负责 close。
Future<HttpServer> _startServer(
  Future<void> Function(HttpRequest request) responder,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    try {
      await responder(request);
    } catch (_) {
      // 忽略处理错误，测试用。
    }
  });
  return server;
}

String _url(HttpServer server, String path) =>
    'http://${server.address.host}:${server.port}$path';

void main() {
  group('parseTemplateText (纯解析，无网络)', () {
    test('(a) 纯 sing-box 配置对象', () {
      final cfg = {
        'outbounds': [
          {'type': 'direct', 'tag': 'direct'}
        ],
        'route': {'final': 'direct'},
      };
      final result =
          TemplateFetcher().parseTemplateText(jsonEncode(cfg));
      final decoded = jsonDecode(result.configJson) as Map<String, dynamic>;
      expect(decoded['outbounds'], isA<List>());
      expect(result.name, '远程 sing-box 配置');
    });

    test('(b) Meridian 模板对象 {name,description,configJson}', () {
      final obj = {
        'name': '我的模板',
        'description': '说明文字',
        'configJson': jsonEncode({
          'outbounds': [
            {'type': 'direct', 'tag': 'direct'}
          ]
        }),
      };
      final result = TemplateFetcher().parseTemplateText(jsonEncode(obj));
      expect(result.name, '我的模板');
      expect(result.description, '说明文字');
      final decoded = jsonDecode(result.configJson) as Map;
      expect(decoded['outbounds'], isA<List>());
    });

    test('(c) Sub-Store 导出：根含 configJson（对象）', () {
      final obj = {
        'configJson': {
          'inbounds': [
            {'type': 'mixed', 'tag': 'in'}
          ]
        },
      };
      final result = TemplateFetcher().parseTemplateText(jsonEncode(obj));
      final decoded = jsonDecode(result.configJson) as Map;
      expect(decoded['inbounds'], isA<List>());
      expect(result.name, '远程模板');
    });

    test('空白内容抛出格式错误', () {
      expect(
        () => TemplateFetcher().parseTemplateText('   '),
        throwsA(isA<TemplateFetchException>()
            .having((e) => e.isNetwork, 'isNetwork', false)),
      );
    });

    test('非 JSON 抛出格式错误', () {
      expect(
        () => TemplateFetcher().parseTemplateText('not json {'),
        throwsA(isA<TemplateFetchException>()
            .having((e) => e.isNetwork, 'isNetwork', false)),
      );
    });

    test('根不是对象抛出格式错误', () {
      expect(
        () => TemplateFetcher().parseTemplateText('[1,2,3]'),
        throwsA(isA<TemplateFetchException>()
            .having((e) => e.isNetwork, 'isNetwork', false)),
      );
    });

    test('无法识别的对象格式抛出格式错误', () {
      expect(
        () => TemplateFetcher().parseTemplateText('{"foo":"bar"}'),
        throwsA(isA<TemplateFetchException>()
            .having((e) => e.isNetwork, 'isNetwork', false)),
      );
    });

    test('configJson 为空字符串抛出格式错误', () {
      expect(
        () => TemplateFetcher()
            .parseTemplateText(jsonEncode({'configJson': '   '})),
        throwsA(isA<TemplateFetchException>()
            .having((e) => e.isNetwork, 'isNetwork', false)),
      );
    });
  });

  group('fetchTemplate (本地 HttpServer)', () {
    test('200 纯 sing-box 配置', () async {
      final server = await _startServer((request) async {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'outbounds': [
            {'type': 'direct', 'tag': 'direct'}
          ]
        }));
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      final result = await TemplateFetcher().fetchTemplate(_url(server, '/c'));
      expect(jsonDecode(result.configJson)['outbounds'], isA<List>());
    });

    test('跟随重定向（302 -> 200）', () async {
      final server = await _startServer((request) async {
        if (request.uri.path == '/redirect') {
          request.response.statusCode = HttpStatus.found;
          request.response.headers
              .set(HttpHeaders.locationHeader, '/final');
          await request.response.close();
          return;
        }
        request.response.write(jsonEncode({
          'outbounds': [
            {'type': 'direct', 'tag': 'direct'}
          ]
        }));
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      final result =
          await TemplateFetcher().fetchTemplate(_url(server, '/redirect'));
      expect(jsonDecode(result.configJson)['outbounds'], isA<List>());
    });

    test('非 2xx 抛网络错误', () async {
      final server = await _startServer((request) async {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      expect(
        () => TemplateFetcher().fetchTemplate(_url(server, '/err')),
        throwsA(isA<TemplateFetchException>()
            .having((e) => e.isNetwork, 'isNetwork', true)),
      );
    });

    test('内容超过 maxBytes 抛网络错误', () async {
      final server = await _startServer((request) async {
        request.response.write('x' * 5000);
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      expect(
        () => TemplateFetcher(maxBytes: 1024)
            .fetchTemplate(_url(server, '/big')),
        throwsA(isA<TemplateFetchException>()
            .having((e) => e.isNetwork, 'isNetwork', true)),
      );
    });

    test('连接被拒绝抛网络错误', () async {
      // 绑定再立即关闭以拿到一个空闲端口。
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final deadUrl = _url(server, '/x');
      await server.close(force: true);

      expect(
        () => TemplateFetcher().fetchTemplate(deadUrl),
        throwsA(isA<TemplateFetchException>()
            .having((e) => e.isNetwork, 'isNetwork', true)),
      );
    });

    test('无效 scheme 抛网络错误', () async {
      expect(
        () => TemplateFetcher().fetchTemplate('ftp://example.com/x'),
        throwsA(isA<TemplateFetchException>()
            .having((e) => e.isNetwork, 'isNetwork', true)),
      );
    });
  });
}
