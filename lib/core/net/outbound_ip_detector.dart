import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 经当前 sing-box 出站节点探测到的出口 IP 与归属地信息。
///
/// 纯数据模型：所有格式化展示（归属地、运营商、脱敏 IP）都在这里完成，
/// UI 只负责摆放，避免同一个字段在不同页面拼出不同的文案。
class OutboundIpInfo {
  const OutboundIpInfo({
    required this.ip,
    required this.checkedAt,
    this.country = '',
    this.countryCode = '',
    this.region = '',
    this.city = '',
    this.isp = '',
    this.asn = '',
    this.org = '',
    this.latencyMs = 0,
    this.outboundTag = '',
  });

  /// 出口 IP（未脱敏，脱敏展示见 [maskedIp]）。
  final String ip;
  final String country;
  final String countryCode;
  final String region;
  final String city;
  final String isp;
  final String asn;
  final String org;

  /// 从发起请求到拿到完整响应体的耗时。
  final int latencyMs;
  final DateTime checkedAt;

  /// 探测时正在使用的主出站 tag，用于判断节点切换后结果是否过期。
  final String outboundTag;

  /// 「日本 · 东京」：国家 + 城市（城市缺失时退回地区）。
  String get locationLabel {
    final countryText = country.trim();
    final regionText = region.trim();
    final cityText = city.trim();
    final parts = <String>[];
    if (countryText.isNotEmpty) parts.add(countryText);
    if (cityText.isNotEmpty && cityText != countryText) {
      parts.add(cityText);
    } else if (regionText.isNotEmpty && regionText != countryText) {
      parts.add(regionText);
    }
    if (parts.isNotEmpty) return parts.join(' · ');
    if (countryCode.trim().isNotEmpty) return countryCode.trim().toUpperCase();
    return '未知地区';
  }

  /// 「AS13335 Cloudflare」：ASN 与运营商/组织，缺一不可时退回可用项。
  String get ispLabel {
    final asnText = asn.trim();
    final orgText = org.trim().isNotEmpty ? org.trim() : isp.trim();
    final parts = <String>[];
    if (asnText.isNotEmpty) {
      parts.add(asnText.toUpperCase().startsWith('AS')
          ? asnText.toUpperCase()
          : 'AS$asnText');
    }
    if (orgText.isNotEmpty) parts.add(orgText);
    if (parts.isNotEmpty) return parts.join(' ');
    if (isp.trim().isNotEmpty) return isp.trim();
    return '未知运营商';
  }

  /// 隐私打码：IPv4 保留前两段（203.0.*.*），IPv6 保留前两组。
  String get maskedIp {
    final value = ip.trim();
    if (value.isEmpty) return value;
    if (value.contains(':')) {
      final groups = value.split(':');
      if (groups.length <= 2) return '${groups.first}:*';
      return '${groups[0]}:${groups[1]}:*';
    }
    final octets = value.split('.');
    if (octets.length == 4) {
      return '${octets[0]}.${octets[1]}.*.*';
    }
    return value;
  }

  /// 供 UI 根据隐私开关切换展示。
  String displayIp({bool masked = false}) => masked ? maskedIp : ip;
}

/// 探测失败时抛出，`message` 已经是可以直接展示给用户的中文文案。
class OutboundIpDetectionException implements Exception {
  const OutboundIpDetectionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 注入式探针：单元测试用它替代真实网络请求，返回构造好的结果。
typedef OutboundIpProbe = Future<OutboundIpInfo> Function(String outboundTag);

class _IpProbeSource {
  const _IpProbeSource(this.label, this.uri, this.parse);

