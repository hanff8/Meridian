import 'dart:convert';

/// 路由编辑纯逻辑：对 sing-box 配置 [Map<String, dynamic>] 做
/// 策略组（selector/urltest）与路由规则（route.rules）的增删改与排序。
///
/// 本文件不依赖 Flutter，便于单元测试。所有方法都返回"新"的配置 Map
/// （深拷贝后修改），并可用 [encodeConfig] 编码回带缩进 2 的 JSON 字符串。

/// 识别为策略组的 outbound 类型。
const Set<String> strategyGroupTypes = {'selector', 'urltest'};

/// 路由规则里"匹配条件"可能用到的键（不含 outbound/action 等动作键）。
const List<String> ruleMatchKeys = <String>[
  'domain',
  'domain_suffix',
  'domain_keyword',
  'domain_regex',
  'geosite',
  'rule_set',
  'ip_cidr',
  'ip_is_private',
  'geoip',
  'port',
  'port_range',
  'source_ip_cidr',
  'source_port',
  'process_name',
  'process_path',
  'package_name',
  'inbound',
  'protocol',
  'clash_mode',
  'network',
  'user',
];

/// 路由规则里"动作"类的键，不属于匹配条件。
const Set<String> ruleActionKeys = <String>{
  'outbound',
  'action',
  'override_address',
  'override_port',
  'method',
  'no_drop',
  'sniffer',
  'server',
  'strategy',
};

/// 可选的新增匹配类型（用于 UI 下拉）。
const List<String> addableMatchKeys = <String>[
  'domain',
  'domain_suffix',
  'domain_keyword',
  'domain_regex',
  'rule_set',
  'ip_cidr',
  'port',
  'process_name',
  'clash_mode',
  'inbound',
  'protocol',
];

/// 将配置深拷贝一份，避免原地修改调用者对象。
Map<String, dynamic> cloneConfig(Map<String, dynamic> config) {
  return jsonDecode(jsonEncode(config)) as Map<String, dynamic>;
}

/// 将配置编码为 JSON 字符串（缩进 2，与模板预览一致）。
String encodeConfig(Map<String, dynamic> config) {
  return const JsonEncoder.withIndent('  ').convert(config);
}

Map<String, dynamic> _routeMap(Map<String, dynamic> config) {
  final existing = config['route'];
  if (existing is Map) {
    return existing.cast<String, dynamic>();
  }
  final route = <String, dynamic>{};
  config['route'] = route;
  return route;
}

/// 读取 route.rules（List<Map>），缺失时视为空列表。
List<Map<String, dynamic>> readRules(Map<String, dynamic> config) {
  final route = config['route'];
  if (route is! Map) return <Map<String, dynamic>>[];
  final rules = route['rules'];
  if (rules is! List) return <Map<String, dynamic>>[];
  return rules
      .whereType<Map>()
      .map((r) => r.cast<String, dynamic>())
      .toList(growable: false);
}

/// 读取全部 outbounds（List<Map>）。
List<Map<String, dynamic>> readOutbounds(Map<String, dynamic> config) {
  final outbounds = config['outbounds'];
  if (outbounds is! List) return <Map<String, dynamic>>[];
  return outbounds
      .whereType<Map>()
      .map((o) => o.cast<String, dynamic>())
      .toList(growable: false);
}

/// 读取所有 outbound 的 tag 列表（用作路由目标下拉）。
List<String> outboundTags(Map<String, dynamic> config) {
  final tags = <String>[];
  for (final outbound in readOutbounds(config)) {
    final tag = outbound['tag'];
    if (tag is String && tag.isNotEmpty) tags.add(tag);
  }
  return tags;
}

/// 读取策略组（type in {selector, urltest}）的下标与内容。
class StrategyGroup {
  const StrategyGroup({
    required this.index,
    required this.tag,
    required this.type,
    required this.members,
  });

  /// 在 outbounds 列表中的下标。
  final int index;
  final String tag;
  final String type;
  final List<String> members;

  Map<String, dynamic> toMap() => <String, dynamic>{
        'index': index,
        'tag': tag,
        'type': type,
        'members': members,
      };
}

