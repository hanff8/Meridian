import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import '../models/app_preferences.dart';
import '../models/app_settings.dart';
import '../models/app_settings_bundle.dart';
import '../models/config_generator_recipe.dart';
import '../models/deploy_settings.dart';
import '../models/device_runtime_settings.dart';
import '../models/kernel_config.dart';
import '../models/profile_entry.dart';
import '../models/subscription.dart';
import '../system_proxy/system_proxy_snapshot.dart';

/// 默认 SQLite 配置文件名。
const String kDatabaseFileName = 'meridian.db';

/// `SqliteConfigStore` 当前数据库 Schema 版本。
const int kDatabaseSchemaVersion = 1;

/// 一次性 JSON → SQLite 迁移的原子写入载荷。
///
/// 每个字段均为可选：仅当目标表尚无数据时才会写入对应域，
/// 避免用旧 JSON 覆盖 SQLite 中已保存的新数据。
class SqliteMigrationBatch {
  const SqliteMigrationBatch({
    this.appSettingsBundle,
    this.legacySettings,
    this.subscriptions,
    this.kernelConfigs,
    this.activeKernelConfigId,
    this.generatorRecipes,
    this.deploySettings,
    this.systemProxyJournal,
    this.legacyProfiles,
    this.activeProfileId,
    this.markJsonMigrated = true,
  });

  final AppSettingsBundle? appSettingsBundle;
  final AppSettings? legacySettings;
  final List<Subscription>? subscriptions;
  final List<KernelConfig>? kernelConfigs;
  final String? activeKernelConfigId;
  final List<ConfigGeneratorRecipe>? generatorRecipes;
  final OpenWrtDeploySettings? deploySettings;
  final SystemProxyJournal? systemProxyJournal;
  final List<ProfileEntry>? legacyProfiles;
  final String? activeProfileId;
  final bool markJsonMigrated;
}

/// 基于 `package:sqlite3` 的配置持久化存储。
///
/// 设计约束（Windows 友好）：
/// - 每次操作按 `open -> PRAGMA busy_timeout/foreign_keys -> 事务 -> finally close`
///   执行，不长期持有打开的文件句柄，避免临时目录删除或杀软扫描触发 `errno = 32`。
/// - 保持 SQLite 默认 `DELETE` 日志模式，避免遗留 `-wal` / `-shm` 文件锁。
class SqliteConfigStore {
  SqliteConfigStore(this.dbPath);

  SqliteConfigStore.inDirectory(String baseDir)
    : dbPath = _joinPath(baseDir, kDatabaseFileName);

  static const int schemaVersion = kDatabaseSchemaVersion;

  static const String metaSchemaVersion = 'schema_version';
  static const String metaActiveKernelConfigId = 'active_kernel_config_id';
  static const String metaActiveProfileId = 'active_profile_id';
  static const String metaJsonMigratedAt = 'json_migrated_at';
  static const String _metaSubscriptionsInitialized =
      'subscriptions_initialized';
  static const String _metaAppSettingsBundleInitialized =
      'app_settings_bundle_initialized';

  static const List<String> schemaTableNames = <String>[
    'meta',
    'app_settings',
    'subscriptions',
    'kernel_configs',
    'generator_recipes',
    'deploy_settings',
    'system_proxy_journal',
    'legacy_profiles',
  ];

  final String dbPath;

  /// 数据库文件是否已存在。
  bool get exists => File(dbPath).existsSync();

  static String _joinPath(String dir, String name) {
    final trimmed = dir.replaceFirst(RegExp(r'[\\/]+$'), '');
    if (trimmed.isEmpty) return name;
    return '$trimmed${Platform.pathSeparator}$name';
  }

  static int _epochMs(DateTime? dt) =>
      (dt ?? DateTime.now()).toUtc().millisecondsSinceEpoch;

