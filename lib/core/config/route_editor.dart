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


// ---------------------------------------------------------------------------
// 草稿精编工作台扩展：拖拽排序、复制、兜底、DNS 规则与草稿摘要。
// ---------------------------------------------------------------------------

/// 将 [index] 处的路由规则拖拽移动到 [newIndex]。
///
/// [newIndex] 是"移除原规则之后"的 0 基目标下标（即最终落点）。Flutter 的
/// `ReorderableListView.onReorder` 回调给出的是移除前的下标，UI 层必须先做
/// `if (newIndex > oldIndex) newIndex -= 1;` 再调用本函数。
/// 越界的 [newIndex] 会被夹到合法范围；[oldIndex] 越界抛 [RangeError]。
Map<String, dynamic> reorderRouteRule(
  Map<String, dynamic> config,
  int oldIndex,
  int newIndex,
) {
  final next = cloneConfig(config);
  final route = _rulesAsMutable(next);
  _reorderList(route['rules'] as List, oldIndex, newIndex);
  return next;
}

/// 复制 [index] 处的路由规则（深拷贝），插入到 `index + 1`。
Map<String, dynamic> duplicateRule(Map<String, dynamic> config, int index) {
  final next = cloneConfig(config);
  final route = _rulesAsMutable(next);
  final rules = route['rules'] as List;
  _checkIndex(rules, index);
  rules.insert(index + 1, cloneConfig(_asStringMap(rules[index])));
  return next;
}

/// 读取 `route.final`，缺失时返回空字符串。
String readRouteFinal(Map<String, dynamic> config) {
  final route = config['route'];
  if (route is! Map) return '';
  final value = route['final'];
  return value is String ? value : '';
}

/// 设置 `route.final`；传入空字符串会移除该键。
Map<String, dynamic> updateRouteFinal(
  Map<String, dynamic> config,
  String outboundTag,
) {
  final next = cloneConfig(config);
  final route = _routeMap(next);
  if (outboundTag.trim().isEmpty) {
    route.remove('final');
  } else {
    route['final'] = outboundTag;
  }
  return next;
}

/// 读取 `dns.servers` 的 tag 列表。
List<String> readDnsServers(Map<String, dynamic> config) {
  final dns = config['dns'];
  if (dns is! Map) return <String>[];
  final servers = dns['servers'];
  if (servers is! List) return <String>[];
  final tags = <String>[];
  for (final server in servers) {
    if (server is! Map) continue;
    final tag = server['tag'];
    if (tag is String && tag.isNotEmpty) tags.add(tag);
  }
  return tags;
}

/// 读取 `dns.rules`，缺失时视为空列表。
List<Map<String, dynamic>> readDnsRules(Map<String, dynamic> config) {
  final dns = config['dns'];
  if (dns is! Map) return <Map<String, dynamic>>[];
  final rules = dns['rules'];
  if (rules is! List) return <Map<String, dynamic>>[];
  return rules
      .whereType<Map>()
      .map((r) => r.cast<String, dynamic>())
      .toList(growable: false);
}

/// 读取 `dns.final`，缺失时返回空字符串。
String readDnsFinal(Map<String, dynamic> config) {
  final dns = config['dns'];
  if (dns is! Map) return '';
  final value = dns['final'];
  return value is String ? value : '';
}

/// 设置 `dns.final`；传入空字符串会移除该键。
Map<String, dynamic> updateDnsFinal(
  Map<String, dynamic> config,
  String serverTag,
) {
  final next = cloneConfig(config);
  final dns = _dnsMap(next);
  if (serverTag.trim().isEmpty) {
    dns.remove('final');
  } else {
    dns['final'] = serverTag;
  }
  return next;
}

/// 新增一条 DNS 规则，追加到 `dns.rules` 末尾。
Map<String, dynamic> addDnsRule(
  Map<String, dynamic> config,
  Map<String, dynamic> rule,
) {
  final next = cloneConfig(config);
  final dns = _dnsRulesAsMutable(next);
  (dns['rules'] as List).add(Map<String, dynamic>.from(rule));
  return next;
}

