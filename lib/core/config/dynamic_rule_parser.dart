// Loon / Surge 风格动态分流规则的解析、格式化与智能建议。
//
// 用户熟悉的写法（每行一条）：
//
//   DOMAIN-SUFFIX,openai.com,PROXY
//   DOMAIN,example.com,DIRECT
//   IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
//   PROCESS-NAME,steam.exe,DIRECT
//
// 本文件把这类文本解析成结构化 [RouteRule]，并反方向生成同样的预览行。
// 纯 Dart，不 import Flutter：解析逻辑可以直接单测，也被状态层复用。
//
// 策略映射约定（与 sing-box 动作一一对应）：
//   PROXY       → route + proxyTag（导入配置里可能是真实出站名）
//   DIRECT      → route + direct
//   REJECT      → reject
//   REJECT-DROP → reject + method: drop
//   其他非空值  → route + 该值（策略组 / 自定义 selector tag）

import 'dns_route_builder.dart';

/// 支持的 Loon / Surge 规则类型。
///
/// `IP-CIDR6` 与 `IP-CIDR` 在 sing-box 里都落到 `ip_cidr`，区别只影响裸 IP
/// 自动补前缀时的族判定；`DEST-PORT` 是 `DST-PORT` 的常见别名。
enum DynamicRuleType {
  domain('DOMAIN'),
  domainSuffix('DOMAIN-SUFFIX'),
  domainKeyword('DOMAIN-KEYWORD'),
  domainRegex('DOMAIN-REGEX'),
  ipCidr('IP-CIDR'),
  ipCidr6('IP-CIDR6'),
  srcIpCidr('SRC-IP-CIDR'),
  dstPort('DST-PORT'),
  srcPort('SRC-PORT'),
  processName('PROCESS-NAME'),
  processPath('PROCESS-PATH'),
  packageName('PACKAGE-NAME'),
  protocol('PROTOCOL'),
  network('NETWORK'),
  ruleSet('RULE-SET');

  const DynamicRuleType(this.label);

  /// 规则行首的类型名（大写，与 Loon / Surge 一致）。
  final String label;

  /// 解析类型名；`DEST-PORT` 归一到 [dstPort]，未知类型返回 null。
  static DynamicRuleType? fromLabel(String? raw) {
    final label = (raw ?? '').trim().toUpperCase();
    if (label == 'DEST-PORT') return DynamicRuleType.dstPort;
    for (final type in DynamicRuleType.values) {
      if (type.label == label) return type;
    }
    return null;
  }
}

/// 解析失败：消息直接展示给用户（中文，说明哪一段不合法）。
class DynamicRuleParseException implements Exception {
  const DynamicRuleParseException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 批量解析中某一行的问题。
class DynamicRuleParseError {
  const DynamicRuleParseError({
    required this.lineNumber,
    required this.line,
    required this.message,
  });

  /// 1 起始的行号（与编辑器显示一致）。
  final int lineNumber;
  final String line;
  final String message;

  @override
  String toString() => '第 $lineNumber 行：$message';
}

/// 批量解析结果：成功规则 + 逐行错误。
class DynamicRuleBatchResult {
  const DynamicRuleBatchResult({required this.rules, required this.errors});

  final List<RouteRule> rules;
  final List<DynamicRuleParseError> errors;

  bool get hasErrors => errors.isNotEmpty;
}

/// 一条智能建议（连接详情里预填的候选）。
class DynamicRuleSuggestion {
  const DynamicRuleSuggestion({required this.type, required this.value});

  final DynamicRuleType type;
  final String value;

  /// 卡片 / Chip 上的展示文案，例如 `DOMAIN-SUFFIX · openai.com`。
  String get label => '${type.label} · $value';

