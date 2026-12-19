/// 配置生成器方案模型与内置预设目录。
///
/// 取代旧版依赖 `{all}` / `{机场1}` 字符串占位符的模板引擎，使用纯结构化、
/// 类型安全的生成参数（场景预设、订阅源与清洗、策略组编排、入站与控制面、
/// DNS 与分流规则）实时编译合法的 sing-box v1.14 配置 JSON。
library;

import '../config/app_grouper.dart';
import '../config/dns_route_builder.dart';

/// 生成器 DNS 规则业务阶段 ID（不含系统前置锁定规则与末尾兜底规则）。
class GeneratorDnsStageIds {
  const GeneratorDnsStageIds._();

  static const String lanDomain = 'lan_domain';
  static const String ads = 'ads';
  static const String customReject = 'custom_reject';
  static const String customDnsRules = 'custom_dns_rules';
  static const String customDirect = 'custom_direct';
  static const String customProxy = 'custom_proxy';
  static const String settingsUserRules = 'settings_user_rules';
  static const String chinaDomain = 'china_domain';
  static const String proxyDomains = 'proxy_domains';
}

/// 生成器路由规则业务阶段 ID（不含系统前置锁定规则与末尾兜底规则）。
class GeneratorRouteStageIds {
  const GeneratorRouteStageIds._();

  static const String blockQuic = 'block_quic';
  static const String lanDomain = 'lan_domain';
  static const String ads = 'ads';
  static const String customReject = 'custom_reject';
  static const String customRouteRules = 'custom_route_rules';
  static const String customDirect = 'custom_direct';
  static const String customProxy = 'custom_proxy';
  static const String settingsUserRules = 'settings_user_rules';
  static const String chinaDomain = 'china_domain';
  static const String appGroups = 'app_groups';
  static const String intlRuleSet = 'intl_ruleset';
  static const String chinaIp = 'china_ip';
}

/// 规则阶段排序的遮蔽或短路风险提示。
class RuleOrderIssue {
  const RuleOrderIssue({
    required this.title,
    required this.detail,
    required this.isRoute,
    this.isError = false,
  });

  final String title;
  final String detail;
  final bool isRoute;
  final bool isError;
}

/// 默认的 DNS 业务阶段顺序（与生成器既有行为完全一致）。
List<String> defaultDnsStageOrder({required bool whitelist}) => whitelist
    ? const <String>[
        GeneratorDnsStageIds.lanDomain,
        GeneratorDnsStageIds.customReject,
        GeneratorDnsStageIds.ads,
        GeneratorDnsStageIds.settingsUserRules,
        GeneratorDnsStageIds.customDnsRules,
        GeneratorDnsStageIds.customDirect,
        GeneratorDnsStageIds.customProxy,
        GeneratorDnsStageIds.chinaDomain,
        GeneratorDnsStageIds.proxyDomains,
      ]
    : const <String>[
        GeneratorDnsStageIds.lanDomain,
        GeneratorDnsStageIds.customReject,
        GeneratorDnsStageIds.ads,
        GeneratorDnsStageIds.settingsUserRules,
        GeneratorDnsStageIds.customDnsRules,
        GeneratorDnsStageIds.customDirect,
        GeneratorDnsStageIds.customProxy,
        GeneratorDnsStageIds.proxyDomains,
        GeneratorDnsStageIds.chinaDomain,
      ];

/// 默认的路由业务阶段顺序（与生成器既有行为完全一致）。
List<String> defaultRouteStageOrder({required bool whitelist}) => whitelist
    ? const <String>[
        GeneratorRouteStageIds.blockQuic,
        GeneratorRouteStageIds.lanDomain,
        GeneratorRouteStageIds.customReject,
        GeneratorRouteStageIds.ads,
        GeneratorRouteStageIds.settingsUserRules,
        GeneratorRouteStageIds.customRouteRules,
        GeneratorRouteStageIds.customDirect,
        GeneratorRouteStageIds.customProxy,
        GeneratorRouteStageIds.chinaDomain,
        GeneratorRouteStageIds.appGroups,
        GeneratorRouteStageIds.intlRuleSet,
        GeneratorRouteStageIds.chinaIp,
      ]
    : const <String>[
        GeneratorRouteStageIds.blockQuic,
        GeneratorRouteStageIds.lanDomain,
        GeneratorRouteStageIds.customReject,
        GeneratorRouteStageIds.ads,
        GeneratorRouteStageIds.settingsUserRules,
        GeneratorRouteStageIds.customRouteRules,
        GeneratorRouteStageIds.customDirect,
        GeneratorRouteStageIds.customProxy,
        GeneratorRouteStageIds.appGroups,
        GeneratorRouteStageIds.intlRuleSet,
        GeneratorRouteStageIds.chinaDomain,
        GeneratorRouteStageIds.chinaIp,
      ];

/// 归一化阶段顺序：去重、过滤未知 ID，并按 [defaults] 顺序补齐缺失 ID。
List<String> normalizeStageOrder(List<String> custom, List<String> defaults) {
  final allowed = defaults.toSet();
  final seen = <String>{};
  final result = <String>[];
  for (final id in custom) {
    final trimmed = id.trim();
    if (trimmed.isEmpty || !allowed.contains(trimmed)) continue;
    if (seen.add(trimmed)) result.add(trimmed);
  }
  for (final id in defaults) {
    if (seen.add(id)) result.add(id);
  }
  return result;
}

