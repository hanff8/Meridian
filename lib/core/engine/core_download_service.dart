import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// sing-box 核心的发布通道。
///
/// 官方仓库通过 tag 区分两条线：
///   * release → 形如 `v1.14.6`，稳定版；
///   * alpha   → 形如 `v1.15.0-alpha.12`，预发布版。
enum CoreChannel {
  release('release', 'Release', '稳定版，适合日常使用'),
  alpha('alpha', 'Alpha', '预发布版，包含尚未稳定的新特性');

  const CoreChannel(this.id, this.label, this.description);
  final String id;
  final String label;
  final String description;
}

/// 某个通道上的一次发布。
class CoreRelease {
  const CoreRelease({
    required this.tag,
    required this.version,
    required this.channel,
    required this.publishedAt,
    required this.htmlUrl,
    this.prerelease = false,
  });

  /// 原始 tag，如 `v1.14.6`。
  final String tag;

  /// 去掉前缀 v 的版本号，如 `1.14.6`。
  final String version;
  final CoreChannel channel;
  final DateTime? publishedAt;
  final String htmlUrl;
  final bool prerelease;
}

/// 本地已安装核心的概况。
class InstalledCore {
  const InstalledCore({
    required this.path,
    this.version = '',
    this.sizeBytes = 0,
    this.installedAt,
  });

  final String path;
  final String version;
  final int sizeBytes;
  final DateTime? installedAt;

  bool get exists => File(path).existsSync();
}

/// 下载进度。
class CoreDownloadProgress {
  const CoreDownloadProgress({
    required this.receivedBytes,
    required this.totalBytes,
  });

  final int receivedBytes;
  final int totalBytes;

  double get ratio =>
      totalBytes <= 0 ? 0 : (receivedBytes / totalBytes).clamp(0.0, 1.0);

  String get label {
    if (totalBytes <= 0) return _fmt(receivedBytes);
    return '${_fmt(receivedBytes)} / ${_fmt(totalBytes)}';
  }

  static String _fmt(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB'];
    var value = bytes / 1024.0;
    var i = 0;
    while (value >= 1024 && i < units.length - 1) {
      value /= 1024;
      i++;
    }
    return '${value.toStringAsFixed(1)} ${units[i]}';
  }
}

/// 一次下载安装的结果。
///
/// `sha256` 始终是本地实际计算出的归档摘要，方便用户在日志/界面上核对；
/// `verified` 表示是否拿到了官方发布侧提供的期望值并比对通过。
class CoreDownloadReceipt {
  const CoreDownloadReceipt({
    required this.path,
    required this.sha256,
    this.expectedSha256,
    this.verified = false,
    this.backupPath,
  });

  final String path;
  final String sha256;
  final String? expectedSha256;
  final bool verified;

  /// 替换前旧核心的备份路径；首次安装时为 null。
  final String? backupPath;
}

/// sing-box 核心的下载、安装与版本检测。
///
/// 数据源是可配置的 GitHub 仓库，默认指向官方 SagerNet/sing-box。
/// 所有网络失败都以异常上抛，由 UI 层决定如何提示，不做静默兜底。
class CoreDownloadService {
  CoreDownloadService({
    this.repo = defaultRepo,
    http.Client? client,
    HttpClient? proxyClient,
  })  : _client = client ?? http.Client(),
        _injectedProxyClient = proxyClient;

  /// 默认仓库（官方）。用户可在设置里改成自建镜像或 fork。
  static const defaultRepo = 'SagerNet/sing-box';

  /// 托管核心的目录名，位于应用数据目录下。
  static const managedSubdir = 'core';

  /// 备份文件的后缀：`sing-box.exe.bak`。
  static const backupSuffix = '.bak';

  String repo;
  final http.Client _client;

  /// 测试可注入的 HttpClient；生产环境按需创建并设置 findProxy。
  final HttpClient? _injectedProxyClient;

