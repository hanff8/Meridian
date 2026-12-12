import 'dart:convert';

import '../models/app_settings.dart';
import '../models/profile_entry.dart';
import '../models/proxy_node.dart';
import 'config_policy.dart';
import 'subscribe_template.dart';
import 'subscribe_template_synthesizer.dart';

/// 运行时配置的唯一合成入口。
///
/// 所有需要「当前生效配置」的地方（运行核心、订阅页的「检视运行配置」、
/// 模板预览/部署）都应经过这里，保证展示的配置与应用设置始终一致。
class ConfigSynthesizer {
  static const JsonEncoder _prettyEncoder = JsonEncoder.withIndent('  ');

  static String synthesize({
    required ProfileEntry profile,
    required AppSettings settings,
    SubscribeTemplate? template,
    Map<String, List<ProxyNode>> groups = const {},
    Map<String, String> localRuleSetPaths = const <String, String>{},
    bool skipUncachedRemoteRuleSets = false,
  }) {
    // 任务 1：模板生成的配置可以成为运行配置。传入模板时与模板页使用
    // 同一个合成器，再叠加主机级设置，避免「预览 / 部署 / 运行」三份配置
    // 各说各话。
    if (template != null) {
      return synthesizeTemplate(
        template: template,
        profile: profile,
        settings: settings,
        groups: groups,
        localRuleSetPaths: localRuleSetPaths,
        skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
      ).configJson;
    }
    if (profile.hasRawJson) {
      return _patchRawConfig(
        profile.rawSingBoxJson!,
        settings,
        profile,
        localRuleSetPaths: localRuleSetPaths,
        skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
      );
    }
    // 分组增强模板不再由核心设置里的开关触发：它作为「模板与部署」页的
    // 内置模板（`BuiltinTemplate`）存在，需要时通过 `template` 参数传入，
    // 由上面的 `synthesizeTemplate` 分支处理。这里只保留精简合成。
    final map = buildConfigMap(
      profile: profile,
      settings: settings,
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    );
    return _prettyEncoder.convert(map);
  }

  /// 按订阅模板生成配置，并应用当前设置。
  ///
  /// 模板页预览、导入运行配置、OpenWrt 部署都使用该入口，确保生成的
  /// JSON 与运行时完全一致。
  static TemplateSynthesizeResult synthesizeTemplate({
    required SubscribeTemplate template,
    required ProfileEntry profile,
    required AppSettings settings,
    Map<String, List<ProxyNode>> groups = const {},
    Map<String, String> customTextVariables = const {},
    Map<String, String> localRuleSetPaths = const <String, String>{},
    bool skipUncachedRemoteRuleSets = false,
  }) {
    // 模板合成器内部已应用设置覆盖（见 SubscribeTemplateSynthesizer），
    // 这里只作为运行配置的统一入口转发，保证模板页与核心加载的是同一份。
    return SubscribeTemplateSynthesizer().synthesize(
      template: template,
      profile: profile,
      settings: settings,
      groups: groups,
      customTextVariables: customTextVariables,
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    );
  }

