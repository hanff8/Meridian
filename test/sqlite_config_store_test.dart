import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/app_preferences.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/app_settings_bundle.dart';
import 'package:meridian/core/models/config_generator_recipe.dart';
import 'package:meridian/core/models/deploy_settings.dart';
import 'package:meridian/core/models/device_runtime_settings.dart';
import 'package:meridian/core/models/kernel_config.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/models/subscription.dart';
import 'package:meridian/core/storage/sqlite_config_store.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/core/system_proxy/system_proxy_snapshot.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  group('SqliteConfigStore schema & Windows lifecycle', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('meridian-sqlite-test-');
    });

    tearDown(() {
      // 确保没有 WAL/SHM 残余锁，Windows 可直接递归删除。
      final sep = Platform.pathSeparator;
      expect(File('${tempDir.path}$sep$kDatabaseFileName-wal').existsSync(), isFalse);
      expect(File('${tempDir.path}$sep$kDatabaseFileName-shm').existsSync(), isFalse);
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('creates meridian.db with all 8 schema tables, version 1, and DELETE journal mode', () {
      final store = SqliteConfigStore.inDirectory(tempDir.path);
      expect(store.exists, isFalse);
      expect(store.hasAnyData(), isFalse);

      store.ensureSchema();
      expect(store.exists, isTrue);
      expect(store.hasAnyData(), isFalse);
      expect(store.getMeta(SqliteConfigStore.metaSchemaVersion), '1');
      expect(
        store.listTableNames(),
        unorderedEquals(SqliteConfigStore.schemaTableNames),
      );

      final db = sqlite3.open(store.dbPath);
      try {
        final journalRow = db.select('PRAGMA journal_mode;');
        expect(
          (journalRow.first.values.first as String).toLowerCase(),
          'delete',
        );
        final versionRow = db.select('PRAGMA user_version;');
        expect((versionRow.first.values.first as num).toInt(), 1);
      } finally {
        db.close();
      }
    });

    test('round-trips all 8 domains across fresh StorageService instances', () async {
      final writer = StorageService(overrideBaseDir: tempDir.path);

      // 1. app_settings (bundle + legacy coexist without clobbering)
      const bundle = AppSettingsBundle(
        preferences: AppPreferences(
          darkMode: true,
          ruleSetDownloadViaProxy: true,
        ),
        runtime: DeviceRuntimeSettings(
          mixedPort: 17890,
          clashApiPort: 19098,
          tunEnabled: true,
          logLevel: 'warn',
        ),
      );
      const legacySettings = AppSettings(
        darkMode: false,
        mixedPort: 8890,
        logLevel: 'debug',
      );
      await writer.saveAppSettingsBundle(bundle);
      await writer.saveSettings(legacySettings);

      // 2. subscriptions (preserving order)
      final subs = <Subscription>[
        Subscription(
          id: 'sub-b',
          name: '订阅 B',
          kind: SubscriptionKind.remoteUrl,
          enabled: true,
          updatedAt: DateTime.utc(2026, 12, 1, 10, 0),
          subscriptionUrl: 'https://b.example/sub',
          nodes: const <ProxyNode>[
            ProxyNode(
              tag: 'JP-01',
              protocol: 'trojan',
              server: 'jp.example.com',
              serverPort: 443,
              outboundConfig: {
                'type': 'trojan',
                'tag': 'JP-01',
                'server': 'jp.example.com',
                'server_port': 443,
                'password': 'pw',
              },
            ),
          ],
        ),
        Subscription(
          id: 'sub-a',
          name: '订阅 A',
          kind: SubscriptionKind.localNodes,
          enabled: false,
          updatedAt: DateTime.utc(2026, 12, 2, 12, 0),
        ),
      ];
      await writer.saveSubscriptions(subs);

      // 3. kernel_configs + meta.active_kernel_config_id
      final customRaw = KernelConfig(
        id: 'cfg-raw-1',
        name: '直通配置 1',
        isBuiltIn: false,
        mode: KernelConfigMode.rawPassthrough,
        scenario: KernelConfigScenario.custom,
        updatedAt: DateTime.utc(2026, 12, 3),
        raw: const RawKernelSpec(
          rawJson: '{"outbounds":[{"type":"direct","tag":"direct"}]}',
          sourceUrl: 'https://cfg.example/config.json',
        ),
      );
      await writer.saveKernelConfigs(
        [customRaw],
        activeConfigId: customRaw.id,
      );

      // 4. generator_recipes
      final recipes = <ConfigGeneratorRecipe>[
        ...ConfigGeneratorCatalog.builtIns,
        const ConfigGeneratorRecipe(
          id: 'recipe-custom',
          name: '办公室方案',
          isBuiltIn: false,
          mixedPort: 10809,
          blockAds: true,
        ),
      ];
      await writer.saveGeneratorRecipes(recipes);

      // 5. deploy_settings
      final deploy = OpenWrtDeploySettings.fromJson(const <String, dynamic>{
        'host': '10.0.0.1',
        'port': 2222,
        'user': 'admin',
        'password': 'secret-value',
        'remoteConfigPath': '/opt/sing-box/config.json',
      });
      await writer.saveDeploySettings(deploy);

      // 6. system_proxy_journal
      final snapshot = SystemProxySnapshot(
        platform: 'windows',
        data: const <String, dynamic>{'ProxyEnable': 1, 'ProxyServer': '127.0.0.1:7890'},
        capturedAt: DateTime.utc(2026, 12, 4, 8, 30),
        ownedPort: 17890,
      );
      final journal = SystemProxyJournal(dirty: true, snapshot: snapshot);
      await writer.saveSystemProxyJournal(journal);

      // 7. legacy_profiles + 8. meta.active_profile_id
      final profiles = <ProfileEntry>[
        ProfileEntry(
          id: 'legacy-p1',
          name: '旧配置 1',
          kind: ProfileKind.localConfig,
          updatedAt: DateTime.utc(2026, 12, 5),
        ),
      ];
      await writer.saveProfiles(profiles);
      await writer.saveActiveProfileId('legacy-p1');
      writer.close();

      expect(File('${tempDir.path}/$kDatabaseFileName').existsSync(), isTrue);
      // 确认不再生成 JSON 配置文件。
      expect(File('${tempDir.path}/app_settings.json').existsSync(), isFalse);
      expect(File('${tempDir.path}/subscriptions.json').existsSync(), isFalse);
      expect(File('${tempDir.path}/kernel_configs.json').existsSync(), isFalse);
      expect(File('${tempDir.path}/generator_recipes.json').existsSync(), isFalse);
      expect(File('${tempDir.path}/deploy_settings.json').existsSync(), isFalse);
      expect(File('${tempDir.path}/system_proxy_journal.json').existsSync(), isFalse);
      expect(File('${tempDir.path}/profiles.json').existsSync(), isFalse);
      expect(File('${tempDir.path}/settings.json').existsSync(), isFalse);
      expect(File('${tempDir.path}/active_profile.txt').existsSync(), isFalse);

      // 使用全新的 StorageService 实例从磁盘回读全部 8 个域。
      final reader = StorageService(overrideBaseDir: tempDir.path);
      addTearDown(reader.close);

      final loadedBundle = await reader.loadAppSettingsBundle();
      expect(loadedBundle.preferences.darkMode, isTrue);
      expect(loadedBundle.preferences.ruleSetDownloadViaProxy, isTrue);
      expect(loadedBundle.runtime.mixedPort, 17890);
      expect(loadedBundle.runtime.clashApiPort, 19098);
      expect(loadedBundle.runtime.tunEnabled, isTrue);
      expect(loadedBundle.runtime.logLevel, 'warn');

      final loadedLegacy = await reader.loadSettings();
      expect(loadedLegacy.darkMode, isFalse);
      expect(loadedLegacy.mixedPort, 8890);
      expect(loadedLegacy.logLevel, 'debug');

      final loadedSubs = await reader.loadSubscriptions();
      expect(loadedSubs.map((s) => s.id).toList(), ['sub-b', 'sub-a']);
      expect(loadedSubs.first.nodes.single.tag, 'JP-01');
      expect(loadedSubs.last.enabled, isFalse);

      final loadedConfigs = await reader.loadKernelConfigs();
      expect(loadedConfigs.activeConfigId, 'cfg-raw-1');
      expect(loadedConfigs.configs.any((c) => c.id == 'cfg-raw-1'), isTrue);
      final rawLoaded = loadedConfigs.configs.firstWhere((c) => c.id == 'cfg-raw-1');
      expect(rawLoaded.raw.sourceUrl, 'https://cfg.example/config.json');

      final loadedRecipes = await reader.loadGeneratorRecipes();
      final customRecipe = loadedRecipes.firstWhere((r) => r.id == 'recipe-custom');
      expect(customRecipe.name, '办公室方案');
      expect(customRecipe.mixedPort, 10809);
      expect(customRecipe.blockAds, isTrue);

      final loadedDeploy = await reader.loadDeploySettings();
      expect(loadedDeploy.host, '10.0.0.1');
      expect(loadedDeploy.port, 2222);
      expect(loadedDeploy.user, 'admin');
      expect(loadedDeploy.password, 'secret-value');

      final loadedJournal = await reader.loadSystemProxyJournal();
      expect(loadedJournal.dirty, isTrue);
      expect(loadedJournal.snapshot?.platform, 'windows');
      expect(loadedJournal.snapshot?.ownedPort, 17890);
      expect(loadedJournal.snapshot?.data['ProxyServer'], '127.0.0.1:7890');

      final loadedProfiles = await reader.loadProfiles();
      expect(loadedProfiles.map((p) => p.id).toList(), ['legacy-p1']);
      expect(await reader.loadActiveProfileId(), 'legacy-p1');

      final store = SqliteConfigStore.inDirectory(tempDir.path);
      expect(store.hasAnyData(), isTrue);
      expect(store.getMeta(SqliteConfigStore.metaActiveKernelConfigId), 'cfg-raw-1');
      expect(store.getMeta(SqliteConfigStore.metaActiveProfileId), 'legacy-p1');
    });

    test('saving empty subscriptions list persists empty list instead of re-seeding', () async {
      final storage = StorageService(overrideBaseDir: tempDir.path);
      await storage.saveSubscriptions(const <Subscription>[]);
      storage.close();

      final reopened = StorageService(overrideBaseDir: tempDir.path);
      addTearDown(reopened.close);
      expect(await reopened.loadSubscriptions(), isEmpty);
    });

    test('migrates all existing JSON files atomically without deleting originals', () async {
      final sep = Platform.pathSeparator;
      final bundleJson = const AppSettingsBundle(
        preferences: AppPreferences(darkMode: true),
        runtime: DeviceRuntimeSettings(mixedPort: 16666, logLevel: 'error'),
      ).toJson();
      final subsJson = {
        'schemaVersion': 1,
        'subscriptions': [
          Subscription(
            id: 'json-sub-1',
            name: 'JSON 订阅',
            kind: SubscriptionKind.remoteUrl,
            enabled: true,
            updatedAt: DateTime.utc(2026, 11, 1),
            subscriptionUrl: 'https://json.example/sub',
          ).toJson(),
        ],
      };
      final customConfig = KernelConfig(
        id: 'json-cfg-1',
        name: 'JSON 配置',
        isBuiltIn: false,
        mode: KernelConfigMode.rawPassthrough,
        updatedAt: DateTime.utc(2026, 11, 2),
        raw: const RawKernelSpec(rawJson: '{"outbounds":[]}'),
      );
      final configsJson = {
        'schemaVersion': 1,
        'activeConfigId': customConfig.id,
        'configs': [customConfig.toJson()],
      };
      final recipesJson = [
        const ConfigGeneratorRecipe(
          id: 'json-recipe-1',
          name: 'JSON 方案',
          isBuiltIn: false,
          mixedPort: 15555,
        ).toJson(),
      ];
      final deployJson = {
        'host': '192.168.100.1',
        'port': 2200,
        'user': 'root',
        'password': 'pw',
      };
      final journalJson = SystemProxyJournal(
        dirty: true,
        snapshot: SystemProxySnapshot(
          platform: 'windows',
          data: const {'ProxyEnable': 0},
          capturedAt: DateTime.utc(2026, 11, 3),
        ),
      ).toJsonString();
      final profilesJson = [
        ProfileEntry(
          id: 'json-legacy-p1',
          name: '旧 JSON Profile',
          kind: ProfileKind.localConfig,
          updatedAt: DateTime.utc(2026, 11, 4),
        ).toJson(),
      ];
      final settingsJson = const AppSettings(mixedPort: 14444).toJson();

      final files = <String, String>{
        'app_settings.json': jsonEncode(bundleJson),
        'subscriptions.json': jsonEncode(subsJson),
        'kernel_configs.json': jsonEncode(configsJson),
        'generator_recipes.json': jsonEncode(recipesJson),
        'deploy_settings.json': jsonEncode(deployJson),
        'system_proxy_journal.json': journalJson,
        'profiles.json': jsonEncode(profilesJson),
        'settings.json': jsonEncode(settingsJson),
        'active_profile.txt': 'json-legacy-p1',
      };
      for (final entry in files.entries) {
        await File('${tempDir.path}$sep${entry.key}').writeAsString(entry.value);
      }

      final storage = StorageService(overrideBaseDir: tempDir.path);
      addTearDown(storage.close);

      // 任意一次读取即可触发全部 JSON 域的原子迁移。
      final loadedDeploy = await storage.loadDeploySettings();
      expect(loadedDeploy.host, '192.168.100.1');
      expect(loadedDeploy.port, 2200);

      final store = SqliteConfigStore.inDirectory(tempDir.path);
      expect(store.getMeta(SqliteConfigStore.metaJsonMigratedAt), isNotNull);
      expect(store.loadAppSettingsBundle()?.runtime.mixedPort, 16666);
      expect(store.loadLegacySettings()?.mixedPort, 14444);
      expect(store.loadSubscriptions().map((s) => s.id).toList(), ['json-sub-1']);
      expect(store.loadKernelConfigs().activeConfigId, 'json-cfg-1');
      expect(store.loadGeneratorRecipes().map((r) => r.id).toList(), ['json-recipe-1']);
      expect(store.loadSystemProxyJournal()?.dirty, isTrue);
      expect(store.loadLegacyProfiles().map((p) => p.id).toList(), ['json-legacy-p1']);
      expect(store.getMeta(SqliteConfigStore.metaActiveProfileId), 'json-legacy-p1');

      // 原有 JSON 文件均未被删除。
      for (final name in files.keys) {
        expect(
          File('${tempDir.path}$sep$name').existsSync(),
          isTrue,
          reason: '$name should be preserved after migration',
        );
      }

      // 后续修改 SQLite 后再次读取不会回滚为旧 JSON 内容。
      await storage.saveDeploySettings(
        OpenWrtDeploySettings.fromJson(const {'host': '192.168.200.2'}),
      );
      expect((await storage.loadDeploySettings()).host, '192.168.200.2');
    });

    test('unwritable base directory does not throw and records lastWriteError', () async {
      final blocker = File('${tempDir.path}${Platform.pathSeparator}not_a_dir');
      await blocker.writeAsString('blocker');

      final storage = StorageService(overrideBaseDir: blocker.path);
      addTearDown(storage.close);

      await expectLater(storage.saveSettings(const AppSettings()), completes);
      expect(storage.lastWriteError, isNotNull);

      await expectLater(
        storage.saveAppSettingsBundle(const AppSettingsBundle()),
        completes,
      );
      expect(storage.lastWriteError, isNotNull);

      await expectLater(
        storage.saveSubscriptions(const <Subscription>[]),
        completes,
      );
      expect(storage.lastWriteError, isNotNull);

      await expectLater(
        storage.saveDeploySettings(
          OpenWrtDeploySettings.fromJson(const {'host': '10.1.1.1'}),
        ),
        completes,
      );
      expect(storage.lastWriteError, isNotNull);

      final loadedSettings = await storage.loadSettings();
      expect(loadedSettings.mixedPort, const AppSettings().mixedPort);
      final loadedDeploy = await storage.loadDeploySettings();
      expect(loadedDeploy.host, '192.168.31.1');
      final loadedJournal = await storage.loadSystemProxyJournal();
      expect(loadedJournal.dirty, isFalse);
    });
  });
}
