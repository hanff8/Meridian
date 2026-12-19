import 'dart:io';

import 'package:flutter/foundation.dart' show TargetPlatform;

import '../config/dns_route_builder.dart';
import 'dns_route_options.dart';
import 'strategy_group_config.dart';

enum RoutingMode {
  rule('rule', '规则分流', '国内与局域网直连，海外流量走选中策略'),
  global('global', '全局代理', '所有出站流量统一经过全局节点转发'),
  direct('direct', '全局直连', '所有流量直接连接目标服务器，不经代理');

  const RoutingMode(this.apiValue, this.label, this.summary);
  final String apiValue;
  final String label;
  final String summary;

  static RoutingMode fromApi(String? value) {
    return RoutingMode.values.firstWhere(
      (mode) => mode.apiValue == value?.toLowerCase(),
      orElse: () => RoutingMode.rule,
    );
  }
}

enum EngineDriverPreference {
  auto('auto', '自动选择 (推荐)', '桌面端优先使用内嵌 libbox FFI，移动端使用系统 VPN 隧道'),
  embeddedFfi('ffi', '内嵌 Go 核心 (FFI)', '通过 dart:ffi 直接加载 libboxcore 动态库，单应用即开即用'),
  externalProcess('process', '外部 sing-box 进程', '调用独立 sing-box 可执行文件，便于自行替换核心版本'),
  mobileTunnel('mobile', '系统 VPN 扩展 (libbox)', 'Android VpnService / iOS PacketTunnelProvider 原生隧道');

  const EngineDriverPreference(this.id, this.label, this.description);
  final String id;
  final String label;
  final String description;

  static EngineDriverPreference fromId(String? id) {
    return EngineDriverPreference.values.firstWhere(
      (item) => item.id == id,
      orElse: () => EngineDriverPreference.auto,
    );
  }
}

enum TunStack {
  system('system', 'System 栈'),
  gvisor('gvisor', 'gVisor 栈'),
  mixed('mixed', 'Mixed 混合栈');

  const TunStack(this.value, this.label);
  final String value;
  final String label;

  static TunStack fromValue(String? value) {
    return TunStack.values.firstWhere(
      (item) => item.value == value,
      orElse: () => TunStack.mixed,
    );
  }
}

enum PerAppProxyMode {
  all('all'),
  allowlist('allowlist'),
  disallowlist('disallowlist');

  const PerAppProxyMode(this.id);
  final String id;

  static PerAppProxyMode fromId(String? id) => values.firstWhere(
        (mode) => mode.id == id,
        orElse: () => all,
      );
}

enum AppVisualStyle {
  material3('material3', 'Material 3', '柔和色阶与极速纯色渲染'),
  liquidGlass('liquid_glass', 'Liquid Glass', '液态玻璃折光与通透层次感');

  const AppVisualStyle(this.id, this.label, this.summary);
  final String id;
  final String label;
  final String summary;

  static AppVisualStyle fromId(String? id) {
    return AppVisualStyle.values.firstWhere(
      (style) => style.id == id,
      orElse: () => AppVisualStyle.material3,
    );
  }
}

enum LiquidGlassBackdrop {
  aurora('aurora', '极光深海'),
  ocean('ocean', '晨曦海蓝'),
  amethyst('amethyst', '暮光紫韵'),
  slate('slate', '静谧石墨');

  const LiquidGlassBackdrop(this.id, this.label);
  final String id;
  final String label;

  static LiquidGlassBackdrop fromId(String? id) {
    return LiquidGlassBackdrop.values.firstWhere(
      (backdrop) => backdrop.id == id,
      orElse: () => LiquidGlassBackdrop.aurora,
    );
  }
}

