// 用户自定义策略组的持久化模型。
//
// 策略组最终会被注入 sing-box 的 `outbounds`，但界面上的关键词过滤、默认
// 成员与编辑 id 只属于 Meridian 自己，不能写进运行时配置。这里手写
// JSON 序列化，保持与项目其余模型一致，不引入代码生成。

/// 自定义策略组类型。
enum StrategyGroupType {
  selector('selector', '手动选择 (selector)'),
  urltest('urltest', '自动测速 (urltest)');

  const StrategyGroupType(this.id, this.label);

  final String id;
  final String label;

  static StrategyGroupType fromId(String? id) {
    final normalized = id?.trim().toLowerCase();
    return StrategyGroupType.values.firstWhere(
      (item) => item.id == normalized,
      orElse: () => StrategyGroupType.selector,
    );
  }
}

/// 一条用户自定义策略组。
class CustomStrategyGroup {
  const CustomStrategyGroup({
    required this.id,
    required this.tag,
    this.type = StrategyGroupType.selector,
    this.members = const <String>[],
    this.filterKeywords = const <String>[],
    this.defaultMember = '',
    this.interruptExistConnections = false,
    this.url = '',
    this.interval = '3m',
    this.tolerance = 50,
    this.enabled = true,
    this.icon = '',
  });

  /// 稳定标识，用于编辑 / 删除；为空表示尚未落盘的新组。
  final String id;

  /// sing-box outbound tag，也是组在界面上的显示名。
  final String tag;
  final StrategyGroupType type;

  /// 显式成员 tag。关键词过滤命中的节点在注入配置时再合并进来。
  final List<String> members;

  /// 只用于界面预览与「一键加入成员」的关键词，不写入运行时配置。
  final List<String> filterKeywords;

  /// selector 的默认成员；为空时使用第一个成员或上次保存的选择。
  final String defaultMember;
  final bool interruptExistConnections;

  /// urltest 的测速地址；为空时回退到全局延迟测试地址。
  final String url;
  final String interval;
  final int tolerance;
  final bool enabled;
  final String icon;

  CustomStrategyGroup copyWith({
    String? id,
    String? tag,
    StrategyGroupType? type,
    List<String>? members,
    List<String>? filterKeywords,
    String? defaultMember,
    bool? interruptExistConnections,
    String? url,
    String? interval,
    int? tolerance,
    bool? enabled,
    String? icon,
  }) {
    return CustomStrategyGroup(
      id: id ?? this.id,
      tag: tag ?? this.tag,
      type: type ?? this.type,
      members: members ?? this.members,
      filterKeywords: filterKeywords ?? this.filterKeywords,
      defaultMember: defaultMember ?? this.defaultMember,
      interruptExistConnections:
          interruptExistConnections ?? this.interruptExistConnections,
      url: url ?? this.url,
      interval: interval ?? this.interval,
      tolerance: tolerance ?? this.tolerance,
      enabled: enabled ?? this.enabled,
      icon: icon ?? this.icon,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'tag': tag,
        'type': type.id,
        'members': members,
        'filterKeywords': filterKeywords,
        'defaultMember': defaultMember,
        'interruptExistConnections': interruptExistConnections,
        'url': url,
        'interval': interval,
        'tolerance': tolerance,
        'enabled': enabled,
        if (icon.isNotEmpty) 'icon': icon,
      };

  factory CustomStrategyGroup.fromJson(Map<String, dynamic> json) {
    return CustomStrategyGroup(
      id: (json['id'] as String?) ?? '',
      tag: (json['tag'] as String?) ?? '',
      type: StrategyGroupType.fromId(json['type'] as String?),
      members: _stringList(json['members']),
      filterKeywords: _stringList(json['filterKeywords']),
      defaultMember: (json['defaultMember'] as String?) ?? '',
      interruptExistConnections:
          (json['interruptExistConnections'] as bool?) ?? false,
      url: (json['url'] as String?) ?? '',
      interval: (json['interval'] as String?)?.trim().isNotEmpty == true
          ? (json['interval'] as String).trim()
          : '3m',
      tolerance: (json['tolerance'] as num?)?.toInt() ?? 50,
      enabled: (json['enabled'] as bool?) ?? true,
      icon: (json['icon'] as String?)?.trim() ?? '',
    );
  }

  static List<String> _stringList(Object? raw) {
    if (raw is! List) return const <String>[];
    return <String>[
      for (final item in raw)
        if ('$item'.trim().isNotEmpty) '$item'.trim(),
    ];
  }
}
