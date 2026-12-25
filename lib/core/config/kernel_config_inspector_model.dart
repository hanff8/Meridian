/// 结构化 sing-box 配置草稿模型与 RFC 7396 最小 Merge Patch 引擎。
///
/// 供卡片式 Kernel Config Inspector 使用：在保留未知/扩展字段与原文可逆性的
/// 前提下，提供深拷贝、最小差异补丁、区块元数据、规则摘要、出站分类与
/// 常用分区 CRUD。纯 Dart，不依赖 Flutter UI。
library;

import 'package:collection/collection.dart';

import 'config_document.dart';

const _deepEquals = DeepCollectionEquality();
const _defaultFakeIpInet4 = '198.18.0.0/15';
const _defaultFakeIpInet6 = 'fc00::/18';
const _defaultFakeIpTag = 'dns-fakeip';

/// 顶层配置区块分类（枚举顺序即推荐展示顺序）。
enum KernelConfigSectionKind {
  log('log', '日志'),
  inbounds('inbounds', '入站监听'),
  dns('dns', 'DNS 解析'),
  outbounds('outbounds', '出站与策略组'),
  route('route', '路由与规则'),
  experimental('experimental', '控制面与缓存'),
  ntp('ntp', 'NTP 校时'),
  endpoints('endpoints', 'Endpoints'),
  other('other', '其他字段');

  const KernelConfigSectionKind(this.key, this.title);

  final String key;
  final String title;
}

/// 归类顶层 JSON 键到对应的 [KernelConfigSectionKind]。
KernelConfigSectionKind classifyTopLevelSection(String key) {
  return switch (key) {
    'log' => KernelConfigSectionKind.log,
    'inbounds' => KernelConfigSectionKind.inbounds,
    'dns' => KernelConfigSectionKind.dns,
    'outbounds' => KernelConfigSectionKind.outbounds,
    'route' => KernelConfigSectionKind.route,
    'experimental' => KernelConfigSectionKind.experimental,
    'ntp' => KernelConfigSectionKind.ntp,
    'endpoints' => KernelConfigSectionKind.endpoints,
    _ => KernelConfigSectionKind.other,
  };
}

/// 按规范顺序返回 [config] 中实际存在的顶层键：
/// `log`, `inbounds`, `dns`, `outbounds`, `route`, `experimental`, `ntp`,
/// `endpoints`，其余未知键按字母序排列。
List<String> orderedTopLevelSectionKeys(Map<String, dynamic> config) {
  const canonical = [
    'log',
    'inbounds',
    'dns',
    'outbounds',
    'route',
    'experimental',
    'ntp',
    'endpoints',
  ];
  final result = <String>[
    for (final key in canonical)
      if (config.containsKey(key)) key,
  ];
  final known = canonical.toSet();
  final extras = config.keys.where((key) => !known.contains(key)).toList()
    ..sort();
  result.addAll(extras);
  return result;
}

/// 递归深拷贝任意 JSON 值（Map / List / 标量）。
dynamic deepCopyJsonValue(dynamic value) {
  if (value is Map) {
    return <String, dynamic>{
      for (final entry in value.entries)
        '${entry.key}': deepCopyJsonValue(entry.value),
    };
  }
  if (value is List) {
    return <dynamic>[for (final item in value) deepCopyJsonValue(item)];
  }
  return value;
}

/// 递归深拷贝 JSON 对象。
Map<String, dynamic> deepCopyJsonMap(Map<String, dynamic> source) {
  return <String, dynamic>{
    for (final entry in source.entries)
      entry.key: deepCopyJsonValue(entry.value),
  };
}

