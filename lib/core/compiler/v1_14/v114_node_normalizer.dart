import '../../config/config_policy.dart';
import '../../config/generator_nodes.dart';
import '../../models/kernel_config.dart';
import '../../models/proxy_node.dart';
import '../../models/subscription.dart';

/// sing-box v1.14 节点收集、清洗、去重与出站规范化器。
class V114NormalizedNodes {
  const V114NormalizedNodes({
    required this.outbounds,
    required this.rawCount,
    required this.duplicates,
    required this.invalid,
  });

  final List<Map<String, dynamic>> outbounds;
  final int rawCount;
  final int duplicates;
  final int invalid;

  int get filteredOutCount => rawCount - outbounds.length;

  List<String> get tags =>
      outbounds.map((item) => item['tag'] as String).toList();

  static const Set<String> _nonEndpointTypes = <String>{
    'direct',
    'block',
    'dns',
    'selector',
    'urltest',
  };

  static V114NormalizedNodes collect({
    required NodeSourceSpec sourceSpec,
    required List<Subscription> subscriptions,
    required List<String> warnings,
    required Set<String> reservedTags,
  }) {
    final sources = _resolveSources(
      sourceSpec: sourceSpec,
      subscriptions: subscriptions,
      warnings: warnings,
    );
    final matcher = NodeNameFilter(
      sourceSpec.includeKeywords,
      sourceSpec.excludeKeywords,
    );
    final outbounds = <Map<String, dynamic>>[];
    final usedTags = <String>{...reservedTags};
    final fingerprints = <String>{};
    var rawCount = 0;
    var duplicates = 0;
    var invalid = 0;

    for (final sub in sources) {
      final prefix = sourceSpec.prefixWithSubscriptionName
          ? '${sub.name.trim()} | '
          : '';
      for (final node in sub.nodes) {
        rawCount++;
        final outbound = normalizeOutbound(node.outboundConfig);
        final tag = outbound['tag'];
        final type = outbound['type'];
        if (tag is! String ||
            tag.trim().isEmpty ||
            type is! String ||
            type.isEmpty ||
            _nonEndpointTypes.contains(type.toLowerCase())) {
          invalid++;
          continue;
        }
        final candidateName = '$prefix${tag.trim()}';
        if (!matcher.accepts(candidateName)) continue;

        final server = outbound['server'];
        final hasEndpoint = server is String && server.trim().isNotEmpty;
        if (sourceSpec.deduplicateNodes &&
            hasEndpoint &&
            !fingerprints.add(canonicalJson({...outbound}..remove('tag')))) {
          duplicates++;
          continue;
        }

        final needsPrefix =
            candidateName.startsWith('app-') ||
            candidateName.startsWith('region-');
        outbound['tag'] = _dedupeTag(
          needsPrefix ? 'node-$candidateName' : candidateName,
          usedTags,
        );
        outbounds.add(outbound);
      }
    }

    if (invalid > 0) {
      warnings.add('已跳过 $invalid 条缺少有效代理出站参数的节点记录。');
    }
    return V114NormalizedNodes(
      outbounds: outbounds,
      rawCount: rawCount,
      duplicates: duplicates,
      invalid: invalid,
    );
  }

  /// 对单条代理出站执行 sing-box v1.14 规范化（剥离已知不兼容的旧/Clash 字段）。
  static Map<String, dynamic> normalizeOutbound(Map<String, dynamic> raw) {
    return ProxyNode.sanitizeOutbound(Map<String, dynamic>.from(raw));
  }

  /// 提取非 IP 的节点服务器域名，供引导直连 DNS 使用。
  static List<String> extractServerDomains(
    Iterable<Map<String, dynamic>> outbounds,
  ) {
    final hosts = <String>{};
    for (final item in outbounds) {
      final server = item['server'];
      if (server is! String) continue;
      final host = server.trim().toLowerCase().replaceFirst(RegExp(r'\.$'), '');
      if (host.isNotEmpty && !isIpAddress(host)) {
        hosts.add(host);
      }
    }
    return hosts.toList();
  }

  static List<Subscription> _resolveSources({
    required NodeSourceSpec sourceSpec,
    required List<Subscription> subscriptions,
    required List<String> warnings,
  }) {
    if (sourceSpec.bindingMode == SubscriptionBindingMode.allEnabled) {
      return subscriptions.where((sub) => sub.enabled).toList();
    }

    final byId = <String, Subscription>{
      for (final sub in subscriptions) sub.id: sub,
    };
    final selected = <Subscription>[];
    for (final id in sourceSpec.subscriptionIds.toSet()) {
      final found = byId[id];
      if (found != null) {
        selected.add(found);
      } else {
        warnings.add('指定的订阅源「$id」已不存在，已跳过。');
      }
    }
    if (selected.isEmpty && sourceSpec.subscriptionIds.isNotEmpty) {
      warnings.add('所有指定的订阅源均已失效，当前无可用节点。');
    }
    return selected;
  }

  static String _dedupeTag(String candidate, Set<String> used) {
    var base = candidate.trim();
    if (base.isEmpty) base = 'node';
    if (used.add(base)) return base;
    var index = 2;
    while (true) {
      final next = '$base #$index';
      if (used.add(next)) return next;
      index++;
    }
  }
}
