import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/config/dns_route_builder.dart';
import 'package:meridian/core/config/rule_set_catalog.dart';
import 'package:meridian/core/config/rule_set_service.dart';
import 'package:meridian/core/engine/sing_box_engine.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/dns_route_options.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';

Directory _tempDir(String name) {
  final dir = Directory(
    '${Directory.systemTemp.path}/merdian_ruleset_$name',
  );
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  dir.createSync(recursive: true);
  return dir;
}

List<int> _srsBytes() => <int>[...utf8.encode('SRS'), 0, 0, 0, 1];

RuleSetBytesFetcher _fakeFetcher(
  List<String> calls, {
  Map<String, List<int>> bodies = const {},
}) {
  return (Uri uri, {Duration timeout = const Duration(seconds: 1)}) async {
    calls.add(uri.toString());
    if (uri.host == 'timeout.example') {
      throw TimeoutException('模拟下载超时', timeout);
    }
    if (uri.host == 'html.example') {
      return utf8.encode('<html><body>404 Not Found</body></html>');
    }
    final body = bodies[uri.host];
    if (body != null) return body;
    throw SocketException('无法连接 ${uri.host}');
  };
}

void main() {
  group('规则集目录与 URL 模板', () {
    test('渲染 {tag} / {kind} / {ext} 并拒绝非法模板', () {
      const template =
          'https://raw.example/sing-{kind}/rule-set/{tag}.{ext}';
      expect(
        renderRuleSetUrlTemplate(
          template,
          tag: 'geosite-cn',
          format: RouteRuleSetFormat.binary,
        ),
        'https://raw.example/sing-geosite/rule-set/geosite-cn.srs',
      );
      expect(
        renderRuleSetUrlTemplate(
          template,
          tag: 'geoip-cn',
          format: RouteRuleSetFormat.source,
        ),
        'https://raw.example/sing-geoip/rule-set/geoip-cn.json',
      );
      expect(
        renderRuleSetUrlTemplate(
          '',
          tag: 'geosite-cn',
          format: RouteRuleSetFormat.binary,
        ),
        isEmpty,
      );
      expect(
        renderRuleSetUrlTemplate(
          'not-a-url/{tag}',
          tag: 'geosite-cn',
          format: RouteRuleSetFormat.binary,
        ),
        isEmpty,
      );
      expect(
        renderRuleSetUrlTemplate(
          'https://x/{unknown}',
          tag: 'geosite-cn',
          format: RouteRuleSetFormat.binary,
        ),
        isEmpty,
      );
      expect(
        renderRuleSetUrlTemplate(
          template,
          tag: 'category-ads-all',
          format: RouteRuleSetFormat.binary,
        ),
        'https://raw.example/sing-geosite/rule-set/'
        'geosite-category-ads-all.srs',
      );
    });

    test('预设可从规则集中心模板生成 URL，空模板回退预设地址', () {
      final preset = findRuleSetPreset('geosite-cn');
      expect(preset, isNotNull);
      final fromHub = presetRuleSetEntry(
        preset!,
        hubTemplate: 'https://hub.example/{tag}.{ext}',
      );
      expect(fromHub.url, 'https://hub.example/geosite-cn.srs');

      final fallback = presetRuleSetEntry(preset, hubTemplate: '');
      expect(fallback.url, preset.url);
    });
  });

  group('多源回退与原子落盘', () {
    test('候选地址按 指定源 → 自身 URL → 中心模板 → 其余源 排列', () {
      const settings = AppSettings(
        ruleSetHubTemplate: 'https://hub.example/{tag}.{ext}',
        ruleSetSources: [
          RuleSetSource(
            id: 'first',
            name: 'first',
            urlTemplate: 'https://first.example/{tag}.{ext}',
          ),
          RuleSetSource(
            id: 'second',
            name: 'second',
            urlTemplate: 'https://second.example/{tag}.{ext}',
          ),
        ],
      );
      const entry = RouteRuleSetEntry(
        id: 'e',
        tag: 'geosite-cn',
        url: 'https://own.example/geosite-cn.srs',
        sourceId: 'second',
      );
      final service = RuleSetService(fetcher: _fakeFetcher([]));
      expect(
        service.resolveCandidateUrls(entry, settings),
        <String>[
          'https://second.example/geosite-cn.srs',
          'https://own.example/geosite-cn.srs',
          'https://hub.example/geosite-cn.srs',
          'https://first.example/geosite-cn.srs',
        ],
      );
    });

    test('主源超时后回退到下一个源，校验 SRS 并原子落盘', () async {
      final dir = _tempDir('fallback');
      addTearDown(() => dir.deleteSync(recursive: true));
      final calls = <String>[];
      final service = RuleSetService(
        fetcher: _fakeFetcher(
          calls,
          bodies: {'good.example': _srsBytes()},
        ),
        timeout: const Duration(milliseconds: 10),
      );
      const settings = AppSettings(
        ruleSetHubTemplate: 'https://timeout.example/{tag}.{ext}',
        ruleSetSources: [
          RuleSetSource(
            id: 'good',
            name: 'good',
            urlTemplate: 'https://good.example/{tag}.{ext}',
          ),
        ],
      );
      const entry = RouteRuleSetEntry(
        id: 'e',
        tag: 'geosite-cn',
        type: RouteRuleSetType.remote,
        format: RouteRuleSetFormat.binary,
      );

      final result = await service.downloadRuleSet(
        entry: entry,
        settings: settings,
        rulesetsDir: dir.path,
      );
      expect(result.ok, isTrue, reason: result.error);
      expect(result.localPath, endsWith('geosite-cn.srs'));
      expect(File(result.localPath).readAsBytesSync(), _srsBytes());
      expect(
        calls.where((url) => url.contains('good.example')).length,
        1,
      );
      expect(
        dir.listSync().where((f) => f.path.endsWith('.tmp')),
        isEmpty,
      );
      expect(File('${dir.path}/geosite-cn.meta.json').existsSync(), isTrue);

      final scanned = service.scanLocalRuleSetPaths(dir.path);
      expect(scanned['geosite-cn'], result.localPath);
    });

    test('HTML 脏响应 / 非 SRS 内容被拒绝，不残留文件', () async {
      final dir = _tempDir('dirty');
      addTearDown(() => dir.deleteSync(recursive: true));
      final service = RuleSetService(
        fetcher: _fakeFetcher([], bodies: {'html.example': [1, 2, 3]}),
      );
      const settings = AppSettings(ruleSetHubTemplate: '');
      const entry = RouteRuleSetEntry(
        id: 'e',
        tag: 'geosite-cn',
        url: 'https://html.example/geosite-cn.srs',
      );
      final result = await service.downloadRuleSet(
        entry: entry,
        settings: settings,
        rulesetsDir: dir.path,
      );
      expect(result.ok, isFalse);
      expect(result.error, contains('下载失败'));
      expect(dir.listSync(), isEmpty);
    });
  });

  group('缓存扫描与状态汇总', () {
    test('source JSON 规则集可缓存、扫描并识别为已缓存', () async {
      final dir = _tempDir('source');
      addTearDown(() => dir.deleteSync(recursive: true));
      final service = RuleSetService(
        fetcher: _fakeFetcher(
          [],
          bodies: {
            'json.example': utf8.encode(
              '{"version":1,"rules":[{"domain_suffix":[".cn"]}]}',
            ),
          },
        ),
      );
      const settings = AppSettings(ruleSetHubTemplate: '');
      const entry = RouteRuleSetEntry(
        id: 'e',
        tag: 'custom-cn',
        format: RouteRuleSetFormat.source,
        url: 'https://json.example/custom-cn.json',
      );
      final result = await service.downloadRuleSet(
        entry: entry,
        settings: settings,
        rulesetsDir: dir.path,
      );
      expect(result.ok, isTrue, reason: result.error);

      final statuses = await service.inspectRuleSets(
        rulesetsDir: dir.path,
        settings: const AppSettings(routeRuleSets: [entry]),
      );
      final status = statuses.single;
      expect(status.tag, 'custom-cn');
      expect(status.state, RuleSetDownloadState.cached);
      expect(status.format, RouteRuleSetFormat.source);
      expect(status.sizeBytes, greaterThan(0));
      expect(status.updatedAt, isNotNull);
    });

    test('同时识别生效配置自带与用户自定义规则集', () async {
      final dir = _tempDir('inspect');
      addTearDown(() => dir.deleteSync(recursive: true));
      final service = RuleSetService(fetcher: _fakeFetcher([]));
      final statuses = await service.inspectRuleSets(
        rulesetsDir: dir.path,
        settings: const AppSettings(
          routeRuleSets: [
            RouteRuleSetEntry(
              id: 'u',
              tag: 'geosite-cn',
              url: 'https://raw.example/geosite-cn.srs',
            ),
          ],
        ),
        activeConfig: {
          'route': {
            'rule_set': [
              {
                'type': 'remote',
                'tag': 'orig-set',
                'format': 'binary',
                'url': 'https://orig.example/orig-set.srs',
              },
            ],
          },
        },
      );
      expect(statuses.map((s) => s.tag), containsAll(['orig-set', 'geosite-cn']));
      final orig = statuses.firstWhere((s) => s.tag == 'orig-set');
      expect(orig.origin, RuleSetOrigin.activeConfig);
      expect(orig.inActiveConfig, isTrue);
      final custom = statuses.firstWhere((s) => s.tag == 'geosite-cn');
      expect(custom.origin, RuleSetOrigin.preset);
      expect(custom.state, RuleSetDownloadState.notCached);
    });

    test('磁盘孤儿缓存从 meta 回填来源与更新时间', () async {
      final dir = _tempDir('orphan');
      addTearDown(() => dir.deleteSync(recursive: true));
      final bytes = _srsBytes();
      File('${dir.path}/orphan.srs').writeAsBytesSync(bytes);
      final updatedAt = DateTime.utc(2026, 2, 3, 4, 5, 6);
      File('${dir.path}/orphan.meta.json').writeAsStringSync(
        jsonEncode({
          'tag': 'orphan',
          'sourceUrl': 'https://source.example/orphan.srs',
          'format': 'binary',
          'updatedAt': updatedAt.toIso8601String(),
          'sizeBytes': bytes.length,
        }),
      );

      final service = RuleSetService(fetcher: _fakeFetcher([]));
      final statuses = await service.inspectRuleSets(
        rulesetsDir: dir.path,
        settings: const AppSettings(),
      );
      final status = statuses.single;
      expect(status.tag, 'orphan');
      expect(status.state, RuleSetDownloadState.cached);
      expect(status.inActiveConfig, isFalse);
      expect(status.sourceUrl, 'https://source.example/orphan.srs');
      expect(status.updatedAt, updatedAt);
      expect(status.sizeBytes, bytes.length);
    });
  });

  group('配置合成：本地缓存优先与未缓存隔离', () {
    late Directory localDir;
    late File localFile;
    setUp(() {
      localDir = _tempDir('synthesis');
      localFile = File('${localDir.path}/geosite-cn.srs')
        ..writeAsBytesSync(_srsBytes());
    });
    tearDown(() {
      if (localDir.existsSync()) localDir.deleteSync(recursive: true);
    });

    const settings = AppSettings(
      routeRuleSets: [
        RouteRuleSetEntry(
          id: 'rs',
          tag: 'geosite-cn',
          url: 'https://timeout.example/geosite-cn.srs',
        ),
      ],
      dnsRules: [
        DnsRule(
          id: 'dns-cn-set',
          ruleSets: ['geosite-cn'],
          server: 'dns-direct',
        ),
      ],
      routeRules: [
        RouteRule(
          id: 'route-cn-set',
          ruleSets: ['geosite-cn'],
          action: RouteRuleAction.route,
          outbound: 'direct',
        ),
      ],
    );

    ProfileEntry profile() => ProfileEntry(
          id: 'p',
          name: 'p',
          kind: ProfileKind.builtIn,
          updatedAt: DateTime(2026, 1, 1),
        );

    test('有本地缓存时 remote 改写为 local，零 url / download_detour', () {
      final cfg = jsonDecode(ConfigSynthesizer.synthesize(
        profile: profile(),
        settings: settings,
        localRuleSetPaths: {'geosite-cn': localFile.path},
      )) as Map<String, dynamic>;
      final ruleSets =
          ((cfg['route'] as Map)['rule_set'] as List).cast<Map>();
      final entry = ruleSets.single;
      expect(entry['type'], 'local');
      expect(entry['path'], localFile.path);
      expect(entry.containsKey('url'), isFalse);
      expect(entry.containsKey('download_detour'), isFalse);
      expect(
        ((cfg['route'] as Map)['rules'] as List)
            .whereType<Map>()
            .any((r) => r['rule_set'] != null),
        isTrue,
      );
      expect(cfg['experimental']['cache_file']['enabled'], isTrue);
    });

    test('skipUncachedRemoteRuleSets 跳过未缓存 remote 并移除悬空引用', () {
      final cfg = jsonDecode(ConfigSynthesizer.synthesize(
        profile: profile(),
        settings: settings,
        skipUncachedRemoteRuleSets: true,
      )) as Map<String, dynamic>;
      expect((cfg['route'] as Map).containsKey('rule_set'), isFalse);
      final dnsRules = ((cfg['dns'] as Map)['rules'] as List).whereType<Map>();
      expect(
        dnsRules.any((r) => (r['rule_set'] as List?)?.contains('geosite-cn') ==
            true),
        isFalse,
      );
      final routeRules =
          ((cfg['route'] as Map)['rules'] as List).whereType<Map>();
      expect(
        routeRules.any((r) =>
            (r['rule_set'] as List?)?.contains('geosite-cn') == true),
        isFalse,
      );
    });
  });

  group('AppController 规则集生命周期', () {
    test('刷新 / 下载 / 保存引用规则集 / 拖拽排序', () async {
      final base = _tempDir('controller');
      addTearDown(() => base.deleteSync(recursive: true));
      final storage = StorageService(overrideBaseDir: base.path);
      await storage.saveSettings(const AppSettings(
        ruleSetHubTemplate: 'https://good.example/{tag}.{ext}',
        routeRuleSets: [
          RouteRuleSetEntry(
            id: 'rs',
            tag: 'geosite-cn',
            url: 'https://timeout.example/geosite-cn.srs',
          ),
        ],
      ));
      await storage.saveProfiles([
        ProfileEntry(
          id: 'p',
          name: 'p',
          kind: ProfileKind.builtIn,
          updatedAt: DateTime(2026, 1, 1),
        ),
      ]);
      await storage.saveActiveProfileId('p');

      final calls = <String>[];
      final controller = AppController(
        storage: storage,
        ruleSetService: RuleSetService(
          fetcher: _fakeFetcher(
            calls,
            bodies: {'good.example': _srsBytes()},
          ),
        ),
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      expect(controller.ruleSetStatuses, isNotEmpty);
      expect(
        controller.ruleSetStatuses
            .firstWhere((s) => s.tag == 'geosite-cn')
            .state,
        RuleSetDownloadState.notCached,
      );

      final error = await controller.downloadRuleSet('geosite-cn');
      expect(error, isNull);
      expect(controller.downloadingRuleSetTags, isEmpty);
      expect(
        controller.ruleSetStatuses
            .firstWhere((s) => s.tag == 'geosite-cn')
            .state,
        RuleSetDownloadState.cached,
      );
      expect(
        controller.buildActiveConfigJson().contains('"type": "local"'),
        isTrue,
      );

      // 引用未配置的预设规则集：自动补齐条目并在保存前预下载。
      final saved = await controller.saveRuleWithRuleSets(
        updated: controller.settings,
        referencedRuleSetTags: const ['geoip-cn'],
      );
      expect(saved.ok, isTrue, reason: saved.error);
      expect(
        controller.settings.routeRuleSets.any((e) => e.tag == 'geoip-cn'),
        isTrue,
      );

      final before = controller.settings.dnsRules.map((r) => r.id).toList();
      await controller.reorderDnsRules(0, 3);
      final after = controller.settings.dnsRules.map((r) => r.id).toList();
      expect(after.length, before.length);
      expect(after.first, before[1]);
      expect(after, contains(before.first));
    });

    test('热重载失败自动回滚到上一次可用配置', () async {
      final base = _tempDir('rollback');
      addTearDown(() => base.deleteSync(recursive: true));
      final storage = StorageService(overrideBaseDir: base.path);
      await storage.saveSettings(const AppSettings(
        mixedPort: 47896,
        clashApiPort: 49096,
        clashApiSecret: 'meridian-test-secret',
      ));
      await storage.saveProfiles([
        ProfileEntry(
          id: 'p',
          name: 'p',
          kind: ProfileKind.builtIn,
          updatedAt: DateTime(2026, 1, 1),
        ),
      ]);
      await storage.saveActiveProfileId('p');

      final engine = _FakeEngine();
      final controller = AppController(
        storage: storage,
        engineOverride: engine,
      );
      addTearDown(controller.dispose);
      addTearDown(engine.stop);
      await controller.initialize();
      await controller.startTunnel();
      expect(controller.isConnected, isTrue);
      final lastGood = engine.startedConfigs.single;

      engine.failReloads = 1;
      await controller.updateSettings(
        controller.settings.copyWith(logLevel: 'debug'),
        reloadCore: true,
      );

      // 第一次 reload 故意失败，第二次是回滚；回滚用的必须是上次成功配置。
      expect(engine.reloadAttempts, 2);
      expect(engine.reloadedConfigs.last, lastGood);
      expect(engine.running, isTrue);
      expect(controller.isConnected, isTrue);
      expect(controller.errorBanner, contains('已回滚'));
    });

    test('重启后保留已下载规则集的缓存状态与本地路径（精简配置）', () async {
      final base = _tempDir('restart_min');
      addTearDown(() => base.deleteSync(recursive: true));
      final storage = StorageService(overrideBaseDir: base.path);
      await storage.saveSettings(const AppSettings(
        ruleSetHubTemplate: 'https://good.example/{tag}.{ext}',
        routeRuleSets: [
          RouteRuleSetEntry(
            id: 'rs',
            tag: 'geosite-cn',
            url: 'https://timeout.example/geosite-cn.srs',
          ),
        ],
      ));
      await storage.saveProfiles([
        ProfileEntry(
          id: 'p',
          name: 'p',
          kind: ProfileKind.builtIn,
          updatedAt: DateTime(2026, 1, 1),
        ),
      ]);
      await storage.saveActiveProfileId('p');

      final first = AppController(
        storage: storage,
        ruleSetService: RuleSetService(
          fetcher: _fakeFetcher([], bodies: {'good.example': _srsBytes()}),
        ),
      );
      await first.initialize();
      expect(await first.downloadRuleSet('geosite-cn'), isNull);
      expect(
        first.ruleSetStatuses.single.state,
        RuleSetDownloadState.cached,
      );
      first.dispose();

      final second = AppController(
        storage: StorageService(overrideBaseDir: base.path),
        ruleSetService: RuleSetService(fetcher: _fakeFetcher([])),
      );
      addTearDown(second.dispose);
      await second.initialize();
      final status = second.ruleSetStatuses.single;
      expect(status.state, RuleSetDownloadState.cached);
      expect(status.sourceUrl, contains('good.example'));
      expect(status.updatedAt, isNotNull);
      expect(
        second.buildActiveConfigJson(),
        contains('"type": "local"'),
      );
      final restartedConfig =
          jsonDecode(second.buildActiveConfigJson()) as Map<String, dynamic>;
      final restartedRuleSets =
          ((restartedConfig['route'] as Map<String, dynamic>)['rule_set']
                  as List<dynamic>)
              .cast<Map<String, dynamic>>();
      expect(restartedRuleSets.single['path'], status.localPath);
    });

    test('重启后保留已下载规则集（原生 JSON 配置）', () async {
      final base = _tempDir('restart_raw');
      addTearDown(() => base.deleteSync(recursive: true));
      final storage = StorageService(overrideBaseDir: base.path);
      await storage.saveSettings(const AppSettings(
        ruleSetHubTemplate: 'https://good.example/{tag}.{ext}',
        routeRuleSets: [
          RouteRuleSetEntry(
            id: 'rs',
            tag: 'geosite-cn',
            url: 'https://timeout.example/geosite-cn.srs',
          ),
        ],
      ));
      await storage.saveProfiles([
        ProfileEntry(
          id: 'raw',
          name: 'raw',
          kind: ProfileKind.localConfig,
          updatedAt: DateTime(2026, 1, 1),
          rawSingBoxJson: jsonEncode({
            'outbounds': [
              {'type': 'direct', 'tag': 'direct'},
              {
                'type': 'vless',
                'tag': '节点A',
                'server': 'a.example.net',
                'server_port': 443,
                'uuid': '11111111-1111-1111-1111-111111111111',
              },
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
        ),
      ]);
      await storage.saveActiveProfileId('raw');

      final first = AppController(
        storage: storage,
        ruleSetService: RuleSetService(
          fetcher: _fakeFetcher([], bodies: {'good.example': _srsBytes()}),
        ),
      );
      await first.initialize();
      expect(await first.downloadRuleSet('geosite-cn'), isNull);
      first.dispose();

      final second = AppController(
        storage: StorageService(overrideBaseDir: base.path),
        ruleSetService: RuleSetService(fetcher: _fakeFetcher([])),
      );
      addTearDown(second.dispose);
      await second.initialize();
      final status = second.ruleSetStatuses.single;
      expect(status.state, RuleSetDownloadState.cached);
      expect(status.sourceUrl, contains('good.example'));
      final config = second.buildActiveConfigJson();
      expect(config, contains('"type": "local"'));
      expect(config, contains(status.localPath.replaceAll('\\', '\\\\')));
    });
  });
}

/// 可注入的假内核：验证热重载失败后的回滚，不触碰真实网络。
class _FakeEngine implements SingBoxEngine {
  int failReloads = 0;
  int reloadAttempts = 0;
  bool running = false;
  final List<String> startedConfigs = <String>[];
  final List<String> reloadedConfigs = <String>[];
  HttpServer? _clashServer;
  int _clashPort = 0;

  @override
  String get driverId => 'fake';

  @override
  String get driverLabel => 'Fake Engine';

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<String> getCoreVersion() async => 'fake-1.0';

  @override
  Future<void> checkConfig(String configJson, {required String workDir}) async {}

  @override
  Future<void> start(String configJson, {required String workDir}) async {
    startedConfigs.add(configJson);
    running = true;
    await _ensureClashServer(configJson);
  }

  @override
  Future<void> reload(String configJson, {required String workDir}) async {
    reloadAttempts++;
    reloadedConfigs.add(configJson);
    if (failReloads > 0) {
      failReloads--;
      running = false;
      throw Exception('模拟 reload 失败');
    }
    running = true;
    await _ensureClashServer(configJson);
  }

  @override
  Future<void> stop() async {
    running = false;
    await _clashServer?.close(force: true);
    _clashServer = null;
    _clashPort = 0;
  }

  @override
  Future<EngineRuntimeStatus> getStatus() async =>
      EngineRuntimeStatus(running: running, driverName: driverLabel);

  @override
  Future<List<CoreLogEntry>> drainEngineLogs() async => const [];

  /// 按合成配置里的 Clash API 端口起一个最小 HTTP 控制面。
  ///
  /// 端口在 `_resolvePortFallback` 之后才确定，所以只能在 start/reload
  /// 收到配置时绑定；这样测试不依赖任何本机真实内核或网络。
  Future<void> _ensureClashServer(String configJson) async {
    final decoded = jsonDecode(configJson);
    final experimental =
        decoded is Map ? decoded['experimental'] as Map? : null;
    final clashApi =
        experimental is Map ? experimental['clash_api'] as Map? : null;
    final address = clashApi is Map
        ? (clashApi['external_controller'] as String?) ?? ''
        : '';
    final port = int.tryParse(address.split(':').last) ?? 0;
    if (port <= 0) return;
    if (_clashServer != null && _clashPort == port) return;
    await _clashServer?.close(force: true);
    _clashPort = port;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _clashServer = server;
    server.listen((request) {
      final response = request.response;
      switch (request.uri.path) {
        case '/version':
          response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write('{"version":"fake-1.0"}');
        case '/proxies':
          response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write('{"proxies":{}}');
        case '/connections':
          response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write('{"connections":[],"uploadTotal":0,"downloadTotal":0}');
        case '/configs':
          response.statusCode = 204;
        default:
          response.statusCode = 404;
      }
      response.close();
    });
  }
}