  Database _openConfigured({required bool ensureSchema}) {
    final db = sqlite3.open(dbPath);
    try {
      db.execute('PRAGMA busy_timeout = 5000;');
      db.execute('PRAGMA foreign_keys = ON;');
      if (ensureSchema) {
        final versionRow = db.select('PRAGMA user_version;');
        final currentVersion = versionRow.isEmpty
            ? 0
            : (versionRow.first.values.first as num?)?.toInt() ?? 0;
        if (currentVersion < schemaVersion) {
          _runInTransaction(db, (tx) {
            _createSchema(tx);
            tx.execute('PRAGMA user_version = $schemaVersion;');
            _upsertMeta(
              tx,
              metaSchemaVersion,
              schemaVersion.toString(),
              _epochMs(null),
            );
          });
        }
      }
      return db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  T _withWrite<T>(T Function(Database db) action) {
    final db = _openConfigured(ensureSchema: true);
    try {
      return _runInTransaction(db, action);
    } finally {
      db.close();
    }
  }

  T? _withRead<T>(T? Function(Database db) action) {
    if (!exists) return null;
    final db = _openConfigured(ensureSchema: false);
    try {
      if (!_hasTable(db, 'meta')) return null;
      return action(db);
    } finally {
      db.close();
    }
  }

  T _runInTransaction<T>(Database db, T Function(Database db) action) {
    db.execute('BEGIN IMMEDIATE;');
    try {
      final result = action(db);
      db.execute('COMMIT;');
      return result;
    } catch (_) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  }

  bool _hasTable(Database db, String tableName) {
    final rows = db.select(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1;",
      [tableName],
    );
    return rows.isNotEmpty;
  }

  void _createSchema(Database db) {
    db.execute('''
CREATE TABLE IF NOT EXISTS meta (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
    db.execute('''
CREATE TABLE IF NOT EXISTS app_settings (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  preferences_json TEXT NOT NULL,
  runtime_json TEXT NOT NULL,
  legacy_settings_json TEXT,
  updated_at INTEGER NOT NULL
);
''');
    db.execute('''
CREATE TABLE IF NOT EXISTS subscriptions (
  id TEXT PRIMARY KEY,
  sort_order INTEGER NOT NULL,
  name TEXT NOT NULL,
  kind TEXT NOT NULL,
  enabled INTEGER NOT NULL,
  source_url TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  payload_json TEXT NOT NULL
);
''');
    db.execute('''
CREATE TABLE IF NOT EXISTS kernel_configs (
  id TEXT PRIMARY KEY,
  sort_order INTEGER NOT NULL,
  name TEXT NOT NULL,
  mode TEXT NOT NULL,
  scenario TEXT NOT NULL,
  is_built_in INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  payload_json TEXT NOT NULL
);
''');
    db.execute('''
CREATE TABLE IF NOT EXISTS generator_recipes (
  id TEXT PRIMARY KEY,
  sort_order INTEGER NOT NULL,
  name TEXT NOT NULL,
  payload_json TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
    db.execute('''
CREATE TABLE IF NOT EXISTS deploy_settings (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  payload_json TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
    db.execute('''
CREATE TABLE IF NOT EXISTS system_proxy_journal (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  dirty INTEGER NOT NULL,
  payload_json TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
    db.execute('''
CREATE TABLE IF NOT EXISTS legacy_profiles (
  id TEXT PRIMARY KEY,
  sort_order INTEGER NOT NULL,
  name TEXT NOT NULL,
  payload_json TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
  }

  /// 确保数据库文件与全部表结构已初始化。
  void ensureSchema() {
    final db = _openConfigured(ensureSchema: true);
    db.close();
  }

  /// 列出当前数据库中存在的用户表名（按字母序）。
  List<String> listTableNames() {
    return _withRead((db) {
          final rows = db.select(
            "SELECT name FROM sqlite_master "
            "WHERE type = 'table' AND name NOT LIKE 'sqlite_%' "
            'ORDER BY name ASC;',
          );
          return rows.map((row) => row['name'] as String).toList();
        }) ??
        const <String>[];
  }

  /// 数据库中是否已包含任何业务数据（不含 `schema_version` 元键）。
  bool hasAnyData() {
    return _withRead((db) {
          final rows = db.select('''
SELECT (
  EXISTS(SELECT 1 FROM app_settings LIMIT 1) OR
  EXISTS(SELECT 1 FROM subscriptions LIMIT 1) OR
  EXISTS(SELECT 1 FROM kernel_configs LIMIT 1) OR
  EXISTS(SELECT 1 FROM generator_recipes LIMIT 1) OR
  EXISTS(SELECT 1 FROM deploy_settings LIMIT 1) OR
  EXISTS(SELECT 1 FROM system_proxy_journal LIMIT 1) OR
  EXISTS(SELECT 1 FROM legacy_profiles LIMIT 1) OR
  EXISTS(SELECT 1 FROM meta WHERE key <> '$metaSchemaVersion' LIMIT 1)
) AS has_data;
''');
          if (rows.isEmpty) return false;
          return (rows.first['has_data'] as num?)?.toInt() == 1;
        }) ??
        false;
  }

  // =========================================================================
  // meta
  // =========================================================================

  String? getMeta(String key) {
    return _withRead((db) => _getMeta(db, key));
  }

  void setMeta(String key, String value, {DateTime? now}) {
    final ts = _epochMs(now);
    _withWrite((db) {
      _upsertMeta(db, key, value, ts);
    });
  }

  String? _getMeta(Database db, String key) {
    final rows = db.select(
      'SELECT value FROM meta WHERE key = ? LIMIT 1;',
      [key],
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  void _upsertMeta(Database db, String key, String value, int updatedAt) {
    db.execute(
      'INSERT INTO meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET '
      'value = excluded.value, updated_at = excluded.updated_at;',
      [key, value, updatedAt],
    );
  }

  // =========================================================================
  // app_settings
  // =========================================================================

  bool hasAppSettingsBundle() {
    return _withRead((db) {
          if (_getMeta(db, _metaAppSettingsBundleInitialized) == '1') {
            return true;
          }
          final rows = db.select(
            'SELECT preferences_json, runtime_json FROM app_settings '
            'WHERE id = 1 LIMIT 1;',
          );
          if (rows.isEmpty) return false;
          final prefs = rows.first['preferences_json'] as String? ?? '{}';
          final runtime = rows.first['runtime_json'] as String? ?? '{}';
          return prefs != '{}' || runtime != '{}';
        }) ??
        false;
  }

  AppSettingsBundle? loadAppSettingsBundle() {
    return _withRead((db) {
      final rows = db.select(
        'SELECT preferences_json, runtime_json FROM app_settings '
        'WHERE id = 1 LIMIT 1;',
      );
      if (rows.isEmpty) return null;
      final row = rows.first;
      final prefsRaw = row['preferences_json'] as String? ?? '{}';
      final runtimeRaw = row['runtime_json'] as String? ?? '{}';
      final initialized =
          _getMeta(db, _metaAppSettingsBundleInitialized) == '1';
      if (!initialized && prefsRaw == '{}' && runtimeRaw == '{}') {
        return null;
      }
      final prefsMap = jsonDecode(prefsRaw);
      final runtimeMap = jsonDecode(runtimeRaw);
      return AppSettingsBundle(
        preferences: prefsMap is Map
            ? AppPreferences.fromJson(Map<String, dynamic>.from(prefsMap))
            : const AppPreferences(),
        runtime: runtimeMap is Map
            ? DeviceRuntimeSettings.fromJson(
                Map<String, dynamic>.from(runtimeMap),
              )
            : const DeviceRuntimeSettings(),
      );
    });
  }

  void saveAppSettingsBundle(AppSettingsBundle bundle, {DateTime? now}) {
    final ts = _epochMs(now);
    _withWrite((db) {
      _writeAppSettingsBundle(db, bundle, ts);
    });
  }

  void _writeAppSettingsBundle(
    Database db,
    AppSettingsBundle bundle,
    int updatedAt,
  ) {
    final prefsJson = jsonEncode(bundle.preferences.toJson());
    final runtimeJson = jsonEncode(bundle.runtime.toJson());
    db.execute(
      'INSERT INTO app_settings '
      '(id, preferences_json, runtime_json, legacy_settings_json, updated_at) '
      'VALUES (1, ?, ?, NULL, ?) '
      'ON CONFLICT(id) DO UPDATE SET '
      'preferences_json = excluded.preferences_json, '
      'runtime_json = excluded.runtime_json, '
      'updated_at = excluded.updated_at;',
      [prefsJson, runtimeJson, updatedAt],
    );
    _upsertMeta(db, _metaAppSettingsBundleInitialized, '1', updatedAt);
  }

  AppSettings? loadLegacySettings() {
    return _withRead((db) {
      final rows = db.select(
        'SELECT legacy_settings_json FROM app_settings WHERE id = 1 LIMIT 1;',
      );
      if (rows.isEmpty) return null;
      final raw = rows.first['legacy_settings_json'] as String?;
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return AppSettings.fromJson(Map<String, dynamic>.from(decoded));
    });
  }

  void saveLegacySettings(AppSettings settings, {DateTime? now}) {
    final ts = _epochMs(now);
    _withWrite((db) {
      _writeLegacySettings(db, settings, ts);
    });
  }

  void _writeLegacySettings(Database db, AppSettings settings, int updatedAt) {
    final legacyJson = jsonEncode(settings.toJson());
    db.execute(
      'INSERT INTO app_settings '
      '(id, preferences_json, runtime_json, legacy_settings_json, updated_at) '
      "VALUES (1, '{}', '{}', ?, ?) "
      'ON CONFLICT(id) DO UPDATE SET '
      'legacy_settings_json = excluded.legacy_settings_json, '
      'updated_at = excluded.updated_at;',
      [legacyJson, updatedAt],
    );
  }

  // =========================================================================
  // subscriptions
  // =========================================================================

  bool hasSubscriptions() {
    return _withRead((db) {
          if (_getMeta(db, _metaSubscriptionsInitialized) == '1') {
            return true;
          }
          final rows = db.select('SELECT 1 FROM subscriptions LIMIT 1;');
          return rows.isNotEmpty;
        }) ??
        false;
  }

  List<Subscription> loadSubscriptions() {
    return _withRead((db) => _readSubscriptions(db)) ?? const <Subscription>[];
  }

  List<Subscription> _readSubscriptions(Database db) {
    final rows = db.select(
      'SELECT payload_json FROM subscriptions '
      'ORDER BY sort_order ASC, id ASC;',
    );
    final result = <Subscription>[];
    for (final row in rows) {
      final decoded = jsonDecode(row['payload_json'] as String);
      if (decoded is Map) {
        result.add(Subscription.fromJson(Map<String, dynamic>.from(decoded)));
      }
    }
    return result;
  }

  void saveSubscriptions(List<Subscription> subscriptions, {DateTime? now}) {
    final ts = _epochMs(now);
    _withWrite((db) {
      _writeSubscriptions(db, subscriptions, ts);
    });
  }

  void _writeSubscriptions(
    Database db,
    List<Subscription> subscriptions,
    int updatedAt,
  ) {
    db.execute('DELETE FROM subscriptions;');
    final stmt = db.prepare(
      'INSERT INTO subscriptions '
      '(id, sort_order, name, kind, enabled, source_url, updated_at, payload_json) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET '
      'sort_order = excluded.sort_order, '
      'name = excluded.name, '
      'kind = excluded.kind, '
      'enabled = excluded.enabled, '
      'source_url = excluded.source_url, '
      'updated_at = excluded.updated_at, '
      'payload_json = excluded.payload_json;',
    );
    try {
      for (var i = 0; i < subscriptions.length; i++) {
        final sub = subscriptions[i];
        stmt.execute([
          sub.id,
          i,
          sub.name,
          sub.kind.id,
          sub.enabled ? 1 : 0,
          sub.subscriptionUrl,
          _epochMs(sub.updatedAt),
          jsonEncode(sub.toJson()),
        ]);
      }
    } finally {
      stmt.close();
    }
    _upsertMeta(db, _metaSubscriptionsInitialized, '1', updatedAt);
  }

  // =========================================================================
  // kernel_configs
  // =========================================================================

  bool hasKernelConfigs() {
    return _withRead((db) {
          final rows = db.select('SELECT 1 FROM kernel_configs LIMIT 1;');
          return rows.isNotEmpty;
        }) ??
        false;
  }

  ({List<KernelConfig> configs, String? activeConfigId}) loadKernelConfigs() {
    return _withRead((db) {
          final rows = db.select(
            'SELECT payload_json FROM kernel_configs '
            'ORDER BY sort_order ASC, id ASC;',
          );
          final configs = <KernelConfig>[];
          for (final row in rows) {
            final decoded = jsonDecode(row['payload_json'] as String);
            if (decoded is Map) {
              configs.add(
                KernelConfig.fromJson(Map<String, dynamic>.from(decoded)),
              );
            }
          }
          return (
            configs: configs,
            activeConfigId: _getMeta(db, metaActiveKernelConfigId),
          );
        }) ??
        (configs: const <KernelConfig>[], activeConfigId: null);
  }

  void saveKernelConfigs(
    List<KernelConfig> configs, {
    required String activeConfigId,
    DateTime? now,
  }) {
    final ts = _epochMs(now);
    _withWrite((db) {
      _writeKernelConfigs(db, configs, activeConfigId, ts);
    });
  }

  void _writeKernelConfigs(
    Database db,
    List<KernelConfig> configs,
    String? activeConfigId,
    int updatedAt,
  ) {
    db.execute('DELETE FROM kernel_configs;');
    final stmt = db.prepare(
      'INSERT INTO kernel_configs '
      '(id, sort_order, name, mode, scenario, is_built_in, updated_at, payload_json) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET '
      'sort_order = excluded.sort_order, '
      'name = excluded.name, '
      'mode = excluded.mode, '
      'scenario = excluded.scenario, '
      'is_built_in = excluded.is_built_in, '
      'updated_at = excluded.updated_at, '
      'payload_json = excluded.payload_json;',
    );
    try {
      for (var i = 0; i < configs.length; i++) {
        final cfg = configs[i];
        stmt.execute([
          cfg.id,
          i,
          cfg.name,
          cfg.mode.id,
          cfg.scenario.id,
          cfg.isBuiltIn ? 1 : 0,
          _epochMs(cfg.updatedAt),
          jsonEncode(cfg.toJson()),
        ]);
      }
    } finally {
      stmt.close();
    }
    if (activeConfigId != null && activeConfigId.isNotEmpty) {
      _upsertMeta(db, metaActiveKernelConfigId, activeConfigId, updatedAt);
    }
  }

  // =========================================================================
  // generator_recipes
  // =========================================================================

  bool hasGeneratorRecipes() {
    return _withRead((db) {
          final rows = db.select('SELECT 1 FROM generator_recipes LIMIT 1;');
          return rows.isNotEmpty;
        }) ??
        false;
  }

  List<ConfigGeneratorRecipe> loadGeneratorRecipes() {
    return _withRead((db) {
          final rows = db.select(
            'SELECT payload_json FROM generator_recipes '
            'ORDER BY sort_order ASC, id ASC;',
          );
          final result = <ConfigGeneratorRecipe>[];
          for (final row in rows) {
            final decoded = jsonDecode(row['payload_json'] as String);
            if (decoded is Map) {
              result.add(
                ConfigGeneratorRecipe.fromJson(
                  Map<String, dynamic>.from(decoded),
                ),
              );
            }
          }
          return result;
        }) ??
        const <ConfigGeneratorRecipe>[];
  }

  void saveGeneratorRecipes(
    List<ConfigGeneratorRecipe> recipes, {
    DateTime? now,
  }) {
    final ts = _epochMs(now);
    _withWrite((db) {
      _writeGeneratorRecipes(db, recipes, ts);
    });
  }

  void _writeGeneratorRecipes(
    Database db,
    List<ConfigGeneratorRecipe> recipes,
    int updatedAt,
  ) {
    db.execute('DELETE FROM generator_recipes;');
    final stmt = db.prepare(
      'INSERT INTO generator_recipes '
      '(id, sort_order, name, payload_json, updated_at) '
      'VALUES (?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET '
      'sort_order = excluded.sort_order, '
      'name = excluded.name, '
      'payload_json = excluded.payload_json, '
      'updated_at = excluded.updated_at;',
    );
    try {
      for (var i = 0; i < recipes.length; i++) {
        final recipe = recipes[i];
        stmt.execute([
          recipe.id,
          i,
          recipe.name,
          jsonEncode(recipe.toJson()),
          updatedAt,
        ]);
      }
    } finally {
      stmt.close();
    }
  }

  // =========================================================================
  // deploy_settings
  // =========================================================================

  OpenWrtDeploySettings? loadDeploySettings() {
    return _withRead((db) {
      final rows = db.select(
        'SELECT payload_json FROM deploy_settings WHERE id = 1 LIMIT 1;',
      );
      if (rows.isEmpty) return null;
      final decoded = jsonDecode(rows.first['payload_json'] as String);
      if (decoded is! Map) return null;
      return OpenWrtDeploySettings.fromJson(Map<String, dynamic>.from(decoded));
    });
  }

  void saveDeploySettings(OpenWrtDeploySettings settings, {DateTime? now}) {
    final ts = _epochMs(now);
    _withWrite((db) {
      _writeDeploySettings(db, settings, ts);
    });
  }

  void _writeDeploySettings(
    Database db,
    OpenWrtDeploySettings settings,
    int updatedAt,
  ) {
    db.execute(
      'INSERT INTO deploy_settings (id, payload_json, updated_at) '
      'VALUES (1, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET '
      'payload_json = excluded.payload_json, '
      'updated_at = excluded.updated_at;',
      [jsonEncode(settings.toJson()), updatedAt],
    );
  }

  // =========================================================================
  // system_proxy_journal
  // =========================================================================

  SystemProxyJournal? loadSystemProxyJournal() {
    return _withRead((db) {
      final rows = db.select(
        'SELECT payload_json FROM system_proxy_journal WHERE id = 1 LIMIT 1;',
      );
      if (rows.isEmpty) return null;
      return SystemProxyJournal.fromJsonString(
        rows.first['payload_json'] as String,
      );
    });
  }

  void saveSystemProxyJournal(SystemProxyJournal journal, {DateTime? now}) {
    final ts = _epochMs(now);
    _withWrite((db) {
      _writeSystemProxyJournal(db, journal, ts);
    });
  }

  void _writeSystemProxyJournal(
    Database db,
    SystemProxyJournal journal,
    int updatedAt,
  ) {
    db.execute(
      'INSERT INTO system_proxy_journal (id, dirty, payload_json, updated_at) '
      'VALUES (1, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET '
      'dirty = excluded.dirty, '
      'payload_json = excluded.payload_json, '
      'updated_at = excluded.updated_at;',
      [journal.dirty ? 1 : 0, journal.toJsonString(), updatedAt],
    );
  }

  // =========================================================================
  // legacy_profiles
  // =========================================================================

  bool hasLegacyProfiles() {
    return _withRead((db) {
          final rows = db.select('SELECT 1 FROM legacy_profiles LIMIT 1;');
          return rows.isNotEmpty;
        }) ??
        false;
  }

  List<ProfileEntry> loadLegacyProfiles() {
    return _withRead((db) {
          final rows = db.select(
            'SELECT payload_json FROM legacy_profiles '
            'ORDER BY sort_order ASC, id ASC;',
          );
          final result = <ProfileEntry>[];
          for (final row in rows) {
            final decoded = jsonDecode(row['payload_json'] as String);
            if (decoded is Map) {
              result.add(
                ProfileEntry.fromJson(Map<String, dynamic>.from(decoded)),
              );
            }
          }
          return result;
        }) ??
        const <ProfileEntry>[];
  }

  void saveLegacyProfiles(List<ProfileEntry> profiles, {DateTime? now}) {
    final ts = _epochMs(now);
    _withWrite((db) {
      _writeLegacyProfiles(db, profiles, ts);
    });
  }

  void _writeLegacyProfiles(
    Database db,
    List<ProfileEntry> profiles,
    int updatedAt,
  ) {
    db.execute('DELETE FROM legacy_profiles;');
    final stmt = db.prepare(
      'INSERT INTO legacy_profiles '
      '(id, sort_order, name, payload_json, updated_at) '
      'VALUES (?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET '
      'sort_order = excluded.sort_order, '
      'name = excluded.name, '
      'payload_json = excluded.payload_json, '
      'updated_at = excluded.updated_at;',
    );
    try {
      for (var i = 0; i < profiles.length; i++) {
        final profile = profiles[i];
        stmt.execute([
          profile.id,
          i,
          profile.name,
          jsonEncode(profile.toJson()),
          _epochMs(profile.updatedAt),
        ]);
      }
    } finally {
      stmt.close();
    }
  }

  // =========================================================================
  // 原子批量迁移写入
  // =========================================================================

  /// 在单个写事务内按域幂等导入缺失的 JSON 数据，并可选记录 `json_migrated_at`。
  void applyMigrationBatch(SqliteMigrationBatch batch, {DateTime? now}) {
    final moment = now ?? DateTime.now();
    final ts = _epochMs(moment);
    _withWrite((db) {
      if (batch.appSettingsBundle != null) {
        final initialized =
            _getMeta(db, _metaAppSettingsBundleInitialized) == '1';
        if (!initialized) {
          _writeAppSettingsBundle(db, batch.appSettingsBundle!, ts);
        }
      }
      if (batch.legacySettings != null) {
        final rows = db.select(
          'SELECT legacy_settings_json FROM app_settings WHERE id = 1 LIMIT 1;',
        );
        final hasLegacy =
            rows.isNotEmpty && rows.first['legacy_settings_json'] != null;
        if (!hasLegacy) {
          _writeLegacySettings(db, batch.legacySettings!, ts);
        }
      }
      if (batch.subscriptions != null) {
        final initialized = _getMeta(db, _metaSubscriptionsInitialized) == '1';
        final hasRows = db.select('SELECT 1 FROM subscriptions LIMIT 1;');
        if (!initialized && hasRows.isEmpty) {
          _writeSubscriptions(db, batch.subscriptions!, ts);
        }
      }
      if (batch.kernelConfigs != null) {
        final hasRows = db.select('SELECT 1 FROM kernel_configs LIMIT 1;');
        if (hasRows.isEmpty) {
          _writeKernelConfigs(
            db,
            batch.kernelConfigs!,
            batch.activeKernelConfigId,
            ts,
          );
        }
      }
      if (batch.generatorRecipes != null) {
        final hasRows = db.select('SELECT 1 FROM generator_recipes LIMIT 1;');
        if (hasRows.isEmpty) {
          _writeGeneratorRecipes(db, batch.generatorRecipes!, ts);
        }
      }
      if (batch.deploySettings != null) {
        final hasRows = db.select(
          'SELECT 1 FROM deploy_settings WHERE id = 1 LIMIT 1;',
        );
        if (hasRows.isEmpty) {
          _writeDeploySettings(db, batch.deploySettings!, ts);
        }
      }
      if (batch.systemProxyJournal != null) {
        final hasRows = db.select(
          'SELECT 1 FROM system_proxy_journal WHERE id = 1 LIMIT 1;',
        );
        if (hasRows.isEmpty) {
          _writeSystemProxyJournal(db, batch.systemProxyJournal!, ts);
        }
      }
      if (batch.legacyProfiles != null) {
        final hasRows = db.select('SELECT 1 FROM legacy_profiles LIMIT 1;');
        if (hasRows.isEmpty) {
          _writeLegacyProfiles(db, batch.legacyProfiles!, ts);
        }
      }
      if (batch.activeProfileId != null &&
          batch.activeProfileId!.isNotEmpty &&
          _getMeta(db, metaActiveProfileId) == null) {
        _upsertMeta(db, metaActiveProfileId, batch.activeProfileId!, ts);
      }
      if (batch.markJsonMigrated &&
          _getMeta(db, metaJsonMigratedAt) == null) {
        _upsertMeta(
          db,
          metaJsonMigratedAt,
          moment.toUtc().toIso8601String(),
          ts,
        );
      }
    });
  }
}
