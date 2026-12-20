// 规则集下载与本地缓存服务。
//
// 背景：remote `route.rule_set` 会在内核 `start` 时同步联网下载。源站被
// 阻断、节点还没就绪或 DNS 引导死锁时，一次 `i/o timeout` 就会让整份配置
// 启动失败、热重载把正在运行的隧道打掉。
//
// 这里的策略是「本地缓存优先」：
//   * 下载时按多源顺序回退，校验 `.srs` 魔数 / `.json` 结构后原子落盘；
//   * 配置合成把已缓存的 remote 条目改写为 `type: local`，内核零网络 I/O；
//   * 没有缓存的 remote 条目在运行时被跳过（由 AppController 决定），不会
//     阻塞启动。
//
// 纯 Dart：不 import Flutter。默认使用 `dart:io` 的 HttpClient，可注入
// fetcher 做无网单测。

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/app_settings.dart';
import '../models/dns_route_options.dart';
import 'rule_set_catalog.dart';

/// 可注入的字节下载函数。测试用它模拟超时、502 与 HTML 脏响应。
typedef RuleSetBytesFetcher = Future<List<int>> Function(
  Uri uri, {
  Duration timeout,
});

/// 单条规则集的下载结果。
class RuleSetDownloadResult {
  const RuleSetDownloadResult._({
    required this.ok,
    this.localPath = '',
    this.sourceUrl = '',
    this.error = '',
  });

  const RuleSetDownloadResult.success({
    required String localPath,
    required String sourceUrl,
  }) : this._(ok: true, localPath: localPath, sourceUrl: sourceUrl);

  const RuleSetDownloadResult.failure(String error)
      : this._(ok: false, error: error);

  final bool ok;
  final String localPath;
  final String sourceUrl;
  final String error;
}

/// 规则集下载 / 缓存服务。
class RuleSetService {
  RuleSetService({
    RuleSetBytesFetcher? fetcher,
    this.timeout = const Duration(seconds: 12),
    Directory? cacheDir,
  }) : _fetcher = fetcher,
       _cacheDir = cacheDir;

  final RuleSetBytesFetcher? _fetcher;
  final Duration timeout;
  final Directory? _cacheDir;

  /// 本地规则集与远程目录索引缓存目录。
  Directory get cacheDir =>
      _cacheDir ??
      Directory(
        '${Directory.systemTemp.path}${Platform.pathSeparator}meridian_rulesets',
      );

  /// 远程官方规则集目录索引缓存文件（精简 `{tag, kind}` JSON 数组）。
  File get remoteCatalogCacheFile => File(
        '${cacheDir.path}${Platform.pathSeparator}remote_catalog_index.json',
      );