/// 计算从 [base] 到 [target] 的 RFC 7396 最小 Merge Patch。
///
/// - 嵌套对象递归比较，省略空嵌套差异对象；
/// - 已删除键输出 `null`；
/// - 深度相等键省略；
/// - 数组仅在非深度相等时按原顺序整体替换。
///
/// 不变量：对于不含显式 `null` 属性值的 JSON 对象，
/// `ConfigDocument.parse(jsonEncode(base)).overlay(computeJsonMergePatch(base, target)).root`
/// 与 `target` 深度相等。
Map<String, dynamic> computeJsonMergePatch(
  Map<String, dynamic> base,
  Map<String, dynamic> target,
) {
  final patch = <String, dynamic>{};

  for (final key in base.keys) {
    if (!target.containsKey(key)) {
      patch[key] = null;
    }
  }

  for (final entry in target.entries) {
    final key = entry.key;
    final targetValue = entry.value;

    if (!base.containsKey(key)) {
      if (targetValue == null) continue;
      patch[key] = targetValue is Map
          ? _stripNullMapEntries(targetValue)
          : deepCopyJsonValue(targetValue);
      continue;
    }

    final baseValue = base[key];
    if (_deepEquals.equals(baseValue, targetValue)) {
      continue;
    }

    if (baseValue is Map && targetValue is Map) {
      final nested = computeJsonMergePatch(
        _asStringMap(baseValue),
        _asStringMap(targetValue),
      );
      if (nested.isNotEmpty) {
        patch[key] = nested;
      }
    } else if (targetValue == null) {
      patch[key] = null;
    } else if (targetValue is Map) {
      patch[key] = _stripNullMapEntries(targetValue);
    } else {
      patch[key] = deepCopyJsonValue(targetValue);
    }
  }

  return patch;
}

/// 为单条 DNS 或路由规则生成简洁可读的单行摘要。
String summarizeSingBoxRule(Map<String, dynamic> rule, {required bool isDns}) {
  final parts = <String>[];

  if (rule['invert'] == true) {
    parts.add('取反');
  }

  if (rule['type'] == 'logical') {
    final mode = _nonEmptyString(rule['mode']) ?? 'and';
    final count = rule['rules'] is List ? (rule['rules'] as List).length : 0;
    parts.add('logical($mode, $count)');
  }

  const orderedValueFields = [
    'clash_mode',
    'rule_set',
    'domain',
    'domain_suffix',
    'domain_keyword',
    'domain_regex',
    'query_type',
    'protocol',
    'network',
    'ip_version',
    'inbound',
    'port',
    'source_port',
    'port_range',
    'source_port_range',
    'ip_cidr',
    'source_ip_cidr',
    'process_name',
    'process_path',
    'process_path_regex',
    'package_name',
    'auth_user',
    'network_type',
    'wifi_ssid',
    'wifi_bssid',
  ];

  const boolFlags = [
    'ip_is_private',
    'source_ip_is_private',
    'ip_accept_any',
    'network_is_expensive',
    'network_is_constrained',
    'rule_set_ip_cidr_match_source',
  ];

  final conditions = <String>[];
  for (final key in orderedValueFields) {
    final formatted = _formatRuleCondition(key, rule[key]);
    if (formatted != null) conditions.add(formatted);
  }
  for (final flag in boolFlags) {
    if (rule[flag] == true) conditions.add(flag);
  }

  if (conditions.length > 3) {
    parts.addAll(conditions.take(3));
    parts.add('+${conditions.length - 3}');
  } else {
    parts.addAll(conditions);
  }

  final conditionText = parts.join(' · ');
  final action = _nonEmptyString(rule['action']);

  if (isDns) {
    final target = _formatTarget(rule['server']);
    if (target != null) {
      final dest = (action == null || action == 'route')
          ? target
          : '$action: $target';
      return conditionText.isEmpty ? dest : '$conditionText → $dest';
    }
    if (action != null) {
      final detail = action == 'reject'
          ? _formatRejectAction(action, rule['method'])
          : action;
      return conditionText.isEmpty
          ? 'action: $detail'
          : '$conditionText → $detail';
    }
    if (rule['disable_cache'] == true) {
      return conditionText.isEmpty
          ? 'disable_cache'
          : '$conditionText · disable_cache';
    }
    return conditionText.isEmpty ? '任意匹配' : conditionText;
  }

  final outbound = _formatTarget(rule['outbound']);
  if (outbound != null) {
    final dest = (action == null || action == 'route')
        ? outbound
        : '$action: $outbound';
    return conditionText.isEmpty ? dest : '$conditionText → $dest';
  }
  if (action != null) {
    final detail = switch (action) {
      'resolve' => switch (_nonEmptyString(rule['server'])) {
        final server? => 'resolve: $server',
        null => 'resolve',
      },
      'reject' => _formatRejectAction(action, rule['method']),
      _ => action,
    };
    return conditionText.isEmpty
        ? 'action: $detail'
        : '$conditionText → $detail';
  }
  return conditionText.isEmpty ? '任意匹配' : conditionText;
}

