import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meridian/core/parser/share_uri_parser.dart';
import 'package:meridian/core/parser/subscription_fetcher.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';

class _DynamicStubFetcher extends SubscriptionFetcher {
  _DynamicStubFetcher({required this.body, this.suggestedName});

  final String body;
  String? suggestedName;

  @override
  Future<FetchedSubscriptionResult> fetchFromUrl(String url) async {
    return FetchedSubscriptionResult(
      payload: ShareUriParser.parsePayload(body),
      suggestedName: suggestedName,
    );
  }
}

void main() {
  const sampleSingBoxJson = '''
  {
    "outbounds": [
      {
        "type": "trojan",
        "tag": "HK-01",
        "server": "hk.example.com",
        "server_port": 443,
        "password": "secret"
      },
      {"type": "direct", "tag": "direct"}
    ]
  }
  ''';

  group('SubscriptionFetcher.parseSuggestedName', () {
    test('extracts profile-title (plain, base64 UTF-8, url-safe no-padding, Latin-1 mojibake)', () {
      final uri = Uri.parse('https://example.com/sub/token123');

      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: uri,
          headers: const {'Profile-Title': 'My Airport'},
        ),
        'My Airport',
      );

      final chineseB64 = base64Encode(utf8.encode('高速机场'));
      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: uri,
          headers: {'profile-title': 'base64:$chineseB64'},
        ),
        '高速机场',
      );

      // URL-safe base64 without '=' padding (choose text producing '-'/'_' and padding)
      final urlSafeRaw = utf8.encode('机场?>节点A');
      final urlSafeNoPad = base64UrlEncode(urlSafeRaw).replaceAll('=', '');
      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: uri,
          headers: {'PROFILE-TITLE': 'base64:$urlSafeNoPad'},
        ),
        '机场?>节点A',
      );

      // Simulate Dart http decoding UTF-8 header bytes as Latin-1
      final mojibake = latin1.decode(utf8.encode('中文订阅'));
      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: uri,
          headers: {'profile-title': mojibake},
        ),
        '中文订阅',
      );
    });

    test('extracts Content-Disposition filename* and filename with priority over URL', () {
      final uri = Uri.parse('https://example.com/download/UrlFallback#HashName');

      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: uri,
          headers: const {
            'Content-Disposition':
                "attachment; filename=\"fallback.yaml\"; filename*=UTF-8''%E6%9C%BA%E5%9C%BA.yaml",
          },
        ),
        '机场',
      );

      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: uri,
          headers: const {
            'content-disposition': 'attachment; filename="MyAirport.yaml"',
          },
        ),
        'MyAirport',
      );

      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: uri,
          headers: {
            'Content-Disposition':
                'attachment; filename="${latin1.decode(utf8.encode('我的订阅.json'))}"',
          },
        ),
        '我的订阅',
      );

      // Trailing UTF-8 byte 0xA0 (NBSP) in Latin-1 mojibake must not be stripped before decoding
      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: uri,
          headers: {
            'Content-Disposition':
                'attachment; filename=${latin1.decode(utf8.encode('你好.yaml'))}',
          },
        ),
        '你好',
      );

      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: uri,
          headers: const {
            'Content-Disposition': 'attachment; filename=PlainSub.conf',
          },
        ),
        'PlainSub',
      );
    });

    test('falls back to profile-title -> Content-Disposition -> URL priority', () {
      final uri = Uri.parse('https://example.com/download/UrlSub#HashSub');

      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: uri,
          headers: const {
            'profile-title': 'HeaderTitle',
            'content-disposition': 'attachment; filename="DispSub.yaml"',
          },
        ),
        'HeaderTitle',
      );

      // Invalid base64 profile-title falls through to Content-Disposition
      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: uri,
          headers: const {
            'profile-title': 'base64:!!!invalid!!!',
            'content-disposition': 'attachment; filename="DispSub.yaml"',
          },
        ),
        'DispSub',
      );
    });

    test('extracts semantic fallback names from URL fragment, query, and Sub-Store paths', () {
      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: Uri.parse('https://example.com/sub#${Uri.encodeComponent('我的机场')}'),
        ),
        '我的机场',
      );

      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: Uri.parse('https://example.com/sub?clash=1&remarks=%E9%A6%99%E6%B8%AF%E8%8A%82%E7%82%B9'),
        ),
        '香港节点',
      );

      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: Uri.parse('https://example.com/sub?name=FastNet.yaml'),
        ),
        'FastNet',
      );

      // Generic query values should be skipped
      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: Uri.parse('https://example.com/sub?sub=sing-box&profile=true&tag=1'),
        ),
        isNull,
      );

      // Sub-Store paths
      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: Uri.parse('http://127.0.0.1:3001/download/collection/MySub'),
        ),
        'MySub',
      );

      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: Uri.parse('http://127.0.0.1:3001/download/Airport.yaml'),
        ),
        'Airport',
      );

      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: Uri.parse('http://127.0.0.1:3001/api/file/%E6%88%91%E7%9A%84%E9%85%8D%E7%BD%AE.json'),
        ),
        '我的配置',
      );

      // Random hex token and generic path segments yield null
      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: Uri.parse('https://example.com/api/sub/abcdef0123456789abcdef0123456789'),
        ),
        isNull,
      );

      // Long alphanumeric token without separators yields null
      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: Uri.parse('https://example.com/download/AbCdEfGhIjKlMnOpQrStUvWxYz12'),
        ),
        isNull,
      );
    });

    test('filters out URLs, pure digits, and pure symbols', () {
      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: Uri.parse('https://example.com/sub/123456'),
        ),
        isNull,
      );

      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: Uri.parse('https://example.com/sub#---'),
        ),
        isNull,
      );

      expect(
        SubscriptionFetcher.parseSuggestedName(
          uri: Uri.parse('https://example.com/sub?name=https://other.example/x'),
        ),
        isNull,
      );
    });
  });

  test('fetchFromUrl populates suggestedName using MockClient', () async {
    final mockClient = MockClient((request) async {
      return http.Response.bytes(
        utf8.encode(sampleSingBoxJson),
        200,
        headers: {
          'content-type': 'application/json',
          'content-disposition':
              "attachment; filename*=UTF-8''%E6%9C%BA%E5%9C%BA%E8%AE%A2%E9%98%85.yaml",
          'profile-update-interval': '12',
        },
      );
    });

    final fetcher = SubscriptionFetcher(httpClient: mockClient);
    final result = await fetcher.fetchFromUrl(
      'http://127.0.0.1:3001/download/collection/FallbackName',
    );

    expect(result.suggestedName, '机场订阅');
    expect(result.updateIntervalHours, 12);
    expect(result.payload.nodes, hasLength(1));
  });

  test('fetchFromUrl falls back to Sub-Store URL path when headers omit name', () async {
    final mockClient = MockClient((request) async {
      return http.Response.bytes(
        utf8.encode(sampleSingBoxJson),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    final fetcher = SubscriptionFetcher(httpClient: mockClient);
    final result = await fetcher.fetchFromUrl(
      'http://127.0.0.1:3001/download/collection/MySub',
    );

    expect(result.suggestedName, 'MySub');
  });

  test('AppController.refreshSubscriptionById upgrades fallback names and preserves custom names', () async {
    final tempDir = await Directory.systemTemp.createTemp('meridian-sub-naming-');
    addTearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    final fetcher = _DynamicStubFetcher(
      body: sampleSingBoxJson,
      suggestedName: null,
    );
    final controller = AppController(
      storage: StorageService(overrideBaseDir: tempDir.path),
      subscriptionFetcher: fetcher,
    );
    await controller.initialize();
    addTearDown(controller.dispose);

    // 1. Add with no suggestedName -> falls back to host '127.0.0.1'
    final fallbackSub = await controller.addSubscriptionUrl(
      url: 'http://127.0.0.1:3001/download/collection/MySub',
    );
    expect(fallbackSub.name, '127.0.0.1');

    // Refresh returning host itself -> keeps current name
    fetcher.suggestedName = '127.0.0.1';
    await controller.refreshSubscriptionById(fallbackSub.id);
    expect(
      controller.subscriptions.firstWhere((s) => s.id == fallbackSub.id).name,
      '127.0.0.1',
    );

    // Refresh returning real suggestedName -> automatically upgrades fallback name
    fetcher.suggestedName = 'MySub';
    await controller.refreshSubscriptionById(fallbackSub.id);
    expect(
      controller.subscriptions.firstWhere((s) => s.id == fallbackSub.id).name,
      'MySub',
    );

    // 2. User manually renames -> subsequent refresh must preserve custom name
    await controller.renameSubscription(fallbackSub.id, '我的主力订阅');
    fetcher.suggestedName = 'NewRemoteName';
    await controller.refreshSubscriptionById(fallbackSub.id);
    expect(
      controller.subscriptions.firstWhere((s) => s.id == fallbackSub.id).name,
      '我的主力订阅',
    );

    // 3. Fallback name '远程订阅' also upgrades on refresh
    final placeholderSub = await controller.addSubscriptionUrl(
      url: 'https://sub.example.com/download/Alpha',
      customName: '远程订阅',
    );
    fetcher.suggestedName = 'Alpha';
    await controller.refreshSubscriptionById(placeholderSub.id);
    expect(
      controller.subscriptions.firstWhere((s) => s.id == placeholderSub.id).name,
      'Alpha',
    );

    // 4. Fallback matching uri.host upgrades on refresh
    final hostNamedSub = await controller.addSubscriptionUrl(
      url: 'https://panel.example.org/download/Beta',
      customName: 'panel.example.org',
    );
    fetcher.suggestedName = 'Beta';
    await controller.refreshSubscriptionById(hostNamedSub.id);
    expect(
      controller.subscriptions.firstWhere((s) => s.id == hostNamedSub.id).name,
      'Beta',
    );
  });
}
