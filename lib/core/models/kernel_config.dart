import '../config/dns_route_builder.dart';
import 'app_settings.dart';
import 'config_generator_recipe.dart';
import 'dns_route_options.dart';
import 'strategy_group_config.dart';

/// 内核配置模式：
/// - [managed]：Meridian 托管配置（版本无关的抽象配置 + 绑定订阅源 → 经编译器生成）
/// - [rawPassthrough]：原生直通配置（完整 sing-box JSON，最小控制面衔接，不反推 UI）
enum KernelConfigMode {
  managed('managed', '托管配置'),
  rawPassthrough('raw', '原生直通配置');

  const KernelConfigMode(this.id, this.label);

  final String id;
  final String label;

  static KernelConfigMode fromId(String? id) {
    final normalized = id?.trim().toLowerCase();
    return KernelConfigMode.values.firstWhere(
      (item) => item.id == normalized,
      orElse: () => KernelConfigMode.managed,
    );
  }
}

/// 内核配置目标场景。
enum KernelConfigScenario {
  tunDesktop('tun_desktop', '本机 TUN 分流'),
  openwrtRouter('openwrt_router', 'OpenWrt / 旁路由'),
  ruleLite('rule_lite', '轻量规则模式'),
  custom('custom', '自定义方案');

  const KernelConfigScenario(this.id, this.label);

  final String id;
  final String label;

  static KernelConfigScenario fromId(String? id) {
    final normalized = id?.trim().toLowerCase();
    return KernelConfigScenario.values.firstWhere(
      (item) => item.id == normalized,
      orElse: () => KernelConfigScenario.tunDesktop,
    );
  }

  static KernelConfigScenario fromGeneratorScenario(
    GeneratorScenario scenario,
  ) {
    return switch (scenario) {
      GeneratorScenario.tunDesktop => KernelConfigScenario.tunDesktop,
      GeneratorScenario.openwrtRouter => KernelConfigScenario.openwrtRouter,
      GeneratorScenario.ruleLite => KernelConfigScenario.ruleLite,
    };
  }
}

/// 托管配置绑定订阅源的方式。
enum SubscriptionBindingMode {
  allEnabled('all_enabled', '全部已启用订阅'),
  selected('selected', '指定订阅');

  const SubscriptionBindingMode(this.id, this.label);

  final String id;
  final String label;

  static SubscriptionBindingMode fromId(String? id) {
    final normalized = id?.trim().toLowerCase();
    return SubscriptionBindingMode.values.firstWhere(
      (item) => item.id == normalized,
      orElse: () => SubscriptionBindingMode.allEnabled,
    );
  }
}

/// 路由兜底出口策略。
enum KernelFinalPolicy {
  selector('selector', '独立兜底选择器 (final)'),
  proxy('proxy', '默认代理出口'),
  direct('direct', '默认直连 (direct)');

  const KernelFinalPolicy(this.id, this.label);

  final String id;
  final String label;

  /// 独立 final 选择器初始选中代理，按默认代理的顺序生成规则。
  bool get defaultsToProxy => this != KernelFinalPolicy.direct;

  static KernelFinalPolicy fromId(String? id) {
    final normalized = id?.trim().toLowerCase();
    return KernelFinalPolicy.values.firstWhere(
      (item) => item.id == normalized,
      orElse: () => KernelFinalPolicy.selector,
    );
  }

  static KernelFinalPolicy fromGeneratorPolicy(GeneratorFinalPolicy policy) {
    return switch (policy) {
      GeneratorFinalPolicy.selector => KernelFinalPolicy.selector,
      GeneratorFinalPolicy.proxy => KernelFinalPolicy.proxy,
      GeneratorFinalPolicy.direct => KernelFinalPolicy.direct,
    };
  }
}

/// 分流规则数据源。
enum KernelRuleSource {
  builtinOffline('builtin_offline', '内置离线规则（零下载依赖）'),
  srsRuleSets('srs_rule_sets', 'sing-box .srs 官方规则集');

  const KernelRuleSource(this.id, this.label);

  final String id;
  final String label;

  static KernelRuleSource fromId(String? id) {
    final normalized = id?.trim().toLowerCase();
    return KernelRuleSource.values.firstWhere(
      (item) => item.id == normalized,
      orElse: () => KernelRuleSource.builtinOffline,
    );
  }

  static KernelRuleSource fromGeneratorSource(GeneratorRuleSource source) {
    return switch (source) {
      GeneratorRuleSource.builtinOffline => KernelRuleSource.builtinOffline,
      GeneratorRuleSource.srsRuleSets => KernelRuleSource.srsRuleSets,
    };
  }
}

/// 统一的托管自定义策略组模型（融合原 CustomStrategyGroup 与 CustomGeneratorGroup）。
class ManagedStrategyGroup {
  const ManagedStrategyGroup({
    required this.id,
    required this.tag,
    this.type = StrategyGroupType.selector,
    this.members = const <String>[],
    this.includeKeywords = const <String>[],
    this.excludeKeywords = const <String>[],
    this.includeDirect = false,
    this.domainSuffixes = const <String>[],
    this.defaultMember = '',
    this.interruptExistConnections = false,
    this.url = '',
    this.interval = '3m',
    this.tolerance = 50,
    this.enabled = true,
    this.icon = '',
  });

  final String id;
  final String tag;
  final StrategyGroupType type;
  final List<String> members;
  final List<String> includeKeywords;
  final List<String> excludeKeywords;
  final bool includeDirect;
  final List<String> domainSuffixes;
  final String defaultMember;
  final bool interruptExistConnections;
  final String url;
  final String interval;
  final int tolerance;
  final bool enabled;
  final String icon;

