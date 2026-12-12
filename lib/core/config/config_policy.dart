import 'dart:convert';

import '../models/app_settings.dart';
import '../models/dns_route_options.dart';
import '../models/profile_entry.dart';
import '../models/strategy_group_config.dart';
import 'dns_route_builder.dart';
import 'rule_set_catalog.dart';

/// 配置策略：所有配置合成路径（精简合成、分组增强模板、原生 JSON、
/// 订阅模板）共用的「设置 → sing-box 配置」规则。
///
/// 单一真源：[AppSettings] 是运行时配置、配置预览与部署配置的唯一设置来源。
/// 以前精简合成与分组模板各写一套 DNS/路由，导致同一项设置在两条路径下
/// 表现不一致（例如 DNS 最终出口、国内直连开关、用户路由规则）。这里把
/// 规则组装集中到一处，任何合成器都只调用本文件的函数。
///
/// 配置来源。生成类配置（App 自己拼装的 DNS/路由）已经完整应用了设置；
/// 原生 JSON 与自定义模板则只做「主机级设置覆盖 + 用户规则合并」。
enum ConfigOrigin { generated, raw, template }

/// 「绕过局域网与中国大陆地址」关闭后不再生效的内置规则 id。
const String _cnDnsRuleId = 'dns-cn-direct';
const String _cnRouteRuleId = 'route-cn-direct';

/// 实际生效的 DNS 规则。
///
/// 关闭绕过开关时，内置的国内直连/局域网解析规则不再参与匹配，
/// 其余用户规则保持不变。
List<DnsRule> effectiveDnsRules(AppSettings settings) {
  final enabled =
      settings.dnsRules.where((rule) => rule.enabled).toList(growable: false);
  if (settings.bypassLanAndChina) return enabled;
  return enabled
      .where((rule) => rule.id != _cnDnsRuleId && !rule.ipIsPrivate)
      .toList(growable: false);
}

/// 实际生效的路由规则。关闭绕过开关时移除内置的国内直连与私有网段规则。
List<RouteRule> effectiveRouteRules(AppSettings settings) {
  final enabled = settings.routeRules
      .where((rule) => rule.enabled)
      .toList(growable: false);
  if (settings.bypassLanAndChina) return enabled;
  return enabled
      .where((rule) => rule.id != _cnRouteRuleId && !rule.ipIsPrivate)
      .toList(growable: false);
}

/// 用户可编辑的 DNS 规则（已按绕过开关与启用状态过滤）。
///
/// [knownRuleSetTags] 为 null 时按设置里启用的规则集过滤；调用方在
/// 「覆盖/混合」路径上应传入本次配置里**真实会输出**的 tag 集合，否则
/// 未缓存而被跳过的 remote 规则集仍会被规则引用，形成悬空引用。
List<Map<String, dynamic>> userDnsRules(
  AppSettings settings, {
  Set<String>? knownRuleSetTags,
}) =>
    buildDnsRules(
      effectiveDnsRules(settings),
      knownRuleSetTags: knownRuleSetTags ?? _enabledSettingsRuleSetTags(settings),
    );

/// 用户可编辑的路由规则（已按绕过开关与启用状态过滤）。
///
/// 「代理」与「直连」动作都写成当前生效配置里的**真实 tag**：导入的原生
/// 配置往往不叫 `proxy` / `direct`，写死逻辑名会留下悬空引用，混合模式下
/// 规则会被整条丢弃（内核 start 也会失败）。
List<Map<String, dynamic>> userRouteRules(
  AppSettings settings, {
  String? proxyTag,
  String? directTag,
  Set<String>? knownRuleSetTags,
}) =>
    buildRouteRules(
      effectiveRouteRules(settings),
      proxyTag: proxyTag ?? settings.effectiveRouteProxyOutboundTag,
      directTag: directTag ?? logicalDirectTag,
      knownRuleSetTags: knownRuleSetTags,
    );

Set<String> _enabledSettingsRuleSetTags(AppSettings settings) => <String>{
      for (final rs in settings.routeRuleSets)
        if (rs.enabled && rs.tag.trim().isNotEmpty) rs.tag.trim(),
    };

/// 路由规则的固定前缀，按「最具体 → 最宽泛」排列：
/// sniff → hijack-dns → 私有网段直连 → Clash 模式。
List<Map<String, dynamic>> routeRulePrelude(
  AppSettings settings, {
  required bool hasNodes,
  String? proxyTag,
}) {
  final proxy = proxyTag ?? settings.effectiveRouteProxyOutboundTag;
  return <Map<String, dynamic>>[
    {'action': 'sniff'},
    {'protocol': 'dns', 'action': 'hijack-dns'},
    if (settings.bypassLanAndChina)
      {'ip_is_private': true, 'outbound': 'direct'},
    {'clash_mode': 'direct', 'outbound': 'direct'},
    if (hasNodes) {'clash_mode': 'global', 'outbound': proxy},
  ];
}

/// DNS 规则的固定前缀：Clash 模式先于用户规则决定解析入口。
///
/// 服务器 tag 默认取设置里记录的真实 tag（导入配置时可能与约定名不同）；
/// 显式传入时以参数为准（合成器生成的服务器 tag 由它自己决定）。
List<Map<String, dynamic>> dnsRulePrelude(
  AppSettings settings, {
  required bool hasNodes,
  String? directTag,
  String? remoteTag,
}) {
  final direct = directTag ?? settings.effectiveDnsDirectServerTag;
  final remote = remoteTag ?? settings.effectiveDnsRemoteServerTag;
  return <Map<String, dynamic>>[
    {'clash_mode': 'direct', 'server': direct},
    if (hasNodes) {'clash_mode': 'global', 'server': remote},
  ];
}

/// 最终 DNS 出口。
///
/// 关闭国内直连后，不再把兜底打到直连 DNS；没有节点时仍退回直连 DNS。
String effectiveDnsFinal(
  AppSettings settings, {
  required bool hasNodes,
  String? directTag,
  String? remoteTag,
}) {
  final direct = directTag ?? settings.effectiveDnsDirectServerTag;
  final remote = remoteTag ?? settings.effectiveDnsRemoteServerTag;
  if (!hasNodes) return direct;
  if (!settings.bypassLanAndChina && settings.dnsFinal == direct) {
    return remote;
  }
  return settings.dnsFinal;
}

/// 最终出站：直连模式下无条件直连，其余情况使用设置值。
String effectiveRouteFinal(AppSettings settings) =>
    settings.routingMode == RoutingMode.direct ? 'direct' : settings.routeFinal;

/// GUI 规则里「代理」动作使用的逻辑出站名。
///
/// 结构化路由规则固定输出 `outbound: proxy`。精简合成的选择器就叫这个
/// 名字；导入配置的出站 tag 不受 App 控制，需要经
/// [resolveProfileProxyOutbound] 映射到真实出站。
const String logicalProxyTag = 'proxy';

/// 不允许被自定义策略组占用的 outbound tag。
///
/// 这些 tag 由 sing-box 或 App 的固定配置使用，重名会让路由规则指向错误
/// 的对象；`GLOBAL` 还是 Clash API 自动注入的组。
const Set<String> kReservedStrategyGroupTags = {
  'GLOBAL',
  'direct',
  'block',
  'dns-out',
};

const Set<String> _nonNodeOutboundTypes = {
  'selector',
  'urltest',
  'direct',
  'block',
  'dns',
};