  final String label;
  final Uri uri;
  final OutboundIpInfo? Function(
    String body,
    int latencyMs,
    DateTime checkedAt,
    String outboundTag,
  ) parse;
}

/// 出站出口 IP 检测器。
///
/// 关键点：请求走本地 Mixed 入站端口（`findProxy = PROXY 127.0.0.1:<port>`），
/// 因此即使用户没有开启系统代理或 TUN，只要 sing-box 正在运行，流量就会
/// 经当前出站节点发出，探测到的就是真实出口 IP。绝不直连（否则拿到的是
/// 本机公网 IP，毫无意义）。
class OutboundIpDetector {
  OutboundIpDetector({
    required this.mixedPort,
    this.timeout = const Duration(seconds: 5),
    OutboundIpProbe? probe,
  }) : _probe = probe;

  final int mixedPort;
  final Duration timeout;
  final OutboundIpProbe? _probe;

  /// 多源容错回退链：前一源超时/被墙/格式变化时自动尝试下一源。
  static final List<_IpProbeSource> _sources = <_IpProbeSource>[
    _IpProbeSource(
      'ip.sb',
      Uri.parse('https://api.ip.sb/geoip'),
      parseIpSb,
    ),
    _IpProbeSource(
      'ipwho.is',
      Uri.parse('https://ipwho.is/'),
      parseIpWhoIs,
    ),
    _IpProbeSource(
      'ip-api.com',
      Uri.parse(
        'http://ip-api.com/json/?fields=status,query,country,countryCode,'
        'regionName,city,isp,org,as&lang=zh-CN',
      ),
      parseIpApi,
    ),
    _IpProbeSource(
      'cloudflare.com/cdn-cgi/trace',
      Uri.parse('https://1.1.1.1/cdn-cgi/trace'),
      parseCloudflareTrace,
    ),
  ];

  /// 依次尝试全部探测源，返回第一个有效结果。
  Future<OutboundIpInfo> detect({String outboundTag = ''}) async {
    final probe = _probe;
    if (probe != null) {
      return probe(outboundTag);
    }

    final client = HttpClient()
      ..connectionTimeout = timeout
      ..findProxy = (_) => 'PROXY 127.0.0.1:$mixedPort';

    String? lastError;
    try {
      for (final source in _sources) {
        final stopwatch = Stopwatch()..start();
        try {
          final body = await _fetch(client, source.uri);
          stopwatch.stop();
          if (body == null || body.trim().isEmpty) continue;
          final info = source.parse(
            body,
            stopwatch.elapsedMilliseconds,
            DateTime.now(),
            outboundTag,
          );
          if (info != null && info.ip.trim().isNotEmpty) {
            return info;
          }
        } catch (e) {
          stopwatch.stop();
          lastError = '$e';
        }
      }
    } finally {
      client.close(force: true);
    }

    throw OutboundIpDetectionException(
      lastError == null
          ? '所有 IP 探测源均未返回有效结果，请检查节点连通性'
          : '无法经本地代理探测出站 IP：$lastError',
    );
  }