  static Map<String, dynamic> buildConfigMap({
    required ProfileEntry profile,
    required AppSettings settings,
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

    final selectorMembers = <String>[
      if (hasNodes) 'auto',
      ...nodeTags,
      'direct',
    ];

    String defaultOutbound = 'direct';
    final savedProxy = profile.selectedOutboundForGroup('proxy');
    if (savedProxy != null &&
        savedProxy.isNotEmpty &&
        selectorMembers.contains(savedProxy)) {
      defaultOutbound = savedProxy;
    } else if (hasNodes) {
      defaultOutbound = nodeTags.first;
    }

    final outbounds = <Map<String, dynamic>>[
      {
        'type': 'selector',
        'tag': 'proxy',
        'outbounds': selectorMembers,
        'default': defaultOutbound,
        'interrupt_exist_connections': false,
      },
      if (hasNodes)
        {
          'type': 'urltest',
          'tag': 'auto',
          'outbounds': nodeTags,
          'url': settings.latencyTestUrl,
          'interval': '3m',
          'tolerance': 50,
        },
      ...nodeOutbounds,
      {'type': 'direct', 'tag': 'direct'},
    ];

    // 自定义策略组要参与后面的规则集 / route.final 校验，所以先注入并取回
    // 实际 outbounds。inject 只追加，不会改动 proxy / auto / 节点本身。
    final outboundRoot = <String, dynamic>{'outbounds': outbounds};
    injectCustomStrategyGroups(outboundRoot, settings, profile: profile);
    final effectiveOutbounds = <Map<String, dynamic>>[
      for (final outbound in (outboundRoot['outbounds'] as List))
        if (outbound is Map) Map<String, dynamic>.from(outbound),
    ];

    final inbounds = buildAppInbounds(settings);

    // DNS / 路由规则由设置（结构化规则 + 绕过开关）驱动，块结构在
    // config_policy 里统一生成；这里只补 Clash 模式前缀，保证模式切换
    // 先于用户规则生效。精简配置的选择器固定叫 proxy，服务器 tag 也完全
    // 由 App 决定；但规则内容来自用户可编辑的 dnsRules，可能指向
    // dns-remote 之类的服务器。没有节点时该服务器不生成，规则就成了悬空
    // 引用，内核 start 会以「initialize dns router: server not found」
    // 拒绝整份配置。所以这里同样要开 requireExistingTags 过滤。
    final effectiveOutboundTags = <String>{
      for (final o in effectiveOutbounds) o['tag'] as String,
    };
    final ruleSetEntries = buildRuleSetEntries(
      settings,
      outbounds: effectiveOutbounds,
      outboundTags: effectiveOutboundTags,
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    );
    final ruleSetTags = <String>{
      for (final entry in ruleSetEntries) entry['tag'] as String,
    };

    final dnsBlock = buildGeneratedDnsBlock(
      settings,
      hasNodes: hasNodes,
      proxyTag: logicalProxyTag,
      requireExistingTags: true,
      outbounds: effectiveOutbounds,
      knownRuleSetTags: ruleSetTags,
    );
    final routeBlock = buildGeneratedRouteBlock(
      settings,
      hasNodes: hasNodes,
      proxyTag: logicalProxyTag,
      outbounds: effectiveOutbounds,
      outboundTags: effectiveOutboundTags,
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    );

    return {
      'log': {'level': settings.logLevel, 'timestamp': true},
      // dnsEnabled=false: 省略整个 dns 块（sing-box 会退回系统/直连解析，
      // 避免因缺少自定义 DNS 服务器导致解析失败）。这是二选一的退化策略，
      // 选择了「省略 dns 块」而非「仅保留 local」，语义更贴近“关闭 DNS 接管”。
      if (settings.dnsEnabled) 'dns': dnsBlock,
      'inbounds': inbounds,
      'outbounds': effectiveOutbounds,
      'route': routeBlock,
      'experimental': {
        'clash_api': clashApiSettings(settings),
        'cache_file': {'enabled': true, 'path': 'cache.db'},
      },
    };
  }

  static String _patchRawConfig(
    String rawJson,
    AppSettings settings,
    ProfileEntry profile, {
    Map<String, String> localRuleSetPaths = const <String, String>{},
    bool skipUncachedRemoteRuleSets = false,
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) {
      throw const FormatException('配置文件根节点必须是 JSON 对象');
    }
    final root = Map<String, dynamic>.from(decoded);

    // Subscriptions imported as raw sing-box JSON can still carry Clash‑Meta
    // style `tls` keys (e.g. `certificate_sha256`) that sing-box v1.14 rejects
    // with `json: unknown field ...`. Sanitize every outbound's `tls` block so
    // the raw-config path stays valid.
    if (root['outbounds'] is List) {
      root['outbounds'] = (root['outbounds'] as List)
          .whereType<Map>()
          .map((o) => ProxyNode.sanitizeOutbound(Map<String, dynamic>.from(o)))
          .toList();
    }

    // 原生 JSON 也跟随 App 设置：日志级别、Mixed/TUN 入站、Clash API、
    // DNS/路由的用户规则与最终出口（「覆盖原配置」打开时 DNS/路由规则
    // 整体替换）。这样「检视运行配置」与核心实际加载的配置一致，
    // 而不再是两份互不相干的 JSON。
    final patched = applySettingsOverlay(
      root,
      settings,
      origin: ConfigOrigin.raw,
      profile: profile,
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    );
    _applySavedSelectorDefaults(patched, profile);
    return _prettyEncoder.convert(patched);
  }

  /// 把用户保存的策略组选择写回原生 JSON 的 `selector.default`。
  ///
  /// 只在保存值确实是该 selector 的成员时才写入：节点下线、改名或订阅
  /// 换源后旧 tag 会悬空，内核会拒绝整份配置。缓存文件（cache.db）里可能
  /// 残留旧选择，运行时还会由 AppController 通过 Clash API 再对齐一次。
  static void _applySavedSelectorDefaults(
    Map<String, dynamic> root,
    ProfileEntry profile,
  ) {
    final outbounds = root['outbounds'];
    if (outbounds is! List) return;

    final patched = <dynamic>[];
    for (final raw in outbounds) {
      if (raw is! Map) {
        patched.add(raw);
        continue;
      }
      final outbound = Map<String, dynamic>.from(raw);
      final type = outbound['type'];
      final tag = outbound['tag'];
      if (type is String &&
          tag is String &&
          tag.isNotEmpty &&
          tag != 'GLOBAL') {
        final normalized = type.toLowerCase();
        if (normalized == 'selector' || normalized == 'select') {
          final members = <String>[
            for (final member in (outbound['outbounds'] as List? ?? const []))
              if (member is String && member.isNotEmpty) member,
          ];
          final saved = profile.selectedOutboundForGroup(tag);
          if (saved != null && saved.isNotEmpty && members.contains(saved)) {
            outbound['default'] = saved;
          }
        }
      }
      patched.add(outbound);
    }
    root['outbounds'] = patched;
  }
}