/// 把用户自定义策略组注入 `root['outbounds']`。
///
/// 只做能保证内核接受的转换：
///   * 成员必须是配置里真实存在的 outbound；urltest 进一步限制为真实节点；
///   * 关键词只用来补充成员，不写进运行时配置；
///   * 重名、空成员与循环引用直接跳过，由保存前校验给出错误；
///   * 组按依赖拓扑排序，selector 可以引用另一个自定义 urltest / selector。
///
/// 生成配置、原生 JSON 与订阅模板都会经过这里，保证「策略组」页展示的组
/// 与内核实际加载的 outbounds 一致。
void injectCustomStrategyGroups(
  Map<String, dynamic> root,
  AppSettings settings, {
  ProfileEntry? profile,
}) {
  final rawOutbounds = root['outbounds'];
  final outbounds = <Map<String, dynamic>>[
    if (rawOutbounds is List)
      for (final item in rawOutbounds)
        if (item is Map) Map<String, dynamic>.from(item),
  ];

  final declaredTypes = <String, String>{};
  for (final outbound in outbounds) {
    final tag = outbound['tag'];
    final type = outbound['type'];
    if (tag is String && tag.isNotEmpty && type is String) {
      declaredTypes[tag] = type;
    }
  }

  bool isRealNode(String tag) {
    final type = declaredTypes[tag];
    return type != null && !_nonNodeOutboundTypes.contains(type);
  }

  final customByTag = <String, CustomStrategyGroup>{};
  for (final group in settings.customStrategyGroups) {
    final tag = group.tag.trim();
    if (!group.enabled ||
        tag.isEmpty ||
        kReservedStrategyGroupTags.contains(tag) ||
        declaredTypes.containsKey(tag) ||
        customByTag.containsKey(tag)) {
      continue;
    }
    customByTag[tag] = group;
  }

  // 依赖拓扑排序：被引用的自定义组先输出。循环引用在这里只是跳过尚未
  // 输出的成员，保存前的 findOutboundGraphIssues 会把它变成明确错误。
  final ordered = <String>[];
  final state = <String, int>{};
  void visit(String tag) {
    final current = state[tag] ?? 0;
    if (current == 2) return;
    if (current == 1) return;
    state[tag] = 1;
    final group = customByTag[tag];
    if (group != null) {
      for (final member in group.members) {
        final trimmed = member.trim();
        if (customByTag.containsKey(trimmed)) visit(trimmed);
      }
    }
    state[tag] = 2;
    ordered.add(tag);
  }

  for (final tag in customByTag.keys) {
    visit(tag);
  }

  var directDeclared = declaredTypes.containsKey(logicalDirectTag);
  void ensureDirect() {
    if (directDeclared) return;
    outbounds.add(<String, dynamic>{
      'type': 'direct',
      'tag': logicalDirectTag,
    });
    declaredTypes[logicalDirectTag] = 'direct';
    directDeclared = true;
  }

  for (final tag in ordered) {
    final group = customByTag[tag];
    if (group == null) continue;

    final members = <String>[];
    void addMember(String raw) {
      final member = raw.trim();
      if (member.isEmpty || members.contains(member)) return;
      if (member == logicalDirectTag) {
        ensureDirect();
        members.add(member);
        return;
      }
      // 自定义组按拓扑序输出，但循环引用时会先处理引用方。此时被引用的
      // 自定义组还没写进 declaredTypes，允许前向引用，最后统一清理真正
      // 没有输出的组，避免悬空 tag。
      if (!declaredTypes.containsKey(member) &&
          !customByTag.containsKey(member)) {
        return;
      }
      if (group.type == StrategyGroupType.urltest && !isRealNode(member)) {
        return;
      }
      if (group.type == StrategyGroupType.selector) {
        final type = declaredTypes[member];
        if (type == 'block' || type == 'dns') return;
      }
      members.add(member);
    }

    for (final member in group.members) {
      addMember(member);
    }
    final keywords = group.filterKeywords
        .map((item) => item.trim().toLowerCase())
        .where((item) => item.isNotEmpty)
        .toList(growable: false);
    if (keywords.isNotEmpty) {
      for (final entry in declaredTypes.entries) {
        if (!isRealNode(entry.key)) continue;
        final lower = entry.key.toLowerCase();
        if (keywords.any(lower.contains)) addMember(entry.key);
      }
    }
    if (members.isEmpty) continue;

    final outbound = <String, dynamic>{
      'type': group.type.id,
      'tag': tag,
      'outbounds': members,
    };
    if (group.type == StrategyGroupType.selector) {
      final saved = profile?.selectedOutboundForGroup(tag);
      final wantedDefault = group.defaultMember.trim();
      final defaultMember = saved != null && members.contains(saved)
          ? saved
          : (members.contains(wantedDefault) ? wantedDefault : members.first);
      outbound['default'] = defaultMember;
      outbound['interrupt_exist_connections'] =
          group.interruptExistConnections;
    } else {
      outbound['url'] =
          group.url.trim().isEmpty ? settings.latencyTestUrl : group.url.trim();
      outbound['interval'] =
          group.interval.trim().isEmpty ? '3m' : group.interval.trim();
      outbound['tolerance'] = group.tolerance < 0 ? 50 : group.tolerance;
    }

    outbounds.add(outbound);
    declaredTypes[tag] = group.type.id;
  }

  // 成员全无效的自定义组会被跳过；如果别的组已经引用了它，这里必须一并
  // 移除引用，否则内核 start 会报 outbound not found。
  var pruned = true;
  while (pruned) {
    pruned = false;
    final emitted = <String>{
      for (final outbound in outbounds)
        if (outbound['tag'] is String) outbound['tag'] as String,
    };
    for (var index = outbounds.length - 1; index >= 0; index--) {
      final outbound = outbounds[index];
      final outboundTag = outbound['tag'];
      if (outboundTag is! String || !customByTag.containsKey(outboundTag)) {
        continue;
      }
      final rawMembers = outbound['outbounds'];
      if (rawMembers is! List) continue;
      final members = <String>[
        for (final member in rawMembers)
          if (member is String &&
              (!customByTag.containsKey(member) || emitted.contains(member)))
            member,
      ];
      if (members.length == rawMembers.length) continue;
      pruned = true;
      if (members.isEmpty) {
        outbounds.removeAt(index);
        declaredTypes.remove(outboundTag);
        continue;
      }
      final patched = Map<String, dynamic>.from(outbound)
        ..['outbounds'] = members;
      if (patched['type'] == 'selector') {
        final currentDefault = patched['default'];
        if (currentDefault is! String || !members.contains(currentDefault)) {
          patched['default'] = members.first;
        }
      }
      outbounds[index] = patched;
    }
  }

  root['outbounds'] = outbounds;
}

/// 不能作为代理目标的出站类型：不转发流量，给它当 detour 会让 DNS 直接失效。
const Set<String> _nonProxyTypes = {'direct', 'block', 'dns'};

/// 在导入配置的出站里找出 GUI 的「代理」应当落到哪个真实出站。
///
/// 优先级：tag 为 `proxy` → tag 为 `connect` → 第一个 selector / urltest
/// → 第一个会转发流量的出站。全是直连类出站时返回 null，调用方按
/// 「没有代理」处理。
String? resolveProfileProxyOutbound(Iterable<Map> outbounds) {
  final candidates = <Map<String, dynamic>>[
    for (final outbound in outbounds)
      if (outbound['tag'] is String &&
          (outbound['tag'] as String).isNotEmpty &&
          !_nonProxyTypes.contains(outbound['type']))
        Map<String, dynamic>.from(outbound),
  ];
  for (final tag in const ['proxy', 'connect']) {
    if (candidates.any((outbound) => outbound['tag'] == tag)) return tag;
  }
  for (final type in const ['selector', 'urltest']) {
    for (final outbound in candidates) {
      if (outbound['type'] == type) return outbound['tag'] as String;
    }
  }
  return candidates.isEmpty ? null : candidates.first['tag'] as String;
}

/// GUI 规则里「直连」动作使用的逻辑出站名。
const String logicalDirectTag = 'direct';