/// 将 `outbounds` 按类型分组并保留各自原始数组下标。
///
/// - `selector` / `urltest` -> `groups`
/// - `direct` / `block` / `dns` -> `bases`
/// - 其余类型 -> `nodes`
({
  List<({int index, Map<String, dynamic> item})> groups,
  List<({int index, Map<String, dynamic> item})> bases,
  List<({int index, Map<String, dynamic> item})> nodes,
})
partitionOutbounds(List<dynamic>? rawOutbounds) {
  final groups = <({int index, Map<String, dynamic> item})>[];
  final bases = <({int index, Map<String, dynamic> item})>[];
  final nodes = <({int index, Map<String, dynamic> item})>[];

  if (rawOutbounds == null) {
    return (groups: groups, bases: bases, nodes: nodes);
  }

  for (var i = 0; i < rawOutbounds.length; i++) {
    final entry = rawOutbounds[i];
    if (entry is! Map) continue;
    final map = _asStringMap(entry);
    final type = map['type'];
    final record = (index: i, item: map);
    if (type == 'selector' || type == 'urltest') {
      groups.add(record);
    } else if (type == 'direct' || type == 'block' || type == 'dns') {
      bases.add(record);
    } else {
      nodes.add(record);
    }
  }

  return (groups: groups, bases: bases, nodes: nodes);
}

/// 可编辑的 sing-box 配置草稿，支持基线对比、补丁生成与分区 CRUD。
///
/// 所有写操作仅修改内部深拷贝，保留未知/扩展字段；当删除最后一个条目或
/// 最后一个字段导致子列表/子对象为空时，会一并移除该空键以保持输出整洁。
class KernelConfigDraft {
  KernelConfigDraft({
    required Map<String, dynamic> configMap,
    Map<String, dynamic>? baselineMap,
  }) : _configMap = deepCopyJsonMap(configMap),
       _initialMap = deepCopyJsonMap(configMap),
       _baselineMap = baselineMap == null ? null : deepCopyJsonMap(baselineMap);

  Map<String, dynamic> _configMap;
  final Map<String, dynamic> _initialMap;
  final Map<String, dynamic>? _baselineMap;

  /// 当前草稿的安全深拷贝。
  Map<String, dynamic> get configMap => deepCopyJsonMap(_configMap);

  /// 基线配置的安全深拷贝（若提供）。
  Map<String, dynamic>? get baselineMap =>
      _baselineMap == null ? null : deepCopyJsonMap(_baselineMap);

  /// 格式化 JSON 字符串。
  String get formattedJson => ConfigDocument.encoder.convert(_configMap);

  /// 相对构造初始状态是否已修改。
  bool get isDirty => !_deepEquals.equals(_initialMap, _configMap);

  /// 相对基线是否存在非空 Merge Patch 覆盖。
  bool get hasOverrides => computeOverridesPatch().isNotEmpty;

  /// 可用出站与 endpoint 标签（按声明顺序去重）。
  List<String> get outboundTags {
    final seen = <String>{};
    final result = <String>[];
    for (final key in const ['outbounds', 'endpoints']) {
      final list = _configMap[key];
      if (list is! List) continue;
      for (final item in list) {
        if (item is! Map) continue;
        final tag = _nonEmptyString(item['tag']);
        if (tag != null && seen.add(tag)) result.add(tag);
      }
    }
    return result;
  }

