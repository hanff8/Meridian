import '../../../core/models/telemetry_snapshot.dart';

/// 「请求」主视图一级页签：连接 / DNS 查询。
enum RequestsPrimaryTab {
  connections('连接'),
  dns('DNS 查询');

  const RequestsPrimaryTab(this.label);

  final String label;
}

/// 实时连接子页签：当前活动连接或已关闭历史连接。
enum ConnectionViewMode {
  active('活动连接'),
  closed('已关闭连接');

  const ConnectionViewMode(this.label);

  final String label;
}

/// DNS 查询子页签：活动 DNS 或已关闭 DNS。
enum DnsViewMode {
  active('活动 DNS'),
  closed('已关闭 DNS');

  const DnsViewMode(this.label);

  final String label;
}

/// 侧边分组面板维度：按客户端进程或按目标主机名汇总连接数。
enum ConnectionFacetMode {
  client('按客户端'),
  host('按主机名');

  const ConnectionFacetMode(this.label);

  final String label;
}

/// 连接表可排序列。
enum ConnSortColumn {
  time,
  process,
  destination,
  rule,
  chain,
  upload,
  download,
  age,
  network,
}

/// 出站策略语义分类，用于着色、圆点与筛选。
enum ConnectionPolicyKind { proxy, direct, block }

/// 连接列表的展示项：区分活动连接与「已关闭」历史记录。
class ConnView {
  const ConnView(this.item, {this.closed = false});

  final ActiveConnection item;
  final bool closed;
}

/// 归一化解析后的规则展示结构，如 `RULE-SET` + `adg.list`。
class ParsedConnectionRule {
  const ParsedConnectionRule({required this.type, required this.payload});

  final String type;
  final String payload;
}

/// 左侧分组筛选栏中的单一汇总项。
class ConnectionFacetItem {
  const ConnectionFacetItem({
    required this.key,
    required this.label,
    required this.count,
    this.isAll = false,
    this.isUnknown = false,
    this.processPath = '',
  });

  final String key;
  final String label;
  final int count;
  final bool isAll;
  final bool isUnknown;

  /// 该分组内首个非空的进程可执行文件路径（仅「按客户端」维度有意义）。
  final String processPath;
}

/// 空进程 / 空主机在分组筛选栏中的保留键值。
const String kUnknownConnectionFacetKey = '__unknown__';

/// 预计算排序、筛选与渲染键，避免在比较器中产生 O(N log N) 字符串分配。
class ConnSortEntry {
  const ConnSortEntry({
    required this.view,
    required this.host,
    required this.destinationLower,
    required this.processDisplay,
    required this.processKey,
    required this.processLower,
    this.processPath = '',
    required this.ruleType,
    required this.rulePayload,
    required this.ruleLower,
    required this.chainDisplay,
    required this.chainLower,
    required this.methodLabel,
    required this.networkLower,
    required this.policyKind,
    required this.timeFormatted,
    required this.totalTraffic,
    required this.totalSpeed,
  });

  final ConnView view;
  final String host;
  final String destinationLower;
  final String processDisplay;
  final String processKey;
  final String processLower;
  final String processPath;
  final String ruleType;
  final String rulePayload;
  final String ruleLower;
  final String chainDisplay;
  final String chainLower;
  final String methodLabel;
  final String networkLower;
  final ConnectionPolicyKind policyKind;
  final String timeFormatted;
  final int totalTraffic;
  final int totalSpeed;

  factory ConnSortEntry.fromView(ConnView view) {
    final conn = view.item;
    final host = extractConnectionHost(conn.destination);
    final rawProcess = conn.processName.trim();
    final processDisplay = rawProcess.isEmpty ? '—' : rawProcess;
    final processKey = rawProcess;
    final processLower = rawProcess.toLowerCase();

    final parsedRule = parseConnectionRule(conn.rule);
    final ruleLower = conn.rule.toLowerCase();

    final joinedChain = conn.chains.reversed.join(' › ').trim();
    final fallbackChain = ruleLower.contains('proxy') ? 'proxy' : 'direct';
    final chainDisplay = joinedChain.isEmpty ? fallbackChain : joinedChain;
    final chainLower = chainDisplay.toLowerCase();

    final policyKind = classifyConnectionPolicy(chainLower, ruleLower);
    final methodLabel = deriveConnectionMethod(conn);

    return ConnSortEntry(
      view: view,
      host: host,
      destinationLower: conn.destination.toLowerCase(),
      processDisplay: processDisplay,
      processKey: processKey,
      processLower: processLower,
      processPath: conn.processPath.trim(),
      ruleType: parsedRule.type,
      rulePayload: parsedRule.payload,
      ruleLower: ruleLower,
      chainDisplay: chainDisplay,
      chainLower: chainLower,
      methodLabel: methodLabel,
      networkLower: conn.network.trim().toLowerCase(),
      policyKind: policyKind,
      timeFormatted: formatConnectionClock(conn.startTime),
      totalTraffic: conn.uploadBytes + conn.downloadBytes,
      totalSpeed: conn.uploadSpeed + conn.downloadSpeed,
    );
  }
}