/// 在导入配置的出站里找出 GUI 的「直连」应当落到哪个真实出站。
///
/// 优先 tag 为 `direct` 的出站，其次第一个 direct 类型的出站；没有则返回
/// null，调用方丢弃指向直连的规则。
String? resolveProfileDirectOutbound(Iterable<Map> outbounds) {
  Map<String, dynamic>? firstDirect;
  for (final outbound in outbounds) {
    final tag = outbound['tag'];
    if (tag is! String || tag.isEmpty || outbound['type'] != 'direct') continue;
    if (tag == logicalDirectTag) return tag;
    firstDirect ??= Map<String, dynamic>.from(outbound);
  }
  return firstDirect?['tag'] as String?;
}

/// 生成 `route.rule_set` 条目（所有合成路径共用）。
///
/// 关键行为：
///   * 已缓存 / 显式本地的规则集输出 `type: local`，内核启动零网络 I/O；
///   * remote 条目缺 URL 时用规则集中心模板 / 指定源渲染；
///   * [skipUncachedRemoteRuleSets] 为 true 时跳过没有本地缓存的 remote，
///     防止运行中的热重载被一次下载超时打挂；调用方必须把返回的 tag 集合
///     传给规则构建器，避免留下悬空 `rule_set` 引用。
List<Map<String, dynamic>> buildRuleSetEntries(
  AppSettings settings, {
  Iterable<Map> outbounds = const <Map>[],
  Set<String> outboundTags = const <String>{},
  bool requireExistingTags = false,
  Map<String, String> localRuleSetPaths = const <String, String>{},
  bool skipUncachedRemoteRuleSets = false,
}) {
  final out = <Map<String, dynamic>>[];
  final emitted = <String>{};
  for (final entry in settings.routeRuleSets) {
    if (!entry.enabled) continue;
    final tag = entry.tag.trim();
    if (tag.isEmpty || emitted.contains(tag)) continue;

    var resolved = entry;
    if (entry.type == RouteRuleSetType.remote) {
      final localPath = localRuleSetPaths[tag]?.trim() ?? '';
      if (localPath.isNotEmpty) {
        out.add({
          'type': RouteRuleSetType.local.id,
          'tag': tag,
          'format': entry.format.id,
          'path': localPath,
        });
        emitted.add(tag);
        continue;
      }
      if (skipUncachedRemoteRuleSets) continue;
      final url = _resolveRuleSetUrl(entry, settings);
      if (url.isEmpty) continue;
      resolved = entry.copyWith(url: url);
    }

    final built = buildRouteRuleSetEntry(
      resolved,
      outbounds: outbounds,
      outboundTags: outboundTags,
      requireExistingTags: requireExistingTags,
    );
    if (built == null) continue;
    out.add(built);
    emitted.add(tag);
  }
  return out;
}

/// 解析 remote 条目的下载地址：指定源 → 自身 url → 规则集中心模板。
String _resolveRuleSetUrl(
  RouteRuleSetEntry entry,
  AppSettings settings,
) {
  final sourceId = entry.sourceId.trim();
  if (sourceId.isNotEmpty) {
    for (final source in settings.ruleSetSources) {
      if (!source.enabled || source.id != sourceId) continue;
      final rendered = renderRuleSetUrlTemplate(
        source.urlTemplate,
        tag: entry.tag,
        format: entry.format,
      );
      if (rendered.isNotEmpty) return rendered;
    }
  }
  final own = entry.url.trim();
  if (own.isNotEmpty) return own;
  return renderRuleSetUrlTemplate(
    settings.ruleSetHubTemplate,
    tag: entry.tag,
    format: entry.format,
  );
}

/// 按设置生成完整的 `dns` 块（精简合成与「覆盖原配置」共用）。
///
/// [hasNodes] 决定是否生成经代理的 dns-remote；[proxyTag] 是 dns-remote 的
/// detour 目标，null 表示没有可用的代理出站。
///
/// [requireExistingTags] 为 true 时，规则与最终出口只能指向本块生成的
/// 服务器，指向其他服务器的规则丢弃、最终出口退回 dns-direct。导入配置
/// 的服务器 tag 是任意的，原样保留会留下悬空引用；精简合成里服务器 tag
/// 完全由 App 决定，不需要这层保护，传 false 以保持输出不变。
Map<String, dynamic> buildGeneratedDnsBlock(
  AppSettings settings, {
  required bool hasNodes,
  required String? proxyTag,
  bool requireExistingTags = false,
  Iterable<Map> outbounds = const <Map>[],
  Set<String>? knownRuleSetTags,
}) {
  // 服务器 tag 取设置里记录的真实 tag（精简合成与分组模板的默认值就是
  // dns-direct / dns-remote / dns-local，输出不变）。
  final directTag = settings.effectiveDnsDirectServerTag;
  final remoteTag = settings.effectiveDnsRemoteServerTag;
  final localTag = settings.effectiveDnsLocalServerTag;
  final servers = <Map<String, dynamic>>[
    // 不写 detour 到 direct：空的 direct 出站会被内核拒绝，
    // 不写 detour 时 DNS 默认就是直连出去，效果相同。
    buildDnsServer(spec: settings.directDns, tag: directTag),
    if (hasNodes)
      buildDnsServer(
        spec: settings.remoteDns,
        tag: remoteTag,
        detour: proxyTag,
        domainResolver: directTag,
      ),
    {'type': 'local', 'tag': localTag},
  ];

  // 自定义服务器追加在内置三项之后。同名 tag 以内置角色为准（内置 tag 是
  // dnsFinal / 规则前缀的默认目标，被覆盖会让引用语义错位），重复的只保留
  // 第一条，保证 `servers` 里没有重复 tag。
  //
  // fakeip 服务器在 sing-box 1.14 是自包含的 typed server，不需要额外的
  // `dns.fakeip` 根配置（旧版写法已随 1.12 迁移移除）。
  final customServers = <CustomDnsServer>[
    for (final custom in settings.customDnsServers)
      if (custom.enabled && custom.isUsable) custom,
  ];
  final serverTags = <String>{
    for (final server in servers) server['tag'] as String,
    for (final custom in customServers) custom.tag.trim(),
  };
  // 自定义服务器的 detour 也要过「空 direct 出站」检查。精简合成没有把
  // 出站传进来，用一条合成的空 direct 兜底：生成配置里的 direct 出站
  // 恒为空，指向它的 detour 必须省略。
  final detourOutbounds = outbounds.isNotEmpty
      ? outbounds
      : const <Map>[
          {'type': 'direct', 'tag': logicalDirectTag},
          // 精简配置一定有一个叫 proxy 的 selector（没有节点时它只含
          // direct），自定义服务器的 detour 指向它是合法的。
          {'type': 'selector', 'tag': logicalProxyTag},
        ];
  final emittedTags = <String>{for (final server in servers) server['tag'] as String};
  for (final custom in customServers) {
    final tag = custom.tag.trim();
    if (!emittedTags.add(tag)) continue;
    servers.add(
      buildCustomDnsServerEntry(
        custom,
        outbounds: detourOutbounds,
        serverTags: serverTags,
      ),
    );
  }

  final rules = <Map<String, dynamic>>[];
  for (final rule in <Map<String, dynamic>>[
    ...dnsRulePrelude(
      settings,
      hasNodes: hasNodes,
      directTag: directTag,
      remoteTag: remoteTag,
    ),
    ...userDnsRules(settings, knownRuleSetTags: knownRuleSetTags),
  ]) {
    if (!requireExistingTags || _dnsRuleTargetExists(rule, serverTags)) {
      rules.add(rule);
    }
  }

  var dnsFinal = effectiveDnsFinal(
    settings,
    hasNodes: hasNodes,
    directTag: directTag,
    remoteTag: remoteTag,
  );
  if (requireExistingTags && !serverTags.contains(dnsFinal)) {
    dnsFinal = directTag;
  }

  return {
    'servers': servers,
    'rules': rules,
    'final': dnsFinal,
    if (settings.dnsIndependentCache) 'independent_cache': true,
  };
}