/// 校验自定义 DNS 与路由阶段顺序是否存在典型遮蔽或短路失效风险。
List<RuleOrderIssue> validateRuleStageOrder({
  required bool whitelist,
  required List<String> dnsOrder,
  required List<String> routeOrder,
}) {
  final issues = <RuleOrderIssue>[];
  final normDns = normalizeStageOrder(
    dnsOrder,
    defaultDnsStageOrder(whitelist: whitelist),
  );
  final normRoute = normalizeStageOrder(
    routeOrder,
    defaultRouteStageOrder(whitelist: whitelist),
  );

  // --- Route 校验 ---
  final rChinaIp = normRoute.indexOf(GeneratorRouteStageIds.chinaIp);
  final rChinaDomain = normRoute.indexOf(GeneratorRouteStageIds.chinaDomain);
  final rCustomDirect = normRoute.indexOf(GeneratorRouteStageIds.customDirect);
  final rCustomProxy = normRoute.indexOf(GeneratorRouteStageIds.customProxy);
  final rCustomReject = normRoute.indexOf(GeneratorRouteStageIds.customReject);
  final rAds = normRoute.indexOf(GeneratorRouteStageIds.ads);
  final rAppGroups = normRoute.indexOf(GeneratorRouteStageIds.appGroups);
  final rIntl = normRoute.indexOf(GeneratorRouteStageIds.intlRuleSet);
  final rLan = normRoute.indexOf(GeneratorRouteStageIds.lanDomain);

  if (rChinaIp >= 0) {
    final shadowed = <String>[
      if (rCustomProxy > rChinaIp) '自定义代理',
      if (rAppGroups > rChinaIp) '应用分组',
      if (rIntl > rChinaIp) '国际域名规则集',
    ];
    if (shadowed.isNotEmpty) {
      issues.add(
        RuleOrderIssue(
          title: '国内 IP 段可能遮蔽代理分流',
          detail:
              '路由阶段「国内 IP 网段」位于「${shadowed.join(' / ')}」之前，可能导致命中国内 CDN 的代理流量被提前直连。',
          isRoute: true,
          isError: true,
        ),
      );
    }
    if (rAds > rChinaIp || rCustomReject > rChinaIp) {
      issues.add(
        const RuleOrderIssue(
          title: '国内 IP 段可能绕过拒绝规则',
          detail: '路由阶段「国内 IP 网段」排在广告拦截或自定义拒绝之前，国内托管的拒绝流量可能被提前放行。',
          isRoute: true,
        ),
      );
    }
  }

  if (!whitelist && rChinaDomain >= 0) {
    final shadowed = <String>[
      if (rAppGroups > rChinaDomain) '应用分组',
      if (rIntl > rChinaDomain) '国际域名规则集',
    ];
    if (shadowed.isNotEmpty) {
      issues.add(
        RuleOrderIssue(
          title: '黑名单模式下国内域名过早匹配',
          detail:
              '当前为默认直连模式，路由阶段「国内域名」位于「${shadowed.join(' / ')}」之前，重叠域名会被优先直连而无法进入代理例外。',
          isRoute: true,
          isError: true,
        ),
      );
    }
  }

  if (rChinaDomain >= 0 && rCustomProxy > rChinaDomain) {
    issues.add(
      const RuleOrderIssue(
        title: '自定义代理域名位于国内域名之后',
        detail: '路由阶段「国内域名」排在「自定义代理」之前，若自定义代理列表中包含国内域名，将被提前直连短路。',
        isRoute: true,
      ),
    );
  }

  if (rAds >= 0) {
    final bypassBefore = <String>[
      if (rCustomDirect >= 0 && rCustomDirect < rAds) '自定义直连',
      if (rChinaDomain >= 0 && rChinaDomain < rAds) '国内域名',
      if (rCustomProxy >= 0 && rCustomProxy < rAds) '自定义代理',
    ];
    if (bypassBefore.isNotEmpty) {
      issues.add(
        RuleOrderIssue(
          title: '广告拦截位于放行规则之后',
          detail:
              '路由阶段「广告拦截」位于「${bypassBefore.join(' / ')}」之后，命中的广告子域可能被提前放行而无法拦截。',
          isRoute: true,
        ),
      );
    }
  }

  if (rCustomReject >= 0) {
    final bypassBefore = <String>[
      if (rCustomDirect >= 0 && rCustomDirect < rCustomReject) '自定义直连',
      if (rChinaDomain >= 0 && rChinaDomain < rCustomReject) '国内域名',
      if (rCustomProxy >= 0 && rCustomProxy < rCustomReject) '自定义代理',
    ];
    if (bypassBefore.isNotEmpty) {
      issues.add(
        RuleOrderIssue(
          title: '自定义拒绝位于放行规则之后',
          detail:
              '路由阶段「自定义拒绝」位于「${bypassBefore.join(' / ')}」之后，相关拒绝规则可能被提前短路而失效。',
          isRoute: true,
        ),
      );
    }
  }

  if (rLan >= 0 && rIntl >= 0 && rLan > rIntl) {
    issues.add(
      const RuleOrderIssue(
        title: '局域网域名位于国际规则集之后',
        detail: '路由阶段「局域网域名」应靠前放置，避免被宽泛规则覆盖。',
        isRoute: true,
      ),
    );
  }

  // --- DNS 校验 ---
  final dChinaDomain = normDns.indexOf(GeneratorDnsStageIds.chinaDomain);
  final dProxy = normDns.indexOf(GeneratorDnsStageIds.proxyDomains);
  final dCustomDirect = normDns.indexOf(GeneratorDnsStageIds.customDirect);
  final dCustomProxy = normDns.indexOf(GeneratorDnsStageIds.customProxy);
  final dCustomReject = normDns.indexOf(GeneratorDnsStageIds.customReject);
  final dAds = normDns.indexOf(GeneratorDnsStageIds.ads);

  if (!whitelist && dChinaDomain >= 0 && dProxy > dChinaDomain) {
    issues.add(
      const RuleOrderIssue(
        title: 'DNS 黑名单模式下国内域名过早匹配',
        detail: '当前为默认直连模式，DNS 阶段「国内域名」位于「代理域名」之前，重叠域名会优先走直连 DNS。',
        isRoute: false,
        isError: true,
      ),
    );
  }

  if (dChinaDomain >= 0 && dCustomProxy > dChinaDomain) {
    issues.add(
      const RuleOrderIssue(
        title: 'DNS 自定义代理位于国内域名之后',
        detail: 'DNS 阶段「国内域名」排在「自定义代理」之前，重叠域名的 DNS 查询会被提前分流到直连服务器。',
        isRoute: false,
      ),
    );
  }

  if (dAds >= 0) {
    final bypassBefore = <String>[
      if (dCustomDirect >= 0 && dCustomDirect < dAds) '自定义直连',
      if (dChinaDomain >= 0 && dChinaDomain < dAds) '国内域名',
      if (dCustomProxy >= 0 && dCustomProxy < dAds) '自定义代理',
    ];
    if (bypassBefore.isNotEmpty) {
      issues.add(
        RuleOrderIssue(
          title: 'DNS 广告拦截位于放行规则之后',
          detail:
              'DNS 阶段「广告拦截」位于「${bypassBefore.join(' / ')}」之后，广告域名可能被提前解析放行。',
          isRoute: false,
        ),
      );
    }
  }

  if (dCustomReject >= 0) {
    final bypassBefore = <String>[
      if (dCustomDirect >= 0 && dCustomDirect < dCustomReject) '自定义直连',
      if (dChinaDomain >= 0 && dChinaDomain < dCustomReject) '国内域名',
      if (dCustomProxy >= 0 && dCustomProxy < dCustomReject) '自定义代理',
    ];
    if (bypassBefore.isNotEmpty) {
      issues.add(
        RuleOrderIssue(
          title: 'DNS 自定义拒绝位于放行规则之后',
          detail:
              'DNS 阶段「自定义拒绝」位于「${bypassBefore.join(' / ')}」之后，相关域名可能被提前解析而无法拒绝。',
          isRoute: false,
        ),
      );
    }
  }

  return issues;
}

