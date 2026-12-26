import 'app_settings.dart';
import 'dashboard_layout.dart';
import 'dns_route_options.dart';

/// 纯客户端软件偏好设置，与 sing-box 配置 schema 完全解耦。
class AppPreferences {
  const AppPreferences({
    this.darkMode = false,
    this.visualStyle = AppVisualStyle.material3,
    this.glassBackdrop = LiquidGlassBackdrop.aurora,
    this.launchAtStartup = false,
    this.minimizeToTrayOnClose = false,
    this.restoreSystemProxyOnExit = true,
    this.systemProxyEnabled = false,
    this.enginePreference = EngineDriverPreference.auto,
    this.externalBinaryPath = '',
    this.customLibraryPath = '',
    this.coreRepo = '',
    this.coreDownloadViaProxy = false,
    this.coreDownloadMirrorPrefix = '',
    this.latencyTestUrl = 'https://www.gstatic.com/generate_204',
    this.latencyTimeoutMs = 5000,
    this.substoreEnabled = false,
    this.substorePort = 3001,
    this.substoreAutoStart = false,
    this.substoreDataDir = '',
    this.substoreNodeBinary = '',
    this.substoreRemoteUrl = '',
    this.substoreRemoteUseOfficialUi = false,
    this.ruleSetHubTemplate = AppSettings.defaultRuleSetHubTemplate,
    this.ruleSetSources = const <RuleSetSource>[],
    this.ruleSetDownloadViaProxy = false,
    this.routeRuleSets = const <RouteRuleSetEntry>[],
    this.strategyGroupIcons = const <String, String>{},
    this.strategyGroupOrder = const <String>[],
    this.dashboardTiles = const <DashboardTileConfig>[],
    this.gridViewModes = const <String, bool>{},
  });

  final bool darkMode;
  final AppVisualStyle visualStyle;
  final LiquidGlassBackdrop glassBackdrop;
  final bool launchAtStartup;
  final bool minimizeToTrayOnClose;
  final bool restoreSystemProxyOnExit;
  final bool systemProxyEnabled;
  final EngineDriverPreference enginePreference;
  final String externalBinaryPath;
  final String customLibraryPath;
  final String coreRepo;
  final bool coreDownloadViaProxy;
  final String coreDownloadMirrorPrefix;
  final String latencyTestUrl;
  final int latencyTimeoutMs;
  final bool substoreEnabled;
  final int substorePort;
  final bool substoreAutoStart;
  final String substoreDataDir;
  final String substoreNodeBinary;
  final String substoreRemoteUrl;
  final bool substoreRemoteUseOfficialUi;
  final String ruleSetHubTemplate;
  final List<RuleSetSource> ruleSetSources;
  final bool ruleSetDownloadViaProxy;
  final List<RouteRuleSetEntry> routeRuleSets;

  /// 用户为任意策略组设置的自定义图标 key（groupTag -> iconKey）。
  final Map<String, String> strategyGroupIcons;

  /// 用户自定义策略组显示顺序（空列表表示保留默认顺序）。
  final List<String> strategyGroupOrder;

  /// 用户自定义控制台磁贴布局（空列表表示使用默认 Bento 布局）。
  final List<DashboardTileConfig> dashboardTiles;

  /// 各列表页面的网格视图开关状态（pageKey -> isGridView）。
  final Map<String, bool> gridViewModes;