/// 按设置生成完整的 `route` 块（精简合成与「覆盖原配置」共用）。
///
/// 规则里的 `proxy` / `direct` 在 [proxyTag] / [directTag] 与逻辑名不同时
/// 改写成真实 tag。[requireExistingTags] 为 true 时：没有对应的出站就丢弃
/// 指向它的规则；最终出口必须是真实存在的出站（见 [_resolveGeneratedFinal]）。
Map<String, dynamic> buildGeneratedRouteBlock(
  AppSettings settings, {
  required bool hasNodes,
  required String? proxyTag,
  String? directTag = logicalDirectTag,
  Set<String> outboundTags = const <String>{},
  bool requireExistingTags = false,
  Iterable<Map> outbounds = const <Map>[],
  Map<String, String> localRuleSetPaths = const <String, String>{},
  bool skipUncachedRemoteRuleSets = false,
  Set<String> extraKnownRuleSetTags = const <String>{},
  Set<String>? dnsServerTags,
}) {
  // 先算出真实会输出的规则集，规则里的 rule_set 只能引用这些 tag。
  final ruleSets = buildRuleSetEntries(
    settings,
    outbounds: outbounds,
    outboundTags: outboundTags,
    requireExistingTags: requireExistingTags,
    localRuleSetPaths: localRuleSetPaths,
    skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
  );
  final knownRuleSetTags = <String>{
    for (final entry in ruleSets)
      if (entry['tag'] is String) entry['tag'] as String,
    ...extraKnownRuleSetTags,
  };

  // DNS 关闭时不会生成 dns 块，任何 resolve 规则都会指向不存在的服务器，
  // 因此这里必须用空集合把它们全部过滤掉。
  final resolverTags = dnsServerTags ??
      (settings.dnsEnabled
          ? <String>{
              settings.effectiveDnsDirectServerTag,
              settings.effectiveDnsLocalServerTag,
              if (hasNodes) settings.effectiveDnsRemoteServerTag,
              for (final custom in settings.customDnsServers)
                if (custom.enabled && custom.isUsable) custom.tag.trim(),
            }
          : const <String>{});

  final rules = <Map<String, dynamic>>[];
  for (final rule in <Map<String, dynamic>>[
    ...routeRulePrelude(settings, hasNodes: hasNodes, proxyTag: proxyTag),
    ...userRouteRules(
      settings,
      proxyTag: proxyTag,
      knownRuleSetTags: knownRuleSetTags,
    ),
  ]) {
    if (!_resolveRuleTargetExists(rule, resolverTags)) continue;
    final target = rule['outbound'];
    // sniff / hijack-dns 等动作规则没有出站目标，原样保留。
    if (target is! String) {
      rules.add(rule);
      continue;
    }
    String? mapped;
    if (target == logicalProxyTag) {
      mapped = proxyTag;
    } else if (target == logicalDirectTag) {
      mapped = directTag;
    } else {
      mapped = target;
    }
    if (mapped == null || mapped.isEmpty) {
      // 没有对应的出站：保留一条指向不存在 tag 的规则会让内核拒绝整份
      // 配置，只能丢弃。精简配置一定有 proxy / direct，不会走到这里。
      if (!requireExistingTags) rules.add(rule);
    } else if (mapped == target) {
      rules.add(rule);
    } else {
      rules.add({...rule, 'outbound': mapped});
    }
  }

  var routeFinal = effectiveRouteFinal(settings);
  if (requireExistingTags) {
    routeFinal = _resolveGeneratedFinal(
      routeFinal,
      proxyTag: proxyTag,
      directTag: directTag,
      outboundTags: outboundTags,
    );
  }

  // default_domain_resolver 只能指向真实存在的服务器：设置里指定的解析器
  // 不存在时退回直连服务器，否则内核 start 报 server not found。
  final wantedResolver = settings.routeDefaultDomainResolver.trim();
  final dnsDirectTag = settings.effectiveDnsDirectServerTag;
  String? defaultResolver;
  if (resolverTags.isNotEmpty) {
    if (wantedResolver.isNotEmpty && resolverTags.contains(wantedResolver)) {
      defaultResolver = wantedResolver;
    } else if (resolverTags.contains(dnsDirectTag)) {
      defaultResolver = dnsDirectTag;
    } else {
      defaultResolver = resolverTags.first;
    }
  }

  return {
    'auto_detect_interface': settings.routeAutoDetectInterface,
    // DNS 关闭时不能引用不存在的 dns-direct，否则内核校验失败。
    // tag 取设置里的直连服务器名：导入配置后它可能不叫 dns-direct。
    if (settings.dnsEnabled && defaultResolver != null)
      'default_domain_resolver': defaultResolver,
    if (settings.routeFindProcess) 'find_process': true,
    if (settings.routeOverrideAndroidVpn) 'override_android_vpn': true,
    if (settings.routeDefaultInterface.trim().isNotEmpty)
      'default_interface': settings.routeDefaultInterface.trim(),
    if (settings.routeDefaultMark > 0)
      'default_mark': settings.routeDefaultMark,
    // default_network_strategy 与 default_interface 互斥（内核会拒绝同时
    // 出现）。用户显式指定了网卡时以网卡为准，省略网络策略。
    if (settings.routeDefaultNetworkStrategy.trim().isNotEmpty &&
        settings.routeDefaultInterface.trim().isEmpty)
      'default_network_strategy': settings.routeDefaultNetworkStrategy.trim(),
    if (settings.routeDefaultNetworkType.isNotEmpty)
      'default_network_type': settings.routeDefaultNetworkType,
    if (settings.routeDefaultFallbackNetworkType.isNotEmpty)
      'default_fallback_network_type':
          settings.routeDefaultFallbackNetworkType,
    if (settings.routeDefaultFallbackDelay.trim().isNotEmpty)
      'default_fallback_delay': settings.routeDefaultFallbackDelay.trim(),
    if (ruleSets.isNotEmpty) 'rule_set': ruleSets,
    'rules': rules,
    'final': routeFinal,
  };
}

/// DNS 规则是否指向已生成的服务器；`reject` 等动作规则没有目标，视为有效。
bool _dnsRuleTargetExists(Map<String, dynamic> rule, Set<String> serverTags) {
  final server = rule['server'];
  return server is! String || server.isEmpty || serverTags.contains(server);
}

/// `resolve` 动作的 `server` 必须指向真实存在的 DNS 服务器。
///
/// 与 `rule_set` 一样，这类悬空引用 `check config` 不报，只有内核真正启动
/// 解析器时才暴露。
bool _resolveRuleTargetExists(
  Map<String, dynamic> rule,
  Set<String> serverTags,
) {
  if (rule['action'] != 'resolve') return true;
  final server = rule['server'];
  return server is! String || server.isEmpty || serverTags.contains(server);
}

/// `proxy` / `direct` 映射到导入配置里的真实出站，没有则分别退到代理出站
/// 或直连；设置里的其他 tag 必须在配置里真实存在，否则同样回退。
String _resolveGeneratedFinal(
  String wanted, {
  required String? proxyTag,
  required String? directTag,
  required Set<String> outboundTags,
}) {
  if (wanted == logicalProxyTag) return proxyTag ?? directTag ?? wanted;
  if (wanted == logicalDirectTag) return directTag ?? proxyTag ?? wanted;
  if (outboundTags.contains(wanted)) return wanted;
  return proxyTag ?? directTag ?? wanted;
}

/// App 托管的入站：Mixed 代理 + 可选 TUN。
List<Map<String, dynamic>> buildAppInbounds(AppSettings settings) {
  return <Map<String, dynamic>>[
    {
      'type': 'mixed',
      'tag': 'mixed-in',
      'listen': settings.allowLan ? '0.0.0.0' : '127.0.0.1',
      'listen_port': settings.mixedPort,
    },
    if (settings.tunEnabled) tunInbound(settings),
  ];
}