  /// 转成可提交的规则；[policy] 默认走代理。
  RouteRule toRouteRule({String proxyTag = 'proxy', String policy = 'PROXY'}) {
    return buildDynamicRouteRule(
      type: type.label,
      value: value,
      policy: policy,
      proxyTag: proxyTag,
    );
  }
}

/// 供 UI 下拉框使用的类型名（顺序即推荐顺序）。
List<String> get dynamicRuleTypeLabels => [
      for (final type in DynamicRuleType.values) type.label,
    ];

/// 把「类型 + 匹配值 + 策略」组装成一条 [RouteRule]。
///
/// 快速规则表单与智能建议都走这里，保证和批量解析的字段归一化完全一致。
RouteRule buildDynamicRouteRule({
  required String type,
  required String value,
  required String policy,
  String proxyTag = 'proxy',
  String? id,
}) {
  final ruleType = DynamicRuleType.fromLabel(type);
  if (ruleType == null) {
    throw DynamicRuleParseException('不支持的规则类型：$type');
  }
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    throw const DynamicRuleParseException('匹配值不能为空');
  }
  final rule = _buildRule(
    ruleType,
    trimmed,
    id: id ?? _newRuleId(),
  );
  return applyDynamicPolicy(rule, policy, proxyTag: proxyTag);
}

/// 解析单行 Loon / Surge 规则。
///
/// 行格式：`类型,匹配值,策略[,flag...]`。尾部已知 flag（如 `no-resolve`）
/// 会被剥离；正则里的逗号通过「首段类型 + 尾段策略」定位，不会被误切。
RouteRule parseDynamicRuleLine(
  String line, {
  String proxyTag = 'proxy',
  String? id,
}) {
  final trimmed = line.trim();
  if (trimmed.isEmpty) {
    throw const DynamicRuleParseException('规则为空');
  }
  final parts = trimmed.split(',').map((part) => part.trim()).toList();
  if (parts.length < 3) {
    throw const DynamicRuleParseException('格式应为「类型,匹配值,策略」');
  }
  final type = DynamicRuleType.fromLabel(parts.first);
  if (type == null) {
    throw DynamicRuleParseException('不支持的规则类型：${parts.first}');
  }

  // 从尾部剥离已知 flag（目前只有 no-resolve 对 sing-box 有意义：
  // IP 规则不触发域名解析；其余 flag 仅为兼容 Surge 写法而忽略）。
  var end = parts.length;
  while (end > 2 && _knownFlags.contains(parts[end - 1].toLowerCase())) {
    end--;
  }
  if (end < 3) {
    throw const DynamicRuleParseException('缺少策略（例如 PROXY / DIRECT / REJECT）');
  }
  final policy = parts[end - 1];
  if (policy.isEmpty) {
    throw const DynamicRuleParseException('缺少策略（例如 PROXY / DIRECT / REJECT）');
  }
  final value = parts.sublist(1, end - 1).join(',').trim();
  if (value.isEmpty) {
    throw const DynamicRuleParseException('匹配值不能为空');
  }

  final rule = _buildRule(type, value, id: id ?? _newRuleId());
  return applyDynamicPolicy(rule, policy, proxyTag: proxyTag);
}

/// 批量解析多行文本。
///
/// 空行与 `#` / `//` / `;` 开头的注释行会被忽略；错误行不会中断其余行，
/// 而是收进 [DynamicRuleBatchResult.errors]（带 1 起始行号）。
DynamicRuleBatchResult parseDynamicRulesText(
  String text, {
  String proxyTag = 'proxy',
}) {
  final rules = <RouteRule>[];
  final errors = <DynamicRuleParseError>[];
  final lines = text.split('\n');
  var sequence = 0;
  for (var index = 0; index < lines.length; index++) {
    final raw = lines[index];
    final trimmed = raw.trim();
    if (trimmed.isEmpty || _isComment(trimmed)) continue;
    try {
      rules.add(
        parseDynamicRuleLine(
          trimmed,
          proxyTag: proxyTag,
          id: 'dyn-${DateTime.now().microsecondsSinceEpoch}-${sequence++}',
        ),
      );
    } on DynamicRuleParseException catch (error) {
      errors.add(
        DynamicRuleParseError(
          lineNumber: index + 1,
          line: trimmed,
          message: error.message,
        ),
      );
    }
  }
  return DynamicRuleBatchResult(rules: rules, errors: errors);
}