/// 生成器目标运行场景。
enum GeneratorScenario {
  tunDesktop('tun_desktop', '本机 TUN 分流'),
  openwrtRouter('openwrt_router', 'OpenWrt / 旁路由'),
  ruleLite('rule_lite', '轻量规则模式');

  const GeneratorScenario(this.id, this.label);

  final String id;
  final String label;

  static GeneratorScenario fromId(String? raw) {
    for (final value in values) {
      if (value.id == raw) return value;
    }
    return GeneratorScenario.tunDesktop;
  }
}

/// 策略组类型（用于地区组 / 自定义过滤组）。
enum GeneratorGroupType {
  urltest('urltest', '自动测速 (urltest)'),
  selector('selector', '手动选择 (selector)');

  const GeneratorGroupType(this.id, this.label);

  final String id;
  final String label;

  static GeneratorGroupType fromId(String? raw) {
    for (final value in values) {
      if (value.id == raw) return value;
    }
    return GeneratorGroupType.urltest;
  }
}

/// 路由兜底出口策略。
enum GeneratorFinalPolicy {
  selector('selector', '独立兜底选择器 (final)'),
  proxy('proxy', '默认代理出口'),
  direct('direct', '默认直连 (direct)');

  const GeneratorFinalPolicy(this.id, this.label);

  /// 独立 final 选择器初始选中 connect，按默认代理的顺序生成。
  bool get defaultsToProxy => this != GeneratorFinalPolicy.direct;

  final String id;
  final String label;

  static GeneratorFinalPolicy fromId(String? raw) {
    for (final value in values) {
      if (value.id == raw) return value;
    }
    return GeneratorFinalPolicy.selector;
  }
}

/// 分流规则来源。
enum GeneratorRuleSource {
  builtinOffline('builtin_offline', '内置离线规则（零下载依赖）'),
  srsRuleSets('srs_rule_sets', 'sing-box .srs 官方规则集');

  const GeneratorRuleSource(this.id, this.label);

  final String id;
  final String label;

  static GeneratorRuleSource fromId(String? raw) {
    for (final value in values) {
      if (value.id == raw) return value;
    }
    return GeneratorRuleSource.builtinOffline;
  }
}

/// 用户自定义的节点过滤策略组。
///
/// 按关键字从已清洗的节点中筛出成员，可选附带域名后缀规则自动把匹配流量
/// 路由到该策略组（例如「Emby 专线」「低倍率节点」「工作内网」）。
class CustomGeneratorGroup {
  const CustomGeneratorGroup({
    required this.id,
    required this.tag,
    this.type = GeneratorGroupType.selector,
    this.includeKeywords = const <String>[],
    this.excludeKeywords = const <String>[],
    this.includeDirect = false,
    this.domainSuffixes = const <String>[],
    this.extensions = const {},
  });

  final String id;
  final String tag;
  final GeneratorGroupType type;
  final List<String> includeKeywords;
  final List<String> excludeKeywords;
  final bool includeDirect;
  final List<String> domainSuffixes;
  final Map<String, dynamic> extensions;

  CustomGeneratorGroup copyWith({
    String? id,
    String? tag,
    GeneratorGroupType? type,
    List<String>? includeKeywords,
    List<String>? excludeKeywords,
    bool? includeDirect,
    List<String>? domainSuffixes,
  }) {
    return CustomGeneratorGroup(
      id: id ?? this.id,
      tag: tag ?? this.tag,
      type: type ?? this.type,
      includeKeywords: includeKeywords ?? this.includeKeywords,
      excludeKeywords: excludeKeywords ?? this.excludeKeywords,
      includeDirect: includeDirect ?? this.includeDirect,
      domainSuffixes: domainSuffixes ?? this.domainSuffixes,
      extensions: extensions,
    );
  }

  Map<String, dynamic> toJson() => {
    ...extensions,
    'id': id,
    'tag': tag,
    'type': type.id,
    'includeKeywords': includeKeywords,
    'excludeKeywords': excludeKeywords,
    'includeDirect': includeDirect,
    'domainSuffixes': domainSuffixes,
  };

