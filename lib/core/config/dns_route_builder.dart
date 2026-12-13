// DNS / Route structured rule models, default rule sets, and the builders
// that turn those structured models into sing-box v1.14 `dns.rules` and
// `route.rules` map entries.
//
// Contract (see .team/CONTRACT.md):
//   - DnsRule / RouteRule models with fixed field names and toJson/fromJson.
//   - DnsRouteDefaults.dnsRules() / DnsRouteDefaults.routeRules() are the single
//     source of defaults (UI "restore defaults" calls these too).
//   - buildDnsRules() / buildRouteRules() produce合法 sing-box rules.
//
// 动作一律使用 sing-box 官方英文枚举（`route` / `route-options` / `reject` /
// `hijack-dns` / `sniff` / `resolve` / `bypass`），界面直接展示英文 id，
// 不翻译成中文，避免用户对着 UI 找不到官方文档里的同名动作。
//
// Pure Dart, no third-party dependencies.

/// Action of a DNS rule. Maps 1:1 to a sing-box DNS rule `action`.
///
/// 旧版本用 `route_server`（隐式 `server`）与 `direct` 表示「指定服务器」；
/// 它们与 `route` 输出一致（没有附加选项时 `route` 也只写 `server`），
/// 因此 [fromId] 统一回退到 [route]。
enum DnsRuleAction {
  route('route'),
  routeOptions('route-options'),
  reject('reject'),
  predefined('predefined'),
  evaluate('evaluate'),
  respond('respond');

  const DnsRuleAction(this.id);

  /// sing-box 官方动作名；界面直接展示它，不做中文翻译。
  final String id;

  /// 与 [id] 相同。保留 label 是为了让旧调用点（卡片摘要等）不需要区分。
  String get label => id;

  static DnsRuleAction fromId(String? id) {
    // 兼容旧数据：`route_server` / `direct` 都等价于 `route`。
    if (id == 'route_server' || id == 'direct') return DnsRuleAction.route;
    return DnsRuleAction.values.firstWhere(
      (item) => item.id == id,
      orElse: () => DnsRuleAction.route,
    );
  }
}

/// 一条结构化 DNS 规则。字段覆盖 sing-box v1.14 `DefaultDNSRule` 的常用
/// 匹配项与 `DNSRuleAction` 的动作参数；未设置的字段不进入配置。
class DnsRule {
  const DnsRule({
    required this.id,
    this.domains = const [],
    this.domainSuffixes = const [],
    this.domainKeywords = const [],
    this.domainRegexes = const [],
    this.geosite = const [],
    this.ruleSets = const [],
    this.queryTypes = const [],
    this.ipVersion,
    this.networks = const [],
    this.protocols = const [],
    this.sourceIpCidrs = const [],
    this.ipCidrs = const [],
    this.sourceIpIsPrivate = false,
    this.ipIsPrivate = false,
    this.ipAcceptAny = false,
    this.sourcePorts = const [],
    this.ports = const [],
    this.sourcePortRanges = const [],
    this.portRanges = const [],
    this.inboundTags = const [],
    this.processName,
    this.processPath,
    this.processPathRegex,
    this.packageName,
    this.authUser,
    this.networkTypes = const [],
    this.networkIsExpensive = false,
    this.networkIsConstrained = false,
    this.wifiSsid,
    this.wifiBssid,
    this.ruleSetIpCidrMatchSource = false,
    this.invert = false,
    this.server = 'dns-remote',
    this.action = DnsRuleAction.route,
    this.enabled = true,
    this.clashMode,
    // route / route-options 动作参数
    this.strategy,
    this.disableCache = false,
    this.disableOptimisticCache = false,
    this.rewriteTtl,
    this.clientSubnet,
    // reject 动作参数
    this.rejectMethod,
    this.rejectNoDrop = false,
    // predefined 动作参数
    this.predefinedRcode,
    this.predefinedAnswers = const [],
  });

  final String id;

  // 域名类匹配
  final List<String> domains;
  final List<String> domainSuffixes;
  final List<String> domainKeywords;
  final List<String> domainRegexes;

  /// 旧字段：曾用 `rule_set` 表达，保留仅为兼容旧 settings.json。
  final List<String> geosite;

  /// 显式的 `rule_set` 引用；只有调用方传入已知 tag 集合时才会输出。
  final List<String> ruleSets;

  // 查询与协议类匹配
  final List<String> queryTypes;
  final String? ipVersion; // '4' / '6'
  final List<String> networks; // tcp / udp
  final List<String> protocols;

  // 来源 / 目标 IP 与端口
  final List<String> sourceIpCidrs;
  final List<String> ipCidrs;
  final bool sourceIpIsPrivate;
  final bool ipIsPrivate;
  final bool ipAcceptAny;
  final List<int> sourcePorts;
  final List<int> ports;
  final List<String> sourcePortRanges;
  final List<String> portRanges;

  // 入站、进程与环境
  final List<String> inboundTags;
  final String? processName;
  final String? processPath;
  final String? processPathRegex;
  final String? packageName;
  final String? authUser;
  final List<String> networkTypes; // wifi / cellular / ethernet / other
  final bool networkIsExpensive;
  final bool networkIsConstrained;
  final String? wifiSsid;
  final String? wifiBssid;

  // 其他
  final bool ruleSetIpCidrMatchSource;
  final bool invert;
  final String? clashMode;

  // 动作
  final String server;
  final DnsRuleAction action;
  final bool enabled;
  final String? strategy;
  final bool disableCache;
  final bool disableOptimisticCache;
  final int? rewriteTtl;
  final String? clientSubnet;
  final String? rejectMethod;
  final bool rejectNoDrop;
  final String? predefinedRcode;
  final List<String> predefinedAnswers;