/// 把策略名套到规则上。
RouteRule applyDynamicPolicy(
  RouteRule rule,
  String policy, {
  String proxyTag = 'proxy',
}) {
  final trimmed = policy.trim();
  if (trimmed.isEmpty) {
    throw const DynamicRuleParseException('缺少策略（例如 PROXY / DIRECT / REJECT）');
  }
  switch (trimmed.toUpperCase()) {
    case 'PROXY':
      return rule.copyWith(action: RouteRuleAction.route, outbound: proxyTag);
    case 'DIRECT':
      return rule.copyWith(
        action: RouteRuleAction.route,
        outbound: _logicalDirectTag,
      );
    case 'REJECT':
      return rule.copyWith(
        action: RouteRuleAction.reject,
        outbound: null,
        rejectMethod: null,
        rejectNoDrop: false,
      );
    case 'REJECT-DROP':
      return rule.copyWith(
        action: RouteRuleAction.reject,
        outbound: null,
        rejectMethod: 'drop',
      );
    default:
      // 策略组 / 自定义 selector tag：原样作为出站目标。
      return rule.copyWith(action: RouteRuleAction.route, outbound: trimmed);
  }
}

/// 生成一行 Loon / Surge 风格的预览（例如 `DOMAIN-SUFFIX,openai.com,PROXY`）。
///
/// 一条 [RouteRule] 可以带多个同类型匹配值；预览用逗号连接，便于一眼看全。
/// 无法用单行表达的规则（多类匹配条件、纯动作规则）返回 `自定义规则`。
String formatRouteRuleAsLoonSurge(
  RouteRule rule, {
  String proxyTag = 'proxy',
}) {
  final match = _describeMatch(rule);
  if (match == null) return '自定义规则';
  return '${match.$1.label},${match.$2},${_policyLabel(rule, proxyTag)}';
}

/// 动态规则的去重键：只比较「匹配条件」，忽略动作与出站。
///
/// 用 [buildRouteRules] 生成与运行配置完全一致的字段名后再剔除动作字段，
/// 因此 `DOMAIN,example.com,PROXY` 与 `DOMAIN,example.com,DIRECT` 被视为
/// 同一条规则的两种目标，而不是两条不同规则。
String dynamicRuleMatchKey(RouteRule rule) {
  final built = buildRouteRules([rule.copyWith(enabled: true)]);
  if (built.isEmpty) return '{}';
  final match = Map<String, dynamic>.from(built.first);
  for (final key in _actionKeys) {
    match.remove(key);
  }
  return _canonicalJson(match);
}

/// 从连接目标与进程名生成有序候选：
/// 父域名后缀 → 精确域名 / IP-CIDR → 进程名 → 目标端口。
List<DynamicRuleSuggestion> suggestDynamicRuleCandidates({
  required String destination,
  String processName = '',
}) {
  final (host, port) = _splitDestination(destination);
  final suggestions = <DynamicRuleSuggestion>[];

  if (host.isNotEmpty) {
    if (_isIpv4(host)) {
      suggestions.add(
        DynamicRuleSuggestion(type: DynamicRuleType.ipCidr, value: '$host/32'),
      );
    } else if (_isIpv6(host)) {
      suggestions.add(
        DynamicRuleSuggestion(type: DynamicRuleType.ipCidr6, value: '$host/128'),
      );
    } else if (_looksLikeHostname(host)) {
      final parent = _registrableDomain(host);
      if (parent.isNotEmpty && parent != host) {
        suggestions.add(
          DynamicRuleSuggestion(
            type: DynamicRuleType.domainSuffix,
            value: parent,
          ),
        );
      }
      suggestions.add(
        DynamicRuleSuggestion(type: DynamicRuleType.domain, value: host),
      );
    }
  }

  final process = processName.trim();
  if (process.isNotEmpty) {
    suggestions.add(
      DynamicRuleSuggestion(type: DynamicRuleType.processName, value: process),
    );
  }
  if (port != null && port > 0) {
    suggestions.add(
      DynamicRuleSuggestion(type: DynamicRuleType.dstPort, value: '$port'),
    );
  }
  return suggestions;
}

/// 判断字符串是否是 IPv4 字面量。
bool isIpv4Literal(String value) => _isIpv4(value.trim());

/// 判断字符串是否是 IPv6 字面量。
bool isIpv6Literal(String value) => _isIpv6(value.trim());

// ---------------------------------------------------------------------------
// 内部实现
// ---------------------------------------------------------------------------

