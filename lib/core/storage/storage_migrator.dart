import 'dart:convert';
import 'dart:io';

import '../models/app_preferences.dart';
import '../models/app_settings.dart';
import '../models/app_settings_bundle.dart';
import '../models/config_generator_recipe.dart';
import '../models/device_runtime_settings.dart';
import '../models/kernel_config.dart';
import '../models/profile_entry.dart';
import '../models/proxy_node.dart';
import '../models/subscription.dart';
import '../parser/share_uri_parser.dart';

/// 存量数据迁移结果快照（纯数据，便于测试与审计）。
class StorageMigrationResult {
  const StorageMigrationResult({
    required this.migrated,
    required this.subscriptions,
    required this.kernelConfigs,
    required this.activeKernelConfigId,
    required this.settingsBundle,
    this.notes = const <String>[],
  });

  final bool migrated;
  final List<Subscription> subscriptions;
  final List<KernelConfig> kernelConfigs;
  final String activeKernelConfigId;
  final AppSettingsBundle settingsBundle;
  final List<String> notes;
}

/// 首次启动存量无损迁移器。
///
/// 当新三层文件（`subscriptions.json` 与 `kernel_configs.json`）尚未生成且存在
/// 旧版文件（`profiles.json` / `settings.json` / `generator_recipes.json`）时，
/// 一次性把旧数据无损映射为新架构文件，并**保留旧文件原样不删除**作为天然回退备份。
class StorageMigrator {
  const StorageMigrator();

  static const String subscriptionsFileName = 'subscriptions.json';
  static const String kernelConfigsFileName = 'kernel_configs.json';
  static const String appSettingsFileName = 'app_settings.json';

  static const String legacyProfilesFileName = 'profiles.json';
  static const String legacySettingsFileName = 'settings.json';
  static const String legacyActiveProfileFileName = 'active_profile.txt';
  static const String legacyRecipesFileName = 'generator_recipes.json';