final RegExp _camelBoundary1 = RegExp(r'([a-z0-9])([A-Z])');
final RegExp _camelBoundary2 = RegExp(r'([A-Z]+)([A-Z][a-z])');
final RegExp _multiHyphen = RegExp(r'-{2,}');
final RegExp _separatorChars = RegExp(r'[\s_]+');
final RegExp _trimHyphens = RegExp(r'^-+|-+$');
final RegExp _ruleActionSuffix = RegExp(r'\s*=>\s*[^=]+$');
final RegExp _singBoxClausePattern = RegExp(
  r'([A-Za-z0-9_.-]+)\s*=\s*(\[[^\]]*\]|\S+)',
);
final RegExp _arrayItemSplit = RegExp(r'[\s,]+');

const Map<String, String> _ruleTypeAliases = <String, String>{
  'match': 'FINAL',
  'final': 'FINAL',
  'ruleset': 'RULE-SET',
  'rule_set': 'RULE-SET',
  'rule-set': 'RULE-SET',
  'domain': 'DOMAIN',
  'domainsuffix': 'DOMAIN-SUFFIX',
  'domain_suffix': 'DOMAIN-SUFFIX',
  'domain-suffix': 'DOMAIN-SUFFIX',
  'domainkeyword': 'DOMAIN-KEYWORD',
  'domain_keyword': 'DOMAIN-KEYWORD',
  'domain-keyword': 'DOMAIN-KEYWORD',
  'domainregex': 'DOMAIN-REGEX',
  'domain_regex': 'DOMAIN-REGEX',
  'domain-regex': 'DOMAIN-REGEX',
  'geoip': 'GEOIP',
  'geo_ip': 'GEOIP',
  'geo-ip': 'GEOIP',
  'geosite': 'GEOSITE',
  'geo_site': 'GEOSITE',
  'geo-site': 'GEOSITE',
  'ipcidr': 'IP-CIDR',
  'ip_cidr': 'IP-CIDR',
  'ip-cidr': 'IP-CIDR',
  'ipcidr6': 'IP-CIDR6',
  'ip_cidr6': 'IP-CIDR6',
  'ip-cidr6': 'IP-CIDR6',
  'srcipcidr': 'SRC-IP-CIDR',
  'src_ip_cidr': 'SRC-IP-CIDR',
  'source_ip_cidr': 'SRC-IP-CIDR',
  'processname': 'PROCESS-NAME',
  'process_name': 'PROCESS-NAME',
  'process-name': 'PROCESS-NAME',
  'processpath': 'PROCESS-PATH',
  'process_path': 'PROCESS-PATH',
  'process-path': 'PROCESS-PATH',
  'dstport': 'DST-PORT',
  'dest_port': 'DST-PORT',
  'destination_port': 'DST-PORT',
  'srcport': 'SRC-PORT',
  'source_port': 'SRC-PORT',
  'direct': 'DIRECT',
  'reject': 'REJECT',
  'block': 'BLOCK',
};

String _normalizeRuleType(String rawType) {
  final trimmed = rawType.trim();
  if (trimmed.isEmpty) return '—';

  final lower = trimmed.toLowerCase();
  final alias = _ruleTypeAliases[lower];
  if (alias != null) return alias;

  final normalized = trimmed
      .replaceAll(_separatorChars, '-')
      .replaceAllMapped(_camelBoundary2, (m) => '${m[1]}-${m[2]}')
      .replaceAllMapped(_camelBoundary1, (m) => '${m[1]}-${m[2]}')
      .replaceAll(_multiHyphen, '-')
      .replaceAll(_trimHyphens, '')
      .toUpperCase();
  return normalized.isEmpty ? '—' : normalized;
}

