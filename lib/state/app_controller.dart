import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/clash_api/clash_api_client.dart';
import '../core/clash_api/clash_api_secret.dart';
import '../core/compiler/singbox_compile_input.dart';
import '../core/compiler/singbox_compile_result.dart';
import '../core/compiler/singbox_compiler.dart';
import '../core/compiler/singbox_target_version.dart';
import '../core/config/config_compatibility.dart';
import '../core/config/config_document.dart';
import '../core/config/dns_route_builder.dart';
import '../core/config/dynamic_rule_parser.dart';
import '../core/config/outbound_graph.dart';
import '../core/config/rule_set_catalog.dart';
import '../core/config/rule_set_service.dart';
import '../core/config/strategy_group_editor.dart';
import '../core/config/strategy_group_resolver.dart';
import '../core/config/strategy_groups.dart';
import '../core/engine/ffi_engine.dart';
import '../core/engine/mobile_engine.dart';
import '../core/engine/sing_box_engine.dart';
import '../core/engine/core_download_service.dart';
import '../core/engine/core_watchdog.dart';
import '../core/engine/subprocess_engine.dart';
import '../core/models/app_preferences.dart';
import '../core/models/app_settings.dart';
import '../core/models/app_settings_bundle.dart';
import '../core/models/dashboard_layout.dart';
import '../core/models/device_runtime_settings.dart';
import '../core/models/dns_connection_record.dart';
import '../core/models/dns_route_options.dart';
import '../core/models/kernel_config.dart';
import '../core/models/profile_entry.dart';
import '../core/models/proxy_node.dart';
import '../core/models/strategy_group_config.dart';
import '../core/models/subscription.dart';
import '../core/models/dns_query_result.dart';
import '../core/models/telemetry_snapshot.dart';
import '../core/util/log_level.dart';
import '../core/util/log_text.dart';
import '../core/net/outbound_ip_detector.dart';
import '../core/net/port_fallback.dart';
import '../core/net/port_inspector.dart';
import '../core/parser/share_uri_parser.dart';
import '../core/parser/subscription_fetcher.dart';
import '../core/storage/storage_service.dart';
import '../core/substore/substore_service.dart';
import '../core/system_proxy/system_proxy_manager.dart';
import '../core/system_proxy/system_proxy_snapshot.dart';
import '../core/tun/macos_tun_helper.dart';
import '../core/tun/windows_tun_helper.dart';
import 'core_log_notifier.dart';
import 'node_latency_notifier.dart';
import 'template_config_store.dart';
import 'telemetry_notifier.dart';

/// 按自定义顺序排列策略组：出现在 [customOrder] 中的组优先按该顺序排列，
/// 其余组保留原始相对顺序。
List<ProxyGroup> applyStrategyGroupOrder(
  List<ProxyGroup> groups,
  List<String> customOrder,
) {
  if (customOrder.isEmpty || groups.length <= 1) return groups;
  final byName = <String, ProxyGroup>{
    for (final group in groups) group.name: group,
  };
  final result = <ProxyGroup>[];
  final placed = <String>{};
  for (final rawTag in customOrder) {
    final tag = rawTag.trim();
    if (tag.isEmpty || !placed.add(tag)) continue;
    final matched = byName[tag];
    if (matched != null) result.add(matched);
  }
  for (final group in groups) {
    if (placed.add(group.name)) result.add(group);
  }
  return result;
}

class AppController extends ChangeNotifier {
  AppController({
    StorageService? storage,
    SystemProxyManager? systemProxy,
    SubscriptionFetcher? subscriptionFetcher,
    OutboundIpDetector? outboundIpDetector,
    WindowsTunHelper? windowsTunHelper,
    RuleSetService? ruleSetService,
    SingBoxEngine? engineOverride,
    MacosTunHelper? macosTunHelper,
  }) : _storage = storage ?? StorageService(),
       _systemProxy = systemProxy ?? SystemProxyManager(),
       _fetcher = subscriptionFetcher ?? SubscriptionFetcher(),
       _outboundIpDetector = outboundIpDetector,
       _windowsTunHelper = windowsTunHelper ?? WindowsTunHelper(),
       _ruleSetService = ruleSetService ?? RuleSetService(),
       _engineOverride = engineOverride,
       _macosTunHelper = macosTunHelper ?? MacosTunHelper() {
    _kernelConfigs = KernelConfigCatalog.builtIns();
    _kernelConfigsVersion++;
    _activeKernelConfigId = KernelConfigCatalog.ruleLiteId;
    _syncProjectedSettings();
  }

  /// 视觉回归测试注入固定应用内存，避免 `ProcessInfo.currentRss` 抖动导致
  /// golden 不稳定。非空时 [appMemoryBytes] 直接返回该值。
  static int? debugAppMemoryBytesOverride;

  final StorageService _storage;
  final RuleSetService _ruleSetService;

  /// 测试用引擎注入；生产代码保持 null，走正常的平台解析。
  final SingBoxEngine? _engineOverride;

  /// 供页面复用的存储实例。
  ///
  /// 页面自己 `StorageService()` 会丢掉注入的 baseDir，
  /// 测试里就会读到真实用户目录。统一从这里取，保证同一份数据源。
  StorageService get storage => _storage;

  /// 「模板与部署」生成、以及「模板与部署 · 路由草稿编辑」共同维护的配置草稿。
  ///
  /// 两页共用同一个 [TextEditingController]，因此切换页面不会丢失编辑。
  final TemplateConfigStore templateConfig = TemplateConfigStore();

  final SystemProxyManager _systemProxy;
  final SubscriptionFetcher _fetcher;
  final MacosTunHelper _macosTunHelper;

  /// Windows 普通用户开启 TUN 时通过 UAC 拉起提权助手；停止与热重载走
  /// 控制文件，不再弹第二次授权。
  final WindowsTunHelper _windowsTunHelper;

  /// 可注入的出站 IP 检测器；为空时按当前 Mixed 端口即时创建。
  final OutboundIpDetector? _outboundIpDetector;

  // Sub-Store 内嵌后端服务
  late final SubStoreService _substore = SubStoreService();
  SubStoreService get substore => _substore;

  /// Installs/upgrades the setuid-root TUN helper on demand and points it at
  /// the current app-support directory. Prompts for admin only on (re)install.
  Future<void> _ensureTunHelperInstalled() async {
    if (!Platform.isMacOS) return;
    final baseDir = await _storage.getBaseDir();
    final prompted = await _macosTunHelper.ensureInstalled(baseDir);
    _macosTunHelper.installedHelper = _macosTunHelper.installedHelperPath(
      baseDir,
    );
    if (prompted) {
      _pushAppLog('info', '已安装 setuid TUN 助手（需要管理员授权，仅首次或升级时）');
    }
  }

  /// Windows 非管理员进程无法创建 WinTun 网卡。只有「Windows + 开启 TUN +
  /// 当前进程未提权」三个条件同时成立时才需要提权助手；已经是管理员时
  /// 内嵌 FFI 引擎可以直接挂载。
  bool get _needsWindowsTunHelper =>
      Platform.isWindows &&
      _settings.tunEnabled &&
      !_windowsTunHelper.isCurrentProcessElevated();

  SingBoxEngine? _activeEngine;
  bool _tunHelperActive = false;
  bool get isTunHelperActive => _tunHelperActive;

  late final FfiSingBoxEngine _ffiEngine = FfiSingBoxEngine();
  late final SubprocessSingBoxEngine _processEngine = SubprocessSingBoxEngine();
  late final MobileMethodChannelEngine _mobileEngine =
      MobileMethodChannelEngine();

  /// 供设置 / 工具页读取只读内核信息与原生桥接能力。
  MobileMethodChannelEngine get mobileEngine => _mobileEngine;

  ClashApiClient? _clashApi;
  Timer? _telemetryTimer;

  /// 控制面存活看门狗。连接期间持续探测 Clash API；连续失联时停核并恢复
  /// 系统代理，避免界面显示「已连接」而实际整机断网。
  CoreWatchdog? _watchdog;

  bool _initialized = false;
  bool get initialized => _initialized;

  AppPreferences _preferences = const AppPreferences();
  AppPreferences get preferences => _preferences;

  DeviceRuntimeSettings _runtimeSettings = const DeviceRuntimeSettings();
  DeviceRuntimeSettings get runtimeSettings => _runtimeSettings;

  AppSettings _settings = const AppSettings();
  AppSettings get settings => _settings;

  void _syncProjectedSettings() {
    final active = activeKernelConfig;
    final managed = active?.managed ?? const ManagedKernelSpec();
    final isManaged = active == null || active.isManaged;
    final dns = managed.dns;
    final route = managed.route;
    _settings = AppSettings(
      mixedPort: _runtimeSettings.mixedPort,
      clashApiPort: _runtimeSettings.clashApiPort,
      clashApiSecret: _runtimeSettings.clashApiSecret,
      routingMode: _runtimeSettings.routingMode,
      systemProxyEnabled: _preferences.systemProxyEnabled,
      tunEnabled: _runtimeSettings.tunEnabled,
      tunStack: _runtimeSettings.tunStack,
      tunMtu: _runtimeSettings.tunMtu,
      tunStrictRoute: _runtimeSettings.tunStrictRoute,
      bypassLanAndChina: isManaged ? route.bypassLanAndChina : true,
      allowLan: _runtimeSettings.allowLan,
      remoteDns: isManaged ? dns.remoteUpstream : 'https://1.1.1.1/dns-query',
      directDns: isManaged ? dns.directUpstream : '223.5.5.5',
      latencyTestUrl: _preferences.latencyTestUrl,
      latencyTimeoutMs: _preferences.latencyTimeoutMs,
      enginePreference: _preferences.enginePreference,
      externalBinaryPath: _preferences.externalBinaryPath,
      customLibraryPath: _preferences.customLibraryPath,
      logLevel: _runtimeSettings.logLevel,
      darkMode: _preferences.darkMode,
      visualStyle: _preferences.visualStyle,
      glassBackdrop: _preferences.glassBackdrop,
      dnsEnabled: isManaged ? dns.enabled : true,
      dnsFinal: isManaged && dns.finalServer.isNotEmpty
          ? dns.finalServer
          : 'dns-remote',
      dnsIndependentCache: isManaged ? dns.independentCache : true,
      dnsRules: isManaged ? dns.rules : const <DnsRule>[],
      routeFinal: isManaged && route.finalOutbound.isNotEmpty
          ? route.finalOutbound
          : 'proxy',
      routeAutoDetectInterface: isManaged ? route.autoDetectInterface : true,
      routeFindProcess: isManaged ? route.findProcess : false,
      routeOverrideAndroidVpn: isManaged ? route.overrideAndroidVpn : false,
      routeDefaultInterface: isManaged ? route.defaultInterface : '',
      routeDefaultMark: isManaged ? route.defaultMark : 0,
      routeDefaultDomainResolver: isManaged ? route.defaultDomainResolver : '',
      routeDefaultNetworkStrategy: isManaged
          ? route.defaultNetworkStrategy
          : '',
      routeDefaultNetworkType: isManaged
          ? route.defaultNetworkType
          : const <String>[],
      routeDefaultFallbackNetworkType: isManaged
          ? route.defaultFallbackNetworkType
          : const <String>[],
      routeDefaultFallbackDelay: isManaged ? route.defaultFallbackDelay : '',
      customDnsServers: isManaged
          ? dns.customServers
          : const <CustomDnsServer>[],
      routeRuleSets: (active != null && active.isManaged)
          ? route.ruleSets
          : _preferences.routeRuleSets,
      ruleSetHubTemplate: _preferences.ruleSetHubTemplate,
      ruleSetSources: _preferences.ruleSetSources,
      ruleSetDownloadViaProxy: _preferences.ruleSetDownloadViaProxy,
      routeRules: isManaged ? route.rules : const <RouteRule>[],
      customStrategyGroups: isManaged
          ? [
              for (final g in managed.strategyGroups.customGroups)
                CustomStrategyGroup(
                  id: g.id,
                  tag: g.tag,
                  type: g.type,
                  members: g.members,
                  filterKeywords: g.includeKeywords,
                  defaultMember: g.defaultMember,
                  interruptExistConnections: g.interruptExistConnections,
                  url: g.url,
                  interval: g.interval,
                  tolerance: g.tolerance,
                  enabled: g.enabled,
                  icon: g.icon,
                ),
            ]
          : const <CustomStrategyGroup>[],
      substoreEnabled: _preferences.substoreEnabled,
      substorePort: _preferences.substorePort,
      substoreAutoStart: _preferences.substoreAutoStart,
      substoreDataDir: _preferences.substoreDataDir,
      substoreNodeBinary: _preferences.substoreNodeBinary,
      substoreRemoteUrl: _preferences.substoreRemoteUrl,
      substoreRemoteUseOfficialUi: _preferences.substoreRemoteUseOfficialUi,
      coreRepo: _preferences.coreRepo,
      launchAtStartup: _preferences.launchAtStartup,
      minimizeToTrayOnClose: _preferences.minimizeToTrayOnClose,
      restoreSystemProxyOnExit: _preferences.restoreSystemProxyOnExit,
      coreDownloadViaProxy: _preferences.coreDownloadViaProxy,
      coreDownloadMirrorPrefix: _preferences.coreDownloadMirrorPrefix,
      perAppProxyMode: _runtimeSettings.perAppProxyMode,
      perAppProxyPackages: _runtimeSettings.perAppProxyPackages,
      androidNetworkSwitchBehavior:
          _runtimeSettings.androidNetworkSwitchBehavior,
    );
  }

  Future<void> _persistAppSettingsBundle() async {
    _syncProjectedSettings();
    await _storage.saveAppSettingsBundle(
      AppSettingsBundle(preferences: _preferences, runtime: _runtimeSettings),
    );
  }

  Future<void> _persistSubscriptions() async {
    _invalidateGroupCaches();
    await _storage.saveSubscriptions(_subscriptions);
  }

  Future<void> _persistKernelConfigs() async {
    _invalidateGroupCaches();
    _syncProjectedSettings();
    await _storage.saveKernelConfigs(
      _kernelConfigs,
      activeConfigId: _activeKernelConfigId,
    );
  }

  void _invalidateGroupCaches() {
    _groupResolver.invalidate();
    _hasDisplayGroupsCache = false;
  }

  /// 仅承载主题明暗的 [ValueListenable]。
  ///
  /// 根节点只监听它，避免任何 AppController 通知（例如一次设置保存）都把
  /// 整个 `MaterialApp` 连同当前页面重建一遍。
  final ValueNotifier<bool> _darkMode = ValueNotifier<bool>(false);
  ValueListenable<bool> get darkModeListenable => _darkMode;

  final ValueNotifier<AppVisualStyle> _visualStyle =
      ValueNotifier<AppVisualStyle>(AppVisualStyle.material3);
  ValueListenable<AppVisualStyle> get visualStyleListenable => _visualStyle;
  AppVisualStyle get visualStyle => _preferences.visualStyle;

  final ValueNotifier<LiquidGlassBackdrop> _glassBackdrop =
      ValueNotifier<LiquidGlassBackdrop>(LiquidGlassBackdrop.aurora);
  ValueListenable<LiquidGlassBackdrop> get glassBackdropListenable =>
      _glassBackdrop;
  LiquidGlassBackdrop get glassBackdrop => _preferences.glassBackdrop;

  /// 每次通知前同步主题值；值未变化时 [ValueNotifier] 不会触发监听者。
  @override
  void notifyListeners() {
    _darkMode.value = _settings.darkMode;
    _visualStyle.value = _settings.visualStyle;
    _glassBackdrop.value = _settings.glassBackdrop;
    super.notifyListeners();
  }

  /// 本次运行实际生效的端口覆盖。
  ///
  /// 设置里的端口被占用时，启动流程会回退到相邻端口。覆盖只存在于内存：
  /// 用户设置的端口是「他想要的那个」，回退是本次运行的事实，不该被写回
  /// settings.json——否则下次那个占用进程不在了，用户却再也回不到原端口。
  int? _effectiveMixedPort;
  int? _effectiveClashApiPort;

  /// 合成运行配置时实际使用的设置。
  ///
  /// 所有 `ConfigSynthesizer.synthesize` 调用都必须走这里而不是 [_settings]，
  /// 否则回退后的端口不会写进 inbound 的 listen_port 与
  /// `external_controller`，内核会仍然去绑被占用的端口。
  AppSettings get effectiveSettings => _withEffectivePorts(_settings);

  AppSettings _withEffectivePorts(AppSettings settings) => settings.copyWith(
    mixedPort: _effectiveMixedPort ?? settings.mixedPort,
    clashApiPort: _effectiveClashApiPort ?? settings.clashApiPort,
  );

  /// 实际生效的 Mixed 入站端口。
  int get effectiveMixedPort => _effectiveMixedPort ?? _settings.mixedPort;

  /// 实际生效的 Clash API 端口。
  int get effectiveClashApiPort =>
      _effectiveClashApiPort ?? _settings.clashApiPort;

  /// 本次运行是否发生了端口回退（用于界面提示）。
  bool get hasPortFallback =>
      _effectiveMixedPort != null || _effectiveClashApiPort != null;

  /// 端口回退的说明文案；未回退时为 null。
  String? get portFallbackNotice {
    final parts = <String>[];
    if (_effectiveMixedPort != null) {
      parts.add('Mixed 入站 ${_settings.mixedPort} → $_effectiveMixedPort');
    }
    if (_effectiveClashApiPort != null) {
      parts.add(
        'Clash API ${_settings.clashApiPort} → $_effectiveClashApiPort',
      );
    }
    if (parts.isEmpty) return null;
    return '端口被占用，本次运行改用：${parts.join('；')}';
  }

  void _clearPortFallback() {
    _effectiveMixedPort = null;
    _effectiveClashApiPort = null;
  }

  /// 探测两个端口的占用情况并回退。
  ///
  /// 必须在合成配置之前调用：端口写进配置后内核启动时才能绑定。
  /// 探测失败（拿不到占用进程）时按「未占用」处理，交给内核自己报错，
  /// 不因为探测失败而阻止启动。
  Future<void> _resolvePortFallback() async {
    _clearPortFallback();

    final mixed = await resolvePortWithFallback(
      requestedPort: _settings.mixedPort,
      serviceName: 'Mixed 代理入站',
    );
    if (mixed.fellBack) {
      _effectiveMixedPort = mixed.effectivePort;
      _pushAppLog('warn', describePortFallback('Mixed 代理入站', mixed));
    }

    // Clash API 回退后不能撞上回退后的 Mixed 端口。
    final clash = await resolvePortWithFallback(
      requestedPort: _settings.clashApiPort,
      serviceName: 'Clash API 控制面',
      inspectPort: (port) async {
        if (port == (mixed.effectivePort)) {
          return PortOccupant(port: port, localAddress: '127.0.0.1:$port');
        }
        return PortInspector().inspectPort(port);
      },
    );
    if (clash.fellBack) {
      _effectiveClashApiPort = clash.effectivePort;
      _pushAppLog('warn', describePortFallback('Clash API 控制面', clash));
    }
  }

  List<Subscription> _subscriptions = const <Subscription>[];
  List<Subscription> get subscriptions => List.unmodifiable(_subscriptions);
  int _subscriptionsVersion = 0;

  List<Subscription> get enabledSubscriptions =>
      List.unmodifiable(_subscriptions.where((s) => s.enabled));

  List<KernelConfig> _kernelConfigs = const <KernelConfig>[];
  List<KernelConfig> get kernelConfigs => List.unmodifiable(_kernelConfigs);
  int _kernelConfigsVersion = 0;
  int _runtimeGroupsVersion = 0;
  int _strategyOrderVersion = 0;
  int _selectionVersion = 0;

  // Active nodes cache
  bool _hasActiveNodesCache = false;
  List<ProxyNode> _cachedActiveNodes = const [];
  Map<String, ProxyNode> _cachedActiveNodeByTag = const {};
  String? _cachedNodesConfigId;
  KernelConfigMode? _cachedNodesConfigMode;
  DateTime? _cachedNodesConfigUpdatedAt;
  String? _cachedNodesRawJson;
  int _cachedNodesSubscriptionsVersion = -1;

  // Display groups cache
  bool _hasDisplayGroupsCache = false;
  List<ProxyGroup> _cachedDisplayGroups = const [];
  Map<String, ProxyGroup> _cachedDisplayGroupByName = const {};
  Map<String, String> _cachedEffectiveLeafByGroup = const {};
  bool _cachedGroupsConnected = false;
  int _cachedGroupsRuntimeVersion = -1;
  String? _cachedGroupsConfigId;
  DateTime? _cachedGroupsConfigUpdatedAt;
  Map<String, String>? _cachedGroupsSelectionSnapshot;
  int _cachedGroupsSelectionVersion = -1;
  int _cachedGroupsSubscriptionsVersion = -1;
  int _cachedGroupsStrategyOrderVersion = -1;
  int _cachedGroupsKernelConfigsVersion = -1;

  // Visibility-aware telemetry state
  bool _windowVisible = true;
  bool _windowMinimized = false;
  String _activeTabName = 'dashboard';
  int _telemetryTickCount = 0;
  SingBoxEngine? _pollingEngine;
  bool _telemetryPollInFlight = false;