  factory CustomGeneratorGroup.fromJson(Map<String, dynamic> json) {
    List<String> readList(String key) {
      final raw = json[key];
      if (raw is! List) return const <String>[];
      return raw
          .whereType<String>()
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }

    final rawTag = (json['tag'] as String?)?.trim() ?? '';
    return CustomGeneratorGroup(
      id: (json['id'] as String?)?.trim().isNotEmpty == true
          ? (json['id'] as String).trim()
          : 'custom-${rawTag.isEmpty ? 'group' : rawTag}',
      tag: rawTag.isEmpty ? '自定义分组' : rawTag,
      type: GeneratorGroupType.fromId(json['type'] as String?),
      includeKeywords: readList('includeKeywords'),
      excludeKeywords: readList('excludeKeywords'),
      includeDirect: (json['includeDirect'] as bool?) ?? false,
      domainSuffixes: readList('domainSuffixes'),
      extensions: Map.of(json)
        ..removeWhere((key, _) => _knownKeys.contains(key)),
    );
  }
  static final _knownKeys = const CustomGeneratorGroup(
    id: '',
    tag: '',
  ).toJson().keys.toSet();
}

/// 完整的 sing-box 配置生成器方案（可持久化的配置配方）。
class ConfigGeneratorRecipe {
  const ConfigGeneratorRecipe({
    required this.id,
    required this.name,
    this.description = '',
    this.isBuiltIn = false,
    this.scenario = GeneratorScenario.tunDesktop,
    this.profileIds = const <String>[],
    this.prefixWithProfileName = false,
    this.excludeKeywords = defaultNoiseKeywords,
    this.includeKeywords = const <String>[],
    this.deduplicateNodes = true,
    this.enableAutoGroup = true,
    this.autoTestUrl = '',
    this.autoInterval = '3m',
    this.autoTolerance = 50,
    this.enableRegionGroups = true,
    this.regionGroupType = GeneratorGroupType.urltest,
    this.enabledAppGroupIds = defaultAppGroupIds,
    this.customGroups = const <CustomGeneratorGroup>[],
    this.finalPolicy = GeneratorFinalPolicy.selector,
    this.enableMixedInbound = true,
    this.mixedListen = '127.0.0.1',
    this.mixedPort = 7890,
    this.enableTunInbound = true,
    this.tunStack = 'mixed',
    this.tunMtu = 9000,
    this.tunAutoRoute = true,
    this.tunStrictRoute = true,
    this.enableIpv6 = false,
    this.clashApiListen = '127.0.0.1:19090',
    this.clashApiSecret = '',
    this.clashApiDefaultMode = 'rule',
    this.clashApiExternalUi = '',
    this.enableDns = true,
    this.directDns = '223.5.5.5',
    this.remoteDns = 'https://1.1.1.1/dns-query',
    this.dnsStrategy = 'prefer_ipv4',
    this.enableFakeIp = false,
    this.ruleSource = GeneratorRuleSource.builtinOffline,
    this.bypassLan = true,
    this.bypassChina = true,
    this.blockAds = false,
    this.includeSettingsUserRules = true,
    this.routeAutoDetectInterface = true,
    this.routeDefaultInterface = '',
    this.routeDefaultMark,
    this.findProcess = false,
    this.ruleSetDownloadDetour = '',
    this.ruleSetUpdateInterval = '',
    this.enableSniff = true,
    this.enableHijackDns = true,
    this.blockQuic = false,
    this.customDirectDomains = const <String>[],
    this.customProxyDomains = const <String>[],
    this.customRejectDomains = const <String>[],
    this.customDirectIps = const <String>[],
    this.customProxyIps = const <String>[],
    this.customRejectIps = const <String>[],
    this.customDnsRules = const <DnsRule>[],
    this.customRouteRules = const <RouteRule>[],
    this.dnsStageOrder = const <String>[],
    this.routeStageOrder = const <String>[],
    this.overrides = const {},
    this.extensions = const {},
  });

  /// 特殊订阅源标记：合并本机全部已导入订阅的节点。
  static const String allProfilesToken = '__all__';

  /// 常见的订阅提示类无效节点关键词，便于一键清洗。
  static const List<String> defaultNoiseKeywords = <String>[
    '剩余流量',
    '套餐到期',
    '过期',
    '官网',
    '重置',
    '距离下次',
    '到期时间',
    '失联',
  ];

  /// 全量内置应用分组 ID。
  static const List<String> defaultAppGroupIds = <String>[
    'streaming',
    'ai',
    'social',
    'google',
    'dev',
    'apple',
    'microsoft',
    'game',
  ];

  final String id;
  final String name;
  final String description;
  final bool isBuiltIn;
  final GeneratorScenario scenario;

  // 节点来源与清洗
  /// 空列表表示使用「当前活动订阅」；包含 [allProfilesToken] 表示合并全部订阅；
  /// 否则按指定的订阅 ID 列表依次汇总节点。
  final List<String> profileIds;
  final bool prefixWithProfileName;
  final List<String> excludeKeywords;
  final List<String> includeKeywords;
  final bool deduplicateNodes;

  // 策略组编排
  final bool enableAutoGroup;
  final String autoTestUrl;
  final String autoInterval;
  final int autoTolerance;
  final bool enableRegionGroups;
  final GeneratorGroupType regionGroupType;
  final List<String> enabledAppGroupIds;
  final List<CustomGeneratorGroup> customGroups;
  final GeneratorFinalPolicy finalPolicy;

  // 入站与控制面
  final bool enableMixedInbound;
  final String mixedListen;
  final int mixedPort;
  final bool enableTunInbound;
  final String tunStack;
  final int tunMtu;
  final bool tunAutoRoute;
  final bool tunStrictRoute;
  final bool enableIpv6;
  final String clashApiListen;
  final String clashApiSecret;
  final String clashApiDefaultMode;
  final String clashApiExternalUi;

