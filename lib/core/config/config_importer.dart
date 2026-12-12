// 从 sing-box 配置反向推导「路由与 DNS」页的 GUI 设置。
//
// 背景：AppSettings.overrideProfileDns / overrideProfileRoute 关闭（默认）时，
// 配置文件是运行
// 时的唯一真源，GUI 必须把它读出来展示，而不是让用户对着一份和实际运行
// 不一致的设置。本文件是这条「配置 → 设置」方向的单一实现。
//
// 设计约束：
//   * 纯 Dart，不 import Flutter；
//   * 只写 DNS / 路由相关字段，端口、TUN、引擎偏好一律不动；
//   * 无法用 DnsRule / RouteRule 表达的规则不丢弃，收集到
//     `unsupportedDnsRules` / `unsupportedRouteRules`，运行时原样保留；
//   * 导入配置里的真实出站 / DNS server tag 写回 AppSettings 的
//     `routeProxyOutboundTag` 等字段，避免用户一保存就写出悬空的
//     `outbound: proxy`；
//   * **只记 tag，不动 `remoteDns` / `directDns`**。这两个字段是「生成配置」
//     的输入，属于用户手填的值。若导入时按配置文件回写，用户原本填的地址就
//     被别人的配置冲掉，而且切回不带 raw JSON 的配置时也没有任何地方能把它
//     还原回来——只会留下一份没人认识、却被用来生成配置的脏值。混合模式下
//     界面要展示实际生效的服务器地址时，请用 [dnsServerAddressForTag] 直接
//     从运行配置里读，而不是把它写进设置。

import '../models/app_settings.dart';
import '../models/dns_route_options.dart';
import 'config_policy.dart';
import 'dns_route_builder.dart';
import 'dynamic_rule_parser.dart';

/// 反向导入的结果。
class ConfigImportResult {
  const ConfigImportResult({
    required this.settings,
    this.unsupportedDnsRules = const [],
    this.unsupportedRouteRules = const [],
    this.notes = const [],
  });

  /// 导入后的设置：DNS / 路由相关字段来自配置文件，其余字段沿用 [base]。
  final AppSettings settings;

  /// 无法用 [DnsRule] 表达、因此不在界面中展示的 DNS 规则（原样保留的
  /// sing-box 规则条目）。非空时 UI 需要提示用户这些规则不可编辑。
  final List<Map<String, dynamic>> unsupportedDnsRules;

  /// 同上，路由规则。
  final List<Map<String, dynamic>> unsupportedRouteRules;

  /// 导入过程中的说明（例如「配置没有 dns 块」）。
  final List<String> notes;
}

/// DNS 规则里 [DnsRule] 能表达的全部字段（匹配项 + 动作参数）。
///
/// 不在集合里的键（例如逻辑规则的 `type`、`interface_address`）会让整条
/// 规则进入 `unsupportedDnsRules`，运行时原样保留。
const Set<String> _dnsRuleKeys = {
  // 域名
  'domain',
  'domain_suffix',
  'domain_keyword',
  'domain_regex',
  // 查询与协议
  'query_type',
  'ip_version',
  'network',
  'protocol',
  // 来源 / 目标 IP 与端口
  'source_ip_cidr',
  'ip_cidr',
  'source_ip_is_private',
  'ip_is_private',
  'ip_accept_any',
  'source_port',
  'port',
  'source_port_range',
  'port_range',
  // 入站、进程与环境
  'inbound',
  'process_name',
  'process_path',
  'process_path_regex',
  'package_name',
  'auth_user',
  'network_type',
  'network_is_expensive',
  'network_is_constrained',
  'wifi_ssid',
  'wifi_bssid',
  // 其他匹配
  'clash_mode',
  'rule_set',
  'rule_set_ip_cidr_match_source',
  'invert',
  // 动作
  'server',
  'action',
  'strategy',
  'disable_cache',
  'disable_optimistic_cache',
  'rewrite_ttl',
  'client_subnet',
  'method',
  'no_drop',
  'rcode',
  'answer',
};

/// 路由规则里 [RouteRule] 能表达的全部字段（匹配项 + 7 种动作参数）。
const Set<String> _routeRuleKeys = {
  // 域名
  'domain',
  'domain_suffix',
  'domain_keyword',
  'domain_regex',
  // IP 与端口
  'ip_version',
  'ip_cidr',
  'source_ip_cidr',
  'ip_is_private',
  'source_ip_is_private',
  'ip_accept_any',
  'port',
  'source_port',
  'port_range',
  'source_port_range',
  // 网络 / 协议 / 入站
  'network',
  'protocol',
  'inbound',
  'client',
  'auth_user',
  // 进程与环境
  'process_name',
  'process_path',
  'process_path_regex',
  'package_name',
  'network_type',
  'network_is_expensive',
  'network_is_constrained',
  'wifi_ssid',
  'wifi_bssid',
  'clash_mode',
  'rule_set',
  'rule_set_ip_cidr_match_source',
  'invert',
  'geoip',
  // 动作
  'action',
  'outbound',
  'override_address',
  'override_port',
  'udp_disable_domain_unmapping',
  'udp_connect',
  'udp_timeout',
  'tls_fragment',
  'tls_record_fragment',
  'method',
  'no_drop',
  'sniffer',
  'timeout',
  'server',
  'strategy',
  'disable_cache',
  'rewrite_ttl',
  'client_subnet',
};

