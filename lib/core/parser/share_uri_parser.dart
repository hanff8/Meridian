import 'dart:convert';

import '../config/config_document.dart';
import '../models/proxy_node.dart';

class ParsedSubscriptionPayload {
  const ParsedSubscriptionPayload({required this.nodes, this.rawSingBoxJson});

  final List<ProxyNode> nodes;
  final String? rawSingBoxJson;
}

class ShareUriParser {
  static const Set<String> _nonEndpointOutboundTypes = {
    'direct',
    'block',
    'dns',
    'selector',
    'urltest',
  };

  /// 仅提取代理节点列表（纯节点订阅模式）。
  ///
  /// 即使输入是完整的 sing-box JSON 配置，也只提取非内置的代理出站节点，
  /// 不保留机场自带的路由 / DNS / 入站配置。
  static List<ProxyNode> parseNodesOnly(String rawInput) {
    return parsePayload(rawInput).nodes;
  }

  /// Parses either a sing-box JSON document, a Base64-encoded subscription,
  /// or newline-delimited proxy share URIs.
  static ParsedSubscriptionPayload parsePayload(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      return const ParsedSubscriptionPayload(nodes: []);
    }

    // 1. Check if payload is already a sing-box JSON config.
    if (trimmed.startsWith('{')) {
      final map = ConfigDocument.parse(trimmed).root;
      final outboundsRaw = map['outbounds'];
      final nodes = <ProxyNode>[];
      if (outboundsRaw is List) {
        for (final item in outboundsRaw.whereType<Map>()) {
          final outbound = Map<String, dynamic>.from(item);
          if (outbound['type'] is! String) continue;
          final type = (outbound['type'] as String).toLowerCase();
          if (_nonEndpointOutboundTypes.contains(type)) continue;
          nodes.add(ProxyNode.fromSingBoxOutbound(outbound));
        }
      }
      return ParsedSubscriptionPayload(nodes: nodes, rawSingBoxJson: rawInput);
    }

    // 2. Decode Base64 if input does not directly contain scheme:// lines.
    String text = trimmed;
    if (!trimmed.contains('://')) {
      final decoded = _tryDecodeBase64Utf8(trimmed);
      if (decoded != null && decoded.contains('://')) {
        text = decoded;
      }
    }