  /// 从本地缓存加载已同步的远程官方规则集目录。
  ///
  /// 文件缺失、损坏或结构非法时返回空列表，不向外抛异常。
  Future<List<RuleSetCatalogItem>> loadCachedRemoteCatalog({
    String? rulesetsDir,
  }) async {
    final file = _catalogCacheFile(rulesetsDir);
    if (!file.existsSync()) return const <RuleSetCatalogItem>[];
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return const <RuleSetCatalogItem>[];
      final byTag = <String, RuleSetCatalogItem>{};
      for (final raw in decoded) {
        if (raw is! Map) continue;
        final tag = (raw['tag'] as String?)?.trim() ?? '';
        if (tag.isEmpty) continue;
        final rawKind = (raw['kind'] as String?)?.trim().toLowerCase() ?? '';
        final kind = rawKind == 'geoip' ||
                (rawKind.isEmpty && tag.startsWith('geoip-'))
            ? 'geoip'
            : 'geosite';
        byTag.putIfAbsent(
          tag,
          () => buildRemoteRuleSetCatalogItem(tag: tag, kind: kind),
        );
      }
      final items = byTag.values.toList()
        ..sort((a, b) => a.tag.compareTo(b.tag));
      return List<RuleSetCatalogItem>.unmodifiable(items);
    } catch (_) {
      return const <RuleSetCatalogItem>[];
    }
  }

  /// 同步 `SagerNet/sing-geosite` 与 `SagerNet/sing-geoip` 官方完整规则集目录。
  ///
  /// 优先请求 jsDelivr Data API，失败或返回空列表时回退 GitHub Git Trees API；
  /// 去重后以精简 `[{tag, kind}]` 原子写入 `remote_catalog_index.json`。
  Future<List<RuleSetCatalogItem>> syncRemoteCatalog({
    String? rulesetsDir,
    bool viaProxy = false,
    int mixedPort = 7890,
  }) async {
    const sources = <({String kind, String jsDelivrUrl, String githubUrl})>[
      (
        kind: 'geosite',
        jsDelivrUrl:
            'https://data.jsdelivr.com/v1/packages/gh/SagerNet/sing-geosite@rule-set?structure=flat',
        githubUrl:
            'https://api.github.com/repos/SagerNet/sing-geosite/git/trees/rule-set',
      ),
      (
        kind: 'geoip',
        jsDelivrUrl:
            'https://data.jsdelivr.com/v1/packages/gh/SagerNet/sing-geoip@rule-set?structure=flat',
        githubUrl:
            'https://api.github.com/repos/SagerNet/sing-geoip/git/trees/rule-set',
      ),
    ];

    final byTag = <String, ({RuleSetCatalogItem item, String kind})>{};
    final errors = <String>[];

    for (final source in sources) {
      List<RuleSetCatalogItem> fetched = const <RuleSetCatalogItem>[];
      try {
        final bytes = await _fetch(
          Uri.parse(source.jsDelivrUrl),
          viaProxy: viaProxy,
          proxyPort: mixedPort,
        );
        fetched = parseJsDelivrRuleSetCatalog(
          utf8.decode(bytes, allowMalformed: true),
          kind: source.kind,
        );
        if (fetched.isEmpty) {
          errors.add('${source.kind} jsDelivr 返回空目录');
        }
      } catch (error) {
        errors.add('${source.kind} jsDelivr: ${_cleanError(error)}');
      }

      if (fetched.isEmpty) {
        try {
          final bytes = await _fetch(
            Uri.parse(source.githubUrl),
            viaProxy: viaProxy,
            proxyPort: mixedPort,
          );
          fetched = parseGithubTreeRuleSetCatalog(
            utf8.decode(bytes, allowMalformed: true),
            kind: source.kind,
          );
          if (fetched.isEmpty) {
            errors.add('${source.kind} GitHub 返回空目录');
          }
        } catch (error) {
          errors.add('${source.kind} GitHub: ${_cleanError(error)}');
        }
      }

      for (final item in fetched) {
        byTag.putIfAbsent(
          item.tag,
          () => (item: item, kind: source.kind),
        );
      }
    }

    if (byTag.isEmpty) {
      throw StateError(
        errors.isEmpty
            ? '未获取到官方规则集目录'
            : '官方规则集目录同步失败：${errors.join('；')}',
      );
    }

    final entries = byTag.values.toList()
      ..sort((a, b) => a.item.tag.compareTo(b.item.tag));
    final compact = [
      for (final entry in entries)
        <String, String>{'tag': entry.item.tag, 'kind': entry.kind},
    ];
    final target = _catalogCacheFile(rulesetsDir);
    await _writeBytesAtomically(
      target.path,
      utf8.encode(jsonEncode(compact)),
    );
    return List<RuleSetCatalogItem>.unmodifiable(
      entries.map((entry) => entry.item),
    );
  }

  File _catalogCacheFile(String? rulesetsDir) {
    final trimmed = rulesetsDir?.trim() ?? '';
    if (trimmed.isNotEmpty) {
      return File(
        '$trimmed${Platform.pathSeparator}remote_catalog_index.json',
      );
    }
    return remoteCatalogCacheFile;
  }

  /// 生成去重后的候选下载地址。
  ///
  /// 优先级：规则集指定的自定义源 → 规则集自身 `url` → 规则集中心模板 →
  /// 其余已启用自定义源（按顺序回退）。
  List<String> resolveCandidateUrls(
    RouteRuleSetEntry entry,
    AppSettings settings,
  ) {
    final seen = <String>{};
    void add(String? value) {
      final trimmed = value?.trim() ?? '';
      if (trimmed.isNotEmpty) seen.add(trimmed);
    }

    final source = _sourceById(settings, entry.sourceId);
    if (source != null) {
      add(renderRuleSetUrlTemplate(
        source.urlTemplate,
        tag: entry.tag,
        format: entry.format,
      ));
    }
    add(entry.url);
    add(renderRuleSetUrlTemplate(
      settings.ruleSetHubTemplate,
      tag: entry.tag,
      format: entry.format,
    ));
    for (final candidate in settings.ruleSetSources) {
      if (!candidate.enabled) continue;
      add(renderRuleSetUrlTemplate(
        candidate.urlTemplate,
        tag: entry.tag,
        format: entry.format,
      ));
    }
    return seen.toList(growable: false);
  }

  /// 下载单条规则集并原子写入本地缓存。
  ///
  /// [viaProxy] 为 true 且 [proxyPort] 有效时，默认 fetcher 会经
  /// `127.0.0.1:<proxyPort>` 下载；注入 fetcher 时由测试自行决定。
  Future<RuleSetDownloadResult> downloadRuleSet({
    required RouteRuleSetEntry entry,
    required AppSettings settings,
    required String rulesetsDir,
    bool viaProxy = false,
    int? proxyPort,
  }) async {
    final tag = entry.tag.trim();
    if (tag.isEmpty) {
      return const RuleSetDownloadResult.failure('规则集 tag 不能为空');
    }

    if (entry.type == RouteRuleSetType.local) {
      final path = entry.path.trim();
      if (path.isEmpty || !File(path).existsSync()) {
        return RuleSetDownloadResult.failure('本地规则集文件不存在：$path');
      }
      return RuleSetDownloadResult.success(localPath: path, sourceUrl: path);
    }

    final urls = resolveCandidateUrls(entry, settings);
    if (urls.isEmpty) {
      return RuleSetDownloadResult.failure('没有可用的规则集下载地址（$tag）');
    }

    final errors = <String>[];
    for (final rawUrl in urls) {
      Uri uri;
      try {
        uri = Uri.parse(rawUrl);
        if (!uri.hasScheme ||
            (uri.scheme != 'http' && uri.scheme != 'https')) {
          throw const FormatException('只支持 http/https 地址');
        }
      } catch (error) {
        errors.add('$rawUrl: $error');
        continue;
      }

      try {
        final bytes = await _fetch(
          uri,
          viaProxy: viaProxy,
          proxyPort: proxyPort,
        );
        _validateBytes(bytes, entry.format, rawUrl);
        final target = ruleSetFilePath(rulesetsDir, entry);
        await _writeBytesAtomically(target, bytes);
        await _writeMeta(
          rulesetsDir: rulesetsDir,
          entry: entry,
          sourceUrl: rawUrl,
          sizeBytes: bytes.length,
        );
        return RuleSetDownloadResult.success(
          localPath: target,
          sourceUrl: rawUrl,
        );
      } catch (error) {
        errors.add('$rawUrl: ${_cleanError(error)}');
      }
    }

    return RuleSetDownloadResult.failure(
      '规则集 $tag 下载失败：${errors.join('；')}',
    );
  }

  /// 扫描缓存目录，返回 `tag -> 有效文件绝对路径`。
  ///
  /// 跳过 `.tmp`、`.meta.json`、空文件与内容不合法的规则集。文件对应的
  /// meta 里记录了原始 tag（文件名可能被安全化处理过）。
  Map<String, String> scanLocalRuleSetPaths(String rulesetsDir) {
    final dir = Directory(rulesetsDir);
    if (!dir.existsSync()) return const {};
    final result = <String, String>{};
    List<FileSystemEntity> entities;
    try {
      entities = dir.listSync(followLinks: false);
    } on FileSystemException {
      return const {};
    }
    for (final entity in entities) {
      if (entity is! File) continue;
      final lower = entity.path.toLowerCase();
      if (lower.endsWith('.tmp') || lower.endsWith('.meta.json')) continue;
      final format = lower.endsWith('.srs')
          ? RouteRuleSetFormat.binary
          : lower.endsWith('.json')
              ? RouteRuleSetFormat.source
              : null;
      if (format == null) continue;
      final bytes = _readBytesQuietly(entity);
      if (bytes == null || !_isValidBytes(bytes, format)) continue;
      final base = _baseNameWithoutExtension(entity.path);
      final tag = _tagFromMeta(rulesetsDir, base) ?? base;
      if (tag.trim().isEmpty) continue;
      result.putIfAbsent(tag.trim(), () => entity.absolute.path);
    }
    return result;
  }

  /// 汇总「当前生效配置自带」与「用户自定义」规则集的缓存状态。
  Future<List<RuleSetCacheStatus>> inspectRuleSets({
    required String rulesetsDir,
    required AppSettings settings,
    Map<String, dynamic>? activeConfig,
  }) async {
    final local = scanLocalRuleSetPaths(rulesetsDir);
    final descriptors = <String, _RuleSetDescriptor>{};

    final activeRoute = activeConfig?['route'];
    if (activeRoute is Map) {
      for (final raw in _asMapList(activeRoute['rule_set'])) {
        final tag = (raw['tag'] as String?)?.trim() ?? '';
        if (tag.isEmpty) continue;
        descriptors[tag] = _RuleSetDescriptor(
          tag: tag,
          type: RouteRuleSetType.fromId(raw['type'] as String?),
          format: RouteRuleSetFormat.fromId(raw['format'] as String?),
          origin: RuleSetOrigin.activeConfig,
          url: (raw['url'] as String?) ?? '',
          path: (raw['path'] as String?) ?? '',
          inActiveConfig: true,
        );
      }
    }

    for (final entry in settings.routeRuleSets) {
      final tag = entry.tag.trim();
      if (tag.isEmpty) continue;
      final existing = descriptors[tag];
      if (existing != null) {
        // 配置文件自带的定义是运行时真源；只补齐来源地址与激活标记。
        descriptors[tag] = existing.copyWith(
          url: existing.url.trim().isEmpty ? entry.url : existing.url,
          inActiveConfig: true,
        );
        continue;
      }
      descriptors[tag] = _RuleSetDescriptor(
        tag: tag,
        type: entry.type,
        format: entry.format,
        origin: findRuleSetPreset(tag) == null
            ? RuleSetOrigin.userCustom
            : RuleSetOrigin.preset,
        url: entry.url,
        path: entry.path,
        inActiveConfig: false,
        entry: entry,
      );
    }

    // 磁盘上的孤儿缓存：settings.json 丢了 routeRuleSets、或配置文件切走
    // 后，文件仍然存在。它们不参与当前配置，但必须展示为已缓存，否则用户
    // 会以为下载成果在重启后蒸发了。
    for (final entry in local.entries) {
      final tag = entry.key.trim();
      if (tag.isEmpty || descriptors.containsKey(tag)) continue;
      final meta = _readMeta(
        rulesetsDir,
        _baseNameWithoutExtension(entry.value),
      );
      final lower = entry.value.toLowerCase();
      descriptors[tag] = _RuleSetDescriptor(
        tag: tag,
        type: RouteRuleSetType.remote,
        format: lower.endsWith('.srs')
            ? RouteRuleSetFormat.binary
            : RouteRuleSetFormat.source,
        origin: findRuleSetPreset(tag) == null
            ? RuleSetOrigin.userCustom
            : RuleSetOrigin.preset,
        url: meta?.sourceUrl ?? '',
        path: '',
        inActiveConfig: false,
      );
    }

    final statuses = <RuleSetCacheStatus>[];
    for (final descriptor in descriptors.values) {
      statuses.add(_statusFor(
        descriptor,
        settings: settings,
        local: local,
        rulesetsDir: rulesetsDir,
      ));
    }
    statuses.sort((a, b) => a.tag.compareTo(b.tag));
    return statuses;
  }

  /// 删除一条规则集的本地缓存与 meta。
  Future<void> clearCache(String rulesetsDir, String tag) async {
    final normalized = tag.trim();
    if (normalized.isEmpty) return;
    final base = _safeTag(normalized);
    for (final ext in const ['srs', 'json']) {
      final file = File('$rulesetsDir${Platform.pathSeparator}$base.$ext');
      if (file.existsSync()) {
        try {
          await file.delete();
        } on FileSystemException {
          // 删除失败留给下次刷新状态继续展示；不向上抛。
        }
      }
    }
    final meta = File(
      '$rulesetsDir${Platform.pathSeparator}$base.meta.json',
    );
    if (meta.existsSync()) {
      try {
        await meta.delete();
      } on FileSystemException {
        // 同上。
      }
    }
  }

  /// 规则集缓存文件路径（不保证已存在）。
  String ruleSetFilePath(String rulesetsDir, RouteRuleSetEntry entry) {
    final ext = entry.format == RouteRuleSetFormat.binary ? 'srs' : 'json';
    final base = _safeTag(entry.tag);
    return '$rulesetsDir${Platform.pathSeparator}$base.$ext';
  }

  // ---------------------------------------------------------------------
  // internals
  // ---------------------------------------------------------------------

  RuleSetSource? _sourceById(AppSettings settings, String sourceId) {
    final wanted = sourceId.trim();
    if (wanted.isEmpty) return null;
    for (final source in settings.ruleSetSources) {
      if (source.enabled && source.id == wanted) return source;
    }
    return null;
  }

  Future<List<int>> _fetch(
    Uri uri, {
    required bool viaProxy,
    int? proxyPort,
  }) {
    final injected = _fetcher;
    if (injected != null) {
      return injected(uri, timeout: timeout);
    }
    return Future<List<int>>(() async {
      final client = HttpClient()..connectionTimeout = timeout;
      if (viaProxy && proxyPort != null && proxyPort > 0) {
        client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
      }
      try {
        final request = await client.getUrl(uri);
        request.headers.set(
          HttpHeaders.userAgentHeader,
          'Meridian-RuleSet/1.0',
        );
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) {
          await response.drain<void>();
          throw HttpException('HTTP ${response.statusCode}', uri: uri);
        }
        final builder = BytesBuilder(copy: false);
        await for (final chunk in response) {
          builder.add(chunk);
        }
        return builder.takeBytes();
      } finally {
        client.close(force: true);
      }
    }).timeout(timeout);
  }

  void _validateBytes(
    List<int> bytes,
    RouteRuleSetFormat format,
    String sourceUrl,
  ) {
    if (!_isValidBytes(bytes, format)) {
      throw FormatException(
        '响应不是合法的 ${format == RouteRuleSetFormat.binary ? '.srs' : '.json'} 规则集',
        sourceUrl,
      );
    }
  }

  bool _isValidBytes(List<int> bytes, RouteRuleSetFormat format) {
    if (bytes.length < 3) return false;
    if (format == RouteRuleSetFormat.binary) {
      return bytes[0] == 0x53 && bytes[1] == 0x52 && bytes[2] == 0x53;
    }
    try {
      var text = utf8.decode(bytes);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      return jsonDecode(text) is Map;
    } catch (_) {
      return false;
    }
  }

  Future<void> _writeBytesAtomically(String targetPath, List<int> bytes) async {
    // 便携版首次启动时 rulesets/ 可能还不存在；落盘前自己补齐，不能依赖
    // 调用方一定先创建目录。
    await Directory(File(targetPath).parent.path).create(recursive: true);
    final tmp = File(
      '$targetPath.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      final target = File(targetPath);
      if (target.existsSync()) await target.delete();
      await tmp.rename(target.path);
    } catch (_) {
      if (tmp.existsSync()) {
        try {
          await tmp.delete();
        } on FileSystemException {
          // 清理失败不掩盖原始错误。
        }
      }
      rethrow;
    }
  }

  Future<void> _writeMeta({
    required String rulesetsDir,
    required RouteRuleSetEntry entry,
    required String sourceUrl,
    required int sizeBytes,
  }) async {
    final base = _safeTag(entry.tag);
    final target = '$rulesetsDir${Platform.pathSeparator}$base.meta.json';
    final tmp = File(
      '$target.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      final payload = jsonEncode({
        'tag': entry.tag.trim(),
        'sourceUrl': sourceUrl,
        'format': entry.format.id,
        'updatedAt': DateTime.now().toIso8601String(),
        'sizeBytes': sizeBytes,
      });
      await tmp.writeAsString(payload, flush: true);
      final file = File(target);
      if (file.existsSync()) await file.delete();
      await tmp.rename(target);
    } catch (_) {
      if (tmp.existsSync()) {
        try {
          await tmp.delete();
        } on FileSystemException {
          // meta 写入失败不影响规则集本身可用。
        }
      }
    }
  }

  RuleSetCacheStatus _statusFor(
    _RuleSetDescriptor descriptor, {
    required AppSettings settings,
    required Map<String, String> local,
    required String rulesetsDir,
  }) {
    final tag = descriptor.tag;
    final entry = descriptor.entry;
    var sourceUrl = descriptor.url.trim();
    if (sourceUrl.isEmpty && entry != null) {
      final candidates = resolveCandidateUrls(entry, settings);
      if (candidates.isNotEmpty) sourceUrl = candidates.first;
    }

    if (descriptor.type == RouteRuleSetType.local) {
      final path = descriptor.path.trim();
      final file = path.isEmpty ? null : File(path);
      if (file != null && file.existsSync()) {
        final stat = file.statSync();
        return RuleSetCacheStatus(
          tag: tag,
          origin: descriptor.origin,
          type: descriptor.type,
          format: descriptor.format,
          state: RuleSetDownloadState.localFile,
          sourceUrl: sourceUrl,
          localPath: file.absolute.path,
          sizeBytes: stat.size,
          updatedAt: stat.modified,
          inActiveConfig: descriptor.inActiveConfig,
        );
      }
      return RuleSetCacheStatus(
        tag: tag,
        origin: descriptor.origin,
        type: descriptor.type,
        format: descriptor.format,
        state: RuleSetDownloadState.failed,
        sourceUrl: sourceUrl,
        lastError: '本地规则集文件不存在',
        inActiveConfig: descriptor.inActiveConfig,
      );
    }

    final cachedPath = local[tag];
    if (cachedPath != null) {
      final file = File(cachedPath);
      final stat = file.existsSync() ? file.statSync() : null;
      final meta = _readMeta(
        rulesetsDir,
        _baseNameWithoutExtension(cachedPath),
      );
      final metaSource = meta?.sourceUrl.trim() ?? '';
      if (metaSource.isNotEmpty) sourceUrl = metaSource;
      return RuleSetCacheStatus(
        tag: tag,
        origin: descriptor.origin,
        type: descriptor.type,
        format: descriptor.format,
        state: RuleSetDownloadState.cached,
        sourceUrl: sourceUrl,
        localPath: file.absolute.path,
        sizeBytes: (meta?.sizeBytes ?? 0) > 0
            ? meta!.sizeBytes
            : (stat?.size ?? 0),
        updatedAt: meta?.updatedAt ?? stat?.modified,
        inActiveConfig: descriptor.inActiveConfig,
      );
    }

    return RuleSetCacheStatus(
      tag: tag,
      origin: descriptor.origin,
      type: descriptor.type,
      format: descriptor.format,
      state: RuleSetDownloadState.notCached,
      sourceUrl: sourceUrl,
      inActiveConfig: descriptor.inActiveConfig,
    );
  }

  String? _tagFromMeta(String rulesetsDir, String base) {
    final tag = _readMeta(rulesetsDir, base)?.tag.trim() ?? '';
    return tag.isEmpty ? null : tag;
  }

  /// 读取并完整解析 `<base>.meta.json`。
  ///
  /// meta 损坏时返回 null，由调用方按文件名 / 文件 mtime 兜底；不要让一次
  /// 脏 meta 把整批缓存状态打空。
  _RuleSetMeta? _readMeta(String rulesetsDir, String base) {
    final file = File(
      '$rulesetsDir${Platform.pathSeparator}$base.meta.json',
    );
    if (!file.existsSync()) return null;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final tag = (map['tag'] as String?)?.trim() ?? '';
      final sourceUrl = (map['sourceUrl'] as String?)?.trim() ?? '';
      final updatedRaw = (map['updatedAt'] as String?)?.trim() ?? '';
      return _RuleSetMeta(
        tag: tag,
        sourceUrl: sourceUrl,
        format: RouteRuleSetFormat.fromId(map['format'] as String?),
        updatedAt: DateTime.tryParse(updatedRaw),
        sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  List<int>? _readBytesQuietly(File file) {
    try {
      final bytes = file.readAsBytesSync();
      return bytes.isEmpty ? null : bytes;
    } on FileSystemException {
      return null;
    }
  }

  String _baseNameWithoutExtension(String path) {
    final name = path.split(RegExp(r'[/\\]')).last;
    final dot = name.lastIndexOf('.');
    return dot <= 0 ? name : name.substring(0, dot);
  }

  String _safeTag(String tag) {
    final safe = tag
        .trim()
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'[. ]+$'), '');
    if (safe.isEmpty || safe == '.' || safe == '..') return 'rule-set';
    return safe;
  }

  String _cleanError(Object error) =>
      error.toString().replaceFirst('Exception: ', '');

  List<Map<String, dynamic>> _asMapList(Object? value) {
    if (value is! List) return const [];
    return value
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }
}