  /// 可用 DNS 服务器标签（按声明顺序去重）。
  List<String> get dnsServerTags =>
      _collectTags(_nestedValue('dns', 'servers'));

  /// 可用规则集标签（按声明顺序去重）。
  List<String> get ruleSetTags =>
      _collectTags(_nestedValue('route', 'rule_set'));

  /// 校验当前草稿结构与引用完整性。
  List<String> validate() => ConfigDocument.parse(formattedJson).issues();

  /// 计算相对 [baselineMap] 的 RFC 7396 最小覆盖补丁。
  Map<String, dynamic> computeOverridesPatch() {
    final baseline = _baselineMap;
    if (baseline == null) return const <String, dynamic>{};
    return computeJsonMergePatch(baseline, _configMap);
  }

  /// 返回从初始快照到当前草稿的路径级变更摘要。
  List<String> diffSummaryFromInitial() {
    return ConfigDocument.parse(
      ConfigDocument.encoder.convert(_initialMap),
    ).changesTo(_configMap);
  }

  /// 返回从基线到当前草稿的路径级变更摘要。
  List<String> diffSummaryFromBaseline() {
    final baseline = _baselineMap;
    if (baseline == null) return const <String>[];
    return ConfigDocument.parse(
      ConfigDocument.encoder.convert(baseline),
    ).changesTo(_configMap);
  }

  /// 将草稿重置为 [baselineMap]（未提供基线时为空操作）。
  void resetToBaseline() {
    final baseline = _baselineMap;
    if (baseline == null) return;
    _configMap = deepCopyJsonMap(baseline);
  }

  /// 使用原始 JSON 字符串整体替换当前草稿；非法 JSON 或非对象根节点时
  /// 抛出 [FormatException]，且保持原草稿不变。
  void replaceFromJson(String rawJson) {
    final doc = ConfigDocument.parse(rawJson);
    _configMap = deepCopyJsonMap(doc.root);
  }

  // ---------------------------------------------------------------------------
  // Log
  // ---------------------------------------------------------------------------

  void updateLog({
    String? level,
    bool? timestamp,
    bool? disabled,
    String? output,
  }) {
    final log = _mutableMap(_configMap, 'log');
    _setOptionalString(log, 'level', level);
    _setOptionalBool(log, 'timestamp', timestamp);
    _setOptionalBool(log, 'disabled', disabled);
    _setOptionalString(log, 'output', output);
    _cleanupEmptyMap(_configMap, 'log', log);
  }

  // ---------------------------------------------------------------------------
  // Inbounds
  // ---------------------------------------------------------------------------

  void upsertInbound(int? index, Map<String, dynamic> inbound) {
    _upsertTopLevelListItem('inbounds', index, inbound);
  }

  void removeInbound(int index) {
    _removeTopLevelListItem('inbounds', index);
  }

  // ---------------------------------------------------------------------------
  // DNS
  // ---------------------------------------------------------------------------

  /// 更新 DNS 全局设置，兼容旧版 `dns.fakeip` 对象与 sing-box v1.14
  /// `type: 'fakeip'` 服务器条目，不破坏既有非 fakeip 服务器。
  void updateDnsSettings({
    String? finalServer,
    String? strategy,
    bool? independentCache,
    bool? disableCache,
    bool? disableExpire,
    bool? reverseMapping,
    bool? fakeIpEnabled,
    String? fakeIpInet4,
    String? fakeIpInet6,
  }) {
    final dns = _mutableMap(_configMap, 'dns');
    _setOptionalString(dns, 'final', finalServer);
    _setOptionalString(dns, 'strategy', strategy);
    _setOptionalBool(dns, 'independent_cache', independentCache);
    _setOptionalBool(dns, 'disable_cache', disableCache);
    _setOptionalBool(dns, 'disable_expire', disableExpire);
    _setOptionalBool(dns, 'reverse_mapping', reverseMapping);

    if (fakeIpEnabled != null || fakeIpInet4 != null || fakeIpInet6 != null) {
      _updateFakeIpSettings(
        dns,
        fakeIpEnabled: fakeIpEnabled,
        fakeIpInet4: fakeIpInet4,
        fakeIpInet6: fakeIpInet6,
      );
    }

    _cleanupEmptyMap(_configMap, 'dns', dns);
  }