  /// 下载镜像加速前缀，例如 `https://ghproxy.net/`。
  ///
  /// 只作用于下载与校验文件的 URL，GitHub API 元数据请求保持直连，
  /// 避免镜像站不支持 API 导致版本检测整体失效。
  String mirrorPrefix = '';

  /// 是否通过本机 Mixed 入站代理下载。
  bool viaProxy = false;
  int proxyPort = 7890;

  /// 最近一次下载的实际 SHA256（供界面展示）。
  String? lastComputedSha256;

  /// 最近一次下载拿到的期望 SHA256（发布侧提供时）。
  String? lastExpectedSha256;

  Uri _apiUri(String path, [Map<String, String>? query]) => Uri.https(
        'api.github.com',
        '/repos/$repo/$path',
        query,
      );

  /// 拉取指定通道的最新发布。
  ///
  /// GitHub 的 `/releases` 接口按发布时间倒序返回，且 alpha 版本会以
  /// prerelease 标记出现。这里先取列表，再按通道筛第一条，
  /// 避免依赖 `/releases/latest`（它只会返回稳定版）。
  Future<CoreRelease?> fetchLatest(CoreChannel channel) async {
    // 先走 API：能拿到发布时间与准确的 prerelease 标记。
    // 但 GitHub 匿名 API 限流很低（每 IP 每小时 60 次），
    // 一旦耗尽就必须有兜底，否则下载页会完全不可用。
    try {
      final fromApi = await _fetchFromApi(channel);
      if (fromApi != null) return fromApi;
    } on HttpException catch (e) {
      // 403/429 限流时继续尝试 HTML 兜底；其他错误直接上抛。
      final isRateLimited = e.message.contains('403') ||
          e.message.contains('429');
      if (!isRateLimited) rethrow;
      _lastSource = CoreReleaseSource.htmlFallback;
    }
    return _fetchFromHtml(channel);
  }

  /// 最近一次成功获取发布信息所用的数据源，供 UI 提示。
  CoreReleaseSource get lastSource => _lastSource;
  CoreReleaseSource _lastSource = CoreReleaseSource.api;

  Future<CoreRelease?> _fetchFromApi(CoreChannel channel) async {
    final resp = await _client
        .get(
          _apiUri('releases', const {'per_page': '30'}),
          headers: const {'Accept': 'application/vnd.github+json'},
        )
        .timeout(const Duration(seconds: 20));

    if (resp.statusCode != 200) {
      throw HttpException(
        'GitHub 返回 ${resp.statusCode}，请检查仓库地址或网络',
        uri: _apiUri('releases'),
      );
    }

    final list = jsonDecode(utf8.decode(resp.bodyBytes)) as List<dynamic>;
    for (final item in list) {
      final map = item as Map<String, dynamic>;
      final tag = (map['tag_name'] as String?)?.trim() ?? '';
      if (tag.isEmpty) continue;
      final prerelease = map['prerelease'] == true;
      final isAlphaTag = tag.toLowerCase().contains('alpha');
      final matches = channel == CoreChannel.alpha
          ? (prerelease || isAlphaTag)
          : (!prerelease && !isAlphaTag);
      if (!matches) continue;

      _lastSource = CoreReleaseSource.api;
      return CoreRelease(
        tag: tag,
        version: _stripPrefix(tag),
        channel: channel,
        publishedAt: DateTime.tryParse(
          (map['published_at'] as String?) ?? '',
        ),
        htmlUrl: (map['html_url'] as String?) ??
            'https://github.com/$repo/releases/tag/$tag',
        prerelease: prerelease,
      );
    }
    return null;
  }

