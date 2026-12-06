import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meridian/core/clash_api/clash_api_client.dart';

void main() {
  group('fetchConnections', () {
    test('parses the native memory field and connection totals', () async {
      final client = ClashApiClient(
        address: '127.0.0.1:19090',
        secret: '',
        httpClient: MockClient((request) async {
          expect(request.url.path, '/connections');
          return http.Response(
            jsonEncode({
              'uploadTotal': 2048,
              'downloadTotal': 4096,
              'memory': 25165824,
              'connections': [
                {
                  'id': 'conn-1',
                  'upload': 10,
                  'download': 20,
                  'start': '2026-12-05T10:00:00Z',
                  'metadata': {
                    'network': 'tcp',
                    'type': 'Mixed',
                    'host': 'example.com',
                    'destinationPort': 443,
                  },
                  'chains': ['proxy', 'node-a'],
                  'rule': 'Match',
                  'rulePayload': '',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );

      final snapshot = await client.fetchConnections();
      expect(snapshot.memoryBytes, 25165824);
      expect(snapshot.uploadTotalBytes, 2048);
      expect(snapshot.downloadTotalBytes, 4096);
      expect(snapshot.connections, hasLength(1));
      expect(snapshot.connections.first.id, 'conn-1');
      await client.closeStreams();
    });

    test('missing memory field falls back to 0', () async {
      final client = ClashApiClient(
        address: '127.0.0.1:19090',
        secret: '',
        httpClient: MockClient((request) async {
          return http.Response(
            jsonEncode({
              'uploadTotal': 0,
              'downloadTotal': 0,
              'connections': const [],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );

      final snapshot = await client.fetchConnections();
      expect(snapshot.memoryBytes, 0);
      await client.closeStreams();
    });
  });

  group('encodeProxyName', () {
    test('percent-encodes emoji, spaces, parens and CJK', () {
      const tag = '❇️白羊座-A(通用)';
      final encoded = ClashApiClient.encodeProxyName(tag);
      // No raw space / CJK / emoji bytes survive unescaped in the path segment.
      // (Parentheses are legal path-segment chars and may remain unescaped;
      // that is valid for the Clash /proxies/{name} URL.)
      expect(encoded.contains(' '), isFalse);
      expect(encoded.contains('白'), isFalse);
      expect(encoded.contains('%'), isTrue);
      // Decoding round-trips back to the original tag.
      expect(Uri.decodeComponent(encoded), tag);
    });

    test('produces distinct encodings for names with slashes', () {
      expect(
        ClashApiClient.encodeProxyName('a/b'),
        isNot(equals(ClashApiClient.encodeProxyName('a_b'))),
      );
      expect(ClashApiClient.encodeProxyName('a/b').contains('/'), isFalse);
    });
  });

  group('isProbeableName', () {
    test('skips groups, specials and blanks', () {
      for (final g in [
        'proxy',
        'GLOBAL',
        'direct',
        'auto',
        'select',
        'selector',
        'urltest',
        'fallback',
        'load-balance',
        'reject',
        'block',
        '  ',
        '',
      ]) {
        expect(ClashApiClient.isProbeableName(g), isFalse, reason: g);
      }
    });

    test('accepts real node tags including emoji', () {
      expect(ClashApiClient.isProbeableName('❇️白羊座-A(通用)'), isTrue);
      expect(ClashApiClient.isProbeableName('HK-01'), isTrue);
      expect(ClashApiClient.isProbeableName('  Node X  '), isTrue);
    });
  });

  group('testDelayBatch (logic only, no network)', () {
    test('empty list returns empty map without touching network', () async {
      final client = ClashApiClient(address: '127.0.0.1:1', secret: '');
      final result = await client.testDelayBatch(
        const [],
        testUrl: 'http://x',
        concurrency: 4,
      );
      expect(result, isEmpty);
      await client.closeStreams();
    });

    test('all-group list produces no probes and returns empty map', () async {
      final client = ClashApiClient(address: '127.0.0.1:1', secret: '');
      final result = await client.testDelayBatch(
        const ['proxy', 'GLOBAL', 'auto', 'direct'],
        testUrl: 'http://x',
        concurrency: 4,
      );
      expect(result, isEmpty);
      await client.closeStreams();
    });
  });

  group('log stream level normalization & filtering', () {
    test('buildLogStreamUri normalizes level and preserves secret token', () {
      final client = ClashApiClient(
        address: '127.0.0.1:19090',
        secret: 'my-secret',
      );
      expect(
        client.buildLogStreamUri('warning').queryParameters,
        {'level': 'warn', 'token': 'my-secret'},
      );
      expect(
        client.buildLogStreamUri(' ERROR ').queryParameters,
        {'level': 'error', 'token': 'my-secret'},
      );
      expect(
        client.buildLogStreamUri('Debug').queryParameters,
        {'level': 'debug', 'token': 'my-secret'},
      );
      expect(
        client.buildLogStreamUri('trace').queryParameters,
        {'level': 'trace', 'token': 'my-secret'},
      );
      expect(
        client.buildLogStreamUri('unknown-lvl').queryParameters,
        {'level': 'info', 'token': 'my-secret'},
      );
    });

    test('startLogStream requests normalized level and drops lower-level frames', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      String? receivedLevelQuery;
      final serverDone = Completer<void>();
      server.listen((req) async {
        receivedLevelQuery = req.uri.queryParameters['level'];
        final socket = await WebSocketTransformer.upgrade(req);
        socket.add(jsonEncode({'type': 'trace', 'payload': 'trace-noise'}));
        socket.add(jsonEncode({'type': 'debug', 'payload': 'debug-noise'}));
        socket.add(jsonEncode({'type': 'info', 'payload': 'info-noise'}));
        socket.add(jsonEncode({'type': 'warning', 'payload': 'warn-hit'}));
        socket.add(jsonEncode({'type': 'error', 'payload': 'error-hit'}));
        socket.add(jsonEncode({'type': 'fatal', 'payload': 'fatal-hit'}));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await socket.close();
        if (!serverDone.isCompleted) serverDone.complete();
      });

      final client = ClashApiClient(
        address: '127.0.0.1:${server.port}',
        secret: 'tok',
      );
      addTearDown(client.closeStreams);

      final received = <(String, String)>[];
      await client.startLogStream(
        level: 'warning',
        onLog: (level, payload) => received.add((level, payload)),
      );
      await serverDone.future.timeout(const Duration(seconds: 3));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(receivedLevelQuery, 'warn');
      expect(received, [
        ('warn', 'warn-hit'),
        ('error', 'error-hit'),
        ('fatal', 'fatal-hit'),
      ]);
    });
  });
}