  void upsertDnsServer(int? index, Map<String, dynamic> server) {
    _upsertNestedListItem('dns', 'servers', index, server);
  }

  void removeDnsServer(int index) {
    _removeNestedListItem('dns', 'servers', index);
  }

  void upsertDnsRule(int? index, Map<String, dynamic> rule) {
    _upsertNestedListItem('dns', 'rules', index, rule);
  }

  void removeDnsRule(int index) {
    _removeNestedListItem('dns', 'rules', index);
  }

  /// 按移除后目标下标 [newIndex]（与 `route_editor.dart` 一致）重排 DNS 规则。
  void reorderDnsRule(int oldIndex, int newIndex) {
    _reorderNestedListItem('dns', 'rules', oldIndex, newIndex);
  }

  // ---------------------------------------------------------------------------
  // Outbounds
  // ---------------------------------------------------------------------------

  void upsertOutbound(int? index, Map<String, dynamic> outbound) {
    _upsertTopLevelListItem('outbounds', index, outbound);
  }

  void removeOutbound(int index) {
    _removeTopLevelListItem('outbounds', index);
  }

  // ---------------------------------------------------------------------------
  // Route & Rule Set
  // ---------------------------------------------------------------------------

  void updateRouteSettings({
    String? finalOutbound,
    bool? autoDetectInterface,
    String? defaultDomainResolver,
    bool? findProcess,
    bool? overrideAndroidVpn,
    String? defaultInterface,
    int? defaultMark,
  }) {
    final route = _mutableMap(_configMap, 'route');
    _setOptionalString(route, 'final', finalOutbound);
    _setOptionalBool(route, 'auto_detect_interface', autoDetectInterface);
    _setOptionalResolver(
      route,
      'default_domain_resolver',
      defaultDomainResolver,
    );
    _setOptionalBool(route, 'find_process', findProcess);
    _setOptionalBool(route, 'override_android_vpn', overrideAndroidVpn);
    _setOptionalString(route, 'default_interface', defaultInterface);
    _setOptionalPositiveInt(route, 'default_mark', defaultMark);
    _cleanupEmptyMap(_configMap, 'route', route);
  }

  void upsertRuleSet(int? index, Map<String, dynamic> ruleSet) {
    _upsertNestedListItem('route', 'rule_set', index, ruleSet);
  }

  void removeRuleSet(int index) {
    _removeNestedListItem('route', 'rule_set', index);
  }

  void upsertRouteRule(int? index, Map<String, dynamic> rule) {
    _upsertNestedListItem('route', 'rules', index, rule);
  }

  void removeRouteRule(int index) {
    _removeNestedListItem('route', 'rules', index);
  }

  /// 按移除后目标下标 [newIndex]（与 `route_editor.dart` 一致）重排路由规则。
  void reorderRouteRule(int oldIndex, int newIndex) {
    _reorderNestedListItem('route', 'rules', oldIndex, newIndex);
  }

  // ---------------------------------------------------------------------------
  // Experimental
  // ---------------------------------------------------------------------------