  DnsRule copyWith({
    String? id,
    List<String>? domains,
    List<String>? domainSuffixes,
    List<String>? domainKeywords,
    List<String>? domainRegexes,
    List<String>? geosite,
    List<String>? ruleSets,
    List<String>? queryTypes,
    Object? ipVersion = _unset,
    List<String>? networks,
    List<String>? protocols,
    List<String>? sourceIpCidrs,
    List<String>? ipCidrs,
    bool? sourceIpIsPrivate,
    bool? ipIsPrivate,
    bool? ipAcceptAny,
    List<int>? sourcePorts,
    List<int>? ports,
    List<String>? sourcePortRanges,
    List<String>? portRanges,
    List<String>? inboundTags,
    Object? processName = _unset,
    Object? processPath = _unset,
    Object? processPathRegex = _unset,
    Object? packageName = _unset,
    Object? authUser = _unset,
    List<String>? networkTypes,
    bool? networkIsExpensive,
    bool? networkIsConstrained,
    Object? wifiSsid = _unset,
    Object? wifiBssid = _unset,
    bool? ruleSetIpCidrMatchSource,
    bool? invert,
    String? server,
    DnsRuleAction? action,
    bool? enabled,
    Object? clashMode = _unset,
    Object? strategy = _unset,
    bool? disableCache,
    bool? disableOptimisticCache,
    Object? rewriteTtl = _unset,
    Object? clientSubnet = _unset,
    Object? rejectMethod = _unset,
    bool? rejectNoDrop,
    Object? predefinedRcode = _unset,
    List<String>? predefinedAnswers,
  }) {
    return DnsRule(
      id: id ?? this.id,
      domains: domains ?? this.domains,
      domainSuffixes: domainSuffixes ?? this.domainSuffixes,
      domainKeywords: domainKeywords ?? this.domainKeywords,
      domainRegexes: domainRegexes ?? this.domainRegexes,
      geosite: geosite ?? this.geosite,
      ruleSets: ruleSets ?? this.ruleSets,
      queryTypes: queryTypes ?? this.queryTypes,
      ipVersion:
          identical(ipVersion, _unset) ? this.ipVersion : ipVersion as String?,
      networks: networks ?? this.networks,
      protocols: protocols ?? this.protocols,
      sourceIpCidrs: sourceIpCidrs ?? this.sourceIpCidrs,
      ipCidrs: ipCidrs ?? this.ipCidrs,
      sourceIpIsPrivate: sourceIpIsPrivate ?? this.sourceIpIsPrivate,
      ipIsPrivate: ipIsPrivate ?? this.ipIsPrivate,
      ipAcceptAny: ipAcceptAny ?? this.ipAcceptAny,
      sourcePorts: sourcePorts ?? this.sourcePorts,
      ports: ports ?? this.ports,
      sourcePortRanges: sourcePortRanges ?? this.sourcePortRanges,
      portRanges: portRanges ?? this.portRanges,
      inboundTags: inboundTags ?? this.inboundTags,
      processName: identical(processName, _unset)
          ? this.processName
          : processName as String?,
      processPath: identical(processPath, _unset)
          ? this.processPath
          : processPath as String?,
      processPathRegex: identical(processPathRegex, _unset)
          ? this.processPathRegex
          : processPathRegex as String?,
      packageName: identical(packageName, _unset)
          ? this.packageName
          : packageName as String?,
      authUser:
          identical(authUser, _unset) ? this.authUser : authUser as String?,
      networkTypes: networkTypes ?? this.networkTypes,
      networkIsExpensive: networkIsExpensive ?? this.networkIsExpensive,
      networkIsConstrained: networkIsConstrained ?? this.networkIsConstrained,
      wifiSsid: identical(wifiSsid, _unset) ? this.wifiSsid : wifiSsid as String?,
      wifiBssid:
          identical(wifiBssid, _unset) ? this.wifiBssid : wifiBssid as String?,
      ruleSetIpCidrMatchSource:
          ruleSetIpCidrMatchSource ?? this.ruleSetIpCidrMatchSource,
      invert: invert ?? this.invert,
      server: server ?? this.server,
      action: action ?? this.action,
      enabled: enabled ?? this.enabled,
      clashMode: identical(clashMode, _unset)
          ? this.clashMode
          : clashMode as String?,
      strategy: identical(strategy, _unset)
          ? this.strategy
          : strategy as String?,
      disableCache: disableCache ?? this.disableCache,
      disableOptimisticCache:
          disableOptimisticCache ?? this.disableOptimisticCache,
      rewriteTtl:
          identical(rewriteTtl, _unset) ? this.rewriteTtl : rewriteTtl as int?,
      clientSubnet: identical(clientSubnet, _unset)
          ? this.clientSubnet
          : clientSubnet as String?,
      rejectMethod: identical(rejectMethod, _unset)
          ? this.rejectMethod
          : rejectMethod as String?,
      rejectNoDrop: rejectNoDrop ?? this.rejectNoDrop,
      predefinedRcode: identical(predefinedRcode, _unset)
          ? this.predefinedRcode
          : predefinedRcode as String?,
      predefinedAnswers: predefinedAnswers ?? this.predefinedAnswers,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'domains': domains,
        'domainSuffixes': domainSuffixes,
        'domainKeywords': domainKeywords,
        'domainRegexes': domainRegexes,
        'geosite': geosite,
        'ruleSets': ruleSets,
        'queryTypes': queryTypes,
        'ipVersion': ipVersion,
        'networks': networks,
        'protocols': protocols,
        'sourceIpCidrs': sourceIpCidrs,
        'ipCidrs': ipCidrs,
        'sourceIpIsPrivate': sourceIpIsPrivate,
        'ipIsPrivate': ipIsPrivate,
        'ipAcceptAny': ipAcceptAny,
        'sourcePorts': sourcePorts,
        'ports': ports,
        'sourcePortRanges': sourcePortRanges,
        'portRanges': portRanges,
        'inboundTags': inboundTags,
        'processName': processName,
        'processPath': processPath,
        'processPathRegex': processPathRegex,
        'packageName': packageName,
        'authUser': authUser,
        'networkTypes': networkTypes,
        'networkIsExpensive': networkIsExpensive,
        'networkIsConstrained': networkIsConstrained,
        'wifiSsid': wifiSsid,
        'wifiBssid': wifiBssid,
        'ruleSetIpCidrMatchSource': ruleSetIpCidrMatchSource,
        'invert': invert,
        'clashMode': clashMode,
        'server': server,
        'action': action.id,
        'enabled': enabled,
        'strategy': strategy,
        'disableCache': disableCache,
        'disableOptimisticCache': disableOptimisticCache,
        'rewriteTtl': rewriteTtl,
        'clientSubnet': clientSubnet,
        'rejectMethod': rejectMethod,
        'rejectNoDrop': rejectNoDrop,
        'predefinedRcode': predefinedRcode,
        'predefinedAnswers': predefinedAnswers,
      };

  factory DnsRule.fromJson(Map<String, dynamic> json) {
    // 旧版 settings.json 可能带有非 sing-box 字段 `name`，这里静默忽略。
    return DnsRule(
      id: (json['id'] as String?) ?? 'dns-rule',
      domains: _stringList(json['domains']),
      domainSuffixes: _stringList(json['domainSuffixes']),
      domainKeywords: _stringList(json['domainKeywords']),
      domainRegexes: _stringList(json['domainRegexes']),
      geosite: _stringList(json['geosite']),
      ruleSets: _stringList(json['ruleSets']),
      queryTypes: _stringList(json['queryTypes']),
      ipVersion: _nonEmptyString(json['ipVersion']),
      networks: _stringList(json['networks']),
      protocols: _stringList(json['protocols']),
      sourceIpCidrs: _stringList(json['sourceIpCidrs']),
      ipCidrs: _stringList(json['ipCidrs']),
      sourceIpIsPrivate: json['sourceIpIsPrivate'] == true,
      ipIsPrivate: json['ipIsPrivate'] == true,
      ipAcceptAny: json['ipAcceptAny'] == true,
      sourcePorts: _intList(json['sourcePorts']),
      ports: _intList(json['ports']),
      sourcePortRanges: _stringList(json['sourcePortRanges']),
      portRanges: _stringList(json['portRanges']),
      inboundTags: _stringList(json['inboundTags']),
      processName: _nonEmptyString(json['processName']),
      processPath: _nonEmptyString(json['processPath']),
      processPathRegex: _nonEmptyString(json['processPathRegex']),
      packageName: _nonEmptyString(json['packageName']),
      authUser: _nonEmptyString(json['authUser']),
      networkTypes: _stringList(json['networkTypes']),
      networkIsExpensive: json['networkIsExpensive'] == true,
      networkIsConstrained: json['networkIsConstrained'] == true,
      wifiSsid: _nonEmptyString(json['wifiSsid']),
      wifiBssid: _nonEmptyString(json['wifiBssid']),
      ruleSetIpCidrMatchSource: json['ruleSetIpCidrMatchSource'] == true,
      invert: json['invert'] == true,
      clashMode: _nonEmptyString(json['clashMode']),
      server: (json['server'] as String?) ?? 'dns-remote',
      action: DnsRuleAction.fromId(json['action'] as String?),
      enabled: (json['enabled'] as bool?) ?? true,
      strategy: _nonEmptyString(json['strategy']),
      disableCache: json['disableCache'] == true,
      disableOptimisticCache: json['disableOptimisticCache'] == true,
      rewriteTtl: _intOrNull(json['rewriteTtl']),
      clientSubnet: _nonEmptyString(json['clientSubnet']),
      rejectMethod: _nonEmptyString(json['rejectMethod']),
      rejectNoDrop: json['rejectNoDrop'] == true,
      predefinedRcode: _nonEmptyString(json['predefinedRcode']),
      predefinedAnswers: _stringList(json['predefinedAnswers']),
    );
  }
}

/// Action of a route rule. 与 sing-box v1.14 `RuleAction` 的 7 个官方动作
/// 一一对应；旧数据里的 `proxy` / `direct` / `block` 在 [RouteRule.fromJson]
/// 中迁移为 `route` + `outbound` 或 `reject`。
enum RouteRuleAction {
  route('route'),
  routeOptions('route-options'),
  bypass('bypass'),
  reject('reject'),
  hijackDns('hijack-dns'),
  sniff('sniff'),
  resolve('resolve');