/// TUN 入站定义（运行时与所有模板共用）。
Map<String, dynamic> tunInbound(AppSettings settings) => {
      'type': 'tun',
      'tag': 'tun-in',
      'address': const ['172.19.0.1/30', 'fdfe:dcba:9876::1/126'],
      'mtu': settings.tunMtu,
      'auto_route': true,
      'strict_route': settings.tunStrictRoute,
      'stack': settings.tunStack.value,
    };

/// direct 出站是否「空」：除 type/tag/default 之外没有任何拨号选项。
///
/// sing-box 在 `common/dialer/detour.go` 中规定：DNS server 的 `detour`
/// 指向一个空的 direct 出站时直接报错
/// `detour to an empty direct outbound makes no sense`，内核启动失败。
/// 只有出站真的带了 bind_interface / routing_mark 等拨号字段时，
/// `detour: direct` 才有意义。
///
/// 采用白名单而非黑名单：只有明确认识的拨号字段才算「非空」，
/// 未知字段（含 Clash 专有字段）不会让一个实际为空的出站被误判为非空。
bool isEmptyDirectOutbound(Map outbound) {
  if (outbound['type'] != 'direct') return false;
  for (final key in outbound.keys) {
    final field = key.toString();
    if (_directDialFields.contains(field)) {
      final value = outbound[key];
      if (value != null && value != false && value != '' && value != 0) {
        return false;
      }
    }
  }
  return true;
}

/// 让 direct 出站「非空」的拨号字段（DialerOptions 的子集）。
const Set<String> _directDialFields = {
  'bind_interface',
  'inet4_bind_address',
  'inet6_bind_address',
  'routing_mark',
  'reuse_addr',
  'connect_timeout',
  'tcp_fast_open',
  'tcp_multi_path',
  'udp_fragment',
  'domain_resolver',
  'domain_strategy',
  'fallback_delay',
  'detour',
};

/// 给 DNS server 填 `detour`：目标为空 direct 出站时返回 null。
///
/// DNS 经由空 direct 出站没有任何效果，还会被内核拒绝；
/// 调用方据此省略 detour 字段，而不是写入。目标出站不存在时原样返回，
/// 由出站引用图校验负责报告悬空引用。
String? resolveDnsDetour(String? outbound, Iterable<Map> outbounds) {
  if (outbound == null || outbound.isEmpty) return null;
  for (final item in outbounds) {
    if (item['tag'] == outbound) {
      return isEmptyDirectOutbound(item) ? null : outbound;
    }
  }
  return outbound;
}

/// Clash API 控制面设置（运行时与所有模板共用）。
Map<String, dynamic> clashApiSettings(AppSettings settings) => {
      'external_controller': settings.clashApiAddress,
      'secret': settings.clashApiSecret,
      'default_mode': settings.routingMode.apiValue,
    };

/// 从设置里的 DNS 地址生成 sing-box v1.14 DNS server 条目。
///
/// 支持 `https://`（DoH）、`tls://`（DoT）与 `udp://`/`host:port`。
/// 所有合成器共用本函数，避免分组模板与精简配置生成不同的 DNS 结构。
///
/// DoH 的 `tls.server_name` 会把已知公共 DNS 的裸 IP 反查成证书域名
/// （例如 1.1.1.1 → cloudflare-dns.com）。用户常把远程 DNS 填成
/// `https://1.1.1.1/dns-query`，若直接把 IP 当作 SNI，证书校验会失败，
/// 整个 DNS 解析都会挂掉。
Map<String, dynamic> buildDnsServer({
  required String spec,
  required String tag,
  String? detour,
  String? domainResolver,
}) {
  final trimmed = spec.trim();
  final lower = trimmed.toLowerCase();

  if (lower.startsWith('https://') || lower.startsWith('tls://')) {
    final isHttps = lower.startsWith('https://');
    final uri = Uri.parse(trimmed);
    final serverHost = uri.host.isEmpty ? '1.1.1.1' : uri.host;
    final isIp = isIpAddress(serverHost);
    final path = uri.path.isEmpty || uri.path == '/' ? '/dns-query' : uri.path;
    return {
      'type': isHttps ? 'https' : 'tls',
      'tag': tag,
      'server': serverHost,
      if (uri.hasPort) 'server_port': uri.port,
      if (isHttps) 'path': path,
      'tls': {
        'enabled': true,
        'server_name': _dohServerName(serverHost),
      },
      'detour': ?detour,
      if (!isIp && domainResolver != null) 'domain_resolver': domainResolver,
    };
  }

  final cleanHost = trimmed
      .replaceFirst(RegExp(r'^udp://', caseSensitive: false), '')
      .trim();
  final parts = cleanHost.split(':');
  final host = parts.first.isEmpty ? '223.5.5.5' : parts.first;
  final port = parts.length == 2 ? int.tryParse(parts[1]) : null;
  final isIp = isIpAddress(host);

  return {
    'type': 'udp',
    'tag': tag,
    'server': host,
    if (port != null && port > 0) 'server_port': port,
    'detour': ?detour,
    if (!isIp && domainResolver != null) 'domain_resolver': domainResolver,
  };
}

/// 裸 IP 判定（IPv4 点分十进制或含冒号的 IPv6）。
bool isIpAddress(String host) {
  final ipv4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');
  return ipv4.hasMatch(host) || host.contains(':');
}

/// 已知公共 DNS 的 IP → 证书域名；未知的裸 IP 返回 null。
///
/// 自定义 DoH 服务器用：猜错 SNI 会让证书校验失败、整个解析挂掉，
/// 所以未知 IP 宁可交给内核按 IP 校验证书，也不套用 cloudflare 的域名。
String? knownDnsTlsServerName(String host) => _knownDnsIps[host];

/// 已知公共 DNS 的 IP → 证书域名。
String _dohServerName(String host) {
  final mapped = knownDnsTlsServerName(host);
  if (mapped != null) return mapped;
  return isIpAddress(host) ? 'cloudflare-dns.com' : host;
}

const Map<String, String> _knownDnsIps = <String, String>{
  '1.1.1.1': 'cloudflare-dns.com',
  '1.0.0.1': 'cloudflare-dns.com',
  '8.8.8.8': 'dns.google',
  '8.8.4.4': 'dns.google',
  '9.9.9.9': 'dns.quad9.net',
  '149.112.112.112': 'dns.quad9.net',
  '208.67.222.222': 'doh.opendns.com',
  '208.67.220.220': 'doh.opendns.com',
  '223.5.5.5': 'dns.alidns.com',
  '119.29.29.29': 'doh.pub',
};