  // DNS 与分流规则
  final bool enableDns;
  final String directDns;
  final String remoteDns;
  final String dnsStrategy;
  final bool enableFakeIp;
  final GeneratorRuleSource ruleSource;
  final bool bypassLan;
  final bool bypassChina;
  bool get bypassLanAndChina => bypassLan || bypassChina;
  final bool blockAds;
  final bool includeSettingsUserRules;
  final bool routeAutoDetectInterface;
  final String routeDefaultInterface;
  final int? routeDefaultMark;
  final bool findProcess;
  final String ruleSetDownloadDetour;
  final String ruleSetUpdateInterval;
  final bool enableSniff;
  final bool enableHijackDns;
  final bool blockQuic;
  final List<String> customDirectDomains;
  final List<String> customProxyDomains;
  final List<String> customRejectDomains;
  final List<String> customDirectIps;
  final List<String> customProxyIps;
  final List<String> customRejectIps;
  final List<DnsRule> customDnsRules;
  final List<RouteRule> customRouteRules;
  final List<String> dnsStageOrder;
  final List<String> routeStageOrder;

  static const Object _unset = Object();

  /// 用户显式指定的 JSON Merge Patch。与未识别的方案元数据分开保存。
  final Map<String, dynamic> overrides;
  final Map<String, dynamic> extensions;
  static final _knownKeys = const ConfigGeneratorRecipe(
    id: '',
    name: '',
  ).toJson().keys.toSet();

  bool get usesAllProfiles => profileIds.contains(allProfilesToken);
  bool get usesActiveProfile => profileIds.isEmpty;

  ConfigGeneratorRecipe copyWith({
    String? id,
    String? name,
    String? description,
    bool? isBuiltIn,
    GeneratorScenario? scenario,
    List<String>? profileIds,
    bool? prefixWithProfileName,
    List<String>? excludeKeywords,
    List<String>? includeKeywords,
    bool? deduplicateNodes,
    bool? enableAutoGroup,
    String? autoTestUrl,
    String? autoInterval,
    int? autoTolerance,
    bool? enableRegionGroups,
    GeneratorGroupType? regionGroupType,
    List<String>? enabledAppGroupIds,
    List<CustomGeneratorGroup>? customGroups,
    GeneratorFinalPolicy? finalPolicy,
    bool? enableMixedInbound,
    String? mixedListen,
    int? mixedPort,
    bool? enableTunInbound,
    String? tunStack,
    int? tunMtu,
    bool? tunAutoRoute,
    bool? tunStrictRoute,
    bool? enableIpv6,
    String? clashApiListen,
    String? clashApiSecret,
    String? clashApiDefaultMode,
    String? clashApiExternalUi,
    bool? enableDns,
    String? directDns,
    String? remoteDns,
    String? dnsStrategy,
    bool? enableFakeIp,
    GeneratorRuleSource? ruleSource,
    bool? bypassLan,
    bool? bypassChina,
    bool? bypassLanAndChina,
    bool? blockAds,
    bool? includeSettingsUserRules,
    bool? routeAutoDetectInterface,
    String? routeDefaultInterface,
    Object? routeDefaultMark = _unset,
    bool? findProcess,
    String? ruleSetDownloadDetour,
    String? ruleSetUpdateInterval,
    bool? enableSniff,
    bool? enableHijackDns,
    bool? blockQuic,
    List<String>? customDirectDomains,
    List<String>? customProxyDomains,
    List<String>? customRejectDomains,
    List<String>? customDirectIps,
    List<String>? customProxyIps,
    List<String>? customRejectIps,
    List<DnsRule>? customDnsRules,
    List<RouteRule>? customRouteRules,
    List<String>? dnsStageOrder,
    List<String>? routeStageOrder,
    Map<String, dynamic>? overrides,
  }) {
    final resolvedBypassLan = bypassLan ?? bypassLanAndChina ?? this.bypassLan;
    final resolvedBypassChina =
        bypassChina ?? bypassLanAndChina ?? this.bypassChina;
    return ConfigGeneratorRecipe(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      isBuiltIn: isBuiltIn ?? this.isBuiltIn,
      scenario: scenario ?? this.scenario,
      profileIds: profileIds ?? this.profileIds,
      prefixWithProfileName:
          prefixWithProfileName ?? this.prefixWithProfileName,
      excludeKeywords: excludeKeywords ?? this.excludeKeywords,
      includeKeywords: includeKeywords ?? this.includeKeywords,
      deduplicateNodes: deduplicateNodes ?? this.deduplicateNodes,
      enableAutoGroup: enableAutoGroup ?? this.enableAutoGroup,
      autoTestUrl: autoTestUrl ?? this.autoTestUrl,
      autoInterval: autoInterval ?? this.autoInterval,
      autoTolerance: autoTolerance ?? this.autoTolerance,
      enableRegionGroups: enableRegionGroups ?? this.enableRegionGroups,
      regionGroupType: regionGroupType ?? this.regionGroupType,
      enabledAppGroupIds: enabledAppGroupIds ?? this.enabledAppGroupIds,
      customGroups: customGroups ?? this.customGroups,
      finalPolicy: finalPolicy ?? this.finalPolicy,
      enableMixedInbound: enableMixedInbound ?? this.enableMixedInbound,
      mixedListen: mixedListen ?? this.mixedListen,
      mixedPort: mixedPort ?? this.mixedPort,
      enableTunInbound: enableTunInbound ?? this.enableTunInbound,
      tunStack: tunStack ?? this.tunStack,
      tunMtu: tunMtu ?? this.tunMtu,
      tunAutoRoute: tunAutoRoute ?? this.tunAutoRoute,
      tunStrictRoute: tunStrictRoute ?? this.tunStrictRoute,
      enableIpv6: enableIpv6 ?? this.enableIpv6,
      clashApiListen: clashApiListen ?? this.clashApiListen,
      clashApiSecret: clashApiSecret ?? this.clashApiSecret,
      clashApiDefaultMode: clashApiDefaultMode ?? this.clashApiDefaultMode,
      clashApiExternalUi: clashApiExternalUi ?? this.clashApiExternalUi,
      enableDns: enableDns ?? this.enableDns,
      directDns: directDns ?? this.directDns,
      remoteDns: remoteDns ?? this.remoteDns,
      dnsStrategy: dnsStrategy ?? this.dnsStrategy,
      enableFakeIp: enableFakeIp ?? this.enableFakeIp,
      ruleSource: ruleSource ?? this.ruleSource,
      bypassLan: resolvedBypassLan,
      bypassChina: resolvedBypassChina,
      blockAds: blockAds ?? this.blockAds,
      includeSettingsUserRules:
          includeSettingsUserRules ?? this.includeSettingsUserRules,
      routeAutoDetectInterface:
          routeAutoDetectInterface ?? this.routeAutoDetectInterface,
      routeDefaultInterface:
          routeDefaultInterface ?? this.routeDefaultInterface,
      routeDefaultMark: identical(routeDefaultMark, _unset)
          ? this.routeDefaultMark
          : routeDefaultMark as int?,
      findProcess: findProcess ?? this.findProcess,
      ruleSetDownloadDetour:
          ruleSetDownloadDetour ?? this.ruleSetDownloadDetour,
      ruleSetUpdateInterval:
          ruleSetUpdateInterval ?? this.ruleSetUpdateInterval,
      enableSniff: enableSniff ?? this.enableSniff,
      enableHijackDns: enableHijackDns ?? this.enableHijackDns,
      blockQuic: blockQuic ?? this.blockQuic,
      customDirectDomains: customDirectDomains ?? this.customDirectDomains,
      customProxyDomains: customProxyDomains ?? this.customProxyDomains,
      customRejectDomains: customRejectDomains ?? this.customRejectDomains,
      customDirectIps: customDirectIps ?? this.customDirectIps,
      customProxyIps: customProxyIps ?? this.customProxyIps,
      customRejectIps: customRejectIps ?? this.customRejectIps,
      customDnsRules: customDnsRules ?? this.customDnsRules,
      customRouteRules: customRouteRules ?? this.customRouteRules,
      dnsStageOrder: dnsStageOrder ?? this.dnsStageOrder,
      routeStageOrder: routeStageOrder ?? this.routeStageOrder,
      overrides: overrides ?? this.overrides,
      extensions: extensions,
    );
  }