  AppPreferences copyWith({
    bool? darkMode,
    AppVisualStyle? visualStyle,
    LiquidGlassBackdrop? glassBackdrop,
    bool? launchAtStartup,
    bool? minimizeToTrayOnClose,
    bool? restoreSystemProxyOnExit,
    bool? systemProxyEnabled,
    EngineDriverPreference? enginePreference,
    String? externalBinaryPath,
    String? customLibraryPath,
    String? coreRepo,
    bool? coreDownloadViaProxy,
    String? coreDownloadMirrorPrefix,
    String? latencyTestUrl,
    int? latencyTimeoutMs,
    bool? substoreEnabled,
    int? substorePort,
    bool? substoreAutoStart,
    String? substoreDataDir,
    String? substoreNodeBinary,
    String? substoreRemoteUrl,
    bool? substoreRemoteUseOfficialUi,
    String? ruleSetHubTemplate,
    List<RuleSetSource>? ruleSetSources,
    bool? ruleSetDownloadViaProxy,
    List<RouteRuleSetEntry>? routeRuleSets,
    Map<String, String>? strategyGroupIcons,
    List<String>? strategyGroupOrder,
    List<DashboardTileConfig>? dashboardTiles,
    Map<String, bool>? gridViewModes,
  }) {
    return AppPreferences(
      darkMode: darkMode ?? this.darkMode,
      visualStyle: visualStyle ?? this.visualStyle,
      glassBackdrop: glassBackdrop ?? this.glassBackdrop,
      launchAtStartup: launchAtStartup ?? this.launchAtStartup,
      minimizeToTrayOnClose:
          minimizeToTrayOnClose ?? this.minimizeToTrayOnClose,
      restoreSystemProxyOnExit:
          restoreSystemProxyOnExit ?? this.restoreSystemProxyOnExit,
      systemProxyEnabled: systemProxyEnabled ?? this.systemProxyEnabled,
      enginePreference: enginePreference ?? this.enginePreference,
      externalBinaryPath: externalBinaryPath ?? this.externalBinaryPath,
      customLibraryPath: customLibraryPath ?? this.customLibraryPath,
      coreRepo: coreRepo ?? this.coreRepo,
      coreDownloadViaProxy: coreDownloadViaProxy ?? this.coreDownloadViaProxy,
      coreDownloadMirrorPrefix:
          coreDownloadMirrorPrefix ?? this.coreDownloadMirrorPrefix,
      latencyTestUrl: latencyTestUrl ?? this.latencyTestUrl,
      latencyTimeoutMs: latencyTimeoutMs ?? this.latencyTimeoutMs,
      substoreEnabled: substoreEnabled ?? this.substoreEnabled,
      substorePort: substorePort ?? this.substorePort,
      substoreAutoStart: substoreAutoStart ?? this.substoreAutoStart,
      substoreDataDir: substoreDataDir ?? this.substoreDataDir,
      substoreNodeBinary: substoreNodeBinary ?? this.substoreNodeBinary,
      substoreRemoteUrl: substoreRemoteUrl ?? this.substoreRemoteUrl,
      substoreRemoteUseOfficialUi:
          substoreRemoteUseOfficialUi ?? this.substoreRemoteUseOfficialUi,
      ruleSetHubTemplate: ruleSetHubTemplate ?? this.ruleSetHubTemplate,
      ruleSetSources: ruleSetSources ?? this.ruleSetSources,
      ruleSetDownloadViaProxy:
          ruleSetDownloadViaProxy ?? this.ruleSetDownloadViaProxy,
      routeRuleSets: routeRuleSets ?? this.routeRuleSets,
      strategyGroupIcons: strategyGroupIcons ?? this.strategyGroupIcons,
      strategyGroupOrder: strategyGroupOrder ?? this.strategyGroupOrder,
      dashboardTiles: dashboardTiles ?? this.dashboardTiles,
      gridViewModes: gridViewModes ?? this.gridViewModes,
    );
  }