  ManagedStrategyGroup copyWith({
    String? id,
    String? tag,
    StrategyGroupType? type,
    List<String>? members,
    List<String>? includeKeywords,
    List<String>? excludeKeywords,
    bool? includeDirect,
    List<String>? domainSuffixes,
    String? defaultMember,
    bool? interruptExistConnections,
    String? url,
    String? interval,
    int? tolerance,
    bool? enabled,
    String? icon,
  }) {
    return ManagedStrategyGroup(
      id: id ?? this.id,
      tag: tag ?? this.tag,
      type: type ?? this.type,
      members: members ?? this.members,
      includeKeywords: includeKeywords ?? this.includeKeywords,
      excludeKeywords: excludeKeywords ?? this.excludeKeywords,
      includeDirect: includeDirect ?? this.includeDirect,
      domainSuffixes: domainSuffixes ?? this.domainSuffixes,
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
    'includeKeywords': includeKeywords,
    'excludeKeywords': excludeKeywords,
    'includeDirect': includeDirect,
    'domainSuffixes': domainSuffixes,
    'defaultMember': defaultMember,
    'interruptExistConnections': interruptExistConnections,
    'url': url,
    'interval': interval,
    'tolerance': tolerance,
    'enabled': enabled,
    if (icon.isNotEmpty) 'icon': icon,
  };

  factory ManagedStrategyGroup.fromJson(Map<String, dynamic> json) {
    final rawTag = (json['tag'] as String?)?.trim() ?? '';
    return ManagedStrategyGroup(
      id: (json['id'] as String?)?.trim().isNotEmpty == true
          ? (json['id'] as String).trim()
          : 'group-${rawTag.isEmpty ? 'custom' : rawTag}',
      tag: rawTag.isEmpty ? '自定义分组' : rawTag,
      type: StrategyGroupType.fromId(json['type'] as String?),
      members: _readStringList(json['members']),
      includeKeywords: _readStringList(
        json['includeKeywords'] ?? json['filterKeywords'],
      ),
      excludeKeywords: _readStringList(json['excludeKeywords']),
      includeDirect: (json['includeDirect'] as bool?) ?? false,
      domainSuffixes: _readStringList(json['domainSuffixes']),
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

  factory ManagedStrategyGroup.fromLegacyStrategyGroup(
    CustomStrategyGroup legacy,
  ) {
    return ManagedStrategyGroup(
      id: legacy.id,
      tag: legacy.tag,
      type: legacy.type,
      members: legacy.members,
      includeKeywords: legacy.filterKeywords,
      defaultMember: legacy.defaultMember,
      interruptExistConnections: legacy.interruptExistConnections,
      url: legacy.url,
      interval: legacy.interval,
      tolerance: legacy.tolerance,
      enabled: legacy.enabled,
      icon: legacy.icon,
    );
  }

  factory ManagedStrategyGroup.fromLegacyGeneratorGroup(
    CustomGeneratorGroup legacy,
  ) {
    return ManagedStrategyGroup(
      id: legacy.id,
      tag: legacy.tag,
      type: legacy.type == GeneratorGroupType.urltest
          ? StrategyGroupType.urltest
          : StrategyGroupType.selector,
      includeKeywords: legacy.includeKeywords,
      excludeKeywords: legacy.excludeKeywords,
      includeDirect: legacy.includeDirect,
      domainSuffixes: legacy.domainSuffixes,
    );
  }
}

/// 节点来源与清洗规范。
class NodeSourceSpec {
  const NodeSourceSpec({
    this.bindingMode = SubscriptionBindingMode.allEnabled,
    this.subscriptionIds = const <String>[],
    this.prefixWithSubscriptionName = false,
    this.includeKeywords = const <String>[],
    this.excludeKeywords = ConfigGeneratorRecipe.defaultNoiseKeywords,
    this.deduplicateNodes = true,
  });

  final SubscriptionBindingMode bindingMode;
  final List<String> subscriptionIds;
  final bool prefixWithSubscriptionName;
  final List<String> includeKeywords;
  final List<String> excludeKeywords;
  final bool deduplicateNodes;

  NodeSourceSpec copyWith({
    SubscriptionBindingMode? bindingMode,
    List<String>? subscriptionIds,
    bool? prefixWithSubscriptionName,
    List<String>? includeKeywords,
    List<String>? excludeKeywords,
    bool? deduplicateNodes,
  }) {
    return NodeSourceSpec(
      bindingMode: bindingMode ?? this.bindingMode,
      subscriptionIds: subscriptionIds ?? this.subscriptionIds,
      prefixWithSubscriptionName:
          prefixWithSubscriptionName ?? this.prefixWithSubscriptionName,
      includeKeywords: includeKeywords ?? this.includeKeywords,
      excludeKeywords: excludeKeywords ?? this.excludeKeywords,
      deduplicateNodes: deduplicateNodes ?? this.deduplicateNodes,
    );
  }

  Map<String, dynamic> toJson() => {
    'bindingMode': bindingMode.id,
    'subscriptionIds': subscriptionIds,
    'prefixWithSubscriptionName': prefixWithSubscriptionName,
    'includeKeywords': includeKeywords,
    'excludeKeywords': excludeKeywords,
    'deduplicateNodes': deduplicateNodes,
  };

  factory NodeSourceSpec.fromJson(Map<String, dynamic> json) {
    return NodeSourceSpec(
      bindingMode: SubscriptionBindingMode.fromId(
        json['bindingMode'] as String?,
      ),
      subscriptionIds: _readStringList(json['subscriptionIds']),
      prefixWithSubscriptionName:
          (json['prefixWithSubscriptionName'] as bool?) ?? false,
      includeKeywords: _readStringList(json['includeKeywords']),
      excludeKeywords: json.containsKey('excludeKeywords')
          ? _readStringList(json['excludeKeywords'])
          : ConfigGeneratorRecipe.defaultNoiseKeywords,
      deduplicateNodes: (json['deduplicateNodes'] as bool?) ?? true,
    );
  }
}

/// 策略组编排规范。
class StrategyGroupSpec {
  const StrategyGroupSpec({
    this.enableAutoGroup = true,
    this.autoTestUrl = '',
    this.autoInterval = '3m',
    this.autoTolerance = 50,
    this.enableRegionGroups = true,
    this.regionGroupType = StrategyGroupType.urltest,
    this.enabledAppGroupIds = ConfigGeneratorRecipe.defaultAppGroupIds,
    this.customGroups = const <ManagedStrategyGroup>[],
    this.finalPolicy = KernelFinalPolicy.selector,
  });

  final bool enableAutoGroup;
  final String autoTestUrl;
  final String autoInterval;
  final int autoTolerance;
  final bool enableRegionGroups;
  final StrategyGroupType regionGroupType;
  final List<String> enabledAppGroupIds;
  final List<ManagedStrategyGroup> customGroups;
  final KernelFinalPolicy finalPolicy;

  StrategyGroupSpec copyWith({
    bool? enableAutoGroup,
    String? autoTestUrl,
    String? autoInterval,
    int? autoTolerance,
    bool? enableRegionGroups,
    StrategyGroupType? regionGroupType,
    List<String>? enabledAppGroupIds,
    List<ManagedStrategyGroup>? customGroups,
    KernelFinalPolicy? finalPolicy,
  }) {
    return StrategyGroupSpec(
      enableAutoGroup: enableAutoGroup ?? this.enableAutoGroup,
      autoTestUrl: autoTestUrl ?? this.autoTestUrl,
      autoInterval: autoInterval ?? this.autoInterval,
      autoTolerance: autoTolerance ?? this.autoTolerance,
      enableRegionGroups: enableRegionGroups ?? this.enableRegionGroups,
      regionGroupType: regionGroupType ?? this.regionGroupType,
      enabledAppGroupIds: enabledAppGroupIds ?? this.enabledAppGroupIds,
      customGroups: customGroups ?? this.customGroups,
      finalPolicy: finalPolicy ?? this.finalPolicy,
    );
  }

  Map<String, dynamic> toJson() => {
    'enableAutoGroup': enableAutoGroup,
    'autoTestUrl': autoTestUrl,
    'autoInterval': autoInterval,
    'autoTolerance': autoTolerance,
    'enableRegionGroups': enableRegionGroups,
    'regionGroupType': regionGroupType.id,
    'enabledAppGroupIds': enabledAppGroupIds,
    'customGroups': customGroups.map((g) => g.toJson()).toList(),
    'finalPolicy': finalPolicy.id,
  };

  factory StrategyGroupSpec.fromJson(Map<String, dynamic> json) {
    final rawCustom = json['customGroups'];
    final customGroups = rawCustom is List
        ? rawCustom
              .whereType<Map>()
              .map(
                (item) => ManagedStrategyGroup.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList()
        : const <ManagedStrategyGroup>[];
    return StrategyGroupSpec(
      enableAutoGroup: (json['enableAutoGroup'] as bool?) ?? true,
      autoTestUrl: (json['autoTestUrl'] as String?) ?? '',
      autoInterval: (json['autoInterval'] as String?)?.trim().isNotEmpty == true
          ? (json['autoInterval'] as String).trim()
          : '3m',
      autoTolerance: (json['autoTolerance'] as num?)?.toInt() ?? 50,
      enableRegionGroups: (json['enableRegionGroups'] as bool?) ?? true,
      regionGroupType: StrategyGroupType.fromId(
        json['regionGroupType'] as String?,
      ),
      enabledAppGroupIds: json.containsKey('enabledAppGroupIds')
          ? _readStringList(json['enabledAppGroupIds'])
          : ConfigGeneratorRecipe.defaultAppGroupIds,
      customGroups: customGroups,
      finalPolicy: KernelFinalPolicy.fromId(json['finalPolicy'] as String?),
    );
  }
}

/// DNS 抽象意图（版本无关）。
class DnsSpec {
  const DnsSpec({
    this.enabled = true,
    this.directUpstream = '223.5.5.5',
    this.remoteUpstream = 'https://1.1.1.1/dns-query',
    this.strategy = 'prefer_ipv4',
    this.enableFakeIp = false,
    this.finalServer = '',
    this.independentCache = true,
    this.customServers = const <CustomDnsServer>[],
    this.rules = const <DnsRule>[],
  });

  final bool enabled;
  final String directUpstream;
  final String remoteUpstream;
  final String strategy;
  final bool enableFakeIp;

  /// 为空时由编译器根据 [StrategyGroupSpec.finalPolicy] 自动推导。
  final String finalServer;
  final bool independentCache;
  final List<CustomDnsServer> customServers;
  final List<DnsRule> rules;

  DnsSpec copyWith({
    bool? enabled,
    String? directUpstream,
    String? remoteUpstream,
    String? strategy,
    bool? enableFakeIp,
    String? finalServer,
    bool? independentCache,
    List<CustomDnsServer>? customServers,
    List<DnsRule>? rules,
  }) {
    return DnsSpec(
      enabled: enabled ?? this.enabled,
      directUpstream: directUpstream ?? this.directUpstream,
      remoteUpstream: remoteUpstream ?? this.remoteUpstream,
      strategy: strategy ?? this.strategy,
      enableFakeIp: enableFakeIp ?? this.enableFakeIp,
      finalServer: finalServer ?? this.finalServer,
      independentCache: independentCache ?? this.independentCache,
      customServers: customServers ?? this.customServers,
      rules: rules ?? this.rules,
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'directUpstream': directUpstream,
    'remoteUpstream': remoteUpstream,
    'strategy': strategy,
    'enableFakeIp': enableFakeIp,
    'finalServer': finalServer,
    'independentCache': independentCache,
    'customServers': customServers.map((s) => s.toJson()).toList(),
    'rules': rules.map((r) => r.toJson()).toList(),
  };

  factory DnsSpec.fromJson(Map<String, dynamic> json) {
    final rawServers = json['customServers'];
    final customServers = rawServers is List
        ? rawServers
              .whereType<Map>()
              .map(
                (item) =>
                    CustomDnsServer.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList()
        : const <CustomDnsServer>[];
    final rawRules = json['rules'];
    final rules = rawRules is List
        ? rawRules
              .whereType<Map>()
              .map((item) => DnsRule.fromJson(Map<String, dynamic>.from(item)))
              .toList()
        : const <DnsRule>[];
    return DnsSpec(
      enabled: (json['enabled'] as bool?) ?? true,
      directUpstream:
          (json['directUpstream'] as String?)?.trim().isNotEmpty == true
          ? (json['directUpstream'] as String).trim()
          : '223.5.5.5',
      remoteUpstream:
          (json['remoteUpstream'] as String?)?.trim().isNotEmpty == true
          ? (json['remoteUpstream'] as String).trim()
          : 'https://1.1.1.1/dns-query',
      strategy: (json['strategy'] as String?)?.trim().isNotEmpty == true
          ? (json['strategy'] as String).trim()
          : 'prefer_ipv4',
      enableFakeIp: (json['enableFakeIp'] as bool?) ?? false,
      finalServer: (json['finalServer'] as String?) ?? '',
      independentCache: (json['independentCache'] as bool?) ?? true,
      customServers: customServers,
      rules: rules,
    );
  }
}

/// 路由与规则集抽象意图（版本无关）。
class RouteSpec {
  const RouteSpec({
    this.ruleSource = KernelRuleSource.builtinOffline,
    this.bypassLanAndChina = true,
    this.blockAds = false,
    this.finalOutbound = '',
    this.autoDetectInterface = true,
    this.findProcess = false,
    this.overrideAndroidVpn = false,
    this.defaultInterface = '',
    this.defaultMark = 0,
    this.defaultDomainResolver = '',
    this.defaultNetworkStrategy = '',
    this.defaultNetworkType = const <String>[],
    this.defaultFallbackNetworkType = const <String>[],
    this.defaultFallbackDelay = '',
    this.rules = const <RouteRule>[],
    this.ruleSets = const <RouteRuleSetEntry>[],
  });

  final KernelRuleSource ruleSource;
  final bool bypassLanAndChina;
  final bool blockAds;

  /// 为空时由编译器按 [StrategyGroupSpec.finalPolicy] 推导。
  final String finalOutbound;
  final bool autoDetectInterface;
  final bool findProcess;
  final bool overrideAndroidVpn;
  final String defaultInterface;
  final int defaultMark;
  final String defaultDomainResolver;
  final String defaultNetworkStrategy;
  final List<String> defaultNetworkType;
  final List<String> defaultFallbackNetworkType;
  final String defaultFallbackDelay;
  final List<RouteRule> rules;
  final List<RouteRuleSetEntry> ruleSets;

  RouteSpec copyWith({
    KernelRuleSource? ruleSource,
    bool? bypassLanAndChina,
    bool? blockAds,
    String? finalOutbound,
    bool? autoDetectInterface,
    bool? findProcess,
    bool? overrideAndroidVpn,
    String? defaultInterface,
    int? defaultMark,
    String? defaultDomainResolver,
    String? defaultNetworkStrategy,
    List<String>? defaultNetworkType,
    List<String>? defaultFallbackNetworkType,
    String? defaultFallbackDelay,
    List<RouteRule>? rules,
    List<RouteRuleSetEntry>? ruleSets,
  }) {
    return RouteSpec(
      ruleSource: ruleSource ?? this.ruleSource,
      bypassLanAndChina: bypassLanAndChina ?? this.bypassLanAndChina,
      blockAds: blockAds ?? this.blockAds,
      finalOutbound: finalOutbound ?? this.finalOutbound,
      autoDetectInterface: autoDetectInterface ?? this.autoDetectInterface,
      findProcess: findProcess ?? this.findProcess,
      overrideAndroidVpn: overrideAndroidVpn ?? this.overrideAndroidVpn,
      defaultInterface: defaultInterface ?? this.defaultInterface,
      defaultMark: defaultMark ?? this.defaultMark,
      defaultDomainResolver:
          defaultDomainResolver ?? this.defaultDomainResolver,
      defaultNetworkStrategy:
          defaultNetworkStrategy ?? this.defaultNetworkStrategy,
      defaultNetworkType: defaultNetworkType ?? this.defaultNetworkType,
      defaultFallbackNetworkType:
          defaultFallbackNetworkType ?? this.defaultFallbackNetworkType,
      defaultFallbackDelay: defaultFallbackDelay ?? this.defaultFallbackDelay,
      rules: rules ?? this.rules,
      ruleSets: ruleSets ?? this.ruleSets,
    );
  }

  Map<String, dynamic> toJson() => {
    'ruleSource': ruleSource.id,
    'bypassLanAndChina': bypassLanAndChina,
    'blockAds': blockAds,
    'finalOutbound': finalOutbound,
    'autoDetectInterface': autoDetectInterface,
    'findProcess': findProcess,
    'overrideAndroidVpn': overrideAndroidVpn,
    'defaultInterface': defaultInterface,
    'defaultMark': defaultMark,
    'defaultDomainResolver': defaultDomainResolver,
    'defaultNetworkStrategy': defaultNetworkStrategy,
    'defaultNetworkType': defaultNetworkType,
    'defaultFallbackNetworkType': defaultFallbackNetworkType,
    'defaultFallbackDelay': defaultFallbackDelay,
    'rules': rules.map((r) => r.toJson()).toList(),
    'ruleSets': ruleSets.map((r) => r.toJson()).toList(),
  };

  factory RouteSpec.fromJson(Map<String, dynamic> json) {
    final rawRules = json['rules'];
    final rules = rawRules is List
        ? rawRules
              .whereType<Map>()
              .map(
                (item) => RouteRule.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList()
        : const <RouteRule>[];
    final rawRuleSets = json['ruleSets'];
    final ruleSets = rawRuleSets is List
        ? rawRuleSets
              .whereType<Map>()
              .map(
                (item) =>
                    RouteRuleSetEntry.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList()
        : const <RouteRuleSetEntry>[];
    return RouteSpec(
      ruleSource: KernelRuleSource.fromId(json['ruleSource'] as String?),
      bypassLanAndChina: (json['bypassLanAndChina'] as bool?) ?? true,
      blockAds: (json['blockAds'] as bool?) ?? false,
      finalOutbound: (json['finalOutbound'] as String?) ?? '',
      autoDetectInterface: (json['autoDetectInterface'] as bool?) ?? true,
      findProcess: (json['findProcess'] as bool?) ?? false,
      overrideAndroidVpn: (json['overrideAndroidVpn'] as bool?) ?? false,
      defaultInterface: (json['defaultInterface'] as String?) ?? '',
      defaultMark: (json['defaultMark'] as num?)?.toInt() ?? 0,
      defaultDomainResolver: (json['defaultDomainResolver'] as String?) ?? '',
      defaultNetworkStrategy: (json['defaultNetworkStrategy'] as String?) ?? '',
      defaultNetworkType: _readStringList(json['defaultNetworkType']),
      defaultFallbackNetworkType: _readStringList(
        json['defaultFallbackNetworkType'],
      ),
      defaultFallbackDelay: (json['defaultFallbackDelay'] as String?) ?? '',
      rules: rules,
      ruleSets: ruleSets,
    );
  }
}

/// 方案级入站与控制面覆写（默认关闭，本机运行继承 DeviceRuntimeSettings；
/// OpenWrt / 旁路由方案开启后独立指定监听地址、TUN 与面板参数）。
class InboundOverrideSpec {
  const InboundOverrideSpec({
    this.enabled = false,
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
  });

  final bool enabled;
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

  InboundOverrideSpec copyWith({
    bool? enabled,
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
  }) {
    return InboundOverrideSpec(
      enabled: enabled ?? this.enabled,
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
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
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
  };

  factory InboundOverrideSpec.fromJson(Map<String, dynamic> json) {
    return InboundOverrideSpec(
      enabled: (json['enabled'] as bool?) ?? false,
      enableMixedInbound: (json['enableMixedInbound'] as bool?) ?? true,
      mixedListen: (json['mixedListen'] as String?) ?? '127.0.0.1',
      mixedPort: (json['mixedPort'] as num?)?.toInt() ?? 7890,
      enableTunInbound: (json['enableTunInbound'] as bool?) ?? true,
      tunStack: (json['tunStack'] as String?) ?? 'mixed',
      tunMtu: (json['tunMtu'] as num?)?.toInt() ?? 9000,
      tunAutoRoute: (json['tunAutoRoute'] as bool?) ?? true,
      tunStrictRoute: (json['tunStrictRoute'] as bool?) ?? true,
      enableIpv6: (json['enableIpv6'] as bool?) ?? false,
      clashApiListen: (json['clashApiListen'] as String?) ?? '127.0.0.1:19090',
      clashApiSecret: (json['clashApiSecret'] as String?) ?? '',
      clashApiDefaultMode: (json['clashApiDefaultMode'] as String?) ?? 'rule',
      clashApiExternalUi: (json['clashApiExternalUi'] as String?) ?? '',
    );
  }
}

/// 托管模式内核配置规范。
class ManagedKernelSpec {
  const ManagedKernelSpec({
    this.nodeSource = const NodeSourceSpec(),
    this.strategyGroups = const StrategyGroupSpec(),
    this.dns = const DnsSpec(),
    this.route = const RouteSpec(),
    this.inboundOverride = const InboundOverrideSpec(),
    this.overrides = const <String, dynamic>{},
  });

  final NodeSourceSpec nodeSource;
  final StrategyGroupSpec strategyGroups;
  final DnsSpec dns;
  final RouteSpec route;
  final InboundOverrideSpec inboundOverride;

  /// 用户显式指定的 JSON Merge Patch，在编译末尾应用。
  final Map<String, dynamic> overrides;

  ManagedKernelSpec copyWith({
    NodeSourceSpec? nodeSource,
    StrategyGroupSpec? strategyGroups,
    DnsSpec? dns,
    RouteSpec? route,
    InboundOverrideSpec? inboundOverride,
    Map<String, dynamic>? overrides,
  }) {
    return ManagedKernelSpec(
      nodeSource: nodeSource ?? this.nodeSource,
      strategyGroups: strategyGroups ?? this.strategyGroups,
      dns: dns ?? this.dns,
      route: route ?? this.route,
      inboundOverride: inboundOverride ?? this.inboundOverride,
      overrides: overrides ?? this.overrides,
    );
  }

  Map<String, dynamic> toJson() => {
    'nodeSource': nodeSource.toJson(),
    'strategyGroups': strategyGroups.toJson(),
    'dns': dns.toJson(),
    'route': route.toJson(),
    'inboundOverride': inboundOverride.toJson(),
    'overrides': overrides,
  };

  factory ManagedKernelSpec.fromJson(Map<String, dynamic> json) {
    final rawOverrides = json['overrides'];
    return ManagedKernelSpec(
      nodeSource: json['nodeSource'] is Map
          ? NodeSourceSpec.fromJson(
              Map<String, dynamic>.from(json['nodeSource'] as Map),
            )
          : const NodeSourceSpec(),
      strategyGroups: json['strategyGroups'] is Map
          ? StrategyGroupSpec.fromJson(
              Map<String, dynamic>.from(json['strategyGroups'] as Map),
            )
          : const StrategyGroupSpec(),
      dns: json['dns'] is Map
          ? DnsSpec.fromJson(Map<String, dynamic>.from(json['dns'] as Map))
          : const DnsSpec(),
      route: json['route'] is Map
          ? RouteSpec.fromJson(Map<String, dynamic>.from(json['route'] as Map))
          : const RouteSpec(),
      inboundOverride: json['inboundOverride'] is Map
          ? InboundOverrideSpec.fromJson(
              Map<String, dynamic>.from(json['inboundOverride'] as Map),
            )
          : const InboundOverrideSpec(),
      overrides: rawOverrides is Map
          ? Map<String, dynamic>.from(rawOverrides)
          : const <String, dynamic>{},
    );
  }
}

/// 原生直通配置规范：保留完整 sing-box JSON，不做 UI 反向推导或 DNS/路由混合叠加。
class RawKernelSpec {
  const RawKernelSpec({
    this.rawJson = '',
    this.sourceUrl = '',
    this.takeoverLocalInbounds = true,
  });

  final String rawJson;
  final String sourceUrl;

  /// 开启时按本机 [DeviceRuntimeSettings] 接管 Mixed/TUN 入站；关闭时按原文入站运行。
  final bool takeoverLocalInbounds;

  bool get hasSourceUrl => sourceUrl.trim().isNotEmpty;

  RawKernelSpec copyWith({
    String? rawJson,
    String? sourceUrl,
    bool? takeoverLocalInbounds,
  }) {
    return RawKernelSpec(
      rawJson: rawJson ?? this.rawJson,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      takeoverLocalInbounds:
          takeoverLocalInbounds ?? this.takeoverLocalInbounds,
    );
  }

  Map<String, dynamic> toJson() => {
    'rawJson': rawJson,
    'sourceUrl': sourceUrl,
    'takeoverLocalInbounds': takeoverLocalInbounds,
  };

  factory RawKernelSpec.fromJson(Map<String, dynamic> json) {
    return RawKernelSpec(
      rawJson: (json['rawJson'] as String?) ?? '',
      sourceUrl: (json['sourceUrl'] as String?) ?? '',
      takeoverLocalInbounds: (json['takeoverLocalInbounds'] as bool?) ?? true,
    );
  }
}

/// 可持久化、可多套切换的 Meridian 内核配置方案。
class KernelConfig {
  const KernelConfig({
    required this.id,
    required this.name,
    this.description = '',
    this.isBuiltIn = false,
    this.mode = KernelConfigMode.managed,
    this.scenario = KernelConfigScenario.tunDesktop,
    required this.updatedAt,
    this.selectedOutboundsByGroup = const <String, String>{},
    this.managed = const ManagedKernelSpec(),
    this.raw = const RawKernelSpec(),
  });

  final String id;
  final String name;
  final String description;
  final bool isBuiltIn;
  final KernelConfigMode mode;
  final KernelConfigScenario scenario;
  final DateTime updatedAt;
  final Map<String, String> selectedOutboundsByGroup;
  final ManagedKernelSpec managed;
  final RawKernelSpec raw;

  bool get isManaged => mode == KernelConfigMode.managed;
  bool get isRawPassthrough => mode == KernelConfigMode.rawPassthrough;

  String? selectedOutboundForGroup(String groupName) {
    final saved = selectedOutboundsByGroup[groupName];
    return saved != null && saved.isNotEmpty ? saved : null;
  }

  KernelConfig copyWith({
    String? id,
    String? name,
    String? description,
    bool? isBuiltIn,
    KernelConfigMode? mode,
    KernelConfigScenario? scenario,
    DateTime? updatedAt,
    Map<String, String>? selectedOutboundsByGroup,
    ManagedKernelSpec? managed,
    RawKernelSpec? raw,
  }) {
    return KernelConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      isBuiltIn: isBuiltIn ?? this.isBuiltIn,
      mode: mode ?? this.mode,
      scenario: scenario ?? this.scenario,
      updatedAt: updatedAt ?? this.updatedAt,
      selectedOutboundsByGroup:
          selectedOutboundsByGroup ?? this.selectedOutboundsByGroup,
      managed: managed ?? this.managed,
      raw: raw ?? this.raw,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'isBuiltIn': isBuiltIn,
    'mode': mode.id,
    'scenario': scenario.id,
    'updatedAt': updatedAt.toIso8601String(),
    'selectedOutboundsByGroup': selectedOutboundsByGroup,
    'managed': managed.toJson(),
    'raw': raw.toJson(),
  };

  factory KernelConfig.fromJson(Map<String, dynamic> json) {
    final selectedRaw = json['selectedOutboundsByGroup'];
    final selected = <String, String>{};
    if (selectedRaw is Map) {
      for (final entry in selectedRaw.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String &&
            key.isNotEmpty &&
            value is String &&
            value.isNotEmpty) {
          selected[key] = value;
        }
      }
    }
    return KernelConfig(
      id: (json['id'] as String?)?.trim().isNotEmpty == true
          ? (json['id'] as String).trim()
          : 'kernel-default',
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? (json['name'] as String).trim()
          : '默认内核配置',
      description: (json['description'] as String?) ?? '',
      isBuiltIn: (json['isBuiltIn'] as bool?) ?? false,
      mode: KernelConfigMode.fromId(json['mode'] as String?),
      scenario: KernelConfigScenario.fromId(json['scenario'] as String?),
      updatedAt:
          DateTime.tryParse((json['updatedAt'] as String?) ?? '') ??
          DateTime.now(),
      selectedOutboundsByGroup: selected,
      managed: json['managed'] is Map
          ? ManagedKernelSpec.fromJson(
              Map<String, dynamic>.from(json['managed'] as Map),
            )
          : const ManagedKernelSpec(),
      raw: json['raw'] is Map
          ? RawKernelSpec.fromJson(
              Map<String, dynamic>.from(json['raw'] as Map),
            )
          : const RawKernelSpec(),
    );
  }

  /// 将旧版 [ConfigGeneratorRecipe] 转换为新版托管 [KernelConfig]。
  factory KernelConfig.fromLegacyRecipe(
    ConfigGeneratorRecipe recipe, {
    DateTime? updatedAt,
  }) {
    final bindingMode = recipe.usesAllProfiles || recipe.usesActiveProfile
        ? SubscriptionBindingMode.allEnabled
        : SubscriptionBindingMode.selected;
    final selectedIds = bindingMode == SubscriptionBindingMode.selected
        ? recipe.profileIds
              .where((id) => id != ConfigGeneratorRecipe.allProfilesToken)
              .toList()
        : const <String>[];
    final overrideInbound = recipe.scenario == GeneratorScenario.openwrtRouter;
    return KernelConfig(
      id: recipe.id,
      name: recipe.name,
      description: recipe.description,
      isBuiltIn: recipe.isBuiltIn,
      mode: KernelConfigMode.managed,
      scenario: KernelConfigScenario.fromGeneratorScenario(recipe.scenario),
      updatedAt: updatedAt ?? DateTime.now(),
      managed: ManagedKernelSpec(
        nodeSource: NodeSourceSpec(
          bindingMode: bindingMode,
          subscriptionIds: selectedIds,
          prefixWithSubscriptionName: recipe.prefixWithProfileName,
          includeKeywords: recipe.includeKeywords,
          excludeKeywords: recipe.excludeKeywords,
          deduplicateNodes: recipe.deduplicateNodes,
        ),
        strategyGroups: StrategyGroupSpec(
          enableAutoGroup: recipe.enableAutoGroup,
          autoTestUrl: recipe.autoTestUrl,
          autoInterval: recipe.autoInterval,
          autoTolerance: recipe.autoTolerance,
          enableRegionGroups: recipe.enableRegionGroups,
          regionGroupType: recipe.regionGroupType == GeneratorGroupType.selector
              ? StrategyGroupType.selector
              : StrategyGroupType.urltest,
          enabledAppGroupIds: recipe.enabledAppGroupIds,
          customGroups: [
            for (final group in recipe.customGroups)
              ManagedStrategyGroup.fromLegacyGeneratorGroup(group),
          ],
          finalPolicy: KernelFinalPolicy.fromGeneratorPolicy(
            recipe.finalPolicy,
          ),
        ),
        dns: DnsSpec(
          enabled: recipe.enableDns,
          directUpstream: recipe.directDns,
          remoteUpstream: recipe.remoteDns,
          strategy: recipe.dnsStrategy,
          enableFakeIp: recipe.enableFakeIp,
        ),
        route: RouteSpec(
          ruleSource: KernelRuleSource.fromGeneratorSource(recipe.ruleSource),
          bypassLanAndChina: recipe.bypassLanAndChina,
          blockAds: recipe.blockAds,
        ),
        inboundOverride: InboundOverrideSpec(
          enabled: overrideInbound,
          enableMixedInbound: recipe.enableMixedInbound,
          mixedListen: recipe.mixedListen,
          mixedPort: recipe.mixedPort,
          enableTunInbound: recipe.enableTunInbound,
          tunStack: recipe.tunStack,
          tunMtu: recipe.tunMtu,
          tunAutoRoute: recipe.tunAutoRoute,
          tunStrictRoute: recipe.tunStrictRoute,
          enableIpv6: recipe.enableIpv6,
          clashApiListen: recipe.clashApiListen,
          clashApiSecret: recipe.clashApiSecret,
          clashApiDefaultMode: recipe.clashApiDefaultMode,
          clashApiExternalUi: recipe.clashApiExternalUi,
        ),
        overrides: recipe.overrides,
      ),
    );
  }

  /// 从旧版 [AppSettings] 中提取 DNS / 路由 / 自定义策略组构成托管默认配置。
  factory KernelConfig.fromLegacyAppSettings(
    AppSettings settings, {
    String id = KernelConfigCatalog.defaultManagedId,
    String name = '我的默认配置',
    String description = '由旧版路由与 DNS 设置自动迁移，绑定全部已启用订阅。',
    Map<String, String> selectedOutboundsByGroup = const <String, String>{},
    DateTime? updatedAt,
  }) {
    final finalPolicy = settings.routeFinal == 'direct'
        ? KernelFinalPolicy.direct
        : KernelFinalPolicy.proxy;
    return KernelConfig(
      id: id,
      name: name,
      description: description,
      isBuiltIn: false,
      mode: KernelConfigMode.managed,
      scenario: KernelConfigScenario.ruleLite,
      updatedAt: updatedAt ?? DateTime.now(),
      selectedOutboundsByGroup: selectedOutboundsByGroup,
      managed: ManagedKernelSpec(
        nodeSource: const NodeSourceSpec(
          bindingMode: SubscriptionBindingMode.allEnabled,
        ),
        strategyGroups: StrategyGroupSpec(
          enableAutoGroup: true,
          enableRegionGroups: false,
          enabledAppGroupIds: const <String>[],
          customGroups: [
            for (final group in settings.customStrategyGroups)
              ManagedStrategyGroup.fromLegacyStrategyGroup(group),
          ],
          finalPolicy: finalPolicy,
        ),
        dns: DnsSpec(
          enabled: settings.dnsEnabled,
          directUpstream: settings.directDns,
          remoteUpstream: settings.remoteDns,
          finalServer: settings.dnsFinal,
          independentCache: settings.dnsIndependentCache,
          customServers: settings.customDnsServers,
          rules: _stripDefaultDnsRules(settings.dnsRules),
        ),
        route: RouteSpec(
          ruleSource: settings.routeRuleSets.isNotEmpty
              ? KernelRuleSource.srsRuleSets
              : KernelRuleSource.builtinOffline,
          bypassLanAndChina: settings.bypassLanAndChina,
          finalOutbound: settings.routeFinal == 'proxy'
              ? ''
              : settings.routeFinal,
          autoDetectInterface: settings.routeAutoDetectInterface,
          findProcess: settings.routeFindProcess,
          overrideAndroidVpn: settings.routeOverrideAndroidVpn,
          defaultInterface: settings.routeDefaultInterface,
          defaultMark: settings.routeDefaultMark,
          defaultDomainResolver: settings.routeDefaultDomainResolver,
          defaultNetworkStrategy: settings.routeDefaultNetworkStrategy,
          defaultNetworkType: settings.routeDefaultNetworkType,
          defaultFallbackNetworkType: settings.routeDefaultFallbackNetworkType,
          defaultFallbackDelay: settings.routeDefaultFallbackDelay,
          rules: _stripDefaultRouteRules(settings.routeRules),
          ruleSets: settings.routeRuleSets,
        ),
      ),
    );
  }
}

/// 内置内核配置方案目录。
class KernelConfigCatalog {
  static const String defaultManagedId = 'builtin-tun-desktop';
  static const String ruleLiteId = 'builtin-rule-lite';
  static const String openwrtRouterId = 'builtin-openwrt-router';

  static List<KernelConfig> builtIns({DateTime? timestamp}) {
    final now = timestamp ?? DateTime.fromMillisecondsSinceEpoch(0);
    return <KernelConfig>[
      KernelConfig(
        id: defaultManagedId,
        name: '本机 TUN 分流',
        description: '默认托管方案：全部已启用订阅自动地区/应用分组，继承本机端口与 TUN 设置。',
        isBuiltIn: true,
        mode: KernelConfigMode.managed,
        scenario: KernelConfigScenario.tunDesktop,
        updatedAt: now,
        managed: const ManagedKernelSpec(
          nodeSource: NodeSourceSpec(
            bindingMode: SubscriptionBindingMode.allEnabled,
          ),
          strategyGroups: StrategyGroupSpec(
            enableAutoGroup: true,
            enableRegionGroups: true,
            enabledAppGroupIds: ConfigGeneratorRecipe.defaultAppGroupIds,
            finalPolicy: KernelFinalPolicy.selector,
          ),
          dns: DnsSpec(enabled: true, enableFakeIp: false),
          route: RouteSpec(
            ruleSource: KernelRuleSource.builtinOffline,
            bypassLanAndChina: true,
            blockAds: false,
          ),
          inboundOverride: InboundOverrideSpec(enabled: false),
        ),
      ),
      KernelConfig(
        id: ruleLiteId,
        name: '轻量规则模式',
        description: '精简策略组（仅保留 proxy + auto），适合低资源设备或纯代理快速切换。',
        isBuiltIn: true,
        mode: KernelConfigMode.managed,
        scenario: KernelConfigScenario.ruleLite,
        updatedAt: now,
        managed: const ManagedKernelSpec(
          nodeSource: NodeSourceSpec(
            bindingMode: SubscriptionBindingMode.allEnabled,
          ),
          strategyGroups: StrategyGroupSpec(
            enableAutoGroup: true,
            enableRegionGroups: false,
            enabledAppGroupIds: <String>[],
            finalPolicy: KernelFinalPolicy.proxy,
          ),
          dns: DnsSpec(enabled: true, enableFakeIp: false),
          route: RouteSpec(
            ruleSource: KernelRuleSource.builtinOffline,
            bypassLanAndChina: true,
            blockAds: false,
          ),
          inboundOverride: InboundOverrideSpec(enabled: false),
        ),
      ),
      KernelConfig(
        id: openwrtRouterId,
        name: 'OpenWrt / 旁路由',
        description: '面向路由器部署：启用 LAN 监听、FakeIP 与外部面板，独立于本机端口设置。',
        isBuiltIn: true,
        mode: KernelConfigMode.managed,
        scenario: KernelConfigScenario.openwrtRouter,
        updatedAt: now,
        managed: const ManagedKernelSpec(
          nodeSource: NodeSourceSpec(
            bindingMode: SubscriptionBindingMode.allEnabled,
          ),
          strategyGroups: StrategyGroupSpec(
            enableAutoGroup: true,
            enableRegionGroups: true,
            enabledAppGroupIds: ConfigGeneratorRecipe.defaultAppGroupIds,
            finalPolicy: KernelFinalPolicy.selector,
          ),
          dns: DnsSpec(enabled: true, enableFakeIp: true),
          route: RouteSpec(
            ruleSource: KernelRuleSource.srsRuleSets,
            bypassLanAndChina: true,
            blockAds: true,
          ),
          inboundOverride: InboundOverrideSpec(
            enabled: true,
            enableMixedInbound: true,
            mixedListen: '0.0.0.0',
            mixedPort: 7890,
            enableTunInbound: true,
            tunStack: 'mixed',
            tunMtu: 9000,
            tunAutoRoute: true,
            tunStrictRoute: true,
            clashApiListen: '0.0.0.0:9090',
            clashApiExternalUi: 'ui',
          ),
        ),
      ),
    ];
  }
}

List<String> _readStringList(Object? raw) {
  if (raw is! List) return const <String>[];
  return <String>[
    for (final item in raw)
      if ('$item'.trim().isNotEmpty) '$item'.trim(),
  ];
}

List<DnsRule> _stripDefaultDnsRules(List<DnsRule> rules) {
  final defaults = <String, Map<String, dynamic>>{
    for (final r in DnsRouteDefaults.defaultDnsRules) r.id: r.toJson(),
  };
  return <DnsRule>[
    for (final rule in rules)
      if (!_sameJsonMap(defaults[rule.id], rule.toJson())) rule,
  ];
}

List<RouteRule> _stripDefaultRouteRules(List<RouteRule> rules) {
  final defaults = <String, Map<String, dynamic>>{
    for (final r in DnsRouteDefaults.defaultRouteRules) r.id: r.toJson(),
  };
  return <RouteRule>[
    for (final rule in rules)
      if (!_sameJsonMap(defaults[rule.id], rule.toJson())) rule,
  ];
}

bool _sameJsonMap(Map<String, dynamic>? a, Map<String, dynamic> b) {
  if (a == null || a.length != b.length) return false;
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key)) return false;
    if ('${entry.value}' != '${b[entry.key]}') return false;
  }
  return true;
}