  const RouteRuleAction(this.id);

  /// sing-box 官方动作名；界面直接展示它，不做中文翻译。
  final String id;

  String get label => id;

  static RouteRuleAction fromId(String? id) {
    // 兼容旧数据：`proxy` / `direct` 是 `route` 的旧写法，`block` 等价于 reject。
    if (id == 'proxy' || id == 'direct') return RouteRuleAction.route;
    if (id == 'block') return RouteRuleAction.reject;
    return RouteRuleAction.values.firstWhere(
      (item) => item.id == id,
      orElse: () => RouteRuleAction.route,
    );
  }
}

/// 一条结构化路由规则。字段覆盖 sing-box v1.14 `DefaultRule` 的常用匹配项
/// 与 `RuleAction` 的 7 种动作参数。
class RouteRule {
  const RouteRule({
    required this.id,
    this.domains = const [],
    this.domainSuffixes = const [],
    this.domainKeywords = const [],
    this.domainRegexes = const [],
    this.geoip = const [],
    this.ipVersion,
    this.ipCidrs = const [],
    this.sourceIpCidrs = const [],
    this.ipIsPrivate = false,
    this.sourceIpIsPrivate = false,
    this.ipAcceptAny = false,
    this.ports = const [],
    this.sourcePorts = const [],
    this.portRanges = const [],
    this.sourcePortRanges = const [],
    this.networks = const [],
    this.protocols = const [],
    this.inboundTags = const [],
    this.client,
    this.authUser,
    this.processName,
    this.processPath,
    this.processPathRegex,
    this.packageName,
    this.networkTypes = const [],
    this.networkIsExpensive = false,
    this.networkIsConstrained = false,
    this.wifiSsid,
    this.wifiBssid,
    this.clashMode,
    this.ruleSets = const [],
    this.ruleSetIpCidrMatchSource = false,
    this.invert = false,
    this.action = RouteRuleAction.route,
    this.outbound,
    this.enabled = true,
    // 旧字段：曾经用布尔开关表达 sniff / hijack-dns。
    this.sniff = false,
    this.hijackDns = false,
    // route / route-options / bypass 动作参数
    this.overrideAddress,
    this.overridePort,
    this.udpDisableDomainUnmapping = false,
    this.udpConnect = false,
    this.udpTimeout,
    this.tlsFragment = false,
    this.tlsRecordFragment = false,
    // reject 动作参数
    this.rejectMethod,
    this.rejectNoDrop = false,
    // sniff 动作参数
    this.sniffers = const [],
    this.sniffTimeout,
    // resolve 动作参数
    this.resolveServer,
    this.resolveStrategy,
    this.resolveDisableCache = false,
    this.resolveRewriteTtl,
    this.resolveClientSubnet,
  });

  final String id;

  // 域名类匹配
  final List<String> domains;
  final List<String> domainSuffixes;
  final List<String> domainKeywords;
  final List<String> domainRegexes;

  /// 旧字段：geoip 在 sing-box 1.12 起被移除，保留仅为兼容旧 settings.json。
  final List<String> geoip;

  // IP / 端口
  final String? ipVersion;
  final List<String> ipCidrs;
  final List<String> sourceIpCidrs;
  final bool ipIsPrivate;
  final bool sourceIpIsPrivate;
  final bool ipAcceptAny;
  final List<int> ports;
  final List<int> sourcePorts;
  final List<String> portRanges;
  final List<String> sourcePortRanges;

  // 网络 / 协议 / 入站
  final List<String> networks;
  final List<String> protocols;
  final List<String> inboundTags;
  final String? client;
  final String? authUser;

  // 进程与环境
  final String? processName;
  final String? processPath;
  final String? processPathRegex;
  final String? packageName;
  final List<String> networkTypes;
  final bool networkIsExpensive;
  final bool networkIsConstrained;
  final String? wifiSsid;
  final String? wifiBssid;
  final String? clashMode;
  final List<String> ruleSets;
  final bool ruleSetIpCidrMatchSource;
  final bool invert;

  // 动作
  final RouteRuleAction action;
  final String? outbound;
  final bool enabled;

  /// 旧字段：`action: sniff` 的布尔写法，仍会被构建器识别。
  final bool sniff;

  /// 旧字段：`protocol: dns` + `action: hijack-dns` 的布尔写法。
  final bool hijackDns;