/// 与 `config_policy` 的逻辑出站名保持一致。这里重复定义而不是 import：
/// config_policy 依赖 AppSettings → Flutter，会破坏本文件的纯 Dart 约束。
const String _logicalProxyTag = 'proxy';
const String _logicalDirectTag = 'direct';

const Set<String> _knownFlags = {'no-resolve', 'force-remote-dns', 'pre-matching'};

/// 动作 / 动作参数字段：去重键只保留匹配条件。
const List<String> _actionKeys = [
  'action',
  'outbound',
  'method',
  'no_drop',
  'override_address',
  'override_port',
  'udp_disable_domain_unmapping',
  'udp_connect',
  'udp_timeout',
  'tls_fragment',
  'tls_record_fragment',
  'server',
  'strategy',
  'disable_cache',
  'rewrite_ttl',
  'client_subnet',
  'sniffer',
  'timeout',
];

/// 常见两级公共后缀：父域名需要保留三段（如 `www.bbc.co.uk` → `bbc.co.uk`）。
const Set<String> _multiPartPublicSuffixes = {
  'co.uk',
  'org.uk',
  'ac.uk',
  'gov.uk',
  'com.cn',
  'net.cn',
  'org.cn',
  'gov.cn',
  'edu.cn',
  'com.au',
  'net.au',
  'org.au',
  'co.jp',
  'ne.jp',
  'or.jp',
  'co.kr',
  'or.kr',
  'com.hk',
  'com.tw',
  'com.sg',
  'com.my',
  'co.in',
  'co.nz',
  'co.za',
  'com.br',
  'com.mx',
  'com.tr',
  'com.ru',
  'co.il',
};

String _newRuleId() => 'dyn-${DateTime.now().microsecondsSinceEpoch}';

bool _isComment(String line) =>
    line.startsWith('#') || line.startsWith('//') || line.startsWith(';');

RouteRule _buildRule(
  DynamicRuleType type,
  String value, {
  required String id,
}) {
  switch (type) {
    case DynamicRuleType.domain:
      return RouteRule(id: id, domains: [value]);
    case DynamicRuleType.domainSuffix:
      return RouteRule(
        id: id,
        domainSuffixes: [_stripLeadingDot(value)],
      );
    case DynamicRuleType.domainKeyword:
      return RouteRule(id: id, domainKeywords: [value]);
    case DynamicRuleType.domainRegex:
      return RouteRule(id: id, domainRegexes: [value]);
    case DynamicRuleType.ipCidr:
    case DynamicRuleType.ipCidr6:
      final cidr = _normalizeCidr(
        value,
        requireIpv6: type == DynamicRuleType.ipCidr6,
      );
      return RouteRule(id: id, ipCidrs: [cidr]);
    case DynamicRuleType.srcIpCidr:
      final cidr = _normalizeCidr(value);
      return RouteRule(id: id, sourceIpCidrs: [cidr]);
    case DynamicRuleType.dstPort:
      final (ports, ranges) = _parsePorts(value);
      return RouteRule(id: id, ports: ports, portRanges: ranges);
    case DynamicRuleType.srcPort:
      final (ports, ranges) = _parsePorts(value);
      return RouteRule(
        id: id,
        sourcePorts: ports,
        sourcePortRanges: ranges,
      );
    case DynamicRuleType.processName:
      return RouteRule(id: id, processName: value);
    case DynamicRuleType.processPath:
      return RouteRule(id: id, processPath: value);
    case DynamicRuleType.packageName:
      return RouteRule(id: id, packageName: value);
    case DynamicRuleType.protocol:
      return RouteRule(id: id, protocols: [value.toLowerCase()]);
    case DynamicRuleType.network:
      return RouteRule(id: id, networks: [value.toLowerCase()]);
    case DynamicRuleType.ruleSet:
      return RouteRule(id: id, ruleSets: [value]);
  }
}

String _stripLeadingDot(String value) =>
    value.startsWith('.') ? value.substring(1) : value;