  Future<String?> _fetch(HttpClient client, Uri uri) async {
    final request = await client.getUrl(uri).timeout(timeout);
    request.headers.set(HttpHeaders.userAgentHeader, 'Meridian/1.0');
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/json, text/plain, */*',
    );
    final response = await request.close().timeout(timeout);
    final body =
        await response.transform(utf8.decoder).join().timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    return body;
  }

  // ---------------------------------------------------------------------------
  // 各探测源的解析器（公开静态方法，便于离线单测）
  // ---------------------------------------------------------------------------

  static OutboundIpInfo? parseIpSb(
    String body,
    int latencyMs,
    DateTime checkedAt,
    String outboundTag,
  ) {
    final map = _decodeMap(body);
    if (map == null) return null;
    final ip = _str(map['ip']);
    if (ip.isEmpty) return null;
    return OutboundIpInfo(
      ip: ip,
      country: _str(map['country']),
      countryCode: _str(map['country_code']),
      region: _str(map['region']),
      city: _str(map['city']),
      isp: _str(map['isp']),
      asn: _normalizeAsn(map['asn']),
      org: _str(map['organization']).isNotEmpty
          ? _str(map['organization'])
          : _str(map['isp']),
      latencyMs: latencyMs,
      checkedAt: checkedAt,
      outboundTag: outboundTag,
    );
  }

  static OutboundIpInfo? parseIpWhoIs(
    String body,
    int latencyMs,
    DateTime checkedAt,
    String outboundTag,
  ) {
    final map = _decodeMap(body);
    if (map == null) return null;
    if (map['success'] == false) return null;
    final ip = _str(map['ip']);
    if (ip.isEmpty) return null;
    final connection = map['connection'] is Map
        ? Map<String, dynamic>.from(map['connection'] as Map)
        : const <String, dynamic>{};
    return OutboundIpInfo(
      ip: ip,
      country: _str(map['country']),
      countryCode: _str(map['country_code']),
      region: _str(map['region']),
      city: _str(map['city']),
      isp: _str(connection['isp']),
      asn: _normalizeAsn(connection['asn']),
      org: _str(connection['org']).isNotEmpty
          ? _str(connection['org'])
          : _str(connection['isp']),
      latencyMs: latencyMs,
      checkedAt: checkedAt,
      outboundTag: outboundTag,
    );
  }

  static OutboundIpInfo? parseIpApi(
    String body,
    int latencyMs,
    DateTime checkedAt,
    String outboundTag,
  ) {
    final map = _decodeMap(body);
    if (map == null) return null;
    if (_str(map['status']).toLowerCase() != 'success') return null;
    final ip = _str(map['query']);
    if (ip.isEmpty) return null;
    // ip-api 的 `as` 形如 "AS13335 Cloudflare, Inc."，同时带有 ASN 与组织名。
    final asText = _str(map['as']);
    return OutboundIpInfo(
      ip: ip,
      country: _str(map['country']),
      countryCode: _str(map['countryCode']),
      region: _str(map['regionName']),
      city: _str(map['city']),
      isp: _str(map['isp']),
      asn: _extractAsn(asText),
      org: _str(map['org']).isNotEmpty
          ? _str(map['org'])
          : _stripAsn(asText),
      latencyMs: latencyMs,
      checkedAt: checkedAt,
      outboundTag: outboundTag,
    );
  }

  static OutboundIpInfo? parseCloudflareTrace(
    String body,
    int latencyMs,
    DateTime checkedAt,
    String outboundTag,
  ) {
    final values = <String, String>{};
    for (final line in body.split('\n')) {
      final index = line.indexOf('=');
      if (index <= 0) continue;
      values[line.substring(0, index).trim()] =
          line.substring(index + 1).trim();
    }
    final ip = values['ip'] ?? '';
    if (ip.isEmpty) return null;
    return OutboundIpInfo(
      ip: ip,
      countryCode: values['loc'] ?? '',
      latencyMs: latencyMs,
      checkedAt: checkedAt,
      outboundTag: outboundTag,
    );
  }

  // ---------------------------------------------------------------------------
  // 小工具
  // ---------------------------------------------------------------------------

  static Map<String, dynamic>? _decodeMap(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // 非 JSON（例如 Cloudflare trace 的 key=value）交给对应解析器。
    }
    return null;
  }

  static String _str(Object? value) {
    if (value == null) return '';
    if (value is String) return value.trim();
    return '$value'.trim();
  }

  /// 把 `13335` / `"13335"` / `"AS13335"` 统一成 `AS13335`。
  static String _normalizeAsn(Object? value) {
    final text = _str(value);
    if (text.isEmpty) return '';
    if (text.toUpperCase().startsWith('AS')) return text.toUpperCase();
    return 'AS$text';
  }

  static String _extractAsn(String asText) {
    for (final token in asText.split(RegExp(r'\s+'))) {
      if (token.toUpperCase().startsWith('AS')) return token.toUpperCase();
    }
    return '';
  }

  static String _stripAsn(String asText) {
    final tokens = asText.split(RegExp(r'\s+'));
    if (tokens.isNotEmpty && tokens.first.toUpperCase().startsWith('AS')) {
      return tokens.skip(1).join(' ').trim();
    }
    return asText.trim();
  }
}