/// 按下标整体替换一条 DNS 规则。
Map<String, dynamic> updateDnsRule(
  Map<String, dynamic> config,
  int index,
  Map<String, dynamic> rule,
) {
  final next = cloneConfig(config);
  final rules = _dnsRulesAsMutable(next)['rules'] as List;
  _checkIndex(rules, index);
  rules[index] = Map<String, dynamic>.from(rule);
  return next;
}

/// 按下标删除一条 DNS 规则。
Map<String, dynamic> removeDnsRule(Map<String, dynamic> config, int index) {
  final next = cloneConfig(config);
  final rules = _dnsRulesAsMutable(next)['rules'] as List;
  _checkIndex(rules, index);
  rules.removeAt(index);
  return next;
}

/// DNS 规则拖拽排序；[newIndex] 语义同 [reorderRouteRule]（移除后的目标下标）。
Map<String, dynamic> reorderDnsRule(
  Map<String, dynamic> config,
  int oldIndex,
  int newIndex,
) {
  final next = cloneConfig(config);
  _reorderList(_dnsRulesAsMutable(next)['rules'] as List, oldIndex, newIndex);
  return next;
}

/// 复制一条 DNS 规则（深拷贝）到 `index + 1`。
Map<String, dynamic> duplicateDnsRule(
  Map<String, dynamic> config,
  int index,
) {
  final next = cloneConfig(config);
  final rules = _dnsRulesAsMutable(next)['rules'] as List;
  _checkIndex(rules, index);
  rules.insert(index + 1, cloneConfig(_asStringMap(rules[index])));
  return next;
}

/// 上移一条 DNS 规则；已在首位时原样返回。
Map<String, dynamic> moveDnsRuleUp(Map<String, dynamic> config, int index) {
  return _moveDnsRule(config, index, -1);
}

/// 下移一条 DNS 规则；已在末位时原样返回。
Map<String, dynamic> moveDnsRuleDown(Map<String, dynamic> config, int index) {
  return _moveDnsRule(config, index, 1);
}

Map<String, dynamic> _moveDnsRule(
  Map<String, dynamic> config,
  int index,
  int delta,
) {
  final next = cloneConfig(config);
  final rules = _dnsRulesAsMutable(next)['rules'] as List;
  _checkIndex(rules, index);
  final target = index + delta;
  if (target < 0 || target >= rules.length) return next;
  rules.insert(target, rules.removeAt(index));
  return next;
}

Map<String, dynamic> _dnsMap(Map<String, dynamic> config) {
  final existing = config['dns'];
  if (existing is Map) {
    final dns = existing.cast<String, dynamic>();
    config['dns'] = dns;
    return dns;
  }
  final dns = <String, dynamic>{};
  config['dns'] = dns;
  return dns;
}

Map<String, dynamic> _dnsRulesAsMutable(Map<String, dynamic> config) {
  final dns = _dnsMap(config);
  final existing = dns['rules'];
  final rules = <dynamic>[];
  if (existing is List) {
    for (final r in existing) {
      rules.add(r is Map ? r.cast<String, dynamic>() : r);
    }
  }
  dns['rules'] = rules;
  return dns;
}

Map<String, dynamic> _asStringMap(dynamic value) {
  if (value is Map) return value.cast<String, dynamic>();
  throw StateError('规则不是对象');
}

void _checkIndex(List<dynamic> list, int index) {
  if (index < 0 || index >= list.length) {
    throw RangeError.index(index, list, 'index');
  }
}

void _reorderList(List<dynamic> list, int oldIndex, int newIndex) {
  _checkIndex(list, oldIndex);
  final target = newIndex.clamp(0, list.length - 1);
  if (target == oldIndex) return;
  list.insert(target, list.removeAt(oldIndex));
}