/// 把当前设置覆盖到任意配置上，返回新的 Map（不修改入参）。
///
/// 覆盖范围：
///   * `log.level` —— 内核日志级别；
///   * `inbounds` —— 保留配置自有的其它入站，替换 Mixed/TUN 为当前设置；
///   * `experimental.clash_api` —— 始终跟随 App 设置；
///   * `dns` / `route` —— 对原生 JSON 与自定义模板追加用户规则并校准
///     最终出口/自动探测。生成类配置已由各自合成器应用过，不需要重复。
///   * 「覆盖原配置的 DNS / 路由」两个独立开关
///     （[AppSettings.overrideProfileDns] / [AppSettings.overrideProfileRoute]）
///     打开时，原生 JSON 与自定义模板的 `dns` 块或 `route.rules` /
///     `route.final` 分别整体替换为按设置生成的结果，支持 4 种正交组合。
///
/// [localRuleSetPaths] 把已缓存的 remote 规则集改写为 `type: local`；
/// [skipUncachedRemoteRuleSets] 为 true 时跳过未缓存的 remote，避免运行时
/// 热重载被下载超时拖垮。
Map<String, dynamic> applySettingsOverlay(
  Map<String, dynamic> input,
  AppSettings settings, {
  ConfigOrigin origin = ConfigOrigin.generated,
  ProfileEntry? profile,
  Map<String, String> localRuleSetPaths = const <String, String>{},
  bool skipUncachedRemoteRuleSets = false,
}) {
  final root = _deepCopy(input);

  final log = root['log'] is Map
      ? Map<String, dynamic>.from(root['log'] as Map)
      : <String, dynamic>{};
  log['level'] = settings.logLevel;
  log['timestamp'] = true;
  root['log'] = log;

  final inbounds = <Map<String, dynamic>>[
    for (final inbound in _asMapList(root['inbounds']))
      if (inbound['type'] != 'mixed' && inbound['type'] != 'tun') inbound,
    ...buildAppInbounds(settings),
  ];
  root['inbounds'] = inbounds;

  final experimental = root['experimental'] is Map
      ? Map<String, dynamic>.from(root['experimental'] as Map)
      : <String, dynamic>{};
  final clashApi = experimental['clash_api'] is Map
      ? Map<String, dynamic>.from(experimental['clash_api'] as Map)
      : <String, dynamic>{};
  // 只覆盖 App 管理的字段，保留模板自带的 external_ui 等扩展项。
  clashApi.addAll(clashApiSettings(settings));
  experimental['clash_api'] = clashApi;
  root['experimental'] = experimental;

  // 自定义策略组必须在 DNS / 路由覆盖之前注入：后面的规则存在性检查与
  // route.final 校准都要看到这些新 outbound。
  injectCustomStrategyGroups(root, settings, profile: profile);

  final overrideDns =
      settings.overrideProfileDns && origin != ConfigOrigin.generated;
  final overrideRoute =
      settings.overrideProfileRoute && origin != ConfigOrigin.generated;

  if (overrideDns) {
    _replaceProfileDns(
      root,
      settings,
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    );
  } else if (!settings.dnsEnabled) {
    root.remove('dns');
    // 原生 JSON / 模板可能残留 default_domain_resolver；DNS 关闭后它指向
    // 不存在的 server，会被内核拒绝。
    final route = root['route'];
    if (route is Map && route.containsKey('default_domain_resolver')) {
      final copy = Map<String, dynamic>.from(route)
        ..remove('default_domain_resolver');
      root['route'] = copy;
    }
    // 整个 dns 块都没了，出站/入站/端点上任何 domain_resolver 都是悬空引用。
    // 内核在拨号器初始化时才解析它，表现为
    // `initialize outbound[0]: domain resolver not found: orig-dns`，
    // check config 抓不到。必须全部清掉。
    _dropStaleDomainResolvers(root);
  } else if (origin != ConfigOrigin.generated) {
    _overlayDns(
      root,
      settings,
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    );
  }

  if (overrideRoute) {
    _replaceProfileRoute(
      root,
      settings,
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    );
  } else {
    _overlayRoute(
      root,
      settings,
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    );
  }

  _ensureCacheFile(root);
  return root;
}

/// 「覆盖原配置的 DNS」：只替换 `dns` 块，路由规则保持原配置。
///
/// DNS 服务器被整体替换后，原配置出站 / 入站上的 `domain_resolver`、以及
/// `route.default_domain_resolver` 与 `action: resolve` 规则里的旧 server
/// 都会悬空，必须同步校准。路由规则本身保留（除非路由开关也打开）。
void _replaceProfileDns(
  Map<String, dynamic> root,
  AppSettings settings, {
  required Map<String, String> localRuleSetPaths,
  required bool skipUncachedRemoteRuleSets,
}) {
  final outbounds = _asMapList(root['outbounds']);
  final proxyTag = resolveProfileProxyOutbound(outbounds);
  final outboundTags = <String>{
    for (final outbound in outbounds)
      if (outbound['tag'] is String) outbound['tag'] as String,
  };
  final route = root['route'] is Map
      ? Map<String, dynamic>.from(root['route'] as Map)
      : <String, dynamic>{};
  final preservedRuleSetTags = <String>{
    for (final entry in _asMapList(route['rule_set']))
      if (entry['tag'] is String) entry['tag'] as String,
  };
  final effectiveRuleSetTags = <String>{
    for (final entry in buildRuleSetEntries(
      settings,
      outbounds: outbounds,
      outboundTags: outboundTags,
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    ))
      if (entry['tag'] is String) entry['tag'] as String,
  };
  final knownRuleSetTags = <String>{
    ...preservedRuleSetTags,
    ...effectiveRuleSetTags,
  };

  if (!settings.dnsEnabled) {
    root.remove('dns');
    route.remove('default_domain_resolver');
    // 整个 dns 块都没了：resolve 规则的 server 一定悬空，只能丢弃。
    route['rules'] = <Map<String, dynamic>>[
      for (final rule in _asMapList(route['rules']))
        if (rule['action'] != 'resolve') rule,
    ];
    root['route'] = route;
    _dropStaleDomainResolvers(root);
    return;
  }

  final dns = buildGeneratedDnsBlock(
    settings,
    hasNodes: proxyTag != null,
    proxyTag: proxyTag,
    requireExistingTags: true,
    outbounds: outbounds,
    knownRuleSetTags: knownRuleSetTags,
  );
  root['dns'] = dns;
  _dropStaleDomainResolvers(root, dns);

  final serverTags = <String>{
    for (final server in _asMapList(dns['servers']))
      if (server['tag'] is String) server['tag'] as String,
  };
  final fallbackResolver = serverTags.contains(
    settings.effectiveDnsDirectServerTag,
  )
      ? settings.effectiveDnsDirectServerTag
      : (serverTags.isEmpty ? null : serverTags.first);

  final currentResolver = route['default_domain_resolver'];
  if (currentResolver is String &&
      currentResolver.isNotEmpty &&
      !serverTags.contains(currentResolver)) {
    if (fallbackResolver != null) {
      route['default_domain_resolver'] = fallbackResolver;
    } else {
      route.remove('default_domain_resolver');
    }
  }

  final resolvedRules = <Map<String, dynamic>>[];
  for (final rule in _asMapList(route['rules'])) {
    if (rule['action'] == 'resolve') {
      final server = rule['server'];
      if (server is String &&
          server.isNotEmpty &&
          !serverTags.contains(server)) {
        if (fallbackResolver == null) continue;
        resolvedRules.add({...rule, 'server': fallbackResolver});
        continue;
      }
    }
    resolvedRules.add(rule);
  }
  route['rules'] = resolvedRules;
  root['route'] = route;
}

/// 「覆盖原配置的路由」：只替换 `route.rules` / `route.final` / `rule_set`。
///
/// 原配置的 DNS 保持不动；生成的 `default_domain_resolver` 会基于**实际
/// 保留的** `dns.servers` 校验，避免写出设置里默认但原配置没有的 tag。
void _replaceProfileRoute(
  Map<String, dynamic> root,
  AppSettings settings, {
  required Map<String, String> localRuleSetPaths,
  required bool skipUncachedRemoteRuleSets,
}) {
  final outbounds = _asMapList(root['outbounds']);
  final proxyTag = resolveProfileProxyOutbound(outbounds);
  final directTag = resolveProfileDirectOutbound(outbounds);
  final outboundTags = <String>{
    for (final outbound in outbounds)
      if (outbound['tag'] is String) outbound['tag'] as String,
  };

  final dns = root['dns'];
  final Set<String> dnsServerTags = settings.dnsEnabled && dns is Map
      ? <String>{
          for (final server in _asMapList(dns['servers']))
            if (server['tag'] is String) server['tag'] as String,
        }
      : const <String>{};

  final route = root['route'] is Map
      ? Map<String, dynamic>.from(root['route'] as Map)
      : <String, dynamic>{};
  final preservedRuleSets = _localizePreservedRuleSets(
    _asMapList(route['rule_set']),
    localRuleSetPaths,
  );
  final preservedTags = <String>{
    for (final entry in preservedRuleSets)
      if (entry['tag'] is String) entry['tag'] as String,
  };
  final generated = buildGeneratedRouteBlock(
    settings,
    hasNodes: proxyTag != null,
    proxyTag: proxyTag,
    directTag: directTag,
    outboundTags: outboundTags,
    requireExistingTags: true,
    outbounds: outbounds,
    localRuleSetPaths: localRuleSetPaths,
    skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    extraKnownRuleSetTags: preservedTags,
    dnsServerTags: dnsServerTags,
  );
  final generatedRuleSets = _asMapList(generated.remove('rule_set'));
  final mergedRuleSets = _mergeRuleSets(preservedRuleSets, generatedRuleSets);
  route
    ..remove('default_domain_resolver')
    ..addAll(generated);
  if (mergedRuleSets.isEmpty) {
    route.remove('rule_set');
  } else {
    route['rule_set'] = mergedRuleSets;
  }
  root['route'] = route;
}