  void updateExperimental({
    String? clashApiListen,
    String? clashApiSecret,
    String? clashApiDefaultMode,
    String? clashApiExternalUi,
    bool? cacheEnabled,
    String? cachePath,
    bool? cacheStoreFakeIp,
    bool? cacheStoreRdrc,
  }) {
    final experimental = _mutableMap(_configMap, 'experimental');

    if (clashApiListen != null ||
        clashApiSecret != null ||
        clashApiDefaultMode != null ||
        clashApiExternalUi != null) {
      final clashApi = _mutableMap(experimental, 'clash_api');
      _setOptionalString(clashApi, 'external_controller', clashApiListen);
      _setOptionalString(clashApi, 'secret', clashApiSecret);
      _setOptionalString(clashApi, 'default_mode', clashApiDefaultMode);
      _setOptionalString(clashApi, 'external_ui', clashApiExternalUi);
      _cleanupEmptyMap(experimental, 'clash_api', clashApi);
    }

    if (cacheEnabled != null ||
        cachePath != null ||
        cacheStoreFakeIp != null ||
        cacheStoreRdrc != null) {
      final cacheFile = _mutableMap(experimental, 'cache_file');
      _setOptionalBool(cacheFile, 'enabled', cacheEnabled);
      _setOptionalString(cacheFile, 'path', cachePath);
      _setOptionalBool(cacheFile, 'store_fakeip', cacheStoreFakeIp);
      _setOptionalBool(cacheFile, 'store_rdrc', cacheStoreRdrc);
      _cleanupEmptyMap(experimental, 'cache_file', cacheFile);
    }

    _cleanupEmptyMap(_configMap, 'experimental', experimental);
  }

  // ---------------------------------------------------------------------------
  // NTP
  // ---------------------------------------------------------------------------

  void updateNtp({
    bool? enabled,
    String? server,
    int? serverPort,
    String? interval,
    String? detour,
    String? domainResolver,
  }) {
    final ntp = _mutableMap(_configMap, 'ntp');
    _setOptionalBool(ntp, 'enabled', enabled);
    _setOptionalString(ntp, 'server', server);
    _setOptionalPositiveInt(ntp, 'server_port', serverPort);
    _setOptionalString(ntp, 'interval', interval);
    _setOptionalString(ntp, 'detour', detour);
    _setOptionalResolver(ntp, 'domain_resolver', domainResolver);
    _cleanupEmptyMap(_configMap, 'ntp', ntp);
  }

  // ---------------------------------------------------------------------------
  // Generic Top-Level Section Access
  // ---------------------------------------------------------------------------

  void setTopLevelSection(String key, dynamic value) {
    if (value == null) {
      _configMap.remove(key);
    } else {
      _configMap[key] = deepCopyJsonValue(value);
    }
  }

  void removeTopLevelSection(String key) {
    _configMap.remove(key);
  }

  // ---------------------------------------------------------------------------
  // Internal Helpers
  // ---------------------------------------------------------------------------

  dynamic _nestedValue(String section, String key) {
    final sec = _configMap[section];
    return sec is Map ? sec[key] : null;
  }

  void _updateFakeIpSettings(
    Map<String, dynamic> dns, {
    bool? fakeIpEnabled,
    String? fakeIpInet4,
    String? fakeIpInet6,
  }) {
    final serversRaw = dns['servers'];
    final servers = serversRaw is List
        ? List<dynamic>.from(serversRaw)
        : <dynamic>[];
    final fakeIpServerIndex = servers.indexWhere(
      (item) => item is Map && item['type'] == 'fakeip',
    );
    final hasLegacyFakeIp = dns['fakeip'] is Map;

    if (fakeIpServerIndex >= 0) {
      if (fakeIpEnabled == false) {
        servers.removeAt(fakeIpServerIndex);
        if (servers.isEmpty) {
          dns.remove('servers');
        } else {
          dns['servers'] = servers;
        }
        return;
      }
      final entry = _asStringMap(servers[fakeIpServerIndex]);
      _setOptionalString(entry, 'inet4_range', fakeIpInet4);
      _setOptionalString(entry, 'inet6_range', fakeIpInet6);
      servers[fakeIpServerIndex] = entry;
      dns['servers'] = servers;
      return;
    }

    if (hasLegacyFakeIp) {
      final legacy = _mutableMap(dns, 'fakeip');
      _setOptionalBool(legacy, 'enabled', fakeIpEnabled);
      _setOptionalString(legacy, 'inet4_range', fakeIpInet4);
      _setOptionalString(legacy, 'inet6_range', fakeIpInet6);
      _cleanupEmptyMap(dns, 'fakeip', legacy);
      return;
    }

    // 既无旧版 `dns.fakeip` 也无 v1.14 `type: 'fakeip'` 服务器。
    final wantsCreate =
        fakeIpEnabled == true ||
        (fakeIpInet4 != null && fakeIpInet4.trim().isNotEmpty) ||
        (fakeIpInet6 != null && fakeIpInet6.trim().isNotEmpty);
    if (!wantsCreate || fakeIpEnabled == false) return;

    final existingTags = _collectTags(servers).toSet();
    final tag = _pickUniqueTag(_defaultFakeIpTag, existingTags);
    final inet4 = fakeIpInet4?.trim();
    final inet6 = fakeIpInet6?.trim();
    final entry = <String, dynamic>{
      'type': 'fakeip',
      'tag': tag,
      'inet4_range': (inet4 == null || inet4.isEmpty)
          ? _defaultFakeIpInet4
          : inet4,
      if (inet6 != null && inet6.isNotEmpty)
        'inet6_range': inet6
      else if (fakeIpInet6 == null)
        'inet6_range': _defaultFakeIpInet6,
    };
    servers.add(entry);
    dns['servers'] = servers;
  }

