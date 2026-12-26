import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/config_generator_recipe.dart';
import 'package:meridian/core/models/kernel_config.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/models/strategy_group_config.dart';
import 'package:meridian/core/models/subscription.dart';
import 'package:meridian/core/storage/sqlite_config_store.dart';
import 'package:meridian/core/storage/storage_migrator.dart';
import 'package:meridian/core/storage/storage_service.dart';

void main() {
  group('StorageMigrator in-memory migration', () {
    test('splits legacy settings, extracts nodes from raw-JSON subscription, and keeps raw active to prevent disconnect', () {
      const legacyRawSubJson = '''
      {
        "outbounds": [
          {"type": "selector", "tag": "Select", "outbounds": ["HK-1", "direct"]},
          {"type": "trojan", "tag": "HK-1", "server": "hk.example.com", "server_port": 443, "password": "pw"},
          {"type": "direct", "tag": "direct"}
        ],
        "route": {"final": "Select"}
      }
      ''';

      final legacySettings = AppSettings(
        darkMode: true,
        mixedPort: 17890,
        clashApiPort: 19095,
        tunEnabled: true,
        logLevel: 'debug',
        remoteDns: 'https://8.8.8.8/dns-query',
        customStrategyGroups: const <CustomStrategyGroup>[
          CustomStrategyGroup(
            id: 'sg-1',
            tag: 'MyGroup',
            filterKeywords: ['HK'],
          ),
        ],
      );

      final legacyProfiles = <ProfileEntry>[
        ProfileEntry(
          id: 'sub-raw',
          name: '机场全量 JSON 订阅',
          kind: ProfileKind.subscription,
          updatedAt: DateTime(2026, 12, 1),
          subscriptionUrl: 'https://airport.example/singbox.json',
          rawSingBoxJson: legacyRawSubJson,
          selectedOutboundsByGroup: const {'Select': 'HK-1'},
          autoUpdateEnabled: true,
          autoUpdateHours: 12,
        ),
        ProfileEntry(
          id: 'local-nodes',
          name: '自建节点组',
          kind: ProfileKind.localConfig,
          updatedAt: DateTime(2026, 12, 2),
          nodes: const <ProxyNode>[
            ProxyNode(
              tag: 'Self-Node',
              protocol: 'vless',
              server: 'self.example.com',
              serverPort: 443,
              outboundConfig: {
                'type': 'vless',
                'tag': 'Self-Node',
                'server': 'self.example.com',
                'server_port': 443,
                'uuid': '11111111-1111-1111-1111-111111111111',
              },
            ),
          ],
        ),
      ];

      final legacyRecipes = <ConfigGeneratorRecipe>[
        ...ConfigGeneratorCatalog.builtIns,
        const ConfigGeneratorRecipe(
          id: 'user-recipe-1',
          name: '公司专用方案',
          isBuiltIn: false,
          profileIds: ['sub-raw'],
          blockAds: true,
        ),
      ];

      final result = const StorageMigrator().migrateInMemory(
        legacySettings: legacySettings,
        legacyProfiles: legacyProfiles,
        legacyActiveProfileId: 'sub-raw',
        legacyRecipes: legacyRecipes,
      );

      // 1. Settings split cleanly into preferences + runtime
      expect(result.settingsBundle.preferences.darkMode, isTrue);
      expect(result.settingsBundle.runtime.mixedPort, 17890);
      expect(result.settingsBundle.runtime.clashApiPort, 19095);
      expect(result.settingsBundle.runtime.tunEnabled, isTrue);
      expect(result.settingsBundle.runtime.logLevel, 'debug');

      // 2. Subscriptions: remote sub extracted pure nodes + local node group preserved
      expect(result.subscriptions, hasLength(2));
      final migratedSub = result.subscriptions.firstWhere(
        (s) => s.id == 'sub-raw',
      );
      expect(migratedSub.kind, SubscriptionKind.remoteUrl);
      expect(migratedSub.nodes, hasLength(1));
      expect(migratedSub.nodes.first.tag, 'HK-1');
      expect(migratedSub.autoUpdateEnabled, isTrue);
      expect(migratedSub.autoUpdateHours, 12);

      // 3. Anti-disconnect fallback: active raw-JSON subscription stays active as RawKernelConfig
      expect(result.activeKernelConfigId, 'migrated-raw-sub-raw');
      final rawConfig = result.kernelConfigs.firstWhere(
        (c) => c.id == 'migrated-raw-sub-raw',
      );
      expect(rawConfig.mode, KernelConfigMode.rawPassthrough);
      expect(rawConfig.raw.sourceUrl, 'https://airport.example/singbox.json');
      expect(rawConfig.selectedOutboundsByGroup['Select'], 'HK-1');

      // 4. Legacy DNS/route settings migrated into a managed default config
      final defaultManaged = result.kernelConfigs.firstWhere(
        (c) => c.id == 'migrated-default-managed',
      );
      expect(defaultManaged.managed.dns.remoteUpstream, 'https://8.8.8.8/dns-query');
      expect(defaultManaged.managed.strategyGroups.customGroups, hasLength(1));
      expect(
        defaultManaged.managed.strategyGroups.customGroups.first.tag,
        'MyGroup',
      );

      // 5. User custom recipe migrated cleanly
      final migratedRecipe = result.kernelConfigs.firstWhere(
        (c) => c.id == 'user-recipe-1',
      );
      expect(migratedRecipe.mode, KernelConfigMode.managed);
      expect(
        migratedRecipe.managed.nodeSource.bindingMode,
        SubscriptionBindingMode.selected,
      );
      expect(migratedRecipe.managed.nodeSource.subscriptionIds, ['sub-raw']);
      expect(migratedRecipe.managed.route.blockAds, isTrue);
    });
  });

  group('StorageService 3-layer disk migration & idempotency', () {
    late Directory tempDir;
    late StorageService storage;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('meridian-migrate-test-');
      storage = StorageService(overrideBaseDir: tempDir.path);
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('migrates legacy files once, keeps legacy files untouched, and is idempotent', () async {
      // Seed legacy files on disk
      await File('${tempDir.path}/settings.json').writeAsString(
        jsonEncode(const AppSettings(darkMode: true, mixedPort: 8899).toJson()),
      );
      await File('${tempDir.path}/profiles.json').writeAsString(
        jsonEncode([
          ProfileEntry(
            id: 'p1',
            name: '机场一',
            kind: ProfileKind.subscription,
            updatedAt: DateTime(2026, 12, 1),
            subscriptionUrl: 'https://example.com/sub',
            nodes: const <ProxyNode>[
              ProxyNode(
                tag: 'HK-01',
                protocol: 'trojan',
                server: 'hk.example.com',
                serverPort: 443,
                outboundConfig: {
                  'type': 'trojan',
                  'tag': 'HK-01',
                  'server': 'hk.example.com',
                  'server_port': 443,
                  'password': 'pw',
                },
              ),
            ],
          ).toJson(),
        ]),
      );
      await File('${tempDir.path}/active_profile.txt').writeAsString('p1');

      // First load triggers automatic migration
      final subs = await storage.loadSubscriptions();
      final configsLoaded = await storage.loadKernelConfigs();
      final bundle = await storage.loadAppSettingsBundle();

      expect(subs, hasLength(1));
      expect(subs.first.id, 'p1');
      expect(bundle.preferences.darkMode, isTrue);
      expect(bundle.runtime.mixedPort, 8899);
      expect(configsLoaded.configs.isNotEmpty, isTrue);
      expect(
        configsLoaded.activeConfigId,
        KernelConfigCatalog.ruleLiteId,
      );

      // Legacy files remain intact as backup
      expect(File('${tempDir.path}/profiles.json').existsSync(), isTrue);
      expect(File('${tempDir.path}/settings.json').existsSync(), isTrue);

      // SQLite database exists on disk and holds the migrated 3-layer rows
      expect(File('${tempDir.path}/$kDatabaseFileName').existsSync(), isTrue);
      final store = SqliteConfigStore.inDirectory(tempDir.path);
      expect(store.hasSubscriptions(), isTrue);
      expect(store.loadSubscriptions().map((s) => s.id).toList(), ['p1']);
      expect(store.hasKernelConfigs(), isTrue);
      expect(
        store.getMeta(SqliteConfigStore.metaActiveKernelConfigId),
        KernelConfigCatalog.ruleLiteId,
      );
      expect(store.getMeta(SqliteConfigStore.metaJsonMigratedAt), isNotNull);
      expect(store.loadAppSettingsBundle()?.preferences.darkMode, isTrue);
      expect(store.loadAppSettingsBundle()?.runtime.mixedPort, 8899);

      // Second migration check is a no-op (idempotent)
      final secondRun = await storage.ensureMigratedIfNeeded();
      expect(secondRun, isNull);
    });
  });
}