/// 草稿配置摘要：用于「OpenWrt 部署」页的待推送配置卡。
class DraftConfigSummary {
  const DraftConfigSummary({
    required this.valid,
    this.error,
    this.nodeCount = 0,
    this.groupCount = 0,
    this.routeRuleCount = 0,
    this.dnsRuleCount = 0,
    this.inboundTypes = const <String>[],
    this.hasTun = false,
    this.hasTProxy = false,
    this.hasMixed = false,
    this.clashApiAddress = '',
    this.routeFinal = '',
    this.dnsFinal = '',
    this.routerFriendly = false,
    this.routerHint = '',
  });

  const DraftConfigSummary.invalid(String message)
    : this(valid: false, error: message);

  final bool valid;
  final String? error;
  final int nodeCount;
  final int groupCount;
  final int routeRuleCount;
  final int dnsRuleCount;
  final List<String> inboundTypes;
  final bool hasTun;
  final bool hasTProxy;
  final bool hasMixed;
  final String clashApiAddress;
  final String routeFinal;
  final String dnsFinal;

  /// 是否具备网关透明代理入站（TUN 或 TProxy）。
  final bool routerFriendly;

  /// 不适合作网关时的中文提示；`routerFriendly` 为 true 或配置无效时为空。
  final String routerHint;
}

/// 非"真实节点"的 outbound 类型。
const Set<String> _nonNodeOutboundTypes = <String>{
  'selector',
  'urltest',
  'direct',
  'block',
  'dns',
};

/// 安全解析 [jsonText] 并提取部署相关摘要；空文本或非法 JSON 返回
/// `valid: false` 与错误描述，绝不抛异常。
DraftConfigSummary summarizeDraftConfig(String jsonText) {
  final text = jsonText.trim();
  if (text.isEmpty) return const DraftConfigSummary.invalid('配置草稿为空');
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    return const DraftConfigSummary.invalid('JSON 解析失败');
  }
  if (decoded is! Map) {
    return const DraftConfigSummary.invalid('配置根节点必须是 JSON 对象');
  }
  final config = decoded.cast<String, dynamic>();

  var nodeCount = 0;
  var groupCount = 0;
  for (final outbound in readOutbounds(config)) {
    final type = outbound['type'];
    if (type is! String) continue;
    if (strategyGroupTypes.contains(type)) groupCount++;
    if (!_nonNodeOutboundTypes.contains(type)) nodeCount++;
  }

  final inboundTypes = <String>[];
  final inbounds = config['inbounds'];
  if (inbounds is List) {
    for (final inbound in inbounds) {
      if (inbound is! Map) continue;
      final type = inbound['type'];
      if (type is String && !inboundTypes.contains(type)) {
        inboundTypes.add(type);
      }
    }
  }
  final hasTun = inboundTypes.contains('tun');
  final hasTProxy = inboundTypes.contains('tproxy');
  final hasMixed = inboundTypes.contains('mixed');
  final routerFriendly = hasTun || hasTProxy;

  var clashApi = '';
  final experimental = config['experimental'];
  if (experimental is Map) {
    final clash = experimental['clash_api'];
    if (clash is Map) {
      final address = clash['external_controller'];
      if (address is String) clashApi = address;
    }
  }

  return DraftConfigSummary(
    valid: true,
    nodeCount: nodeCount,
    groupCount: groupCount,
    routeRuleCount: readRules(config).length,
    dnsRuleCount: readDnsRules(config).length,
    inboundTypes: inboundTypes,
    hasTun: hasTun,
    hasTProxy: hasTProxy,
    hasMixed: hasMixed,
    clashApiAddress: clashApi,
    routeFinal: readRouteFinal(config),
    dnsFinal: readDnsFinal(config),
    routerFriendly: routerFriendly,
    routerHint: routerFriendly
        ? ''
        : '当前草稿没有 TUN / TProxy 入站，仅 Mixed 代理端口无法让局域网设备透明走网关；'
              '建议在配置生成器中选择 OpenWrt 网关方案，或手动添加 TUN / TProxy 入站。',
  );
}
