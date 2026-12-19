import 'dart:convert';

import '../models/config_generator_recipe.dart';
import 'app_grouper.dart';
import 'dns_route_builder.dart';

/// 规则链路中单条或相邻同类规则的语义分类。
enum RuleStageKind {
  nodeBootstrap,
  protocol,
  privateIp,
  clashMode,
  lan,
  ads,
  userRule,
  chinaDomain,
  customGroup,
  appGroup,
  intlDomain,
  chinaIp,
  fakeIpFallback,
}

/// 规则在视觉链路中的语义色调。
enum RuleStageTone { system, direct, proxy, reject, fakeip }

/// 实际生效规则中「国内域名」与「国际 / 应用代理域名」的相对先后顺序。
enum PipelineDomainOrder {
  /// 国内域名规则排在国际 / 应用代理规则之前（白名单 / 默认代理典型顺序）。
  chinaFirst,

  /// 国际 / 应用代理规则排在国内域名规则之前（黑名单 / 默认直连典型顺序）。
  intlFirst,

  /// 仅存在国内域名规则。
  chinaOnly,

  /// 仅存在国际 / 应用代理域名规则。
  intlOnly,

  /// 两者均未出现。
  none,
}

/// 展开某个阶段时展示的原始底层规则条目。
class RuleStageDetail {
  const RuleStageDetail({
    required this.index,
    required this.label,
    required this.matcher,
    required this.target,
    required this.tone,
    required this.rawJson,
    this.stageKey,
    this.locked = false,
  });

  /// 在原始 `rules` 数组中的 1-based 序号。
  final int index;
  final String label;
  final String matcher;
  final String target;
  final RuleStageTone tone;
  final String rawJson;
  final String? stageKey;
  final bool locked;
}

/// 规则链中的一个可视化阶段（严格保持原数组自上而下的先后顺序，仅折叠严格相邻的同类规则）。
class RulePipelineStage {
  const RulePipelineStage({
    required this.startIndex,
    required this.endIndex,
    required this.kind,
    required this.tone,
    required this.title,
    required this.matcher,
    required this.targets,
    required this.details,
    this.priorityTag,
    this.note,
  });

  final int startIndex;
  final int endIndex;
  final RuleStageKind kind;
  final RuleStageTone tone;
  final String title;
  final String matcher;
  final List<String> targets;
  final List<RuleStageDetail> details;

  /// 当国内域名与国际/应用域名同时存在时，标注「优先」或「其次」。
  final String? priorityTag;
  final String? note;

  int get ruleCount => endIndex - startIndex + 1;

  String get indexBadge =>
      startIndex == endIndex ? '#$startIndex' : '#$startIndex–$endIndex';

  bool get isDomainPriorityStage =>
      kind == RuleStageKind.chinaDomain ||
      kind == RuleStageKind.customGroup ||
      kind == RuleStageKind.appGroup ||
      kind == RuleStageKind.intlDomain;
}

/// 单条规则链路（DNS 或路由）的完整自上而下解析结果。
class RulePipeline {
  const RulePipeline({
    required this.enabled,
    required this.totalRules,
    required this.stages,
    required this.finalTarget,
    required this.finalTone,
    required this.domainOrder,
    this.finalNote,
  });

  final bool enabled;
  final int totalRules;
  final List<RulePipelineStage> stages;
  final String finalTarget;
  final RuleStageTone finalTone;
  final PipelineDomainOrder domainOrder;
  final String? finalNote;
}

/// 对任意 sing-box 配置 JSON 的 DNS 与路由规则生效顺序分析结果。
class RulePipelineReport {
  const RulePipelineReport({
    required this.dns,
    required this.route,
    required this.fakeIpEnabled,
    required this.hasSrsRuleSets,
    required this.defaultsToProxy,
    this.parseError,
  });

  final RulePipeline dns;
  final RulePipeline route;
  final bool fakeIpEnabled;
  final bool hasSrsRuleSets;
  final bool defaultsToProxy;
  final String? parseError;

  bool get valid => parseError == null;
}

/// 从真实 sing-box JSON 文本解析自上而下的 DNS 与路由规则生效链路。
///
/// 纯 Dart 实现，不依赖 Flutter；所有顺序与序号严格来自配置中的真实
/// `dns.rules` 与 `route.rules` 数组，绝不重排任何规则。
class RulePipelineInspector {
  const RulePipelineInspector._();

  static final Set<String> _lanSuffixSet = DnsRouteDefaults.lanDomainSuffixes
      .toSet();
  static final Set<String> _chinaSuffixSet = DnsRouteDefaults
      .chinaDomainSuffixes
      .where((s) => !_lanSuffixSet.contains(s))
      .toSet();
  static final Map<String, AppGroup> _appById = {
    for (final app in appCatalog) app.id: app,
  };
  static final Map<String, AppGroup> _appByDomainKey = {
    for (final app in appCatalog) _listKey(app.domains): app,
  };

  static const Set<String> _adHintSuffixes = {
    'doubleclick.net',
    'googlesyndication.com',
    'ad.qq.com',
    'union.baidu.com',
  };