class AppSettings {
  const AppSettings({
    this.mixedPort = 7890,
    this.clashApiPort = 19090,
    this.clashApiSecret = '',
    this.routingMode = RoutingMode.rule,
    this.systemProxyEnabled = false,
    this.tunEnabled = false,
    this.tunStack = TunStack.mixed,
    this.tunMtu = 9000,
    this.tunStrictRoute = true,
    this.bypassLanAndChina = true,
    this.allowLan = false,
    this.remoteDns = 'https://1.1.1.1/dns-query',
    this.directDns = '223.5.5.5',
    this.latencyTestUrl = 'https://www.gstatic.com/generate_204',
    this.latencyTimeoutMs = 5000,
    this.enginePreference = EngineDriverPreference.auto,
    this.externalBinaryPath = '',
    this.customLibraryPath = '',
    this.logLevel = 'info',
    this.darkMode = false,
    this.visualStyle = AppVisualStyle.material3,
    this.glassBackdrop = LiquidGlassBackdrop.aurora,
    this.dnsEnabled = true,
    this.dnsFinal = 'dns-remote',
    this.dnsIndependentCache = true,
    List<DnsRule>? dnsRules,
    this.routeFinal = 'proxy',
    this.routeAutoDetectInterface = true,
    this.routeFindProcess = false,
    this.routeOverrideAndroidVpn = false,
    this.routeDefaultInterface = '',
    this.routeDefaultMark = 0,
    this.routeDefaultDomainResolver = '',
    this.routeDefaultNetworkStrategy = '',
    this.routeDefaultNetworkType = const [],
    this.routeDefaultFallbackNetworkType = const [],
    this.routeDefaultFallbackDelay = '',
    List<CustomDnsServer>? customDnsServers,
    List<RouteRuleSetEntry>? routeRuleSets,
    bool? overrideProfileDns,
    bool? overrideProfileRoute,
    bool? overrideProfileDnsRoute,
    this.ruleSetHubTemplate = defaultRuleSetHubTemplate,
    List<RuleSetSource>? ruleSetSources,
    this.ruleSetDownloadViaProxy = false,
    this.routeProxyOutboundTag = defaultRouteProxyOutboundTag,
    this.dnsRemoteServerTag = defaultDnsRemoteServerTag,
    this.dnsDirectServerTag = defaultDnsDirectServerTag,
    this.dnsLocalServerTag = defaultDnsLocalServerTag,
    List<RouteRule>? routeRules,
    List<CustomStrategyGroup>? customStrategyGroups,
    this.substoreEnabled = false,
    this.substorePort = 3001,
    this.substoreAutoStart = false,
    this.substoreDataDir = '',
    this.substoreNodeBinary = '',
    this.substoreRemoteUrl = '',
    this.substoreRemoteUseOfficialUi = false,
    this.coreRepo = '',
    this.launchAtStartup = false,
    this.minimizeToTrayOnClose = false,
    this.restoreSystemProxyOnExit = true,
    this.coreDownloadViaProxy = false,
    this.coreDownloadMirrorPrefix = '',
    this.perAppProxyMode = PerAppProxyMode.all,
    this.perAppProxyPackages = const [],
    this.androidNetworkSwitchBehavior = 'auto',
  })  : dnsRules = dnsRules ?? DnsRouteDefaults.defaultDnsRules,
        routeRules = routeRules ?? DnsRouteDefaults.defaultRouteRules,
        customStrategyGroups = customStrategyGroups ?? const [],
        customDnsServers = customDnsServers ?? const [],
        routeRuleSets = routeRuleSets ?? const [],
        ruleSetSources = ruleSetSources ?? const [],
        overrideProfileDns =
            overrideProfileDns ?? overrideProfileDnsRoute ?? false,
        overrideProfileRoute =
            overrideProfileRoute ?? overrideProfileDnsRoute ?? false;

  final int mixedPort;
  final int clashApiPort;

  /// Clash API 控制面凭据。
  ///
  /// 默认空值是刻意的：旧版本写死的常量凭据等同没有凭据，现在由
  /// `AppController` 在每次启动时生成并持久化（见 `ClashApiSecret`）。
  /// 空值与旧常量都会被 `ClashApiSecret.needsRotation` 判为需要轮换。
  final String clashApiSecret;
  final RoutingMode routingMode;
  final bool systemProxyEnabled;
  final bool tunEnabled;
  final TunStack tunStack;
  final int tunMtu;
  final bool tunStrictRoute;
  final bool bypassLanAndChina;
  final bool allowLan;
  final String remoteDns;
  final String directDns;
  final String latencyTestUrl;
  final int latencyTimeoutMs;
  final EngineDriverPreference enginePreference;
  final String externalBinaryPath;
  final String customLibraryPath;
  final String logLevel;
  final bool darkMode;
  final AppVisualStyle visualStyle;
  final LiquidGlassBackdrop glassBackdrop;

  // DNS 设置
  final bool dnsEnabled; // 默认 true
  final String dnsFinal; // 默认 'dns-remote'
  final bool dnsIndependentCache; // 默认 true
  final List<DnsRule> dnsRules; // 默认内置 3 条

  // 路由设置
  final String routeFinal; // 默认 'proxy'
  final bool routeAutoDetectInterface; // 默认 true

  /// 进程匹配：开启后按进程名 / 路径 / Android 包名分流生效。
  final bool routeFindProcess;

  /// Android 上覆盖 VPN 的 `override_android_vpn`。
  final bool routeOverrideAndroidVpn;

  /// 默认出口网卡，空表示不写 `route.default_interface`。
  final String routeDefaultInterface;

  /// 默认路由标记，`0` 表示不写 `route.default_mark`。
  final int routeDefaultMark;

  /// `route.default_domain_resolver` 的服务器 tag。
  ///
  /// 空或指向不存在的服务器时回退到直连 DNS 服务器；DNS 关闭时不输出。
  final String routeDefaultDomainResolver;

  /// 多网络策略：`default` / `hybrid` / `fallback`，空表示不写。
  final String routeDefaultNetworkStrategy;

  /// 多网络策略使用的网络类型（wifi / cellular / ethernet / other）。
  final List<String> routeDefaultNetworkType;

