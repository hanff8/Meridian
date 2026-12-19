import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/config_compatibility.dart';
import '../models/profile_entry.dart';
import 'share_uri_parser.dart';

class FetchedSubscriptionResult {
  const FetchedSubscriptionResult({
    required this.payload,
    this.suggestedName,
    this.quota,
    this.updateIntervalHours,
  });

  final ParsedSubscriptionPayload payload;
  final String? suggestedName;
  final SubscriptionQuota? quota;
  final int? updateIntervalHours;
}

/// 配额的可读派生值。
///
/// 放在解析层而不是 UI 层：剩余流量与到期状态的判定口径（7 天内即将到期）
/// 需要和「订阅头解析」一起被测试，页面只负责呈现。
extension SubscriptionQuotaInsights on SubscriptionQuota {
  /// 剩余可用字节数；已超额时归零而不是返回负数。
  int get remainingBytes {
    final remaining = totalBytes - usedBytes;
    return remaining < 0 ? 0 : remaining;
  }

  bool get hasTotal => totalBytes > 0;

  /// 已过期（到期时间早于或等于当前时刻）。
  bool get isExpired {
    final expire = expireDate;
    if (expire == null) return false;
    return !expire.isAfter(DateTime.now());
  }

  /// 7 天内到期（不含已过期）。
  bool get isExpiringSoon {
    final expire = expireDate;
    if (expire == null || isExpired) return false;
    return expire.difference(DateTime.now()) <= const Duration(days: 7);
  }
}

class SubscriptionFetcher {
  SubscriptionFetcher({http.Client? httpClient})
      : _client = httpClient ?? http.Client();

  final http.Client _client;

  Future<FetchedSubscriptionResult> fetchFromUrl(String url) async {
    final uri = Uri.parse(url.trim());
    final response = await _client.get(
      uri,
      headers: const {
        'User-Agent': 'sing-box/${ConfigCompatibility.bundledVersion} Meridian/1.0',
        'Accept': 'application/json, text/plain, */*',
      },
    ).timeout(const Duration(seconds: 20));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('订阅拉取失败: HTTP ${response.statusCode}');
    }

    final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
    final payload = ShareUriParser.parsePayload(bodyText);
    if (payload.nodes.isEmpty && payload.rawSingBoxJson == null) {
      throw Exception('未在订阅内容中解析到有效节点或 sing-box 配置');
    }

    String? userInfoHeader;
    String? intervalHeader;
    response.headers.forEach((key, value) {
      final lower = key.toLowerCase();
      if (lower == 'subscription-userinfo') {
        userInfoHeader = value;
      } else if (lower == 'profile-update-interval') {
        intervalHeader = value;
      }
    });