  /// 纯内存迁移逻辑，不依赖磁盘，便于完整单测覆盖各种边界场景。
  StorageMigrationResult migrateInMemory({
    required AppSettings legacySettings,
    required List<ProfileEntry> legacyProfiles,
    required String? legacyActiveProfileId,
    required List<ConfigGeneratorRecipe> legacyRecipes,
    DateTime? now,
  }) {
    final timestamp = now ?? DateTime.now();
    final notes = <String>[];

    // 1. 拆分旧 AppSettings -> AppPreferences + DeviceRuntimeSettings。
    final settingsBundle = AppSettingsBundle(
      preferences: AppPreferences.fromLegacyAppSettings(legacySettings),
      runtime: DeviceRuntimeSettings.fromLegacyAppSettings(legacySettings),
    );

    // 2. 迁移旧 ProfileEntry -> Subscription（纯节点）与可选的 RawKernelConfig。
    final subscriptions = <Subscription>[];
    final kernelConfigs = <KernelConfig>[];
    final migratedConfigIdByLegacyProfileId = <String, String>{};
    final legacySelectedByGroup = <String, String>{};

    for (final profile in legacyProfiles) {
      if (profile.id == legacyActiveProfileId) {
        legacySelectedByGroup.addAll(profile.selectedOutboundsByGroup);
        if (profile.selectedOutboundTag.isNotEmpty) {
          legacySelectedByGroup.putIfAbsent(
            'proxy',
            () => profile.selectedOutboundTag,
          );
          legacySelectedByGroup.putIfAbsent(
            'connect',
            () => profile.selectedOutboundTag,
          );
        }
      }

      if (profile.kind == ProfileKind.subscription) {
        final extractedNodes = profile.nodes.isNotEmpty
            ? profile.nodes
            : (profile.hasRawJson
                  ? ShareUriParser.parseNodesOnly(profile.rawSingBoxJson!)
                  : const <ProxyNode>[]);
        subscriptions.add(
          Subscription(
            id: profile.id,
            name: profile.name,
            kind: SubscriptionKind.remoteUrl,
            enabled: true,
            updatedAt: profile.updatedAt,
            subscriptionUrl: profile.subscriptionUrl,
            nodes: extractedNodes,
            quota: profile.quota,
            autoUpdateHours: profile.autoUpdateHours,
            autoUpdateEnabled: profile.autoUpdateEnabled,
            updateOnStartup: profile.updateOnStartup,
          ),
        );

        // 防断网兜底：若旧远程订阅本身携带完整 sing-box JSON，在抽取节点进订阅的
        // 同时额外迁出一条对应的原生直通配置，若它是原激活项则保持激活。
        if (profile.hasRawJson) {
          final rawConfigId = 'migrated-raw-${profile.id}';
          kernelConfigs.add(
            KernelConfig(
              id: rawConfigId,
              name: '${profile.name}（原配置直通）',
              description: '由旧版完整 JSON 订阅自动迁移，保留原有分流与 DNS 规则。',
              isBuiltIn: false,
              mode: KernelConfigMode.rawPassthrough,
              scenario: KernelConfigScenario.custom,
              updatedAt: profile.updatedAt,
              selectedOutboundsByGroup: _extractSavedSelections(profile),
              raw: RawKernelSpec(
                rawJson: profile.rawSingBoxJson!,
                sourceUrl: profile.subscriptionUrl,
                takeoverLocalInbounds: true,
              ),
            ),
          );
          migratedConfigIdByLegacyProfileId[profile.id] = rawConfigId;
          notes.add('已将含完整 JSON 的订阅「${profile.name}」拆分为节点订阅与原生直通配置副本。');
        }
        continue;
      }

      if (profile.hasRawJson) {
        // 旧本地完整 JSON 配置 -> 原生直通配置
        final rawConfigId = 'migrated-raw-${profile.id}';
        kernelConfigs.add(
          KernelConfig(
            id: rawConfigId,
            name: profile.name,
            description: '由旧版原生 sing-box JSON 配置自动迁移。',
            isBuiltIn: false,
            mode: KernelConfigMode.rawPassthrough,
            scenario: KernelConfigScenario.custom,
            updatedAt: profile.updatedAt,
            selectedOutboundsByGroup: _extractSavedSelections(profile),
            raw: RawKernelSpec(
              rawJson: profile.rawSingBoxJson!,
              sourceUrl: profile.subscriptionUrl,
              takeoverLocalInbounds: true,
            ),
          ),
        );
        migratedConfigIdByLegacyProfileId[profile.id] = rawConfigId;
        notes.add('已将本地完整 JSON 配置「${profile.name}」迁移为原生直通配置。');
        continue;
      }

      // 纯节点本地组 / 内置示例节点组 -> 本地节点订阅
      subscriptions.add(
        Subscription(
          id: profile.id,
          name: profile.name,
          kind: profile.kind == ProfileKind.builtIn
              ? SubscriptionKind.builtIn
              : SubscriptionKind.localNodes,
          enabled: true,
          updatedAt: profile.updatedAt,
          nodes: profile.nodes,
          quota: profile.quota,
        ),
      );
    }

    // 3. 将旧 AppSettings 中的 DNS / 路由 / 自定义策略组迁入「我的默认配置」。
    final defaultMigratedId = 'migrated-default-managed';
    final hasCustomDnsOrRoute =
        legacySettings.customStrategyGroups.isNotEmpty ||
        legacySettings.customDnsServers.isNotEmpty ||
        legacySettings.routeRuleSets.isNotEmpty ||
        legacySettings.routeFinal != 'proxy' ||
        !legacySettings.bypassLanAndChina ||
        !legacySettings.dnsEnabled ||
        legacySettings.remoteDns != 'https://1.1.1.1/dns-query' ||
        legacySettings.directDns != '223.5.5.5';

    String fallbackManagedActiveId = KernelConfigCatalog.defaultManagedId;
    if (hasCustomDnsOrRoute) {
      kernelConfigs.insert(
        0,
        KernelConfig.fromLegacyAppSettings(
          legacySettings,
          id: defaultMigratedId,
          selectedOutboundsByGroup: legacySelectedByGroup,
          updatedAt: timestamp,
        ),
      );
      fallbackManagedActiveId = defaultMigratedId;
      notes.add('已将旧版路由与 DNS 设置迁移至「我的默认配置」。');
    }

    // 4. 合并内置方案与旧版用户自定义 ConfigGeneratorRecipe。
    final existingIds = kernelConfigs.map((c) => c.id).toSet();
    for (final builtIn in KernelConfigCatalog.builtIns(timestamp: timestamp)) {
      if (!existingIds.add(builtIn.id)) continue;
      final withSelection =
          builtIn.id == KernelConfigCatalog.defaultManagedId &&
              !hasCustomDnsOrRoute
          ? builtIn.copyWith(selectedOutboundsByGroup: legacySelectedByGroup)
          : builtIn;
      kernelConfigs.add(withSelection);
    }

    for (final recipe in legacyRecipes) {
      if (recipe.isBuiltIn) continue;
      final converted = KernelConfig.fromLegacyRecipe(
        recipe,
        updatedAt: timestamp,
      );
      if (existingIds.add(converted.id)) {
        kernelConfigs.add(converted);
        notes.add('已迁移自定义配置方案「${recipe.name}」。');
      }
    }

    // 5. 确定激活内核配置 ID：旧激活项若有对应原生直通配置则继续激活，防断网。
    final activeId =
        (legacyActiveProfileId != null &&
            migratedConfigIdByLegacyProfileId.containsKey(
              legacyActiveProfileId,
            ))
        ? migratedConfigIdByLegacyProfileId[legacyActiveProfileId]!
        : fallbackManagedActiveId;

    return StorageMigrationResult(
      migrated: true,
      subscriptions: subscriptions,
      kernelConfigs: kernelConfigs,
      activeKernelConfigId: activeId,
      settingsBundle: settingsBundle,
      notes: notes,
    );
  }