  void _upsertTopLevelListItem(
    String key,
    int? index,
    Map<String, dynamic> item,
  ) {
    final list = _mutableList(_configMap, key);
    final copy = deepCopyJsonMap(item);
    if (index == null) {
      list.add(copy);
    } else {
      RangeError.checkValidIndex(index, list, 'index');
      list[index] = copy;
    }
    _configMap[key] = list;
  }

  void _removeTopLevelListItem(String key, int index) {
    final raw = _configMap[key];
    if (raw is! List) {
      throw RangeError.index(index, const <dynamic>[], 'index');
    }
    final list = List<dynamic>.from(raw);
    RangeError.checkValidIndex(index, list, 'index');
    list.removeAt(index);
    if (list.isEmpty) {
      _configMap.remove(key);
    } else {
      _configMap[key] = list;
    }
  }

  void _upsertNestedListItem(
    String sectionKey,
    String listKey,
    int? index,
    Map<String, dynamic> item,
  ) {
    final section = _mutableMap(_configMap, sectionKey);
    final list = _mutableList(section, listKey);
    final copy = deepCopyJsonMap(item);
    if (index == null) {
      list.add(copy);
    } else {
      RangeError.checkValidIndex(index, list, 'index');
      list[index] = copy;
    }
    section[listKey] = list;
    _configMap[sectionKey] = section;
  }

  void _removeNestedListItem(String sectionKey, String listKey, int index) {
    final secRaw = _configMap[sectionKey];
    if (secRaw is! Map) {
      throw RangeError.index(index, const <dynamic>[], 'index');
    }
    final section = _asStringMap(secRaw);
    final listRaw = section[listKey];
    if (listRaw is! List) {
      throw RangeError.index(index, const <dynamic>[], 'index');
    }
    final list = List<dynamic>.from(listRaw);
    RangeError.checkValidIndex(index, list, 'index');
    list.removeAt(index);
    if (list.isEmpty) {
      section.remove(listKey);
    } else {
      section[listKey] = list;
    }
    _cleanupEmptyMap(_configMap, sectionKey, section);
  }

  void _reorderNestedListItem(
    String sectionKey,
    String listKey,
    int oldIndex,
    int newIndex,
  ) {
    final secRaw = _configMap[sectionKey];
    if (secRaw is! Map) {
      throw RangeError.index(oldIndex, const <dynamic>[], 'oldIndex');
    }
    final section = _asStringMap(secRaw);
    final listRaw = section[listKey];
    if (listRaw is! List) {
      throw RangeError.index(oldIndex, const <dynamic>[], 'oldIndex');
    }
    final list = List<dynamic>.from(listRaw);
    RangeError.checkValidIndex(oldIndex, list, 'oldIndex');
    final target = newIndex.clamp(0, list.length - 1);
    if (target == oldIndex) return;
    list.insert(target, list.removeAt(oldIndex));
    section[listKey] = list;
    _configMap[sectionKey] = section;
  }
}