  /// 从 releases 页面 HTML 提取 tag。
  ///
  /// 页面上以 `releases/tag/<tag>` 的形式列出最近若干次发布，
  /// 顺序即发布时间倒序。不含时间戳，因此 publishedAt 为 null，
  /// 页面只用于"有没有新版本"的判断，够了。
  Future<CoreRelease?> _fetchFromHtml(CoreChannel channel) async {
    final resp = await _client
        .get(
          Uri.parse('https://github.com/$repo/releases'),
          headers: const {'Accept': 'text/html'},
        )
        .timeout(const Duration(seconds: 20));

    if (resp.statusCode != 200) {
      throw HttpException(
        '发布页返回 ${resp.statusCode}',
        uri: Uri.parse('https://github.com/$repo/releases'),
      );
    }

    final html = utf8.decode(resp.bodyBytes, allowMalformed: true);
    final pattern = RegExp(r'releases/tag/([A-Za-z0-9.\-_]+)');
    final seen = <String>{};
    for (final match in pattern.allMatches(html)) {
      final tag = match.group(1);
      if (tag == null || tag.isEmpty || !seen.add(tag)) continue;
      final isAlphaTag = tag.toLowerCase().contains('alpha');
      final matches =
          channel == CoreChannel.alpha ? isAlphaTag : !isAlphaTag;
      if (!matches) continue;

      _lastSource = CoreReleaseSource.htmlFallback;
      return CoreRelease(
        tag: tag,
        version: _stripPrefix(tag),
        channel: channel,
        publishedAt: null,
        htmlUrl: 'https://github.com/$repo/releases/tag/$tag',
        prerelease: isAlphaTag,
      );
    }
    return null;
  }

  /// 同时拉取两条通道，用于下载页并排展示。
  Future<Map<CoreChannel, CoreRelease?>> fetchBothChannels() async {
    final results = await Future.wait([
      fetchLatest(CoreChannel.release).catchError((_) => null),
      fetchLatest(CoreChannel.alpha).catchError((_) => null),
    ]);
    return {
      CoreChannel.release: results[0],
      CoreChannel.alpha: results[1],
    };
  }

  static String _stripPrefix(String tag) =>
      tag.startsWith('v') || tag.startsWith('V') ? tag.substring(1) : tag;

  /// 当前平台对应的发布资源文件名。
  static String assetName(String version, {bool alpha = false}) {
    // 官方产物命名：sing-box-1.14.6-windows-amd64.zip
    // alpha 版本同样带完整版本号，alpha 参数仅为可读性保留。
    final suffix = alpha ? '' : '';
    if (Platform.isWindows) {
      final arch = _isArm64 ? 'arm64' : 'amd64';
      return 'sing-box-$version-windows-$arch$suffix.zip';
    }
    if (Platform.isMacOS) {
      final arch = _isArm64 ? 'arm64' : 'amd64';
      return 'sing-box-$version-darwin-$arch$suffix.tar.gz';
    }
    if (Platform.isLinux) {
      final arch = _isArm64 ? 'arm64' : 'amd64';
      return 'sing-box-$version-linux-$arch$suffix.tar.gz';
    }
    // 移动端不走外部进程核心
    return 'sing-box-$version-${Platform.operatingSystem}$suffix';
  }

  static bool get _isArm64 {
    final arch = Platform.version.toLowerCase();
    return arch.contains('arm64') || arch.contains('aarch64');
  }

  /// 下载并解压核心到 [managedDir]。
  ///
  /// 成功后返回安装后的可执行文件路径。解压使用系统自带工具
  /// （Windows 用 PowerShell 的 Expand-Archive，Unix 用 tar），
  /// 避免引入第三方归档依赖。
  Future<String> download({
    required CoreRelease release,
    required String managedDir,
    void Function(CoreDownloadProgress)? onProgress,
    String? expectedSha256,
  }) async {
    final receipt = await downloadWithReceipt(
      release: release,
      managedDir: managedDir,
      onProgress: onProgress,
      expectedSha256: expectedSha256,
    );
    return receipt.path;
  }

