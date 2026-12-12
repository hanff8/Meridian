import 'dart:convert';

import '../models/app_settings.dart';
import '../models/profile_entry.dart';
import '../models/proxy_node.dart';
import 'app_grouper.dart';
import 'config_policy.dart';
import 'node_grouper.dart';

/// 内置模板生成器。
///
/// 在 [ConfigSynthesizer] 的基础上，额外产出：
///   * 国家/地区分组（每个地区一个仅含真实节点的 urltest）
///   * 应用分组（流媒体 / AI / 社交 …，每个分组一个 selector）
///   * 完整的 DNS 分流（国内外分别解析，避免污染与泄漏）
///   * 完整的路由规则（应用 → 地区 → 兜底）
///
/// 设计取舍：
///   - 分组引用保持单向：app-* → connect → auto / region-* → 真实节点。
///     不把分组塞进 urltest，也不反向引用 app-*，避免策略回环。
///   - 应用分组默认指向 `connect`，用户可在 Clash 面板里切到特定地区
///     （例如流媒体改到日本、AI 改到美国）。
///   - 某个地区没有节点时整组省略；没有节点时 auto 也省略，
///     connect/final 退为 direct，不生成空组。
class BuiltinTemplate {
  BuiltinTemplate._();

  /// 生成完整的 sing-box 配置 JSON。
  static String synthesize({
    required ProfileEntry profile,
    required AppSettings settings,
    bool includeRegionGroups = true,
    bool includeAppGroups = true,
    Map<String, String> localRuleSetPaths = const <String, String>{},
    bool skipUncachedRemoteRuleSets = false,
  }) {
    final map = buildMap(
      profile: profile,
      settings: settings,
      includeRegionGroups: includeRegionGroups,
      includeAppGroups: includeAppGroups,
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    );
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  /// 生成「模板本体」预览 JSON：保留 `{all}` 占位符与地区 `filter`，
  /// 不展开当前订阅里的任何真实节点。
  ///
  /// 分组增强模板的 configJson 只有一个动态标记，
  /// 直接展示没有意义；「预览模板」用这份骨架说明模板的固定结构：
  /// 应用组、地区组、auto / connect / final 的引用方向，以及地区过滤规则。
  static String buildTemplatePreviewJson({required AppSettings settings}) {
    return const JsonEncoder.withIndent('  ')
        .convert(buildTemplatePreviewMap(settings: settings));
  }

  static Map<String, dynamic> buildTemplatePreviewMap({
    required AppSettings settings,
  }) {
    final regionTags = <String>[
      for (final region in regionCatalog) 'region-${region.id}',
    ];
    final outbounds = <Map<String, dynamic>>[];

    // 应用组只引用 connect、地区组与 direct，保持单向引用。
    for (final app in appCatalog) {
      outbounds.add({
        'type': 'selector',
        'tag': 'app-${app.id}',
        'outbounds': <String>['connect', ...regionTags, 'direct'],
        'default': 'connect',
        'interrupt_exist_connections': false,
      });
    }

    // 地区组用 {all} 占位，生成时按地区关键字过滤真实节点。
    for (final region in regionCatalog) {
      outbounds.add({
        'type': 'urltest',
        'tag': 'region-${region.id}',
        'outbounds': <String>['{all}'],
        'filter': [
          {'action': 'include', 'keywords': region.keywords},
        ],
        'url': settings.latencyTestUrl,
        'interval': '3m',
        'tolerance': 50,
      });
    }

    outbounds.add({
      'type': 'urltest',
      'tag': 'auto',
      'outbounds': <String>['{all}'],
      'url': settings.latencyTestUrl,
      'interval': '3m',
      'tolerance': 50,
    });
    outbounds.add({
      'type': 'selector',
      'tag': 'connect',
      'outbounds': <String>['auto', ...regionTags, 'direct'],
      'default': 'auto',
      'interrupt_exist_connections': false,
    });
    outbounds.add({
      'type': 'selector',
      'tag': 'final',
      'outbounds': <String>['connect', 'auto', ...regionTags, 'direct'],
      'default': 'connect',
      'interrupt_exist_connections': false,
    });
    outbounds.add({'type': 'direct', 'tag': 'direct'});

    return {
      'log': {'level': settings.logLevel, 'timestamp': true},
      'outbounds': outbounds,
      'route': {
        'auto_detect_interface': settings.routeAutoDetectInterface,
        'final': 'final',
      },
      'experimental': {
        'clash_api': clashApiSettings(settings),
      },
    };
  }

  static Map<String, dynamic> buildMap({
    required ProfileEntry profile,
    required AppSettings settings,
    bool includeRegionGroups = true,
    bool includeAppGroups = true,
    Map<String, String> localRuleSetPaths = const <String, String>{},
    bool skipUncachedRemoteRuleSets = false,
  }) {
    final nodeOutbounds = profile.nodes
        .map(
          (n) => ProxyNode.sanitizeOutbound(
            Map<String, dynamic>.from(n.outboundConfig),
          ),
        )
        .where((m) => m.isNotEmpty && (m['tag'] as String?)?.isNotEmpty == true)
        .toList();

    final nodeTags = nodeOutbounds.map((m) => m['tag'] as String).toList();
    final hasNodes = nodeTags.isNotEmpty;

    final regions = includeRegionGroups
        ? groupByRegion(nodeTags)
        : const <RegionGroup, List<String>>{};
    final apps = includeAppGroups ? appCatalog : const <AppGroup>[];

    // ---- outbounds ------------------------------------------------------
    final outbounds = <Map<String, dynamic>>[];
    final regionTags = regions.keys.map((r) => 'region-${r.id}').toList();
    final defaultTarget = hasNodes ? 'connect' : 'direct';
    final autoTarget = hasNodes ? 'auto' : 'direct';

    // app-* 必须排在 region-* 前。成员只允许 connect、region-* 与 direct，
    // 不指向 auto 或其他 app 组，保持出站引用方向单一。
    final appMembers = <String>[
      if (hasNodes) 'connect',
      ...regionTags,
      'direct',
    ];
    for (final app in apps) {
      outbounds.add({
        'type': 'selector',
        'tag': 'app-${app.id}',
        'outbounds': appMembers,
        'default': defaultTarget,
        'interrupt_exist_connections': false,
      });
    }

    // urltest 只测真实节点，不能再把组 tag 当节点嵌进去。
    for (final entry in regions.entries) {
      outbounds.add({
        'type': 'urltest',
        'tag': 'region-${entry.key.id}',
        'outbounds': entry.value,
        'url': settings.latencyTestUrl,
        'interval': '3m',
        'tolerance': 50,
      });
    }
    if (hasNodes) {
      outbounds.add({
        'type': 'urltest',
        'tag': 'auto',
        'outbounds': nodeTags,
        'url': settings.latencyTestUrl,
        'interval': '3m',
        'tolerance': 50,
      });
    }

    final connectMembers = <String>[
      if (hasNodes) 'auto',
      ...regionTags,
      'direct',
    ];
    outbounds.add({
      'type': 'selector',
      'tag': 'connect',
      'outbounds': connectMembers,
      'default': autoTarget,
      'interrupt_exist_connections': false,
    });
    outbounds.add({
      'type': 'selector',
      'tag': 'final',
      'outbounds': <String>{
        'connect',
        if (hasNodes) 'auto',
        ...regionTags,
        'direct',
      }.toList(),
      'default': defaultTarget,
      'interrupt_exist_connections': false,
    });

    outbounds.addAll(nodeOutbounds);
    outbounds.add({'type': 'direct', 'tag': 'direct'});

    // 规则集定义必须在同一份 route 块里输出，否则 DNS / 路由规则里的
    // `rule_set` 全是悬空引用（H3）。已缓存的 remote 在这里直接本地化。
    final ruleSetEntries = buildRuleSetEntries(
      settings,
      outbounds: outbounds,
      outboundTags: <String>{
        for (final outbound in outbounds)
          if (outbound['tag'] is String) outbound['tag'] as String,
      },
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    );
    final knownRuleSetTags = <String>{
      for (final entry in ruleSetEntries) entry['tag'] as String,
    };

    // ---- inbounds -------------------------------------------------------
    // 与精简合成共用同一份入站定义，设置改动在两种模式下表现一致。
    final inbounds = buildAppInbounds(settings);

    // ---- DNS ------------------------------------------------------------
    // 与精简合成共用 DNS server 构造：国内 UDP 直连、国外 DoH 走代理。
    // DoH 的 SNI 处理见 config_policy.buildDnsServer。
    // 服务器 tag 取设置里记录的真实 tag：导入配置后可能是任意名字，
    // 默认值仍是 dns-direct / dns-remote / dns-local，输出不变。
    final dnsDirectTag = settings.effectiveDnsDirectServerTag;
    final dnsRemoteTag = settings.effectiveDnsRemoteServerTag;
    final dnsLocalTag = settings.effectiveDnsLocalServerTag;
    final dnsServers = <Map<String, dynamic>>[
      // 不写 detour: 'direct'：上面的 direct 出站没有任何拨号选项，
      // sing-box 会拒绝「detour to an empty direct outbound」。不写 detour
      // 时 DNS 默认就是直连出去，效果相同。
      buildDnsServer(
        spec: settings.directDns,
        tag: dnsDirectTag,
      ),
      if (hasNodes)
        buildDnsServer(
          spec: settings.remoteDns,
          tag: dnsRemoteTag,
          detour: 'connect',
          domainResolver: dnsDirectTag,
        ),
      {'type': 'local', 'tag': dnsLocalTag},
    ];

    // 应用分组域名先于通用规则：保证解锁/原生 IP 判定走远程解析。
    // 通用规则与「路由与 DNS」页中的结构化 dnsRules 完全同源。
    //
    // 没有节点时 dns-remote 服务器根本不存在，这里必须整条丢掉指向它的
    // 规则：内核 start 时会以「initialize dns router: server not found」
    // 拒绝整份配置，连直连都起不来。
    final dnsServerTags = <String>{
      for (final server in dnsServers) server['tag'] as String,
    };
    final dnsRules = <Map<String, dynamic>>[
      if (hasNodes)
        for (final app in apps)
          {'domain_suffix': app.domains, 'server': dnsRemoteTag},
      ...dnsRulePrelude(settings, hasNodes: hasNodes),
      ...userDnsRules(settings, knownRuleSetTags: knownRuleSetTags),
    ].where((rule) {
      final target = rule['server'];
      return target is! String || target.isEmpty || dnsServerTags.contains(target);
    }).toList();

    // ---- Route ----------------------------------------------------------
    final routeRules = <Map<String, dynamic>>[
      // 应用规则与国内直连之前。这样全局模式下仍然尊重应用分组，
      // 规则模式下国内流量也不会被误送进代理。
      // 分组模板自己的代理出站叫 connect，前缀里的 Clash 全局模式规则
      // 必须直接落到它，而不是设置里记录的真实 tag（那是运行配置的出站）。
      ...routeRulePrelude(settings, hasNodes: hasNodes, proxyTag: 'connect'),
      // 应用分组：域名命中即交给对应出站
      for (final app in apps)
        {'domain_suffix': app.domains, 'outbound': 'app-${app.id}'},
      // 用户在「路由与 DNS」页编辑的结构化规则（默认含国内域名直连）。
      // 分组模板没有 proxy，用户规则的代理动作统一落到 connect。
      ...userRouteRules(
        settings,
        proxyTag: 'connect',
        knownRuleSetTags: knownRuleSetTags,
      ),
      // 国内 CIDR 兜底：只在国内直连开启时加入。
      if (settings.bypassLanAndChina)
        {'ip_cidr': _chinaCidrs, 'outbound': 'direct'},
    ];

    final dnsFinal = effectiveDnsFinal(
      settings,
      hasNodes: hasNodes,
      directTag: dnsDirectTag,
      remoteTag: dnsRemoteTag,
    );
    // 分组模板的兜底固定走 final 选择器；直连模式由 clash_mode 规则处理。
    const routeFinal = 'final';

    return {
      'log': {'level': settings.logLevel, 'timestamp': true},
      if (settings.dnsEnabled)
        'dns': {
          'servers': dnsServers,
          'rules': dnsRules,
          'final': dnsFinal,
          if (settings.dnsIndependentCache) 'independent_cache': true,
          'strategy': 'prefer_ipv4',
        },
      'inbounds': inbounds,
      'outbounds': outbounds,
      'route': {
        'auto_detect_interface': settings.routeAutoDetectInterface,
        // DNS 关闭时不能引用不存在的 dns-direct，否则内核校验失败。
        if (settings.dnsEnabled) 'default_domain_resolver': dnsDirectTag,
        if (ruleSetEntries.isNotEmpty) 'rule_set': ruleSetEntries,
        'rules': routeRules,
        'final': routeFinal,
      },
      'experimental': {
        'clash_api': clashApiSettings(settings),
        'cache_file': {'enabled': true, 'path': 'cache.db'},
      },
    };
  }

  /// 国内主要 CIDR 段（用于兜底直连）。
  ///
  /// 只列大段，精确判定交给域名规则；这里的作用是防止
  /// 某些国内服务用 IP 直连时被误送进代理。
  static const List<String> _chinaCidrs = [
    '10.0.0.0/8',
    '172.16.0.0/12',
    '192.168.0.0/16',
    '100.64.0.0/10',
    '127.0.0.0/8',
    '169.254.0.0/16',
    '1.0.1.0/24',
    '1.0.2.0/23',
    '1.0.8.0/21',
    '1.0.32.0/19',
    '1.1.0.0/24',
    '1.1.2.0/23',
    '1.1.4.0/22',
    '1.2.0.0/23',
    '14.0.0.0/8',
    '27.0.0.0/8',
    '36.0.0.0/8',
    '39.0.0.0/8',
    '42.0.0.0/8',
    '49.0.0.0/8',
    '58.0.0.0/8',
    '59.0.0.0/8',
    '60.0.0.0/8',
    '61.0.0.0/8',
    '101.0.0.0/8',
    '106.0.0.0/8',
    '110.0.0.0/8',
    '111.0.0.0/8',
    '112.0.0.0/8',
    '113.0.0.0/8',
    '114.0.0.0/8',
    '115.0.0.0/8',
    '116.0.0.0/8',
    '117.0.0.0/8',
    '118.0.0.0/8',
    '119.0.0.0/8',
    '120.0.0.0/8',
    '121.0.0.0/8',
    '122.0.0.0/8',
    '123.0.0.0/8',
    '124.0.0.0/8',
    '125.0.0.0/8',
    '171.0.0.0/8',
    '175.0.0.0/8',
    '180.0.0.0/8',
    '182.0.0.0/8',
    '183.0.0.0/8',
    '202.96.0.0/12',
    '210.0.0.0/8',
    '211.0.0.0/8',
    '218.0.0.0/8',
    '219.0.0.0/8',
    '220.0.0.0/8',
    '221.0.0.0/8',
    '222.0.0.0/8',
    '223.0.0.0/8',
  ];
}