Map<String, dynamic> _asStringMap(Map<dynamic, dynamic> raw) {
  return <String, dynamic>{
    for (final entry in raw.entries)
      '${entry.key}': deepCopyJsonValue(entry.value),
  };
}

Map<String, dynamic> _stripNullMapEntries(Map<dynamic, dynamic> raw) {
  final result = <String, dynamic>{};
  for (final entry in raw.entries) {
    final value = entry.value;
    if (value == null) continue;
    result['${entry.key}'] = value is Map
        ? _stripNullMapEntries(value)
        : deepCopyJsonValue(value);
  }
  return result;
}

Map<String, dynamic> _mutableMap(Map<String, dynamic> parent, String key) {
  final existing = parent[key];
  final map = existing is Map
      ? _asStringMap(existing)
      : <String, dynamic>{};
  parent[key] = map;
  return map;
}

List<dynamic> _mutableList(Map<String, dynamic> parent, String key) {
  final existing = parent[key];
  if (existing is List) {
    return List<dynamic>.from(existing);
  }
  return <dynamic>[];
}

void _cleanupEmptyMap(
  Map<String, dynamic> parent,
  String key,
  Map<String, dynamic> map,
) {
  if (map.isEmpty) {
    parent.remove(key);
  } else {
    parent[key] = map;
  }
}

void _setOptionalString(
  Map<String, dynamic> map,
  String key,
  String? value,
) {
  if (value == null) return;
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    map.remove(key);
  } else {
    map[key] = trimmed;
  }
}

void _setOptionalBool(Map<String, dynamic> map, String key, bool? value) {
  if (value == null) return;
  map[key] = value;
}

void _setOptionalPositiveInt(
  Map<String, dynamic> map,
  String key,
  int? value,
) {
  if (value == null) return;
  if (value <= 0) {
    map.remove(key);
  } else {
    map[key] = value;
  }
}

void _setOptionalResolver(
  Map<String, dynamic> map,
  String key,
  String? value,
) {
  if (value == null) return;
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    map.remove(key);
    return;
  }
  final existing = map[key];
  if (existing is Map) {
    final copy = _asStringMap(existing);
    copy['server'] = trimmed;
    map[key] = copy;
  } else {
    map[key] = trimmed;
  }
}

List<String> _collectTags(dynamic rawList) {
  if (rawList is! List) return const [];
  final seen = <String>{};
  final result = <String>[];
  for (final item in rawList) {
    if (item is! Map) continue;
    final tag = _nonEmptyString(item['tag']);
    if (tag != null && seen.add(tag)) result.add(tag);
  }
  return result;
}

String _pickUniqueTag(String preferred, Set<String> existing) {
  if (!existing.contains(preferred)) return preferred;
  var index = 2;
  while (existing.contains('$preferred-$index')) {
    index++;
  }
  return '$preferred-$index';
}

String? _nonEmptyString(dynamic value) {
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isNotEmpty) return trimmed;
  }
  return null;
}

String? _formatRuleCondition(String key, dynamic value) {
  if (value == null) return null;
  if (value is List) {
    if (value.isEmpty) return null;
    if (value.length == 1) {
      return '$key: ${_truncate('${value.first}')}';
    }
    return '$key(${value.length})';
  }
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    return '$key: ${_truncate(trimmed)}';
  }
  if (value is num || value is bool) {
    return '$key: $value';
  }
  return '$key(...)';
}

String? _formatTarget(dynamic value) {
  if (value is String) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
  if (value is List) {
    final items = value
        .where((item) => item != null && '$item'.trim().isNotEmpty)
        .map((item) => '$item'.trim())
        .toList();
    if (items.isEmpty) return null;
    return items.join(', ');
  }
  return null;
}

String _formatRejectAction(String action, dynamic method) {
  final methodText = _nonEmptyString(method);
  return methodText == null ? action : '$action($methodText)';
}

String _truncate(String text, {int maxLength = 28}) {
  if (text.length <= maxLength) return text;
  return '${text.substring(0, maxLength - 1)}…';
}