  /// 多网络回退时使用的网络类型。
  final List<String> routeDefaultFallbackNetworkType;

  /// 多网络回退延迟，例如 `300ms`。
  final String routeDefaultFallbackDelay;

  /// 用户自定义的 DNS 服务器（追加在内置三项之后）。
  final List<CustomDnsServer> customDnsServers;

  /// 用户自定义的路由规则集（`route.rule_set`）。
  final List<RouteRuleSetEntry> routeRuleSets;

  /// 是否用「路由与 DNS」页的设置整体替换导入配置自带的 DNS。
  ///
  /// 只影响原生 sing-box JSON 与自定义订阅模板：关闭（默认）时保留原配置
  /// 的 DNS 服务器与规则，再追加用户规则；打开时原配置的 DNS 服务器与
  /// DNS 规则一律丢弃，DNS 完全由本页设置生成。
  final bool overrideProfileDns; // 默认 false

  /// 是否用「路由与 DNS」页的设置整体替换导入配置自带的路由规则。
  ///
  /// 与 [overrideProfileDns] 正交：可以只覆盖 DNS 而保留原配置路由，也可以
  /// 反过来。关闭时保留原配置的 `route.rules` / `route.final`，再追加用户
  /// 规则；打开时整体替换。
  final bool overrideProfileRoute; // 默认 false

  /// 旧版单一开关的兼容读取。
  ///
  /// 历史 settings.json 只有 `overrideProfileDnsRoute` 一个键；两个新开关
  /// 都打开才算「整体覆盖」。旧 UI / 单测仍可通过它读取与
  /// `copyWith(overrideProfileDnsRoute: ...)` 写入（同时设置两个新字段）。
  bool get overrideProfileDnsRoute => overrideProfileDns && overrideProfileRoute;

  /// 规则集中心 URL 模板，支持 `{tag}` / `{kind}` / `{ext}`。
  final String ruleSetHubTemplate;

  /// 自定义规则集下载源，按顺序回退。
  final List<RuleSetSource> ruleSetSources;

  /// 下载规则集时是否优先经本机 Mixed 代理。
  final bool ruleSetDownloadViaProxy;

  static const String defaultRuleSetHubTemplate =
      'https://raw.githubusercontent.com/SagerNet/sing-{kind}/rule-set/{tag}.{ext}';
  final List<RouteRule> routeRules; // 默认内置规则

  /// 用户动态添加的策略组。只在 Meridian 里编辑，合成配置时注入 outbounds。
  final List<CustomStrategyGroup> customStrategyGroups;

  /// 「当前生效配置里对应角色的真实 tag」。
  ///
  /// 精简合成里这些角色固定叫 `proxy` / `dns-remote` / `dns-direct` /
  /// `dns-local`；导入的原生配置往往不是。用户规则里「代理」动作如果一律
  /// 写成 `outbound: proxy`，在导入配置里就是悬空引用，内核 start 直接失败。
  /// 应用配置文件时由 [importDnsRouteFromConfig] 把这些字段填成真实 tag，
  /// 规则构建统一读它们。空值一律回退到默认 tag。
  final String routeProxyOutboundTag;
  final String dnsRemoteServerTag;
  final String dnsDirectServerTag;
  final String dnsLocalServerTag;

  /// 上述 tag 的默认值：精简合成与分组模板生成的配置固定使用这几个名字。
  static const String defaultRouteProxyOutboundTag = 'proxy';
  static const String defaultDnsRemoteServerTag = 'dns-remote';
  static const String defaultDnsDirectServerTag = 'dns-direct';
  static const String defaultDnsLocalServerTag = 'dns-local';

  /// 实际生效的代理出站 tag（空则回退默认值）。
  String get effectiveRouteProxyOutboundTag =>
      routeProxyOutboundTag.trim().isEmpty
          ? defaultRouteProxyOutboundTag
          : routeProxyOutboundTag.trim();

  /// 实际生效的远程 DNS 服务器 tag。
  String get effectiveDnsRemoteServerTag => dnsRemoteServerTag.trim().isEmpty
      ? defaultDnsRemoteServerTag
      : dnsRemoteServerTag.trim();

  /// 实际生效的直连 DNS 服务器 tag。
  String get effectiveDnsDirectServerTag => dnsDirectServerTag.trim().isEmpty
      ? defaultDnsDirectServerTag
      : dnsDirectServerTag.trim();

  /// 实际生效的本地 DNS 服务器 tag。
  String get effectiveDnsLocalServerTag => dnsLocalServerTag.trim().isEmpty
      ? defaultDnsLocalServerTag
      : dnsLocalServerTag.trim();