  final String? overrideAddress;
  final int? overridePort;
  final bool udpDisableDomainUnmapping;
  final bool udpConnect;
  final String? udpTimeout;
  final bool tlsFragment;
  final bool tlsRecordFragment;
  final String? rejectMethod;
  final bool rejectNoDrop;
  final List<String> sniffers;
  final String? sniffTimeout;
  final String? resolveServer;
  final String? resolveStrategy;
  final bool resolveDisableCache;
  final int? resolveRewriteTtl;
  final String? resolveClientSubnet;

  /// 实际参与构建的动作：旧布尔字段在没有显式动作时补位。
  RouteRuleAction get effectiveAction {
    if (action != RouteRuleAction.route) return action;
    if (sniff) return RouteRuleAction.sniff;
    if (hijackDns) return RouteRuleAction.hijackDns;
    return RouteRuleAction.route;
  }

  RouteRule copyWith({
    String? id,
    List<String>? domains,
    List<String>? domainSuffixes,
    List<String>? domainKeywords,
    List<String>? domainRegexes,
    List<String>? geoip,
    Object? ipVersion = _unset,
    List<String>? ipCidrs,
    List<String>? sourceIpCidrs,
    bool? ipIsPrivate,
    bool? sourceIpIsPrivate,
    bool? ipAcceptAny,
    List<int>? ports,
    List<int>? sourcePorts,
    List<String>? portRanges,
    List<String>? sourcePortRanges,
    List<String>? networks,
    List<String>? protocols,
    List<String>? inboundTags,
    Object? client = _unset,
    Object? authUser = _unset,
    Object? processName = _unset,
    Object? processPath = _unset,
    Object? processPathRegex = _unset,
    Object? packageName = _unset,
    List<String>? networkTypes,
    bool? networkIsExpensive,
    bool? networkIsConstrained,
    Object? wifiSsid = _unset,
    Object? wifiBssid = _unset,
    Object? clashMode = _unset,
    List<String>? ruleSets,
    bool? ruleSetIpCidrMatchSource,
    bool? invert,
    RouteRuleAction? action,
    Object? outbound = _unset,
    bool? enabled,
    bool? sniff,
    bool? hijackDns,
    Object? overrideAddress = _unset,
    Object? overridePort = _unset,
    bool? udpDisableDomainUnmapping,
    bool? udpConnect,
    Object? udpTimeout = _unset,
    bool? tlsFragment,
    bool? tlsRecordFragment,
    Object? rejectMethod = _unset,
    bool? rejectNoDrop,
    List<String>? sniffers,
    Object? sniffTimeout = _unset,
    Object? resolveServer = _unset,
    Object? resolveStrategy = _unset,
    bool? resolveDisableCache,
    Object? resolveRewriteTtl = _unset,
    Object? resolveClientSubnet = _unset,
  }) {
    return RouteRule(
      id: id ?? this.id,
      domains: domains ?? this.domains,
      domainSuffixes: domainSuffixes ?? this.domainSuffixes,
      domainKeywords: domainKeywords ?? this.domainKeywords,
      domainRegexes: domainRegexes ?? this.domainRegexes,
      geoip: geoip ?? this.geoip,
      ipVersion:
          identical(ipVersion, _unset) ? this.ipVersion : ipVersion as String?,
      ipCidrs: ipCidrs ?? this.ipCidrs,
      sourceIpCidrs: sourceIpCidrs ?? this.sourceIpCidrs,
      ipIsPrivate: ipIsPrivate ?? this.ipIsPrivate,
      sourceIpIsPrivate: sourceIpIsPrivate ?? this.sourceIpIsPrivate,
      ipAcceptAny: ipAcceptAny ?? this.ipAcceptAny,
      ports: ports ?? this.ports,
      sourcePorts: sourcePorts ?? this.sourcePorts,
      portRanges: portRanges ?? this.portRanges,
      sourcePortRanges: sourcePortRanges ?? this.sourcePortRanges,
      networks: networks ?? this.networks,
      protocols: protocols ?? this.protocols,
      inboundTags: inboundTags ?? this.inboundTags,
      client: identical(client, _unset) ? this.client : client as String?,
      authUser:
          identical(authUser, _unset) ? this.authUser : authUser as String?,
      processName: identical(processName, _unset)
          ? this.processName
          : processName as String?,
      processPath: identical(processPath, _unset)
          ? this.processPath
          : processPath as String?,
      processPathRegex: identical(processPathRegex, _unset)
          ? this.processPathRegex
          : processPathRegex as String?,
      packageName: identical(packageName, _unset)
          ? this.packageName
          : packageName as String?,
      networkTypes: networkTypes ?? this.networkTypes,
      networkIsExpensive: networkIsExpensive ?? this.networkIsExpensive,
      networkIsConstrained: networkIsConstrained ?? this.networkIsConstrained,
      wifiSsid: identical(wifiSsid, _unset) ? this.wifiSsid : wifiSsid as String?,
      wifiBssid:
          identical(wifiBssid, _unset) ? this.wifiBssid : wifiBssid as String?,
      clashMode: identical(clashMode, _unset)
          ? this.clashMode
          : clashMode as String?,
      ruleSets: ruleSets ?? this.ruleSets,
      ruleSetIpCidrMatchSource:
          ruleSetIpCidrMatchSource ?? this.ruleSetIpCidrMatchSource,
      invert: invert ?? this.invert,
      action: action ?? this.action,
      outbound:
          identical(outbound, _unset) ? this.outbound : outbound as String?,
      enabled: enabled ?? this.enabled,
      sniff: sniff ?? this.sniff,
      hijackDns: hijackDns ?? this.hijackDns,
      overrideAddress: identical(overrideAddress, _unset)
          ? this.overrideAddress
          : overrideAddress as String?,
      overridePort: identical(overridePort, _unset)
          ? this.overridePort
          : overridePort as int?,
      udpDisableDomainUnmapping:
          udpDisableDomainUnmapping ?? this.udpDisableDomainUnmapping,
      udpConnect: udpConnect ?? this.udpConnect,
      udpTimeout: identical(udpTimeout, _unset)
          ? this.udpTimeout
          : udpTimeout as String?,
      tlsFragment: tlsFragment ?? this.tlsFragment,
      tlsRecordFragment: tlsRecordFragment ?? this.tlsRecordFragment,
      rejectMethod: identical(rejectMethod, _unset)
          ? this.rejectMethod
          : rejectMethod as String?,
      rejectNoDrop: rejectNoDrop ?? this.rejectNoDrop,
      sniffers: sniffers ?? this.sniffers,
      sniffTimeout: identical(sniffTimeout, _unset)
          ? this.sniffTimeout
          : sniffTimeout as String?,
      resolveServer: identical(resolveServer, _unset)
          ? this.resolveServer
          : resolveServer as String?,
      resolveStrategy: identical(resolveStrategy, _unset)
          ? this.resolveStrategy
          : resolveStrategy as String?,
      resolveDisableCache: resolveDisableCache ?? this.resolveDisableCache,
      resolveRewriteTtl: identical(resolveRewriteTtl, _unset)
          ? this.resolveRewriteTtl
          : resolveRewriteTtl as int?,
      resolveClientSubnet: identical(resolveClientSubnet, _unset)
          ? this.resolveClientSubnet
          : resolveClientSubnet as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'domains': domains,
        'domainSuffixes': domainSuffixes,
        'domainKeywords': domainKeywords,
        'domainRegexes': domainRegexes,
        'geoip': geoip,
        'ipVersion': ipVersion,
        'ipCidrs': ipCidrs,
        'sourceIpCidrs': sourceIpCidrs,
        'ipIsPrivate': ipIsPrivate,
        'sourceIpIsPrivate': sourceIpIsPrivate,
        'ipAcceptAny': ipAcceptAny,
        'ports': ports,
        'sourcePorts': sourcePorts,
        'portRanges': portRanges,
        'sourcePortRanges': sourcePortRanges,
        'networks': networks,
        'protocols': protocols,
        'inboundTags': inboundTags,
        'client': client,
        'authUser': authUser,
        'processName': processName,
        'processPath': processPath,
        'processPathRegex': processPathRegex,
        'packageName': packageName,
        'networkTypes': networkTypes,
        'networkIsExpensive': networkIsExpensive,
        'networkIsConstrained': networkIsConstrained,
        'wifiSsid': wifiSsid,
        'wifiBssid': wifiBssid,
        'clashMode': clashMode,
        'ruleSets': ruleSets,
        'ruleSetIpCidrMatchSource': ruleSetIpCidrMatchSource,
        'invert': invert,
        'action': action.id,
        'outbound': outbound,
        'enabled': enabled,
        'sniff': effectiveAction == RouteRuleAction.sniff,
        'hijackDns': effectiveAction == RouteRuleAction.hijackDns,
        'overrideAddress': overrideAddress,
        'overridePort': overridePort,
        'udpDisableDomainUnmapping': udpDisableDomainUnmapping,
        'udpConnect': udpConnect,
        'udpTimeout': udpTimeout,
        'tlsFragment': tlsFragment,
        'tlsRecordFragment': tlsRecordFragment,
        'rejectMethod': rejectMethod,
        'rejectNoDrop': rejectNoDrop,
        'sniffers': sniffers,
        'sniffTimeout': sniffTimeout,
        'resolveServer': resolveServer,
        'resolveStrategy': resolveStrategy,
        'resolveDisableCache': resolveDisableCache,
        'resolveRewriteTtl': resolveRewriteTtl,
        'resolveClientSubnet': resolveClientSubnet,
      };

  factory RouteRule.fromJson(Map<String, dynamic> json) {
    final rawAction = json['action'] as String?;
    final sniffFlag = json['sniff'] == true;
    final hijackFlag = json['hijackDns'] == true;

    // 旧数据迁移：proxy/direct 带出站，block 等价 reject，布尔开关补位动作。
    RouteRuleAction action;
    var outbound = _nonEmptyString(json['outbound']);
    if (rawAction == 'proxy') {
      action = RouteRuleAction.route;
      outbound ??= 'proxy';
    } else if (rawAction == 'direct') {
      action = RouteRuleAction.route;
      outbound ??= 'direct';
    } else if (rawAction == 'block') {
      action = RouteRuleAction.reject;
    } else if (rawAction == null && sniffFlag) {
      action = RouteRuleAction.sniff;
    } else if (rawAction == null && hijackFlag) {
      action = RouteRuleAction.hijackDns;
    } else {
      action = RouteRuleAction.fromId(rawAction);
    }

    // 旧版 settings.json 可能带有非 sing-box 字段 `name`，这里静默忽略。
    return RouteRule(
      id: (json['id'] as String?) ?? 'route-rule',
      domains: _stringList(json['domains']),
      domainSuffixes: _stringList(json['domainSuffixes']),
      domainKeywords: _stringList(json['domainKeywords']),
      domainRegexes: _stringList(json['domainRegexes']),
      geoip: _stringList(json['geoip']),
      ipVersion: _nonEmptyString(json['ipVersion']),
      ipCidrs: _stringList(json['ipCidrs']),
      sourceIpCidrs: _stringList(json['sourceIpCidrs']),
      ipIsPrivate: json['ipIsPrivate'] == true,
      sourceIpIsPrivate: json['sourceIpIsPrivate'] == true,
      ipAcceptAny: json['ipAcceptAny'] == true,
      ports: _intList(json['ports']),
      sourcePorts: _intList(json['sourcePorts']),
      portRanges: _stringList(json['portRanges']),
      sourcePortRanges: _stringList(json['sourcePortRanges']),
      networks: _stringList(json['networks']),
      protocols: _stringList(json['protocols']),
      inboundTags: _stringList(json['inboundTags']),
      client: _nonEmptyString(json['client']),
      authUser: _nonEmptyString(json['authUser']),
      processName: _nonEmptyString(json['processName']),
      processPath: _nonEmptyString(json['processPath']),
      processPathRegex: _nonEmptyString(json['processPathRegex']),
      packageName: _nonEmptyString(json['packageName']),
      networkTypes: _stringList(json['networkTypes']),
      networkIsExpensive: json['networkIsExpensive'] == true,
      networkIsConstrained: json['networkIsConstrained'] == true,
      wifiSsid: _nonEmptyString(json['wifiSsid']),
      wifiBssid: _nonEmptyString(json['wifiBssid']),
      clashMode: _nonEmptyString(json['clashMode']),
      ruleSets: _stringList(json['ruleSets']),
      ruleSetIpCidrMatchSource: json['ruleSetIpCidrMatchSource'] == true,
      invert: json['invert'] == true,
      action: action,
      outbound: outbound,
      enabled: (json['enabled'] as bool?) ?? true,
      sniff: sniffFlag || action == RouteRuleAction.sniff,
      hijackDns: hijackFlag || action == RouteRuleAction.hijackDns,
      overrideAddress: _nonEmptyString(json['overrideAddress']),
      overridePort: _intOrNull(json['overridePort']),
      udpDisableDomainUnmapping: json['udpDisableDomainUnmapping'] == true,
      udpConnect: json['udpConnect'] == true,
      udpTimeout: _nonEmptyString(json['udpTimeout']),
      tlsFragment: json['tlsFragment'] == true,
      tlsRecordFragment: json['tlsRecordFragment'] == true,
      rejectMethod: _nonEmptyString(json['rejectMethod']),
      rejectNoDrop: json['rejectNoDrop'] == true,
      sniffers: _stringList(json['sniffers']),
      sniffTimeout: _nonEmptyString(json['sniffTimeout']),
      resolveServer: _nonEmptyString(json['resolveServer']),
      resolveStrategy: _nonEmptyString(json['resolveStrategy']),
      resolveDisableCache: json['resolveDisableCache'] == true,
      resolveRewriteTtl: _intOrNull(json['resolveRewriteTtl']),
      resolveClientSubnet: _nonEmptyString(json['resolveClientSubnet']),
    );
  }
}

/// Single source of default rule sets (UI "restore defaults" uses these).
class DnsRouteDefaults {
  const DnsRouteDefaults._();