/// 校验并补全 CIDR：裸 IP 按族补 `/32` 或 `/128`。
String _normalizeCidr(String value, {bool requireIpv6 = false}) {
  final parts = value.split('/');
  if (parts.length > 2) {
    throw DynamicRuleParseException('CIDR 格式不正确：$value');
  }
  final address = parts.first.trim();
  final isV6 = _isIpv6(address);
  final isV4 = _isIpv4(address);
  if (!isV4 && !isV6) {
    throw DynamicRuleParseException('不是合法的 IP 地址：$address');
  }
  if (requireIpv6 && !isV6) {
    throw DynamicRuleParseException('IP-CIDR6 需要 IPv6 地址：$address');
  }
  if (parts.length == 2) {
    final prefix = int.tryParse(parts[1].trim());
    final max = isV6 ? 128 : 32;
    if (prefix == null || prefix < 0 || prefix > max) {
      throw DynamicRuleParseException('CIDR 前缀长度不合法：${parts[1]}');
    }
    return '$address/$prefix';
  }
  return '$address/${isV6 ? 128 : 32}';
}

/// 解析端口 / 端口段；`a-b` 转成 sing-box 的 `a:b`。
(List<int>, List<String>) _parsePorts(String value) {
  final ports = <int>[];
  final ranges = <String>[];
  for (final raw in value.split(',')) {
    final item = raw.trim();
    if (item.isEmpty) continue;
    if (item.contains('-')) {
      final bounds = item.split('-');
      if (bounds.length != 2) {
        throw DynamicRuleParseException('端口段格式不正确：$item');
      }
      final start = int.tryParse(bounds[0].trim());
      final end = int.tryParse(bounds[1].trim());
      if (start == null || end == null || start < 0 || end > 65535 || start > end) {
        throw DynamicRuleParseException('端口段格式不正确：$item');
      }
      ranges.add('$start:$end');
    } else {
      final port = int.tryParse(item);
      if (port == null || port < 0 || port > 65535) {
        throw DynamicRuleParseException('端口不合法：$item');
      }
      ports.add(port);
    }
  }
  if (ports.isEmpty && ranges.isEmpty) {
    throw const DynamicRuleParseException('端口不能为空');
  }
  return (ports, ranges);
}

/// 拆出目标里的主机与端口，兼容 `[2001:db8::1]:443`、`host:443` 与裸 IPv6。
(String, int?) _splitDestination(String destination) {
  final value = destination.trim();
  if (value.isEmpty) return ('', null);

  if (value.startsWith('[')) {
    final end = value.indexOf(']');
    if (end > 1) {
      final host = value.substring(1, end);
      final rest = value.substring(end + 1);
      final port = rest.startsWith(':') ? int.tryParse(rest.substring(1)) : null;
      return (host, port);
    }
  }

  // 恰好一个冒号才可能是 host:port；多个冒号是裸 IPv6。
  if (':'.allMatches(value).length == 1) {
    final index = value.indexOf(':');
    final host = value.substring(0, index);
    final port = int.tryParse(value.substring(index + 1));
    if (port != null) return (host, port);
  }
  return (value, null);
}

/// 取可注册的父域名：`api.chat.openai.com` → `openai.com`；
/// `www.bbc.co.uk` → `bbc.co.uk`（两级公共后缀保留三段）。
String _registrableDomain(String host) {
  final labels = host
      .toLowerCase()
      .split('.')
      .where((label) => label.isNotEmpty)
      .toList();
  if (labels.length <= 2) return labels.join('.');
  final lastTwo = '${labels[labels.length - 2]}.${labels.last}';
  if (_multiPartPublicSuffixes.contains(lastTwo)) {
    return labels.sublist(labels.length - 3).join('.');
  }
  return lastTwo;
}

bool _looksLikeHostname(String host) =>
    host.isNotEmpty && !host.contains(' ') && host.contains('.');

bool _isIpv4(String value) {
  final parts = value.split('.');
  if (parts.length != 4) return false;
  for (final part in parts) {
    if (part.isEmpty || part.length > 3) return false;
    final number = int.tryParse(part);
    if (number == null || number < 0 || number > 255) return false;
  }
  return true;
}

bool _isIpv6(String value) {
  if (!value.contains(':')) return false;
  if (!RegExp(r'^[0-9a-fA-F:.]+$').hasMatch(value)) return false;
  if (value.startsWith(':') && !value.startsWith('::')) return false;
  if (value.endsWith(':') && !value.endsWith('::')) return false;
  final doubleColons = '::'.allMatches(value).length;
  if (doubleColons > 1) return false;

  var groups = 0;
  for (final part in value.split(':')) {
    if (part.isEmpty) continue;
    if (part.contains('.')) {
      if (!_isIpv4(part)) return false;
      groups += 2;
      continue;
    }
    if (part.length > 4 || !RegExp(r'^[0-9a-fA-F]{1,4}$').hasMatch(part)) {
      return false;
    }
    groups++;
  }
  return doubleColons == 1 ? groups < 8 : groups == 8;
}