  /// 检查磁盘目录：仅当新文件不存在且旧文件存在时执行迁移（幂等）。
  Future<StorageMigrationResult?> migrateDirectoryIfNeeded(
    String baseDir,
  ) async {
    final sep = Platform.pathSeparator;
    final subsFile = File('$baseDir$sep$subscriptionsFileName');
    final configsFile = File('$baseDir$sep$kernelConfigsFileName');
    if (subsFile.existsSync() || configsFile.existsSync()) {
      return null;
    }

    final legacyProfilesFile = File('$baseDir$sep$legacyProfilesFileName');
    final legacySettingsFile = File('$baseDir$sep$legacySettingsFileName');
    final legacyRecipesFile = File('$baseDir$sep$legacyRecipesFileName');
    final legacyActiveFile = File('$baseDir$sep$legacyActiveProfileFileName');

    final hasLegacy =
        legacyProfilesFile.existsSync() ||
        legacySettingsFile.existsSync() ||
        legacyRecipesFile.existsSync();
    if (!hasLegacy) {
      return null;
    }

    var legacySettings = const AppSettings();
    if (legacySettingsFile.existsSync()) {
      try {
        final decoded = jsonDecode(await legacySettingsFile.readAsString());
        if (decoded is Map) {
          legacySettings = AppSettings.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      } catch (_) {}
    }

    var legacyProfiles = const <ProfileEntry>[];
    if (legacyProfilesFile.existsSync()) {
      try {
        final decoded = jsonDecode(await legacyProfilesFile.readAsString());
        if (decoded is List) {
          legacyProfiles = decoded
              .whereType<Map>()
              .map(
                (item) => ProfileEntry.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList();
        }
      } catch (_) {}
    }

    String? legacyActiveId;
    if (legacyActiveFile.existsSync()) {
      try {
        final raw = (await legacyActiveFile.readAsString()).trim();
        if (raw.isNotEmpty) legacyActiveId = raw;
      } catch (_) {}
    }

    var legacyRecipes = const <ConfigGeneratorRecipe>[];
    if (legacyRecipesFile.existsSync()) {
      try {
        final decoded = jsonDecode(await legacyRecipesFile.readAsString());
        if (decoded is List) {
          legacyRecipes = decoded
              .whereType<Map>()
              .map(
                (item) => ConfigGeneratorRecipe.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList();
        }
      } catch (_) {}
    }

    return migrateInMemory(
      legacySettings: legacySettings,
      legacyProfiles: legacyProfiles,
      legacyActiveProfileId: legacyActiveId,
      legacyRecipes: legacyRecipes,
    );
  }

  Map<String, String> _extractSavedSelections(ProfileEntry profile) {
    final map = Map<String, String>.from(profile.selectedOutboundsByGroup);
    if (profile.selectedOutboundTag.isNotEmpty) {
      map.putIfAbsent('proxy', () => profile.selectedOutboundTag);
      map.putIfAbsent('connect', () => profile.selectedOutboundTag);
    }
    return map;
  }
}
