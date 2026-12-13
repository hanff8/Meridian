import 'profile_entry.dart' show SubscriptionQuota;
import 'proxy_node.dart';

export 'profile_entry.dart' show SubscriptionQuota;

/// 订阅源类型：纯节点来源，与 sing-box 内核配置解耦。
enum SubscriptionKind {
  remoteUrl('remote_url', '远程订阅'),
  localNodes('local_nodes', '本地节点组'),
  builtIn('builtin', '示例节点组');

  const SubscriptionKind(this.id, this.label);

  final String id;
  final String label;

  static SubscriptionKind fromId(String? id) {
    final normalized = id?.trim().toLowerCase();
    return SubscriptionKind.values.firstWhere(
      (item) => item.id == normalized,
      orElse: () => SubscriptionKind.localNodes,
    );
  }
}

/// 纯节点来源实体。
///
/// 无论机场返回分享链接、Base64 还是完整 sing-box JSON，在订阅层均只保存
/// 提取后的代理节点，不再混装路由/DNS/入站配置。
class Subscription {
  const Subscription({
    required this.id,
    required this.name,
    required this.kind,
    required this.updatedAt,
    this.enabled = true,
    this.subscriptionUrl = '',
    this.nodes = const <ProxyNode>[],
    this.quota,
    this.autoUpdateHours = 24,
    this.autoUpdateEnabled = false,
    this.updateOnStartup = false,
    this.lastError,
  });

  final String id;
  final String name;
  final SubscriptionKind kind;
  final bool enabled;
  final DateTime updatedAt;
  final String subscriptionUrl;
  final List<ProxyNode> nodes;
  final SubscriptionQuota? quota;
  final int autoUpdateHours;
  final bool autoUpdateEnabled;
  final bool updateOnStartup;
  final String? lastError;

  bool get isRemote =>
      kind == SubscriptionKind.remoteUrl && subscriptionUrl.trim().isNotEmpty;

  Subscription copyWith({
    String? id,
    String? name,
    SubscriptionKind? kind,
    bool? enabled,
    DateTime? updatedAt,
    String? subscriptionUrl,
    List<ProxyNode>? nodes,
    SubscriptionQuota? quota,
    bool clearQuota = false,
    int? autoUpdateHours,
    bool? autoUpdateEnabled,
    bool? updateOnStartup,
    String? lastError,
    bool clearLastError = false,
  }) {
    return Subscription(
      id: id ?? this.id,
      name: name ?? this.name,
      kind: kind ?? this.kind,
      enabled: enabled ?? this.enabled,
      updatedAt: updatedAt ?? this.updatedAt,
      subscriptionUrl: subscriptionUrl ?? this.subscriptionUrl,
      nodes: nodes ?? this.nodes,
      quota: clearQuota ? null : (quota ?? this.quota),
      autoUpdateHours: autoUpdateHours ?? this.autoUpdateHours,
      autoUpdateEnabled: autoUpdateEnabled ?? this.autoUpdateEnabled,
      updateOnStartup: updateOnStartup ?? this.updateOnStartup,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.id,
    'enabled': enabled,
    'updatedAt': updatedAt.toIso8601String(),
    'subscriptionUrl': subscriptionUrl,
    'nodes': nodes.map((n) => n.toJson()).toList(),
    'quota': quota?.toJson(),
    'autoUpdateHours': autoUpdateHours,
    'autoUpdateEnabled': autoUpdateEnabled,
    'updateOnStartup': updateOnStartup,
    if (lastError != null && lastError!.isNotEmpty) 'lastError': lastError,
  };

  factory Subscription.fromJson(Map<String, dynamic> json) {
    final nodesRaw = (json['nodes'] as List?) ?? const <dynamic>[];
    final quotaMap = json['quota'];
    return Subscription(
      id: (json['id'] as String?)?.trim().isNotEmpty == true
          ? (json['id'] as String).trim()
          : 'sub-default',
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? (json['name'] as String).trim()
          : '未命名订阅',
      kind: SubscriptionKind.fromId(json['kind'] as String?),
      enabled: (json['enabled'] as bool?) ?? true,
      updatedAt:
          DateTime.tryParse((json['updatedAt'] as String?) ?? '') ??
          DateTime.now(),
      subscriptionUrl: (json['subscriptionUrl'] as String?) ?? '',
      nodes: nodesRaw
          .whereType<Map>()
          .map((item) => ProxyNode.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
      quota: quotaMap is Map
          ? SubscriptionQuota.fromJson(Map<String, dynamic>.from(quotaMap))
          : null,
      autoUpdateHours: (json['autoUpdateHours'] as num?)?.toInt() ?? 24,
      autoUpdateEnabled: (json['autoUpdateEnabled'] as bool?) ?? false,
      updateOnStartup: (json['updateOnStartup'] as bool?) ?? false,
      lastError: json['lastError'] as String?,
    );
  }
}