  Map<String, dynamic> toJson() => {
    ...extensions,
    'overrides': overrides,
    'id': id,
    'name': name,
    'description': description,
    'isBuiltIn': isBuiltIn,
    'scenario': scenario.id,
    'profileIds': profileIds,
    'prefixWithProfileName': prefixWithProfileName,
    'excludeKeywords': excludeKeywords,
    'includeKeywords': includeKeywords,
    'deduplicateNodes': deduplicateNodes,
    'enableAutoGroup': enableAutoGroup,
    'autoTestUrl': autoTestUrl,
    'autoInterval': autoInterval,
    'autoTolerance': autoTolerance,
    'enableRegionGroups': enableRegionGroups,
    'regionGroupType': regionGroupType.id,
    'enabledAppGroupIds': enabledAppGroupIds,
    'customGroups': customGroups.map((g) => g.toJson()).toList(),
    'finalPolicy': finalPolicy.id,
    'enableMixedInbound': enableMixedInbound,
    'mixedListen': mixedListen,
    'mixedPort': mixedPort,
    'enableTunInbound': enableTunInbound,
    'tunStack': tunStack,
    'tunMtu': tunMtu,
    'tunAutoRoute': tunAutoRoute,
    'tunStrictRoute': tunStrictRoute,
    'enableIpv6': enableIpv6,
    'clashApiListen': clashApiListen,
    'clashApiSecret': clashApiSecret,
    'clashApiDefaultMode': clashApiDefaultMode,
    'clashApiExternalUi': clashApiExternalUi,
    'enableDns': enableDns,
    'directDns': directDns,
    'remoteDns': remoteDns,
    'dnsStrategy': dnsStrategy,
    'enableFakeIp': enableFakeIp,
    'ruleSource': ruleSource.id,
    'bypassLan': bypassLan,
    'bypassChina': bypassChina,
    'bypassLanAndChina': bypassLanAndChina,
    'blockAds': blockAds,
    'includeSettingsUserRules': includeSettingsUserRules,
    'routeAutoDetectInterface': routeAutoDetectInterface,
    'routeDefaultInterface': routeDefaultInterface,
    'routeDefaultMark': routeDefaultMark,
    'findProcess': findProcess,
    'ruleSetDownloadDetour': ruleSetDownloadDetour,
    'ruleSetUpdateInterval': ruleSetUpdateInterval,
    'enableSniff': enableSniff,
    'enableHijackDns': enableHijackDns,
    'blockQuic': blockQuic,
    'customDirectDomains': customDirectDomains,
    'customProxyDomains': customProxyDomains,
    'customRejectDomains': customRejectDomains,
    'customDirectIps': customDirectIps,
    'customProxyIps': customProxyIps,
    'customRejectIps': customRejectIps,
    'customDnsRules': customDnsRules.map((r) => r.toJson()).toList(),
    'customRouteRules': customRouteRules.map((r) => r.toJson()).toList(),
    'dnsStageOrder': dnsStageOrder,
    'routeStageOrder': routeStageOrder,
  };