/// 从 [config] 推导 DNS / 路由设置，以 [base] 为底（其余字段保持不变）。
ConfigImportResult importDnsRouteFromConfig(
  Map<String, dynamic> config,
  AppSettings base, {
  bool preserveUserRuleSets = true,
}) {
  final notes = <String>[];
  final unsupportedDnsRules = <Map<String, dynamic>>[];
  final unsupportedRouteRules = <Map<String, dynamic>>[];

  final outbounds = _mapList(config['outbounds']);
  final outboundTypes = <String, String>{
    for (final outbound in outbounds)
      if (outbound['tag'] is String)
        outbound['tag'] as String: '${outbound['type'] ?? ''}',
  };

  final directOutboundTag = resolveProfileDirectOutbound(outbounds);
  final proxyOutboundTag = resolveProfileProxyOutbound(outbounds);
  final hasNodes = proxyOutboundTag != null;

  // 导入即「以配置文件为准」：覆盖开关必须关闭，否则用户一保存就会把
  // 刚导入的规则整体替换掉。
  var settings = base.copyWith(
    overrideProfileDns: false,
    overrideProfileRoute: false,
  );

  // ---------------------------------------------------------------------
  // DNS servers
  // ---------------------------------------------------------------------
  final dnsRaw = config['dns'];
  final dnsMap = dnsRaw is Map ? Map<String, dynamic>.from(dnsRaw) : null;
  var directDnsTag = AppSettings.defaultDnsDirectServerTag;
  var remoteDnsTag = AppSettings.defaultDnsRemoteServerTag;
  var localDnsTag = AppSettings.defaultDnsLocalServerTag;
  // 归不进 direct / remote / local 三角色的服务器不能丢：它们是用户在配置
  // 里真实定义、规则可能引用的服务器。统一收进自定义服务器列表，界面上
  // 可以查看、启用/禁用与编辑。
  final customDnsServers = <CustomDnsServer>[];

  if (dnsMap == null) {
    settings = settings.copyWith(
      dnsEnabled: false,
      customDnsServers: const [],
    );
    notes.add('配置文件没有 dns 块，已关闭自定义 DNS');
  } else {
    for (final server in _mapList(dnsMap['servers'])) {
      final tag = (server['tag'] as String?)?.trim() ?? '';
      final type = (server['type'] as String? ?? 'udp').toLowerCase();
      final role = _dnsRole(
        tag: tag,
        type: type,
        detour: server['detour'] as String?,
        outboundTypes: outboundTypes,
      );
      if (role == null) {
        if (tag.isEmpty) {
          notes.add('DNS 服务器缺少 tag，已忽略');
          continue;
        }
        customDnsServers.add(
          _customDnsServerFromMap(server, customDnsServers.length + 1),
        );
        continue;
      }
      switch (role) {
        case _DnsRole.direct:
          directDnsTag = tag.isEmpty ? directDnsTag : tag;
        case _DnsRole.remote:
          remoteDnsTag = tag.isEmpty ? remoteDnsTag : tag;
        case _DnsRole.local:
          localDnsTag = tag.isEmpty ? localDnsTag : tag;
      }
    }
    settings = settings.copyWith(
      dnsEnabled: true,
      dnsDirectServerTag: directDnsTag,
      dnsRemoteServerTag: remoteDnsTag,
      dnsLocalServerTag: localDnsTag,
      dnsIndependentCache: dnsMap['independent_cache'] == true,
      dnsFinal: _nonEmptyString(dnsMap['final']) ?? base.dnsFinal,
      customDnsServers: customDnsServers,
      dnsRules: _importDnsRules(
        _mapList(dnsMap['rules']),
        directTag: directDnsTag,
        remoteTag: remoteDnsTag,
        hasNodes: hasNodes,
        unsupported: unsupportedDnsRules,
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Route
  // ---------------------------------------------------------------------
  var routeFinal = base.routeFinal;
  var autoDetect = base.routeAutoDetectInterface;
  var routeRules = base.routeRules;
  // 扩展 route 字段的缺省值：配置里没有就回到「不输出」的默认态，而不是
  // 沿用 base 里的旧值——混合模式下这些值会被合并进运行配置，沿用旧值等于
  // 把上一份配置的设置悄悄塞进当前配置。
  var findProcess = false;
  var overrideAndroidVpn = false;
  var defaultInterface = '';
  var defaultMark = 0;
  var defaultDomainResolver = '';
  var defaultNetworkStrategy = '';
  var defaultNetworkType = const <String>[];
  var defaultFallbackNetworkType = const <String>[];
  var defaultFallbackDelay = '';
  var routeRuleSets = const <RouteRuleSetEntry>[];
  final routeRaw = config['route'];
  if (routeRaw is Map) {
    final route = Map<String, dynamic>.from(routeRaw);
    final finalTag = _nonEmptyString(route['final']);
    if (finalTag != null) {
      routeFinal = outboundTypes[finalTag] == 'direct'
          ? logicalDirectTag
          : finalTag;
    }
    final detect = route['auto_detect_interface'];
    if (detect is bool) autoDetect = detect;
    findProcess = route['find_process'] == true;
    overrideAndroidVpn = route['override_android_vpn'] == true;
    defaultInterface = _nonEmptyString(route['default_interface']) ?? '';
    defaultMark = (route['default_mark'] as num?)?.toInt() ?? 0;
    defaultDomainResolver =
        _nonEmptyString(route['default_domain_resolver']) ?? '';
    defaultNetworkStrategy =
        _nonEmptyString(route['default_network_strategy']) ?? '';
    defaultNetworkType = _stringList(route['default_network_type']);
    defaultFallbackNetworkType =
        _stringList(route['default_fallback_network_type']);
    defaultFallbackDelay =
        _nonEmptyString(route['default_fallback_delay']) ?? '';
    routeRuleSets = _importRouteRuleSets(_mapList(route['rule_set']));
    routeRules = _importRouteRules(
      _mapList(route['rules']),
      outboundTypes: outboundTypes,
      directTag: directOutboundTag,
      proxyTag: proxyOutboundTag,
      hasNodes: hasNodes,
      unsupported: unsupportedRouteRules,
    );
  }

  // 配置文件自带 `route.rule_set` 是运行时真源，按 tag 优先；用户自己新增
  // 的规则集（id 不是 import-rule-set-*）不能被一次导入整表清空。便携版
  // 重启后若丢了这些条目，磁盘上的 .srs 缓存就再也没人引用。
  if (preserveUserRuleSets) {
    final importedTags = <String>{
      for (final entry in routeRuleSets)
        if (entry.tag.trim().isNotEmpty) entry.tag.trim(),
    };
    for (final entry in base.routeRuleSets) {
      final tag = entry.tag.trim();
      if (tag.isEmpty ||
          entry.id.startsWith('import-rule-set-') ||
          !importedTags.add(tag)) {
        continue;
      }
      routeRuleSets = [...routeRuleSets, entry];
    }
  }

  settings = settings.copyWith(
    routeFinal: routeFinal,
    routeAutoDetectInterface: autoDetect,
    routeFindProcess: findProcess,
    routeOverrideAndroidVpn: overrideAndroidVpn,
    routeDefaultInterface: defaultInterface,
    routeDefaultMark: defaultMark,
    routeDefaultDomainResolver: defaultDomainResolver,
    routeDefaultNetworkStrategy: defaultNetworkStrategy,
    routeDefaultNetworkType: defaultNetworkType,
    routeDefaultFallbackNetworkType: defaultFallbackNetworkType,
    routeDefaultFallbackDelay: defaultFallbackDelay,
    routeRuleSets: routeRuleSets,
    routeRules: routeRules,
    routeProxyOutboundTag:
        proxyOutboundTag ?? AppSettings.defaultRouteProxyOutboundTag,
  );

  return ConfigImportResult(
    settings: settings,
    unsupportedDnsRules: unsupportedDnsRules,
    unsupportedRouteRules: unsupportedRouteRules,
    notes: notes,
  );
}

final Set<String> _defaultDnsRuleIds = <String>{
  for (final rule in DnsRouteDefaults.defaultDnsRules) rule.id,
};

final Set<String> _defaultRouteRuleIds = <String>{
  for (final rule in DnsRouteDefaults.defaultRouteRules) rule.id,
};

/// 启动恢复 / 订阅刷新时把当前配置与已持久化的用户设置对齐，**不丢弃用户改动**。
///
/// 与 [importDnsRouteFromConfig]（用户显式切换 / 新导入配置时以新配置为准）不同：
///   * 保留 [AppSettings.overrideProfileDns] / [AppSettings.overrideProfileRoute]；
///   * 对应覆盖开关开启时，完整保留用户持久化的 DNS / 路由配置（规则、自定义
///     服务器、最终出口、扩展选项、规则集），仅在刷新后旧代理出站已消失时同步
///     真实代理 tag，避免重启或刷新把已设置的规则重置回原始配置；
///   * 混合模式（覆盖开关关闭）下，保留用户添加的动态路由规则（`dyn-*`）、
///     自定义规则与手动关闭的 DNS 开关，避免重启后动态分流失效。
ConfigImportResult syncDnsRouteFromConfigPreservingUserChanges(
  Map<String, dynamic> config,
  AppSettings current,
) {
  final importedResult = importDnsRouteFromConfig(config, current);
  final imported = importedResult.settings;

  final outbounds = _mapList(config['outbounds']);
  final outboundTags = <String>{
    for (final outbound in outbounds)
      if (outbound['tag'] is String && (outbound['tag'] as String).isNotEmpty)
        outbound['tag'] as String,
    for (final group in current.customStrategyGroups)
      if (group.enabled && group.tag.trim().isNotEmpty) group.tag.trim(),
  };

  var merged = imported.copyWith(
    overrideProfileDns: current.overrideProfileDns,
    overrideProfileRoute: current.overrideProfileRoute,
  );

  // ---------------------------------------------------------------------
  // DNS：开启覆盖时以用户持久化设置为准；混合模式保留用户手动项
  // ---------------------------------------------------------------------
  if (current.overrideProfileDns) {
    merged = merged.copyWith(
      dnsEnabled: current.dnsEnabled,
      dnsDirectServerTag: current.dnsDirectServerTag,
      dnsRemoteServerTag: current.dnsRemoteServerTag,
      dnsLocalServerTag: current.dnsLocalServerTag,
      dnsIndependentCache: current.dnsIndependentCache,
      dnsFinal: current.dnsFinal,
      customDnsServers: current.customDnsServers,
      dnsRules: current.dnsRules,
    );
  } else {
    final dnsEnabled =
        config['dns'] is Map ? (current.dnsEnabled && imported.dnsEnabled) : false;
    final dnsIndependentCache =
        current.dnsIndependentCache && imported.dnsIndependentCache;

    // 混合模式下合并用户自建的自定义 DNS 服务器（不覆盖配置自带同名 tag）。
    final customServerTags = <String>{
      for (final server in imported.customDnsServers)
        if (server.tag.trim().isNotEmpty) server.tag.trim(),
    };
    final mergedCustomServers = <CustomDnsServer>[
      ...imported.customDnsServers,
      for (final server in current.customDnsServers)
        if (!server.id.startsWith('import-dns-server-') &&
            server.tag.trim().isNotEmpty &&
            customServerTags.add(server.tag.trim()))
          server,
    ];

    final allRuleSetTags = <String>{
      for (final rs in imported.routeRuleSets)
        if (rs.tag.trim().isNotEmpty) rs.tag.trim(),
      for (final rs in current.routeRuleSets)
        if (rs.tag.trim().isNotEmpty) rs.tag.trim(),
    };
    final seenDnsRules = <String>{
      for (final rule in imported.dnsRules)
        ...buildDnsRules([rule], knownRuleSetTags: allRuleSetTags)
            .map(canonicalJson),
    };
    final mergedDnsRules = <DnsRule>[...imported.dnsRules];
    for (final rule in current.dnsRules) {
      if (rule.id.startsWith('import-dns-') ||
          _defaultDnsRuleIds.contains(rule.id)) {
        continue;
      }
      final built = buildDnsRules([rule], knownRuleSetTags: allRuleSetTags);
      if (built.isEmpty || seenDnsRules.add(canonicalJson(built.first))) {
        mergedDnsRules.add(rule);
      }
    }

    merged = merged.copyWith(
      dnsEnabled: dnsEnabled,
      dnsIndependentCache: dnsIndependentCache,
      customDnsServers: mergedCustomServers,
      dnsRules: mergedDnsRules,
    );
  }

  // ---------------------------------------------------------------------
  // Route：开启覆盖时以用户持久化设置为准；混合模式保留动态与自定义规则
  // ---------------------------------------------------------------------
  if (current.overrideProfileRoute) {
    final oldProxy = current.effectiveRouteProxyOutboundTag;
    final newProxy = imported.routeProxyOutboundTag;
    final proxyRenamed = oldProxy != newProxy && !outboundTags.contains(oldProxy);
    final routeProxyTag = proxyRenamed ? newProxy : current.routeProxyOutboundTag;
    final routeFinal = proxyRenamed && current.routeFinal == oldProxy
        ? newProxy
        : current.routeFinal;
    final routeRules = proxyRenamed
        ? <RouteRule>[
            for (final rule in current.routeRules)
              rule.outbound == oldProxy
                  ? rule.copyWith(outbound: newProxy)
                  : rule,
          ]
        : current.routeRules;

    // 覆盖模式下以用户的规则集定义为先，只补充配置新增的 tag，不冲掉用户修改。
    final seenRuleSetTags = <String>{
      for (final entry in current.routeRuleSets)
        if (entry.tag.trim().isNotEmpty) entry.tag.trim(),
    };
    final mergedRuleSets = <RouteRuleSetEntry>[
      ...current.routeRuleSets,
      for (final entry in imported.routeRuleSets)
        if (entry.tag.trim().isNotEmpty &&
            seenRuleSetTags.add(entry.tag.trim()))
          entry,
    ];

    merged = merged.copyWith(
      routeProxyOutboundTag: routeProxyTag,
      routeFinal: routeFinal,
      routeAutoDetectInterface: current.routeAutoDetectInterface,
      routeFindProcess: current.routeFindProcess,
      routeOverrideAndroidVpn: current.routeOverrideAndroidVpn,
      routeDefaultInterface: current.routeDefaultInterface,
      routeDefaultMark: current.routeDefaultMark,
      routeDefaultDomainResolver: current.routeDefaultDomainResolver,
      routeDefaultNetworkStrategy: current.routeDefaultNetworkStrategy,
      routeDefaultNetworkType: current.routeDefaultNetworkType,
      routeDefaultFallbackNetworkType: current.routeDefaultFallbackNetworkType,
      routeDefaultFallbackDelay: current.routeDefaultFallbackDelay,
      routeRuleSets: mergedRuleSets,
      routeRules: routeRules,
    );
  } else {
    final dynamicRules = <RouteRule>[
      for (final rule in current.routeRules)
        if (rule.id.startsWith('dyn-')) rule,
    ];
    final customRules = <RouteRule>[
      for (final rule in current.routeRules)
        if (!rule.id.startsWith('dyn-') &&
            !rule.id.startsWith('import-route-') &&
            !_defaultRouteRuleIds.contains(rule.id))
          rule,
    ];
    if (dynamicRules.isNotEmpty || customRules.isNotEmpty) {
      final dynamicKeys = <String>{
        for (final rule in dynamicRules) dynamicRuleMatchKey(rule),
      };
      final baseRules = <RouteRule>[
        for (final rule in imported.routeRules)
          if (!dynamicKeys.contains(dynamicRuleMatchKey(rule))) rule,
      ];
      final allRuleSetTags = <String>{
        for (final rs in imported.routeRuleSets)
          if (rs.tag.trim().isNotEmpty) rs.tag.trim(),
        for (final rs in current.routeRuleSets)
          if (rs.tag.trim().isNotEmpty) rs.tag.trim(),
      };
      final seenCanonicals = <String>{
        for (final rule in [...dynamicRules, ...baseRules])
          ...buildRouteRules(
            [rule],
            proxyTag: imported.effectiveRouteProxyOutboundTag,
            knownRuleSetTags: allRuleSetTags,
          ).map(canonicalJson),
      };
      final appendedCustom = <RouteRule>[];
      for (final rule in customRules) {
        final built = buildRouteRules(
          [rule],
          proxyTag: imported.effectiveRouteProxyOutboundTag,
          knownRuleSetTags: allRuleSetTags,
        );
        if (built.isEmpty || seenCanonicals.add(canonicalJson(built.first))) {
          appendedCustom.add(rule);
        }
      }
      merged = merged.copyWith(
        routeRules: <RouteRule>[
          ...dynamicRules,
          ...baseRules,
          ...appendedCustom,
        ],
      );
    }
  }

  return ConfigImportResult(
    settings: merged,
    unsupportedDnsRules: importedResult.unsupportedDnsRules,
    unsupportedRouteRules: importedResult.unsupportedRouteRules,
    notes: importedResult.notes,
  );
}

// ---------------------------------------------------------------------------
// 反向：从「导入配置的真实 tag」回到精简合成的约定名
// ---------------------------------------------------------------------------

/// 把从导入配置继承来的真实 tag 恢复成精简合成的约定名。
///
/// 切回由设置生成的配置时必须调用：精简配置里只有 `proxy` / `direct` /
/// `dns-remote` / `dns-direct` / `dns-local`，继续引用导入配置里的
/// 真实 tag 就是悬空引用，内核 start 会直接失败。
///
/// 除了 4 个 tag 字段，还会把指向它们的规则、`dnsFinal`、`routeFinal`
/// 一起改回逻辑名。用户规则的内容（域名、动作、顺序）保持不变。
AppSettings resetDnsRouteTagsToGenerated(
  AppSettings settings, {
  Set<String> validOutboundTags = const <String>{},
}) {
  final oldProxy = settings.effectiveRouteProxyOutboundTag;
  final oldRemote = settings.effectiveDnsRemoteServerTag;
  final oldDirect = settings.effectiveDnsDirectServerTag;
  final oldLocal = settings.effectiveDnsLocalServerTag;
  final tagsUnchanged =
      oldProxy == AppSettings.defaultRouteProxyOutboundTag &&
          oldRemote == AppSettings.defaultDnsRemoteServerTag &&
          oldDirect == AppSettings.defaultDnsDirectServerTag &&
          oldLocal == AppSettings.defaultDnsLocalServerTag;

  // 自定义服务器会被原样带进精简配置（buildGeneratedDnsBlock 会输出它们），
  // 因此它们的 tag 在生成配置里同样真实存在。
  final customServerTags = <String>{
    for (final server in settings.customDnsServers)
      if (server.tag.trim().isNotEmpty) server.tag.trim(),
  };
  // 启用中的自定义策略组会被注入精简配置，引用它们的路由规则 / 最终出口
  // / 拨号 detour 在切回生成类配置后仍然真实存在，不能一并复位。
  final customGroupTags = <String>{
    for (final group in settings.customStrategyGroups)
      if (group.enabled && group.tag.trim().isNotEmpty) group.tag.trim(),
  };
  // 生成配置里真实存在的额外出站（如 `auto` urltest 组与当前订阅节点 tag）：
  // 规则直接指向它们时在重启后仍有效，不能被误重置回 `proxy`。
  final safeOutbounds = <String>{
    logicalProxyTag,
    logicalDirectTag,
    ...customGroupTags,
    for (final tag in validOutboundTags)
      if (tag.trim().isNotEmpty) tag.trim(),
  };
  final safeDnsTags = <String>{
    AppSettings.defaultDnsDirectServerTag,
    AppSettings.defaultDnsRemoteServerTag,
    AppSettings.defaultDnsLocalServerTag,
    ...customServerTags,
  };

  // 生成配置只含三个约定 DNS 服务器、自定义 DNS 服务器与 proxy / direct 两个出口。
  // 任何其他 tag（上一份配置的 dns-hk、app-streaming、final 等）在这里都会悬空，
  // 必须一并复位，而不只是映射角色 tag。
  String mapDnsServer(String tag) {
    if (tag == oldDirect || tag == AppSettings.defaultDnsDirectServerTag) {
      return AppSettings.defaultDnsDirectServerTag;
    }
    if (tag == oldLocal || tag == AppSettings.defaultDnsLocalServerTag) {
      return AppSettings.defaultDnsLocalServerTag;
    }
    if (tag == oldRemote || tag == AppSettings.defaultDnsRemoteServerTag) {
      return AppSettings.defaultDnsRemoteServerTag;
    }
    if (customServerTags.contains(tag)) {
      return tag;
    }
    return AppSettings.defaultDnsRemoteServerTag;
  }

  /// 解析器 tag：只保留生成配置里真实存在的服务器，其余清空。
  String safeResolver(String tag) {
    final trimmed = tag.trim();
    if (trimmed.isEmpty) return '';
    if (safeDnsTags.contains(trimmed)) return trimmed;
    if (trimmed == oldDirect) return AppSettings.defaultDnsDirectServerTag;
    if (trimmed == oldRemote) return AppSettings.defaultDnsRemoteServerTag;
    if (trimmed == oldLocal) return AppSettings.defaultDnsLocalServerTag;
    return '';
  }

  /// 拨号出站 tag：生成配置里只有 proxy / direct；direct 是空出站，
  /// 构建器会省略指向它的 detour。其余 tag 一律清空，避免悬空引用。
  String safeDetour(String tag) {
    if (tag.trim().isEmpty) return '';
    final mapped = tag == oldProxy
        ? AppSettings.defaultRouteProxyOutboundTag
        : tag == oldDirect
            ? logicalDirectTag
            : tag;
    if (safeOutbounds.contains(mapped)) return mapped;
    return '';
  }

  String mapRouteOutbound(String tag) {
    if (tag == oldDirect || tag == logicalDirectTag) return logicalDirectTag;
    if (tag == oldProxy && oldProxy != logicalProxyTag) return logicalProxyTag;
    if (safeOutbounds.contains(tag)) return tag;
    return logicalProxyTag;
  }

  var customChanged = false;
  final customDnsServers = <CustomDnsServer>[];
  for (final server in settings.customDnsServers) {
    final detour = safeDetour(server.detour);
    final resolver = safeResolver(server.domainResolver);
    if (detour != server.detour || resolver != server.domainResolver) {
      customChanged = true;
    }
    customDnsServers.add(
      server.copyWith(detour: detour, domainResolver: resolver),
    );
  }

  var ruleSetsChanged = false;
  final routeRuleSets = <RouteRuleSetEntry>[];
  for (final entry in settings.routeRuleSets) {
    final detour = safeDetour(entry.downloadDetour);
    if (detour != entry.downloadDetour) ruleSetsChanged = true;
    routeRuleSets.add(entry.copyWith(downloadDetour: detour));
  }

  // 最终出口必须落在精简配置真实存在的 tag 上：约定名与自定义服务器之外
  // 的值（例如分组模板的 `final` 选择器）在精简配置里并不存在，只能退到
  // 远程 DNS。
  final dnsFinal = switch (mapDnsServer(settings.dnsFinal)) {
    final value when safeDnsTags.contains(value) => value,
    _ => AppSettings.defaultDnsRemoteServerTag,
  };
  final routeFinal = settings.routeFinal == oldDirect ||
          settings.routeFinal == logicalDirectTag
      ? logicalDirectTag
      : (settings.routeFinal == oldProxy && oldProxy != logicalProxyTag)
          ? logicalProxyTag
          : safeOutbounds.contains(settings.routeFinal)
              ? settings.routeFinal
              : logicalProxyTag;
  final defaultDomainResolver =
      safeResolver(settings.routeDefaultDomainResolver);

  final dnsRules = [
    for (final rule in settings.dnsRules)
      rule.server.isEmpty || mapDnsServer(rule.server) == rule.server
          ? rule
          : rule.copyWith(server: mapDnsServer(rule.server)),
  ];
  final dnsRulesChanged = [
    for (var i = 0; i < dnsRules.length; i++)
      dnsRules[i].server != settings.dnsRules[i].server,
  ].any((changed) => changed);

  final routeRules = [
    for (final rule in settings.routeRules)
      rule.outbound == null ||
              mapRouteOutbound(rule.outbound!) == rule.outbound
          ? rule
          : rule.copyWith(outbound: mapRouteOutbound(rule.outbound!)),
  ];
  final routeRulesChanged = [
    for (var i = 0; i < routeRules.length; i++)
      routeRules[i].outbound != settings.routeRules[i].outbound,
  ].any((changed) => changed);

  if (tagsUnchanged &&
      !customChanged &&
      !ruleSetsChanged &&
      !dnsRulesChanged &&
      !routeRulesChanged &&
      dnsFinal == settings.dnsFinal &&
      routeFinal == settings.routeFinal &&
      defaultDomainResolver == settings.routeDefaultDomainResolver) {
    return settings;
  }

  return settings.copyWith(
    routeProxyOutboundTag: AppSettings.defaultRouteProxyOutboundTag,
    dnsRemoteServerTag: AppSettings.defaultDnsRemoteServerTag,
    dnsDirectServerTag: AppSettings.defaultDnsDirectServerTag,
    dnsLocalServerTag: AppSettings.defaultDnsLocalServerTag,
    dnsFinal: dnsFinal,
    routeFinal: routeFinal,
    routeDefaultDomainResolver: defaultDomainResolver,
    customDnsServers: customDnsServers,
    routeRuleSets: routeRuleSets,
    dnsRules: dnsRules,
    routeRules: routeRules,
  );
}

// ---------------------------------------------------------------------------
// DNS
// ---------------------------------------------------------------------------

enum _DnsRole { direct, remote, local }

/// 判定一条 DNS server 在界面里对应哪个角色。
///
/// 先按约定 tag 名（dns-direct / dns-remote / dns-local）识别；名字不同时
/// 按 `detour` 指向的出站类型兜底：direct 类型 → 直连，其余 → 远程。
_DnsRole? _dnsRole({
  required String tag,
  required String type,
  required String? detour,
  required Map<String, String> outboundTypes,
}) {
  if (tag == AppSettings.defaultDnsDirectServerTag) return _DnsRole.direct;
  if (tag == AppSettings.defaultDnsRemoteServerTag) return _DnsRole.remote;
  if (tag == AppSettings.defaultDnsLocalServerTag) return _DnsRole.local;
  if (type == 'local') return _DnsRole.local;
  if (detour != null && detour.isNotEmpty) {
    final detourType = outboundTypes[detour];
    if (detourType == 'direct') return _DnsRole.direct;
    if (detourType != null) return _DnsRole.remote;
  }
  return null;
}

/// 把 sing-box DNS server 还原成界面里的字符串写法。
///
/// 与 [buildDnsServer] 互逆：udp → `host[:port]`，https → `https://host[:port]/path`，
/// tls → `tls://host[:port]`。local / dhcp / fakeip 等没有对应写法，返回 null。
String? _dnsSpec(Map<String, dynamic> server, String type) {
  final host = _nonEmptyString(server['server']);
  if (host == null) return null;
  final port = server['server_port'];
  final portSuffix =
      port is num && port > 0 ? ':${port.toInt()}' : '';
  switch (type) {
    case 'udp':
    case 'tcp':
      return '$host$portSuffix';
    case 'https':
      final rawPath = _nonEmptyString(server['path']);
      final path = rawPath ?? '/dns-query';
      return 'https://$host$portSuffix${path.startsWith('/') ? path : '/$path'}';
    case 'tls':
      return 'tls://$host$portSuffix';
    default:
      return null;
  }
}

/// 把一条 sing-box DNS server 还原成 [CustomDnsServer]。
///
/// 只用于「归不进 direct / remote / local 角色」的服务器；字段保持原样，
/// 保证反向导出时内容不变。
CustomDnsServer _customDnsServerFromMap(
  Map<String, dynamic> server,
  int index,
) {
  final tls = server['tls'] is Map
      ? Map<String, dynamic>.from(server['tls'] as Map)
      : const <String, dynamic>{};
  return CustomDnsServer(
    id: 'import-dns-server-$index',
    tag: (server['tag'] as String?)?.trim() ?? '',
    type: CustomDnsServerType.fromId(server['type'] as String?),
    server: (server['server'] as String?)?.trim() ?? '',
    serverPort: (server['server_port'] as num?)?.toInt(),
    path: (server['path'] as String?) ?? '',
    tlsServerName: (tls['server_name'] as String?) ?? '',
    detour: (server['detour'] as String?) ?? '',
    domainResolver: (server['domain_resolver'] as String?) ?? '',
    inet4Range: (server['inet4_range'] as String?) ??
        CustomDnsServer.defaultInet4Range,
    inet6Range: (server['inet6_range'] as String?) ??
        CustomDnsServer.defaultInet6Range,
  );
}

/// 把 `route.rule_set` 还原成界面模型；没有 tag 的条目无法被规则引用，跳过。
List<RouteRuleSetEntry> _importRouteRuleSets(
  List<Map<String, dynamic>> raw,
) {
  final out = <RouteRuleSetEntry>[];
  for (final entry in raw) {
    final tag = (entry['tag'] as String?)?.trim() ?? '';
    if (tag.isEmpty) continue;
    out.add(
      RouteRuleSetEntry(
        id: 'import-rule-set-${out.length + 1}',
        tag: tag,
        type: RouteRuleSetType.fromId(entry['type'] as String?),
        format: RouteRuleSetFormat.fromId(entry['format'] as String?),
        url: (entry['url'] as String?) ?? '',
        path: (entry['path'] as String?) ?? '',
        downloadDetour: (entry['download_detour'] as String?) ?? '',
        updateInterval: (entry['update_interval'] as String?) ?? '',
      ),
    );
  }
  return out;
}

/// 从一份 sing-box 配置里读出 [tag] 对应的 DNS server 地址（界面写法）。
///
/// 混合模式下运行配置的 DNS 完全来自配置文件，界面要显示「实际生效」的地址
/// 就只能这样回读；不要把它写进 `AppSettings.remoteDns` / `directDns`——那两个
/// 字段是生成配置的输入，属于用户手填的值。
///
/// 找不到 tag、或该 server 类型没有对应的界面写法（local / dhcp / fakeip 等）
/// 时返回 null，由调用方显示「—」。
String? dnsServerAddressForTag(Map<String, dynamic> config, String tag) {
  final trimmed = tag.trim();
  if (trimmed.isEmpty) return null;
  final dns = config['dns'];
  if (dns is! Map) return null;
  for (final server in _mapList(dns['servers'])) {
    if ((server['tag'] as String?)?.trim() != trimmed) continue;
    final type = (server['type'] as String? ?? 'udp').toLowerCase();
    return _dnsSpec(server, type);
  }
  return null;
}

/// 解析 DNS 规则的官方动作名；未知动作返回 null（交给 unsupported）。
DnsRuleAction? _parseDnsAction(String? id) {
  if (id == null) return DnsRuleAction.route;
  return switch (id) {
    'route' => DnsRuleAction.route,
    'route-options' => DnsRuleAction.routeOptions,
    'reject' => DnsRuleAction.reject,
    'predefined' => DnsRuleAction.predefined,
    'evaluate' => DnsRuleAction.evaluate,
    'respond' => DnsRuleAction.respond,
    _ => null,
  };
}

bool _hasDnsRouteOptions(Map<String, dynamic> raw) =>
    _nonEmptyString(raw['strategy']) != null ||
    raw['disable_cache'] == true ||
    raw['disable_optimistic_cache'] == true ||
    _intOrNull(raw['rewrite_ttl']) != null ||
    _nonEmptyString(raw['client_subnet']) != null;

List<DnsRule> _importDnsRules(
  List<Map<String, dynamic>> rawRules, {
  required String directTag,
  required String remoteTag,
  required bool hasNodes,
  required List<Map<String, dynamic>> unsupported,
}) {
  // App 每次合成都会重新生成这段固定前缀（clash_mode → 服务器），它不属于
  // 用户规则。只在列表**开头连续匹配**时跳过：内置的 dns-global-remote 与
  // 前缀第二项完全同形，出现在用户规则区时必须映射回内置 id 而不是丢掉。
  final prelude = <Map<String, dynamic>>[
    {'clash_mode': 'direct', 'server': directTag},
    if (hasNodes) {'clash_mode': 'global', 'server': remoteTag},
  ];
  // 规则里引用到的 rule_set tag：比对内置规则时传入，避免把 rule_set 当
  // 悬空引用剔除后误判成内置规则。
  final referencedRuleSets = <String>{
    for (final raw in rawRules) ..._stringList(raw['rule_set']),
  };
  final builtin = <String, DnsRule>{};
  for (final rule in DnsRouteDefaults.defaultDnsRules) {
    final built = buildDnsRules(
      [rule],
      knownRuleSetTags: referencedRuleSets,
    );
    if (built.isNotEmpty) builtin[canonicalJson(built.first)] = rule;
  }

  final out = <DnsRule>[];
  final emittedBuiltinIds = <String>{};
  var preludeIndex = 0;
  for (final raw in rawRules) {
    final canonical = canonicalJson(raw);
    if (preludeIndex < prelude.length &&
        canonical == canonicalJson(prelude[preludeIndex])) {
      preludeIndex++;
      continue;
    }
    // 前缀一旦中断就不再匹配，避免把用户规则误当生成的前缀。
    preludeIndex = prelude.length;
    if (!_dnsRuleKeys.containsAll(raw.keys)) {
      unsupported.add(raw);
      continue;
    }
    final action = _parseDnsAction(raw['action'] as String?);
    if (action == null) {
      unsupported.add(raw);
      continue;
    }
    final server = _nonEmptyString(raw['server']);
    // route / evaluate 必须指向真实服务器；reject / predefined / respond /
    // route-options 不需要 server。
    if ((action == DnsRuleAction.route ||
            action == DnsRuleAction.evaluate) &&
        server == null) {
      unsupported.add(raw);
      continue;
    }
    if (action == DnsRuleAction.routeOptions && !_hasDnsRouteOptions(raw)) {
      // 空 route-options 会被内核拒绝（empty route option action）。
      unsupported.add(raw);
      continue;
    }

    final rule = DnsRule(
      id: 'import-dns-${out.length + 1}',
      domains: _stringList(raw['domain']),
      domainSuffixes: _stringList(raw['domain_suffix']),
      domainKeywords: _stringList(raw['domain_keyword']),
      domainRegexes: _stringList(raw['domain_regex']),
      ruleSets: _stringList(raw['rule_set']),
      queryTypes: _stringList(raw['query_type']),
      ipVersion: raw['ip_version']?.toString(),
      networks: _stringList(raw['network']),
      protocols: _stringList(raw['protocol']),
      sourceIpCidrs: _stringList(raw['source_ip_cidr']),
      ipCidrs: _stringList(raw['ip_cidr']),
      sourceIpIsPrivate: raw['source_ip_is_private'] == true,
      ipIsPrivate: raw['ip_is_private'] == true,
      ipAcceptAny: raw['ip_accept_any'] == true,
      sourcePorts: _intList(raw['source_port']),
      ports: _intList(raw['port']),
      sourcePortRanges: _stringList(raw['source_port_range']),
      portRanges: _stringList(raw['port_range']),
      inboundTags: _stringList(raw['inbound']),
      processName: _nonEmptyString(raw['process_name']),
      processPath: _nonEmptyString(raw['process_path']),
      processPathRegex: _nonEmptyString(raw['process_path_regex']),
      packageName: _nonEmptyString(raw['package_name']),
      authUser: _nonEmptyString(raw['auth_user']),
      networkTypes: _stringList(raw['network_type']),
      networkIsExpensive: raw['network_is_expensive'] == true,
      networkIsConstrained: raw['network_is_constrained'] == true,
      wifiSsid: _nonEmptyString(raw['wifi_ssid']),
      wifiBssid: _nonEmptyString(raw['wifi_bssid']),
      ruleSetIpCidrMatchSource: raw['rule_set_ip_cidr_match_source'] == true,
      invert: raw['invert'] == true,
      clashMode: _nonEmptyString(raw['clash_mode']),
      server: server ?? '',
      action: action,
      strategy: _nonEmptyString(raw['strategy']),
      disableCache: raw['disable_cache'] == true,
      disableOptimisticCache: raw['disable_optimistic_cache'] == true,
      rewriteTtl: _intOrNull(raw['rewrite_ttl']),
      clientSubnet: _nonEmptyString(raw['client_subnet']),
      rejectMethod: _nonEmptyString(raw['method']),
      rejectNoDrop: raw['no_drop'] == true,
      predefinedRcode: _nonEmptyString(raw['rcode']),
      predefinedAnswers: _stringList(raw['answer']),
    );
    // 只有 rule_set 的规则构建结果为空（默认不输出 rule_set），比对时按
    // 「不匹配任何内置规则」处理。
    final built = buildDnsRules(
      [rule],
      knownRuleSetTags: referencedRuleSets,
    );
    final builtinRule =
        built.isEmpty ? null : builtin[canonicalJson(built.first)];
    if (builtinRule != null) {
      // 与内置三条规则等价：复用内置 id，让「恢复默认」和
      // 绕过开关继续生效。
      if (emittedBuiltinIds.add(builtinRule.id)) out.add(builtinRule);
      continue;
    }
    out.add(rule);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Route
// ---------------------------------------------------------------------------

/// 解析路由规则的官方动作名；未知动作返回 null（交给 unsupported）。
RouteRuleAction? _parseRouteAction(String? id) {
  if (id == null) return RouteRuleAction.route;
  return switch (id) {
    'route' => RouteRuleAction.route,
    'route-options' => RouteRuleAction.routeOptions,
    'bypass' => RouteRuleAction.bypass,
    'reject' => RouteRuleAction.reject,
    'hijack-dns' => RouteRuleAction.hijackDns,
    'sniff' => RouteRuleAction.sniff,
    'resolve' => RouteRuleAction.resolve,
    _ => null,
  };
}

bool _hasRouteRouteOptions(Map<String, dynamic> raw) =>
    _nonEmptyString(raw['override_address']) != null ||
    _intOrNull(raw['override_port']) != null;

bool _hasRouteOptionsAction(Map<String, dynamic> raw) =>
    _hasRouteRouteOptions(raw) ||
    raw['udp_disable_domain_unmapping'] == true ||
    raw['udp_connect'] == true ||
    _nonEmptyString(raw['udp_timeout']) != null ||
    raw['tls_fragment'] == true ||
    raw['tls_record_fragment'] == true;

/// 把配置里的真实出站 tag 归一成 GUI 的逻辑名（proxy / direct）。
String _logicalOutbound(
  String tag,
  Map<String, String> outboundTypes,
  String? directTag,
  String? proxyTag,
) {
  if (tag == directTag || outboundTypes[tag] == 'direct') {
    return logicalDirectTag;
  }
  if (tag == proxyTag) return logicalProxyTag;
  return tag;
}

List<RouteRule> _importRouteRules(
  List<Map<String, dynamic>> rawRules, {
  required Map<String, String> outboundTypes,
  required String? directTag,
  required String? proxyTag,
  required bool hasNodes,
  required List<Map<String, dynamic>> unsupported,
}) {
  // 与 config_policy.routeRulePrelude 同形：sniff → hijack-dns →
  // 私有网段直连 → Clash 模式。App 每次合成都会重新生成，导入时跳过。
  // 比对时把出站 tag 归一成逻辑名：配置里的直连出站可能叫「直连」、代理
  // 出站可能叫「我的节点」，但结构上与 App 生成的前缀完全一致，属于
  // 「每次合成都重新生成」的那一段，不该变成用户规则。
  final prelude = <Map<String, dynamic>>[
    {'action': 'sniff'},
    {'protocol': 'dns', 'action': 'hijack-dns'},
    if (directTag != null) {'ip_is_private': true, 'outbound': logicalDirectTag},
    if (directTag != null) {'clash_mode': 'direct', 'outbound': logicalDirectTag},
    if (hasNodes && proxyTag != null)
      {'clash_mode': 'global', 'outbound': logicalProxyTag},
  ];
  String normalizeRoute(Map<String, dynamic> raw) {
    final outbound = raw['outbound'];
    if (outbound is! String) return canonicalJson(raw);
    final mapped = outbound == directTag
        ? logicalDirectTag
        : outbound == proxyTag
            ? logicalProxyTag
            : outbound;
    return canonicalJson({...raw, 'outbound': mapped});
  }
  final builtin = <String, RouteRule>{
    for (final rule in DnsRouteDefaults.defaultRouteRules)
      canonicalJson(buildRouteRules([rule]).first): rule,
  };

  final out = <RouteRule>[];
  final emittedBuiltinIds = <String>{};
  var preludeIndex = 0;
  for (final raw in rawRules) {
    if (preludeIndex < prelude.length &&
        normalizeRoute(raw) == canonicalJson(prelude[preludeIndex])) {
      preludeIndex++;
      continue;
    }
    // 前缀一旦中断就不再匹配：后面的 sniff / clash_mode 规则属于用户或
    // 配置作者自己写的，要原样映射回规则列表。
    preludeIndex = prelude.length;
    if (!_routeRuleKeys.containsAll(raw.keys)) {
      unsupported.add(raw);
      continue;
    }
    final action = _parseRouteAction(raw['action'] as String?);
    if (action == null) {
      unsupported.add(raw);
      continue;
    }

    final outboundTag = _nonEmptyString(raw['outbound']);
    // 旧配置里可能用 block / reject 出站表达「拒绝」，统一映射成 reject 动作。
    final outboundIsReject = outboundTag != null &&
        (outboundTypes[outboundTag] == 'block' ||
            outboundTypes[outboundTag] == 'reject');

    var routeAction = action;
    String? logicalOutbound;
    switch (action) {
      case RouteRuleAction.route:
        if (outboundTag == null) {
          unsupported.add(raw);
          continue;
        }
        if (outboundIsReject) {
          routeAction = RouteRuleAction.reject;
        } else {
          logicalOutbound = _logicalOutbound(
            outboundTag,
            outboundTypes,
            directTag,
            proxyTag,
          );
        }
      case RouteRuleAction.routeOptions:
        if (!_hasRouteOptionsAction(raw)) {
          // 空 route-options 会被内核拒绝（empty route option action）。
          unsupported.add(raw);
          continue;
        }
      case RouteRuleAction.bypass:
        if (outboundTag != null) {
          logicalOutbound = _logicalOutbound(
            outboundTag,
            outboundTypes,
            directTag,
            proxyTag,
          );
        }
      case RouteRuleAction.reject:
      case RouteRuleAction.hijackDns:
      case RouteRuleAction.sniff:
      case RouteRuleAction.resolve:
        break;
    }

    final rule = RouteRule(
      id: 'import-route-${out.length + 1}',
      domains: _stringList(raw['domain']),
      domainSuffixes: _stringList(raw['domain_suffix']),
      domainKeywords: _stringList(raw['domain_keyword']),
      domainRegexes: _stringList(raw['domain_regex']),
      geoip: _stringList(raw['geoip']),
      ipVersion: raw['ip_version']?.toString(),
      ipCidrs: _stringList(raw['ip_cidr']),
      sourceIpCidrs: _stringList(raw['source_ip_cidr']),
      ipIsPrivate: raw['ip_is_private'] == true,
      sourceIpIsPrivate: raw['source_ip_is_private'] == true,
      ipAcceptAny: raw['ip_accept_any'] == true,
      ports: _intList(raw['port']),
      sourcePorts: _intList(raw['source_port']),
      portRanges: _stringList(raw['port_range']),
      sourcePortRanges: _stringList(raw['source_port_range']),
      networks: _stringList(raw['network']),
      protocols: _stringList(raw['protocol']),
      inboundTags: _stringList(raw['inbound']),
      client: _nonEmptyString(raw['client']),
      authUser: _nonEmptyString(raw['auth_user']),
      processName: _nonEmptyString(raw['process_name']),
      processPath: _nonEmptyString(raw['process_path']),
      processPathRegex: _nonEmptyString(raw['process_path_regex']),
      packageName: _nonEmptyString(raw['package_name']),
      networkTypes: _stringList(raw['network_type']),
      networkIsExpensive: raw['network_is_expensive'] == true,
      networkIsConstrained: raw['network_is_constrained'] == true,
      wifiSsid: _nonEmptyString(raw['wifi_ssid']),
      wifiBssid: _nonEmptyString(raw['wifi_bssid']),
      clashMode: _nonEmptyString(raw['clash_mode']),
      ruleSets: _stringList(raw['rule_set']),
      ruleSetIpCidrMatchSource: raw['rule_set_ip_cidr_match_source'] == true,
      invert: raw['invert'] == true,
      action: routeAction,
      outbound: logicalOutbound,
      sniff: routeAction == RouteRuleAction.sniff,
      hijackDns: routeAction == RouteRuleAction.hijackDns,
      overrideAddress: _nonEmptyString(raw['override_address']),
      overridePort: _intOrNull(raw['override_port']),
      udpDisableDomainUnmapping: raw['udp_disable_domain_unmapping'] == true,
      udpConnect: raw['udp_connect'] == true,
      udpTimeout: _nonEmptyString(raw['udp_timeout']),
      tlsFragment: raw['tls_fragment'] == true,
      tlsRecordFragment: raw['tls_record_fragment'] == true,
      rejectMethod: _nonEmptyString(raw['method']),
      rejectNoDrop: raw['no_drop'] == true,
      sniffers: _stringList(raw['sniffer']),
      sniffTimeout: _nonEmptyString(raw['timeout']),
      resolveServer: _nonEmptyString(raw['server']),
      resolveStrategy: _nonEmptyString(raw['strategy']),
      resolveDisableCache: raw['disable_cache'] == true,
      resolveRewriteTtl: _intOrNull(raw['rewrite_ttl']),
      resolveClientSubnet: _nonEmptyString(raw['client_subnet']),
    );
    // geoip 不再进入配置；只有 geoip 的规则构建结果为空，比对时用空串
    // 兜底（它不会匹配任何内置规则）。
    final built = buildRouteRules([rule]);
    final builtinRule =
        built.isEmpty ? null : builtin[canonicalJson(built.first)];
    if (builtinRule != null) {
      if (emittedBuiltinIds.add(builtinRule.id)) out.add(builtinRule);
      continue;
    }
    out.add(rule);
  }
  return out;
}

// ---------------------------------------------------------------------------
// helpers
// ---------------------------------------------------------------------------

List<Map<String, dynamic>> _mapList(Object? value) {
  if (value is! List) return const [];
  return [
    for (final item in value)
      if (item is Map) Map<String, dynamic>.from(item),
  ];
}

/// sing-box 的 Listable 字段既接受数组也接受单个标量；统一按列表读取。
List<String> _stringList(Object? value) {
  if (value is List) return [for (final item in value) '$item'];
  if (value == null) return const [];
  final text = '$value'.trim();
  return text.isEmpty ? const [] : [text];
}

List<int> _intList(Object? value) {
  if (value is List) {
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
  final parsed = _intOrNull(value);
  return parsed == null ? const [] : [parsed];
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