  static const List<String> lanDomainSuffixes = [
    '.local',
    '.lan',
    '.internal',
  ];

  static const List<String> chinaDomainSuffixes = [
    '.cn',
    '.中国',
    ...lanDomainSuffixes,
    // Portals / search / social
    'baidu.com',
    'bdstatic.com',
    'qq.com',
    'tencent.com',
    'weixin.qq.com',
    'weibo.com',
    'sina.com.cn',
    'sina.com',
    'sohu.com',
    'zhihu.com',
    'douban.com',
    'xiaohongshu.com',
    // E-commerce / payment
    'taobao.com',
    'tmall.com',
    'alibaba.com',
    'alipay.com',
    'aliyun.com',
    'jd.com',
    'pinduoduo.com',
    'meituan.com',
    'dianping.com',
    // Media / video / music
    'bilibili.com',
    'hdslb.com',
    'iqiyi.com',
    'youku.com',
    'douyin.com',
    'bytedance.com',
    'kuaishou.com',
    '163.com',
    '126.net',
    'netease.com',
    'qqmusic.qq.com',
    'xiami.com',
    // Devices / cloud / CDN
    'xiaomi.com',
    'mi.com',
    'miui.com',
    'huawei.com',
    'hicloud.com',
    'oppo.com',
    'vivo.com',
    'wechat.com',
    'wechatpay.cn',
  ];