  factory ConfigGeneratorRecipe.fromJson(Map<String, dynamic> json) {
    String readStr(String key, [String fallback = '']) {
      final v = json[key];
      return v is String ? v : fallback;
    }

    int readInt(String key, int fallback) {
      final v = json[key];
      if (v is int) return v;
      if (v is num) return v.toInt();
      return fallback;
    }

    bool readBool(String key, bool fallback) {
      final v = json[key];
      return v is bool ? v : fallback;
    }

    List<String> readStrList(String key, List<String> fallback) {
      if (!json.containsKey(key) || json[key] is! List) return fallback;
      return (json[key] as List)
          .whereType<String>()
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }

    final validAppIds = {for (final app in appCatalog) app.id};
    final rawAppIds = readStrList(
      'enabledAppGroupIds',
      defaultAppGroupIds,
    ).where(validAppIds.contains).toList();

    final rawCustomGroups = json['customGroups'];
    final customGroups = rawCustomGroups is List
        ? rawCustomGroups
              .whereType<Map>()
              .map(
                (item) => CustomGeneratorGroup.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList()
        : const <CustomGeneratorGroup>[];

    final legacyBypass = readBool('bypassLanAndChina', true);
    final bypassLan = json.containsKey('bypassLan')
        ? readBool('bypassLan', legacyBypass)
        : legacyBypass;
    final bypassChina = json.containsKey('bypassChina')
        ? readBool('bypassChina', legacyBypass)
        : legacyBypass;

    final rawMark = json['routeDefaultMark'];
    final int? routeDefaultMark = switch (rawMark) {
      int v when v > 0 => v,
      num v when v.toInt() > 0 => v.toInt(),
      _ => null,
    };

    final rawCustomDnsRules = json['customDnsRules'];
    final customDnsRules = rawCustomDnsRules is List
        ? rawCustomDnsRules
              .whereType<Map>()
              .map((item) => DnsRule.fromJson(Map<String, dynamic>.from(item)))
              .toList()
        : const <DnsRule>[];

    final rawCustomRouteRules = json['customRouteRules'];
    final customRouteRules = rawCustomRouteRules is List
        ? rawCustomRouteRules
              .whereType<Map>()
              .map(
                (item) => RouteRule.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList()
        : const <RouteRule>[];

    return ConfigGeneratorRecipe(
      id: readStr('id').trim().isEmpty ? 'custom' : readStr('id').trim(),
      name: readStr('name').trim().isEmpty ? '自定义方案' : readStr('name').trim(),
      description: readStr('description'),
      isBuiltIn: readBool('isBuiltIn', false),
      scenario: GeneratorScenario.fromId(json['scenario'] as String?),
      profileIds: readStrList('profileIds', const <String>[]),
      prefixWithProfileName: readBool('prefixWithProfileName', false),
      excludeKeywords: readStrList('excludeKeywords', defaultNoiseKeywords),
      includeKeywords: readStrList('includeKeywords', const <String>[]),
      deduplicateNodes: readBool('deduplicateNodes', true),
      enableAutoGroup: readBool('enableAutoGroup', true),
      autoTestUrl: readStr('autoTestUrl'),
      autoInterval: readStr('autoInterval', '3m').trim().isEmpty
          ? '3m'
          : readStr('autoInterval', '3m').trim(),
      autoTolerance: readInt('autoTolerance', 50).clamp(0, 5000),
      enableRegionGroups: readBool('enableRegionGroups', true),
      regionGroupType: GeneratorGroupType.fromId(
        json['regionGroupType'] as String?,
      ),
      enabledAppGroupIds: rawAppIds,
      customGroups: customGroups,
      finalPolicy: GeneratorFinalPolicy.fromId(json['finalPolicy'] as String?),
      enableMixedInbound: readBool('enableMixedInbound', true),
      mixedListen: readStr('mixedListen', '127.0.0.1').trim().isEmpty
          ? '127.0.0.1'
          : readStr('mixedListen', '127.0.0.1').trim(),
      mixedPort: readInt('mixedPort', 7890).clamp(1, 65535),
      enableTunInbound: readBool('enableTunInbound', true),
      tunStack: const {'mixed', 'system', 'gvisor'}.contains(json['tunStack'])
          ? json['tunStack'] as String
          : 'mixed',
      tunMtu: readInt('tunMtu', 9000).clamp(1280, 65535),
      tunAutoRoute: readBool('tunAutoRoute', true),
      tunStrictRoute: readBool('tunStrictRoute', true),
      enableIpv6: readBool('enableIpv6', false),
      clashApiListen:
          readStr('clashApiListen', '127.0.0.1:19090').trim().isEmpty
          ? '127.0.0.1:19090'
          : readStr('clashApiListen', '127.0.0.1:19090').trim(),
      clashApiSecret: readStr('clashApiSecret'),
      clashApiDefaultMode:
          const {
            'rule',
            'global',
            'direct',
          }.contains(json['clashApiDefaultMode'])
          ? json['clashApiDefaultMode'] as String
          : 'rule',
      clashApiExternalUi: readStr('clashApiExternalUi'),
      enableDns: readBool('enableDns', true),
      directDns: readStr('directDns', '223.5.5.5').trim().isEmpty
          ? '223.5.5.5'
          : readStr('directDns', '223.5.5.5').trim(),
      remoteDns:
          readStr('remoteDns', 'https://1.1.1.1/dns-query').trim().isEmpty
          ? 'https://1.1.1.1/dns-query'
          : readStr('remoteDns', 'https://1.1.1.1/dns-query').trim(),
      dnsStrategy:
          const {
            'prefer_ipv4',
            'ipv4_only',
            'prefer_ipv6',
            'ipv6_only',
          }.contains(json['dnsStrategy'])
          ? json['dnsStrategy'] as String
          : 'prefer_ipv4',
      enableFakeIp: readBool('enableFakeIp', false),
      ruleSource: GeneratorRuleSource.fromId(json['ruleSource'] as String?),
      bypassLan: bypassLan,
      bypassChina: bypassChina,
      blockAds: readBool('blockAds', false),
      includeSettingsUserRules: readBool('includeSettingsUserRules', true),
      routeAutoDetectInterface: readBool('routeAutoDetectInterface', true),
      routeDefaultInterface: readStr('routeDefaultInterface').trim(),
      routeDefaultMark: routeDefaultMark,
      findProcess: readBool('findProcess', false),
      ruleSetDownloadDetour: readStr('ruleSetDownloadDetour').trim(),
      ruleSetUpdateInterval: readStr('ruleSetUpdateInterval').trim(),
      enableSniff: readBool('enableSniff', true),
      enableHijackDns: readBool('enableHijackDns', true),
      blockQuic: readBool('blockQuic', false),
      customDirectDomains: readStrList('customDirectDomains', const <String>[]),
      customProxyDomains: readStrList('customProxyDomains', const <String>[]),
      customRejectDomains: readStrList('customRejectDomains', const <String>[]),
      customDirectIps: readStrList('customDirectIps', const <String>[]),
      customProxyIps: readStrList('customProxyIps', const <String>[]),
      customRejectIps: readStrList('customRejectIps', const <String>[]),
      customDnsRules: customDnsRules,
      customRouteRules: customRouteRules,
      dnsStageOrder: readStrList('dnsStageOrder', const <String>[]),
      routeStageOrder: readStrList('routeStageOrder', const <String>[]),
      overrides: json['overrides'] is Map
          ? Map<String, dynamic>.from(json['overrides'])
          : const {},
      extensions: Map.of(json)
        ..removeWhere((key, _) => _knownKeys.contains(key)),
    );
  }
}

/// 内置配置生成方案目录。
class ConfigGeneratorCatalog {
  ConfigGeneratorCatalog._();

  static const ConfigGeneratorRecipe tunGrouped = ConfigGeneratorRecipe(
    id: 'tun-grouped',
    name: '本机 TUN 分流（地区 + 应用）',
    description:
        '适合桌面与移动客户端：Mixed + TUN 双入站、17 地区自动测速与 8 类应用分组，'
        '国内外 DNS 分离且离线即可运行。',
    isBuiltIn: true,
    scenario: GeneratorScenario.tunDesktop,
    enableAutoGroup: true,
    enableRegionGroups: true,
    regionGroupType: GeneratorGroupType.urltest,
    enabledAppGroupIds: ConfigGeneratorRecipe.defaultAppGroupIds,
    finalPolicy: GeneratorFinalPolicy.selector,
    enableMixedInbound: true,
    mixedListen: '127.0.0.1',
    mixedPort: 7890,
    enableTunInbound: true,
    tunStack: 'mixed',
    tunMtu: 9000,
    tunAutoRoute: true,
    tunStrictRoute: true,
    enableIpv6: false,
    clashApiListen: '127.0.0.1:19090',
    clashApiDefaultMode: 'rule',
    enableDns: true,
    directDns: '223.5.5.5',
    remoteDns: 'https://1.1.1.1/dns-query',
    dnsStrategy: 'prefer_ipv4',
    enableFakeIp: false,
    ruleSource: GeneratorRuleSource.builtinOffline,
    bypassLan: true,
    bypassChina: true,
    blockAds: false,
    includeSettingsUserRules: true,
  );

  static const ConfigGeneratorRecipe openwrtGateway = ConfigGeneratorRecipe(
    id: 'openwrt-gateway',
    name: 'OpenWrt / 旁路由网关',
    description:
        '面向路由器部署：局域网监听 (0.0.0.0)、TUN system 栈 (MTU 1500)、'
        'FakeIP 防泄漏、去广告与官方 .srs 规则集。',
    isBuiltIn: true,
    scenario: GeneratorScenario.openwrtRouter,
    enableAutoGroup: true,
    enableRegionGroups: true,
    regionGroupType: GeneratorGroupType.urltest,
    enabledAppGroupIds: <String>['streaming', 'ai', 'social', 'google', 'dev'],
    finalPolicy: GeneratorFinalPolicy.selector,
    enableMixedInbound: true,
    mixedListen: '0.0.0.0',
    mixedPort: 7890,
    enableTunInbound: true,
    tunStack: 'system',
    tunMtu: 1500,
    tunAutoRoute: true,
    tunStrictRoute: true,
    enableIpv6: false,
    clashApiListen: '0.0.0.0:9090',
    clashApiDefaultMode: 'rule',
    clashApiExternalUi: 'ui',
    enableDns: true,
    directDns: '223.5.5.5',
    remoteDns: 'https://1.1.1.1/dns-query',
    dnsStrategy: 'prefer_ipv4',
    enableFakeIp: true,
    ruleSource: GeneratorRuleSource.srsRuleSets,
    bypassLan: true,
    bypassChina: true,
    blockAds: true,
    includeSettingsUserRules: true,
  );

  static const ConfigGeneratorRecipe ruleLite = ConfigGeneratorRecipe(
    id: 'rule-lite',
    name: '轻量规则模式',
    description:
        '仅开启本地 Mixed 代理入站、精简 proxy/auto 策略组与基础国内直连分流，'
        '零额外分组开销。',
    isBuiltIn: true,
    scenario: GeneratorScenario.ruleLite,
    enableAutoGroup: true,
    enableRegionGroups: false,
    enabledAppGroupIds: <String>[],
    finalPolicy: GeneratorFinalPolicy.proxy,
    enableMixedInbound: true,
    mixedListen: '127.0.0.1',
    mixedPort: 7890,
    enableTunInbound: false,
    clashApiListen: '127.0.0.1:19090',
    clashApiDefaultMode: 'rule',
    enableDns: true,
    directDns: '223.5.5.5',
    remoteDns: 'https://1.1.1.1/dns-query',
    dnsStrategy: 'prefer_ipv4',
    enableFakeIp: false,
    ruleSource: GeneratorRuleSource.builtinOffline,
    bypassLan: true,
    bypassChina: true,
    blockAds: false,
    includeSettingsUserRules: true,
  );

  static const List<ConfigGeneratorRecipe> builtIns = <ConfigGeneratorRecipe>[
    tunGrouped,
    openwrtGateway,
    ruleLite,
  ];

  static ConfigGeneratorRecipe? byId(String id) {
    final needle = id.trim();
    for (final recipe in builtIns) {
      if (recipe.id == needle) return recipe;
    }
    return null;
  }
}