  String _activeKernelConfigId = '';
  String get activeKernelConfigId => _activeKernelConfigId;

  KernelConfig? get activeKernelConfig {
    if (_kernelConfigs.isEmpty) return null;
    for (final config in _kernelConfigs) {
      if (config.id == _activeKernelConfigId) return config;
    }
    return _kernelConfigs.first;
  }

  static const String generatorSlotConfigId = 'generator-active-config';

  /// 仅包含纯订阅源的投影列表，供配置生成器选择节点来源（不包含原生直通内核配置）。
  List<ProfileEntry> get subscriptionProfiles =>
      List.unmodifiable(<ProfileEntry>[
        for (final sub in _subscriptions)
          ProfileEntry(
            id: sub.id,
            name: sub.name,
            kind: switch (sub.kind) {
              SubscriptionKind.remoteUrl => ProfileKind.subscription,
              SubscriptionKind.builtIn => ProfileKind.builtIn,
              SubscriptionKind.localNodes => ProfileKind.localConfig,
            },
            updatedAt: sub.updatedAt,
            subscriptionUrl: sub.subscriptionUrl,
            nodes: sub.nodes,
            quota: sub.quota,
            autoUpdateHours: sub.autoUpdateHours,
            autoUpdateEnabled: sub.autoUpdateEnabled,
            updateOnStartup: sub.updateOnStartup,
          ),
      ]);

  /// 配置生成器默认高亮的订阅源（优先首个启用订阅）。
  ProfileEntry? get activeSubscriptionProfile {
    final list = subscriptionProfiles;
    if (list.isEmpty) return null;
    for (final sub in _subscriptions) {
      if (sub.enabled) {
        return list.firstWhere(
          (entry) => entry.id == sub.id,
          orElse: () => list.first,
        );
      }
    }
    return list.first;
  }

  /// 兼容视图（阶段 3 UI 重组前供旧组件读取）：投影订阅源与原生直通配置。
  List<ProfileEntry> get profiles => List.unmodifiable(<ProfileEntry>[
    ...subscriptionProfiles,
    for (final config in _kernelConfigs)
      if (config.isRawPassthrough)
        ProfileEntry(
          id: config.id,
          name: config.name,
          kind: config.raw.hasSourceUrl
              ? ProfileKind.subscription
              : ProfileKind.localConfig,
          updatedAt: config.updatedAt,
          subscriptionUrl: config.raw.sourceUrl,
          nodes: ShareUriParser.parseNodesOnly(config.raw.rawJson),
          rawSingBoxJson: config.raw.rawJson,
          selectedOutboundsByGroup: config.selectedOutboundsByGroup,
          selectedOutboundTag:
              config.selectedOutboundForGroup('proxy') ??
              config.selectedOutboundForGroup('connect') ??
              '',
        ),
  ]);

  String get activeProfileId {
    final active = activeKernelConfig;
    if (active != null && active.isRawPassthrough) return active.id;
    return _subscriptions.isNotEmpty ? _subscriptions.first.id : '';
  }

  /// 兼容旧接口：新架构已彻底移除反向同步，不再有不可编辑规则提示。
  List<Map<String, dynamic>> get unsupportedDnsRules => const [];
  List<Map<String, dynamic>> get unsupportedRouteRules => const [];
  List<String> get configImportNotes => const [];

  /// 规则集缓存状态与本地路径。由 [refreshRuleSetStatuses] 刷新。
  List<RuleSetCacheStatus> _ruleSetStatuses = const [];
  List<RuleSetCacheStatus> get ruleSetStatuses =>
      List.unmodifiable(_ruleSetStatuses);

  Set<String> _downloadingRuleSetTags = const {};
  Set<String> get downloadingRuleSetTags =>
      Set.unmodifiable(_downloadingRuleSetTags);

  bool _refreshingRuleSets = false;
  bool get isRefreshingRuleSets => _refreshingRuleSets;

  Future<void>? _ruleSetRefreshFuture;
  bool _ruleSetRefreshRequested = false;

  /// `tag -> 本地有效规则集文件绝对路径`。
  Map<String, String> _localRuleSetPaths = const {};

  /// 最近一次成功启动 / 热重载的运行配置，用于热重载失败时回滚保活。
  String? _lastGoodConfigJson;

  /// 兼容视图：当前激活内核配置投影为 ProfileEntry。
  ProfileEntry? get activeProfile {
    final active = activeKernelConfig;
    if (active == null) return null;
    if (active.isRawPassthrough) {
      return ProfileEntry(
        id: active.id,
        name: active.name,
        kind: active.raw.hasSourceUrl
            ? ProfileKind.subscription
            : ProfileKind.localConfig,
        updatedAt: active.updatedAt,
        subscriptionUrl: active.raw.sourceUrl,
        nodes: activeNodes,
        rawSingBoxJson: active.raw.rawJson,
        selectedOutboundsByGroup: active.selectedOutboundsByGroup,
        selectedOutboundTag:
            active.selectedOutboundForGroup('proxy') ??
            active.selectedOutboundForGroup('connect') ??
            '',
      );
    }
    final primarySub = _subscriptions.isNotEmpty ? _subscriptions.first : null;
    return ProfileEntry(
      id: primarySub?.id ?? active.id,
      name: primarySub?.name ?? active.name,
      kind: primarySub == null
          ? ProfileKind.localConfig
          : switch (primarySub.kind) {
              SubscriptionKind.remoteUrl => ProfileKind.subscription,
              SubscriptionKind.builtIn => ProfileKind.builtIn,
              SubscriptionKind.localNodes => ProfileKind.localConfig,
            },
      updatedAt: active.updatedAt,
      subscriptionUrl: primarySub?.subscriptionUrl ?? '',
      nodes: primarySub?.nodes ?? activeNodes,
      quota: primarySub?.quota,
      selectedOutboundsByGroup: active.selectedOutboundsByGroup,
      selectedOutboundTag:
          active.selectedOutboundForGroup('connect') ??
          active.selectedOutboundForGroup('proxy') ??
          '',
    );
  }

  // ---------------------------------------------------------------------------
  // Rule-set cache / download orchestration
  // ---------------------------------------------------------------------------

  /// 重新扫描本地缓存并汇总生效配置 + 用户设置里的全部规则集。
  ///
  /// 下载完成、初始化与用户手动刷新可能同时触发。并发调用不能直接丢弃，
  /// 否则最后一次状态变化（例如刚写入的 .meta.json）要等下一次操作才显示。
  /// 这里合并成「当前轮结束后再跑一轮」。
  Future<void> refreshRuleSetStatuses() {
    final running = _ruleSetRefreshFuture;
    if (running != null) {
      _ruleSetRefreshRequested = true;
      return running;
    }
    final completer = Completer<void>();
    _ruleSetRefreshFuture = completer.future;
    unawaited(_runRuleSetRefresh(completer));
    return completer.future;
  }

  Future<void> _runRuleSetRefresh(Completer<void> completer) async {
    try {
      do {
        _ruleSetRefreshRequested = false;
        await _refreshRuleSetStatusesOnce();
      } while (_ruleSetRefreshRequested);
      completer.complete();
    } catch (error, stack) {
      completer.completeError(error, stack);
    } finally {
      _ruleSetRefreshFuture = null;
    }
  }

  Future<void> _refreshRuleSetStatusesOnce() async {
    _refreshingRuleSets = true;
    try {
      final dir = await _storage.getRuleSetsDir();
      final local = _ruleSetService.scanLocalRuleSetPaths(dir);
      Map<String, dynamic>? activeConfig;
      final profile = activeProfile;
      if (profile != null && profile.hasRawJson) {
        try {
          final decoded = jsonDecode(profile.rawSingBoxJson!);
          if (decoded is Map) {
            activeConfig = Map<String, dynamic>.from(decoded);
          }
        } catch (_) {
          // 原始配置正在编辑 / 损坏时只按设置统计，不影响其余功能。
        }
      }
      _ruleSetStatuses = await _ruleSetService.inspectRuleSets(
        rulesetsDir: dir,
        settings: _settings,
        activeConfig: activeConfig,
      );
      _localRuleSetPaths = local;
    } catch (e) {
      _pushAppLog('warn', '规则集状态刷新失败: $e');
    } finally {
      _refreshingRuleSets = false;
      notifyListeners();
    }
  }

  /// 下载 / 更新单条规则集。返回 `null` 表示成功，否则为中文错误。
  Future<String?> downloadRuleSet(
    String tag, {
    bool reloadIfConnected = true,
  }) async {
    final normalized = tag.trim();
    if (normalized.isEmpty) return '规则集 tag 不能为空';
    if (_downloadingRuleSetTags.contains(normalized)) {
      return '规则集 $normalized 正在下载中';
    }
    final entry = _findRuleSetEntry(normalized);
    if (entry == null) return '未找到规则集 $normalized';
    if (entry.type == RouteRuleSetType.local) {
      await refreshRuleSetStatuses();
      return null;
    }

    _downloadingRuleSetTags = {..._downloadingRuleSetTags, normalized};
    notifyListeners();
    try {
      final dir = await _storage.getRuleSetsDir();
      final result = await _ruleSetService.downloadRuleSet(
        entry: entry,
        settings: _settings,
        rulesetsDir: dir,
        viaProxy: _settings.ruleSetDownloadViaProxy && isConnected,
        proxyPort: effectiveMixedPort,
      );
      await refreshRuleSetStatuses();
      if (!result.ok) return result.error;
      if (reloadIfConnected && isConnected) {
        await reloadTunnelIfRunning();
      }
      return null;
    } catch (e) {
      await refreshRuleSetStatuses();
      return '规则集 $normalized 下载失败: $e';
    } finally {
      _downloadingRuleSetTags =
          _downloadingRuleSetTags.where((item) => item != normalized).toSet();
      notifyListeners();
    }
  }

  /// 批量下载全部未缓存 / 下载失败的 remote 规则集。
  Future<({int succeeded, int failed, List<String> errors})>
      downloadAllRuleSets({bool reloadIfConnected = true}) async {
    if (_ruleSetStatuses.isEmpty) await refreshRuleSetStatuses();
    final targets = <String>[
      for (final status in _ruleSetStatuses)
        if (status.type == RouteRuleSetType.remote &&
            (status.state == RuleSetDownloadState.notCached ||
                status.state == RuleSetDownloadState.failed))
          status.tag,
    ];

    var succeeded = 0;
    var failed = 0;
    final errors = <String>[];
    for (final tag in targets) {
      final error = await downloadRuleSet(tag, reloadIfConnected: false);
      if (error == null) {
        succeeded++;
      } else {
        failed++;
        errors.add(error);
      }
    }
    if (succeeded > 0 && reloadIfConnected && isConnected) {
      await reloadTunnelIfRunning();
    }
    return (succeeded: succeeded, failed: failed, errors: errors);
  }

  /// 删除单条规则集的本地缓存并刷新状态。
  Future<void> clearRuleSetCache(String tag) async {
    final normalized = tag.trim();
    if (normalized.isEmpty) return;
    final dir = await _storage.getRuleSetsDir();
    await _ruleSetService.clearCache(dir, normalized);
    await refreshRuleSetStatuses();
  }

  /// DNS 规则拖拽重排：处理 ReorderableListView 的索引偏移后持久化。
  Future<void> reorderDnsRules(int oldIndex, int newIndex) async {
    final rules = List<DnsRule>.from(_settings.dnsRules);
    final reordered = _reorderList(rules, oldIndex, newIndex);
    if (reordered == null) return;
    await updateSettings(
      _settings.copyWith(dnsRules: reordered),
      reloadCore: true,
    );
  }

  /// 路由规则拖拽重排：处理 ReorderableListView 的索引偏移后持久化。
  Future<void> reorderRouteRules(int oldIndex, int newIndex) async {
    final rules = List<RouteRule>.from(_settings.routeRules);
    final reordered = _reorderList(rules, oldIndex, newIndex);
    if (reordered == null) return;
    await updateSettings(
      _settings.copyWith(routeRules: reordered),
      reloadCore: true,
    );
  }

  /// 保存引用规则集的规则：先补齐预设条目并预下载，再安全热重载。
  ///
  /// 下载失败时返回 `(ok: false, error: ...)`，**不**触发热重载——避免把
  /// 未缓存的 remote 推给运行中的内核，让一次网络超时打掉现有隧道。
  Future<({bool ok, String? error})> saveRuleWithRuleSets({
    required AppSettings updated,
    Iterable<String> referencedRuleSetTags = const <String>[],
  }) async {
    final references = <String>{
      for (final tag in referencedRuleSetTags)
        if (tag.trim().isNotEmpty) tag.trim(),
    };

    final entries = <RouteRuleSetEntry>[];
    for (final entry in updated.routeRuleSets) {
      final trimmed = entry.tag.trim();
      entries.add(entry.tag == trimmed ? entry : entry.copyWith(tag: trimmed));
    }
    final existingTags = <String>{
      for (final entry in entries)
        if (entry.tag.isNotEmpty) entry.tag,
    };
    for (final tag in references) {
      if (existingTags.contains(tag)) continue;
      final preset = findRuleSetPreset(tag);
      if (preset == null) {
        final activeEntry = _findRuleSetEntry(tag);
        if (activeEntry == null) {
          return (ok: false, error: '规则集 $tag 不存在，无法保存引用它的规则');
        }
        entries.add(activeEntry);
      } else {
        entries.add(presetRuleSetEntry(
          preset,
          hubTemplate: updated.ruleSetHubTemplate,
        ));
      }
      existingTags.add(tag);
    }

    await updateSettings(
      updated.copyWith(routeRuleSets: entries),
      reloadCore: false,
    );

    final failures = <String>[];
    for (final tag in references) {
      final error = await downloadRuleSet(tag, reloadIfConnected: false);
      if (error != null) failures.add(error);
    }
    if (failures.isNotEmpty) {
      return (ok: false, error: failures.join('；'));
    }

    if (isConnected) {
      await reloadTunnelIfRunning();
    }
    return (ok: true, error: null);
  }

  /// 当前已有的规则集 tag 列表（启用的自定义规则集 + 当前生效配置自带规则集）。
  ///
  /// 供路由/DNS 规则编辑器与快速规则的 `rule_set` 下拉框使用，保证只能选到
  /// 当前已有的规则集，不产生悬空引用。
  List<String> get availableRuleSetTags {
    final tags = <String>[];
    final seen = <String>{};
    void add(String raw) {
      final tag = raw.trim();
      if (tag.isNotEmpty && seen.add(tag)) tags.add(tag);
    }

    for (final entry in _settings.routeRuleSets) {
      if (entry.enabled) add(entry.tag);
    }
    for (final entry in _knownRuleSetEntries()) {
      if (entry.id.startsWith('active-')) add(entry.tag);
    }
    return tags;
  }

  /// 按 tag 找规则集条目：用户设置优先，其次当前生效配置的 `route.rule_set`。
  RouteRuleSetEntry? _findRuleSetEntry(String tag) {
    for (final entry in _knownRuleSetEntries()) {
      if (entry.tag.trim() == tag) return entry;
    }
    return null;
  }

  List<RouteRuleSetEntry> _knownRuleSetEntries() {
    final entries = <RouteRuleSetEntry>[];
    final seen = <String>{};
    void add(RouteRuleSetEntry entry) {
      final tag = entry.tag.trim();
      if (tag.isEmpty || !seen.add(tag)) return;
      entries.add(entry);
    }

    for (final entry in _settings.routeRuleSets) {
      add(entry);
    }
    for (final entry in _preferences.routeRuleSets) {
      add(entry);
    }

    final profile = activeProfile;
    if (profile == null || !profile.hasRawJson) return entries;
    try {
      final decoded = jsonDecode(profile.rawSingBoxJson!);
      if (decoded is! Map) return entries;
      final route = decoded['route'];
      if (route is! Map) return entries;
      final ruleSets = route['rule_set'];
      if (ruleSets is! List) return entries;
      for (final raw in ruleSets.whereType<Map>()) {
        final tag = (raw['tag'] as String?)?.trim() ?? '';
        if (tag.isEmpty) continue;
        add(RouteRuleSetEntry(
          id: 'active-$tag',
          tag: tag,
          type: RouteRuleSetType.fromId(raw['type'] as String?),
          format: RouteRuleSetFormat.fromId(raw['format'] as String?),
          url: (raw['url'] as String?) ?? '',
          path: (raw['path'] as String?) ?? '',
        ));
      }
    } catch (_) {
      // 原始配置不可解析时只返回用户设置里的条目。
    }
    return entries;
  }