/// 解析 Clash API / sing-box 返回的规则字符串，如：
/// - `RuleSet (adg.list)` → `(type: 'RULE-SET', payload: 'adg.list')`
/// - `DomainSuffix (example.com)` → `(type: 'DOMAIN-SUFFIX', payload: 'example.com')`
/// - `rule_set=geosite-cn => route` → `(type: 'RULE-SET', payload: 'geosite-cn')`
/// - `domain_suffix=[a.com b.com c.com] => route` → `(type: 'DOMAIN-SUFFIX', payload: 'a.com 等 3 项')`
/// - `Match` / `Final` / `final => route` → `(type: 'FINAL', payload: '')`
ParsedConnectionRule parseConnectionRule(String raw) {
  final stripped = raw.trim().replaceFirst(_ruleActionSuffix, '').trim();
  if (stripped.isEmpty) {
    return const ParsedConnectionRule(type: '—', payload: '');
  }

  final lowerStripped = stripped.toLowerCase();
  if (lowerStripped == 'final' || lowerStripped == 'match') {
    return const ParsedConnectionRule(type: 'FINAL', payload: '');
  }

  final openIdx = stripped.indexOf('(');
  if (openIdx > 0 && stripped.endsWith(')')) {
    final rawType = stripped.substring(0, openIdx).trim();
    final payload = stripped.substring(openIdx + 1, stripped.length - 1).trim();
    return ParsedConnectionRule(
      type: _normalizeRuleType(rawType),
      payload: payload,
    );
  }

  final clauseMatch = _singBoxClausePattern.firstMatch(stripped);
  if (clauseMatch != null) {
    final rawKey = clauseMatch.group(1) ?? '';
    final rawValue = (clauseMatch.group(2) ?? '').trim();
    final payload = _formatRuleClauseValue(rawValue);
    return ParsedConnectionRule(
      type: _normalizeRuleType(rawKey),
      payload: payload,
    );
  }

  return ParsedConnectionRule(
    type: _normalizeRuleType(stripped),
    payload: '',
  );
}

String _formatRuleClauseValue(String rawValue) {
  if (rawValue.startsWith('[') && rawValue.endsWith(']')) {
    final inner = rawValue.substring(1, rawValue.length - 1).trim();
    if (inner.isEmpty) return '';
    final items = inner
        .split(_arrayItemSplit)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (items.isEmpty) return '';
    if (items.length == 1) return items.first;
    if (items.length == 2) return '${items[0]}, ${items[1]}';
    return '${items.first} 等 ${items.length} 项';
  }
  return rawValue;
}

/// 去掉目标地址末尾端口，并剥离 IPv6 方括号（如 `[::1]:443` → `::1`）。
String extractConnectionHost(String destination) {
  final trimmed = destination.trim();
  if (trimmed.isEmpty) return '';

  if (trimmed.startsWith('[')) {
    final closeIdx = trimmed.indexOf(']');
    if (closeIdx > 1) {
      return trimmed.substring(1, closeIdx);
    }
    return trimmed;
  }

  final firstColon = trimmed.indexOf(':');
  final lastColon = trimmed.lastIndexOf(':');
  // 仅当存在单个冒号时才视为 host:port，避免截断裸 IPv6 地址。
  if (firstColon > 0 && firstColon == lastColon) {
    return trimmed.substring(0, lastColon);
  }
  return trimmed;
}

int? _extractConnectionPort(String destination) {
  final trimmed = destination.trim();
  if (trimmed.isEmpty) return null;

  if (trimmed.startsWith('[')) {
    final closeIdx = trimmed.indexOf(']');
    if (closeIdx != -1 && closeIdx + 2 < trimmed.length && trimmed[closeIdx + 1] == ':') {
      return int.tryParse(trimmed.substring(closeIdx + 2));
    }
    return null;
  }

  final firstColon = trimmed.indexOf(':');
  final lastColon = trimmed.lastIndexOf(':');
  if (firstColon >= 0 && firstColon == lastColon && lastColon + 1 < trimmed.length) {
    return int.tryParse(trimmed.substring(lastColon + 1));
  }
  return null;
}