/// 提取策略组列表。
List<StrategyGroup> readStrategyGroups(Map<String, dynamic> config) {
  final outbounds = readOutbounds(config);
  final groups = <StrategyGroup>[];
  for (var i = 0; i < outbounds.length; i++) {
    final outbound = outbounds[i];
    final type = outbound['type'];
    if (type is! String || !strategyGroupTypes.contains(type)) continue;
    final tag = outbound['tag'];
    final members = <String>[];
    final rawMembers = outbound['outbounds'];
    if (rawMembers is List) {
      for (final m in rawMembers) {
        if (m is String) members.add(m);
      }
    }
    groups.add(StrategyGroup(
      index: i,
      tag: tag is String ? tag : '',
      type: type,
      members: members,
    ));
  }
  return groups;
}

/// 判断一个规则 Map 里的匹配条件（去掉动作/目标键）。
Map<String, dynamic> ruleMatchConditions(Map<String, dynamic> rule) {
  final conditions = <String, dynamic>{};
  rule.forEach((key, value) {
    if (ruleActionKeys.contains(key)) return;
    conditions[key] = value;
  });
  return conditions;
}

/// 规则的 outbound 目标（可能为 null，例如 sniff/hijack-dns 动作规则）。
String? ruleOutbound(Map<String, dynamic> rule) {
  final outbound = rule['outbound'];
  return outbound is String ? outbound : null;
}

Map<String, dynamic> _rulesAsMutable(Map<String, dynamic> config) {
  final route = _routeMap(config);
  final existing = route['rules'];
  final rules = <dynamic>[];
  if (existing is List) {
    for (final r in existing) {
      rules.add(r is Map ? r.cast<String, dynamic>() : r);
    }
  }
  route['rules'] = rules;
  return route;
}

/// 新增一条路由规则，追加到列表末尾。返回被修改的新配置。
Map<String, dynamic> addRule(
  Map<String, dynamic> config,
  Map<String, dynamic> rule,
) {
  final next = cloneConfig(config);
  final route = _rulesAsMutable(next);
  (route['rules'] as List).add(Map<String, dynamic>.from(rule));
  return next;
}

/// 按下标更新一条规则（整体替换）。
Map<String, dynamic> updateRule(
  Map<String, dynamic> config,
  int index,
  Map<String, dynamic> rule,
) {
  final next = cloneConfig(config);
  final route = _rulesAsMutable(next);
  final rules = route['rules'] as List;
  if (index < 0 || index >= rules.length) {
    throw RangeError.index(index, rules, 'index');
  }
  rules[index] = Map<String, dynamic>.from(rule);
  return next;
}

/// 按下标删除一条规则。
Map<String, dynamic> removeRule(Map<String, dynamic> config, int index) {
  final next = cloneConfig(config);
  final route = _rulesAsMutable(next);
  final rules = route['rules'] as List;
  if (index < 0 || index >= rules.length) {
    throw RangeError.index(index, rules, 'index');
  }
  rules.removeAt(index);
  return next;
}

/// 上移一条规则（delta = -1）。越界时原样返回。
Map<String, dynamic> moveRuleUp(Map<String, dynamic> config, int index) {
  return _moveRule(config, index, -1);
}

/// 下移一条规则（delta = +1）。越界时原样返回。
Map<String, dynamic> moveRuleDown(Map<String, dynamic> config, int index) {
  return _moveRule(config, index, 1);
}

/// 通用移动（delta 可正可负）。
Map<String, dynamic> moveRule(
  Map<String, dynamic> config,
  int index,
  int delta,
) {
  return _moveRule(config, index, delta);
}

Map<String, dynamic> _moveRule(
  Map<String, dynamic> config,
  int index,
  int delta,
) {
  final next = cloneConfig(config);
  final route = _rulesAsMutable(next);
  final rules = route['rules'] as List;
  final target = index + delta;
  if (index < 0 || index >= rules.length) {
    throw RangeError.index(index, rules, 'index');
  }
  if (target < 0 || target >= rules.length) {
    return next;
  }
  final item = rules.removeAt(index);
  rules.insert(target, item);
  return next;
}

int _findOutboundIndex(List<dynamic> outbounds, String tag) {
  for (var i = 0; i < outbounds.length; i++) {
    final o = outbounds[i];
    if (o is Map && o['tag'] == tag) return i;
  }
  return -1;
}