/// 默认开启 `experimental.cache_file`，让 remote 规则集跨重启复用缓存。
///
/// 原配置已经写了 `cache_file`（包括显式 `enabled: false`）时原样保留：
/// 用户的显式选择优先。
void _ensureCacheFile(Map<String, dynamic> root) {
  final experimental = root['experimental'] is Map
      ? Map<String, dynamic>.from(root['experimental'] as Map)
      : <String, dynamic>{};
  if (experimental['cache_file'] is! Map) {
    experimental['cache_file'] = <String, dynamic>{
      'enabled': true,
      'path': 'cache.db',
    };
  }
  root['experimental'] = experimental;
}

/// 把保留下来的原配置 `remote` 规则集在本地已有缓存时改写为 `type: local`，
/// 避免混合模式或只覆盖路由时内核在 start 阶段重复联网拉取 `.srs`。
List<Map<String, dynamic>> _localizePreservedRuleSets(
  List<Map<String, dynamic>> preserved,
  Map<String, String> localRuleSetPaths,
) {
  if (preserved.isEmpty || localRuleSetPaths.isEmpty) return preserved;
  return <Map<String, dynamic>>[
    for (final entry in preserved)
      if (entry['type'] == RouteRuleSetType.remote.id &&
          entry['tag'] is String &&
          (localRuleSetPaths[entry['tag'] as String]?.trim().isNotEmpty ??
              false))
        <String, dynamic>{
          'type': RouteRuleSetType.local.id,
          'tag': entry['tag'],
          'format': entry['format'] ?? RouteRuleSetFormat.binary.id,
          'path': localRuleSetPaths[entry['tag'] as String]!.trim(),
        }
      else
        entry,
  ];
}

/// 按 tag 合并规则集。
///
/// [preferGenerated] 为 true（「覆盖原配置」）时同名条目用生成结果替换；
/// 为 false（混合模式）时原配置优先，只追加设置里新增的条目——原配置的
/// 条目可能带界面没有的扩展字段，整体替换会丢数据。
List<Map<String, dynamic>> _mergeRuleSets(
  List<Map<String, dynamic>> preserved,
  List<Map<String, dynamic>> generated, {
  bool preferGenerated = true,
}) {
  if (generated.isEmpty) return preserved;
  final generatedByTag = <String, Map<String, dynamic>>{
    for (final entry in generated)
      if (entry['tag'] is String) entry['tag'] as String: entry,
  };
  final merged = <Map<String, dynamic>>[];
  final seen = <String>{};
  for (final entry in preserved) {
    final tag = entry['tag'];
    if (tag is! String) {
      merged.add(entry);
      continue;
    }
    if (!seen.add(tag)) continue;
    merged.add(
      preferGenerated ? (generatedByTag[tag] ?? entry) : entry,
    );
  }
  for (final entry in generated) {
    final tag = entry['tag'];
    if (tag is! String || !seen.add(tag)) continue;
    merged.add(entry);
  }
  return merged;
}

/// 丢弃指向已不存在 DNS 服务器的 `domain_resolver`。
///
/// 原配置的 DNS 服务器被整体替换后，出站/入站上残留的
/// `domain_resolver` 会留下悬空引用；内核在拨号器初始化时才解析它，
/// 表现为启动失败而不是 check 报错。去掉字段后内核退回
/// `route.default_domain_resolver`，解析路径仍然由本页设置决定。
///
/// [dns] 为 null 表示整个 `dns` 块已被删除（`dnsEnabled == false`）：此时
/// 任何 `domain_resolver` 都没有可指向的服务器，全部清掉。
void _dropStaleDomainResolvers(
  Map<String, dynamic> root, [
  Map<String, dynamic>? dns,
]) {
  final Set<String>? serverTags = dns == null
      ? null
      : <String>{
          for (final server in _asMapList(dns['servers']))
            if (server['tag'] is String) server['tag'] as String,
        };
  for (final key in const ['outbounds', 'inbounds', 'endpoints']) {
    final items = root[key];
    if (items is! List) continue;
    root[key] = <Object>[
      for (final item in items)
        if (item is! Map)
          item
        else ...[
          _withoutStaleDomainResolver(
            Map<String, dynamic>.from(item),
            serverTags,
          ),
        ],
    ];
  }
}

/// [serverTags] 为 null 时无条件移除 `domain_resolver`（DNS 块已整体删除）。
Map<String, dynamic> _withoutStaleDomainResolver(
  Map<String, dynamic> item,
  Set<String>? serverTags,
) {
  final resolver = item['domain_resolver'];
  if (resolver == null) return item;
  if (serverTags == null) {
    return Map<String, dynamic>.from(item)..remove('domain_resolver');
  }
  final server = resolver is Map ? resolver['server'] : resolver;
  if (server is! String || server.isEmpty || serverTags.contains(server)) {
    return item;
  }
  return Map<String, dynamic>.from(item)..remove('domain_resolver');
}

void _overlayDns(
  Map<String, dynamic> root,
  AppSettings settings, {
  required Map<String, String> localRuleSetPaths,
  required bool skipUncachedRemoteRuleSets,
}) {
  final dns = root['dns'];
  if (dns is! Map) return;

  final map = Map<String, dynamic>.from(dns);
  final servers = _asMapList(map['servers']);
  final serverTags = <String>{
    for (final server in servers)
      if (server['tag'] is String) server['tag'] as String,
  };
  final rules = _asMapList(map['rules']);
  final seen = <String>{for (final rule in rules) canonicalJson(rule)};

  // 规则里的 rule_set 只能引用最终 route.rule_set 里真实存在的 tag：
  // 原配置保留下来的定义 + 本次会追加的设置条目（跳过未缓存 remote）。
  final preservedRuleSetTags = <String>{
    for (final entry in _asMapList(_routeMap(root)['rule_set']))
      if (entry['tag'] is String) entry['tag'] as String,
  };
  final appendedRuleSetTags = <String>{
    for (final entry in buildRuleSetEntries(
      settings,
      outbounds: _asMapList(root['outbounds']),
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    ))
      if (entry['tag'] is String) entry['tag'] as String,
  };
  final knownRuleSetTags = <String>{
    ...preservedRuleSetTags,
    ...appendedRuleSetTags,
  };

  for (final rule in userDnsRules(
    settings,
    knownRuleSetTags: knownRuleSetTags,
  )) {
    final server = rule['server'];
    // 自定义模板的服务器 tag 可能与 App 设置不同，找不到就跳过，
    // 避免生成一条指向不存在服务器的 DNS 规则。
    if (server is String && server.isNotEmpty && !serverTags.contains(server)) {
      continue;
    }
    if (seen.add(canonicalJson(rule))) rules.add(rule);
  }
  map['rules'] = rules;

  if (serverTags.contains(settings.dnsFinal)) {
    map['final'] = settings.dnsFinal;
  }
  if (settings.dnsIndependentCache) {
    map['independent_cache'] = true;
  } else {
    map.remove('independent_cache');
  }
  root['dns'] = map;
}