  /// 统一的 ReorderableListView 索引换算；越界或原地移动返回 null。
  List<T>? _reorderList<T>(List<T> items, int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= items.length) return null;
    var target = newIndex;
    if (target > oldIndex) target -= 1;
    if (target < 0) target = 0;
    if (target >= items.length) target = items.length - 1;
    if (target == oldIndex) return null;
    final item = items.removeAt(oldIndex);
    items.insert(target, item);
    return items;
  }

  TunnelLifecycleState _lifecycleState = TunnelLifecycleState.disconnected;
  TunnelLifecycleState get lifecycleState => _lifecycleState;

  bool get isConnected => _lifecycleState == TunnelLifecycleState.connected;

  EngineRuntimeStatus _engineStatus = const EngineRuntimeStatus(
    running: false,
    driverName: '正在检测核心',
  );
  EngineRuntimeStatus get engineStatus => _engineStatus;

  String? _errorBanner;
  String? get errorBanner => _errorBanner;

  String? _infoBanner;
  String? get infoBanner => _infoBanner;

  String? _startupWarning;
  String? get startupWarning => _startupWarning;

  /// 记录启动期异常并通知界面。main 用它兜住 initialize，避免窗口停在白屏。
  void reportStartupError(Object error, [StackTrace? stack]) {
    final raw = error.toString().replaceFirst('Exception: ', '');
    _startupWarning = '启动时发生异常，部分功能可能不可用：$raw';
    _pushAppLog('error', '启动异常: $raw');
    if (stack != null) debugPrint('$stack');
    notifyListeners();
  }

  /// 数据目录写入失败（常见于杀软或受管环境拦截未签名程序）。
  void reportStorageWarning(String detail) {
    _startupWarning =
        '无法写入应用数据目录，设置与订阅的改动不会被保存：$detail\n'
        '请检查杀毒软件或系统策略是否拦截了 Meridian 对数据目录的写入。';
    _pushAppLog('error', '数据目录写入失败: $detail');
    notifyListeners();
  }

  void dismissStartupWarning() {
    if (_startupWarning == null) return;
    _startupWarning = null;
    notifyListeners();
  }

  List<ProxyGroup> _runtimeGroups = const [];

  final _groupResolver = StrategyGroupResolver();

  // ---------------------------------------------------------------------------
  // 高频状态子 Notifier
  //
  // 流量、连接、日志、节点延迟的刷新频率远高于生命周期与设置。它们各自
  // 独立通知，页面只监听自己用到的子块；AppController 本身不再因轮询或
  // 日志追加而通知，避免整棵界面树重建。
  // ---------------------------------------------------------------------------

  final TelemetryNotifier _telemetry = TelemetryNotifier();
  final CoreLogNotifier _coreLogs = CoreLogNotifier();
  final NodeLatencyNotifier _nodeLatency = NodeLatencyNotifier();

  TelemetryNotifier get telemetry => _telemetry;
  CoreLogNotifier get coreLogs => _coreLogs;
  NodeLatencyNotifier get nodeLatency => _nodeLatency;

  bool get isBatchTesting => _nodeLatency.isBatchTesting;

  // 门面 getter：既有页面与测试继续按 AppController 读取，不必改写。
  List<TrafficSample> get trafficHistory => _telemetry.trafficHistory;
  int get currentUpBps => _telemetry.currentUpBps;
  int get currentDownBps => _telemetry.currentDownBps;
  int get peakDownBps => _telemetry.peakDownBps;
  int get peakUpBps => _telemetry.peakUpBps;
  int get sessionUploadBytes => _telemetry.sessionUploadBytes;
  int get sessionDownloadBytes => _telemetry.sessionDownloadBytes;
  int get totalSessionTrafficBytes => _telemetry.totalSessionTrafficBytes;
  int get totalRequests => _telemetry.totalRequests;
  int get totalDnsQueries => _telemetry.totalDnsQueries;

  /// 运行期间产生的 DNS 解析 / DNS 连接（最新在前）。
  ///
  /// 数据归 [TelemetryNotifier]：日志行与连接轮询都是高频来源，页面必须
  /// 监听 `controller.telemetry` 而不是本对象，避免整棵界面树重建。
  List<DnsConnectionRecord> get dnsRecords => _telemetry.dnsRecords;

  void clearDnsRecords() => _telemetry.clearDnsRecords();

  OutboundIpInfo? _outboundIpInfo;
  OutboundIpInfo? get outboundIpInfo => _outboundIpInfo;

  bool _isDetectingOutboundIp = false;
  bool get isDetectingOutboundIp => _isDetectingOutboundIp;

  String? _outboundIpError;
  String? get outboundIpError => _outboundIpError;

  /// 检测结果对应的出站已被切换时，提示用户重新检测。
  bool get isOutboundIpStale {
    final info = _outboundIpInfo;
    if (info == null) return false;
    final tag = info.outboundTag.trim();
    if (tag.isEmpty) return false;
    return tag != currentPrimaryOutboundTag;
  }

  /// 当前内核占用内存。未连接时归零，连接后优先使用 Clash API 的原生
  /// `memory` 字段，缺失时回退引擎状态里的采样值。
  int get coreMemoryBytes {
    if (!isConnected) return 0;
    final raw = _telemetry.coreMemoryBytes;
    return raw > 0 ? raw : _engineStatus.memoryBytes;
  }

  /// 当前应用占用内存。
  ///
  /// - 测试注入 [debugAppMemoryBytesOverride] 时直接返回固定值；
  /// - 冷启动（尚未 [initialize]）返回 0，保证 golden / widget 测试稳定；
  /// - 其余情况返回 [_sampleAppMemory] 的采样值。
  int get appMemoryBytes {
    final override = debugAppMemoryBytesOverride;
    if (override != null) return override;
    if (!_initialized) return 0;
    return _telemetry.appMemoryBytes;
  }

  /// 当前活跃连接数；未连接时归零。
  int get activeConnectionsCount =>
      isConnected ? _telemetry.activeConnectionsCount : 0;

  List<ActiveConnection> get connections => _telemetry.connections;

  /// 已关闭连接历史（跨会话保留，由 [clearClosedConnections] 手动清空）。
  List<ActiveConnection> get closedConnections => _telemetry.closedConnections;

  void clearClosedConnections() => _telemetry.clearClosedConnections();

  List<CoreLogEntry> get logs => _coreLogs.logs;

  int _localLogSeq = 100000;

  /// 开始一次新的代理会话：清零本会话的统计与历史波形。
  ///
  /// 请求数 / DNS 查询数按需求「每次启动代理时清零」；峰值与波形一起
  /// 复位，避免上一会话的曲线和峰值混进新会话。
  void _beginSessionTelemetry() {
    _outboundIpInfo = null;
    _outboundIpError = null;
    _telemetry.beginSession();
  }

  /// 断开连接：清掉只对运行中内核有意义的状态与峰值。
  void _endSessionTelemetry() {
    _outboundIpInfo = null;
    _outboundIpError = null;
    _telemetry.endSession();
  }

  /// 采样应用自身内存。
  ///
  /// 桌面端进程内 FFI 核心与 GUI 共用同一个进程：`currentRss` 包含 Go 堆，
  /// 因此减去 Clash API 报告的内核内存，得到更接近「应用本体」的数值。
  /// 外部进程 / TUN 助手 / 移动端核心不在本进程，直接使用 RSS。
  void _sampleAppMemory() {
    if (debugAppMemoryBytesOverride != null) return;
    int rss;
    try {
      rss = ProcessInfo.currentRss;
    } catch (_) {
      return;
    }
    if (rss <= 0) return;
    final embeddedCore =
        !AppSettings.isMobileHost &&
        !_tunHelperActive &&
        _activeEngine is FfiSingBoxEngine;
    final coreBytes = coreMemoryBytes;
    final value = (embeddedCore && coreBytes > 0 && rss - coreBytes > 0)
        ? rss - coreBytes
        : rss;
    _telemetry.setAppMemoryBytes(value);
  }

  @visibleForTesting
  void ingestTelemetryLog(String message) => _telemetry.ingestLog(message);

  /// 经当前主出站节点探测出口 IP。
  ///
  /// 未连接时给出友好提示而不是发起必然失败的请求；成功后记录探测时的
  /// 出站 tag，节点切换后 [isOutboundIpStale] 会提示重新检测。
  Future<void> detectOutboundIp() async {
    if (_isDetectingOutboundIp) return;
    if (!isConnected) {
      _outboundIpError = '请先启动代理后再检测出站节点 IP';
      notifyListeners();
      return;
    }

    _isDetectingOutboundIp = true;
    _outboundIpError = null;
    notifyListeners();

    final tag = currentPrimaryOutboundTag;
    final detector =
        _outboundIpDetector ??
        OutboundIpDetector(mixedPort: _settings.mixedPort);
    try {
      final info = await detector.detect(outboundTag: tag);
      _outboundIpInfo = info;
      _outboundIpError = null;
      _pushAppLog('info', '出站 IP 检测完成：${info.ip}（${info.locationLabel}）');
    } catch (e) {
      _outboundIpError = '$e'.replaceFirst('Exception: ', '');
      _pushAppLog('warn', '出站 IP 检测失败: $_outboundIpError');
    } finally {
      _isDetectingOutboundIp = false;
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------
  // DNS 查询（DNS 查询页）
  // ---------------------------------------------------------------------------

  bool _isQueryingDns = false;
  bool get isQueryingDns => _isQueryingDns;

  DnsQueryResult? _dnsQueryResult;
  DnsQueryResult? get dnsQueryResult => _dnsQueryResult;

  String? _dnsQueryError;
  String? get dnsQueryError => _dnsQueryError;

  String _dnsQueryLastDomain = '';
  String get dnsQueryLastDomain => _dnsQueryLastDomain;

  String _dnsQueryLastType = 'A';
  String get dnsQueryLastType => _dnsQueryLastType;

  /// 通过 Clash API `/dns/query` 对当前内核发起一次 DNS 查询。
  Future<void> runDnsQuery({required String name, required String type}) async {
    final domain = name.trim();
    _dnsQueryLastDomain = domain;
    _dnsQueryLastType = type;
    if (domain.isEmpty) {
      _dnsQueryError = '请输入要查询的域名';
      _dnsQueryResult = null;
      notifyListeners();
      return;
    }
    final api = _clashApi;
    if (!isConnected || api == null) {
      _dnsQueryError = '请先启动代理后再查询 DNS';
      _dnsQueryResult = null;
      notifyListeners();
      return;
    }
    _isQueryingDns = true;
    _dnsQueryError = null;
    notifyListeners();
    try {
      _dnsQueryResult = await api.queryDns(name: domain, type: type);
      _dnsQueryError = null;
    } catch (e) {
      _dnsQueryResult = null;
      _dnsQueryError = '$e'.replaceFirst('Exception: ', '');
      _pushAppLog('warn', 'DNS 查询失败: $_dnsQueryError');
    } finally {
      _isQueryingDns = false;
      notifyListeners();
    }
  }

  void clearDnsQuery() {
    _dnsQueryResult = null;
    _dnsQueryError = null;
    _dnsQueryLastDomain = '';
    notifyListeners();
  }

  /// 切换内核日志级别：写回设置、立即按新级别过滤日志，并热重载内核。
  Future<void> setLogLevel(String level) async {
    final normalized = normalizeLogLevel(level);
    if (_settings.logLevel == normalized) return;
    await updateSettings(
      _settings.copyWith(logLevel: normalized),
      reloadCore: true,
    );
  }

  /// 测试钩子：直接设置连接状态，便于 Widget 测试渲染已连接的控制台。
  @visibleForTesting
  void debugSetLifecycleState(TunnelLifecycleState state) {
    _lifecycleState = state;
    notifyListeners();
  }

  /// 测试钩子：直接注入一次 IP 检测结果 / 错误。
  @visibleForTesting
  void debugSetOutboundIpInfo(OutboundIpInfo? info, {String? error}) {
    _outboundIpInfo = info;
    _outboundIpError = error;
    notifyListeners();
  }

  Future<void> initialize() async {
    if (_initialized) return;
    final bundle = await _storage.loadAppSettingsBundle();
    _preferences = bundle.preferences;
    _runtimeSettings = bundle.runtime;
    _subscriptions = await _storage.loadSubscriptions();
    _subscriptionsVersion++;
    final loadedConfigs = await _storage.loadKernelConfigs();
    _kernelConfigs = loadedConfigs.configs;
    _kernelConfigsVersion++;
    _activeKernelConfigId = loadedConfigs.activeConfigId;
    _syncProjectedSettings();
    _coreLogs.setMinLevel(_runtimeSettings.logLevel);

    // 控制面凭据每次启动轮换：旧版本写死的常量所有安装共享，等同于没有
    // 凭据。轮换后立刻落盘，保证下次启动与内核配置用的是同一份。
    await _rotateClashApiSecretIfNeeded();

    // 上次崩溃或被强杀时不会走 stopTunnel，系统代理会一直指向已消失的
    // 入站。这里在启动最早阶段兜底恢复。
    await _recoverDanglingSystemProxy();

    await refreshRuleSetStatuses();

    // Seed stored node latencies into lookup map
    for (final sub in _subscriptions) {
      for (final node in sub.nodes) {
        if (node.latencyMs != null && node.latencyMs! > 0) {
          _nodeLatency.seedDelay(node.tag, node.latencyMs!);
        }
      }
    }

    // 先确定托管核心目录，再解析引擎，保证进程引擎能看到已下载的核心。
    await resolveManagedCoreDir();
    _coreDownloader.repo = _settings.coreRepo.trim().isEmpty
        ? CoreDownloadService.defaultRepo
        : _settings.coreRepo.trim();

    _syncEnginePaths();
    final engine = await _resolveEngine();
    final version = await engine.getCoreVersion();
    _engineStatus = EngineRuntimeStatus(
      running: false,
      driverName: engine.driverLabel,
      coreVersion: version,
    );

    _pushAppLog(
      'info',
      'Meridian 控制台已就绪 · 驱动: ${engine.driverLabel}'
          '${version.isNotEmpty ? " (sing-box $version)" : ""}',
    );

    _syncSubstoreSettings();
    // Sub-Store 默认懒加载：应用启动不拉起服务，只有用户显式开启「应用启动
    // 时自动启动」才在初始化末尾异步启动；其余情况由 SubStoreScreen 的
    // 「启动服务」按钮按需拉起，避免常驻 Node 进程占用端口与内存。
    if (_settings.substoreAutoStart &&
        (!AppSettings.isMobileHost || Platform.isAndroid)) {
      unawaited(_startSubstoreFromAutoStart());
    }

    _initialized = true;
    _sampleAppMemory();
    notifyListeners();

    // 启动后的静默订阅刷新：不阻塞 UI 首帧，也不弹错误横幅。
    unawaited(refreshDueSubscriptionsSilently());
  }

  /// 凭据为空或仍是旧常量时生成新值并落盘。
  ///
  /// 只在启动时调用一次：运行中轮换会让已建立的内核配置与 App 侧不一致，
  /// 必须配一次热重载，所以不做成定时行为。
  Future<void> _rotateClashApiSecretIfNeeded() async {
    if (!ClashApiSecret.needsRotation(_runtimeSettings.clashApiSecret)) return;
    _runtimeSettings = _runtimeSettings.copyWith(
      clashApiSecret: ClashApiSecret.generate(),
    );
    await _persistAppSettingsBundle();
    _pushAppLog('info', '已生成新的 Clash API 控制面凭据');
  }

  /// 接管系统代理：先捕获原值并落盘，确认落盘成功后才动系统设置。
  ///
  /// 顺序不能反。落盘是崩溃后恢复的唯一依据——先改系统再落盘的话，一旦在
  /// 两者之间崩溃，用户原本的代理设置就永久丢失，且系统会一直指向一个
  /// 已经不存在的 Merdian 入站。落盘失败时直接拒绝接管并提示，不留半接管
  /// 状态。
  Future<bool> _takeOverSystemProxy(int port) async {
    if (!_systemProxy.isSupportedOnCurrentPlatform) return false;

    final snapshot = await _systemProxy.captureSnapshot(ownedPort: port);
    await _storage.saveSystemProxyJournal(
      SystemProxyJournal(dirty: true, snapshot: snapshot),
    );
    final writeError = _storage.lastWriteError;
    if (writeError != null) {
      _errorBanner =
          '无法记录系统代理原始设置（$writeError），'
          '为避免崩溃后无法恢复，本次不接管系统代理';
      _pushAppLog('error', _errorBanner!);
      return false;
    }

    await _systemProxy.enable(port: port);
    _pushAppLog('info', '已接管系统代理 -> 127.0.0.1:$port');
    return true;
  }

  /// 恢复系统代理为接管前的原样，并清掉落盘标记。
  Future<void> _restoreSystemProxy() async {
    if (!_systemProxy.isSupportedOnCurrentPlatform) return;
    final journal = await _storage.loadSystemProxyJournal();
    if (!journal.dirty) return;
    await _systemProxy.restoreSnapshot(journal.snapshot);
    await _storage.saveSystemProxyJournal(
      const SystemProxyJournal(dirty: false),
    );
    _pushAppLog('info', '系统代理已恢复为接管前的设置');
  }

  /// 启动时检查上次是否遗留了未恢复的系统代理接管。
  ///
  /// App 崩溃或被强杀时不会走 stopTunnel，系统代理会一直指向已消失的入站，
  /// 整机断网。这里在启动时兜底：只有系统状态仍是我们设的样子时才恢复，
  /// 用户已经自己改过就尊重他的选择，只提示不覆盖。
  Future<void> _recoverDanglingSystemProxy() async {
    if (!_systemProxy.isSupportedOnCurrentPlatform) return;
    final journal = await _storage.loadSystemProxyJournal();
    if (!journal.dirty) return;

    final untouched = await _systemProxy.matchesSnapshot(journal.snapshot);
    if (!untouched) {
      _infoBanner =
          '检测到上次退出时系统代理未恢复，但系统设置已被手动修改，'
          '因此保留你的设置';
      _pushAppLog('warn', _infoBanner!);
      await _storage.saveSystemProxyJournal(
        const SystemProxyJournal(dirty: false),
      );
      return;
    }

    await _systemProxy.restoreSnapshot(journal.snapshot);
    await _storage.saveSystemProxyJournal(
      const SystemProxyJournal(dirty: false),
    );
    _infoBanner = '已自动恢复上次未还原的系统代理设置';
    _pushAppLog('info', _infoBanner!);
  }

  /// 启动控制面看门狗。每次绑定新的 [ClashApiClient] 后调用。
  ///
  /// 探测把「401/403」视为存活：控制面应答了说明内核没死，凭据问题由遥测
  /// 轮询单独提示；只有连不上（unreachable）才计为失败。
  void _startWatchdog() {
    _watchdog?.dispose();
    final api = _clashApi;
    if (api == null) return;
    _watchdog = CoreWatchdog(
      probe: () async =>
          (await api.pingStatus()) != ClashPingStatus.unreachable,
      onFailure: _onWatchdogFailure,
    )..start();
  }

  void _stopWatchdog() {
    _watchdog?.dispose();
    _watchdog = null;
  }

  /// 看门狗判定内核失联：停核并恢复系统代理，避免系统一直指向已消失的入站。
  Future<void> _onWatchdogFailure(String reason) async {
    _pushAppLog('error', reason);
    _errorBanner = reason;
    notifyListeners();
    if (!isConnected) return;
    // stopTunnel 的 finally 会恢复系统代理。它可能因状态忙提前返回，
    // 但看门狗已经自停，不会重复触发。
    await stopTunnel();
    _errorBanner = reason;
    notifyListeners();
  }

  /// 根据当前设置同步 Sub-Store 服务参数（端口/数据目录/自定义 Node）。
  void _syncSubstoreSettings() {
    _substore.port = _settings.substorePort;
    _substore.nodeBinary = _settings.substoreNodeBinary;
    if (_settings.substoreDataDir.trim().isNotEmpty) {
      _substore.dataDir = _settings.substoreDataDir.trim();
    } else {
      _storage.getBaseDir().then((base) {
        _substore.dataDir = '$base/substore';
      });
    }
  }

  /// 把「服务是否在跑」写回 [AppSettings.substoreEnabled]。
  ///
  /// 这个字段以前从来没有写入点，恒为 false，于是 [applySubstoreSettings]
  /// 里「原来在跑就重启」的分支永远不成立：改完端口服务停了就不再起来。
  /// 现在它是运行时状态，由启动 / 停止成功与否直接决定。
  Future<void> _setSubstoreEnabled(bool enabled) async {
    if (_preferences.substoreEnabled == enabled) return;
    _preferences = _preferences.copyWith(substoreEnabled: enabled);
    await _persistAppSettingsBundle();
  }

  /// 开机自动拉起：启动成功后再把运行标记写回设置。
  Future<void> _startSubstoreFromAutoStart() async {
    await _substore.start();
    await _setSubstoreEnabled(_substore.isRunning);
    notifyListeners();
  }

  /// 设置变更后重启/应用 Sub-Store 服务。
  Future<void> applySubstoreSettings() async {
    // 以真实运行状态为准，不看那个可能过期的设置字段。
    final wasRunning = _substore.isRunning;
    await _substore.stop();
    _syncSubstoreSettings();
    if (wasRunning) {
      await _substore.start();
    }
    await _setSubstoreEnabled(_substore.isRunning);
    notifyListeners();
  }

  /// 更新 Sub-Store 设置（Node 路径 / 端口 / 数据目录）并持久化、应用。
  ///
  /// 与本类通用的 [updateSettings] 不同，此方法只改动 Sub-Store 相关字段，
  /// 不会触发 sing-box 核心重新加载，仅重启 Sub-Store 服务。
  Future<void> updateSubstoreSettings({
    required String nodeBinary,
    required int port,
    required String dataDir,
    bool? autoStart,
  }) async {
    _preferences = _preferences.copyWith(
      substoreNodeBinary: nodeBinary.trim(),
      substorePort: port,
      substoreDataDir: dataDir.trim(),
      substoreAutoStart: autoStart,
    );
    await _persistAppSettingsBundle();
    await applySubstoreSettings();
    notifyListeners();
  }

  /// 更新移动端远端 / 局域网 Sub-Store 地址，不重启本地核心或 Node 进程。
  Future<void> updateSubstoreRemoteSettings({
    required String remoteUrl,
    required bool useOfficialUi,
  }) async {
    _preferences = _preferences.copyWith(
      substoreRemoteUrl: remoteUrl.trim(),
      substoreRemoteUseOfficialUi: useOfficialUi,
    );
    await _persistAppSettingsBundle();
    notifyListeners();
  }

  Future<void> startSubstore() async {
    _syncSubstoreSettings();
    await _substore.start();
    await _setSubstoreEnabled(_substore.isRunning);
    notifyListeners();
  }

  Future<void> stopSubstore() async {
    await _substore.stop();
    await _setSubstoreEnabled(false);
    notifyListeners();
  }

  Future<void> restartSubstore() async {
    _syncSubstoreSettings();
    await _substore.restart();
    await _setSubstoreEnabled(_substore.isRunning);
    notifyListeners();
  }

  void clearBanners() {
    _errorBanner = null;
    _infoBanner = null;
    notifyListeners();
  }

  /// 托管核心目录缓存（由「核心下载」页写入）。
  String _managedCoreDir = '';

  String get managedCoreDir => _managedCoreDir;

  CoreDownloadService get coreDownloader => _coreDownloader;
  late final CoreDownloadService _coreDownloader = CoreDownloadService();

  /// 解析托管核心目录并同步给进程引擎。
  ///
  /// 核心只从两处查找：用户显式指定的路径，或应用托管目录。
  /// 不再扫描 PATH / 常见安装位置——GUI 与核心常同名，
  /// 自动探测会误把其他实例当成核心拉起。
  Future<String> resolveManagedCoreDir() async {
    if (_managedCoreDir.isNotEmpty) return _managedCoreDir;
    final base = await _storage.getBaseDir();
    _managedCoreDir = '$base/${CoreDownloadService.managedSubdir}';
    await Directory(_managedCoreDir).create(recursive: true);
    _processEngine.managedDir = _managedCoreDir;
    return _managedCoreDir;
  }

  void _syncEnginePaths() {
    _mobileEngine.perAppProxyMode = _settings.perAppProxyMode;
    _mobileEngine.perAppProxyPackages = List.of(_settings.perAppProxyPackages);
    _ffiEngine.customLibraryPath = _settings.customLibraryPath;
    _processEngine.customBinaryPath = _settings.externalBinaryPath;
    if (_managedCoreDir.isNotEmpty) {
      _processEngine.managedDir = _managedCoreDir;
    }
  }

  Future<SingBoxEngine> _resolveEngine() async {
    _syncEnginePaths();
    if (_engineOverride != null) return _engineOverride;
    if (AppSettings.isMobileHost) {
      return _mobileEngine;
    }

    switch (_settings.enginePreference) {
      case EngineDriverPreference.embeddedFfi:
        return _ffiEngine;
      case EngineDriverPreference.externalProcess:
        return _processEngine;
      case EngineDriverPreference.mobileTunnel:
        return _mobileEngine;
      case EngineDriverPreference.auto:
        if (await _ffiEngine.isAvailable()) {
          return _ffiEngine;
        }
        if (await _processEngine.isAvailable()) {
          return _processEngine;
        }
        return _ffiEngine;
    }
  }

  Future<SingBoxEngine> _currentEngine() async {
    // 活跃引擎不会重新解析，重载前也必须同步分应用策略。
    _syncEnginePaths();
    return _activeEngine ?? _resolveEngine();
  }

  // ---------------------------------------------------------------------------
  // Compiled Config & Effective Proxy Groups / Nodes
  // ---------------------------------------------------------------------------

  SingBoxTargetVersion get _targetCompilerVersion =>
      SingBoxTargetVersion.parseOrBundled(_engineStatus.coreVersion);

  /// 唯一运行配置编译入口：订阅源 + 内核配置 + 本机运行参数 -> sing-box JSON。
  SingBoxCompileResult compileKernelConfig(
    KernelConfig config, {
    bool forRemoteExport = false,
    DeviceRuntimeSettings? runtimeOverride,
    AppPreferences? preferencesOverride,
  }) {
    final runtime = runtimeOverride ?? _runtimeSettings;
    final prefs = preferencesOverride ?? _preferences;
    return SingBoxCompilerRegistry.instance.compile(
      SingBoxCompileInput(
        config: config,
        subscriptions: _subscriptions,
        runtime: runtime,
        preferences: prefs,
        localRuleSetPaths: _localRuleSetPaths,
        skipUncachedRemoteRuleSets: !forRemoteExport,
        effectiveMixedPortOverride: forRemoteExport ? null : _effectiveMixedPort,
        effectiveClashApiPortOverride: forRemoteExport
            ? null
            : _effectiveClashApiPort,
        effectiveClashApiSecretOverride: forRemoteExport
            ? null
            : runtime.clashApiSecret,
        forRemoteExport: forRemoteExport,
      ),
      targetVersion: _targetCompilerVersion,
    );
  }

  String buildActiveConfigJson() {
    final config = activeKernelConfig;
    return config == null ? '{}' : compileKernelConfig(config).configJson;
  }

  void _ensureActiveNodesCache() {
    final config = activeKernelConfig;
    if (config == null) {
      if (!_hasActiveNodesCache || _cachedNodesConfigId != null) {
        _cachedActiveNodes = const [];
        _cachedActiveNodeByTag = const {};
        _cachedNodesConfigId = null;
        _cachedNodesConfigMode = null;
        _cachedNodesConfigUpdatedAt = null;
        _cachedNodesRawJson = null;
        _cachedNodesSubscriptionsVersion = _subscriptionsVersion;
        _hasActiveNodesCache = true;
      }
      return;
    }

    final rawJson = config.isRawPassthrough ? config.raw.rawJson : null;
    final rawMatches =
        identical(rawJson, _cachedNodesRawJson) ||
        rawJson == _cachedNodesRawJson;
    if (_hasActiveNodesCache &&
        _cachedNodesConfigId == config.id &&
        _cachedNodesConfigMode == config.mode &&
        _cachedNodesConfigUpdatedAt == config.updatedAt &&
        _cachedNodesSubscriptionsVersion == _subscriptionsVersion &&
        rawMatches) {
      return;
    }

    final List<ProxyNode> nodes;
    if (config.isRawPassthrough) {
      nodes = List<ProxyNode>.unmodifiable(
        ShareUriParser.parseNodesOnly(rawJson!),
      );
    } else {
      final sourceSpec = config.managed.nodeSource;
      final bound = sourceSpec.bindingMode == SubscriptionBindingMode.allEnabled
          ? _subscriptions.where((s) => s.enabled)
          : _subscriptions.where(
              (s) => sourceSpec.subscriptionIds.contains(s.id),
            );
      nodes = List<ProxyNode>.unmodifiable(<ProxyNode>[
        for (final sub in bound) ...sub.nodes,
      ]);
    }

    final byTag = <String, ProxyNode>{};
    for (final node in nodes) {
      byTag.putIfAbsent(node.tag, () => node);
    }

    _cachedActiveNodes = nodes;
    _cachedActiveNodeByTag = Map<String, ProxyNode>.unmodifiable(byTag);
    _cachedNodesConfigId = config.id;
    _cachedNodesConfigMode = config.mode;
    _cachedNodesConfigUpdatedAt = config.updatedAt;
    _cachedNodesRawJson = rawJson;
    _cachedNodesSubscriptionsVersion = _subscriptionsVersion;
    _hasActiveNodesCache = true;
  }

  /// 当前激活内核配置所绑定的全部代理节点。
  List<ProxyNode> get activeNodes {
    _ensureActiveNodesCache();
    return _cachedActiveNodes;
  }

  /// 当前激活节点按 tag 索引的只读映射（O(1) 查找）。
  Map<String, ProxyNode> get activeNodeByTag {
    _ensureActiveNodesCache();
    return _cachedActiveNodeByTag;
  }

  int? latencyForTag(String tag) {
    final direct = _nodeLatency.latencyForTag(tag);
    if (direct != null && direct > 0) return direct;
    final group = findDisplayGroupByTag(tag);
    if (group != null) {
      final effective = _effectiveLatencyForGroup(group);
      if (effective != null && effective > 0) return effective;
    }
    return direct;
  }

  bool isTestingTag(String tag) {
    if (_nodeLatency.isTestingTag(tag) || _nodeLatency.isTestingGroup(tag)) {
      return true;
    }
    final group = findDisplayGroupByTag(tag);
    if (group != null) {
      final leaf = resolveEffectiveLeafTag(group.name);
      if (leaf != tag && _nodeLatency.isTestingTag(leaf)) return true;
    }
    return false;
  }

  String _resolveEffectiveLeafWithMap(
    String tag,
    Map<String, ProxyGroup> map,
  ) {
    var current = tag.trim();
    if (current.isEmpty) return tag;
    final visited = <String>{};
    while (true) {
      if (!visited.add(current)) return current;
      final group = map[current];
      if (group == null) return current;
      var next = group.now.trim();
      if (next.isEmpty) {
        for (final member in group.all) {
          final candidate = member.trim();
          if (candidate.isNotEmpty) {
            next = candidate;
            break;
          }
        }
      }
      if (next.isEmpty) return current;
      current = next;
    }
  }

  /// 解析策略组/出站 tag 当前实际指向的叶子节点 tag（带环路保护）。
  ///
  /// 沿 `group.now`（为空时回退首个非空成员）递归向下直到命中非策略组节点。
  String resolveEffectiveLeafTag(
    String tag, {
    Map<String, ProxyGroup>? groupsByName,
  }) {
    if (groupsByName != null) {
      return _resolveEffectiveLeafWithMap(tag, groupsByName);
    }
    final trimmed = tag.trim();
    if (trimmed.isEmpty) return tag;
    _ensureDisplayGroupsCache();
    return _cachedEffectiveLeafByGroup[trimmed] ?? trimmed;
  }

  int? _effectiveLatencyForGroup(
    ProxyGroup group, {
    Map<String, ProxyGroup>? groupsByName,
  }) {
    final map = groupsByName ?? displayGroupByName;
    final leaf = resolveEffectiveLeafTag(
      group.name,
      groupsByName: groupsByName,
    );
    if (leaf != group.name) {
      final leafDelay = _nodeLatency.latencyForTag(leaf);
      if (leafDelay != null && leafDelay > 0) return leafDelay;
    }
    int? minPositive;
    for (final memberTag in resolveTestableTagsForGroup(
      group,
      groupsByName: map,
    )) {
      final delay = _nodeLatency.latencyForTag(memberTag);
      if (delay != null && delay > 0) {
        if (minPositive == null || delay < minPositive) {
          minPositive = delay;
        }
      }
    }
    return minPositive;
  }

  void _syncNestedGroupLatencies(
    ProxyGroup root, {
    Map<String, ProxyGroup>? groupsByName,
  }) {
    final map = groupsByName ?? displayGroupByName;
    final visited = <String>{};
    void sync(ProxyGroup group) {
      if (!visited.add(group.name)) return;
      for (final member in group.all) {
        final nested = map[member];
        if (nested != null) {
          sync(nested);
        }
      }
      final effective = _effectiveLatencyForGroup(group, groupsByName: map);
      if (effective != null && effective > 0) {
        _nodeLatency.setDelay(group.name, effective, notify: false);
      } else {
        _nodeLatency.clearDelay(group.name, notify: false);
      }
    }

    sync(root);
  }

  ProxyNode? findNodeByTag(String tag) {
    final found = activeNodeByTag[tag];
    if (found != null) return found;
    if (tag == 'direct') {
      return const ProxyNode(tag: 'direct', protocol: 'direct');
    }
    if (tag == 'auto') {
      return const ProxyNode(tag: 'auto', protocol: 'urltest');
    }
    return null;
  }

  void _ensureDisplayGroupsCache() {
    final connected = isConnected;
    final config = activeKernelConfig;
    final configId = config?.id;
    final configUpdatedAt = config?.updatedAt;
    final selection = config?.selectedOutboundsByGroup;
    final hit =
        _hasDisplayGroupsCache &&
        _cachedGroupsConnected == connected &&
        _cachedGroupsRuntimeVersion == _runtimeGroupsVersion &&
        _cachedGroupsConfigId == configId &&
        _cachedGroupsConfigUpdatedAt == configUpdatedAt &&
        _cachedGroupsSelectionVersion == _selectionVersion &&
        _cachedGroupsSubscriptionsVersion == _subscriptionsVersion &&
        _cachedGroupsStrategyOrderVersion == _strategyOrderVersion &&
        _cachedGroupsKernelConfigsVersion == _kernelConfigsVersion &&
        mapEquals(_cachedGroupsSelectionSnapshot, selection);
    if (hit) return;

    final resolved = _groupResolver.resolveForKernelConfig(
      runtimeGroups: connected ? _runtimeGroups : const [],
      config: config,
      activeNodes: activeNodes,
      compile: (cfg) => compileKernelConfig(cfg).configJson,
    );
    final ordered = List<ProxyGroup>.unmodifiable(
      applyStrategyGroupOrder(resolved, _preferences.strategyGroupOrder),
    );
    final byName = <String, ProxyGroup>{};
    for (final group in ordered) {
      byName.putIfAbsent(group.name, () => group);
    }
    final leafByGroup = <String, String>{};
    for (final group in ordered) {
      leafByGroup[group.name] = _resolveEffectiveLeafWithMap(
        group.name,
        byName,
      );
    }

    _cachedDisplayGroups = ordered;
    _cachedDisplayGroupByName = Map<String, ProxyGroup>.unmodifiable(byName);
    _cachedEffectiveLeafByGroup = Map<String, String>.unmodifiable(
      leafByGroup,
    );
    _cachedGroupsConnected = connected;
    _cachedGroupsRuntimeVersion = _runtimeGroupsVersion;
    _cachedGroupsConfigId = configId;
    _cachedGroupsConfigUpdatedAt = configUpdatedAt;
    _cachedGroupsSelectionSnapshot =
        selection == null ? null : Map<String, String>.of(selection);
    _cachedGroupsSelectionVersion = _selectionVersion;
    _cachedGroupsSubscriptionsVersion = _subscriptionsVersion;
    _cachedGroupsStrategyOrderVersion = _strategyOrderVersion;
    _cachedGroupsKernelConfigsVersion = _kernelConfigsVersion;
    _hasDisplayGroupsCache = true;
  }

  List<ProxyGroup> get displayGroups {
    _ensureDisplayGroupsCache();
    return _cachedDisplayGroups;
  }

  /// 当前可见策略组按名称索引的只读映射（O(1) 查找）。
  Map<String, ProxyGroup> get displayGroupByName {
    _ensureDisplayGroupsCache();
    return _cachedDisplayGroupByName;
  }

  /// 当前保存的策略组自定义显示顺序。
  List<String> get strategyGroupOrder => _preferences.strategyGroupOrder;

  /// 设置并持久化策略组自定义显示顺序（自动去重、去除空白项）。
  Future<void> setStrategyGroupOrder(List<String> order) async {
    final cleaned = <String>[];
    final seen = <String>{};
    for (final raw in order) {
      final tag = raw.trim();
      if (tag.isNotEmpty && seen.add(tag)) cleaned.add(tag);
    }
    if (listEquals(cleaned, _preferences.strategyGroupOrder)) return;
    _preferences = _preferences.copyWith(strategyGroupOrder: cleaned);
    _strategyOrderVersion++;
    notifyListeners();
    await _persistAppSettingsBundle();
  }

  /// 清除自定义策略组顺序，恢复默认顺序。
  Future<void> resetStrategyGroupOrder() async {
    if (_preferences.strategyGroupOrder.isEmpty) return;
    _preferences = _preferences.copyWith(
      strategyGroupOrder: const <String>[],
    );
    _strategyOrderVersion++;
    notifyListeners();
    await _persistAppSettingsBundle();
  }

  /// 按 tag 查找当前可见策略组；未找到时返回 null。
  ProxyGroup? findDisplayGroupByTag(String tag) {
    final wanted = tag.trim();
    if (wanted.isEmpty) return null;
    return displayGroupByName[wanted];
  }

  // ---------------------------------------------------------------------------
  // Custom strategy groups
  // ---------------------------------------------------------------------------

  List<CustomStrategyGroup> get customStrategyGroups =>
      List.unmodifiable(_settings.customStrategyGroups);

  bool isCustomStrategyGroup(String tag) =>
      findCustomStrategyGroupByTag(tag) != null;

  CustomStrategyGroup? findCustomStrategyGroupByTag(String tag) {
    final wanted = tag.trim();
    if (wanted.isEmpty) return null;
    for (final group in _settings.customStrategyGroups) {
      if (group.tag.trim() == wanted) return group;
    }
    return null;
  }

  StrategyGroupEditor get _groupEditor => StrategyGroupEditor(
    nodeTags: activeNodes.map((node) => node.tag),
    groupTags: _visibleGroupTags,
    customGroups: _settings.customStrategyGroups,
  );

  // urltest 只用节点，无需为查询候选成员合成整份配置。
  Iterable<String> get _visibleGroupTags sync* {
    for (final group in displayGroups) {
      yield group.name;
    }
  }

  List<String> availableMembersForStrategyGroup(
    StrategyGroupType type, {
    String? excludeTag,
  }) => _groupEditor.availableMembers(type, excludeTag: excludeTag);

  List<String> matchNodesByKeywords(List<String> keywords) =>
      matchNodeTags(activeNodes.map((node) => node.tag), keywords);

  List<String> validateCustomStrategyGroup(
    CustomStrategyGroup draft, {
    String? editingId,
  }) => _groupEditor.validate(draft, editingId: editingId);

  /// 保存自定义策略组；落盘前用真实合成结果跑一遍出站图校验。
  Future<({bool ok, String? error})> saveCustomStrategyGroup(
    CustomStrategyGroup group,
  ) async {
    final editor = _groupEditor;
    final errors = editor.validate(
      group,
      editingId: group.id.trim().isEmpty ? null : group.id,
    );
    if (errors.isNotEmpty) {
      return (ok: false, error: errors.join('；'));
    }

    final updated = _settings.copyWith(
      customStrategyGroups: editor.upsert(group),
    );

    final active = activeKernelConfig;
    if (active != null && active.isManaged) {
      final previewGroups = [
        for (final g in editor.upsert(group))
          ManagedStrategyGroup.fromLegacyStrategyGroup(g),
      ];
      final previewConfig = active.copyWith(
        managed: active.managed.copyWith(
          strategyGroups: active.managed.strategyGroups.copyWith(
            customGroups: previewGroups,
          ),
        ),
      );
      try {
        final compiled = compileKernelConfig(previewConfig);
        final issues = findOutboundGraphIssues(compiled.configMap);
        if (issues.isNotEmpty) {
          return (
            ok: false,
            error: '策略组会让配置出现悬空引用：${issues.take(3).join('；')}',
          );
        }
      } catch (error) {
        return (ok: false, error: '策略组配置合成失败：$error');
      }
    }

    await updateSettings(updated, reloadCore: true);
    final trimmedTag = group.tag.trim();
    if (trimmedTag.isNotEmpty) {
      final trimmedIcon = group.icon.trim();
      final nextIcons = Map<String, String>.from(
        _preferences.strategyGroupIcons,
      );
      if (trimmedIcon.isEmpty) {
        nextIcons.remove(trimmedTag);
      } else {
        nextIcons[trimmedTag] = trimmedIcon;
      }
      _preferences = _preferences.copyWith(strategyGroupIcons: nextIcons);
      await _persistAppSettingsBundle();
      notifyListeners();
    }
    return (ok: true, error: null);
  }

  /// 返回指定策略组的自定义图标键（优先用户偏好映射，其次自定义策略组内嵌图标）。
  String? strategyGroupIconKey(String groupName) {
    final key = groupName.trim();
    if (key.isEmpty) return null;
    final fromPrefs = _preferences.strategyGroupIcons[key]?.trim();
    if (fromPrefs != null && fromPrefs.isNotEmpty) return fromPrefs;
    final custom = findCustomStrategyGroupByTag(key);
    final fromCustom = custom?.icon.trim();
    if (fromCustom != null && fromCustom.isNotEmpty) return fromCustom;
    return null;
  }

  /// 为任意策略组（含内置/原生组及自定义组）设置或重置图标。
  Future<void> setStrategyGroupIcon(String groupName, String iconKey) async {
    final tag = groupName.trim();
    if (tag.isEmpty) return;
    final trimmedIcon = iconKey.trim();
    final nextIcons = Map<String, String>.from(_preferences.strategyGroupIcons);
    if (trimmedIcon.isEmpty) {
      nextIcons.remove(tag);
    } else {
      nextIcons[tag] = trimmedIcon;
    }
    _preferences = _preferences.copyWith(strategyGroupIcons: nextIcons);
    await _persistAppSettingsBundle();

    final custom = findCustomStrategyGroupByTag(tag);
    final active = activeKernelConfig;
    if (custom != null && active != null && active.isManaged) {
      final nextGroups = [
        for (final g in active.managed.strategyGroups.customGroups)
          g.id == custom.id ? g.copyWith(icon: trimmedIcon) : g,
      ];
      await _replaceKernelConfig(
        active.copyWith(
          updatedAt: DateTime.now(),
          managed: active.managed.copyWith(
            strategyGroups: active.managed.strategyGroups.copyWith(
              customGroups: nextGroups,
            ),
          ),
        ),
        silent: true,
      );
    }
    notifyListeners();
  }

  /// 删除自定义策略组，并把引用它的规则 / 最终出口复位到当前代理出口。
  Future<({bool ok, String? error})> deleteCustomStrategyGroup(
    String id,
  ) async {
    final index = _settings.customStrategyGroups.indexWhere(
      (group) => group.id == id,
    );
    if (index < 0) {
      return (ok: false, error: '策略组不存在或已被删除');
    }
    final removed = _settings.customStrategyGroups[index];
    final tag = removed.tag.trim();
    final updated = removeStrategyGroup(_settings, removed);

    final active = activeKernelConfig;
    if (active != null && active.selectedOutboundsByGroup.containsKey(tag)) {
      final selections = Map<String, String>.from(
        active.selectedOutboundsByGroup,
      )..remove(tag);
      await _replaceKernelConfig(
        active.copyWith(selectedOutboundsByGroup: selections),
        silent: true,
      );
    }

    await updateSettings(updated, reloadCore: true);
    return (ok: true, error: null);
  }

  String get currentPrimaryOutboundTag {
    final groups = displayGroups;
    // 分组模板的主出站组是 connect（不再是 proxy），普通配置仍是 proxy。
    for (final name in const ['connect', 'proxy', 'final']) {
      for (final g in groups) {
        if (g.name == name) return g.now;
      }
    }
    if (groups.isNotEmpty) return groups.first.now;
    return activeProfile?.selectedOutboundTag.isNotEmpty == true
        ? activeProfile!.selectedOutboundTag
        : 'direct';
  }

  ProxyNode? get currentPrimaryNode => findNodeByTag(currentPrimaryOutboundTag);

  // ---------------------------------------------------------------------------
  // Tunnel Start / Stop / Reload Lifecycle
  // ---------------------------------------------------------------------------

  Future<void> toggleTunnel() async {
    if (_lifecycleState.isBusy) return;
    if (isConnected) {
      await stopTunnel();
    } else {
      await startTunnel();
    }
  }

  Future<void> startTunnel() async {
    if (_lifecycleState.isBusy) return;
    final config = activeKernelConfig;
    if (config == null) {
      _errorBanner = '请先添加或选择一个内核配置';
      notifyListeners();
      return;
    }

    _errorBanner = null;
    _infoBanner = null;
    _beginSessionTelemetry();
    _lifecycleState = TunnelLifecycleState.starting;
    notifyListeners();

    // 提前声明：catch 里要知道本次是否走了 Windows 提权助手，才能兜底停掉
    // 可能已经拉起、但等待 .ready 超时的提权进程。
    var useWindowsHelper = false;
    try {
      // 端口必须在合成配置之前定下来：listen_port 与 external_controller 都
      // 写进配置，内核启动时就绑定了。
      await _resolvePortFallback();

      final engine = await _resolveEngine();
      _activeEngine = engine;
      _tunHelperActive = false;
      final workDir = await _storage.getRuntimeWorkDir();
      final rulesetsDir = await _storage.getRuleSetsDir();
      _localRuleSetPaths = _ruleSetService.scanLocalRuleSetPaths(rulesetsDir);
      final configJson = compileKernelConfig(config).configJson;

      useWindowsHelper = _needsWindowsTunHelper;
      final useMacosHelper = Platform.isMacOS && _runtimeSettings.tunEnabled;
      if (useWindowsHelper || useMacosHelper) {
        await _startTunHelper(workDir, configJson);
        _pushAppLog('info', '管理员授权成功，TUN 虚拟网卡已挂载');
      } else {
        _pushAppLog('info', '正在通过 ${engine.driverLabel} 启动隧道...');
        await engine.start(configJson, workDir: workDir);

        // Drain initial startup logs
        await _pullEngineLogs(engine);
        _engineStatus = await engine.getStatus();
      }

      // Connect Clash API control plane
      final api = _openControlPlane();

      bool ready = false;
      ClashPingStatus lastStatus = ClashPingStatus.unreachable;
      for (var attempt = 0; attempt < 15; attempt++) {
        lastStatus = await api.pingStatus();
        if (lastStatus == ClashPingStatus.ok) {
          ready = true;
          break;
        }
        // 凭据不对时重试没有意义：地址已经通了，再等也只是同样的 401。
        if (lastStatus == ClashPingStatus.unauthorized) break;
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }

      if (ready) {
        await _syncControlPlane(api, fallback: config);
      } else if (lastStatus == ClashPingStatus.unauthorized) {
        // 内核起来了但拒绝我们的凭据：多半是配置里的 secret 被外部改写，
        // 或连到了另一个占用同端口的实例。继续当成功会让界面显示「已连接」
        // 而控制面完全不可用。
        throw Exception(
          'Clash API 鉴权失败：控制面在 ${effectiveSettings.clashApiAddress} '
          '拒绝了本机凭据。'
          '请确认没有其他 sing-box 实例占用该端口，或在「核心设置」里重新生成控制面凭据。',
        );
      }

      if (_settings.systemProxyEnabled &&
          _systemProxy.isSupportedOnCurrentPlatform) {
        try {
          await _takeOverSystemProxy(effectiveMixedPort);
        } catch (proxyErr) {
          _pushAppLog('warn', '系统代理设置未生效: $proxyErr');
        }
      }

      _lifecycleState = TunnelLifecycleState.connected;
      _lastGoodConfigJson = configJson;
      _startTelemetryPolling(
        useMacosHelper || useWindowsHelper ? null : engine,
      );
      _pushAppLog(
        'info',
        '隧道已就绪 · Mixed 入站 :$effectiveMixedPort · 控制面 ${effectiveSettings.clashApiAddress}',
      );
      if (hasPortFallback) {
        // 回退是本次运行的事实，不写回 settings.json：用户设置的端口是他
        // 想要的那个，占用进程消失后应当能回到原端口。
        _infoBanner = portFallbackNotice;
      }
      notifyListeners();
    } catch (e) {
      if (useWindowsHelper) {
        // start() 可能已经拉起助手、但在等待 .ready 时超时；此时
        // _tunHelperActive 还没置位，必须兜底停止，否则提权进程会一直
        // 占着网卡与控制端口。
        try {
          await _windowsTunHelper.stop(await _storage.getRuntimeWorkDir());
        } catch (_) {}
        _tunHelperActive = false;
      } else if (_tunHelperActive) {
        try {
          await _macosTunHelper.stop(await _storage.getRuntimeWorkDir());
        } catch (_) {}
        _tunHelperActive = false;
      }
      _lifecycleState = TunnelLifecycleState.error;
      _errorBanner = '$e'.replaceFirst('Exception: ', '');
      // 启动失败时端口覆盖已无意义：下次启动会重新探测。
      _clearPortFallback();
      _pushAppLog('error', '启动失败: $_errorBanner');
      notifyListeners();
    }
  }

  Future<void> stopTunnel() async {
    if (_lifecycleState.isBusy) return;
    _lifecycleState = TunnelLifecycleState.stopping;
    notifyListeners();

    _stopTelemetryPolling();
    _stopWatchdog();

    try {
      await _clashApi?.closeStreams();
      _clashApi = null;

      if (_systemProxy.isSupportedOnCurrentPlatform) {
        try {
          await _systemProxy.disable();
        } catch (_) {}
      }

      if (_tunHelperActive) {
        final helperWorkDir = await _storage.getRuntimeWorkDir();
        try {
          await _stopTunHelper(helperWorkDir);
        } catch (e) {
          _pushAppLog('warn', '停止 TUN 助手时出现提示: $e');
        }
        _tunHelperActive = false;
      }
      final engine = await _currentEngine();
      await engine.stop();
      await _pullEngineLogs(engine);
      _engineStatus = await engine.getStatus();
      _activeEngine = null;
    } catch (e) {
      _pushAppLog('warn', '停止核心时出现提示: $e');
    } finally {
      // 恢复系统代理必须放在 finally：即使停核抛异常，系统代理也不能继续
      // 指向一个已经消失的入站。
      try {
        await _restoreSystemProxy();
      } catch (e) {
        _pushAppLog('warn', '恢复系统代理失败: $e');
      }
      _endSessionTelemetry();
      _runtimeGroups = const [];
      _runtimeGroupsVersion++;
      _clearPortFallback();
      _lifecycleState = TunnelLifecycleState.disconnected;
      _pushAppLog('info', '隧道已断开，系统网络状态已恢复');
      notifyListeners();
    }
  }

  /// 统一的退出清理：停隧道（含系统代理恢复）并停止 Sub-Store。
  ///
  /// 窗口关闭回调与 POSIX 信号（SIGTERM/SIGINT）都走这里，保证无论进程
  /// 以哪种方式退出，系统代理与内核都不会被留在后台。
  Future<void> shutdown() async {
    if (isConnected || _tunHelperActive) {
      await stopTunnel();
    } else {
      // 即使未处于 connected（例如启动失败后的半状态），也尝试恢复系统
      // 代理，避免上一次接管残留。
      try {
        await _restoreSystemProxy();
      } catch (_) {}
    }
    if (_substore.isRunning) {
      await stopSubstore();
    }
  }

  Future<void> reloadTunnelIfRunning() async {
    if (!isConnected) return;
    final config = activeKernelConfig;
    if (config == null) return;

    final engine = await _currentEngine();
    final workDir = await _storage.getRuntimeWorkDir();
    final configJson = compileKernelConfig(config).configJson;

    try {
      await _applyRunningConfig(
        engine: engine,
        config: config,
        workDir: workDir,
        configJson: configJson,
      );
      _lastGoodConfigJson = configJson;
      _errorBanner = null;
      _pushAppLog('info', '核心配置已热重载生效');
      notifyListeners();
    } catch (e) {
      final reason = '$e'.replaceFirst('Exception: ', '');
      final lastGood = _lastGoodConfigJson;
      if (lastGood != null && lastGood != configJson) {
        // 内核在 reload 前已经停掉旧实例；用上次成功配置重新拉起，
        // 避免「界面显示已连接、实际内核已经不在了」。
        try {
          await _applyRunningConfig(
            engine: engine,
            config: config,
            workDir: workDir,
            configJson: lastGood,
          );
          _lifecycleState = TunnelLifecycleState.connected;
          _errorBanner = '热重载失败，已回滚到上一次可用配置：$reason';
          _pushAppLog('warn', _errorBanner!);
          notifyListeners();
          return;
        } catch (rollbackError) {
          _pushAppLog(
            'error',
            '热重载失败且回滚失败: '
            '${'$rollbackError'.replaceFirst('Exception: ', '')}',
          );
        }
      }

      // 回滚也失败：只有内核确实停止时才离开 connected，不能留下假连接态。
      var running = false;
      try {
        running = (await engine.getStatus()).running;
      } catch (_) {
        running = false;
      }
      if (!running) {
        _stopTelemetryPolling();
        _stopWatchdog();
        _lifecycleState = TunnelLifecycleState.error;
        try {
          await _restoreSystemProxy();
        } catch (_) {}
      }
      _errorBanner = '热重载失败: $reason';
      _pushAppLog('error', _errorBanner!);
      notifyListeners();
    }
  }

  /// 把一份配置应用到当前运行中的引擎（含 TUN 助手分支与控制面重连）。
  ///
  /// 热重载与失败回滚共用同一段逻辑，避免回滚路径漏掉 TUN 助手或 Clash
  /// API 重连。
  Future<void> _applyRunningConfig({
    required SingBoxEngine engine,
    required KernelConfig config,
    required String workDir,
    required String configJson,
  }) async {
    await _clashApi?.closeStreams();
    _stopTelemetryPolling();
    _stopWatchdog();

    if (_tunHelperActive && Platform.isWindows) {
      // Windows 提权助手通过 .reload 哨兵热重载，整个过程零 UAC 弹窗。
      try {
        await _windowsTunHelper.reload(
          workDir: workDir,
          configJson: configJson,
        );
      } catch (e) {
        // 助手已退出（例如被任务管理器结束）：只能重新拉起，这会再弹一次 UAC。
        _pushAppLog('warn', 'TUN 提权助手热重载失败，正在重新授权启动: $e');
        try {
          await _windowsTunHelper.stop(workDir);
        } catch (_) {}
        _tunHelperActive = false;
        await _windowsTunHelper.start(
          workDir: workDir,
          configJson: configJson,
        );
      }
      _markTunHelperActive();
      _startTelemetryPolling(null);
    } else if (_tunHelperActive) {
      // macOS setuid 助手支持通过 .reload 哨兵原地热重载：正常改规则不会
      // 重新安装助手，也不会再弹管理员授权。
      try {
        await _macosTunHelper.reload(
          workDir: workDir,
          configJson: configJson,
        );
      } catch (e) {
        if (await _macosTunHelper.isRunning(workDir)) rethrow;
        _pushAppLog('warn', 'TUN 助手已退出，正在尝试无授权重启: $e');
        final baseDir = await _storage.getBaseDir();
        if (await _macosTunHelper.isInstalledHelperValid(baseDir)) {
          // 已装助手仍然有效（摘要一致、权限正确）：直接拉起，不弹授权。
          _macosTunHelper.installedHelper =
              _macosTunHelper.installedHelperPath(baseDir);
        } else {
          // 只有缺失、损坏或升级时才重新安装并请求一次授权。
          await _ensureTunHelperInstalled();
        }
        await _macosTunHelper.start(workDir: workDir, configJson: configJson);
      }
      _markTunHelperActive();
      _startTelemetryPolling(null);
    } else {
      await engine.reload(configJson, workDir: workDir);
      await _pullEngineLogs(engine);
      _engineStatus = await engine.getStatus();
      _startTelemetryPolling(engine);
    }

    // 控制面重连是尽力而为：内核已经成功应用了配置，Clash API 偶发不可用
    // 不应触发「配置回滚」（看门狗会单独探测并兜底停核）。
    try {
      final api = _openControlPlane();
      await _waitForControlPlane(api);
      await _syncControlPlane(api, fallback: config);
    } catch (e) {
      _pushAppLog('warn', '配置已生效，但控制面重连失败: $e');
    }
  }

  ClashApiClient _openControlPlane() {
    final api = ClashApiClient(
      address: effectiveSettings.clashApiAddress,
      secret: _settings.clashApiSecret,
    );
    _clashApi = api;
    return api;
  }

  // 热重载与切换 TUN 允许短暂离线。首次启动另外处理 401/403。
  Future<bool> _waitForControlPlane(
    ClashApiClient api, {
    int attempts = 12,
    Duration interval = const Duration(milliseconds: 120),
  }) async {
    for (var attempt = 0; attempt < attempts; attempt++) {
      if (await api.ping()) return true;
      await Future<void>.delayed(interval);
    }
    return false;
  }

  Future<void> _syncControlPlane(
    ClashApiClient api, {
    KernelConfig? fallback,
  }) async {
    await api.setRoutingMode(_runtimeSettings.routingMode);
    await _refreshProxiesFromApi();
    final config = activeKernelConfig ?? fallback;
    if (config != null) {
      await _restorePersistedSelectionsToRuntime(api, config);
    }
    await _bindRealtimeStreams(api);
  }

  Future<void> _bindRealtimeStreams(ClashApiClient api) async {
    await api.startTrafficStream(
      onTraffic: (upBps, downBps) {
        final notify = _windowVisible && !_windowMinimized;
        _telemetry.recordTrafficSample(upBps, downBps, notify: notify);
      },
    );
    await api.startLogStream(
      level: _settings.logLevel,
      onLog: (level, payload) {
        _pushAppLog(level, payload, source: 'clash-ws');
      },
    );
  }

  bool _isHotTelemetryTab(String tabName) =>
      tabName == 'connections' || tabName == 'dashboard';

  /// 通知窗口可见性变化：隐藏或最小化时暂停 `/connections` 轮询与流量 WS 通知
  /// （看门狗继续保活）；恢复后立即补拉一次并恢复正常频率。
  void setWindowVisibility({required bool visible, bool minimized = false}) {
    final wasHidden = !_windowVisible || _windowMinimized;
    if (_windowVisible == visible && _windowMinimized == minimized) return;
    _windowVisible = visible;
    _windowMinimized = minimized;
    final isNowVisible = visible && !minimized;
    if (wasHidden && isNowVisible && isConnected) {
      _telemetryTickCount = 0;
      unawaited(
        _pollTelemetryOnce(_pollingEngine, generation: _telemetryGeneration),
      );
    }
  }

  /// 通知当前激活的页签名称：在非 `connections`/`dashboard` 页签下将
  /// `/connections` 轮询降频为每 3 拍一次（约 3.6s）；切回热点页签立即拉取。
  void setActiveTabName(String tabName) {
    final next = tabName.trim().toLowerCase();
    if (_activeTabName == next) return;
    final wasHot = _isHotTelemetryTab(_activeTabName);
    _activeTabName = next;
    final isHot = _isHotTelemetryTab(next);
    if (!wasHot && isHot && isConnected && _windowVisible && !_windowMinimized) {
      _telemetryTickCount = 0;
      unawaited(
        _pollTelemetryOnce(_pollingEngine, generation: _telemetryGeneration),
      );
    }
  }

  /// 遥测轮询代号。每次启动/停止自增；回调闭包持有启动时的代号，代号不
  /// 匹配说明这一轮已经被停止或被新的轮询取代，必须直接丢弃。
  int _telemetryGeneration = 0;

  void _stopTelemetryPolling() {
    _telemetryGeneration++;
    _telemetryTimer?.cancel();
    _telemetryTimer = null;
    _pollingEngine = null;
    _telemetryTickCount = 0;
  }

  Future<void> _pollTelemetryOnce(
    SingBoxEngine? engine, {
    required int generation,
  }) async {
    bool isCurrent() => generation == _telemetryGeneration && isConnected;
    if (!isCurrent()) return;
    // 单次轮询可能超过 1.2s（内核繁忙 / 连接数多）。没有守卫时回调会重叠，
    // 后完成的旧请求会覆盖新结果，连接速度差分也会算错。
    if (_telemetryPollInFlight) return;
    _telemetryPollInFlight = true;
    try {
      if (engine != null && !_tunHelperActive) {
        await _pullEngineLogs(engine, generation: generation);
        if (!isCurrent()) return;
        final status = await engine.getStatus();
        if (!isCurrent()) return;
        _engineStatus = status;
      }

      final api = _clashApi;
      if (api != null) {
        final ConnectionsSnapshot connSnap;
        try {
          connSnap = await api.fetchConnections();
        } on ClashUnauthorizedException {
          if (!isCurrent()) return;
          // 凭据不再匹配：继续轮询只会每 1.2 秒拿一次 401。停掉轮询并把
          // 原因挂到告警条，让用户去重新生成凭据。
          _stopTelemetryPolling();
          _stopWatchdog();
          _errorBanner =
              'Clash API 鉴权失败，已停止遥测轮询；'
              '请在「核心设置」里重新生成控制面凭据后重连';
          _pushAppLog('error', _errorBanner!);
          notifyListeners();
          return;
        } catch (_) {
          // 控制面暂时不可达（内核刚重启、端口被占用或看门狗即将介入）：
          // 本轮跳过即可。未捕获异常会打断测试与后续轮询，不能外抛。
          return;
        }
        // 停止或重载后的旧响应不能改写新会话的计数、速率基线和 DNS 记录。
        if (!isCurrent()) return;
        _sampleAppMemory();
        _telemetry.applyPollingSnapshot(
          connections: connSnap.connections,
          sessionUploadBytes: connSnap.uploadTotalBytes,
          sessionDownloadBytes: connSnap.downloadTotalBytes,
          coreMemoryBytes: connSnap.memoryBytes > 0
              ? connSnap.memoryBytes
              : _engineStatus.memoryBytes,
          appMemoryBytes: _telemetry.appMemoryBytes,
        );
      }
    } finally {
      _telemetryPollInFlight = false;
    }
  }

  void _startTelemetryPolling(SingBoxEngine? engine) {
    // 重入守卫：已有活动轮询时直接返回。重复进入会并列两个定时器，两份
    // 连接差分互相覆盖，实时速率会抖动，看门狗也会被反复重建。
    if (_telemetryTimer != null) return;
    final generation = ++_telemetryGeneration;
    _pollingEngine = engine;
    _telemetryTickCount = 0;
    _startWatchdog();
    _telemetryTimer = Timer.periodic(const Duration(milliseconds: 1200), (
      _,
    ) async {
      if (generation != _telemetryGeneration || !isConnected) return;
      if (!_windowVisible || _windowMinimized) return;
      if (!_isHotTelemetryTab(_activeTabName)) {
        final tick = _telemetryTickCount++;
        if (tick % 3 != 0) return;
      }
      await _pollTelemetryOnce(engine, generation: generation);
    });
  }

  Future<void> _pullEngineLogs(SingBoxEngine engine, {int? generation}) async {
    final entries = await engine.drainEngineLogs();
    if (generation != null && generation != _telemetryGeneration) return;
    if (entries.isEmpty) return;
    final telemetryMessages = <String>[];
    final visibleLogs = <CoreLogEntry>[];
    final minLevel = _settings.logLevel;
    for (final entry in entries) {
      final clean = sanitizeLogText(entry.message);
      if (clean.isEmpty) continue;
      // 先提取遥测计数（连接数 / DNS 查询数），避免展示级过滤影响统计。
      telemetryMessages.add(clean);
      if (!shouldIncludeLogLevel(entry.level, minLevel: minLevel)) continue;
      visibleLogs.add(
        CoreLogEntry(
          sequence: entry.sequence,
          timestamp: entry.timestamp,
          level: normalizeLogLevel(entry.level),
          message: clean,
          source: entry.source,
        ),
      );
    }
    if (telemetryMessages.isNotEmpty) {
      _telemetry.ingestLogsBatch(telemetryMessages);
    }
    if (visibleLogs.isNotEmpty) {
      _coreLogs.addAll(visibleLogs);
    }
  }

  /// 统一的内核日志落库入口：所有来源（FFI/进程轮询、Clash WS、应用自身）
  /// 都经这里，过滤 ANSI 控制符与不可打印字符（解决“乱码”），按当前配置的
  /// `settings.logLevel` 过滤，并按 600 条上限裁剪。
  void _appendLog(CoreLogEntry entry) {
    final clean = sanitizeLogText(entry.message);
    if (clean.isEmpty) return;
    // 先提取遥测计数（连接数 / DNS 查询数），避免展示级过滤影响统计。
    _telemetry.ingestLog(clean);
    if (!shouldIncludeLogLevel(entry.level, minLevel: _settings.logLevel)) {
      return;
    }
    _coreLogs.add(
      CoreLogEntry(
        sequence: entry.sequence,
        timestamp: entry.timestamp,
        level: normalizeLogLevel(entry.level),
        message: clean,
        source: entry.source,
      ),
    );
  }

  void _pushAppLog(String level, String message, {String source = 'meridian'}) {
    _localLogSeq++;
    _appendLog(
      CoreLogEntry(
        sequence: _localLogSeq,
        timestamp: DateTime.now(),
        level: level,
        message: message,
        source: source,
      ),
    );
  }

  void clearLogs() {
    _coreLogs.clear();
  }

  // ---------------------------------------------------------------------------
  // Node Selection & Latency Testing
  // ---------------------------------------------------------------------------

  Future<void> _refreshProxiesFromApi() async {
    final api = _clashApi;
    if (api == null) return;
    try {
      final snap = await api.fetchProxies();
      _runtimeGroups = snap.groups;
      _runtimeGroupsVersion++;
      _nodeLatency.mergeDelays(snap.delaysMs, notify: false);
    } catch (_) {}
  }

  /// 把持久化的策略组选择对齐到运行时。
  ///
  /// 配置里已经写入 `selector.default`，但启用 `experimental.cache_file`
  /// （`store_selected: true`）时，sing-box 可能用 cache.db 里的旧选择覆盖
  /// default。连接成功后逐组比对 `group.now`，不一致才通过 Clash API 纠正；
  /// 单个组失败不影响启动，最后统一刷新一次让 UI 立即显示正确状态。
  Future<void> _restorePersistedSelectionsToRuntime(
    ClashApiClient api,
    KernelConfig config,
  ) async {
    if (_runtimeGroups.isEmpty) return;
    var synced = false;
    for (final group in _runtimeGroups) {
      if (group.name == 'GLOBAL') continue;
      if (!group.isSelectable) continue;
      final saved = config.selectedOutboundForGroup(group.name);
      if (saved == null || saved.isEmpty) continue;
      if (!group.all.contains(saved) || group.now == saved) continue;
      try {
        await api.selectOutbound(groupName: group.name, outboundName: saved);
        synced = true;
      } catch (_) {
        // 单个组同步失败（例如组刚被配置移除）不阻塞其余组与启动流程。
      }
    }
    if (synced) {
      await _refreshProxiesFromApi();
    }
  }

  Future<void> selectOutbound({
    required String groupName,
    required String outboundTag,
  }) async {
    // GLOBAL 是 Clash API 注入的全局组，不属于用户配置，任何选择都不该落盘。
    if (groupName == 'GLOBAL') return;

    // URLTest 等组的成员只读：运行时由测速决定，点击不能改出站，更不能
    // 写进持久化选择。找不到组名时按调用方意图当作 Selector 处理。
    ProxyGroup? targetGroup;
    for (final group in displayGroups) {
      if (group.name == groupName) {
        targetGroup = group;
        break;
      }
    }
    if (targetGroup != null && !targetGroup.isSelectable) return;

    // 策略组选择记忆归属在当前内核配置上，刷新订阅不丢失选择。
    final config = activeKernelConfig;
    if (config != null) {
      final selectedByGroup = Map<String, String>.from(
        config.selectedOutboundsByGroup,
      )..[groupName] = outboundTag;
      await _replaceKernelConfig(
        config.copyWith(selectedOutboundsByGroup: selectedByGroup),
      );
    }

    if (isConnected && _clashApi != null) {
      try {
        await _clashApi!.selectOutbound(
          groupName: groupName,
          outboundName: outboundTag,
        );
        await _refreshProxiesFromApi();
        _pushAppLog('info', '策略组 [$groupName] 切换至 -> $outboundTag');
      } catch (e) {
        _errorBanner = '切换节点失败: $e';
      }
    }
    notifyListeners();
  }

  Future<int?> testNodeDelay(String tag) async {
    if (_nodeLatency.isTestingTag(tag)) return _nodeLatency.latencyForTag(tag);
    final nestedGroup = findDisplayGroupByTag(tag);
    if (nestedGroup != null) {
      _nodeLatency.beginTest(tag);
      try {
        await testGroupDelay(nestedGroup);
        final effective = _effectiveLatencyForGroup(nestedGroup);
        if (effective != null && effective > 0) {
          _nodeLatency.setDelay(tag, effective, notify: false);
          return effective;
        }
        _nodeLatency.clearDelay(tag, notify: false);
        return null;
      } finally {
        _nodeLatency.endTest(tag);
      }
    }
    _nodeLatency.beginTest(tag);

    int? measuredMs;
    try {
      if (isConnected && _clashApi != null) {
        measuredMs = await _clashApi!.testDelay(
          tag,
          testUrl: _settings.latencyTestUrl,
          timeoutMs: _settings.latencyTimeoutMs,
        );
      } else {
        final node = findNodeByTag(tag);
        if (node != null && node.server.isNotEmpty && node.serverPort > 0) {
          measuredMs = await _tcpPingFallback(
            node.server,
            node.serverPort,
            timeoutMs: _settings.latencyTimeoutMs,
          );
        } else if (tag == 'direct') {
          measuredMs = await _tcpPingFallback(
            '1.1.1.1',
            443,
            timeoutMs: _settings.latencyTimeoutMs,
          );
        }
      }

      if (measuredMs != null && measuredMs > 0) {
        _nodeLatency.setDelay(tag, measuredMs, notify: false);
        await _persistNodeLatency(tag, measuredMs);
      } else {
        _nodeLatency.clearDelay(tag, notify: false);
      }
      return measuredMs;
    } finally {
      _nodeLatency.endTest(tag);
    }
  }

  Future<void> testAllNodesDelay([List<String>? targetTags]) async {
    if (_nodeLatency.isBatchTesting) return;
    _nodeLatency.setBatchTesting(true);

    try {
      final tags = targetTags ?? activeNodes.map((n) => n.tag).toList();

      if (isConnected && _clashApi != null) {
        // 一次批量探测：内部并发分块，单点失败/超时不影响其它节点。
        // 组名/特殊项（proxy/GLOBAL/auto/direct 等）由 client 内部跳过，
        // 因此调用方应传入真实成员 outbound 的 tag（如 selector 的 .all）。
        final results = await _clashApi!.testDelayBatch(
          tags,
          testUrl: _settings.latencyTestUrl,
          timeoutMs: _settings.latencyTimeoutMs,
          concurrency: 8,
        );
        final batchResults = <String, int?>{};
        final persisted = <String, int>{};
        for (final tag in tags) {
          final measured = results[tag];
          batchResults[tag] = measured;
          if (measured != null && measured > 0) {
            persisted[tag] = measured;
          }
        }
        // 未返回（失败/超时/被跳过）→ 清除旧值并标记失败，避免残留"假在线"延迟
        _nodeLatency.applyBatchResults(batchResults, notify: false);
        await _persistNodeLatenciesBatch(persisted);
        await _refreshProxiesFromApi();
      } else {
        // 未连接内核时退化为逐节点 TCP 探测（保持原行为）。
        const concurrency = 5;
        for (var i = 0; i < tags.length; i += concurrency) {
          final chunk = tags.skip(i).take(concurrency);
          await Future.wait(chunk.map(testNodeDelay));
        }
      }
    } finally {
      _nodeLatency.setBatchTesting(false);
    }
  }

  bool isTestingGroup(String groupName) =>
      _nodeLatency.isTestingGroup(groupName);

  bool isTestingSubscription(String subscriptionId) =>
      _nodeLatency.isTestingSubscription(subscriptionId);

  /// 展开策略组（含嵌套子组）得到可直接测速的真实节点 tag 列表。
  List<String> resolveTestableTagsForGroup(
    ProxyGroup group, {
    Map<String, ProxyGroup>? groupsByName,
  }) {
    final map = groupsByName ?? displayGroupByName;
    final visited = <String>{group.name};
    final targets = <String>{};

    void collect(Iterable<String> members) {
      for (final tag in members) {
        if (tag == 'direct' || tag == 'block') continue;
        final nested = map[tag];
        if (nested != null) {
          if (visited.add(tag)) {
            collect(nested.all);
          }
          continue;
        }
        if (tag == 'auto') continue;
        targets.add(tag);
      }
    }

    collect(group.all);
    return targets.toList(growable: false);
  }

  /// 对单个策略组执行延迟测试（无论折叠或展开，自动向下解析嵌套子组内的真实节点）。
  Future<void> testGroupDelay(ProxyGroup group) async {
    final groupName = group.name;
    if (_nodeLatency.isTestingGroup(groupName)) return;
    final tags = resolveTestableTagsForGroup(group);
    if (tags.isEmpty) return;

    _nodeLatency.beginGroupTest(groupName);
    try {
      if (isConnected && _clashApi != null) {
        final results = await _clashApi!.testDelayBatch(
          tags,
          testUrl: _settings.latencyTestUrl,
          timeoutMs: _settings.latencyTimeoutMs,
          concurrency: 8,
        );
        final batchResults = <String, int?>{};
        final persisted = <String, int>{};
        for (final tag in tags) {
          final measured = results[tag];
          batchResults[tag] = measured;
          if (measured != null && measured > 0) {
            persisted[tag] = measured;
          }
        }
        _nodeLatency.applyBatchResults(batchResults, notify: false);
        await _persistNodeLatenciesBatch(persisted);
        await _refreshProxiesFromApi();
      } else {
        const concurrency = 5;
        for (var i = 0; i < tags.length; i += concurrency) {
          final chunk = tags.skip(i).take(concurrency);
          await Future.wait(chunk.map(testNodeDelay));
        }
      }
      _syncNestedGroupLatencies(group);
    } finally {
      _nodeLatency.endGroupTest(groupName);
    }
  }

  Future<int?> _measureSubscriptionNode(
    Subscription sub,
    ProxyNode node,
  ) async {
    int? measuredMs;
    if (isConnected &&
        _clashApi != null &&
        sub.enabled &&
        displayGroups.any((g) => g.all.contains(node.tag))) {
      measuredMs = await _clashApi!.testDelay(
        node.tag,
        testUrl: _preferences.latencyTestUrl,
        timeoutMs: _preferences.latencyTimeoutMs,
      );
    }
    if ((measuredMs == null || measuredMs <= 0) &&
        node.server.isNotEmpty &&
        node.serverPort > 0) {
      measuredMs = await _tcpPingFallback(
        node.server,
        node.serverPort,
        timeoutMs: _preferences.latencyTimeoutMs,
      );
    }
    return (measuredMs != null && measuredMs > 0) ? measuredMs : null;
  }

  /// 测试指定订阅内的单个节点延迟，并回写到订阅节点与延迟表。
  Future<int?> testSubscriptionNodeLatency(
    String subscriptionId,
    ProxyNode node,
  ) async {
    if (_nodeLatency.isTestingTag(node.tag)) {
      return _nodeLatency.latencyForTag(node.tag) ?? node.latencyMs;
    }
    final subIndex = _subscriptions.indexWhere((s) => s.id == subscriptionId);
    if (subIndex < 0) return null;
    final sub = _subscriptions[subIndex];

    _nodeLatency.beginTest(node.tag);
    try {
      final measuredMs = await _measureSubscriptionNode(sub, node);
      if (measuredMs != null) {
        _nodeLatency.setDelay(node.tag, measuredMs, notify: false);
      } else {
        _nodeLatency.clearDelay(node.tag, notify: false);
      }

      final currentIdx = _subscriptions.indexWhere(
        (s) => s.id == subscriptionId,
      );
      if (currentIdx >= 0) {
        final currentSub = _subscriptions[currentIdx];
        final updatedNodes = [
          for (final item in currentSub.nodes)
            if (item.tag == node.tag &&
                item.server == node.server &&
                item.serverPort == node.serverPort)
              item.copyWith(
                latencyMs: measuredMs,
                clearLatency: measuredMs == null,
              )
            else
              item,
        ];
        _subscriptions = [
          for (var i = 0; i < _subscriptions.length; i++)
            if (i == currentIdx)
              currentSub.copyWith(nodes: updatedNodes)
            else
              _subscriptions[i],
        ];
        _subscriptionsVersion++;
        await _persistSubscriptions();
        notifyListeners();
      }
      return measuredMs;
    } finally {
      _nodeLatency.endTest(node.tag);
    }
  }

  /// 批量测试指定订阅内的全部节点延迟，并统一落盘更新。
  Future<void> testSubscriptionLatency(String subscriptionId) async {
    if (_nodeLatency.isTestingSubscription(subscriptionId)) return;
    final subIndex = _subscriptions.indexWhere((s) => s.id == subscriptionId);
    if (subIndex < 0) return;
    final sub = _subscriptions[subIndex];
    if (sub.nodes.isEmpty) return;

    _nodeLatency.beginSubscriptionTest(subscriptionId);
    final measuredByIndex = <int, int?>{};
    try {
      const concurrency = 6;
      for (var i = 0; i < sub.nodes.length; i += concurrency) {
        final end = (i + concurrency) < sub.nodes.length
            ? i + concurrency
            : sub.nodes.length;
        final chunkNodes = sub.nodes.sublist(i, end);
        final chunkTags = [for (final node in chunkNodes) node.tag];
        final chunkResults = <String, int?>{};
        _nodeLatency.beginTestBatch(chunkTags);
        try {
          await Future.wait([
            for (var offset = 0; offset < chunkNodes.length; offset++)
              () async {
                final idx = i + offset;
                final node = chunkNodes[offset];
                final ms = await _measureSubscriptionNode(sub, node);
                measuredByIndex[idx] = ms;
                chunkResults[node.tag] = ms;
              }(),
          ]);
          _nodeLatency.applyBatchResults(chunkResults, notify: false);
        } finally {
          _nodeLatency.endTestBatch(chunkTags);
        }
      }

      final currentIdx = _subscriptions.indexWhere(
        (s) => s.id == subscriptionId,
      );
      if (currentIdx >= 0) {
        final currentSub = _subscriptions[currentIdx];
        final updatedNodes = <ProxyNode>[];
        for (var i = 0; i < currentSub.nodes.length; i++) {
          final node = currentSub.nodes[i];
          if (measuredByIndex.containsKey(i)) {
            final ms = measuredByIndex[i];
            updatedNodes.add(
              node.copyWith(latencyMs: ms, clearLatency: ms == null),
            );
          } else {
            updatedNodes.add(node);
          }
        }
        _subscriptions = [
          for (var i = 0; i < _subscriptions.length; i++)
            if (i == currentIdx)
              currentSub.copyWith(nodes: updatedNodes)
            else
              _subscriptions[i],
        ];
        _subscriptionsVersion++;
        await _persistSubscriptions();
        notifyListeners();
      }
    } finally {
      _nodeLatency.endSubscriptionTest(subscriptionId);
    }
  }

  Future<int?> _tcpPingFallback(
    String host,
    int port, {
    required int timeoutMs,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: Duration(milliseconds: timeoutMs.clamp(800, 5000)),
      );
      sw.stop();
      await socket.close();
      return sw.elapsedMilliseconds.clamp(1, timeoutMs);
    } catch (_) {
      return null;
    }
  }

  Future<void> _persistNodeLatency(String tag, int ms) {
    return _persistNodeLatenciesBatch(<String, int>{tag: ms});
  }

  Future<void> _persistNodeLatenciesBatch(Map<String, int> delays) async {
    if (delays.isEmpty) return;
    var changed = false;
    final updatedSubs = <Subscription>[];
    for (final sub in _subscriptions) {
      var subChanged = false;
      final updatedNodes = <ProxyNode>[];
      for (final node in sub.nodes) {
        final ms = delays[node.tag];
        if (ms != null && ms > 0) {
          subChanged = true;
          changed = true;
          updatedNodes.add(node.copyWith(latencyMs: ms));
        } else {
          updatedNodes.add(node);
        }
      }
      updatedSubs.add(subChanged ? sub.copyWith(nodes: updatedNodes) : sub);
    }
    if (changed) {
      _subscriptions = updatedSubs;
      _subscriptionsVersion++;
      await _persistSubscriptions();
    }
  }

  // ---------------------------------------------------------------------------
  // System Proxy, TUN, Routing Mode & Settings
  // ---------------------------------------------------------------------------

  /// 切换核心下载来源仓库。
  Future<void> updateCoreRepo(String repo) async {
    final normalized = repo.trim();
    if (_preferences.coreRepo == normalized) {
      _coreDownloader.repo = normalized.isEmpty
          ? CoreDownloadService.defaultRepo
          : normalized;
      return;
    }
    _preferences = _preferences.copyWith(coreRepo: normalized);
    await _persistAppSettingsBundle();
    _coreDownloader.repo = normalized.isEmpty
        ? CoreDownloadService.defaultRepo
        : normalized;
    _pushAppLog(
      'info',
      '核心来源已设为: '
          '${normalized.isEmpty ? CoreDownloadService.defaultRepo : normalized}',
    );
    notifyListeners();
  }

  Future<void> setRoutingMode(RoutingMode mode) async {
    if (_runtimeSettings.routingMode == mode) return;
    _runtimeSettings = _runtimeSettings.copyWith(routingMode: mode);
    await _persistAppSettingsBundle();
    if (isConnected && _clashApi != null) {
      try {
        await _clashApi!.setRoutingMode(mode);
        _pushAppLog('info', '分流模式已切换为: ${mode.label}');
      } catch (e) {
        _errorBanner = '切换分流模式失败: $e';
      }
    }
    notifyListeners();
  }

  Future<void> toggleSystemProxy(bool enabled) async {
    _errorBanner = null;
    _preferences = _preferences.copyWith(systemProxyEnabled: enabled);
    await _persistAppSettingsBundle();

    if (isConnected && _systemProxy.isSupportedOnCurrentPlatform) {
      try {
        if (enabled) {
          final ok = await _takeOverSystemProxy(effectiveMixedPort);
          _infoBanner = ok
              ? '系统代理已开启 (127.0.0.1:$effectiveMixedPort)'
              : _errorBanner;
          if (ok) _pushAppLog('info', _infoBanner!);
        } else {
          await _restoreSystemProxy();
          _infoBanner = '系统代理已恢复为接管前的设置';
          _pushAppLog('info', _infoBanner!);
        }
      } catch (e) {
        _errorBanner = '系统代理操作失败: $e';
      }
    }
    notifyListeners();
  }

  Future<void> toggleTunMode(bool enabled) async {
    _errorBanner = null;
    _infoBanner = null;

    final previous = _runtimeSettings.tunEnabled;
    _runtimeSettings = _runtimeSettings.copyWith(tunEnabled: enabled);
    await _persistAppSettingsBundle();

    if (!isConnected) {
      if (enabled && Platform.isWindows) {
        _infoBanner = _windowsTunHelper.isCurrentProcessElevated()
            ? 'TUN 已设置；当前已是管理员权限，启动隧道时会直接挂载虚拟网卡'
            : 'TUN 已设置；启动隧道时会弹出 Windows 管理员（UAC）授权窗口';
      } else if (enabled && Platform.isMacOS) {
        _infoBanner = 'TUN 已设置；启动隧道时会弹出 macOS 管理员授权窗口';
      } else if (enabled && Platform.isLinux) {
        _infoBanner = 'TUN 模式已启用；Linux 创建虚拟网卡需要 root 权限';
      }
      notifyListeners();
      return;
    }

    // 普通用户（未提权）或已有提权助手在运行时，TUN 的启停都必须经过助手。
    if (Platform.isMacOS ||
        (Platform.isWindows &&
            (_tunHelperActive ||
                !_windowsTunHelper.isCurrentProcessElevated()))) {
      await _toggleHelperTun(enabled: enabled, previous: previous);
      return;
    }

    try {
      final engine = await _currentEngine();
      final workDir = await _storage.getRuntimeWorkDir();
      final configJson = buildActiveConfigJson();
      await _clashApi?.closeStreams();
      await engine.reload(configJson, workDir: workDir);
      final api = _openControlPlane();
      await _waitForControlPlane(api, attempts: 10);
      await _syncControlPlane(api);
      _infoBanner = enabled ? 'TUN 虚拟网卡已挂载生效' : 'TUN 虚拟网卡已卸载';
      _pushAppLog('info', _infoBanner!);
      notifyListeners();
    } catch (e) {
      // Roll back TUN toggle cleanly so existing Mixed inbound stays online
      _runtimeSettings = _runtimeSettings.copyWith(tunEnabled: previous);
      await _persistAppSettingsBundle();
      await reloadTunnelIfRunning();
      _errorBanner =
          '开启 TUN 虚拟网卡需要系统管理员 (root) 权限，已自动保持 Mixed 代理在线 (${'$e'.replaceFirst('Exception: ', '')})';
      _pushAppLog('warn', _errorBanner!);
      notifyListeners();
    }
  }

  void _markTunHelperActive() {
    _tunHelperActive = true;
    _engineStatus = EngineRuntimeStatus(
      running: true,
      driverName: Platform.isWindows ? '特权 TUN 助手 (UAC)' : '特权 TUN 助手 (root)',
      coreVersion: _engineStatus.coreVersion,
      startedAt: DateTime.now(),
    );
  }

  Future<void> _startTunHelper(String workDir, String configJson) async {
    if (Platform.isWindows) {
      _pushAppLog('info', '正在请求 Windows 管理员（UAC）授权以启动 TUN 内核...');
      await _windowsTunHelper.start(workDir: workDir, configJson: configJson);
    } else {
      await _ensureTunHelperInstalled();
      _pushAppLog('info', '正在以特权（setuid root）方式启动 TUN 内核...');
      await _macosTunHelper.start(workDir: workDir, configJson: configJson);
    }
    _markTunHelperActive();
  }

  Future<void> _stopTunHelper(String workDir) => Platform.isWindows
      ? _windowsTunHelper.stop(workDir)
      : _macosTunHelper.stop(workDir);

  /// 切换前释放旧内核的端口，切换后重新接入控制面和遥测。
  Future<void> _toggleHelperTun({
    required bool enabled,
    required bool previous,
  }) async {
    final engine = await _currentEngine();
    final workDir = await _storage.getRuntimeWorkDir();
    final wasHelperActive = _tunHelperActive;

    await _clashApi?.closeStreams();
    _clashApi = null;
    _stopTelemetryPolling();
    _stopWatchdog();

    try {
      if (enabled) {
        await engine.stop();
        await _startTunHelper(workDir, buildActiveConfigJson());
        _pushAppLog(
          'info',
          Platform.isWindows ? 'TUN 虚拟网卡已由提权助手挂载' : 'TUN 虚拟网卡已由特权进程挂载',
        );
      } else {
        if (wasHelperActive) {
          _pushAppLog(
            'info',
            Platform.isWindows ? '正在停止 TUN 提权助手...' : '正在停止 TUN 特权进程...',
          );
          await _stopTunHelper(workDir);
          _tunHelperActive = false;
        }
        await engine.start(buildActiveConfigJson(), workDir: workDir);
        _engineStatus = await engine.getStatus();
        _pushAppLog('info', 'TUN 已卸载，已回到普通权限 Mixed 代理模式');
      }

      final api = _openControlPlane();
      if (await _waitForControlPlane(
        api,
        attempts: 20,
        interval: const Duration(milliseconds: 150),
      )) {
        await _syncControlPlane(api);
      }
      _startTelemetryPolling(enabled ? null : engine);
      final authorization = Platform.isWindows ? 'UAC 授权' : '管理员授权';
      _infoBanner = enabled ? 'TUN 虚拟网卡已挂载（$authorization）' : 'TUN 虚拟网卡已卸载';
      _pushAppLog('info', _infoBanner!);
    } catch (e) {
      final message = '$e'.replaceFirst('Exception: ', '');
      _runtimeSettings = _runtimeSettings.copyWith(tunEnabled: previous);
      await _persistAppSettingsBundle();

      // Windows 可能已拉起助手但 .ready 超时，恢复 Mixed 前仍须释放端口。
      if (Platform.isWindows ? enabled : _tunHelperActive) {
        try {
          await _stopTunHelper(workDir);
        } catch (_) {}
        _tunHelperActive = false;
      }

      if (wasHelperActive && !enabled) {
        await _rebindAfterTunFailure();
        _startTelemetryPolling(null);
        _errorBanner = Platform.isWindows
            ? '停止 TUN 提权助手失败，TUN 模式保持开启 ($message)'
            : '已取消管理员授权，TUN 模式保持开启 ($message)';
      } else {
        try {
          await engine.stop();
          await engine.start(buildActiveConfigJson(), workDir: workDir);
          await _rebindAfterTunFailure();
          _engineStatus = await engine.getStatus();
          _startTelemetryPolling(engine);
        } catch (restoreError) {
          _pushAppLog('error', '恢复普通代理失败: $restoreError');
        }
        _errorBanner = Platform.isWindows && message.contains('已取消')
            ? message
            : 'TUN 切换失败，已保持 Mixed 代理在线 ($message)';
      }
      _pushAppLog('warn', _errorBanner!);
    }
    notifyListeners();
  }

  // 回滚只恢复流订阅，避免再次写入路由模式或策略组选择。
  Future<void> _rebindAfterTunFailure() async {
    final api = _openControlPlane();
    await _waitForControlPlane(api);
    await _bindRealtimeStreams(api);
  }

  Future<void> toggleDarkMode() async {
    _preferences = _preferences.copyWith(darkMode: !_preferences.darkMode);
    await _persistAppSettingsBundle();
    notifyListeners();
  }

  Future<void> setVisualStyle(AppVisualStyle style) async {
    if (_preferences.visualStyle == style) return;
    _preferences = _preferences.copyWith(visualStyle: style);
    await _persistAppSettingsBundle();
    notifyListeners();
  }

  Future<void> setGlassBackdrop(LiquidGlassBackdrop backdrop) async {
    if (_preferences.glassBackdrop == backdrop) return;
    _preferences = _preferences.copyWith(glassBackdrop: backdrop);
    await _persistAppSettingsBundle();
    notifyListeners();
  }

  /// 当前生效的控制台磁贴布局（未自定义时返回默认布局）。
  List<DashboardTileConfig> get dashboardTiles =>
      _preferences.dashboardTiles.isEmpty
      ? kDefaultDashboardLayout
      : normalizeDashboardLayout(_preferences.dashboardTiles);

  /// 是否已保存自定义控制台磁贴布局。
  bool get hasCustomDashboardLayout => _preferences.dashboardTiles.isNotEmpty;

  /// 更新并持久化控制台磁贴布局（自动去重并补齐缺失磁贴）。
  Future<void> updateDashboardTiles(List<DashboardTileConfig> tiles) async {
    final normalized = normalizeDashboardLayout(tiles);
    _preferences = _preferences.copyWith(dashboardTiles: normalized);
    notifyListeners();
    await _persistAppSettingsBundle();
  }

  /// 重置控制台磁贴布局为默认 Bento 布局。
  Future<void> resetDashboardTiles() async {
    if (_preferences.dashboardTiles.isEmpty) return;
    _preferences = _preferences.copyWith(
      dashboardTiles: const <DashboardTileConfig>[],
    );
    notifyListeners();
    await _persistAppSettingsBundle();
  }

  /// 指定页面是否启用网格视图。
  bool isGridView(String key) => _preferences.gridViewModes[key] ?? false;

  /// 设置并持久化指定页面的网格视图开关。
  Future<void> setGridView(String key, bool enabled) async {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return;
    if ((_preferences.gridViewModes[trimmed] ?? false) == enabled) return;
    final next = Map<String, bool>.from(_preferences.gridViewModes);
    if (enabled) {
      next[trimmed] = true;
    } else {
      next.remove(trimmed);
    }
    _preferences = _preferences.copyWith(gridViewModes: next);
    notifyListeners();
    await _persistAppSettingsBundle();
  }

  /// 更新纯客户端软件偏好（主题、托盘、启动、引擎路径、Sub-Store、规则集镜像等）。
  Future<void> updatePreferences(
    AppPreferences updated, {
    bool reloadCore = false,
  }) async {
    _preferences = updated;
    _groupResolver.invalidate();
    await _persistAppSettingsBundle();
    _syncEnginePaths();
    final engine = await _resolveEngine();
    final ver = await engine.getCoreVersion();
    _engineStatus = EngineRuntimeStatus(
      running: isConnected,
      driverName: engine.driverLabel,
      coreVersion: ver,
      startedAt: _engineStatus.startedAt,
      memoryBytes: _engineStatus.memoryBytes,
    );
    notifyListeners();
    if (reloadCore && isConnected) {
      await reloadTunnelIfRunning();
    }
  }

  /// 更新本机运行时约束（Mixed/Clash API 端口、TUN 参数、allowLan、日志级别、Android 分应用）。
  Future<void> updateRuntimeSettings(
    DeviceRuntimeSettings updated, {
    bool reloadCore = false,
  }) async {
    final previousLogLevel = normalizeLogLevel(_runtimeSettings.logLevel);
    final nextLogLevel = normalizeLogLevel(updated.logLevel);
    final logLevelChanged = previousLogLevel != nextLogLevel;
    _runtimeSettings = updated.copyWith(logLevel: nextLogLevel);
    _coreLogs.setMinLevel(nextLogLevel);
    _groupResolver.invalidate();
    await _persistAppSettingsBundle();
    notifyListeners();
    if (reloadCore && isConnected) {
      await reloadTunnelIfRunning();
    } else if (logLevelChanged && isConnected && _clashApi != null) {
      await _clashApi!.startLogStream(
        level: _runtimeSettings.logLevel,
        onLog: (level, payload) {
          _pushAppLog(level, payload, source: 'clash-ws');
        },
      );
    }
  }

  /// 兼容写入桥：把旧版统一 `AppSettings` 的改动拆回三层持久化。
  Future<void> updateSettings(
    AppSettings updated, {
    bool reloadCore = false,
  }) async {
    final previousLogLevel = normalizeLogLevel(_runtimeSettings.logLevel);
    final nextLogLevel = normalizeLogLevel(updated.logLevel);
    final logLevelChanged = previousLogLevel != nextLogLevel;
    final normalized = updated.copyWith(logLevel: nextLogLevel);

    _preferences = AppPreferences.fromLegacyAppSettings(normalized).copyWith(
      strategyGroupIcons: _preferences.strategyGroupIcons,
      strategyGroupOrder: _preferences.strategyGroupOrder,
      dashboardTiles: _preferences.dashboardTiles,
      gridViewModes: _preferences.gridViewModes,
    );
    _runtimeSettings = DeviceRuntimeSettings.fromLegacyAppSettings(normalized);
    _coreLogs.setMinLevel(nextLogLevel);

    final active = activeKernelConfig;
    if (active != null && active.isManaged) {
      final existingById = <String, ManagedStrategyGroup>{
        for (final g in active.managed.strategyGroups.customGroups) g.id: g,
      };
      final mergedCustomGroups = <ManagedStrategyGroup>[
        for (final g in normalized.customStrategyGroups)
          existingById.containsKey(g.id)
              ? existingById[g.id]!.copyWith(
                  tag: g.tag,
                  type: g.type,
                  members: g.members,
                  includeKeywords: g.filterKeywords,
                  defaultMember: g.defaultMember,
                  interruptExistConnections: g.interruptExistConnections,
                  url: g.url,
                  interval: g.interval,
                  tolerance: g.tolerance,
                  enabled: g.enabled,
                  icon: g.icon,
                )
              : ManagedStrategyGroup.fromLegacyStrategyGroup(g),
      ];
      final updatedActive = active.copyWith(
        updatedAt: DateTime.now(),
        managed: active.managed.copyWith(
          strategyGroups: active.managed.strategyGroups.copyWith(
            customGroups: mergedCustomGroups,
          ),
          dns: active.managed.dns.copyWith(
            enabled: normalized.dnsEnabled,
            directUpstream: normalized.directDns,
            remoteUpstream: normalized.remoteDns,
            finalServer: normalized.dnsFinal,
            independentCache: normalized.dnsIndependentCache,
            customServers: normalized.customDnsServers,
            rules: normalized.dnsRules,
          ),
          route: active.managed.route.copyWith(
            bypassLanAndChina: normalized.bypassLanAndChina,
            finalOutbound: normalized.routeFinal == 'proxy'
                ? ''
                : normalized.routeFinal,
            autoDetectInterface: normalized.routeAutoDetectInterface,
            findProcess: normalized.routeFindProcess,
            overrideAndroidVpn: normalized.routeOverrideAndroidVpn,
            defaultInterface: normalized.routeDefaultInterface,
            defaultMark: normalized.routeDefaultMark,
            defaultDomainResolver: normalized.routeDefaultDomainResolver,
            defaultNetworkStrategy: normalized.routeDefaultNetworkStrategy,
            defaultNetworkType: normalized.routeDefaultNetworkType,
            defaultFallbackNetworkType:
                normalized.routeDefaultFallbackNetworkType,
            defaultFallbackDelay: normalized.routeDefaultFallbackDelay,
            rules: normalized.routeRules,
            ruleSets: normalized.routeRuleSets,
          ),
        ),
      );
      _kernelConfigs = _kernelConfigs
          .map((item) => item.id == updatedActive.id ? updatedActive : item)
          .toList();
      _kernelConfigsVersion++;
      await _persistKernelConfigs();
    }

    _invalidateGroupCaches();
    await _persistAppSettingsBundle();
    _syncEnginePaths();
    final engine = await _resolveEngine();
    final ver = await engine.getCoreVersion();
    _engineStatus = EngineRuntimeStatus(
      running: isConnected,
      driverName: engine.driverLabel,
      coreVersion: ver,
      startedAt: _engineStatus.startedAt,
      memoryBytes: _engineStatus.memoryBytes,
    );
    notifyListeners();
    if (reloadCore && isConnected) {
      await reloadTunnelIfRunning();
    } else if (logLevelChanged && isConnected && _clashApi != null) {
      await _clashApi!.startLogStream(
        level: _runtimeSettings.logLevel,
        onLog: (level, payload) {
          _pushAppLog(level, payload, source: 'clash-ws');
        },
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Subscriptions Management (Pure Node Sources)
  // ---------------------------------------------------------------------------

  Future<Subscription> addSubscriptionUrl({
    required String url,
    String? customName,
  }) async {
    final result = await _fetcher.fetchFromUrl(url);
    final nodes = result.payload.nodes;
    final id = 'sub-${DateTime.now().millisecondsSinceEpoch}';
    final suggested = result.suggestedName?.trim();
    final resolvedName = (customName != null && customName.trim().isNotEmpty)
        ? customName.trim()
        : (suggested != null && suggested.isNotEmpty
              ? suggested
              : Uri.parse(url.trim()).host);

    final sub = Subscription(
      id: id,
      name: resolvedName.isEmpty ? '远程订阅' : resolvedName,
      kind: SubscriptionKind.remoteUrl,
      enabled: true,
      updatedAt: DateTime.now(),
      subscriptionUrl: url.trim(),
      nodes: nodes,
      quota: result.quota,
      autoUpdateHours: result.updateIntervalHours ?? 24,
    );

    _subscriptions = [..._subscriptions, sub];
    _subscriptionsVersion++;
    await _persistSubscriptions();
    _pushAppLog('info', '已添加订阅「${sub.name}」(${sub.nodes.length} 个代理节点)');
    notifyListeners();
    await _reloadIfSubscriptionAffectsActiveConfig(sub.id);
    return sub;
  }

  Future<Subscription> addLocalNodeSubscription({
    required String name,
    required String content,
  }) async {
    final nodes = ShareUriParser.parseNodesOnly(content);
    if (nodes.isEmpty) {
      throw const FormatException('未能从输入内容中识别出任何代理节点，请检查分享链接或 JSON 格式');
    }
    final sub = Subscription(
      id: 'sub-local-${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim().isEmpty ? '本地节点组' : name.trim(),
      kind: SubscriptionKind.localNodes,
      enabled: true,
      updatedAt: DateTime.now(),
      nodes: nodes,
    );
    _subscriptions = [..._subscriptions, sub];
    _subscriptionsVersion++;
    await _persistSubscriptions();
    _pushAppLog('info', '已导入本地节点组「${sub.name}」(${sub.nodes.length} 个节点)');
    notifyListeners();
    await _reloadIfSubscriptionAffectsActiveConfig(sub.id);
    return sub;
  }

  Future<void> toggleSubscriptionEnabled(String id, bool enabled) async {
    final idx = _subscriptions.indexWhere((s) => s.id == id);
    if (idx < 0 || _subscriptions[idx].enabled == enabled) return;
    _subscriptions = [
      for (final sub in _subscriptions)
        if (sub.id == id) sub.copyWith(enabled: enabled) else sub,
    ];
    _subscriptionsVersion++;
    await _persistSubscriptions();
    notifyListeners();
    await _reloadIfSubscriptionAffectsActiveConfig(id);
  }

  Future<void> renameSubscription(String id, String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    final idx = _subscriptions.indexWhere((s) => s.id == id);
    if (idx < 0 || _subscriptions[idx].name == clean) return;
    _subscriptions = [
      for (final sub in _subscriptions)
        if (sub.id == id) sub.copyWith(name: clean) else sub,
    ];
    _subscriptionsVersion++;
    await _persistSubscriptions();
    notifyListeners();
  }

  Future<void> refreshSubscriptionById(String id) async {
    final idx = _subscriptions.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    final target = _subscriptions[idx];
    if (target.subscriptionUrl.trim().isEmpty) return;

    final result = await _fetcher.fetchFromUrl(target.subscriptionUrl);
    final nextName = _resolveRefreshedSubscriptionName(
      currentName: target.name,
      subscriptionUrl: target.subscriptionUrl,
      suggestedName: result.suggestedName,
    );
    final updated = target.copyWith(
      name: nextName,
      updatedAt: DateTime.now(),
      nodes: result.payload.nodes,
      quota: result.quota ?? target.quota,
      clearLastError: true,
    );
    _subscriptions = [
      for (final sub in _subscriptions) if (sub.id == id) updated else sub,
    ];
    _subscriptionsVersion++;
    await _persistSubscriptions();
    _infoBanner = '订阅「${updated.name}」已更新 (${updated.nodes.length} 个节点)';
    _pushAppLog('info', _infoBanner!);
    notifyListeners();
    await _reloadIfSubscriptionAffectsActiveConfig(id);
  }

  static String _resolveRefreshedSubscriptionName({
    required String currentName,
    required String subscriptionUrl,
    required String? suggestedName,
  }) {
    final suggested = suggestedName?.trim();
    if (suggested == null || suggested.isEmpty) return currentName;

    final host = Uri.tryParse(subscriptionUrl.trim())?.host.trim() ?? '';
    if (host.isNotEmpty && suggested.toLowerCase() == host.toLowerCase()) {
      return currentName;
    }

    if (_isFallbackSubscriptionName(currentName, host)) {
      return suggested;
    }
    return currentName;
  }

  static bool _isFallbackSubscriptionName(String name, String host) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed == '远程订阅') return true;
    final lower = trimmed.toLowerCase();
    if (lower == 'localhost' || lower == '127.0.0.1' || lower == '::1') {
      return true;
    }
    if (host.isNotEmpty && lower == host.toLowerCase()) return true;
    final ipCandidate = trimmed.startsWith('[') && trimmed.endsWith(']')
        ? trimmed.substring(1, trimmed.length - 1)
        : trimmed;
    return InternetAddress.tryParse(ipCandidate) != null;
  }

  Future<void> updateSubscriptionAutoUpdate(
    String id, {
    bool? autoUpdateEnabled,
    int? autoUpdateHours,
    bool? updateOnStartup,
  }) async {
    final idx = _subscriptions.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    final target = _subscriptions[idx];
    if (target.kind != SubscriptionKind.remoteUrl) return;
    final updated = target.copyWith(
      autoUpdateEnabled: autoUpdateEnabled,
      autoUpdateHours: autoUpdateHours,
      updateOnStartup: updateOnStartup,
    );
    if (updated.autoUpdateEnabled == target.autoUpdateEnabled &&
        updated.autoUpdateHours == target.autoUpdateHours &&
        updated.updateOnStartup == target.updateOnStartup) {
      return;
    }
    _subscriptions = [
      for (final sub in _subscriptions) if (sub.id == id) updated else sub,
    ];
    _subscriptionsVersion++;
    await _persistSubscriptions();
    notifyListeners();
  }

  Future<void> deleteSubscription(String id) async {
    final exists = _subscriptions.any((s) => s.id == id);
    if (!exists) return;
    final affected = _subscriptionAffectsActiveConfig(id);
    _subscriptions = _subscriptions.where((s) => s.id != id).toList();
    _subscriptionsVersion++;
    await _persistSubscriptions();
    notifyListeners();
    if (affected && isConnected) {
      await reloadTunnelIfRunning();
    }
  }

  bool _subscriptionAffectsActiveConfig(String subscriptionId) {
    final active = activeKernelConfig;
    if (active == null || !active.isManaged) return false;
    final source = active.managed.nodeSource;
    if (source.bindingMode == SubscriptionBindingMode.allEnabled) return true;
    return source.subscriptionIds.contains(subscriptionId);
  }

  Future<void> _reloadIfSubscriptionAffectsActiveConfig(
    String subscriptionId,
  ) async {
    if (isConnected && _subscriptionAffectsActiveConfig(subscriptionId)) {
      await reloadTunnelIfRunning();
    }
  }

  // ---------------------------------------------------------------------------
  // Kernel Configs Management (Managed + Raw Passthrough)
  // ---------------------------------------------------------------------------

  Future<void> selectKernelConfig(String id) async {
    if (_activeKernelConfigId == id) return;
    if (!_kernelConfigs.any((c) => c.id == id)) return;
    _activeKernelConfigId = id;
    _kernelConfigsVersion++;
    await _persistKernelConfigs();
    await refreshRuleSetStatuses();
    notifyListeners();
    if (isConnected) {
      await reloadTunnelIfRunning();
    }
  }

  Future<KernelConfig> saveKernelConfig(
    KernelConfig config, {
    bool activate = false,
    bool reloadCore = true,
  }) async {
    final stamped = config.copyWith(updatedAt: DateTime.now());
    final exists = _kernelConfigs.any((c) => c.id == stamped.id);
    _kernelConfigs = exists
        ? [
            for (final item in _kernelConfigs)
              if (item.id == stamped.id) stamped else item,
          ]
        : [..._kernelConfigs, stamped];
    _kernelConfigsVersion++;
    if (activate || _activeKernelConfigId.isEmpty) {
      _activeKernelConfigId = stamped.id;
    }
    await _persistKernelConfigs();
    final failure = _storage.lastWriteError;
    if (failure != null) throw StateError(failure);
    await refreshRuleSetStatuses();
    notifyListeners();
    if (reloadCore && isConnected && _activeKernelConfigId == stamped.id) {
      await reloadTunnelIfRunning();
    }
    return stamped;
  }

  Future<void> updateActiveManagedSpec(
    ManagedKernelSpec Function(ManagedKernelSpec current) updater, {
    bool reloadCore = true,
  }) async {
    final active = activeKernelConfig;
    if (active == null || !active.isManaged) return;
    final next = active.copyWith(
      updatedAt: DateTime.now(),
      managed: updater(active.managed),
    );
    await saveKernelConfig(next, activate: false, reloadCore: reloadCore);
  }

  String _allocateRawConfigId() {
    var id = 'raw-${DateTime.now().millisecondsSinceEpoch}';
    var suffix = 1;
    while (_kernelConfigs.any((c) => c.id == id)) {
      id = 'raw-${DateTime.now().millisecondsSinceEpoch}-$suffix';
      suffix++;
    }
    return id;
  }

  /// 保存配置生成器产出的配置：
  /// - 默认 (`saveAsNew == false`) 原地更新固定槽位 [generatorSlotConfigId]，只占一个内核配置；
  /// - 仅当用户手动勾选「另存为新配置」(`saveAsNew == true`) 才创建独立的新内核配置。
  Future<KernelConfig> upsertGeneratedKernelConfig({
    required String name,
    required String rawJson,
    bool activate = true,
    bool saveAsNew = false,
    bool takeoverLocalInbounds = true,
  }) async {
    ConfigDocument.parse(rawJson);
    KernelConfig? existingSlot;
    if (!saveAsNew) {
      for (final item in _kernelConfigs) {
        if (item.id == generatorSlotConfigId) {
          existingSlot = item;
          break;
        }
      }
    }
    final resolvedId = saveAsNew
        ? _allocateRawConfigId()
        : generatorSlotConfigId;
    final trimmedName = name.trim();
    final config = KernelConfig(
      id: resolvedId,
      name: trimmedName.isEmpty
          ? (existingSlot?.name.isNotEmpty == true
                ? existingSlot!.name
                : '生成器配置')
          : trimmedName,
      description: saveAsNew
          ? '由配置生成器另存的内核配置'
          : '由配置生成器维护的内核配置（默认原地更新）',
      isBuiltIn: false,
      mode: KernelConfigMode.rawPassthrough,
      scenario: KernelConfigScenario.custom,
      updatedAt: DateTime.now(),
      raw: RawKernelSpec(
        rawJson: rawJson,
        sourceUrl: '',
        takeoverLocalInbounds: takeoverLocalInbounds,
      ),
      selectedOutboundsByGroup:
          existingSlot?.selectedOutboundsByGroup ?? const {},
    );
    return saveKernelConfig(
      config,
      activate: activate,
      reloadCore: activate,
    );
  }

  Future<KernelConfig> importRawKernelConfig({
    required String name,
    required String rawJson,
    String sourceUrl = '',
    bool activate = true,
    bool takeoverLocalInbounds = true,
  }) async {
    ConfigDocument.parse(rawJson);
    final config = KernelConfig(
      id: _allocateRawConfigId(),
      name: name.trim().isEmpty ? '原生 sing-box 配置' : name.trim(),
      description: sourceUrl.trim().isNotEmpty
          ? '来自远程完整 JSON 的原生直通配置'
          : '手动导入的完整 sing-box 原生直通配置',
      isBuiltIn: false,
      mode: KernelConfigMode.rawPassthrough,
      scenario: KernelConfigScenario.custom,
      updatedAt: DateTime.now(),
      raw: RawKernelSpec(
        rawJson: rawJson,
        sourceUrl: sourceUrl.trim(),
        takeoverLocalInbounds: takeoverLocalInbounds,
      ),
    );
    return saveKernelConfig(
      config,
      activate: activate,
      reloadCore: activate,
    );
  }

  Future<void> updateRawKernelConfig(
    String configId, {
    String? rawJson,
    bool? takeoverLocalInbounds,
    String? name,
    String? sourceUrl,
    bool checkWithCore = true,
  }) async {
    final idx = _kernelConfigs.indexWhere((c) => c.id == configId);
    if (idx < 0) return;
    final target = _kernelConfigs[idx];
    if (!target.isRawPassthrough) return;

    if (rawJson != null) {
      ConfigDocument.parse(rawJson);
    }
    final candidate = target.copyWith(
      name: name?.trim().isNotEmpty == true ? name!.trim() : target.name,
      updatedAt: DateTime.now(),
      raw: target.raw.copyWith(
        rawJson: rawJson,
        takeoverLocalInbounds: takeoverLocalInbounds,
        sourceUrl: sourceUrl,
      ),
    );

    var checked = false;
    if (checkWithCore && rawJson != null) {
      final engine = await _resolveEngine();
      final workDir = await _storage.getRuntimeWorkDir();
      final compiled = compileKernelConfig(candidate).configJson;
      checked =
          await engine.isAvailable() &&
          (engine is! MobileMethodChannelEngine || engine.supportsCoreCheck);
      if (checked) {
        await engine.checkConfig(compiled, workDir: workDir);
      }
    }

    await saveKernelConfig(candidate, activate: false, reloadCore: true);
    if (rawJson != null) {
      _infoBanner = checked ? '原生 JSON 配置已通过核心校验并保存' : '原生 JSON 已保存';
      notifyListeners();
    }
  }

  Future<void> refreshRawKernelConfig(String configId) async {
    final idx = _kernelConfigs.indexWhere((c) => c.id == configId);
    if (idx < 0) return;
    final target = _kernelConfigs[idx];
    if (!target.isRawPassthrough || !target.raw.hasSourceUrl) return;
    final result = await _fetcher.fetchFromUrl(target.raw.sourceUrl);
    final rawText = result.payload.rawSingBoxJson;
    if (rawText == null || rawText.trim().isEmpty) {
      throw const FormatException('远端返回内容不是完整的 sing-box JSON 配置');
    }
    await updateRawKernelConfig(configId, rawJson: rawText);
    _infoBanner = '原生直通配置「${target.name}」已更新';
    notifyListeners();
  }

  Future<void> deleteKernelConfig(String configId) async {
    if (_kernelConfigs.length <= 1) {
      _errorBanner = '至少保留一个内核配置';
      notifyListeners();
      return;
    }
    final target = _kernelConfigs.where((c) => c.id == configId).firstOrNull;
    if (target == null) return;
    if (target.isBuiltIn) {
      _errorBanner = '内置内核配置不可删除';
      notifyListeners();
      return;
    }
    _kernelConfigs = _kernelConfigs.where((c) => c.id != configId).toList();
    _kernelConfigsVersion++;
    final wasActive = _activeKernelConfigId == configId;
    if (wasActive) {
      _activeKernelConfigId = _kernelConfigs.first.id;
    }
    await _persistKernelConfigs();
    await refreshRuleSetStatuses();
    notifyListeners();
    if (wasActive && isConnected) {
      await reloadTunnelIfRunning();
    }
  }

  Future<void> _replaceKernelConfig(
    KernelConfig updated, {
    bool silent = false,
  }) async {
    _kernelConfigs = [
      for (final item in _kernelConfigs)
        if (item.id == updated.id) updated else item,
    ];
    _kernelConfigsVersion++;
    _selectionVersion++;
    await _persistKernelConfigs();
    if (!silent) {
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------
  // Legacy Profile Compatibility Wrappers (retired in Stage 3 UI refactor)
  // ---------------------------------------------------------------------------

  Future<void> selectProfile(String id) async {
    if (_kernelConfigs.any((c) => c.id == id)) {
      await selectKernelConfig(id);
      return;
    }
    final migratedRawId = 'migrated-raw-$id';
    if (_kernelConfigs.any((c) => c.id == migratedRawId)) {
      await selectKernelConfig(migratedRawId);
      return;
    }
    // 兼容旧调用：选中一个纯订阅时确保其启用并激活首个托管配置。
    if (_subscriptions.any((s) => s.id == id)) {
      await toggleSubscriptionEnabled(id, true);
      final managed = _kernelConfigs.where((c) => c.isManaged).firstOrNull;
      if (managed != null && _activeKernelConfigId != managed.id) {
        await selectKernelConfig(managed.id);
      }
    }
  }

  Future<ProfileEntry> importSubscriptionUrl({
    required String url,
    String? customName,
  }) async {
    final sub = await addSubscriptionUrl(url: url, customName: customName);
    return ProfileEntry(
      id: sub.id,
      name: sub.name,
      kind: ProfileKind.subscription,
      updatedAt: sub.updatedAt,
      subscriptionUrl: sub.subscriptionUrl,
      nodes: sub.nodes,
      quota: sub.quota,
      autoUpdateHours: sub.autoUpdateHours,
      autoUpdateEnabled: sub.autoUpdateEnabled,
      updateOnStartup: sub.updateOnStartup,
    );
  }

  Future<ProfileEntry> importLocalContent({
    required String name,
    required String content,
    bool activate = true,
  }) async {
    final parsed = ShareUriParser.parsePayload(content);
    if (parsed.nodes.isEmpty && parsed.rawSingBoxJson == null) {
      throw const FormatException('未能识别节点链接或有效的 sing-box JSON 配置，请检查输入格式');
    }

    if (parsed.rawSingBoxJson != null) {
      final config = await importRawKernelConfig(
        name: name,
        rawJson: parsed.rawSingBoxJson!,
        activate: activate || activeKernelConfig == null,
      );
      return ProfileEntry(
        id: config.id,
        name: config.name,
        kind: ProfileKind.localConfig,
        updatedAt: config.updatedAt,
        nodes: parsed.nodes,
        rawSingBoxJson: config.raw.rawJson,
      );
    }

    final sub = await addLocalNodeSubscription(name: name, content: content);
    return ProfileEntry(
      id: sub.id,
      name: sub.name,
      kind: ProfileKind.localConfig,
      updatedAt: sub.updatedAt,
      nodes: sub.nodes,
    );
  }

  Future<void> refreshSubscription(String profileId) async {
    if (_subscriptions.any((s) => s.id == profileId)) {
      await refreshSubscriptionById(profileId);
    } else if (_kernelConfigs.any(
      (c) => c.id == profileId && c.isRawPassthrough,
    )) {
      await refreshRawKernelConfig(profileId);
    }
  }

  Future<void> updateProfileAutoUpdate(
    String profileId, {
    bool? autoUpdateEnabled,
    int? autoUpdateHours,
    bool? updateOnStartup,
  }) => updateSubscriptionAutoUpdate(
    profileId,
    autoUpdateEnabled: autoUpdateEnabled,
    autoUpdateHours: autoUpdateHours,
    updateOnStartup: updateOnStartup,
  );

  /// 启动时静默刷新到期的远程订阅。
  Future<void> refreshDueSubscriptionsSilently() async {
    if (_subscriptions.isEmpty) return;
    final now = DateTime.now();
    final due = _subscriptions
        .where((sub) {
          if (sub.kind != SubscriptionKind.remoteUrl) return false;
          if (sub.subscriptionUrl.trim().isEmpty) return false;
          if (sub.updateOnStartup) return true;
          if (!sub.autoUpdateEnabled) return false;
          return now.difference(sub.updatedAt).inHours >= sub.autoUpdateHours;
        })
        .toList(growable: false);
    if (due.isEmpty) return;

    var refreshed = 0;
    for (final target in due) {
      try {
        final result = await _fetcher.fetchFromUrl(target.subscriptionUrl);
        final updated = target.copyWith(
          updatedAt: DateTime.now(),
          nodes: result.payload.nodes,
          quota: result.quota ?? target.quota,
          clearLastError: true,
        );
        _subscriptions = [
          for (final sub in _subscriptions)
            if (sub.id == target.id) updated else sub,
        ];
        _subscriptionsVersion++;
        refreshed++;
      } catch (_) {
        // 离线 / 订阅端错误一律静默：启动期不打扰用户。
      }
    }
    if (refreshed > 0) {
      await _persistSubscriptions();
      _pushAppLog('info', '已静默刷新 $refreshed 个到期订阅');
      notifyListeners();
    }
  }

  Future<void> saveCustomRawJson(String profileId, String rawJson) async {
    await updateRawKernelConfig(profileId, rawJson: rawJson);
  }

  /// 模拟原生直通配置在本机生效时的最小控制面衔接，不写入配置、不启动隧道。
  ConfigDocument previewRuntimeDocument(ConfigDocument source) {
    final previewConfig = KernelConfig(
      id: 'preview-raw',
      name: '预览',
      mode: KernelConfigMode.rawPassthrough,
      updatedAt: DateTime.now(),
      raw: RawKernelSpec(
        rawJson: source.source,
        takeoverLocalInbounds: true,
      ),
    );
    return ConfigDocument.parse(compileKernelConfig(previewConfig).configJson);
  }

  /// 在打开迁移检查时重新读取，设置页切换引擎后旧的状态可能仍在显示。
  Future<String> configTargetVersion() async {
    final engine = await _resolveEngine();
    return ConfigCompatibility.normalize(await engine.getCoreVersion());
  }

  Future<String> validateConfigJson(
    String configJson, {
    String? targetVersion,
  }) async {
    ConfigDocument.parse(configJson).validate();
    final engine = await _resolveEngine();
    if (!await engine.isAvailable()) throw StateError('未找到可用内核，无法校验');
    if (engine is MobileMethodChannelEngine && !engine.supportsCoreCheck) {
      if (targetVersion != null) {
        throw StateError('iOS 当前无法调用内核校验，不能自动迁移');
      }
      return '仅通过 JSON 结构与引用检查，iOS 当前无法调用内核校验';
    }
    final version = ConfigCompatibility.normalize(await engine.getCoreVersion());
    if (targetVersion != null &&
        ConfigCompatibility.normalize(targetVersion) != version) {
      throw StateError('目标版本与当前内核不一致，请重新打开检查面板');
    }
    final workDir = await _storage.getRuntimeWorkDir();
    await engine.checkConfig(configJson, workDir: workDir);
    return '已通过 ${engine.driverLabel} $version 结构校验，未启动隧道';
  }

  Future<void> deleteProfile(String profileId) async {
    if (_subscriptions.any((s) => s.id == profileId)) {
      await deleteSubscription(profileId);
      return;
    }
    if (_kernelConfigs.any((c) => c.id == profileId)) {
      await deleteKernelConfig(profileId);
    }
  }

  // ---------------------------------------------------------------------------
  // Active Connections Control
  // ---------------------------------------------------------------------------

  Future<void> closeConnection(String id) async {
    await _clashApi?.closeConnection(id);
    _telemetry.replaceConnections(
      _telemetry.connections.where((c) => c.id != id).toList(),
    );
  }

  Future<void> closeAllConnections() async {
    await _clashApi?.closeAllConnections();
    _telemetry.replaceConnections(const []);
  }

  // ---------------------------------------------------------------------------
  // 动态分流规则（Loon / Surge 风格，实时热重载）
  // ---------------------------------------------------------------------------

  /// 动态规则可选择的目标：代理 → 直连 → 拒绝 → 当前生效的策略组。
  ///
  /// 返回的是真实可写入配置的出站 tag（`reject` 是特殊动作值，由对话框
  /// 解释为 reject 动作）。顺序稳定，供策略选择器直接渲染。
  List<String> get availableRoutePolicyTags {
    final tags = <String>[];
    void add(String value) {
      final trimmed = value.trim();
      if (trimmed.isNotEmpty && !tags.contains(trimmed)) tags.add(trimmed);
    }

    add(_settings.effectiveRouteProxyOutboundTag);
    add('direct');
    add('reject');
    for (final group in displayGroups) {
      add(group.name);
    }
    return tags;
  }

  /// 追加 / 更新一批动态路由规则，并立即热重载运行中的内核。
  ///
  /// - 按「匹配条件」去重：同一条件只保留一条；目标或动作不同时原地更新，
  ///   因此重复添加同一条规则不会让列表膨胀。
  /// - [prepend] 为 true 时插入列表最前（Loon / Surge 的置顶语义）；混合
  ///   模式下 `config_policy._overlayRoute` 会把它排在配置文件规则之前。
  /// - 目标出站 / rule_set 必须在当前生效配置里真实存在，否则丢弃该条，
  ///   避免写出悬空引用让内核 start 失败。
  /// - 传入 [closeConnectionId] 且隧道已连接时，热重载后立即断开该连接，
  ///   让它在新规则下重新建立。
  Future<DynamicRuleAddResult> addDynamicRouteRules(
    List<RouteRule> rules, {
    bool prepend = true,
    String? closeConnectionId,
  }) async {
    final working = List<RouteRule>.from(_settings.routeRules);
    if (rules.isEmpty) {
      return DynamicRuleAddResult(
        added: 0,
        updated: 0,
        skipped: 0,
        total: working.length,
      );
    }

    // 一次性收集当前配置里真实存在的目标，避免逐条规则重复合成策略组。
    final knownOutbounds = <String>{'proxy', 'direct'};
    for (final node in activeNodes) {
      knownOutbounds.add(node.tag);
    }
    for (final group in displayGroups) {
      knownOutbounds.add(group.name);
      knownOutbounds.addAll(group.all);
    }
    final knownRuleSets = availableRuleSetTags.toSet();

    final indexByKey = <String, int>{};
    for (var i = 0; i < working.length; i++) {
      indexByKey.putIfAbsent(dynamicRuleMatchKey(working[i]), () => i);
    }
    final usedIds = <String>{for (final rule in working) rule.id};
    var sequence = 0;

    String uniqueId(String preferred) {
      var id = preferred.trim();
      if (!id.startsWith('dyn-')) {
        id = 'dyn-${DateTime.now().microsecondsSinceEpoch}-${sequence++}';
      }
      var candidate = id;
      var suffix = 1;
      while (usedIds.contains(candidate)) {
        candidate = '$id-$suffix';
        suffix++;
      }
      usedIds.add(candidate);
      return candidate;
    }

    RouteRule? sanitize(RouteRule rule) {
      var sanitized = rule;
      if (rule.ruleSets.isNotEmpty) {
        sanitized = sanitized.copyWith(
          ruleSets: rule.ruleSets.where(knownRuleSets.contains).toList(),
        );
        // rule_set 全被过滤且没有其他匹配条件时，规则会退化成「匹配全部」。
        if (sanitized.ruleSets.isEmpty &&
            dynamicRuleMatchKey(sanitized) == '{}') {
          return null;
        }
      }
      if (sanitized.effectiveAction == RouteRuleAction.route) {
        final outbound = sanitized.outbound;
        if (outbound != null &&
            outbound.isNotEmpty &&
            !knownOutbounds.contains(outbound)) {
          return null;
        }
      }
      return sanitized;
    }

    final additions = <RouteRule>[];
    var updated = 0;
    var skipped = 0;
    for (final incoming in rules) {
      final sanitized = sanitize(incoming);
      if (sanitized == null) {
        skipped++;
        continue;
      }
      final key = dynamicRuleMatchKey(sanitized);
      final existingIndex = indexByKey[key];
      if (existingIndex != null) {
        final existing = working[existingIndex];
        final sameTarget =
            existing.action == sanitized.action &&
            existing.outbound == sanitized.outbound &&
            existing.rejectMethod == sanitized.rejectMethod;
        if (sameTarget) {
          skipped++;
          continue;
        }
        // 更新目标时保留原规则 id；如果原规则来自导入配置（不是 dyn-），
        // 换成 dyn- id 让它在混合模式下获得置顶优先级。
        final replacementId = existing.id.startsWith('dyn-')
            ? existing.id
            : uniqueId(sanitized.id);
        working[existingIndex] = sanitized.copyWith(id: replacementId);
        updated++;
        continue;
      }
      additions.add(sanitized.copyWith(id: uniqueId(sanitized.id)));
    }

    if (additions.isNotEmpty) {
      if (prepend) {
        working.insertAll(0, additions);
      } else {
        working.addAll(additions);
      }
    }

    if (additions.isNotEmpty || updated > 0) {
      await updateSettings(
        _settings.copyWith(routeRules: working),
        reloadCore: true,
      );
      if (closeConnectionId != null && closeConnectionId.trim().isNotEmpty) {
        if (isConnected) {
          await closeConnection(closeConnectionId);
        }
      }
    }

    return DynamicRuleAddResult(
      added: additions.length,
      updated: updated,
      skipped: skipped,
      total: working.length,
    );
  }

  /// 测试钩子：直接注入一次流量采样，验证「值未变不通知」。
  @visibleForTesting
  void debugRecordTrafficSample(int upBps, int downBps) =>
      _telemetry.recordTrafficSample(upBps, downBps);

  /// 测试钩子：启动/停止轮询，验证重入守卫与代号失效。
  @visibleForTesting
  void debugStartTelemetryPolling() => _startTelemetryPolling(null);

  @visibleForTesting
  void debugStopTelemetryPolling() => _stopTelemetryPolling();

  @visibleForTesting
  bool get debugIsTelemetryPolling => _telemetryTimer != null;

  @visibleForTesting
  int get debugTelemetryGeneration => _telemetryGeneration;

  /// 测试钩子：清空内存中的内核配置列表，模拟 `activeKernelConfig == null` 场景。
  @visibleForTesting
  void debugClearKernelConfigs() {
    _kernelConfigs = const <KernelConfig>[];
    _kernelConfigsVersion++;
    _activeKernelConfigId = '';
    _invalidateGroupCaches();
    _syncProjectedSettings();
  }

  /// 测试钩子：走统一日志入口追加一行，验证日志不触发 AppController 通知。
  @visibleForTesting
  void debugAppendLog(
    String message, {
    String level = 'info',
    String source = 'meridian',
  }) => _pushAppLog(level, message, source: source);

  @override
  void dispose() {
    _stopTelemetryPolling();
    _stopWatchdog();
    _clashApi?.closeStreams();
    if (_tunHelperActive) {
      _storage.getRuntimeWorkDir().then((dir) {
        if (Platform.isWindows) {
          return _windowsTunHelper.stop(dir).catchError((_) {});
        }
        return _macosTunHelper.stop(dir).catchError((_) {});
      });
    }
    unawaited(_substore.dispose());
    templateConfig.dispose();
    _storage.close();
    _telemetry.dispose();
    _coreLogs.dispose();
    _nodeLatency.dispose();
    _darkMode.dispose();
    _visualStyle.dispose();
    _glassBackdrop.dispose();
    super.dispose();
  }
}

/// 动态规则添加结果：用于对话框 / SnackBar 反馈。
class DynamicRuleAddResult {
  const DynamicRuleAddResult({
    required this.added,
    required this.updated,
    required this.skipped,
    required this.total,
  });

  /// 新增条数。
  final int added;

  /// 同条件更新目标的条数。
  final int updated;

  /// 已存在（完全重复）或因目标不存在被丢弃的条数。
  final int skipped;

  /// 添加后规则列表的总条数。
  final int total;

  bool get changed => added > 0 || updated > 0;
}