Map<String, dynamic> _ensureOutbounds(Map<String, dynamic> config) {
  final existing = config['outbounds'];
  if (existing is List) {
    // 转成可变的 Map 列表。
    final outbounds = <dynamic>[];
    for (final o in existing) {
      outbounds.add(o is Map ? o.cast<String, dynamic>() : o);
    }
    config['outbounds'] = outbounds;
    return config;
  }
  config['outbounds'] = <dynamic>[];
  return config;
}

/// 新增一个策略组（selector/urltest）。若 tag 已存在会抛 [ArgumentError]。
Map<String, dynamic> addStrategyGroup(
  Map<String, dynamic> config, {
  required String tag,
  required String type,
  List<String> members = const <String>[],
  String? defaultMember,
}) {
  if (tag.trim().isEmpty) {
    throw ArgumentError.value(tag, 'tag', '策略组 tag 不能为空');
  }
  if (!strategyGroupTypes.contains(type)) {
    throw ArgumentError.value(type, 'type', '策略组类型必须是 selector 或 urltest');
  }
  final next = cloneConfig(config);
  _ensureOutbounds(next);
  final outbounds = next['outbounds'] as List;
  if (_findOutboundIndex(outbounds, tag) >= 0) {
    throw ArgumentError.value(tag, 'tag', '已存在同名 outbound');
  }
  final group = <String, dynamic>{
    'type': type,
    'tag': tag,
    'outbounds': List<String>.from(members),
  };
  if (type == 'selector') {
    group['default'] = defaultMember ?? (members.isNotEmpty ? members.first : '');
    group['interrupt_exist_connections'] = false;
  }
  outbounds.insert(0, group);
  return next;
}

/// 更新策略组的 tag / type / members。tag 改变时会同步更新其它 outbound 的
/// members 与路由规则里对旧 tag 的引用。
Map<String, dynamic> updateStrategyGroup(
  Map<String, dynamic> config,
  int index, {
  required String tag,
  required String type,
  required List<String> members,
  String? defaultMember,
}) {
  if (!strategyGroupTypes.contains(type)) {
    throw ArgumentError.value(type, 'type', '策略组类型必须是 selector 或 urltest');
  }
  final next = cloneConfig(config);
  _ensureOutbounds(next);
  final outbounds = next['outbounds'] as List;
  if (index < 0 || index >= outbounds.length) {
    throw RangeError.index(index, outbounds, 'index');
  }
  final existing = outbounds[index];
  if (existing is! Map) {
    throw StateError('outbounds[$index] 不是对象');
  }
  final oldTag = existing['tag'] as String?;
  existing['tag'] = tag;
  existing['type'] = type;
  existing['outbounds'] = List<String>.from(members);
  if (type == 'selector') {
    if (defaultMember != null) {
      existing['default'] = defaultMember;
    } else if (existing.containsKey('default') &&
        !members.contains(existing['default'])) {
      existing['default'] = members.isNotEmpty ? members.first : '';
    }
  } else {
    existing.remove('default');
  }
  // 同步重命名引用。
  if (oldTag != null && oldTag != tag) {
    _renameReferences(next, oldTag, tag);
  }
  return next;
}

/// 删除一个策略组（按 outbounds 下标）。
Map<String, dynamic> removeStrategyGroup(
  Map<String, dynamic> config,
  int index,
) {
  final next = cloneConfig(config);
  _ensureOutbounds(next);
  final outbounds = next['outbounds'] as List;
  if (index < 0 || index >= outbounds.length) {
    throw RangeError.index(index, outbounds, 'index');
  }
  outbounds.removeAt(index);
  return next;
}

/// 将配置中所有对 [oldTag] 的引用改为 [newTag]：
/// 其它 outbound 的 outbounds/default 成员 + 路由规则的 outbound。
void _renameReferences(
  Map<String, dynamic> config,
  String oldTag,
  String newTag,
) {
  final outbounds = config['outbounds'];
  if (outbounds is List) {
    for (final o in outbounds) {
      if (o is! Map) continue;
      final members = o['outbounds'];
      if (members is List) {
        for (var i = 0; i < members.length; i++) {
          if (members[i] == oldTag) members[i] = newTag;
        }
      }
      if (o['default'] == oldTag) o['default'] = newTag;
    }
  }
  final route = config['route'];
  if (route is Map) {
    final rules = route['rules'];
    if (rules is List) {
      for (final r in rules) {
        if (r is Map && r['outbound'] == oldTag) r['outbound'] = newTag;
      }
    }
    if (route['final'] == oldTag) route['final'] = newTag;
  }
}