  static RulePipelineReport inspect(String jsonText) {
    final trimmed = jsonText.trim();
    if (trimmed.isEmpty) {
      return const RulePipelineReport(
        dns: RulePipeline(
          enabled: false,
          totalRules: 0,
          stages: [],
          finalTarget: '',
          finalTone: RuleStageTone.system,
          domainOrder: PipelineDomainOrder.none,
        ),
        route: RulePipeline(
          enabled: false,
          totalRules: 0,
          stages: [],
          finalTarget: '',
          finalTone: RuleStageTone.system,
          domainOrder: PipelineDomainOrder.none,
        ),
        fakeIpEnabled: false,
        hasSrsRuleSets: false,
        defaultsToProxy: true,
        parseError: '暂无配置内容',
      );
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException catch (e) {
      return RulePipelineReport(
        dns: const RulePipeline(
          enabled: false,
          totalRules: 0,
          stages: [],
          finalTarget: '',
          finalTone: RuleStageTone.system,
          domainOrder: PipelineDomainOrder.none,
        ),
        route: const RulePipeline(
          enabled: false,
          totalRules: 0,
          stages: [],
          finalTarget: '',
          finalTone: RuleStageTone.system,
          domainOrder: PipelineDomainOrder.none,
        ),
        fakeIpEnabled: false,
        hasSrsRuleSets: false,
        defaultsToProxy: true,
        parseError: 'JSON 语法无效：${e.message}',
      );
    }
    if (decoded is! Map) {
      return const RulePipelineReport(
        dns: RulePipeline(
          enabled: false,
          totalRules: 0,
          stages: [],
          finalTarget: '',
          finalTone: RuleStageTone.system,
          domainOrder: PipelineDomainOrder.none,
        ),
        route: RulePipeline(
          enabled: false,
          totalRules: 0,
          stages: [],
          finalTarget: '',
          finalTone: RuleStageTone.system,
          domainOrder: PipelineDomainOrder.none,
        ),
        fakeIpEnabled: false,
        hasSrsRuleSets: false,
        defaultsToProxy: true,
        parseError: '配置根节点必须是 JSON 对象',
      );
    }

    final root = Map<String, dynamic>.from(decoded);
    final outbounds = (root['outbounds'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList(growable: false);

    final directOutboundTags = <String>{'direct'};
    final outboundDefaults = <String, String>{};
    final outboundTypes = <String, String>{};
    final nodeHosts = <String>{};
    for (final item in outbounds) {
      final tag = item['tag']?.toString() ?? '';
      final type = item['type']?.toString() ?? '';
      if (tag.isNotEmpty) outboundTypes[tag] = type;
      if (type == 'direct' && tag.isNotEmpty) directOutboundTags.add(tag);
      final def = item['default']?.toString() ?? '';
      if (tag.isNotEmpty && def.isNotEmpty) outboundDefaults[tag] = def;
      final server = item['server'];
      if (server is String && server.trim().isNotEmpty) {
        nodeHosts.add(server.trim().toLowerCase().replaceFirst(RegExp(r'\.$'), ''));
      }
    }

    final dnsMap = root['dns'] is Map
        ? Map<String, dynamic>.from(root['dns'] as Map)
        : null;
    final routeMap = root['route'] is Map
        ? Map<String, dynamic>.from(root['route'] as Map)
        : null;

    final fakeIpTags = <String>{};
    final directDnsTags = <String>{'dns-direct', 'dns-local'};
    final remoteDnsTags = <String>{'dns-remote'};
    if (dnsMap != null) {
      for (final item in (dnsMap['servers'] as List? ?? const []).whereType<Map>()) {
        final tag = item['tag']?.toString() ?? '';
        final type = item['type']?.toString() ?? '';
        final detour = item['detour']?.toString() ?? '';
        if (tag.isEmpty) continue;
        if (type == 'fakeip') {
          fakeIpTags.add(tag);
        } else if (type == 'local') {
          directDnsTags.add(tag);
        } else if (detour.isNotEmpty && !directOutboundTags.contains(detour)) {
          remoteDnsTags.add(tag);
        } else if (detour.isEmpty && tag != 'dns-remote') {
          directDnsTags.add(tag);
        }
      }
    }

    final ruleSetTags = <String>{
      for (final item
          in (routeMap?['rule_set'] as List? ?? const []).whereType<Map>())
        if (item['tag'] is String && (item['tag'] as String).isNotEmpty)
          item['tag'] as String,
    };
    final hasSrs =
        ruleSetTags.contains('geosite-cn') ||
        ruleSetTags.contains('geosite-geolocation-!cn');

    // 从路由规则反查自定义策略组的域名后缀，便于 DNS 规则也能准确标注组名。
    final customDomainToTag = <String, String>{};
    if (routeMap != null) {
      for (final item in (routeMap['rules'] as List? ?? const []).whereType<Map>()) {
        final outbound = item['outbound']?.toString() ?? '';
        final suffixes = _stringList(item['domain_suffix']);
        if (outbound.isNotEmpty &&
            suffixes.isNotEmpty &&
            !directOutboundTags.contains(outbound) &&
            !outbound.startsWith('app-') &&
            outbound != 'connect' &&
            outbound != 'proxy' &&
            outbound != 'final') {
          customDomainToTag[_listKey(suffixes)] = outbound;
        }
      }
    }

    final dnsPipeline = _inspectDns(
      dnsMap: dnsMap,
      nodeHosts: nodeHosts,
      fakeIpTags: fakeIpTags,
      directDnsTags: directDnsTags,
      remoteDnsTags: remoteDnsTags,
      customDomainToTag: customDomainToTag,
    );
    final routePipeline = _inspectRoute(
      routeMap: routeMap,
      directOutboundTags: directOutboundTags,
      outboundDefaults: outboundDefaults,
      outboundTypes: outboundTypes,
    );

    final routeFinalTag = routeMap?['final']?.toString() ?? '';
    final routeFinalDefault = outboundDefaults[routeFinalTag];
    final defaultsToProxy =
        routeFinalTag.isNotEmpty &&
        !directOutboundTags.contains(routeFinalTag) &&
        (routeFinalDefault == null ||
            !directOutboundTags.contains(routeFinalDefault));

    return RulePipelineReport(
      dns: dnsPipeline,
      route: routePipeline,
      fakeIpEnabled: fakeIpTags.isNotEmpty,
      hasSrsRuleSets: hasSrs,
      defaultsToProxy: defaultsToProxy,
    );
  }

  static RulePipeline _inspectDns({
    required Map<String, dynamic>? dnsMap,
    required Set<String> nodeHosts,
    required Set<String> fakeIpTags,
    required Set<String> directDnsTags,
    required Set<String> remoteDnsTags,
    required Map<String, String> customDomainToTag,
  }) {
    if (dnsMap == null) {
      return const RulePipeline(
        enabled: false,
        totalRules: 0,
        stages: [],
        finalTarget: '已关闭 DNS',
        finalTone: RuleStageTone.system,
        domainOrder: PipelineDomainOrder.none,
      );
    }

    final rawRules = (dnsMap['rules'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList(growable: false);
    final entries = <_ClassifiedRule>[
      for (var i = 0; i < rawRules.length; i++)
        _classifyDnsRule(
          index: i + 1,
          rule: rawRules[i],
          nodeHosts: nodeHosts,
          fakeIpTags: fakeIpTags,
          directDnsTags: directDnsTags,
          remoteDnsTags: remoteDnsTags,
          customDomainToTag: customDomainToTag,
        ),
    ];

    final grouped = _groupEntries(entries, isDns: true);
    final tagged = _annotatePriority(grouped);

    final finalTag = dnsMap['final']?.toString() ?? '';
    final finalTone = fakeIpTags.contains(finalTag)
        ? RuleStageTone.fakeip
        : directDnsTags.contains(finalTag)
        ? RuleStageTone.direct
        : finalTag.isEmpty
        ? RuleStageTone.system
        : RuleStageTone.proxy;
    final hasCatchAllFakeIp = tagged.any(
      (s) => s.kind == RuleStageKind.fakeIpFallback,
    );
    final finalNote = hasCatchAllFakeIp
        ? '未命中上方规则的其余查询走 $finalTag（A/AAAA 已由上一条 FakeIP 接管）'
        : finalTone == RuleStageTone.direct
        ? '未命中任何上方规则时，默认走直连 DNS'
        : finalTone == RuleStageTone.proxy
        ? '未命中任何上方规则时，默认走远程代理 DNS'
        : null;

    return RulePipeline(
      enabled: true,
      totalRules: rawRules.length,
      stages: tagged,
      finalTarget: finalTag.isEmpty ? '（未指定）' : finalTag,
      finalTone: finalTone,
      domainOrder: _computeDomainOrder(tagged),
      finalNote: finalNote,
    );
  }

  static RulePipeline _inspectRoute({
    required Map<String, dynamic>? routeMap,
    required Set<String> directOutboundTags,
    required Map<String, String> outboundDefaults,
    required Map<String, String> outboundTypes,
  }) {
    if (routeMap == null) {
      return const RulePipeline(
        enabled: false,
        totalRules: 0,
        stages: [],
        finalTarget: '（未配置路由）',
        finalTone: RuleStageTone.system,
        domainOrder: PipelineDomainOrder.none,
      );
    }

    final rawRules = (routeMap['rules'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList(growable: false);
    final entries = <_ClassifiedRule>[
      for (var i = 0; i < rawRules.length; i++)
        _classifyRouteRule(
          index: i + 1,
          rule: rawRules[i],
          directOutboundTags: directOutboundTags,
          outboundTypes: outboundTypes,
        ),
    ];

    final grouped = _groupEntries(entries, isDns: false);
    final tagged = _annotatePriority(grouped);

    final finalTag = routeMap['final']?.toString() ?? '';
    final defaultMember = outboundDefaults[finalTag];
    final isDirectFinal =
        directOutboundTags.contains(finalTag) ||
        (defaultMember != null && directOutboundTags.contains(defaultMember));
    final finalLabel = defaultMember != null
        ? '$finalTag (默认 $defaultMember)'
        : (finalTag.isEmpty ? '（未指定）' : finalTag);
    final finalTone = finalTag.isEmpty
        ? RuleStageTone.system
        : isDirectFinal
        ? RuleStageTone.direct
        : RuleStageTone.proxy;
    final finalNote = finalTag == 'final' && defaultMember != null
        ? '未命中任何规则时交由兜底选择器 final（初始选中 $defaultMember，可随时切换）'
        : isDirectFinal
        ? '未命中任何上方规则时，默认直接连接（不走代理）'
        : '未命中任何上方规则时，默认经代理出口转发';

    return RulePipeline(
      enabled: true,
      totalRules: rawRules.length,
      stages: tagged,
      finalTarget: finalLabel,
      finalTone: finalTone,
      domainOrder: _computeDomainOrder(tagged),
      finalNote: finalNote,
    );
  }

  static _ClassifiedRule _classifyDnsRule({
    required int index,
    required Map<String, dynamic> rule,
    required Set<String> nodeHosts,
    required Set<String> fakeIpTags,
    required Set<String> directDnsTags,
    required Set<String> remoteDnsTags,
    required Map<String, String> customDomainToTag,
  }) {
    final action = rule['action']?.toString() ?? 'route';
    final server = rule['server']?.toString() ?? '';
    final target = action == 'route'
        ? (server.isEmpty ? 'route' : server)
        : action;
    final queryTypes = _stringList(rule['query_type']);
    final isFakeIp = fakeIpTags.contains(server);
    final targetDisplay = isFakeIp && queryTypes.isNotEmpty
        ? '$server (${queryTypes.join('/')})'
        : target;
    final rawJson = jsonEncode(rule);

    final domains = _stringList(rule['domain']);
    final suffixes = _stringList(rule['domain_suffix']);
    final ruleSets = _stringList(rule['rule_set']);
    final clashMode = rule['clash_mode']?.toString() ?? '';
    final matcherKey = _matcherSignature(rule);

    // 1. 代理节点域名引导
    if (domains.isNotEmpty &&
        suffixes.isEmpty &&
        ruleSets.isEmpty &&
        nodeHosts.isNotEmpty &&
        domains.every(
          (d) => nodeHosts.contains(d.toLowerCase().replaceFirst(RegExp(r'\.$'), '')),
        )) {
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.nodeBootstrap,
        tone: RuleStageTone.system,
        title: '代理节点域名引导',
        matcher: domains.length == 1
            ? 'domain: ${domains.first}'
            : '节点域名 ${domains.length} 个',
        target: targetDisplay,
        matcherKey: matcherKey,
        rawJson: rawJson,
        note: '避免代理服务器域名自身陷入代理或 FakeIP 循环',
        locked: true,
      );
    }

    // 2. Clash 模式
    if (clashMode.isNotEmpty) {
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.clashMode,
        tone: RuleStageTone.system,
        title: 'Clash 模式 ($clashMode)',
        matcher: 'clash_mode: $clashMode',
        target: targetDisplay,
        matcherKey: matcherKey,
        rawJson: rawJson,
        locked: true,
      );
    }

    // 3. 局域网域名
    if (suffixes.isNotEmpty &&
        suffixes.every(_lanSuffixSet.contains) &&
        ruleSets.isEmpty) {
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.lan,
        tone: RuleStageTone.direct,
        title: '局域网域名',
        matcher: '${suffixes.take(2).join(' / ')} 等 ${suffixes.length} 项',
        target: targetDisplay,
        matcherKey: matcherKey,
        rawJson: rawJson,
        stageKey: GeneratorDnsStageIds.lanDomain,
      );
    }

    // 4. 广告拦截 / 拒绝
    if (action == 'reject' || ruleSets.contains('category-ads-all')) {
      final isAds =
          ruleSets.contains('category-ads-all') ||
          suffixes.any(_adHintSuffixes.contains);
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.ads,
        tone: RuleStageTone.reject,
        title: isAds ? '广告域名拦截' : '拒绝解析',
        matcher: _describeMatcher(rule),
        target: targetDisplay,
        matcherKey: matcherKey,
        rawJson: rawJson,
        stageKey: isAds
            ? GeneratorDnsStageIds.ads
            : GeneratorDnsStageIds.customReject,
      );
    }

    // 5. 兜底 FakeIP 接管（无域名/规则集条件，仅 query_type + fakeip）
    if (isFakeIp &&
        domains.isEmpty &&
        suffixes.isEmpty &&
        ruleSets.isEmpty &&
        _stringList(rule['domain_keyword']).isEmpty &&
        _stringList(rule['domain_regex']).isEmpty) {
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.fakeIpFallback,
        tone: RuleStageTone.fakeip,
        title: '兜底 FakeIP 接管',
        matcher: queryTypes.isEmpty
            ? '所有剩余查询'
            : '${queryTypes.join(' / ')} 查询',
        target: server,
        matcherKey: matcherKey,
        rawJson: rawJson,
        locked: true,
      );
    }

    // 6. 国内域名
    if (ruleSets.contains('geosite-cn') || _looksLikeChinaSuffixes(suffixes)) {
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.chinaDomain,
        tone: RuleStageTone.direct,
        title: '国内域名',
        matcher: ruleSets.contains('geosite-cn')
            ? 'rule_set: geosite-cn'
            : '离线国内后缀 (${suffixes.length} 项)',
        target: targetDisplay,
        matcherKey: matcherKey,
        rawJson: rawJson,
        stageKey: GeneratorDnsStageIds.chinaDomain,
      );
    }

    // 7. 国际域名规则集
    if (ruleSets.contains('geosite-geolocation-!cn')) {
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.intlDomain,
        tone: isFakeIp ? RuleStageTone.fakeip : RuleStageTone.proxy,
        title: '国际域名',
        matcher: 'rule_set: geosite-geolocation-!cn',
        target: targetDisplay,
        matcherKey: matcherKey,
        rawJson: rawJson,
        stageKey: GeneratorDnsStageIds.proxyDomains,
      );
    }

    // 8. 内置应用组域名
    if (suffixes.isNotEmpty) {
      final key = _listKey(suffixes);
      final app = _appByDomainKey[key];
      if (app != null) {
        return _ClassifiedRule(
          index: index,
          kind: RuleStageKind.appGroup,
          tone: isFakeIp ? RuleStageTone.fakeip : RuleStageTone.proxy,
          title: app.label,
          matcher: '${app.domains.take(2).join(', ')} 等 ${app.domains.length} 项',
          target: targetDisplay,
          matcherKey: matcherKey,
          rawJson: rawJson,
          groupKey: 'app-${app.id}',
          stageKey: GeneratorDnsStageIds.proxyDomains,
        );
      }
      final customTag = customDomainToTag[key];
      if (customTag != null) {
        return _ClassifiedRule(
          index: index,
          kind: RuleStageKind.customGroup,
          tone: isFakeIp ? RuleStageTone.fakeip : RuleStageTone.proxy,
          title: '自定义组 · $customTag',
          matcher: _formatShortList(suffixes),
          target: targetDisplay,
          matcherKey: matcherKey,
          rawJson: rawJson,
          groupKey: customTag,
          stageKey: GeneratorDnsStageIds.proxyDomains,
        );
      }
    }

    // 9. 其他自定义 / 用户规则
    final tone = isFakeIp
        ? RuleStageTone.fakeip
        : directDnsTags.contains(server)
        ? RuleStageTone.direct
        : remoteDnsTags.contains(server)
        ? RuleStageTone.proxy
        : RuleStageTone.system;
    return _ClassifiedRule(
      index: index,
      kind: RuleStageKind.userRule,
      tone: tone,
      title: '自定义 DNS 规则',
      matcher: _describeMatcher(rule),
      target: targetDisplay,
      matcherKey: matcherKey,
      rawJson: rawJson,
    );
  }