  // Sub-Store 内嵌托管设置（桌面端本地进程 + 移动端远端/局域网地址）
  final bool substoreEnabled; // 是否启用 Sub-Store 集成
  final int substorePort; // Sub-Store 后端端口
  final bool substoreAutoStart; // 启动应用时自动拉起
  final String substoreDataDir; // 数据目录（空则用默认）
  final String substoreNodeBinary; // 自定义 Node 路径（空则自动探测）
  final String substoreRemoteUrl; // Android/移动端连接的远端或局域网 Sub-Store 地址
  final bool substoreRemoteUseOfficialUi; // 仅填写后端 API 时通过官方前端打开

  static const String officialSubStoreFrontendUrl =
      'https://sub-store.vercel.app';

  /// 移动端实际打开的 Sub-Store 页面地址；未配置时返回空串。
  String get resolvedSubStoreRemoteUrl {
    final raw = substoreRemoteUrl.trim();
    if (raw.isEmpty) return '';
    if (!substoreRemoteUseOfficialUi) return raw;
    return '$officialSubStoreFrontendUrl/?api=${Uri.encodeQueryComponent(raw)}';
  }

  /// sing-box 核心的下载来源仓库，格式 `owner/repo`。
  /// 留空时使用官方 SagerNet/sing-box。
  final String coreRepo;

  // 平台专属偏好只持久化于此，其他平台读取时保持原值。
  final bool launchAtStartup;
  final bool minimizeToTrayOnClose;
  final bool restoreSystemProxyOnExit;
  final bool coreDownloadViaProxy;
  final String coreDownloadMirrorPrefix;
  final PerAppProxyMode perAppProxyMode;
  final List<String> perAppProxyPackages;

  /// Android 网络切换策略：keep / reconnect / auto。
  final String androidNetworkSwitchBehavior;

  /// 平台判定入口。
  ///
  /// 默认走真实的 `dart:io` Platform。桌面端跑测试时 `Platform.isAndroid`
  /// 恒为 false，移动端分支永远得不到执行；测试可以通过
  /// [debugPlatformOverride] 注入 `TargetPlatform.android`，从而在不具备
  /// 安卓构建环境的情况下覆盖这些分支。
  static TargetPlatform? debugPlatformOverride;

  /// 当前生效的移动端平台标识；桌面运行时为 null。
  static TargetPlatform? get effectiveMobilePlatform {
    if (debugPlatformOverride != null) {
      return debugPlatformOverride == TargetPlatform.android ||
              debugPlatformOverride == TargetPlatform.iOS
          ? debugPlatformOverride
          : null;
    }
    if (Platform.isAndroid) return TargetPlatform.android;
    if (Platform.isIOS) return TargetPlatform.iOS;
    return null;
  }

  static bool get isMobileHost => effectiveMobilePlatform != null;

  bool get isMobilePlatform => isMobileHost;

  String get clashApiAddress => '127.0.0.1:$clashApiPort';

