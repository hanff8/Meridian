import 'proxy_node.dart';

enum ProfileKind {
  subscription('subscription', '远程订阅'),
  localConfig('local', '本地配置'),
  builtIn('builtin', '内置配置');

  const ProfileKind(this.id, this.label);
  final String id;
  final String label;

  static ProfileKind fromId(String? id) {
    return ProfileKind.values.firstWhere(
      (item) => item.id == id,
      orElse: () => ProfileKind.localConfig,
    );
  }
}

class SubscriptionQuota {
  const SubscriptionQuota({
    required this.uploadBytes,
    required this.downloadBytes,
    required this.totalBytes,
    this.expireEpochSec,
  });

  final int uploadBytes;
  final int downloadBytes;
  final int totalBytes;
  final int? expireEpochSec;

  int get usedBytes => uploadBytes + downloadBytes;

  double get usageRatio {
    if (totalBytes <= 0) return 0;
    final ratio = usedBytes / totalBytes;
    return ratio.clamp(0.0, 1.0);
  }

  DateTime? get expireDate => expireEpochSec != null && expireEpochSec! > 0
      ? DateTime.fromMillisecondsSinceEpoch(expireEpochSec! * 1000)
      : null;

  Map<String, dynamic> toJson() => {
        'uploadBytes': uploadBytes,
        'downloadBytes': downloadBytes,
        'totalBytes': totalBytes,
        'expireEpochSec': expireEpochSec,
      };

  factory SubscriptionQuota.fromJson(Map<String, dynamic> json) {
    return SubscriptionQuota(
      uploadBytes: (json['uploadBytes'] as num?)?.toInt() ?? 0,
      downloadBytes: (json['downloadBytes'] as num?)?.toInt() ?? 0,
      totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
      expireEpochSec: (json['expireEpochSec'] as num?)?.toInt(),
    );
  }

  static SubscriptionQuota? parseHeader(String? headerValue) {
    if (headerValue == null || headerValue.trim().isEmpty) return null;
    int? upload;
    int? download;
    int? total;
    int? expire;
    for (final part in headerValue.split(';')) {
      final kv = part.trim().split('=');
      if (kv.length != 2) continue;
      final key = kv[0].trim().toLowerCase();
      final val = int.tryParse(kv[1].trim());
      if (val == null) continue;
      switch (key) {
        case 'upload':
          upload = val;
        case 'download':
          download = val;
        case 'total':
          total = val;
        case 'expire':
          expire = val;
      }
    }
    if (upload == null && download == null && total == null) return null;
    return SubscriptionQuota(
      uploadBytes: upload ?? 0,
      downloadBytes: download ?? 0,
      totalBytes: total ?? 0,
      expireEpochSec: expire,
    );
  }
}

class ProfileEntry {
  const ProfileEntry({
    required this.id,
    required this.name,
    required this.kind,
    required this.updatedAt,
    this.subscriptionUrl = '',
    this.nodes = const [],
    this.rawSingBoxJson,
    this.selectedOutboundTag = '',
    this.quota,
    this.autoUpdateHours = 24,
    this.autoUpdateEnabled = false,
    this.updateOnStartup = false,
  });

  final String id;
  final String name;
  final ProfileKind kind;
  final DateTime updatedAt;
  final String subscriptionUrl;
  final List<ProxyNode> nodes;
  final String? rawSingBoxJson;
  final String selectedOutboundTag;
  final SubscriptionQuota? quota;
  final int autoUpdateHours;
  final bool autoUpdateEnabled;
  final bool updateOnStartup;

  bool get hasRawJson =>
      rawSingBoxJson != null && rawSingBoxJson!.trim().isNotEmpty;

  ProfileEntry copyWith({
    String? id,
    String? name,
    ProfileKind? kind,
    DateTime? updatedAt,
    String? subscriptionUrl,
    List<ProxyNode>? nodes,
    String? rawSingBoxJson,
    bool clearRawJson = false,
    String? selectedOutboundTag,
    SubscriptionQuota? quota,
    int? autoUpdateHours,
    bool? autoUpdateEnabled,
    bool? updateOnStartup,
  }) {
    return ProfileEntry(
      id: id ?? this.id,
      name: name ?? this.name,
      kind: kind ?? this.kind,
      updatedAt: updatedAt ?? this.updatedAt,
      subscriptionUrl: subscriptionUrl ?? this.subscriptionUrl,
      nodes: nodes ?? this.nodes,
      rawSingBoxJson:
          clearRawJson ? null : (rawSingBoxJson ?? this.rawSingBoxJson),
      selectedOutboundTag: selectedOutboundTag ?? this.selectedOutboundTag,
      quota: quota ?? this.quota,
      autoUpdateHours: autoUpdateHours ?? this.autoUpdateHours,
      autoUpdateEnabled: autoUpdateEnabled ?? this.autoUpdateEnabled,
      updateOnStartup: updateOnStartup ?? this.updateOnStartup,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'kind': kind.id,
      'updatedAt': updatedAt.toIso8601String(),
      'subscriptionUrl': subscriptionUrl,
      'nodes': nodes.map((n) => n.toJson()).toList(),
      'rawSingBoxJson': rawSingBoxJson,
      'selectedOutboundTag': selectedOutboundTag,
      'quota': quota?.toJson(),
      'autoUpdateHours': autoUpdateHours,
      'autoUpdateEnabled': autoUpdateEnabled,
      'updateOnStartup': updateOnStartup,
    };
  }

  factory ProfileEntry.fromJson(Map<String, dynamic> json) {
    final nodesRaw = (json['nodes'] as List?) ?? const [];
    final quotaMap = json['quota'];
    return ProfileEntry(
      id: (json['id'] as String?) ?? 'default',
      name: (json['name'] as String?) ?? '默认配置',
      kind: ProfileKind.fromId(json['kind'] as String?),
      updatedAt: DateTime.tryParse((json['updatedAt'] as String?) ?? '') ??
          DateTime.now(),
      subscriptionUrl: (json['subscriptionUrl'] as String?) ?? '',
      nodes: nodesRaw
          .whereType<Map>()
          .map((item) => ProxyNode.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
      rawSingBoxJson: json['rawSingBoxJson'] as String?,
      selectedOutboundTag: (json['selectedOutboundTag'] as String?) ?? '',
      quota: quotaMap is Map
          ? SubscriptionQuota.fromJson(Map<String, dynamic>.from(quotaMap))
          : null,
      autoUpdateHours: (json['autoUpdateHours'] as num?)?.toInt() ?? 24,
      autoUpdateEnabled: (json['autoUpdateEnabled'] as bool?) ?? false,
      updateOnStartup: (json['updateOnStartup'] as bool?) ?? false,
    );
  }
}