  static _ClassifiedRule _classifyRouteRule({
    required int index,
    required Map<String, dynamic> rule,
    required Set<String> directOutboundTags,
    required Map<String, String> outboundTypes,
  }) {
    final action = rule['action']?.toString() ?? 'route';
    final outbound = rule['outbound']?.toString() ?? '';
    final target = action == 'route'
        ? (outbound.isEmpty ? 'route' : outbound)
        : action;
    final rawJson = jsonEncode(rule);
    final matcherKey = _matcherSignature(rule);
    final suffixes = _stringList(rule['domain_suffix']);
    final ruleSets = _stringList(rule['rule_set']);
    final ipCidrs = _stringList(rule['ip_cidr']);
    final clashMode = rule['clash_mode']?.toString() ?? '';

    // 1. 协议嗅探 / DNS 劫持
    if (action == 'sniff' || action == 'hijack-dns') {
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.protocol,
        tone: RuleStageTone.system,
        title: action == 'sniff' ? '协议嗅探 (sniff)' : 'DNS 流量劫持',
        matcher: action == 'sniff' ? '所有入站流量' : 'protocol: dns',
        target: action,
        matcherKey: matcherKey,
        rawJson: rawJson,
        locked: true,
      );
    }

    // 2. 私有 IP
    if (rule['ip_is_private'] == true &&
        suffixes.isEmpty &&
        ruleSets.isEmpty &&
        ipCidrs.isEmpty) {
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.privateIp,
        tone: RuleStageTone.direct,
        title: '局域网 / 私有 IP',
        matcher: 'ip_is_private: true',
        target: target,
        matcherKey: matcherKey,
        rawJson: rawJson,
        locked: true,
      );
    }

    // 3. Clash 模式
    if (clashMode.isNotEmpty) {
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.clashMode,
        tone: RuleStageTone.system,
        title: 'Clash 模式 ($clashMode)',
        matcher: 'clash_mode: $clashMode',
        target: target,
        matcherKey: matcherKey,
        rawJson: rawJson,
        locked: true,
      );
    }

    // 4. 局域网域名
    if (suffixes.isNotEmpty &&
        suffixes.every(_lanSuffixSet.contains) &&
        ruleSets.isEmpty) {
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.lan,
        tone: RuleStageTone.direct,
        title: '局域网域名',
        matcher: '${suffixes.take(2).join(' / ')} 等 ${suffixes.length} 项',
        target: target,
        matcherKey: matcherKey,
        rawJson: rawJson,
        stageKey: GeneratorRouteStageIds.lanDomain,
      );
    }

    // 5. 广告拦截 / QUIC 屏蔽 / 拒绝
    final protocols = _stringList(rule['protocol']);
    if (protocols.length == 1 &&
        protocols.first.toLowerCase() == 'quic' &&
        (action == 'reject' || outboundTypes[outbound] == 'block')) {
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.ads,
        tone: RuleStageTone.reject,
        title: '屏蔽 QUIC (UDP 443)',
        matcher: 'protocol: quic',
        target: target,
        matcherKey: matcherKey,
        rawJson: rawJson,
        stageKey: GeneratorRouteStageIds.blockQuic,
      );
    }
    if (action == 'reject' ||
        outboundTypes[outbound] == 'block' ||
        ruleSets.contains('category-ads-all')) {
      final isAds =
          ruleSets.contains('category-ads-all') ||
          suffixes.any(_adHintSuffixes.contains);
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.ads,
        tone: RuleStageTone.reject,
        title: isAds ? '广告域名拦截' : '拒绝连接',
        matcher: _describeMatcher(rule),
        target: target,
        matcherKey: matcherKey,
        rawJson: rawJson,
        stageKey: isAds
            ? GeneratorRouteStageIds.ads
            : GeneratorRouteStageIds.customReject,
      );
    }

    // 6. 国内域名
    if (ruleSets.contains('geosite-cn') || _looksLikeChinaSuffixes(suffixes)) {
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.chinaDomain,
        tone: RuleStageTone.direct,
        title: '国内域名',
        matcher: ruleSets.contains('geosite-cn')
            ? 'rule_set: geosite-cn'
            : '离线国内后缀 (${suffixes.length} 项)',
        target: target,
        matcherKey: matcherKey,
        rawJson: rawJson,
        stageKey: GeneratorRouteStageIds.chinaDomain,
      );
    }

    // 7. 国际域名
    if (ruleSets.contains('geosite-geolocation-!cn')) {
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.intlDomain,
        tone: RuleStageTone.proxy,
        title: '国际域名',
        matcher: 'rule_set: geosite-geolocation-!cn',
        target: target,
        matcherKey: matcherKey,
        rawJson: rawJson,
        stageKey: GeneratorRouteStageIds.intlRuleSet,
      );
    }

    // 8. 应用分流组
    if (outbound.startsWith('app-')) {
      final appId = outbound.substring(4);
      final app = _appById[appId];
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.appGroup,
        tone: RuleStageTone.proxy,
        title: app?.label ?? outbound,
        matcher: suffixes.isNotEmpty
            ? '${suffixes.take(2).join(', ')} 等 ${suffixes.length} 项'
            : _describeMatcher(rule),
        target: outbound,
        matcherKey: matcherKey,
        rawJson: rawJson,
        groupKey: outbound,
        stageKey: GeneratorRouteStageIds.appGroups,
      );
    }

    // 9. 国内 IP 段
    if (ruleSets.contains('geoip-cn') ||
        (directOutboundTags.contains(outbound) && ipCidrs.length >= 10)) {
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.chinaIp,
        tone: RuleStageTone.direct,
        title: '国内 IP 网段',
        matcher: ruleSets.contains('geoip-cn')
            ? 'rule_set: geoip-cn'
            : '离线国内 CIDR (${ipCidrs.length} 段)',
        target: target,
        matcherKey: matcherKey,
        rawJson: rawJson,
        stageKey: GeneratorRouteStageIds.chinaIp,
      );
    }

    // 10. 自定义策略组（域名后缀指向非内置默认出站）
    if (suffixes.isNotEmpty &&
        outbound.isNotEmpty &&
        !directOutboundTags.contains(outbound) &&
        outbound != 'connect' &&
        outbound != 'proxy' &&
        outbound != 'final' &&
        outboundTypes.containsKey(outbound)) {
      return _ClassifiedRule(
        index: index,
        kind: RuleStageKind.customGroup,
        tone: RuleStageTone.proxy,
        title: '自定义组 · $outbound',
        matcher: _formatShortList(suffixes),
        target: outbound,
        matcherKey: matcherKey,
        rawJson: rawJson,
        groupKey: outbound,
        stageKey: GeneratorRouteStageIds.appGroups,
      );
    }

    // 11. 其他用户 / 自定义规则
    final tone = action != 'route'
        ? RuleStageTone.system
        : directOutboundTags.contains(outbound)
        ? RuleStageTone.direct
        : RuleStageTone.proxy;
    return _ClassifiedRule(
      index: index,
      kind: RuleStageKind.userRule,
      tone: tone,
      title: '自定义路由规则',
      matcher: _describeMatcher(rule),
      target: target,
      matcherKey: matcherKey,
      rawJson: rawJson,
    );
  }

  /// 折叠严格相邻的同类阶段，不改变任何规则的先后顺序。
  static List<RulePipelineStage> _groupEntries(
    List<_ClassifiedRule> entries, {
    required bool isDns,
  }) {
    final stages = <RulePipelineStage>[];
    var i = 0;
    while (i < entries.length) {
      final first = entries[i];

      // 1. 相邻的协议嗅探 + DNS 劫持合并为「前置嗅探与劫持」
      if (!isDns &&
          first.kind == RuleStageKind.protocol &&
          i + 1 < entries.length &&
          entries[i + 1].kind == RuleStageKind.protocol) {
        final slice = <_ClassifiedRule>[first];
        var j = i + 1;
        while (j < entries.length && entries[j].kind == RuleStageKind.protocol) {
          slice.add(entries[j]);
          j++;
        }
        stages.add(
          RulePipelineStage(
            startIndex: slice.first.index,
            endIndex: slice.last.index,
            kind: RuleStageKind.protocol,
            tone: RuleStageTone.system,
            title: '协议嗅探与 DNS 劫持',
            matcher: 'sniff → protocol: dns',
            targets: slice.map((e) => e.target).toSet().toList(),
            details: slice.map(_toDetail).toList(growable: false),
          ),
        );
        i = j;
        continue;
      }

      // 2. 相邻的 Clash 模式规则合并
      if (first.kind == RuleStageKind.clashMode) {
        final slice = <_ClassifiedRule>[first];
        var j = i + 1;
        while (j < entries.length &&
            entries[j].kind == RuleStageKind.clashMode) {
          slice.add(entries[j]);
          j++;
        }
        stages.add(
          RulePipelineStage(
            startIndex: slice.first.index,
            endIndex: slice.last.index,
            kind: RuleStageKind.clashMode,
            tone: RuleStageTone.system,
            title: slice.length == 1 ? first.title : 'Clash 模式覆盖',
            matcher: slice.map((e) => e.matcher.replaceFirst('clash_mode: ', '')).join(' / '),
            targets: slice.map((e) => e.target).toSet().toList(),
            details: slice.map(_toDetail).toList(growable: false),
          ),
        );
        i = j;
        continue;
      }

      // 3. 相邻的应用分流组（包含 DNS 中的 FakeIP + dns-remote 成对规则）合并为一个可展开阶段
      if (first.kind == RuleStageKind.appGroup) {
        final slice = <_ClassifiedRule>[first];
        var j = i + 1;
        while (j < entries.length && entries[j].kind == RuleStageKind.appGroup) {
          slice.add(entries[j]);
          j++;
        }
        final appLabels = <String>[];
        for (final item in slice) {
          if (!appLabels.contains(item.title)) appLabels.add(item.title);
        }
        final targets = <String>[];
        for (final item in slice) {
          final normalized = item.target.startsWith('app-')
              ? 'app-*'
              : item.target;
          if (!targets.contains(normalized)) targets.add(normalized);
        }
        final hasFakeIp = slice.any((e) => e.tone == RuleStageTone.fakeip);
        stages.add(
          RulePipelineStage(
            startIndex: slice.first.index,
            endIndex: slice.last.index,
            kind: RuleStageKind.appGroup,
            tone: RuleStageTone.proxy,
            title: appLabels.length == 1
                ? '应用分流 · ${appLabels.first}'
                : '应用分流（${appLabels.length} 个应用组）',
            matcher: appLabels.length <= 4
                ? appLabels.join(' / ')
                : '${appLabels.take(4).join(' / ')} 等 ${appLabels.length} 组',
            targets: targets,
            details: slice.map(_toDetail).toList(growable: false),
            note: isDns && hasFakeIp
                ? '每个应用组先由 FakeIP 接管 A/AAAA，其余查询走远程 DNS'
                : null,
          ),
        );
        i = j;
        continue;
      }

      // 4. DNS 中相同匹配条件的相邻 FakeIP + 真实 DNS 规则配对显示（如国际域名、自定义组）
      if (isDns &&
          i + 1 < entries.length &&
          first.kind == entries[i + 1].kind &&
          first.matcherKey.isNotEmpty &&
          first.matcherKey == entries[i + 1].matcherKey &&
          first.tone == RuleStageTone.fakeip &&
          entries[i + 1].tone == RuleStageTone.proxy) {
        final second = entries[i + 1];
        stages.add(
          RulePipelineStage(
            startIndex: first.index,
            endIndex: second.index,
            kind: first.kind,
            tone: RuleStageTone.proxy,
            title: first.title,
            matcher: first.matcher,
            targets: [first.target, second.target],
            details: [_toDetail(first), _toDetail(second)],
          ),
        );
        i += 2;
        continue;
      }

      // 5. 相邻的自定义用户规则（>= 2 条）合并，点击可展开查看每一条
      if (first.kind == RuleStageKind.userRule) {
        final slice = <_ClassifiedRule>[first];
        var j = i + 1;
        while (j < entries.length && entries[j].kind == RuleStageKind.userRule) {
          slice.add(entries[j]);
          j++;
        }
        if (slice.length == 1) {
          stages.add(
            RulePipelineStage(
              startIndex: first.index,
              endIndex: first.index,
              kind: first.kind,
              tone: first.tone,
              title: first.title,
              matcher: first.matcher,
              targets: [first.target],
              details: [_toDetail(first)],
              note: first.note,
            ),
          );
        } else {
          final targets = slice.map((e) => e.target).toSet().toList();
          stages.add(
            RulePipelineStage(
              startIndex: slice.first.index,
              endIndex: slice.last.index,
              kind: RuleStageKind.userRule,
              tone: RuleStageTone.system,
              title: isDns
                  ? '用户自定义 DNS 规则（${slice.length} 条）'
                  : '用户自定义路由规则（${slice.length} 条）',
              matcher: '按原顺序优先匹配',
              targets: targets.take(2).toList(),
              details: slice.map(_toDetail).toList(growable: false),
            ),
          );
        }
        i = j;
        continue;
      }

      // 6. 单条独立阶段
      stages.add(
        RulePipelineStage(
          startIndex: first.index,
          endIndex: first.index,
          kind: first.kind,
          tone: first.tone,
          title: first.title,
          matcher: first.matcher,
          targets: [first.target],
          details: [_toDetail(first)],
          note: first.note,
        ),
      );
      i++;
    }
    return stages;
  }

  static PipelineDomainOrder _computeDomainOrder(
    List<RulePipelineStage> stages,
  ) {
    final chinaIdx = stages.indexWhere(
      (s) => s.kind == RuleStageKind.chinaDomain,
    );
    final proxyIdx = stages.indexWhere(
      (s) =>
          s.kind == RuleStageKind.customGroup ||
          s.kind == RuleStageKind.appGroup ||
          s.kind == RuleStageKind.intlDomain,
    );
    if (chinaIdx >= 0 && proxyIdx >= 0) {
      return chinaIdx < proxyIdx
          ? PipelineDomainOrder.chinaFirst
          : PipelineDomainOrder.intlFirst;
    }
    if (chinaIdx >= 0) return PipelineDomainOrder.chinaOnly;
    if (proxyIdx >= 0) return PipelineDomainOrder.intlOnly;
    return PipelineDomainOrder.none;
  }

  static List<RulePipelineStage> _annotatePriority(
    List<RulePipelineStage> stages,
  ) {
    final order = _computeDomainOrder(stages);
    if (order != PipelineDomainOrder.chinaFirst &&
        order != PipelineDomainOrder.intlFirst) {
      return stages;
    }
    final chinaFirst = order == PipelineDomainOrder.chinaFirst;
    return [
      for (final stage in stages)
        if (stage.kind == RuleStageKind.chinaDomain)
          RulePipelineStage(
            startIndex: stage.startIndex,
            endIndex: stage.endIndex,
            kind: stage.kind,
            tone: stage.tone,
            title: stage.title,
            matcher: stage.matcher,
            targets: stage.targets,
            details: stage.details,
            priorityTag: chinaFirst ? '优先 · 直连例外' : '其次 · 国内直连',
            note: stage.note,
          )
        else if (stage.kind == RuleStageKind.customGroup ||
            stage.kind == RuleStageKind.appGroup ||
            stage.kind == RuleStageKind.intlDomain)
          RulePipelineStage(
            startIndex: stage.startIndex,
            endIndex: stage.endIndex,
            kind: stage.kind,
            tone: stage.tone,
            title: stage.title,
            matcher: stage.matcher,
            targets: stage.targets,
            details: stage.details,
            priorityTag: chinaFirst ? '其次 · 代理分流' : '优先 · 代理例外',
            note: stage.note,
          )
        else
          stage,
    ];
  }

  static RuleStageDetail _toDetail(_ClassifiedRule item) => RuleStageDetail(
    index: item.index,
    label: item.title,
    matcher: item.matcher,
    target: item.target,
    tone: item.tone,
    rawJson: item.rawJson,
    stageKey: item.stageKey,
    locked: item.locked,
  );

  static bool _looksLikeChinaSuffixes(List<String> suffixes) {
    if (suffixes.isEmpty) return false;
    if (_listKey(suffixes) == _listKey(_chinaSuffixSet.toList())) return true;
    var hits = 0;
    for (final s in suffixes) {
      if (_chinaSuffixSet.contains(s)) hits++;
    }
    return hits >= 3 || (suffixes.contains('.cn') && hits >= 2);
  }

  static List<String> _stringList(dynamic value) {
    if (value is String && value.trim().isNotEmpty) return [value.trim()];
    if (value is List) {
      return value
          .whereType<String>()
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
    }
    return const [];
  }

  static String _listKey(List<String> items) =>
      items.map((e) => e.trim().toLowerCase()).join('\u0000');

  static String _matcherSignature(Map<String, dynamic> rule) {
    final parts = <String>[];
    for (final key in const [
      'domain',
      'domain_suffix',
      'domain_keyword',
      'domain_regex',
      'rule_set',
      'ip_cidr',
      'clash_mode',
      'protocol',
    ]) {
      final list = _stringList(rule[key]);
      if (list.isNotEmpty) parts.add('$key=${_listKey(list)}');
    }
    return parts.join('|');
  }

  static String _formatShortList(List<String> items) {
    if (items.isEmpty) return '';
    if (items.length <= 2) return items.join(', ');
    return '${items.take(2).join(', ')} 等 ${items.length} 项';
  }

  static String _describeMatcher(Map<String, dynamic> rule) {
    final parts = <String>[];
    void addList(String key, String label) {
      final list = _stringList(rule[key]);
      if (list.isNotEmpty) parts.add('$label: ${_formatShortList(list)}');
    }

    addList('rule_set', 'rule_set');
    addList('domain', 'domain');
    addList('domain_suffix', 'suffix');
    addList('domain_keyword', 'keyword');
    addList('domain_regex', 'regex');
    addList('ip_cidr', 'ip_cidr');
    addList('protocol', 'protocol');
    addList('port', 'port');
    addList('process_name', 'process');
    if (rule['ip_is_private'] == true) parts.add('ip_is_private');
    if (rule['clash_mode'] != null) parts.add('clash_mode: ${rule['clash_mode']}');
    if (parts.isEmpty) {
      final qt = _stringList(rule['query_type']);
      if (qt.isNotEmpty) return 'query_type: ${qt.join('/')}';
      return '全匹配';
    }
    return parts.join(' · ');
  }
}

class _ClassifiedRule {
  const _ClassifiedRule({
    required this.index,
    required this.kind,
    required this.tone,
    required this.title,
    required this.matcher,
    required this.target,
    required this.matcherKey,
    required this.rawJson,
    this.groupKey,
    this.note,
    this.stageKey,
    this.locked = false,
  });

  final int index;
  final RuleStageKind kind;
  final RuleStageTone tone;
  final String title;
  final String matcher;
  final String target;
  final String matcherKey;
  final String rawJson;
  final String? groupKey;
  final String? note;
  final String? stageKey;
  final bool locked;
}