  /// Default DNS rules (>= 3 per contract).
  static const List<DnsRule> defaultDnsRules = [
    DnsRule(
      id: 'dns-cn-direct',
      domainSuffixes: chinaDomainSuffixes,
      server: 'dns-direct',
      action: DnsRuleAction.route,
    ),
    DnsRule(
      id: 'dns-global-remote',
      server: 'dns-remote',
      action: DnsRuleAction.route,
      clashMode: 'global',
    ),
    DnsRule(
      id: 'dns-private-local',
      domainSuffixes: ['.local', '.lan'],
      server: 'dns-local',
      action: DnsRuleAction.route,
      ipIsPrivate: true,
    ),
  ];

  /// Default route rules.
  ///
  /// NOTE: sniff / hijack-dns / ip_is_private→direct are emitted by
  /// `config_synthesizer.buildConfigMap` as fixed base rules (before the
  /// clash_mode rules). They are intentionally NOT repeated here, otherwise
  /// the synthesized route.rules would contain duplicate sniff/hijack rules.
  /// The default user-editable rule set is just the CN-domain-direct split so
  /// that `rule` mode actually sends domestic domains direct (previously all
  /// unmatched traffic fell through to proxy = a de-facto global proxy).
  static const List<RouteRule> defaultRouteRules = [
    RouteRule(
      id: 'route-cn-direct',
      domainSuffixes: chinaDomainSuffixes,
      action: RouteRuleAction.route,
      outbound: 'direct',
    ),
  ];

  /// Returns a fresh, mutable copy of the default DNS rules.
  static List<DnsRule> dnsRules() => List<DnsRule>.of(defaultDnsRules);

