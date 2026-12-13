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
    String? titleHeader;
    String? intervalHeader;
    response.headers.forEach((key, value) {
      final lower = key.toLowerCase();
      if (lower == 'subscription-userinfo') {
        userInfoHeader = value;
      } else if (lower == 'profile-title') {
        titleHeader = value;
      } else if (lower == 'profile-update-interval') {
        intervalHeader = value;
      }
    });

    return FetchedSubscriptionResult(
      payload: payload,
      suggestedName: _decodeProfileTitle(titleHeader),
      quota: SubscriptionQuota.parseHeader(userInfoHeader),
      updateIntervalHours: int.tryParse(intervalHeader ?? ''),
    );
  }

  String? _decodeProfileTitle(String? rawTitle) {
    if (rawTitle == null || rawTitle.trim().isEmpty) return null;
    final trimmed = rawTitle.trim();
    if (trimmed.toLowerCase().startsWith('base64:')) {
      try {
        final b64 = trimmed.substring(7).trim();
        return utf8.decode(base64Decode(b64));
      } catch (_) {
        return null;
      }
    }
    return trimmed;
  }
}