class _RuleSetDescriptor {
  const _RuleSetDescriptor({
    required this.tag,
    required this.type,
    required this.format,
    required this.origin,
    required this.url,
    required this.path,
    required this.inActiveConfig,
    this.entry,
  });

  final String tag;
  final RouteRuleSetType type;
  final RouteRuleSetFormat format;
  final RuleSetOrigin origin;
  final String url;
  final String path;
  final bool inActiveConfig;
  final RouteRuleSetEntry? entry;

  _RuleSetDescriptor copyWith({
    String? tag,
    RouteRuleSetType? type,
    RouteRuleSetFormat? format,
    RuleSetOrigin? origin,
    String? url,
    String? path,
    bool? inActiveConfig,
    RouteRuleSetEntry? entry,
  }) {
    return _RuleSetDescriptor(
      tag: tag ?? this.tag,
      type: type ?? this.type,
      format: format ?? this.format,
      origin: origin ?? this.origin,
      url: url ?? this.url,
      path: path ?? this.path,
      inActiveConfig: inActiveConfig ?? this.inActiveConfig,
      entry: entry ?? this.entry,
    );
  }
}

class _RuleSetMeta {
  const _RuleSetMeta({
    required this.tag,
    required this.sourceUrl,
    required this.format,
    required this.updatedAt,
    required this.sizeBytes,
  });

  final String tag;
  final String sourceUrl;
  final RouteRuleSetFormat format;
  final DateTime? updatedAt;
  final int sizeBytes;
}