  /// Returns a fresh, mutable copy of the default route rules.
  static List<RouteRule> routeRules() => List<RouteRule>.of(defaultRouteRules);
}

// ---------------------------------------------------------------------------
// sing-box v1.14 rule builders
// ---------------------------------------------------------------------------

/// Sentinel used by copyWith to distinguish "not provided" from "clear".
const Object _unset = Object();

/// Coerces a decoded JSON value into a `List<String>`, tolerating null.
List<String> _stringList(Object? value) {
  if (value is List) {
    return value.map((e) => e.toString()).toList();
  }
  return const [];
}

/// Coerces a decoded JSON value into a `List<int>`, tolerating null.
List<int> _intList(Object? value) {
  if (value is! List) return const [];
  final out = <int>[];
  for (final item in value) {
    if (item is num) {
      out.add(item.toInt());
    } else if (item is String) {
      final parsed = int.tryParse(item.trim());
      if (parsed != null) out.add(parsed);
    }
  }
  return out;
}

int? _intOrNull(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

String? _nonEmptyString(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// 把可空字符串写进规则 Map（空值不写）。
void _putString(Map<String, dynamic> entry, String key, String? value) {
  final trimmed = value?.trim();
  if (trimmed != null && trimmed.isNotEmpty) entry[key] = trimmed;
}

void _putList(Map<String, dynamic> entry, String key, List<String> values) {
  if (values.isNotEmpty) entry[key] = values;
}

void _putIntList(Map<String, dynamic> entry, String key, List<int> values) {
  if (values.isNotEmpty) entry[key] = values;
}

/// 写入 DNS 规则的匹配条件（不含动作）。
void _putDnsMatchers(
  Map<String, dynamic> entry,
  DnsRule rule, {
  required Set<String> knownRuleSetTags,
}) {
  _putList(entry, 'domain', rule.domains);
  _putList(entry, 'domain_suffix', rule.domainSuffixes);
  _putList(entry, 'domain_keyword', rule.domainKeywords);
  _putList(entry, 'domain_regex', rule.domainRegexes);
  _putList(entry, 'query_type', rule.queryTypes);
  final ipVersion = int.tryParse(rule.ipVersion ?? '');
  if (ipVersion == 4 || ipVersion == 6) entry['ip_version'] = ipVersion;
  _putList(entry, 'network', rule.networks);
  _putList(entry, 'protocol', rule.protocols);
  _putList(entry, 'source_ip_cidr', rule.sourceIpCidrs);
  _putList(entry, 'ip_cidr', rule.ipCidrs);
  if (rule.sourceIpIsPrivate) entry['source_ip_is_private'] = true;
  if (rule.ipIsPrivate) entry['ip_is_private'] = true;
  if (rule.ipAcceptAny) entry['ip_accept_any'] = true;
  _putIntList(entry, 'source_port', rule.sourcePorts);
  _putIntList(entry, 'port', rule.ports);
  _putList(entry, 'source_port_range', rule.sourcePortRanges);
  _putList(entry, 'port_range', rule.portRanges);
  _putList(entry, 'inbound', rule.inboundTags);
  _putString(entry, 'process_name', rule.processName);
  _putString(entry, 'process_path', rule.processPath);
  _putString(entry, 'process_path_regex', rule.processPathRegex);
  _putString(entry, 'package_name', rule.packageName);
  _putString(entry, 'auth_user', rule.authUser);
  _putList(entry, 'network_type', rule.networkTypes);
  if (rule.networkIsExpensive) entry['network_is_expensive'] = true;
  if (rule.networkIsConstrained) entry['network_is_constrained'] = true;
  _putString(entry, 'wifi_ssid', rule.wifiSsid);
  _putString(entry, 'wifi_bssid', rule.wifiBssid);
  _putString(entry, 'clash_mode', rule.clashMode);

  // rule_set 必须指向配置里真实存在的 tag，否则内核报 rule-set not found。
  // 精简合成从不生成 rule_set 定义，因此默认（空集合）不输出；geosite 是
  // 同一字段的旧名字，一并按已知 tag 过滤。
  final ruleSetTags = <String>{
    for (final tag in [...rule.ruleSets, ...rule.geosite])
      if (knownRuleSetTags.contains(tag)) tag,
  };
  if (ruleSetTags.isNotEmpty) {
    entry['rule_set'] = ruleSetTags.toList();
    if (rule.ruleSetIpCidrMatchSource) {
      entry['rule_set_ip_cidr_match_source'] = true;
    }
  }
  if (rule.invert) entry['invert'] = true;
}

/// DNS 动作是否带有附加选项（决定 `route` 能否省略 `action` 字段）。
bool _dnsHasRouteOptions(DnsRule rule) =>
    rule.strategy != null ||
    rule.disableCache ||
    rule.disableOptimisticCache ||
    rule.rewriteTtl != null ||
    (rule.clientSubnet?.isNotEmpty ?? false);

void _putDnsRouteOptions(Map<String, dynamic> entry, DnsRule rule) {
  _putString(entry, 'strategy', rule.strategy);
  if (rule.disableCache) entry['disable_cache'] = true;
  if (rule.disableOptimisticCache) entry['disable_optimistic_cache'] = true;
  if (rule.rewriteTtl != null) entry['rewrite_ttl'] = rule.rewriteTtl;
  _putString(entry, 'client_subnet', rule.clientSubnet);
}

/// Builds the `dns.rules` entries for [rules] (sing-box v1.14 shape).
///
/// [knownRuleSetTags] 是配置里真实存在的 `rule_set` tag 集合。默认空集合时
/// 不输出 `rule_set`：精简合成从不生成 rule_set 定义，写出来就是悬空引用。
/// 调用方（例如「覆盖原配置」）若确实保留了 `route.rule_set`，把 tag 传进来
/// 才会保留该匹配条件。
///
/// 一条规则若除了被过滤掉的 `geosite` / `rule_set` 之外没有任何匹配条件，
/// 整条跳过——否则会变成「匹配全部」的 DNS 规则，静默劫持所有解析。
List<Map<String, dynamic>> buildDnsRules(
  List<DnsRule> rules, {
  Set<String>? knownRuleSetTags,
}) {
  final known = knownRuleSetTags ?? const <String>{};
  final out = <Map<String, dynamic>>[];
  for (final rule in rules) {
    if (!rule.enabled) continue;
    final entry = <String, dynamic>{};
    _putDnsMatchers(entry, rule, knownRuleSetTags: known);

    final hasRuleSetOnly = entry.isEmpty &&
        (rule.geosite.isNotEmpty || rule.ruleSets.isNotEmpty);
    if (hasRuleSetOnly) continue;

    switch (rule.action) {
      case DnsRuleAction.route:
        if (_dnsHasRouteOptions(rule)) {
          entry['action'] = DnsRuleAction.route.id;
          _putString(entry, 'server', rule.server);
          _putDnsRouteOptions(entry, rule);
        } else {
          // 与 sing-box 默认行为逐字节一致：只写 `server`。
          _putString(entry, 'server', rule.server);
        }
      case DnsRuleAction.routeOptions:
        // 空 route-options 会被内核拒绝（empty route option action）。
        if (!_dnsHasRouteOptions(rule)) continue;
        entry['action'] = DnsRuleAction.routeOptions.id;
        _putDnsRouteOptions(entry, rule);
      case DnsRuleAction.reject:
        entry['action'] = DnsRuleAction.reject.id;
        _putString(entry, 'method', rule.rejectMethod);
        if (rule.rejectNoDrop) entry['no_drop'] = true;
      case DnsRuleAction.predefined:
        entry['action'] = DnsRuleAction.predefined.id;
        _putString(entry, 'rcode', rule.predefinedRcode);
        _putList(entry, 'answer', rule.predefinedAnswers);
      case DnsRuleAction.evaluate:
        entry['action'] = DnsRuleAction.evaluate.id;
        _putString(entry, 'server', rule.server);
      case DnsRuleAction.respond:
        entry['action'] = DnsRuleAction.respond.id;
    }
    out.add(entry);
  }
  return out;
}

/// 写入路由规则的匹配条件（不含动作）。
void _putRouteMatchers(
  Map<String, dynamic> entry,
  RouteRule rule, {
  Set<String>? knownRuleSetTags,
}) {
  _putList(entry, 'domain', rule.domains);
  _putList(entry, 'domain_suffix', rule.domainSuffixes);
  _putList(entry, 'domain_keyword', rule.domainKeywords);
  _putList(entry, 'domain_regex', rule.domainRegexes);
  final ipVersion = int.tryParse(rule.ipVersion ?? '');
  if (ipVersion == 4 || ipVersion == 6) entry['ip_version'] = ipVersion;
  _putList(entry, 'ip_cidr', rule.ipCidrs);
  _putList(entry, 'source_ip_cidr', rule.sourceIpCidrs);
  if (rule.ipIsPrivate) entry['ip_is_private'] = true;
  if (rule.sourceIpIsPrivate) entry['source_ip_is_private'] = true;
  if (rule.ipAcceptAny) entry['ip_accept_any'] = true;
  _putIntList(entry, 'port', rule.ports);
  _putIntList(entry, 'source_port', rule.sourcePorts);
  _putList(entry, 'port_range', rule.portRanges);
  _putList(entry, 'source_port_range', rule.sourcePortRanges);
  _putList(entry, 'network', rule.networks);
  _putList(entry, 'protocol', rule.protocols);
  _putList(entry, 'inbound', rule.inboundTags);
  _putString(entry, 'client', rule.client);
  _putString(entry, 'auth_user', rule.authUser);
  _putString(entry, 'process_name', rule.processName);
  _putString(entry, 'process_path', rule.processPath);
  _putString(entry, 'process_path_regex', rule.processPathRegex);
  _putString(entry, 'package_name', rule.packageName);
  _putList(entry, 'network_type', rule.networkTypes);
  if (rule.networkIsExpensive) entry['network_is_expensive'] = true;
  if (rule.networkIsConstrained) entry['network_is_constrained'] = true;
  _putString(entry, 'wifi_ssid', rule.wifiSsid);
  _putString(entry, 'wifi_bssid', rule.wifiBssid);
  _putString(entry, 'clash_mode', rule.clashMode);
  final ruleSetTags = knownRuleSetTags == null
      ? rule.ruleSets
      : <String>[
          for (final tag in rule.ruleSets)
            if (knownRuleSetTags.contains(tag)) tag,
        ];
  _putList(entry, 'rule_set', ruleSetTags);
  if (ruleSetTags.isNotEmpty && rule.ruleSetIpCidrMatchSource) {
    entry['rule_set_ip_cidr_match_source'] = true;
  }
  if (rule.invert) entry['invert'] = true;
}

/// 逻辑出站名映射到配置里的真实 tag。
String _mapOutbound(String? outbound, String proxyTag, String directTag) {
  if (outbound == null || outbound.isEmpty) return proxyTag;
  if (outbound == 'proxy') return proxyTag;
  if (outbound == 'direct') return directTag;
  return outbound;
}

/// 路由动作是否带有附加选项（决定 `route` 能否省略 `action` 字段）。
bool _routeHasOptions(RouteRule rule) =>
    (rule.overrideAddress?.isNotEmpty ?? false) ||
    rule.overridePort != null;

bool _routeOptionsHasOptions(RouteRule rule) =>
    _routeHasOptions(rule) ||
    rule.udpDisableDomainUnmapping ||
    rule.udpConnect ||
    (rule.udpTimeout?.isNotEmpty ?? false) ||
    rule.tlsFragment ||
    rule.tlsRecordFragment;

void _putRouteOptions(Map<String, dynamic> entry, RouteRule rule) {
  _putString(entry, 'override_address', rule.overrideAddress);
  if (rule.overridePort != null) entry['override_port'] = rule.overridePort;
  if (rule.udpDisableDomainUnmapping) {
    entry['udp_disable_domain_unmapping'] = true;
  }
  if (rule.udpConnect) entry['udp_connect'] = true;
  _putString(entry, 'udp_timeout', rule.udpTimeout);
  // tls_fragment 与 tls_record_fragment 互斥：优先 tls_fragment。
  if (rule.tlsFragment) {
    entry['tls_fragment'] = true;
  } else if (rule.tlsRecordFragment) {
    entry['tls_record_fragment'] = true;
  }
}

/// Builds the `route.rules` entries for [rules] (sing-box v1.14 shape).
///
/// `route` 动作在没有额外参数时只写 `outbound`（与 sing-box 1.14 省略
/// `"action": "route"` 的行为一致），因此内置规则的 `canonicalJson` 与旧版
/// 逐字节相同，导入比对零回归。其余动作一律写出官方 `action` 英文名。
///
/// [proxyTag] 是「代理」动作要写出的出站 tag。精简配置里就是 `proxy`，
/// 导入的原生配置里可能是任意名字（见 `AppSettings.routeProxyOutboundTag`）。
/// [directTag] 同理：导入配置的直连出站常常不叫 `direct`，写死会留下悬空
/// 引用，规则在混合模式下会被整条丢弃。
///
/// `RouteRule.geoip` **不输出**：sing-box 1.12 起移除了 geoip 数据库。
/// 字段保留只是为了兼容旧 settings.json；`ip_cidr` 仍然是可用写法。
List<Map<String, dynamic>> buildRouteRules(
  List<RouteRule> rules, {
  String proxyTag = 'proxy',
  String directTag = 'direct',
  Set<String>? knownRuleSetTags,
}) {
  final out = <Map<String, dynamic>>[];
  for (final rule in rules) {
    if (!rule.enabled) continue;
    final entry = <String, dynamic>{};
    _putRouteMatchers(entry, rule, knownRuleSetTags: knownRuleSetTags);

    final action = rule.effectiveAction;
    // 只有被过滤掉的 rule_set、没有其他匹配条件：整条跳过。留下会退化成
    // 「匹配全部」——对 route 动作是静默全代理，对 reject 是静默全阻断。
    // (invert 与 rule_set_ip_cidr_match_source 不是独立匹配条件。)
    if (rule.ruleSets.isNotEmpty &&
        knownRuleSetTags != null &&
        !entry.keys.any(
          (key) =>
              key != 'invert' && key != 'rule_set_ip_cidr_match_source',
        )) {
      continue;
    }
    // geoip 是唯一条件：丢掉它规则就没有匹配条件了，跳过而不是匹配全部。
    if (entry.isEmpty &&
        rule.geoip.isNotEmpty &&
        action == RouteRuleAction.route) {
      continue;
    }

    switch (action) {
      case RouteRuleAction.route:
        final outbound = _mapOutbound(rule.outbound, proxyTag, directTag);
        if (_routeHasOptions(rule)) {
          entry['action'] = RouteRuleAction.route.id;
          entry['outbound'] = outbound;
          _putRouteOptions(entry, rule);
        } else {
          entry['outbound'] = outbound;
        }
      case RouteRuleAction.routeOptions:
        if (!_routeOptionsHasOptions(rule)) continue;
        entry['action'] = RouteRuleAction.routeOptions.id;
        _putRouteOptions(entry, rule);
      case RouteRuleAction.bypass:
        entry['action'] = RouteRuleAction.bypass.id;
        if (rule.outbound != null && rule.outbound!.isNotEmpty) {
          entry['outbound'] = _mapOutbound(rule.outbound, proxyTag, directTag);
        }
      case RouteRuleAction.reject:
        entry['action'] = RouteRuleAction.reject.id;
        _putString(entry, 'method', rule.rejectMethod);
        // method == drop 时不能再设 no_drop，否则内核拒绝。
        if (rule.rejectNoDrop && rule.rejectMethod != 'drop') {
          entry['no_drop'] = true;
        }
      case RouteRuleAction.hijackDns:
        // 旧行为是 `protocol: dns` + `action: hijack-dns`；没有显式 protocol
        // 匹配条件时补上，保持与历史输出一致。
        if (!entry.containsKey('protocol')) entry['protocol'] = 'dns';
        entry['action'] = RouteRuleAction.hijackDns.id;
      case RouteRuleAction.sniff:
        entry['action'] = RouteRuleAction.sniff.id;
        _putList(entry, 'sniffer', rule.sniffers);
        _putString(entry, 'timeout', rule.sniffTimeout);
      case RouteRuleAction.resolve:
        entry['action'] = RouteRuleAction.resolve.id;
        _putString(entry, 'server', rule.resolveServer);
        _putString(entry, 'strategy', rule.resolveStrategy);
        if (rule.resolveDisableCache) entry['disable_cache'] = true;
        if (rule.resolveRewriteTtl != null) {
          entry['rewrite_ttl'] = rule.resolveRewriteTtl;
        }
        _putString(entry, 'client_subnet', rule.resolveClientSubnet);
    }
    out.add(entry);
  }
  return out;
}