  /// 下载、校验、备份旧核心并解压安装。
  ///
  /// 顺序刻意固定为「下载 -> SHA256 校验 -> 备份旧二进制 -> 解压替换」：
  /// 校验失败时直接删除临时归档，旧核心完全不动；只有校验通过才备份并
  /// 替换，保证用户随时可以「一键回滚到上一版本」。
  Future<CoreDownloadReceipt> downloadWithReceipt({
    required CoreRelease release,
    required String managedDir,
    void Function(CoreDownloadProgress)? onProgress,
    String? expectedSha256,
  }) async {
    final asset = assetName(
      release.version,
      alpha: release.channel == CoreChannel.alpha,
    );
    final rawUrl =
        'https://github.com/$repo/releases/download/${release.tag}/$asset';
    final url = Uri.parse(applyMirror(rawUrl));

    await Directory(managedDir).create(recursive: true);
    final archivePath = '${managedDir.replaceAll(r'\', '/')}/_download_$asset';
    final archiveFile = File(archivePath);

    await _downloadArchive(url, archiveFile, onProgress);

    final digest = await sha256OfFile(archiveFile);
    final expected = (expectedSha256 ?? '').trim().isNotEmpty
        ? _normalizeDigest(expectedSha256!)
        : await _fetchReleaseChecksum(release, asset);
    lastComputedSha256 = digest;
    lastExpectedSha256 = expected;
    if (expected != null && expected.isNotEmpty && expected != digest) {
      if (archiveFile.existsSync()) await archiveFile.delete();
      throw HttpException(
        'SHA256 校验失败：期望 $expected，实际 $digest。'
        '已保留当前核心，未做替换。',
        uri: url,
      );
    }

    // 替换前把旧二进制原子备份一份，供 rollback 使用。
    String? backupPath;
    final previousBinary = _locateInstalledBinary(managedDir);
    if (previousBinary != null) {
      backupPath = await _backupExisting(previousBinary);
    }

    await _extract(archivePath, managedDir);
    // 清理压缩包，避免占用双倍空间
    if (archiveFile.existsSync()) await archiveFile.delete();

    final binary = _locateInstalledBinary(managedDir);
    if (binary == null) {
      throw HttpException('解压完成但未找到核心可执行文件', uri: url);
    }
    return CoreDownloadReceipt(
      path: binary,
      sha256: digest,
      expectedSha256: expected,
      verified: expected != null && expected.isNotEmpty,
      backupPath: backupPath,
    );
  }

  /// 把镜像前缀清洁地拼到 GitHub URL 前面。
  String applyMirror(String url) {
    final prefix = mirrorPrefix.trim();
    if (prefix.isEmpty) return url;
    if (url.startsWith(prefix)) return url;
    return prefix.endsWith('/') ? '$prefix$url' : '$prefix/$url';
  }

  Future<void> _downloadArchive(
    Uri url,
    File archiveFile,
    void Function(CoreDownloadProgress)? onProgress,
  ) async {
    if (viaProxy) {
      final client = _injectedProxyClient ?? HttpClient();
      final ownsClient = _injectedProxyClient == null;
      try {
        client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
        final request =
            await client.getUrl(url).timeout(const Duration(seconds: 30));
        final response =
            await request.close().timeout(const Duration(seconds: 30));
        if (response.statusCode != HttpStatus.ok) {
          throw HttpException('下载失败：HTTP ${response.statusCode}', uri: url);
        }
        final total = response.contentLength;
        var received = 0;
        final sink = archiveFile.openWrite();
        try {
          await for (final chunk in response) {
            sink.add(chunk);
            received += chunk.length;
            onProgress?.call(
              CoreDownloadProgress(
                receivedBytes: received,
                totalBytes: total,
              ),
            );
          }
        } finally {
          await sink.close();
        }
      } finally {
        if (ownsClient) client.close(force: true);
      }
      return;
    }

    final req = http.Request('GET', url);
    final resp = await _client.send(req).timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) {
      throw HttpException('下载失败：HTTP ${resp.statusCode}', uri: url);
    }