(DynamicRuleType, String)? _describeMatch(RouteRule rule) {
  if (rule.domains.isNotEmpty) {
    return (DynamicRuleType.domain, rule.domains.join(','));
  }
  if (rule.domainSuffixes.isNotEmpty) {
    return (DynamicRuleType.domainSuffix, rule.domainSuffixes.join(','));
  }
  if (rule.domainKeywords.isNotEmpty) {
    return (DynamicRuleType.domainKeyword, rule.domainKeywords.join(','));
  }
  if (rule.domainRegexes.isNotEmpty) {
    return (DynamicRuleType.domainRegex, rule.domainRegexes.join(','));
  }
  if (rule.ipCidrs.isNotEmpty) {
    final type = rule.ipCidrs.every(_isIpv6)
        ? DynamicRuleType.ipCidr6
        : DynamicRuleType.ipCidr;
    return (type, rule.ipCidrs.join(','));
  }
  if (rule.sourceIpCidrs.isNotEmpty) {
    return (DynamicRuleType.srcIpCidr, rule.sourceIpCidrs.join(','));
  }
  if (rule.ports.isNotEmpty || rule.portRanges.isNotEmpty) {
    return (
      DynamicRuleType.dstPort,
      [
        ...rule.ports.map((port) => '$port'),
        ...rule.portRanges.map((range) => range.replaceFirst(':', '-')),
      ].join(','),
    );
  }
  if (rule.sourcePorts.isNotEmpty || rule.sourcePortRanges.isNotEmpty) {
    return (
      DynamicRuleType.srcPort,
      [
        ...rule.sourcePorts.map((port) => '$port'),
        ...rule.sourcePortRanges.map((range) => range.replaceFirst(':', '-')),
      ].join(','),
    );
  }
  if (rule.processName != null) {
    return (DynamicRuleType.processName, rule.processName!);
  }
  if (rule.processPath != null) {
    return (DynamicRuleType.processPath, rule.processPath!);
  }
  if (rule.packageName != null) {
    return (DynamicRuleType.packageName, rule.packageName!);
  }
  if (rule.protocols.isNotEmpty) {
    return (DynamicRuleType.protocol, rule.protocols.join(','));
  }
  if (rule.networks.isNotEmpty) {
    return (DynamicRuleType.network, rule.networks.join(','));
  }
  if (rule.ruleSets.isNotEmpty) {
    return (DynamicRuleType.ruleSet, rule.ruleSets.join(','));
  }
  return null;
}

String _policyLabel(RouteRule rule, String proxyTag) {
  final action = rule.effectiveAction;
  if (action == RouteRuleAction.reject) {
    return rule.rejectMethod == 'drop' ? 'REJECT-DROP' : 'REJECT';
  }
  if (action != RouteRuleAction.route) return action.id.toUpperCase();
  final outbound = rule.outbound;
  if (outbound == null || outbound.isEmpty) return 'PROXY';
  if (outbound == _logicalDirectTag) return 'DIRECT';
  if (outbound == _logicalProxyTag || outbound == proxyTag) return 'PROXY';
  return outbound;
}

/// 本地 canonical JSON（键排序、紧凑编码）。
///
/// 与 `config_policy.canonicalJson` 行为一致，但这里不能 import 它：
/// config_policy 依赖 AppSettings → Flutter，会破坏本文件的纯 Dart 约束。
String _canonicalJson(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((key) => key.toString()).toList()..sort();
    final joined = keys
        .map((key) => '"$key":${_canonicalJson(value[key])}')
        .join(',');
    return '{$joined}';
  }
  if (value is List) {
    return '[${value.map(_canonicalJson).join(',')}]';
  }
  if (value is String) {
    return '"${value.replaceAll('\\', '\\\\').replaceAll('"', '\\"')}"';
  }
  return '$value';
}