    return FetchedSubscriptionResult(
      payload: payload,
      suggestedName: parseSuggestedName(uri: uri, headers: response.headers),
      quota: SubscriptionQuota.parseHeader(userInfoHeader),
      updateIntervalHours: int.tryParse(intervalHeader ?? ''),
    );
  }

  static final RegExp _filenameStarRegex = RegExp(
    r"""filename\*\s*=\s*utf-8''(?:"([^"]+)"|([^;]+))""",
    caseSensitive: false,
  );
  static final RegExp _filenameRegex = RegExp(
    r'''(?:^|[; \t\r\n])filename[ \t]*=[ \t]*(?:"([^"]+)"|([^; \t\r\n]+))''',
    caseSensitive: false,
  );
  static final RegExp _extensionRegex = RegExp(
    r'\.(?:yaml|yml|json|txt|conf|list|sub)$',
    caseSensitive: false,
  );
  static final RegExp _digitsOnlyRegex = RegExp(r'^\d+$');
  static final RegExp _longHexRegex = RegExp(r'^[0-9a-fA-F]{24,}$');
  static final RegExp _longTokenNoSepRegex = RegExp(r'^[A-Za-z0-9]{24,}$');
  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  static final RegExp _hasWordCharRegex = RegExp(r'[\p{L}\p{N}]', unicode: true);

  static const List<String> _queryNameKeys = [
    'name',
    'filename',
    'title',
    'remarks',
    'remark',
    'tag',
    'sub',
    'profile',
  ];

  static const Set<String> _genericQueryValues = {
    '1',
    '0',
    'true',
    'false',
    'yes',
    'no',
    'clash',
    'sing-box',
    'singbox',
    'v2ray',
    'surge',
    'loon',
    'quantumult',
  };

  static const Set<String> _genericPathSegments = {
    'sub',
    'subscribe',
    'subscription',
    'download',
    'api',
    'file',
    'link',
    'get',
    'clash',
    'sing-box',
    'singbox',
    'v2ray',
    'surge',
    'loon',
    'quantumult',
    'collection',
    'config',
    'config.json',
    'index',
  };

  /// 按优先级从响应头与 URL 中提取可读的订阅名称。
  ///
  /// 优先级：`profile-title` -> `Content-Disposition` -> URL `#fragment` ->
  /// 查询参数 -> Sub-Store/常见路径 -> 末尾语义路径段。
  static String? parseSuggestedName({
    required Uri uri,
    Map<String, String> headers = const {},
  }) {
    final profileTitle = _findHeader(headers, 'profile-title');
    final fromTitle = _decodeProfileTitle(profileTitle);
    if (fromTitle != null) return fromTitle;

    final disposition = _findHeader(headers, 'content-disposition');
    final fromDisposition = _parseContentDispositionName(disposition);
    if (fromDisposition != null) return fromDisposition;

    return _parseNameFromUri(uri);
  }

  static String? _findHeader(Map<String, String> headers, String lowerName) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == lowerName) {
        return entry.value;
      }
    }
    return null;
  }

  static String? _decodeProfileTitle(String? rawTitle) {
    if (rawTitle == null) return null;
    // 先修复 Latin-1 误解码再 trim，避免 UTF-8 尾字节 0x85(NEL)/0xA0(NBSP) 被 trim() 截断。
    final trimmed = _fixHeaderEncoding(rawTitle).trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.toLowerCase().startsWith('base64:')) {
      final decoded = _decodeBase64Utf8(trimmed.substring(7));
      return _cleanName(decoded);
    }
    return _cleanName(trimmed);
  }

  static String? _decodeBase64Utf8(String rawBase64) {
    var normalized = rawBase64
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('-', '+')
        .replaceAll('_', '/');
    if (normalized.isEmpty) return null;
    final mod = normalized.length % 4;
    if (mod == 1) return null;
    if (mod > 0) {
      normalized = normalized.padRight(normalized.length + (4 - mod), '=');
    }
    try {
      return utf8.decode(base64.decode(normalized), allowMalformed: false);
    } catch (_) {
      return null;
    }
  }

  /// 修复 Dart `http` 默认按 Latin-1 解码 UTF-8 HTTP 响应头字节导致的乱码。
  static String _fixHeaderEncoding(String raw) {
    var hasNonAscii = false;
    for (final unit in raw.codeUnits) {
      if (unit > 0xFF) return raw;
      if (unit > 0x7F) hasNonAscii = true;
    }
    if (!hasNonAscii) return raw;
    try {
      return utf8.decode(latin1.encode(raw), allowMalformed: false);
    } catch (_) {
      return raw;
    }
  }

  static String? _parseContentDispositionName(String? header) {
    if (header == null || header.trim().isEmpty) return null;

    final starMatch = _filenameStarRegex.firstMatch(header);
    if (starMatch != null) {
      final raw = (starMatch.group(1) ?? starMatch.group(2) ?? '').trim();
      final decoded = _safeDecodeComponent(raw);
      final cleaned = _cleanName(_stripKnownExtension(decoded));
      if (cleaned != null) return cleaned;
    }

    final fileMatch = _filenameRegex.firstMatch(header);
    if (fileMatch != null) {
      final raw = fileMatch.group(1) ?? fileMatch.group(2) ?? '';
      final fixed = _fixHeaderEncoding(raw).trim();
      final cleaned = _cleanName(_stripKnownExtension(fixed));
      if (cleaned != null) return cleaned;
    }

    return null;
  }

  static String? _parseNameFromUri(Uri uri) {
    // 1. #fragment
    if (uri.fragment.isNotEmpty) {
      final decoded = _safeDecodeComponent(uri.fragment);
      final fromFragment = _cleanUrlCandidate(decoded);
      if (fromFragment != null) return fromFragment;
    }

    // 2. 查询参数
    final lowerQuery = <String, String>{};
    uri.queryParameters.forEach((key, value) {
      lowerQuery.putIfAbsent(key.toLowerCase(), () => value);
    });
    for (final key in _queryNameKeys) {
      final raw = lowerQuery[key];
      if (raw == null) continue;
      final stripped = _stripKnownExtension(raw.trim());
      if (_genericQueryValues.contains(stripped.toLowerCase()) ||
          _genericQueryValues.contains(raw.trim().toLowerCase())) {
        continue;
      }
      final candidate = _cleanUrlCandidate(stripped);
      if (candidate != null) return candidate;
    }

    // 3. Sub-Store 与常见路径模式
    final segments = uri.path
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.isEmpty) return null;

    final explicitName = _extractExplicitPathName(segments);
    if (explicitName != null) return explicitName;

    // 4. 从末尾向前寻找有意义的路径段
    for (var i = segments.length - 1; i >= 0; i--) {
      final decoded = _safeDecodeComponent(segments[i]).trim();
      if (decoded.isEmpty) continue;
      final lowerRaw = decoded.toLowerCase();
      if (_genericPathSegments.contains(lowerRaw)) continue;
      final stripped = _stripKnownExtension(decoded);
      if (_genericPathSegments.contains(stripped.toLowerCase())) continue;
      final candidate = _cleanUrlCandidate(stripped);
      if (candidate != null) return candidate;
    }

    return null;
  }

  static String? _extractExplicitPathName(List<String> segments) {
    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i].toLowerCase();
      if (seg == 'download') {
        if (i + 2 < segments.length &&
            segments[i + 1].toLowerCase() == 'collection') {
          final name = _cleanUrlPathValue(segments[i + 2]);
          if (name != null) return name;
        } else if (i + 1 < segments.length &&
            segments[i + 1].toLowerCase() != 'collection') {
          final name = _cleanUrlPathValue(segments[i + 1]);
          if (name != null) return name;
        }
      } else if (seg == 'api' &&
          i + 2 < segments.length &&
          segments[i + 1].toLowerCase() == 'file') {
        final name = _cleanUrlPathValue(segments[i + 2]);
        if (name != null) return name;
      }
    }
    return null;
  }

  static String? _cleanUrlPathValue(String rawSegment) {
    final decoded = _safeDecodeComponent(rawSegment).trim();
    if (decoded.isEmpty) return null;
    if (_genericPathSegments.contains(decoded.toLowerCase())) return null;
    final stripped = _stripKnownExtension(decoded);
    if (_genericPathSegments.contains(stripped.toLowerCase())) return null;
    return _cleanUrlCandidate(stripped);
  }

  static String _stripKnownExtension(String value) {
    final trimmed = value.trim();
    final match = _extensionRegex.firstMatch(trimmed);
    if (match == null) return trimmed;
    final base = trimmed.substring(0, match.start).trim();
    return base;
  }

  static String _safeDecodeComponent(String value) {
    try {
      return Uri.decodeComponent(value);
    } catch (_) {
      return value;
    }
  }

  static String? _cleanName(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (_looksLikeUrl(trimmed)) return null;
    if (!_hasWordCharRegex.hasMatch(trimmed)) return null;
    return trimmed;
  }

  static String? _cleanUrlCandidate(String? raw) {
    final cleaned = _cleanName(raw);
    if (cleaned == null) return null;
    if (_digitsOnlyRegex.hasMatch(cleaned)) return null;
    if (_isRandomToken(cleaned)) return null;
    return cleaned;
  }

  static bool _looksLikeUrl(String value) {
    final lower = value.toLowerCase();
    return lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.contains('://');
  }

  static bool _isRandomToken(String value) {
    return _longHexRegex.hasMatch(value) ||
        _longTokenNoSepRegex.hasMatch(value) ||
        _uuidRegex.hasMatch(value);
  }
}