  Map<String, dynamic> toJson() => {
    'darkMode': darkMode,
    'visualStyle': visualStyle.id,
    'glassBackdrop': glassBackdrop.id,
    'launchAtStartup': launchAtStartup,
    'minimizeToTrayOnClose': minimizeToTrayOnClose,
    'restoreSystemProxyOnExit': restoreSystemProxyOnExit,
    'systemProxyEnabled': systemProxyEnabled,
    'enginePreference': enginePreference.id,
    'externalBinaryPath': externalBinaryPath,
    'customLibraryPath': customLibraryPath,
    'coreRepo': coreRepo,
    'coreDownloadViaProxy': coreDownloadViaProxy,
    'coreDownloadMirrorPrefix': coreDownloadMirrorPrefix,
    'latencyTestUrl': latencyTestUrl,
    'latencyTimeoutMs': latencyTimeoutMs,
    'substoreEnabled': substoreEnabled,
    'substorePort': substorePort,
    'substoreAutoStart': substoreAutoStart,
    'substoreDataDir': substoreDataDir,
    'substoreNodeBinary': substoreNodeBinary,
    'substoreRemoteUrl': substoreRemoteUrl,
    'substoreRemoteUseOfficialUi': substoreRemoteUseOfficialUi,
    'ruleSetHubTemplate': ruleSetHubTemplate,
    'ruleSetSources': ruleSetSources.map((e) => e.toJson()).toList(),
    'ruleSetDownloadViaProxy': ruleSetDownloadViaProxy,
    'routeRuleSets': routeRuleSets.map((e) => e.toJson()).toList(),
    if (strategyGroupIcons.isNotEmpty) 'strategyGroupIcons': strategyGroupIcons,
    if (strategyGroupOrder.isNotEmpty) 'strategyGroupOrder': strategyGroupOrder,
    if (dashboardTiles.isNotEmpty)
      'dashboardTiles': dashboardTiles.map((e) => e.toJson()).toList(),
    if (gridViewModes.isNotEmpty) 'gridViewModes': gridViewModes,
  };