  AppSettings copyWith({
    int? mixedPort,
    int? clashApiPort,
    String? clashApiSecret,
    RoutingMode? routingMode,
    bool? systemProxyEnabled,
    bool? tunEnabled,
    TunStack? tunStack,
    int? tunMtu,
    bool? tunStrictRoute,
    bool? bypassLanAndChina,
    bool? allowLan,
    String? remoteDns,
    String? directDns,
    String? latencyTestUrl,
    int? latencyTimeoutMs,
    EngineDriverPreference? enginePreference,
    String? externalBinaryPath,
    String? customLibraryPath,
    String? logLevel,
    bool? darkMode,
    AppVisualStyle? visualStyle,
    LiquidGlassBackdrop? glassBackdrop,
    bool? dnsEnabled,
    String? dnsFinal,
    bool? dnsIndependentCache,
    List<DnsRule>? dnsRules,
    String? routeFinal,
    bool? routeAutoDetectInterface,
    bool? routeFindProcess,
    bool? routeOverrideAndroidVpn,
    String? routeDefaultInterface,
    int? routeDefaultMark,
    String? routeDefaultDomainResolver,
    String? routeDefaultNetworkStrategy,
    List<String>? routeDefaultNetworkType,
    List<String>? routeDefaultFallbackNetworkType,
    String? routeDefaultFallbackDelay,
    List<CustomDnsServer>? customDnsServers,
    List<RouteRuleSetEntry>? routeRuleSets,
    bool? overrideProfileDns,
    bool? overrideProfileRoute,
    bool? overrideProfileDnsRoute,
    String? ruleSetHubTemplate,
    List<RuleSetSource>? ruleSetSources,
    bool? ruleSetDownloadViaProxy,
    String? routeProxyOutboundTag,
    String? dnsRemoteServerTag,
    String? dnsDirectServerTag,
    String? dnsLocalServerTag,
    List<RouteRule>? routeRules,
    List<CustomStrategyGroup>? customStrategyGroups,
    bool? substoreEnabled,
    int? substorePort,
    bool? substoreAutoStart,
    String? substoreDataDir,
    String? substoreNodeBinary,
    String? substoreRemoteUrl,
    bool? substoreRemoteUseOfficialUi,
    String? coreRepo,
    bool? launchAtStartup,
    bool? minimizeToTrayOnClose,
    bool? restoreSystemProxyOnExit,
    bool? coreDownloadViaProxy,
    String? coreDownloadMirrorPrefix,
    PerAppProxyMode? perAppProxyMode,
    List<String>? perAppProxyPackages,
    String? androidNetworkSwitchBehavior,
  }) {
    // 新字段优先；只传旧字段时同步写两个开关，保证既有调用仍等价于
    // 「DNS 与路由一起覆盖」。
    final nextOverrideDns = overrideProfileDns ??
        overrideProfileDnsRoute ??
        this.overrideProfileDns;
    final nextOverrideRoute = overrideProfileRoute ??
        overrideProfileDnsRoute ??
        this.overrideProfileRoute;
    return AppSettings(
      mixedPort: mixedPort ?? this.mixedPort,
      clashApiPort: clashApiPort ?? this.clashApiPort,
      clashApiSecret: clashApiSecret ?? this.clashApiSecret,
      routingMode: routingMode ?? this.routingMode,
      systemProxyEnabled: systemProxyEnabled ?? this.systemProxyEnabled,
      tunEnabled: tunEnabled ?? this.tunEnabled,
      tunStack: tunStack ?? this.tunStack,
      tunMtu: tunMtu ?? this.tunMtu,
      tunStrictRoute: tunStrictRoute ?? this.tunStrictRoute,
      bypassLanAndChina: bypassLanAndChina ?? this.bypassLanAndChina,
      allowLan: allowLan ?? this.allowLan,
      remoteDns: remoteDns ?? this.remoteDns,
      directDns: directDns ?? this.directDns,
      latencyTestUrl: latencyTestUrl ?? this.latencyTestUrl,
      latencyTimeoutMs: latencyTimeoutMs ?? this.latencyTimeoutMs,
      enginePreference: enginePreference ?? this.enginePreference,
      externalBinaryPath: externalBinaryPath ?? this.externalBinaryPath,
      customLibraryPath: customLibraryPath ?? this.customLibraryPath,
      logLevel: logLevel ?? this.logLevel,
      darkMode: darkMode ?? this.darkMode,
      visualStyle: visualStyle ?? this.visualStyle,
      glassBackdrop: glassBackdrop ?? this.glassBackdrop,
      dnsEnabled: dnsEnabled ?? this.dnsEnabled,
      dnsFinal: dnsFinal ?? this.dnsFinal,
      dnsIndependentCache: dnsIndependentCache ?? this.dnsIndependentCache,
      dnsRules: dnsRules ?? this.dnsRules,
      routeFinal: routeFinal ?? this.routeFinal,
      routeAutoDetectInterface:
          routeAutoDetectInterface ?? this.routeAutoDetectInterface,
      routeFindProcess: routeFindProcess ?? this.routeFindProcess,
      routeOverrideAndroidVpn:
          routeOverrideAndroidVpn ?? this.routeOverrideAndroidVpn,
      routeDefaultInterface:
          routeDefaultInterface ?? this.routeDefaultInterface,
      routeDefaultMark: routeDefaultMark ?? this.routeDefaultMark,
      routeDefaultDomainResolver:
          routeDefaultDomainResolver ?? this.routeDefaultDomainResolver,
      routeDefaultNetworkStrategy:
          routeDefaultNetworkStrategy ?? this.routeDefaultNetworkStrategy,
      routeDefaultNetworkType:
          routeDefaultNetworkType ?? this.routeDefaultNetworkType,
      routeDefaultFallbackNetworkType: routeDefaultFallbackNetworkType ??
          this.routeDefaultFallbackNetworkType,
      routeDefaultFallbackDelay:
          routeDefaultFallbackDelay ?? this.routeDefaultFallbackDelay,
      customDnsServers: customDnsServers ?? this.customDnsServers,
      routeRuleSets: routeRuleSets ?? this.routeRuleSets,
      overrideProfileDns: nextOverrideDns,
      overrideProfileRoute: nextOverrideRoute,
      ruleSetHubTemplate: ruleSetHubTemplate ?? this.ruleSetHubTemplate,
      ruleSetSources: ruleSetSources ?? this.ruleSetSources,
      ruleSetDownloadViaProxy:
          ruleSetDownloadViaProxy ?? this.ruleSetDownloadViaProxy,
      routeProxyOutboundTag:
          routeProxyOutboundTag ?? this.routeProxyOutboundTag,
      dnsRemoteServerTag: dnsRemoteServerTag ?? this.dnsRemoteServerTag,
      dnsDirectServerTag: dnsDirectServerTag ?? this.dnsDirectServerTag,
      dnsLocalServerTag: dnsLocalServerTag ?? this.dnsLocalServerTag,
      routeRules: routeRules ?? this.routeRules,
      customStrategyGroups:
          customStrategyGroups ?? this.customStrategyGroups,
      substoreEnabled: substoreEnabled ?? this.substoreEnabled,
      substorePort: substorePort ?? this.substorePort,
      substoreAutoStart: substoreAutoStart ?? this.substoreAutoStart,
      substoreDataDir: substoreDataDir ?? this.substoreDataDir,
      substoreNodeBinary: substoreNodeBinary ?? this.substoreNodeBinary,
      substoreRemoteUrl: substoreRemoteUrl ?? this.substoreRemoteUrl,
      substoreRemoteUseOfficialUi:
          substoreRemoteUseOfficialUi ?? this.substoreRemoteUseOfficialUi,
      coreRepo: coreRepo ?? this.coreRepo,
      launchAtStartup: launchAtStartup ?? this.launchAtStartup,
      minimizeToTrayOnClose: minimizeToTrayOnClose ?? this.minimizeToTrayOnClose,
      restoreSystemProxyOnExit:
          restoreSystemProxyOnExit ?? this.restoreSystemProxyOnExit,
      coreDownloadViaProxy: coreDownloadViaProxy ?? this.coreDownloadViaProxy,
      coreDownloadMirrorPrefix:
          coreDownloadMirrorPrefix ?? this.coreDownloadMirrorPrefix,
      perAppProxyMode: perAppProxyMode ?? this.perAppProxyMode,
      perAppProxyPackages: perAppProxyPackages ?? this.perAppProxyPackages,
      androidNetworkSwitchBehavior:
          androidNetworkSwitchBehavior ?? this.androidNetworkSwitchBehavior,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'mixedPort': mixedPort,
      'clashApiPort': clashApiPort,
      'clashApiSecret': clashApiSecret,
      'routingMode': routingMode.apiValue,
      'systemProxyEnabled': systemProxyEnabled,
      'tunEnabled': tunEnabled,
      'tunStack': tunStack.value,
      'tunMtu': tunMtu,
      'tunStrictRoute': tunStrictRoute,
      'bypassLanAndChina': bypassLanAndChina,
      'allowLan': allowLan,
      'remoteDns': remoteDns,
      'directDns': directDns,
      'latencyTestUrl': latencyTestUrl,
      'latencyTimeoutMs': latencyTimeoutMs,
      'enginePreference': enginePreference.id,
      'externalBinaryPath': externalBinaryPath,
      'customLibraryPath': customLibraryPath,
      'logLevel': logLevel,
      'darkMode': darkMode,
      'visualStyle': visualStyle.id,
      'glassBackdrop': glassBackdrop.id,
      'dnsEnabled': dnsEnabled,
      'dnsFinal': dnsFinal,
      'dnsIndependentCache': dnsIndependentCache,
      'dnsRules': dnsRules.map((r) => r.toJson()).toList(),
      'routeFinal': routeFinal,
      'routeAutoDetectInterface': routeAutoDetectInterface,
      'routeFindProcess': routeFindProcess,
      'routeOverrideAndroidVpn': routeOverrideAndroidVpn,
      'routeDefaultInterface': routeDefaultInterface,
      'routeDefaultMark': routeDefaultMark,
      'routeDefaultDomainResolver': routeDefaultDomainResolver,
      'routeDefaultNetworkStrategy': routeDefaultNetworkStrategy,
      'routeDefaultNetworkType': routeDefaultNetworkType,
      'routeDefaultFallbackNetworkType': routeDefaultFallbackNetworkType,
      'routeDefaultFallbackDelay': routeDefaultFallbackDelay,
      'customDnsServers': customDnsServers.map((s) => s.toJson()).toList(),
      'routeRuleSets': routeRuleSets.map((s) => s.toJson()).toList(),
      'overrideProfileDns': overrideProfileDns,
      'overrideProfileRoute': overrideProfileRoute,
      // 旧版本只会读这个键：写回两者的合取，降级读取时语义保持「一起覆盖」。
      'overrideProfileDnsRoute': overrideProfileDnsRoute,
      'ruleSetHubTemplate': ruleSetHubTemplate,
      'ruleSetSources': ruleSetSources.map((s) => s.toJson()).toList(),
      'ruleSetDownloadViaProxy': ruleSetDownloadViaProxy,
      'routeProxyOutboundTag': routeProxyOutboundTag,
      'dnsRemoteServerTag': dnsRemoteServerTag,
      'dnsDirectServerTag': dnsDirectServerTag,
      'dnsLocalServerTag': dnsLocalServerTag,
      'routeRules': routeRules.map((r) => r.toJson()).toList(),
      'customStrategyGroups':
          customStrategyGroups.map((g) => g.toJson()).toList(),
      'substoreEnabled': substoreEnabled,
      'substorePort': substorePort,
      'substoreAutoStart': substoreAutoStart,
      'substoreDataDir': substoreDataDir,
      'substoreNodeBinary': substoreNodeBinary,
      'substoreRemoteUrl': substoreRemoteUrl,
      'substoreRemoteUseOfficialUi': substoreRemoteUseOfficialUi,
      'coreRepo': coreRepo,
      'launchAtStartup': launchAtStartup,
      'minimizeToTrayOnClose': minimizeToTrayOnClose,
      'restoreSystemProxyOnExit': restoreSystemProxyOnExit,
      'coreDownloadViaProxy': coreDownloadViaProxy,
      'coreDownloadMirrorPrefix': coreDownloadMirrorPrefix,
      'perAppProxyMode': perAppProxyMode.id,
      'perAppProxyPackages': perAppProxyPackages,
      'androidNetworkSwitchBehavior': androidNetworkSwitchBehavior,
    };
  }

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    // 旧版只有一个 `overrideProfileDnsRoute`：迁移时两个新开关都跟随它。
    // 新键存在时以新键为准，支持「只覆盖 DNS / 只覆盖路由」的组合。
    final legacyOverride =
        (json['overrideProfileDnsRoute'] as bool?) ?? false;
    return AppSettings(
      mixedPort: (json['mixedPort'] as num?)?.toInt() ?? 7890,
      clashApiPort: (json['clashApiPort'] as num?)?.toInt() ?? 19090,
      clashApiSecret: (json['clashApiSecret'] as String?) ?? '',
      routingMode: RoutingMode.fromApi(json['routingMode'] as String?),
      systemProxyEnabled: (json['systemProxyEnabled'] as bool?) ?? false,
      tunEnabled: (json['tunEnabled'] as bool?) ?? false,
      tunStack: TunStack.fromValue(json['tunStack'] as String?),
      tunMtu: (json['tunMtu'] as num?)?.toInt() ?? 9000,
      tunStrictRoute: (json['tunStrictRoute'] as bool?) ?? true,
      bypassLanAndChina: (json['bypassLanAndChina'] as bool?) ?? true,
      allowLan: (json['allowLan'] as bool?) ?? false,
      remoteDns:
          (json['remoteDns'] as String?) ?? 'https://1.1.1.1/dns-query',
      directDns: (json['directDns'] as String?) ?? '223.5.5.5',
      latencyTestUrl: (json['latencyTestUrl'] as String?) ??
          'https://www.gstatic.com/generate_204',
      latencyTimeoutMs: (json['latencyTimeoutMs'] as num?)?.toInt() ?? 5000,
      enginePreference:
          EngineDriverPreference.fromId(json['enginePreference'] as String?),
      externalBinaryPath: (json['externalBinaryPath'] as String?) ?? '',
      customLibraryPath: (json['customLibraryPath'] as String?) ?? '',
      logLevel: (json['logLevel'] as String?) ?? 'info',
      darkMode: (json['darkMode'] as bool?) ?? false,
      visualStyle: AppVisualStyle.fromId(json['visualStyle'] as String?),
      glassBackdrop: LiquidGlassBackdrop.fromId(
        json['glassBackdrop'] as String?,
      ),
      dnsEnabled: (json['dnsEnabled'] as bool?) ?? true,
      dnsFinal: (json['dnsFinal'] as String?) ?? 'dns-remote',
      dnsIndependentCache: (json['dnsIndependentCache'] as bool?) ?? true,
      dnsRules: _parseDnsRules(json['dnsRules']),
      routeFinal: (json['routeFinal'] as String?) ?? 'proxy',
      routeAutoDetectInterface:
          (json['routeAutoDetectInterface'] as bool?) ?? true,
      routeFindProcess: (json['routeFindProcess'] as bool?) ?? false,
      routeOverrideAndroidVpn:
          (json['routeOverrideAndroidVpn'] as bool?) ?? false,
      routeDefaultInterface: (json['routeDefaultInterface'] as String?) ?? '',
      routeDefaultMark: (json['routeDefaultMark'] as num?)?.toInt() ?? 0,
      routeDefaultDomainResolver:
          (json['routeDefaultDomainResolver'] as String?) ?? '',
      routeDefaultNetworkStrategy:
          (json['routeDefaultNetworkStrategy'] as String?) ?? '',
      routeDefaultNetworkType:
          _stringList(json['routeDefaultNetworkType']),
      routeDefaultFallbackNetworkType:
          _stringList(json['routeDefaultFallbackNetworkType']),
      routeDefaultFallbackDelay:
          (json['routeDefaultFallbackDelay'] as String?) ?? '',
      customDnsServers: _parseCustomDnsServers(json['customDnsServers']),
      routeRuleSets: _parseRouteRuleSets(json['routeRuleSets']),
      overrideProfileDns:
          (json['overrideProfileDns'] as bool?) ?? legacyOverride,
      overrideProfileRoute:
          (json['overrideProfileRoute'] as bool?) ?? legacyOverride,
      ruleSetHubTemplate: (json['ruleSetHubTemplate'] as String?) ??
          AppSettings.defaultRuleSetHubTemplate,
      ruleSetSources: _parseRuleSetSources(json['ruleSetSources']),
      ruleSetDownloadViaProxy:
          (json['ruleSetDownloadViaProxy'] as bool?) ?? false,
      routeProxyOutboundTag: (json['routeProxyOutboundTag'] as String?) ??
          defaultRouteProxyOutboundTag,
      dnsRemoteServerTag: (json['dnsRemoteServerTag'] as String?) ??
          defaultDnsRemoteServerTag,
      dnsDirectServerTag: (json['dnsDirectServerTag'] as String?) ??
          defaultDnsDirectServerTag,
      dnsLocalServerTag: (json['dnsLocalServerTag'] as String?) ??
          defaultDnsLocalServerTag,
      routeRules: _parseRouteRules(json['routeRules']),
      customStrategyGroups:
          _parseCustomStrategyGroups(json['customStrategyGroups']),
      substoreEnabled: (json['substoreEnabled'] as bool?) ?? false,
      substorePort: (json['substorePort'] as num?)?.toInt() ?? 3001,
      substoreAutoStart: (json['substoreAutoStart'] as bool?) ?? false,
      substoreDataDir: (json['substoreDataDir'] as String?) ?? '',
      substoreNodeBinary: (json['substoreNodeBinary'] as String?) ?? '',
      substoreRemoteUrl: (json['substoreRemoteUrl'] as String?) ?? '',
      substoreRemoteUseOfficialUi:
          (json['substoreRemoteUseOfficialUi'] as bool?) ?? false,
      coreRepo: (json['coreRepo'] as String?) ?? '',
      launchAtStartup: (json['launchAtStartup'] as bool?) ?? false,
      minimizeToTrayOnClose: (json['minimizeToTrayOnClose'] as bool?) ?? false,
      restoreSystemProxyOnExit: (json['restoreSystemProxyOnExit'] as bool?) ?? true,
      coreDownloadViaProxy: (json['coreDownloadViaProxy'] as bool?) ?? false,
      coreDownloadMirrorPrefix: (json['coreDownloadMirrorPrefix'] as String?) ?? '',
      perAppProxyMode: PerAppProxyMode.fromId(json['perAppProxyMode'] as String?),
      perAppProxyPackages: _stringList(json['perAppProxyPackages']),
      androidNetworkSwitchBehavior:
          const ['keep', 'reconnect', 'auto'].contains(json['androidNetworkSwitchBehavior'])
              ? json['androidNetworkSwitchBehavior'] as String
              : 'auto',
      // 旧版 settings.json 可能残留 `groupedTemplate` 键（核心设置里曾经
      // 有一个「启用分组增强模板」开关）。这里有意不读取：未知键会被
      // 直接忽略，升级后既不报错也不会把旧值带进运行时。
    );
  }

  /// Parses the persisted `dnsRules` list; falls back to defaults when the key
  /// is missing (old settings.json) or unparseable.
  static List<DnsRule> _parseDnsRules(Object? raw) {
    if (raw is List) {
      final parsed = raw
          .whereType<Map>()
          .map((item) => DnsRule.fromJson(Map<String, dynamic>.from(item)))
          .toList();
      return parsed;
    }
    return DnsRouteDefaults.dnsRules();
  }

  /// Parses the persisted `routeRules` list; falls back to defaults when the
  /// key is missing (old settings.json) or unparseable.
  static List<RouteRule> _parseRouteRules(Object? raw) {
    if (raw is List) {
      final parsed = raw
          .whereType<Map>()
          .map((item) => RouteRule.fromJson(Map<String, dynamic>.from(item)))
          .toList();
      return parsed;
    }
    return DnsRouteDefaults.routeRules();
  }

  /// 旧 settings.json 没有 `customStrategyGroups` 键时按空列表处理。
  static List<CustomStrategyGroup> _parseCustomStrategyGroups(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map(
          (item) =>
              CustomStrategyGroup.fromJson(Map<String, dynamic>.from(item)),
        )
        .where((group) => group.tag.trim().isNotEmpty)
        .toList();
  }

  /// 旧 settings.json 没有 `customDnsServers` 键时按空列表处理。
  static List<CustomDnsServer> _parseCustomDnsServers(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => CustomDnsServer.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// 旧 settings.json 没有 `routeRuleSets` 键时按空列表处理。
  static List<RouteRuleSetEntry> _parseRouteRuleSets(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map(
          (item) => RouteRuleSetEntry.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList();
  }

  /// 旧 settings.json 没有 `ruleSetSources` / `ruleSetHubTemplate` 时回到
  /// 官方模板与空列表，不把缺失当成错误。
  static List<RuleSetSource> _parseRuleSetSources(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => RuleSetSource.fromJson(Map<String, dynamic>.from(item)))
        .where((source) =>
            source.id.trim().isNotEmpty || source.urlTemplate.trim().isNotEmpty)
        .toList();
  }

  static List<String> _stringList(Object? raw) {
    if (raw is! List) return const [];
    return [for (final item in raw) '$item'];
  }
}