    final total = resp.contentLength ?? 0;
    var received = 0;
    final sink = archiveFile.openWrite();
    try {
      await for (final chunk in resp.stream) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(
          CoreDownloadProgress(
            receivedBytes: received,
            totalBytes: total,
          ),
        );
      }
    } finally {
      await sink.close();
    }
  }

  /// 尝试从发布附件读取期望摘要。
  ///
  /// 官方发布常见两种形式：`checksums.txt`（多行 `hash  filename`）和
  /// 单文件 `<asset>.sha256`。两者都不存在时返回 null，下载继续但
  /// `verified` 为 false。
  Future<String?> _fetchReleaseChecksum(
    CoreRelease release,
    String asset,
  ) async {
    final base =
        'https://github.com/$repo/releases/download/${release.tag}';
    for (final name in <String>['checksums.txt', '$asset.sha256']) {
      try {
        final uri = Uri.parse(applyMirror('$base/$name'));
        final resp = await _client
            .get(uri)
            .timeout(const Duration(seconds: 15));
        if (resp.statusCode != 200) continue;
        final parsed = parseChecksumText(
          utf8.decode(resp.bodyBytes, allowMalformed: true),
          asset,
        );
        if (parsed != null) return parsed;
      } catch (_) {
        // 没有校验附件是正常情况，继续尝试下一个候选。
      }
    }
    return null;
  }

  /// 从 checksums.txt / .sha256 文本里提取 [asset] 对应的 64 位十六进制摘要。
  static String? parseChecksumText(String text, String asset) {
    final lines = text.split(RegExp(r'\r?\n'));
    String? singleHash;
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final hashMatch = RegExp(r'^([a-fA-F0-9]{64})\b').firstMatch(line);
      if (hashMatch == null) continue;
      final hash = hashMatch.group(1)!.toLowerCase();
      final rest = line.substring(hashMatch.end).trim();
      if (rest.isEmpty) {
        singleHash ??= hash;
        continue;
      }
      final fileName = rest.replaceFirst(RegExp(r'^[* ]+'), '').trim();
      if (fileName == asset || fileName.endsWith('/$asset')) return hash;
    }
    return singleHash;
  }

  /// 计算文件 SHA256 的小写十六进制摘要。
  static Future<String> sha256OfFile(File file) async {
    final digest = await sha256.bind(file.openRead()).single;
    return digest.toString();
  }

  /// 计算内存字节的 SHA256（供测试与校验辅助使用）。
  static String sha256OfBytes(List<int> bytes) =>
      sha256.convert(bytes).toString();

  static String _normalizeDigest(String value) {
    var text = value.trim().toLowerCase();
    const prefix = 'sha256:';
    if (text.startsWith(prefix)) text = text.substring(prefix.length).trim();
    return text;
  }

  /// 原子备份旧二进制：
  ///   1. 复制到 `<binary>.bak.tmp`；
  ///   2. rename 覆盖成 `<binary>.bak`；
  ///   3. 写一份 `<binary>.bak.json` 元数据。
  Future<String> _backupExisting(String binaryPath) async {
    final backupPath = '$binaryPath$backupSuffix';
    final tmp = File('$backupPath.tmp');
    final backup = File(backupPath);
    try {
      if (tmp.existsSync()) await tmp.delete();
      await File(binaryPath).copy(tmp.path);
      if (backup.existsSync()) await backup.delete();
      await tmp.rename(backupPath);
      final stat = backup.statSync();
      await File('$backupPath.json').writeAsString(
        const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
          'binaryPath': binaryPath,
          'backupPath': backupPath,
          'sizeBytes': stat.size,
          'backedUpAt': DateTime.now().toUtc().toIso8601String(),
        }),
      );
      return backupPath;
    } catch (error) {
      if (tmp.existsSync()) {
        try {
          await tmp.delete();
        } catch (_) {}
      }
      throw HttpException('备份旧核心失败，已中止替换：$error');
    }
  }

  /// 查找当前托管目录里的核心二进制路径。
  String? managedBinaryPath(String managedDir) =>
      _locateInstalledBinary(managedDir);

  /// 是否存在可回滚的上一版本。
  bool hasBackup(String managedDir) {
    final binary = _locateInstalledBinary(managedDir);
    if (binary != null) {
      return File('$binary$backupSuffix').existsSync();
    }
    // 当前二进制缺失时，也允许从任一候选名的 .bak 恢复。
    final names = Platform.isWindows
        ? const ['sing-box.exe', 'merdian-core.exe']
        : const ['sing-box', 'merdian-core'];
    for (final name in names) {
      if (File('$managedDir/$name$backupSuffix').existsSync()) return true;
    }
    return false;
  }

  /// 一键回滚：把 `.bak` 恢复成正式二进制。
  ///
  /// 返回恢复后的路径；没有备份时返回 null。恢复本身也是先写临时文件再
  /// rename，避免中途失败留下半个可执行文件。
  Future<String?> rollback(String managedDir) async {
    final names = Platform.isWindows
        ? const ['sing-box.exe', 'merdian-core.exe']
        : const ['sing-box', 'merdian-core'];
    String? binary = _locateInstalledBinary(managedDir);
    File? backup;
    if (binary != null) {
      final candidate = File('$binary$backupSuffix');
      if (candidate.existsSync()) backup = candidate;
    }
    if (backup == null) {
      for (final name in names) {
        final candidate = File('$managedDir/$name$backupSuffix');
        if (candidate.existsSync()) {
          backup = candidate;
          binary ??= '$managedDir/$name';
          break;
        }
      }
    }
    if (backup == null || binary == null) return null;

    final tmp = File('$binary.rollback.tmp');
    try {
      if (tmp.existsSync()) await tmp.delete();
      await backup.copy(tmp.path);
      final target = File(binary);
      if (target.existsSync()) await target.delete();
      await tmp.rename(binary);
      if (!Platform.isWindows) {
        await Process.run('chmod', <String>['+x', binary]);
      }
      await File('$binary$backupSuffix.json').writeAsString(
        const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
          'binaryPath': binary,
          'rolledBackAt': DateTime.now().toUtc().toIso8601String(),
        }),
      );
      return binary;
    } catch (_) {
      if (tmp.existsSync()) {
        try {
          await tmp.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// 解压归档。归档内通常包含一层目录（如 `sing-box-1.14.6-windows-amd64/`），
  /// 这里把其中的可执行文件提升到 [managedDir] 根目录。
  Future<void> _extract(String archivePath, String managedDir) async {
    final tmp = Directory('$managedDir/_extract');
    if (tmp.existsSync()) await tmp.delete(recursive: true);
    await tmp.create(recursive: true);

    if (archivePath.endsWith('.zip')) {
      if (Platform.isWindows) {
        final res = await Process.run('powershell', [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          'Expand-Archive -LiteralPath "$archivePath" '
              '-DestinationPath "${tmp.path}" -Force',
        ]);
        if (res.exitCode != 0) {
          throw Exception('解压失败：${res.stderr}');
        }
      } else {
        final res = await Process.run('unzip', ['-o', archivePath, '-d', tmp.path]);
        if (res.exitCode != 0) throw Exception('解压失败：${res.stderr}');
      }
    } else {
      final res = await Process.run('tar', ['-xzf', archivePath, '-C', tmp.path]);
      if (res.exitCode != 0) throw Exception('解压失败：${res.stderr}');
    }

    // 在解压结果里递归找可执行文件，移动到托管目录根。
    final names = Platform.isWindows
        ? const ['sing-box.exe']
        : const ['sing-box'];
    final found = await _findFile(tmp, names);
    if (found == null) {
      throw Exception('归档里未找到 sing-box 可执行文件');
    }
    final target = File('$managedDir/${File(found).uri.pathSegments.last}');
    if (target.existsSync()) await target.delete();
    await File(found).copy(target.path);

    if (!Platform.isWindows) {
      await Process.run('chmod', ['+x', target.path]);
    }
    await tmp.delete(recursive: true);
  }

  Future<String?> _findFile(Directory dir, List<String> names) async {
    await for (final entity in dir.list(recursive: true)) {
      if (entity is File && names.contains(entity.uri.pathSegments.last)) {
        return entity.path;
      }
    }
    return null;
  }

  String? _locateInstalledBinary(String managedDir) {
    final names = Platform.isWindows
        ? const ['sing-box.exe', 'merdian-core.exe']
        : const ['sing-box', 'merdian-core'];
    for (final name in names) {
      final f = File('$managedDir/$name');
      if (f.existsSync()) return f.path;
    }
    return null;
  }

  /// 读取本地已安装核心的信息。版本号通过 `sing-box version` 取得。
  Future<InstalledCore?> inspect(String managedDir) async {
    final path = _locateInstalledBinary(managedDir);
    if (path == null) return null;
    final file = File(path);
    final stat = file.statSync();

    var version = '';
    try {
      final res = await Process.run(path, const ['version'])
          .timeout(const Duration(seconds: 10));
      if (res.exitCode == 0) {
        final match =
            RegExp(r'sing-box version\s+([^\s]+)').firstMatch('${res.stdout}');
        version = match?.group(1) ?? '';
      }
    } catch (_) {
      // 版本读取失败不影响"已安装"判定
    }

    return InstalledCore(
      path: path,
      version: version,
      sizeBytes: stat.size,
      installedAt: stat.modified,
    );
  }

  /// 判断是否有更新。
  ///
  /// 返回的 [CoreUpdateStatus] 描述三种情况：未知、已是最新、有新版本。
  CoreUpdateStatus compareVersion(String installed, CoreRelease? latest) {
    if (latest == null) return CoreUpdateStatus.unknown;
    if (installed.trim().isEmpty) return CoreUpdateStatus.updateAvailable;
    if (_compareSemver(installed, latest.version) < 0) {
      return CoreUpdateStatus.updateAvailable;
    }
    return CoreUpdateStatus.upToDate;
  }

  /// 语义化版本比较，支持 `1.15.0-alpha.12` 这类带后缀的版本。
  ///
  /// 按 semver 规则：先比主次修订号，数字部分相同时，
  /// 带预发布后缀的版本小于不带后缀的同版本。
  static int _compareSemver(String a, String b) {
    final pa = _splitVersion(a);
    final pb = _splitVersion(b);
    for (var i = 0; i < 3; i++) {
      final cmp = pa.nums[i].compareTo(pb.nums[i]);
      if (cmp != 0) return cmp;
    }
    // 主版本相同：无后缀 > 有后缀
    if (pa.pre.isEmpty && pb.pre.isEmpty) return 0;
    if (pa.pre.isEmpty) return 1;
    if (pb.pre.isEmpty) return -1;
    return pa.pre.compareTo(pb.pre);
  }

  static ({List<int> nums, String pre}) _splitVersion(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'^[vV]'), '');
    final dash = cleaned.indexOf('-');
    final core = dash >= 0 ? cleaned.substring(0, dash) : cleaned;
    final pre = dash >= 0 ? cleaned.substring(dash + 1) : '';
    final parts = core.split('.');
    return (
      nums: [
        for (var i = 0; i < 3; i++)
          i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0,
      ],
      pre: pre,
    );
  }

  /// 删除已安装的核心。
  Future<void> uninstall(String managedDir) async {
    final dir = Directory(managedDir);
    if (dir.existsSync()) await dir.delete(recursive: true);
  }

  void dispose() => _client.close();
}

/// 发布信息的来源。
enum CoreReleaseSource {
  /// GitHub REST API，信息最全（含发布时间）。
  api,

  /// releases 页面 HTML 解析，API 限流时的兜底。
  htmlFallback,
}

enum CoreUpdateStatus {
  /// 无法判断（未取到远端版本）
  unknown,

  /// 已是最新
  upToDate,

  /// 有可用更新
  updateAvailable,
}