    final lines = text
        .split(RegExp(r'[\r\n]+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty && !line.startsWith('#'))
        .toList();

    final usedTags = <String>{};
    final nodes = <ProxyNode>[];
    for (var i = 0; i < lines.length; i++) {
      final parsed = parseSingleUri(lines[i], fallbackIndex: i + 1);
      if (parsed != null) {
        final uniqueTag = _deduplicateTag(parsed.tag, usedTags);
        final updatedOutbound = Map<String, dynamic>.from(parsed.outboundConfig)
          ..['tag'] = uniqueTag;
        nodes.add(
          parsed.copyWith(tag: uniqueTag, outboundConfig: updatedOutbound),
        );
      }
    }

    return ParsedSubscriptionPayload(nodes: nodes);
  }

  static ProxyNode? parseSingleUri(String uriText, {int fallbackIndex = 1}) {
    final line = uriText.trim();
    final lower = line.toLowerCase();
    try {
      if (lower.startsWith('vless://')) {
        return _parseVless(line, fallbackIndex);
      } else if (lower.startsWith('vmess://')) {
        return _parseVmess(line, fallbackIndex);
      } else if (lower.startsWith('trojan://')) {
        return _parseTrojan(line, fallbackIndex);
      } else if (lower.startsWith('ss://')) {
        return _parseShadowsocks(line, fallbackIndex);
      } else if (lower.startsWith('hysteria2://') ||
          lower.startsWith('hy2://')) {
        return _parseHysteria2(line, fallbackIndex);
      } else if (lower.startsWith('tuic://')) {
        return _parseTuic(line, fallbackIndex);
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  static ProxyNode? _parseVless(String raw, int idx) {
    final uri = Uri.parse(raw);
    final uuid = Uri.decodeComponent(uri.userInfo);
    final host = uri.host;
    final port = uri.port > 0 ? uri.port : 443;
    if (uuid.isEmpty || host.isEmpty) return null;

    final qp = uri.queryParameters;
    final tag = _extractFragmentTag(raw, 'VLESS-$idx');
    final security = (qp['security'] ?? 'none').toLowerCase();
    final flow = qp['flow'] ?? '';
    final netType = (qp['type'] ?? 'tcp').toLowerCase();

    final outbound = <String, dynamic>{
      'type': 'vless',
      'tag': tag,
      'server': host,
      'server_port': port,
      'uuid': uuid,
      'packet_encoding': qp['packetEncoding'] ?? 'xudp',
    };
    if (flow.isNotEmpty) {
      outbound['flow'] = flow;
    }

    final tls = _buildTlsConfig(
      security: security,
      sni: qp['sni'] ?? qp['peer'] ?? host,
      alpnRaw: qp['alpn'],
      insecure: qp['allowInsecure'] == '1' || qp['insecure'] == '1',
      fingerprint: qp['fp'],
      publicKey: qp['pbk'],
      shortId: qp['sid'],
    );
    if (tls != null) {
      outbound['tls'] = tls;
    }

    final transport = _buildTransport(
      netType: netType,
      path: qp['path'],
      hostHeader: qp['host'],
      serviceName: qp['serviceName'],
    );
    if (transport != null) {
      outbound['transport'] = transport;
    }

    return ProxyNode.fromSingBoxOutbound(outbound);
  }

  static ProxyNode? _parseVmess(String raw, int idx) {
    final body = raw.substring('vmess://'.length).trim();
    final jsonText = _tryDecodeBase64Utf8(body);
    if (jsonText != null && jsonText.trim().startsWith('{')) {
      final map = Map<String, dynamic>.from(jsonDecode(jsonText) as Map);
      final host = '${map['add'] ?? ''}'.trim();
      final port = int.tryParse('${map['port'] ?? ''}') ?? 443;
      final uuid = '${map['id'] ?? ''}'.trim();
      if (host.isEmpty || uuid.isEmpty) return null;

      final tag = ('${map['ps'] ?? ''}').trim().isNotEmpty
          ? '${map['ps']}'.trim()
          : 'VMess-$idx';
      final alterId = int.tryParse('${map['aid'] ?? '0'}') ?? 0;
      final cipher = ('${map['scy'] ?? 'auto'}').trim();
      final netType = ('${map['net'] ?? 'tcp'}').trim().toLowerCase();
      final tlsField = ('${map['tls'] ?? ''}').trim().toLowerCase();

      final outbound = <String, dynamic>{
        'type': 'vmess',
        'tag': tag,
        'server': host,
        'server_port': port,
        'uuid': uuid,
        'security': cipher.isEmpty ? 'auto' : cipher,
        'alter_id': alterId,
      };

      if (tlsField == 'tls') {
        final sni = ('${map['sni'] ?? map['host'] ?? host}').trim();
        final tls = _buildTlsConfig(
          security: 'tls',
          sni: sni.isEmpty ? host : sni,
          alpnRaw: map['alpn']?.toString(),
          insecure: '${map['allowInsecure'] ?? ''}' == '1',
          fingerprint: map['fp']?.toString(),
        );
        if (tls != null) outbound['tls'] = tls;
      }

      final transport = _buildTransport(
        netType: netType,
        path: map['path']?.toString(),
        hostHeader: map['host']?.toString(),
        serviceName: map['path']?.toString(),
      );
      if (transport != null) outbound['transport'] = transport;

      return ProxyNode.fromSingBoxOutbound(outbound);
    }

    // Fallback URI-style vmess://uuid@host:port
    final uri = Uri.parse(raw);
    final uuid = Uri.decodeComponent(uri.userInfo);
    if (uuid.isEmpty || uri.host.isEmpty) return null;
    final tag = _extractFragmentTag(raw, 'VMess-$idx');
    final outbound = <String, dynamic>{
      'type': 'vmess',
      'tag': tag,
      'server': uri.host,
      'server_port': uri.port > 0 ? uri.port : 443,
      'uuid': uuid,
      'security': 'auto',
    };
    return ProxyNode.fromSingBoxOutbound(outbound);
  }

  static ProxyNode? _parseTrojan(String raw, int idx) {
    final uri = Uri.parse(raw);
    final password = Uri.decodeComponent(uri.userInfo);
    final host = uri.host;
    final port = uri.port > 0 ? uri.port : 443;
    if (password.isEmpty || host.isEmpty) return null;

    final qp = uri.queryParameters;
    final tag = _extractFragmentTag(raw, 'Trojan-$idx');
    final security = (qp['security'] ?? 'tls').toLowerCase();
    final netType = (qp['type'] ?? 'tcp').toLowerCase();

    final outbound = <String, dynamic>{
      'type': 'trojan',
      'tag': tag,
      'server': host,
      'server_port': port,
      'password': password,
    };

    final tls = _buildTlsConfig(
      security: security == 'none' ? 'none' : security,
      sni: qp['sni'] ?? qp['peer'] ?? host,
      alpnRaw: qp['alpn'],
      insecure: qp['allowInsecure'] == '1' || qp['insecure'] == '1',
      fingerprint: qp['fp'],
      publicKey: qp['pbk'],
      shortId: qp['sid'],
    );
    if (tls != null) outbound['tls'] = tls;

    final transport = _buildTransport(
      netType: netType,
      path: qp['path'],
      hostHeader: qp['host'],
      serviceName: qp['serviceName'],
    );
    if (transport != null) outbound['transport'] = transport;

    return ProxyNode.fromSingBoxOutbound(outbound);
  }

  static ProxyNode? _parseShadowsocks(String raw, int idx) {
    final tag = _extractFragmentTag(raw, 'SS-$idx');
    var withoutScheme = raw.substring('ss://'.length);
    final hashIdx = withoutScheme.indexOf('#');
    if (hashIdx >= 0) {
      withoutScheme = withoutScheme.substring(0, hashIdx);
    }
    final qIdx = withoutScheme.indexOf('?');
    if (qIdx >= 0) {
      withoutScheme = withoutScheme.substring(0, qIdx);
    }

    String credentialAndHost = withoutScheme;
    if (!withoutScheme.contains('@')) {
      final decoded = _tryDecodeBase64Utf8(withoutScheme);
      if (decoded == null || !decoded.contains('@')) return null;
      credentialAndHost = decoded;
    }

    final atIdx = credentialAndHost.lastIndexOf('@');
    var userInfo = credentialAndHost.substring(0, atIdx);
    final hostPart = credentialAndHost.substring(atIdx + 1);

    if (!userInfo.contains(':')) {
      final decodedUser = _tryDecodeBase64Utf8(userInfo);
      if (decodedUser != null && decodedUser.contains(':')) {
        userInfo = decodedUser;
      } else {
        userInfo = Uri.decodeComponent(userInfo);
      }
    } else {
      userInfo = Uri.decodeComponent(userInfo);
    }

    final colonIdx = userInfo.indexOf(':');
    if (colonIdx <= 0) return null;
    final method = userInfo.substring(0, colonIdx);
    final password = userInfo.substring(colonIdx + 1);

    final parsedHost = Uri.parse('http://$hostPart');
    if (parsedHost.host.isEmpty || parsedHost.port <= 0) return null;

    final outbound = <String, dynamic>{
      'type': 'shadowsocks',
      'tag': tag,
      'server': parsedHost.host,
      'server_port': parsedHost.port,
      'method': method,
      'password': password,
    };
    return ProxyNode.fromSingBoxOutbound(outbound);
  }

  static ProxyNode? _parseHysteria2(String raw, int idx) {
    final normalized = raw.toLowerCase().startsWith('hy2://')
        ? 'hysteria2://${raw.substring(6)}'
        : raw;
    final uri = Uri.parse(normalized);
    final password = Uri.decodeComponent(uri.userInfo);
    final host = uri.host;
    final port = uri.port > 0 ? uri.port : 443;
    if (host.isEmpty) return null;

    final qp = uri.queryParameters;
    final tag = _extractFragmentTag(raw, 'Hysteria2-$idx');

    final outbound = <String, dynamic>{
      'type': 'hysteria2',
      'tag': tag,
      'server': host,
      'server_port': port,
      'password': password,
      'tls': {
        'enabled': true,
        'server_name': qp['sni'] ?? host,
        if (qp['insecure'] == '1' || qp['allowInsecure'] == '1')
          'insecure': true,
        if ((qp['alpn'] ?? '').isNotEmpty)
          'alpn': qp['alpn']!.split(',').map((e) => e.trim()).toList(),
      },
    };

    final obfs = qp['obfs'] ?? '';
    if (obfs == 'salamander') {
      outbound['obfs'] = {
        'type': 'salamander',
        'password': qp['obfs-password'] ?? '',
      };
    }

    final upMbps = int.tryParse(qp['upmbps'] ?? '');
    final downMbps = int.tryParse(qp['downmbps'] ?? '');
    if (upMbps != null && upMbps > 0) outbound['up_mbps'] = upMbps;
    if (downMbps != null && downMbps > 0) outbound['down_mbps'] = downMbps;

    return ProxyNode.fromSingBoxOutbound(outbound);
  }

  static ProxyNode? _parseTuic(String raw, int idx) {
    final uri = Uri.parse(raw);
    final userInfo = Uri.decodeComponent(uri.userInfo);
    final sep = userInfo.indexOf(':');
    final uuid = sep >= 0 ? userInfo.substring(0, sep) : userInfo;
    final password = sep >= 0 ? userInfo.substring(sep + 1) : '';
    final host = uri.host;
    final port = uri.port > 0 ? uri.port : 443;
    if (uuid.isEmpty || host.isEmpty) return null;

    final qp = uri.queryParameters;
    final tag = _extractFragmentTag(raw, 'TUIC-$idx');

    final outbound = <String, dynamic>{
      'type': 'tuic',
      'tag': tag,
      'server': host,
      'server_port': port,
      'uuid': uuid,
      'password': password,
      'congestion_control': qp['congestion_control'] ?? 'bbr',
      'udp_relay_mode': qp['udp_relay_mode'] ?? 'native',
      'tls': {
        'enabled': true,
        'server_name': qp['sni'] ?? host,
        if (qp['allow_insecure'] == '1' || qp['insecure'] == '1')
          'insecure': true,
        if ((qp['alpn'] ?? '').isNotEmpty)
          'alpn': qp['alpn']!.split(',').map((e) => e.trim()).toList(),
      },
    };
    return ProxyNode.fromSingBoxOutbound(outbound);
  }

  static Map<String, dynamic>? _buildTlsConfig({
    required String security,
    required String sni,
    String? alpnRaw,
    bool insecure = false,
    String? fingerprint,
    String? publicKey,
    String? shortId,
  }) {
    if (security != 'tls' && security != 'reality') return null;

    final tls = <String, dynamic>{
      'enabled': true,
      if (sni.isNotEmpty) 'server_name': sni,
      if (insecure) 'insecure': true,
    };

    if (alpnRaw != null && alpnRaw.trim().isNotEmpty) {
      tls['alpn'] = alpnRaw
          .split(',')
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toList();
    }

    final fp = (fingerprint ?? '').trim();
    if (security == 'reality' && (publicKey ?? '').trim().isNotEmpty) {
      tls['utls'] = {
        'enabled': true,
        'fingerprint': fp.isEmpty ? 'chrome' : fp,
      };
      tls['reality'] = {
        'enabled': true,
        'public_key': publicKey!.trim(),
        if ((shortId ?? '').trim().isNotEmpty) 'short_id': shortId!.trim(),
      };
    } else if (fp.isNotEmpty) {
      tls['utls'] = {'enabled': true, 'fingerprint': fp};
    }

    return tls;
  }

  static Map<String, dynamic>? _buildTransport({
    required String netType,
    String? path,
    String? hostHeader,
    String? serviceName,
  }) {
    switch (netType) {
      case 'ws':
      case 'websocket':
        return {
          'type': 'ws',
          'path': (path == null || path.isEmpty) ? '/' : path,
          if (hostHeader != null && hostHeader.trim().isNotEmpty)
            'headers': {'Host': hostHeader.trim()},
        };
      case 'grpc':
        return {
          'type': 'grpc',
          if (serviceName != null && serviceName.trim().isNotEmpty)
            'service_name': serviceName.trim(),
        };
      case 'httpupgrade':
        return {
          'type': 'httpupgrade',
          'path': (path == null || path.isEmpty) ? '/' : path,
          if (hostHeader != null && hostHeader.trim().isNotEmpty)
            'host': hostHeader.trim(),
        };
      case 'h2':
      case 'http':
        return {
          'type': 'http',
          'path': (path == null || path.isEmpty) ? '/' : path,
          if (hostHeader != null && hostHeader.trim().isNotEmpty)
            'host': [hostHeader.trim()],
        };
      default:
        return null;
    }
  }

  static String _extractFragmentTag(String raw, String fallback) {
    final hashIdx = raw.indexOf('#');
    if (hashIdx < 0 || hashIdx == raw.length - 1) return fallback;
    final rawFrag = raw.substring(hashIdx + 1).trim();
    try {
      final decoded = Uri.decodeComponent(rawFrag).trim();
      return decoded.isEmpty ? fallback : decoded;
    } catch (_) {
      return rawFrag.isEmpty ? fallback : rawFrag;
    }
  }

  static String _deduplicateTag(String candidate, Set<String> existing) {
    var tag = candidate.trim().isEmpty ? 'Node' : candidate.trim();
    if (!existing.contains(tag)) {
      existing.add(tag);
      return tag;
    }
    var suffix = 2;
    while (existing.contains('$tag #$suffix')) {
      suffix++;
    }
    final unique = '$tag #$suffix';
    existing.add(unique);
    return unique;
  }

  static String? _tryDecodeBase64Utf8(String input) {
    try {
      var normalized = input
          .replaceAll(RegExp(r'\s+'), '')
          .replaceAll('-', '+')
          .replaceAll('_', '/');
      final mod = normalized.length % 4;
      if (mod > 0) {
        normalized = normalized.padRight(normalized.length + (4 - mod), '=');
      }
      final bytes = base64Decode(normalized);
      return utf8.decode(bytes, allowMalformed: false);
    } catch (_) {
      return null;
    }
  }
}