/// 根据网络协议、端口与入站类型推导紧凑协议标签（`UDP` / `HTTPS` / `TCP` / `HTTP` / `QUIC`）。
String deriveConnectionMethod(ActiveConnection conn) {
  final network = conn.network.trim().toUpperCase();
  final typeLower = conn.type.trim().toLowerCase();
  final port = _extractConnectionPort(conn.destination);

  if (network == 'UDP') {
    if (typeLower.contains('quic')) return 'QUIC';
    return 'UDP';
  }
  if (network == 'TCP') {
    if (port == 443 || typeLower.contains('tls') || typeLower.contains('https')) {
      return 'HTTPS';
    }
    if (port == 80 || port == 8080) {
      return 'HTTP';
    }
    return 'TCP';
  }
  return network.isEmpty ? 'TCP' : network;
}

/// 基于小写链路与规则文本归类出站策略语义。
ConnectionPolicyKind classifyConnectionPolicy(
  String chainLower,
  String ruleLower,
) {
  if (chainLower.contains('reject') ||
      chainLower.contains('block') ||
      chainLower.contains('drop') ||
      ruleLower.contains('reject') ||
      ruleLower.contains('block') ||
      ruleLower.contains('drop')) {
    return ConnectionPolicyKind.block;
  }
  if (chainLower.contains('direct') || ruleLower.contains('direct')) {
    return ConnectionPolicyKind.direct;
  }
  return ConnectionPolicyKind.proxy;
}

/// 格式化连接建立时刻为 `HH:mm:ss`（UTC 时间会自动转本地时间）。
String formatConnectionClock(DateTime start) {
  final local = start.isUtc ? start.toLocal() : start;
  final h = local.hour.toString().padLeft(2, '0');
  final m = local.minute.toString().padLeft(2, '0');
  final s = local.second.toString().padLeft(2, '0');
  return '$h:$m:$s';
}

/// 格式化连接持续时长：小于 1 小时显示 `m:ss`，达到 1 小时显示 `h:mm:ss`。
String formatConnectionAge(DateTime start, {DateTime? now}) {
  final reference = now ?? DateTime.now();
  final rawSeconds = reference.difference(start).inSeconds;
  final totalSeconds = rawSeconds < 0 ? 0 : rawSeconds;

  if (totalSeconds < 3600) {
    final minutes = totalSeconds ~/ 60;
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  final hours = totalSeconds ~/ 3600;
  final minutes = ((totalSeconds % 3600) ~/ 60).toString().padLeft(2, '0');
  final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
  return '$hours:$minutes:$seconds';
}

/// 构建侧边分组筛选列表：首项为全部，其后按连接数降序、名称升序排列，
/// 未知进程/未知主机统一归入末尾。
List<ConnectionFacetItem> buildConnectionFacets(
  List<ConnSortEntry> entries,
  ConnectionFacetMode mode,
) {
  final isClient = mode == ConnectionFacetMode.client;
  final buckets = <String, _FacetAccumulator>{};
  var unknownCount = 0;

  for (final entry in entries) {
    final rawValue = isClient ? entry.processKey : entry.host.trim();
    if (rawValue.isEmpty) {
      unknownCount++;
      continue;
    }
    final key = isClient ? rawValue : rawValue.toLowerCase();
    final acc = buckets[key];
    if (acc == null) {
      buckets[key] = _FacetAccumulator(
        key: key,
        label: isClient ? entry.processDisplay : rawValue,
        count: 1,
        processPath: isClient ? entry.processPath : '',
      );
    } else {
      acc.count++;
      if (isClient && acc.processPath.isEmpty && entry.processPath.isNotEmpty) {
        acc.processPath = entry.processPath;
      }
    }
  }

  final sorted = buckets.values.toList(growable: false)
    ..sort((a, b) {
      final byCount = b.count.compareTo(a.count);
      if (byCount != 0) return byCount;
      return a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });

  return <ConnectionFacetItem>[
    ConnectionFacetItem(
      key: '',
      label: isClient ? '所有客户端' : '所有主机',
      count: entries.length,
      isAll: true,
    ),
    for (final item in sorted)
      ConnectionFacetItem(
        key: item.key,
        label: item.label,
        count: item.count,
        processPath: item.processPath,
      ),
    if (unknownCount > 0)
      ConnectionFacetItem(
        key: kUnknownConnectionFacetKey,
        label: isClient ? '未知进程' : '未知主机',
        count: unknownCount,
        isUnknown: true,
      ),
  ];
}

class _FacetAccumulator {
  _FacetAccumulator({
    required this.key,
    required this.label,
    required this.count,
    this.processPath = '',
  });

  final String key;
  final String label;
  int count;
  String processPath;
}
