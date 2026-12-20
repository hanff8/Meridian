import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/config/dns_route_builder.dart';
import 'package:meridian/core/config/rule_set_catalog.dart';
import 'package:meridian/core/config/rule_set_service.dart';
import 'package:meridian/core/models/app_preferences.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/app_settings_bundle.dart';
import 'package:meridian/core/models/dns_route_options.dart';
import 'package:meridian/core/models/kernel_config.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';

import 'support/fake_engine.dart';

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

    test('RuleSetSearchIndex 支持目录校验、前缀优先排序与中文关键词匹配', () {
      // 目录完整性：官方 URL、无重复 tag、覆盖 8 大分类。
      final seenTags = <String>{};
      final categories = <String>{};
      expect(kSingBoxRuleSetCatalog.length, greaterThanOrEqualTo(75));
      for (final item in kSingBoxRuleSetCatalog) {
        expect(seenTags.add(item.tag), isTrue, reason: '重复 tag: ${item.tag}');
        categories.add(item.category);
        expect(
          item.url.startsWith(
                'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/',
              ) ||
              item.url.startsWith(
                'https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/',
              ),
          isTrue,
          reason: '非法官方 URL: ${item.tag} -> ${item.url}',
        );
      }
      expect(
        categories,
        containsAll(<String>[
          '国内与地区',
          'AI 服务',
          '流媒体',
          '科技与开发',
          '社交与通讯',
          '游戏平台',
          '广告与隐私',
          '电商与金融',
        ]),
      );

      final index = RuleSetSearchIndex(
        extraItems: const <RuleSetCatalogItem>[
          // 与目录重复：应去重并保留目录中文描述，同时合并 cached/added 状态。
          RuleSetCatalogItem(
            tag: ' geosite-openai ',
            label: 'geosite-openai',
            category: '配置文件自带',
            description: ' bare status ',
            url: 'https://mirror.example/geosite-openai.srs',
            isCached: true,
          ),
          // 自定义非目录项。
          RuleSetCatalogItem(
            tag: 'custom-corp-internal',
            label: '公司内网',
            category: '用户自定义',
            description: '内部办公域名',
            url: 'https://internal.example/corp.srs',
            isCached: true,
          ),
        ],
        cachedTags: const <String>{'geoip-jp'},
        addedTags: const <String>{'geosite-cn', 'custom-corp-internal'},
      );

      // limit 默认为 null：返回全部目录条目（不再截断在 24 条）。
      expect(kSingBoxRuleSetCatalog.length, greaterThanOrEqualTo(80));
      final emptyAll = index.search('');
      expect(emptyAll.length, index.totalCount);
      expect(emptyAll.length, greaterThanOrEqualTo(80));
      expect(
        index.categories,
        containsAll(<String>[
          '国内与地区',
          'AI 服务',
          '流媒体',
          '科技与开发',
          '社交与通讯',
          '游戏平台',
          '广告与隐私',
          '电商与金融',
        ]),
      );

      // 分类筛选：空查询与关键词查询都只返回目标分类。
      final aiOnly = index.search('', category: 'AI 服务');
      expect(aiOnly, isNotEmpty);
      expect(aiOnly.every((e) => e.category == 'AI 服务'), isTrue);
      expect(
        aiOnly.map((e) => e.tag),
        containsAll(<String>['geosite-openai', 'geosite-anthropic']),
      );
      expect(
        index.search('google', category: 'AI 服务').map((e) => e.tag),
        contains('geosite-google-gemini'),
      );
      expect(
        index.search('google', category: 'AI 服务').map((e) => e.tag),
        isNot(contains('geosite-google')),
      );
      expect(
        searchRuleSetCatalog('', category: '流媒体').every(
          (e) => e.category == '流媒体',
        ),
        isTrue,
      );

      // 空查询：已缓存条目置顶。
      final emptyTop = index.search('', limit: 5);
      expect(emptyTop.length, 5);
      expect(
        emptyTop.take(3).map((e) => e.tag),
        containsAll(<String>['geoip-jp', 'geosite-openai', 'custom-corp-internal']),
      );
      expect(emptyTop.take(3).every((e) => e.isCached), isTrue);

      // 完全匹配 > 前缀匹配 > 子串匹配。
      final exact = index.search('geosite-category-ads');
      expect(exact.first.tag, 'geosite-category-ads');
      expect(exact[1].tag, 'geosite-category-ads-all');

      // 前缀匹配 + 同级已缓存优先 + 短 tag 优先。
      final geoip = index.search('geoip-', limit: 6);
      expect(geoip.length, 6);
      expect(geoip.first.tag, 'geoip-jp');
      expect(geoip.first.isCached, isTrue);
      expect(geoip.every((e) => e.tag.startsWith('geoip-')), isTrue);

      // 去重与标志位合并。
      final openai = index.search('openai');
      final openaiMatches = openai.where((e) => e.tag == 'geosite-openai');
      expect(openaiMatches.length, 1);
      final openaiItem = openaiMatches.single;
      expect(openaiItem.isCached, isTrue);
      expect(openaiItem.category, 'AI 服务');
      expect(openaiItem.description, contains('ChatGPT'));

      final cn = index.search('geosite-cn').first;
      expect(cn.isAdded, isTrue);

      final custom = index.search('custom-corp').single;
      expect(custom.isCached, isTrue);
      expect(custom.isAdded, isTrue);

      // 中文关键词检索。
      expect(
        index.search('广告').map((e) => e.tag),
        containsAll(<String>['category-ads-all', 'geosite-category-ads-all']),
      );
      expect(
        index.search('苹果').map((e) => e.tag),
        containsAll(<String>['geosite-apple', 'geosite-icloud', 'geoip-apple']),
      );
      expect(
        index.search('流媒体').map((e) => e.tag),
        containsAll(<String>['geosite-netflix', 'geosite-youtube']),
      );
      expect(
        index.search('AI').map((e) => e.tag),
        containsAll(<String>['geosite-openai', 'geosite-anthropic']),
      );
      expect(
        index.search('日本').map((e) => e.tag),
        contains('geoip-jp'),
      );

      // limit 上限与便捷函数。
      expect(index.search('geoip', limit: 3).length, 3);
      expect(index.search('geoip', limit: 0), isEmpty);
      expect(
        searchRuleSetCatalog('anthropic', limit: 5).first.tag,
        'geosite-anthropic',
      );
    });

    test('parseJsDelivrRuleSetCatalog 与 parseGithubTreeRuleSetCatalog 解析官方目录', () {
      const jsDelivrBody = '''
{
  "files": [
    {"name": "/README.md"},
    {"name": "/geosite-openai.srs"},
    {"name": "/geosite-anthropic.srs"},
    {"name": "/geosite-openai.srs"},
    {"name": "/nested/geosite-example.srs"},
    {"name": "/geosite-ignore.json"}
  ]
}
''';
      final jsItems = parseJsDelivrRuleSetCatalog(jsDelivrBody, kind: 'geosite');
      expect(
        jsItems.map((e) => e.tag).toList(),
        <String>['geosite-anthropic', 'geosite-example', 'geosite-openai'],
      );
      expect(
        jsItems.every((e) => e.category == '官方扩展 (geosite)'),
        isTrue,
      );
      expect(
        jsItems.first.url,
        'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-anthropic.srs',
      );
      expect(parseJsDelivrRuleSetCatalog('not-json', kind: 'geosite'), isEmpty);
      expect(parseJsDelivrRuleSetCatalog('{"files":"bad"}', kind: 'geosite'), isEmpty);

      const githubBody = '''
{
  "tree": [
    {"path": "sub", "type": "tree"},
    {"path": "geoip-cn.srs", "type": "blob"},
    {"path": "geoip-jp.srs", "type": "blob"},
    {"path": "geoip-cn.srs", "type": "blob"},
    {"path": "LICENSE", "type": "blob"}
  ]
}
''';
      final ghItems = parseGithubTreeRuleSetCatalog(githubBody, kind: 'geoip');
      expect(ghItems.map((e) => e.tag).toList(), <String>['geoip-cn', 'geoip-jp']);
      expect(ghItems.every((e) => e.category == '官方扩展 (geoip)'), isTrue);
      expect(
        ghItems.first.url,
        'https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs',
      );
      expect(parseGithubTreeRuleSetCatalog('{}', kind: 'geoip'), isEmpty);
    });

    test('syncRemoteCatalog 支持 jsDelivr 优先、GitHub 回退与缓存往返', () async {
      final dir = _tempDir('remote_catalog_sync');
      addTearDown(() => dir.deleteSync(recursive: true));
      final calls = <String>[];
      final service = RuleSetService(
        cacheDir: dir,
        fetcher: (Uri uri, {Duration timeout = const Duration(seconds: 1)}) async {
          calls.add(uri.toString());
          if (uri.host == 'data.jsdelivr.com' &&
              uri.path.contains('sing-geosite')) {
            return utf8.encode(
              jsonEncode({
                'files': [
                  {'name': '/geosite-openai.srs'},
                  {'name': '/geosite-custom-remote.srs'},
                  {'name': '/README.md'},
                ],
              }),
            );
          }
          if (uri.host == 'data.jsdelivr.com' &&
              uri.path.contains('sing-geoip')) {
            throw SocketException('jsDelivr geoip unavailable');
          }
          if (uri.host == 'api.github.com' &&
              uri.path.contains('sing-geoip')) {
            return utf8.encode(
              jsonEncode({
                'tree': [
                  {'path': 'geoip-cn.srs', 'type': 'blob'},
                  {'path': 'geoip-custom-remote.srs', 'type': 'blob'},
                ],
              }),
            );
          }
          throw SocketException('unexpected uri: $uri');
        },
      );

      // 缺失缓存返回空列表。
      expect(await service.loadCachedRemoteCatalog(), isEmpty);

      final synced = await service.syncRemoteCatalog();
      expect(
        synced.map((e) => e.tag).toList(),
        <String>[
          'geoip-cn',
          'geoip-custom-remote',
          'geosite-custom-remote',
          'geosite-openai',
        ],
      );
      expect(service.remoteCatalogCacheFile.existsSync(), isTrue);
      // geosite 命中 jsDelivr 后不应再请求 GitHub；geoip 回退 GitHub。
      expect(
        calls.any((u) => u.contains('api.github.com') && u.contains('sing-geosite')),
        isFalse,
      );
      expect(
        calls.any((u) => u.contains('api.github.com') && u.contains('sing-geoip')),
        isTrue,
      );

      final reloaded = await service.loadCachedRemoteCatalog();
      expect(reloaded.map((e) => e.tag).toList(), synced.map((e) => e.tag).toList());
      expect(
        reloaded.firstWhere((e) => e.tag == 'geoip-custom-remote').category,
        '官方扩展 (geoip)',
      );
      expect(
        reloaded.firstWhere((e) => e.tag == 'geosite-custom-remote').category,
        '官方扩展 (geosite)',
      );

      // 损坏缓存返回空列表，不抛异常。
      service.remoteCatalogCacheFile.writeAsStringSync('{corrupt');
      expect(await service.loadCachedRemoteCatalog(), isEmpty);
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

      await controller.updateSettings(
        controller.settings.copyWith(dnsRules: DnsRouteDefaults.defaultDnsRules),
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

      final engine = FakeEngine();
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
      await first.selectKernelConfig('migrated-default-managed');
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

    test('rawPassthrough 配置下新增自定义规则集与预设规则集可下载并持久化', () async {
      final base = _tempDir('raw_passthrough_add');
      addTearDown(() => base.deleteSync(recursive: true));
      final storage = StorageService(overrideBaseDir: base.path);
      final rawConfig = KernelConfig(
        id: 'raw-only',
        name: 'raw-only',
        mode: KernelConfigMode.rawPassthrough,
        updatedAt: DateTime(2026, 1, 1),
        raw: RawKernelSpec(
          rawJson: jsonEncode({
            'outbounds': [
              {'type': 'direct', 'tag': 'direct'},
            ],
            'dns': {
              'servers': [
                {'type': 'local', 'tag': 'dns-local'},
              ],
              'final': 'dns-local',
            },
            'route': {'rules': <dynamic>[], 'final': 'direct'},
          }),
        ),
      );
      await storage.saveKernelConfigs([rawConfig], activeConfigId: rawConfig.id);
      await storage.saveAppSettingsBundle(
        const AppSettingsBundle(
          preferences: AppPreferences(
            ruleSetHubTemplate: 'https://good.example/{tag}.{ext}',
          ),
        ),
      );

      final first = AppController(
        storage: storage,
        ruleSetService: RuleSetService(
          fetcher: _fakeFetcher([], bodies: {'good.example': _srsBytes()}),
        ),
      );
      await first.initialize();
      expect(first.activeKernelConfig?.isRawPassthrough, isTrue);

      const customEntry = RouteRuleSetEntry(
        id: 'custom-1',
        tag: 'custom-raw-rs',
        url: 'https://good.example/custom-raw-rs.srs',
      );
      final customResult = await first.saveRuleWithRuleSets(
        updated: first.settings.copyWith(
          routeRuleSets: [...first.settings.routeRuleSets, customEntry],
        ),
        referencedRuleSetTags: const ['custom-raw-rs'],
      );
      expect(customResult.ok, isTrue, reason: customResult.error);
      expect(customResult.error, isNull);
      expect(
        first.settings.routeRuleSets.any((e) => e.tag == 'custom-raw-rs'),
        isTrue,
      );
      expect(first.availableRuleSetTags, contains('custom-raw-rs'));

      final presetResult = await first.saveRuleWithRuleSets(
        updated: first.settings,
        referencedRuleSetTags: const ['geosite-cn'],
      );
      expect(presetResult.ok, isTrue, reason: presetResult.error);
      expect(
        first.settings.routeRuleSets.any((e) => e.tag == 'geosite-cn'),
        isTrue,
      );
      expect(first.availableRuleSetTags, contains('geosite-cn'));
      expect(
        first.ruleSetStatuses
            .firstWhere((s) => s.tag == 'custom-raw-rs')
            .state,
        RuleSetDownloadState.cached,
      );
      expect(
        first.ruleSetStatuses
            .firstWhere((s) => s.tag == 'geosite-cn')
            .state,
        RuleSetDownloadState.cached,
      );
      first.dispose();

      final second = AppController(
        storage: StorageService(overrideBaseDir: base.path),
        ruleSetService: RuleSetService(fetcher: _fakeFetcher([])),
      );
      addTearDown(second.dispose);
      await second.initialize();
      expect(second.activeKernelConfig?.isRawPassthrough, isTrue);
      expect(
        second.settings.routeRuleSets.map((e) => e.tag),
        containsAll(['custom-raw-rs', 'geosite-cn']),
      );
      expect(
        second.availableRuleSetTags,
        containsAll(['custom-raw-rs', 'geosite-cn']),
      );
      expect(
        second.ruleSetStatuses
            .firstWhere((s) => s.tag == 'custom-raw-rs')
            .state,
        RuleSetDownloadState.cached,
      );
      expect(
        second.ruleSetStatuses
            .firstWhere((s) => s.tag == 'geosite-cn')
            .state,
        RuleSetDownloadState.cached,
      );
    });

    test('无激活配置时新增自定义规则集与预设规则集可下载并持久化', () async {
      final base = _tempDir('no_active_config_add');
      addTearDown(() => base.deleteSync(recursive: true));
      final storage = StorageService(overrideBaseDir: base.path);
      final rawConfig = KernelConfig(
        id: 'raw-after-restart',
        name: 'raw-after-restart',
        mode: KernelConfigMode.rawPassthrough,
        updatedAt: DateTime(2026, 1, 1),
        raw: RawKernelSpec(
          rawJson: jsonEncode({
            'outbounds': [
              {'type': 'direct', 'tag': 'direct'},
            ],
            'route': {'rules': <dynamic>[], 'final': 'direct'},
          }),
        ),
      );
      await storage.saveKernelConfigs([rawConfig], activeConfigId: rawConfig.id);
      await storage.saveAppSettingsBundle(
        const AppSettingsBundle(
          preferences: AppPreferences(
            ruleSetHubTemplate: 'https://good.example/{tag}.{ext}',
          ),
        ),
      );

      // 清空内存中的内核配置列表，验证 activeKernelConfig == null 场景。
      final first = AppController(
        storage: storage,
        ruleSetService: RuleSetService(
          fetcher: _fakeFetcher([], bodies: {'good.example': _srsBytes()}),
        ),
      );
      first.debugClearKernelConfigs();
      expect(first.activeKernelConfig, isNull);

      // 先同步 hub 模板到内存偏好，模拟无激活配置时的设置状态。
      await first.updateSettings(
        first.settings.copyWith(
          ruleSetHubTemplate: 'https://good.example/{tag}.{ext}',
        ),
      );
      expect(first.activeKernelConfig, isNull);

      const customEntry = RouteRuleSetEntry(
        id: 'custom-empty',
        tag: 'empty-cfg-rs',
        url: 'https://good.example/empty-cfg-rs.srs',
      );
      final customResult = await first.saveRuleWithRuleSets(
        updated: first.settings.copyWith(
          routeRuleSets: [...first.settings.routeRuleSets, customEntry],
        ),
        referencedRuleSetTags: const ['empty-cfg-rs'],
      );
      expect(customResult.ok, isTrue, reason: customResult.error);
      expect(
        first.settings.routeRuleSets.any((e) => e.tag == 'empty-cfg-rs'),
        isTrue,
      );
      expect(first.availableRuleSetTags, contains('empty-cfg-rs'));

      final presetResult = await first.saveRuleWithRuleSets(
        updated: first.settings,
        referencedRuleSetTags: const ['geoip-cn'],
      );
      expect(presetResult.ok, isTrue, reason: presetResult.error);
      expect(
        first.settings.routeRuleSets.any((e) => e.tag == 'geoip-cn'),
        isTrue,
      );
      expect(first.availableRuleSetTags, contains('geoip-cn'));
      first.dispose();

      // 验证持久化到了 app_settings.json 并在重启后的控制器中恢复。
      final bundle = await StorageService(
        overrideBaseDir: base.path,
      ).loadAppSettingsBundle();
      expect(
        bundle.preferences.routeRuleSets.map((e) => e.tag),
        containsAll(['empty-cfg-rs', 'geoip-cn']),
      );

      final second = AppController(
        storage: StorageService(overrideBaseDir: base.path),
        ruleSetService: RuleSetService(fetcher: _fakeFetcher([])),
      );
      addTearDown(second.dispose);
      await second.initialize();
      expect(
        second.settings.routeRuleSets.map((e) => e.tag),
        containsAll(['empty-cfg-rs', 'geoip-cn']),
      );
      expect(
        second.availableRuleSetTags,
        containsAll(['empty-cfg-rs', 'geoip-cn']),
      );
    });

    test('规则集 tag 首尾空白会被归一化并正常下载保存', () async {
      final base = _tempDir('trim_tag');
      addTearDown(() => base.deleteSync(recursive: true));
      final storage = StorageService(overrideBaseDir: base.path);
      final rawConfig = KernelConfig(
        id: 'raw-trim',
        name: 'raw-trim',
        mode: KernelConfigMode.rawPassthrough,
        updatedAt: DateTime(2026, 1, 1),
        raw: RawKernelSpec(
          rawJson: jsonEncode({
            'outbounds': [
              {'type': 'direct', 'tag': 'direct'},
            ],
            'route': {'rules': <dynamic>[], 'final': 'direct'},
          }),
        ),
      );
      await storage.saveKernelConfigs([rawConfig], activeConfigId: rawConfig.id);
      await storage.saveAppSettingsBundle(
        const AppSettingsBundle(
          preferences: AppPreferences(
            ruleSetHubTemplate: 'https://good.example/{tag}.{ext}',
          ),
        ),
      );

      final controller = AppController(
        storage: storage,
        ruleSetService: RuleSetService(
          fetcher: _fakeFetcher([], bodies: {'good.example': _srsBytes()}),
        ),
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      const spacedEntry = RouteRuleSetEntry(
        id: 'spaced-1',
        tag: '  my-custom-rs  ',
        url: 'https://good.example/my-custom-rs.srs',
      );
      final result = await controller.saveRuleWithRuleSets(
        updated: controller.settings.copyWith(routeRuleSets: [spacedEntry]),
        referencedRuleSetTags: const ['  my-custom-rs  '],
      );
      expect(result.ok, isTrue, reason: result.error);
      expect(controller.settings.routeRuleSets.single.tag, 'my-custom-rs');
      expect(controller.availableRuleSetTags, contains('my-custom-rs'));
      expect(
        controller.ruleSetStatuses
            .firstWhere((s) => s.tag == 'my-custom-rs')
            .state,
        RuleSetDownloadState.cached,
      );
    });

    test('AppPreferences 序列化与反序列化保留 routeRuleSets，缺失时默认空列表', () {
      const entry = RouteRuleSetEntry(
        id: 'pref-rs',
        tag: 'pref-custom-rs',
        url: 'https://good.example/pref-custom-rs.srs',
      );
      final prefs = const AppPreferences(routeRuleSets: [entry]);
      final restored = AppPreferences.fromJson(prefs.toJson());
      expect(restored.routeRuleSets.length, 1);
      expect(restored.routeRuleSets.single.tag, 'pref-custom-rs');
      expect(
        restored.routeRuleSets.single.url,
        'https://good.example/pref-custom-rs.srs',
      );

      final empty = AppPreferences.fromJson(const <String, dynamic>{});
      expect(empty.routeRuleSets, isEmpty);
    });
  });
}