void _overlayRoute(
  Map<String, dynamic> root,
  AppSettings settings, {
  required Map<String, String> localRuleSetPaths,
  required bool skipUncachedRemoteRuleSets,
}) {
  final route = root['route'] is Map
      ? Map<String, dynamic>.from(root['route'] as Map)
      : <String, dynamic>{};
  route['auto_detect_interface'] = settings.routeAutoDetectInterface;

  // 混合模式只「加」不「删」：这些字段的默认值表示「未配置」，原配置里
  // 已有的值（可能来自导入时无法映射的写法）保持不变，避免把用户配置
  // 悄悄改掉。
  if (settings.routeFindProcess) route['find_process'] = true;
  if (settings.routeOverrideAndroidVpn) route['override_android_vpn'] = true;
  if (settings.routeDefaultInterface.trim().isNotEmpty) {
    route['default_interface'] = settings.routeDefaultInterface.trim();
  }
  if (settings.routeDefaultMark > 0) {
    route['default_mark'] = settings.routeDefaultMark;
  }
  if (settings.routeDefaultNetworkStrategy.trim().isNotEmpty &&
      settings.routeDefaultInterface.trim().isEmpty) {
    route['default_network_strategy'] =
        settings.routeDefaultNetworkStrategy.trim();
  }
  if (settings.routeDefaultNetworkType.isNotEmpty) {
    route['default_network_type'] = settings.routeDefaultNetworkType;
  }
  if (settings.routeDefaultFallbackNetworkType.isNotEmpty) {
    route['default_fallback_network_type'] =
        settings.routeDefaultFallbackNetworkType;
  }
  if (settings.routeDefaultFallbackDelay.trim().isNotEmpty) {
    route['default_fallback_delay'] = settings.routeDefaultFallbackDelay.trim();
  }

  final rules = _asMapList(route['rules']);
  final seen = <String>{for (final rule in rules) canonicalJson(rule)};
  final outbounds = _asMapList(root['outbounds']);
  final outboundTags = <String>{
    for (final outbound in outbounds)
      if (outbound['tag'] is String) outbound['tag'] as String,
  };
  final dnsServerTags = <String>{
    for (final server in _asMapList(_routeDnsServers(root)))
      if (server['tag'] is String) server['tag'] as String,
  };
  // 导入配置的直连/代理出站常常不叫 `direct` / `proxy`。以配置里的真实出站
  // 为准：设置里记录的 tag 在配置中存在就用它，否则按出站类型反查。
  // 两个都找不到时退回逻辑名，下面的存在性检查会把规则丢掉，不会留下悬空
  // 引用。
  final directTag =
      resolveProfileDirectOutbound(outbounds) ?? logicalDirectTag;
  final configuredProxy = settings.effectiveRouteProxyOutboundTag;
  final proxyTag = outboundTags.contains(configuredProxy)
      ? configuredProxy
      : resolveProfileProxyOutbound(outbounds) ?? configuredProxy;

  bool targetExists(Map<String, dynamic> rule) {
    if (!_resolveRuleTargetExists(rule, dnsServerTags)) return false;
    final target = rule['outbound'];
    return target is! String ||
        target.isEmpty ||
        outboundTags.contains(target);
  }

  // 规则集先合并，再构建规则：规则里的 rule_set 必须能在最终 route 块里
  // 找到定义（H1）。原配置定义优先，设置里新增 / 本地化的条目追加。
  final customRuleSets = buildRuleSetEntries(
    settings,
    outbounds: outbounds,
    outboundTags: outboundTags,
    localRuleSetPaths: localRuleSetPaths,
    skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
  );
  final mergedRuleSets = _mergeRuleSets(
    _localizePreservedRuleSets(
      _asMapList(route['rule_set']),
      localRuleSetPaths,
    ),
    customRuleSets,
    preferGenerated: false,
  );
  final knownRuleSetTags = <String>{
    for (final entry in mergedRuleSets)
      if (entry['tag'] is String) entry['tag'] as String,
  };
  if (mergedRuleSets.isEmpty) {
    route.remove('rule_set');
  } else {
    route['rule_set'] = mergedRuleSets;
  }

  // 动态规则（id 以 `dyn-` 开头）是用户在「实时连接 / 路由规则」里即时添加
  // 的，语义上等价于 Loon / Surge 的置顶规则。混合模式下原配置的规则可能
  // 包含一条很宽的兜底规则，把用户刚加的规则追加到末尾会被它抢先命中，
  // 表现为「加了规则却不生效」。因此动态规则插在固定前缀（sniff /
  // hijack-dns / 私有网段 / clash_mode）之后、原配置的一般规则之前。
  //
  // 其余用户规则仍按原行为追加在末尾，避免改变现有导入配置的匹配顺序。
  final effective = effectiveRouteRules(settings);
  final dynamicRules = <RouteRule>[];
  final regularRules = <RouteRule>[];
  for (final rule in effective) {
    (rule.id.startsWith('dyn-') ? dynamicRules : regularRules).add(rule);
  }

  final builtDynamic = buildRouteRules(
    dynamicRules,
    proxyTag: proxyTag,
    directTag: directTag,
    knownRuleSetTags: knownRuleSetTags,
  );
  final inserted = <Map<String, dynamic>>[];
  for (final rule in builtDynamic) {
    if (!targetExists(rule)) continue;
    if (seen.add(canonicalJson(rule))) inserted.add(rule);
  }
  if (inserted.isNotEmpty) {
    var index = 0;
    while (index < rules.length && _isFixedRoutePrelude(rules[index])) {
      index++;
    }
    rules.insertAll(index, inserted);
  }

  for (final rule in buildRouteRules(
    regularRules,
    proxyTag: proxyTag,
    directTag: directTag,
    knownRuleSetTags: knownRuleSetTags,
  )) {
    if (!targetExists(rule)) continue;
    if (seen.add(canonicalJson(rule))) rules.add(rule);
  }
  route['rules'] = rules;

  final wanted = effectiveRouteFinal(settings);
  if (settings.routingMode == RoutingMode.direct ||
      outboundTags.contains(wanted) ||
      route['final'] == null) {
    route['final'] = wanted;
  }

  root['route'] = route;
}

/// 固定路由前缀：sniff → hijack-dns → 私有网段直连 → Clash 模式。
///
/// 动态规则插在这些规则之后：它们是无条件的全局动作，排在最前才能保证
/// DNS 劫持 / 嗅探 / 私有网段直连不会被用户规则意外改写；而原配置的一般
/// 分流规则应当让位给用户刚添加的动态规则。
bool _isFixedRoutePrelude(Map<String, dynamic> rule) {
  if (rule['clash_mode'] != null) return true;
  final action = rule['action'];
  if (action == 'sniff' || action == 'hijack-dns') return true;
  if (rule['ip_is_private'] == true) return true;
  if (rule['source_ip_is_private'] == true) return true;
  return false;
}

Map<String, dynamic> _deepCopy(Map<String, dynamic> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

Map<String, dynamic> _routeMap(Map<String, dynamic> root) =>
    root['route'] is Map
        ? Map<String, dynamic>.from(root['route'] as Map)
        : <String, dynamic>{};

List<Map<String, dynamic>> _routeDnsServers(Map<String, dynamic> root) {
  final dns = root['dns'];
  if (dns is! Map) return const <Map<String, dynamic>>[];
  return _asMapList(dns['servers']);
}

List<Map<String, dynamic>> _asMapList(Object? value) {
  if (value is! List) return <Map<String, dynamic>>[];
  return value
      .whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item))
      .toList();
}

/// 把任意 JSON 值归一化成可比较的字符串（键排序、紧凑编码）。
///
/// 规则去重与「这条规则是否等价于内置规则」的判断都靠它。
String canonicalJson(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((key) => key.toString()).toList()..sort();
    final joined = keys
        .map((key) => '${jsonEncode(key)}:${canonicalJson(value[key])}')
        .join(',');
    return '{$joined}';
  }
  if (value is List) {
    return '[${value.map(canonicalJson).join(',')}]';
  }
  return jsonEncode(value);
}