  factory AppPreferences.fromJson(Map<String, dynamic> json) {
    final rawSources = json['ruleSetSources'];
    final sources = rawSources is List
        ? rawSources
              .whereType<Map>()
              .map(
                (item) =>
                    RuleSetSource.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList()
        : const <RuleSetSource>[];
    final rawRuleSets = json['routeRuleSets'];
    final ruleSets = rawRuleSets is List
        ? rawRuleSets
              .whereType<Map>()
              .map(
                (item) => RouteRuleSetEntry.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList()
        : const <RouteRuleSetEntry>[];
    final rawIcons = json['strategyGroupIcons'];
    final groupIcons = <String, String>{};
    if (rawIcons is Map) {
      for (final entry in rawIcons.entries) {
        final k = '${entry.key}'.trim();
        final v = '${entry.value}'.trim();
        if (k.isNotEmpty && v.isNotEmpty) groupIcons[k] = v;
      }
    }
    final rawOrder = json['strategyGroupOrder'];
    final groupOrder = <String>[];
    if (rawOrder is List) {
      final seen = <String>{};
      for (final item in rawOrder) {
        if (item == null) continue;
        final tag = '$item'.trim();
        if (tag.isNotEmpty && seen.add(tag)) groupOrder.add(tag);
      }
    }
    final rawTiles = json['dashboardTiles'];
    final parsedTiles = rawTiles is List
        ? rawTiles
              .map(DashboardTileConfig.fromJson)
              .whereType<DashboardTileConfig>()
              .toList()
        : const <DashboardTileConfig>[];
    final rawGridModes = json['gridViewModes'];
    final gridModes = <String, bool>{};
    if (rawGridModes is Map) {
      for (final entry in rawGridModes.entries) {
        final k = '${entry.key}'.trim();
        final v = entry.value;
        if (k.isNotEmpty && v is bool) gridModes[k] = v;
      }
    }
    return AppPreferences(
      darkMode: (json['darkMode'] as bool?) ?? false,
      visualStyle: AppVisualStyle.fromId(json['visualStyle'] as String?),
      glassBackdrop: LiquidGlassBackdrop.fromId(
        json['glassBackdrop'] as String?,
      ),
      launchAtStartup: (json['launchAtStartup'] as bool?) ?? false,
      minimizeToTrayOnClose: (json['minimizeToTrayOnClose'] as bool?) ?? false,
      restoreSystemProxyOnExit:
          (json['restoreSystemProxyOnExit'] as bool?) ?? true,
      systemProxyEnabled: (json['systemProxyEnabled'] as bool?) ?? false,
      enginePreference: EngineDriverPreference.fromId(
        json['enginePreference'] as String?,
      ),
      externalBinaryPath: (json['externalBinaryPath'] as String?) ?? '',
      customLibraryPath: (json['customLibraryPath'] as String?) ?? '',
      coreRepo: (json['coreRepo'] as String?) ?? '',
      coreDownloadViaProxy: (json['coreDownloadViaProxy'] as bool?) ?? false,
      coreDownloadMirrorPrefix:
          (json['coreDownloadMirrorPrefix'] as String?) ?? '',
      latencyTestUrl:
          (json['latencyTestUrl'] as String?) ??
          'https://www.gstatic.com/generate_204',
      latencyTimeoutMs: (json['latencyTimeoutMs'] as num?)?.toInt() ?? 5000,
      substoreEnabled: (json['substoreEnabled'] as bool?) ?? false,
      substorePort: (json['substorePort'] as num?)?.toInt() ?? 3001,
      substoreAutoStart: (json['substoreAutoStart'] as bool?) ?? false,
      substoreDataDir: (json['substoreDataDir'] as String?) ?? '',
      substoreNodeBinary: (json['substoreNodeBinary'] as String?) ?? '',
      substoreRemoteUrl: (json['substoreRemoteUrl'] as String?) ?? '',
      substoreRemoteUseOfficialUi:
          (json['substoreRemoteUseOfficialUi'] as bool?) ?? false,
      ruleSetHubTemplate:
          (json['ruleSetHubTemplate'] as String?)?.trim().isNotEmpty == true
          ? (json['ruleSetHubTemplate'] as String).trim()
          : AppSettings.defaultRuleSetHubTemplate,
      ruleSetSources: sources,
      ruleSetDownloadViaProxy:
          (json['ruleSetDownloadViaProxy'] as bool?) ?? false,
      routeRuleSets: ruleSets,
      strategyGroupIcons: groupIcons,
      strategyGroupOrder: groupOrder,
      dashboardTiles: parsedTiles,
      gridViewModes: gridModes,
    );
  }

  factory AppPreferences.fromLegacyAppSettings(AppSettings legacy) {
    return AppPreferences(
      darkMode: legacy.darkMode,
      visualStyle: legacy.visualStyle,
      glassBackdrop: legacy.glassBackdrop,
      launchAtStartup: legacy.launchAtStartup,
      minimizeToTrayOnClose: legacy.minimizeToTrayOnClose,
      restoreSystemProxyOnExit: legacy.restoreSystemProxyOnExit,
      systemProxyEnabled: legacy.systemProxyEnabled,
      enginePreference: legacy.enginePreference,
      externalBinaryPath: legacy.externalBinaryPath,
      customLibraryPath: legacy.customLibraryPath,
      coreRepo: legacy.coreRepo,
      coreDownloadViaProxy: legacy.coreDownloadViaProxy,
      coreDownloadMirrorPrefix: legacy.coreDownloadMirrorPrefix,
      latencyTestUrl: legacy.latencyTestUrl,
      latencyTimeoutMs: legacy.latencyTimeoutMs,
      substoreEnabled: legacy.substoreEnabled,
      substorePort: legacy.substorePort,
      substoreAutoStart: legacy.substoreAutoStart,
      substoreDataDir: legacy.substoreDataDir,
      substoreNodeBinary: legacy.substoreNodeBinary,
      substoreRemoteUrl: legacy.substoreRemoteUrl,
      substoreRemoteUseOfficialUi: legacy.substoreRemoteUseOfficialUi,
      ruleSetHubTemplate: legacy.ruleSetHubTemplate,
      ruleSetSources: legacy.ruleSetSources,
      ruleSetDownloadViaProxy: legacy.ruleSetDownloadViaProxy,
      routeRuleSets: legacy.routeRuleSets,
    );
  }
}
