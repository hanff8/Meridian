import '../models/proxy_node.dart';

/// 节点角标的类别：协议、安全层、传输层。
///
/// 节点卡片空间有限，UI 只按这个顺序渲染一个协议角标 + 最多一个安全层
/// 角标 + 最多一个传输层角标。
enum NodeBadgeKind { protocol, security, transport }

/// 一个轻量节点角标，例如 `VLESS`、`Reality`、`WS`。
class NodeBadge {
  const NodeBadge(this.label, this.kind);

  final String label;
  final NodeBadgeKind kind;

  @override
  bool operator ==(Object other) =>
      other is NodeBadge && other.label == label && other.kind == kind;

  @override
  int get hashCode => Object.hash(label, kind);

  @override
  String toString() => 'NodeBadge($label, ${kind.name})';
}

/// 从 [ProxyNode] 提取协议与传输 / 安全特征，供节点卡片渲染。
///
/// 纯 Dart 实现（不依赖 Flutter），输入是订阅解析后的节点模型：
/// - 协议来自 `ProxyNode.protocol`；
/// - TLS / Reality 优先看模型上的布尔字段，再回退到 `outboundConfig.tls`；
/// - 传输层优先看 `ProxyNode.transport`，再回退到
///   `outboundConfig.transport.type`，并为 Hysteria2 / TUIC 这类
///   基于 QUIC 的协议补一个 `QUIC` 角标。
class NodeBadgeExtractor {
  const NodeBadgeExtractor._();

  static List<NodeBadge> extract(ProxyNode node) {
    final badges = <NodeBadge>[];

    final protocol = protocolLabel(node.protocol);
    if (protocol != null) {
      badges.add(NodeBadge(protocol, NodeBadgeKind.protocol));
    }

    final security = _securityBadge(node);
    if (security != null) {
      badges.add(security);
    }

    final transport = _transportBadge(node);
    if (transport != null &&
        !badges.any((badge) => badge.label == transport.label)) {
      badges.add(transport);
    }

    return List<NodeBadge>.unmodifiable(badges);
  }

  /// 协议简称：与 sing-box outbound type 对齐，未知协议回退为大写原文。
  static String? protocolLabel(String protocol) {
    final normalized = protocol.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    return switch (normalized) {
      'vless' => 'VLESS',
      'vmess' => 'VMess',
      'trojan' => 'Trojan',
      'shadowsocks' || 'ss' => 'SS',
      'hysteria2' || 'hy2' => 'Hysteria2',
      'hysteria' => 'Hysteria',
      'tuic' => 'TUIC',
      'anytls' || 'any-tls' => 'AnyTLS',
      'wireguard' || 'wg' => 'WireGuard',
      'socks' || 'socks5' => 'Socks',
      'http' || 'https' => 'HTTP',
      'direct' => 'Direct',
      'selector' || 'select' => 'Selector',
      'urltest' || 'url-test' => 'URLTest',
      _ => normalized.toUpperCase(),
    };
  }

  /// 传输层简称；Hysteria2 / TUIC 未显式声明 transport 时按 QUIC 处理。
  static String? transportLabel(String transport) {
    final normalized = transport.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    return switch (normalized) {
      'ws' || 'websocket' => 'WS',
      'grpc' => 'gRPC',
      'httpupgrade' || 'http-upgrade' => 'HTTPUpgrade',
      'quic' => 'QUIC',
      'h2' || 'http2' => 'H2',
      'xhttp' => 'XHTTP',
      _ => normalized.toUpperCase(),
    };
  }

  static NodeBadge? _securityBadge(ProxyNode node) {
    final tls = _asMap(node.outboundConfig['tls']);
    final reality = _asMap(tls['reality']);
    final realityEnabled = node.realityEnabled || _asBool(reality['enabled']);
    if (realityEnabled) {
      return const NodeBadge('Reality', NodeBadgeKind.security);
    }
    final tlsEnabled = node.tlsEnabled || _asBool(tls['enabled']);
    if (tlsEnabled) {
      return const NodeBadge('TLS', NodeBadgeKind.security);
    }
    return null;
  }

  static NodeBadge? _transportBadge(ProxyNode node) {
    final type = _transportType(node);
    final label = transportLabel(type);
    if (label != null) {
      return NodeBadge(label, NodeBadgeKind.transport);
    }
    final protocol = node.protocol.trim().toLowerCase();
    if (protocol == 'hysteria' ||
        protocol == 'hysteria2' ||
        protocol == 'hy2' ||
        protocol == 'tuic') {
      return const NodeBadge('QUIC', NodeBadgeKind.transport);
    }
    return null;
  }

  static String _transportType(ProxyNode node) {
    final direct = node.transport.trim();
    if (direct.isNotEmpty) return direct.toLowerCase();
    final transport = _asMap(node.outboundConfig['transport']);
    return (transport['type'] as String? ?? '').trim().toLowerCase();
  }

  static Map<String, dynamic> _asMap(Object? value) {
    if (value is Map) return Map<String, dynamic>.from(value);
    return const <String, dynamic>{};
  }

  static bool _asBool(Object? value) => value is bool && value;
}
