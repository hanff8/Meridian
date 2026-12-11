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
      final trimmed = part.trim();
      final separator = trimmed.indexOf('=');
      if (separator <= 0) continue;
      final key = trimmed.substring(0, separator).trim().toLowerCase();
      final val = _parseHeaderNumber(trimmed.substring(separator + 1));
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

  /// 订阅头里的数值理论上都是整数，但部分机场会输出小数 / 科学计数法
  /// （例如 `total=1.5e11`）并夹带空格或引号。按 int → double 顺序兜底，
  /// 避免整条配额因一个字段格式不规范而丢失。
  static int? _parseHeaderNumber(String raw) {
    final cleaned = raw
        .trim()
        .replaceAll('"', '')
        .replaceAll("'", '')
        .replaceAll(',', '')
        .trim();
    if (cleaned.isEmpty) return null;
    final asInt = int.tryParse(cleaned);
    if (asInt != null) return asInt;
    final asDouble = double.tryParse(cleaned);
    if (asDouble == null || !asDouble.isFinite) return null;
    return asDouble.round();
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
    this.selectedOutboundsByGroup = const <String, String>{},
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
  final Map<String, String> selectedOutboundsByGroup;
  final SubscriptionQuota? quota;
  final int autoUpdateHours;
  final bool autoUpdateEnabled;
  final bool updateOnStartup;

  bool get hasRawJson =>
      rawSingBoxJson != null && rawSingBoxJson!.trim().isNotEmpty;

  /// 某个策略组上次保存的选择。
  ///
  /// 旧版只记录了 `selectedOutboundTag`，且仅用于 proxy/connect；这里保留
  /// 标量回退，保证旧 profiles.json 与旧调用方行为不变。
  String? selectedOutboundForGroup(String groupName) {
    final saved = selectedOutboundsByGroup[groupName];
    if (saved != null && saved.isNotEmpty) return saved;
    if ((groupName == 'proxy' || groupName == 'connect') &&
        selectedOutboundTag.isNotEmpty) {
      return selectedOutboundTag;
    }
    return null;
  }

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
    Map<String, String>? selectedOutboundsByGroup,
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
      rawSingBoxJson: clearRawJson
          ? null
          : (rawSingBoxJson ?? this.rawSingBoxJson),
      selectedOutboundTag: selectedOutboundTag ?? this.selectedOutboundTag,
      selectedOutboundsByGroup:
          selectedOutboundsByGroup ?? this.selectedOutboundsByGroup,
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
      'selectedOutboundsByGroup': selectedOutboundsByGroup,
      'quota': quota?.toJson(),
      'autoUpdateHours': autoUpdateHours,
      'autoUpdateEnabled': autoUpdateEnabled,
      'updateOnStartup': updateOnStartup,
    };
  }

  factory ProfileEntry.fromJson(Map<String, dynamic> json) {
    final nodesRaw = (json['nodes'] as List?) ?? const [];
    final quotaMap = json['quota'];
    final selectedByGroupRaw = json['selectedOutboundsByGroup'];
    final selectedByGroup = <String, String>{};
    if (selectedByGroupRaw is Map) {
      for (final entry in selectedByGroupRaw.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String &&
            key.isNotEmpty &&
            value is String &&
            value.isNotEmpty) {
          selectedByGroup[key] = value;
        }
      }
    }
    return ProfileEntry(
      id: (json['id'] as String?) ?? 'default',
      name: (json['name'] as String?) ?? '默认配置',
      kind: ProfileKind.fromId(json['kind'] as String?),
      updatedAt:
          DateTime.tryParse((json['updatedAt'] as String?) ?? '') ??
          DateTime.now(),
      subscriptionUrl: (json['subscriptionUrl'] as String?) ?? '',
      nodes: nodesRaw
          .whereType<Map>()
          .map((item) => ProxyNode.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
      rawSingBoxJson: json['rawSingBoxJson'] as String?,
      selectedOutboundTag: (json['selectedOutboundTag'] as String?) ?? '',
      selectedOutboundsByGroup: selectedByGroup,
      quota: quotaMap is Map
          ? SubscriptionQuota.fromJson(Map<String, dynamic>.from(quotaMap))
          : null,
      autoUpdateHours: (json['autoUpdateHours'] as num?)?.toInt() ?? 24,
      autoUpdateEnabled: (json['autoUpdateEnabled'] as bool?) ?? false,
      updateOnStartup: (json['updateOnStartup'] as bool?) ?? false,
    );
  }
}
