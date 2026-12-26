import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:sqlite3/sqlite3.dart';

import '../models/app_settings.dart';
import '../models/app_settings_bundle.dart';
import '../models/config_generator_recipe.dart';
import '../models/deploy_settings.dart';
import '../models/kernel_config.dart';
import '../models/profile_entry.dart';
import '../models/subscription.dart';
import '../parser/share_uri_parser.dart';
import '../system_proxy/system_proxy_snapshot.dart';
import 'sqlite_config_store.dart';
import 'storage_migrator.dart';

/// Windows 便携包标记文件。
///
/// 默认便携包与安装版均使用标准 `%APPDATA%` / `%LOCALAPPDATA%` 目录；
/// 若用户需要 U 盘独立便携隔离，可在 `Meridian.exe` 同级创建此空文件。
const String kPortableMarkerFileName = 'portable.flag';

/// 用于判定目录中是否已存在用户数据的核心文件名。
const List<String> kCoreUserDataFileNames = <String>[
  kDatabaseFileName,
  'subscriptions.json',
  'app_settings.json',
  'profiles.json',
  'kernel_configs.json',
];

/// 解析 Windows 缓存目录。
///
/// 纯函数，平台输入全部由调用方传入。优先级：
///   overrideBaseDir/cache → MERIDIAN_DATA_DIR/cache →
///   LOCALAPPDATA\dev.meridian.singbox\cache →
///   USERPROFILE\AppData\Local\dev.meridian.singbox\cache →
///   systemTemp\dev.meridian.singbox\cache。
String resolveWindowsCacheDir({
  String? overrideBaseDir,
  required Map<String, String> environment,
  required String systemTempDir,
}) {
  final override = overrideBaseDir?.trim() ?? '';
  if (override.isNotEmpty) {
    return _joinPath(override, 'cache');
  }

  final explicit = environment['MERIDIAN_DATA_DIR']?.trim() ?? '';
  if (explicit.isNotEmpty) {
    return _joinPath(explicit, 'cache');
  }

  final localAppData = environment['LOCALAPPDATA']?.trim() ?? '';
  if (localAppData.isNotEmpty) {
    return _joinPath(
      _joinPath(localAppData, 'dev.meridian.singbox'),
      'cache',
    );
  }

  final userProfile = environment['USERPROFILE']?.trim() ?? '';
  if (userProfile.isNotEmpty) {
    return _joinPath(
      _joinPath(
        _joinPath(_joinPath(userProfile, 'AppData'), 'Local'),
        'dev.meridian.singbox',
      ),
      'cache',
    );
  }

  return _joinPath(
    _joinPath(systemTempDir, 'dev.meridian.singbox'),
    'cache',
  );
}

/// 当标准数据目录尚无核心用户数据文件时，从旧版 `exeDir/portable/data`
/// 无损迁入缺失的文件与子目录（绝不覆盖目标目录已有的文件）。
///
/// 任何 I/O 异常仅记录日志到 stderr，不阻塞应用启动。
/// 返回 `true` 表示实际执行了至少一次文件拷贝。
bool migrateLegacyPortableDataIfNeeded({
  required String targetDirPath,
  required String legacyPortableDirPath,
}) {
  final trimmedTarget = targetDirPath.trim();
  final trimmedLegacy = legacyPortableDirPath.trim();
  if (trimmedTarget.isEmpty || trimmedLegacy.isEmpty) return false;

  final normalizedTarget = trimmedTarget
      .replaceAll('\\', '/')
      .replaceFirst(RegExp(r'/+$'), '')
      .toLowerCase();
  final normalizedLegacy = trimmedLegacy
      .replaceAll('\\', '/')
      .replaceFirst(RegExp(r'/+$'), '')
      .toLowerCase();
  if (normalizedTarget == normalizedLegacy) return false;

  try {
    final legacyDir = Directory(trimmedLegacy);
    if (!legacyDir.existsSync()) return false;

    final targetDir = Directory(trimmedTarget);
    if (targetDir.existsSync()) {
      for (final fileName in kCoreUserDataFileNames) {
        if (File(_joinPath(trimmedTarget, fileName)).existsSync()) {
          return false;
        }
      }
    }

    final legacyHasCoreData = kCoreUserDataFileNames.any(
      (fileName) => File(_joinPath(trimmedLegacy, fileName)).existsSync(),
    );
    if (!legacyHasCoreData) return false;

    targetDir.createSync(recursive: true);
    return _copyMissingEntities(legacyDir, targetDir);
  } catch (error) {
    stderr.writeln('StorageService: 旧便携数据迁移失败: $error');
    return false;
  }
}

bool _copyMissingEntities(Directory sourceDir, Directory targetDir) {
  var copiedAny = false;
  List<FileSystemEntity> entities;
  try {
    entities = sourceDir.listSync(followLinks: false);
  } catch (error) {
    stderr.writeln(
      'StorageService: 读取旧便携目录失败 ${sourceDir.path}: $error',
    );
    return false;
  }

  for (final entity in entities) {
    final name = _baseName(entity.path);
    if (name.isEmpty) continue;
    final destPath = _joinPath(targetDir.path, name);
    try {
      if (entity is File) {
        final destFile = File(destPath);
        if (destFile.existsSync()) continue;
        destFile.parent.createSync(recursive: true);
        entity.copySync(destPath);
        copiedAny = true;
      } else if (entity is Directory) {
        final destSubDir = Directory(destPath);
        if (!destSubDir.existsSync()) {
          destSubDir.createSync(recursive: true);
        }
        if (_copyMissingEntities(entity, destSubDir)) {
          copiedAny = true;
        }
      }
    } catch (error) {
      stderr.writeln(
        'StorageService: 迁移项失败 ${entity.path} -> $destPath: $error',
      );
    }
  }
  return copiedAny;
}

String _baseName(String path) {
  final trimmed = path.replaceFirst(RegExp(r'[\\/]+$'), '');
  final index = trimmed.lastIndexOf(RegExp(r'[\\/]'));
  return index < 0 ? trimmed : trimmed.substring(index + 1);
}

/// 解析 Windows 数据目录。
///
/// 这是纯函数，平台相关输入全部由调用方传入，便于在任意宿主上覆盖三条
/// 回退路径。优先级：
///   overrideBaseDir → MERIDIAN_DATA_DIR → 同级可写 portable/data →
///   APPDATA → USERPROFILE\AppData\Roaming → systemTemp。
({String path, bool isPortable, bool isVolatileTemp}) resolveWindowsBaseDir({
  String? overrideBaseDir,
  required String executablePath,
  required Map<String, String> environment,
  required String systemTempDir,
  bool Function(String path)? isDirWritable,
  bool Function(String path)? pathExists,
}) {
  final override = overrideBaseDir?.trim() ?? '';
  if (override.isNotEmpty) {
    return (path: override, isPortable: false, isVolatileTemp: false);
  }

  final explicit = environment['MERIDIAN_DATA_DIR']?.trim() ?? '';
  if (explicit.isNotEmpty) {
    return (path: explicit, isPortable: false, isVolatileTemp: false);
  }

  final exists = pathExists ?? _defaultPathExists;
  final writable = isDirWritable ?? _defaultIsDirWritable;
  final exeDir = _parentPath(executablePath);
  final marker = _joinPath(exeDir, kPortableMarkerFileName);
  final portableDir = _joinPath(_joinPath(exeDir, 'portable'), 'data');
  if (exeDir.isNotEmpty && exists(marker) && writable(portableDir)) {
    return (path: portableDir, isPortable: true, isVolatileTemp: false);
  }

  final appData = environment['APPDATA']?.trim() ?? '';
  if (appData.isNotEmpty) {
    return (
      path: _joinPath(appData, 'dev.meridian.singbox'),
      isPortable: false,
      isVolatileTemp: false,
    );
  }

  final userProfile = environment['USERPROFILE']?.trim() ?? '';
  if (userProfile.isNotEmpty) {
    return (
      path: _joinPath(
        _joinPath(_joinPath(userProfile, 'AppData'), 'Roaming'),
        'dev.meridian.singbox',
      ),
      isPortable: false,
      isVolatileTemp: false,
    );
  }

  return (
    path: _joinPath(systemTempDir, 'dev.meridian.singbox'),
    isPortable: false,
    isVolatileTemp: true,
  );
}

String _parentPath(String path) {
  final trimmed = path.replaceFirst(RegExp(r'[\\/]+$'), '');
  final index = trimmed.lastIndexOf(RegExp(r'[\\/]'));
  return index <= 0 ? '' : trimmed.substring(0, index);
}

String _joinPath(String dir, String name) {
  final trimmed = dir.replaceFirst(RegExp(r'[\\/]+$'), '');
  if (trimmed.isEmpty) return name;
  return '$trimmed${Platform.pathSeparator}$name';
}

bool _defaultPathExists(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false) !=
    FileSystemEntityType.notFound;

bool _defaultIsDirWritable(String path) {
  try {
    Directory(path).createSync(recursive: true);
    final probe = File(
      '$path${Platform.pathSeparator}.meridian-write-'
      '${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    probe.writeAsStringSync('ok', flush: true);
    probe.deleteSync();
    return true;
  } catch (_) {
    return false;
  }
}

class StorageService {
  StorageService({String? overrideBaseDir})
    : _overrideBaseDir = overrideBaseDir;

  static const MethodChannel _mobileChannel = MethodChannel(
    'dev.meridian.singbox/vpn',
  );

  final String? _overrideBaseDir;
  String? _resolvedBaseDir;
  bool _isPortableMode = false;
  bool _isVolatileBaseDir = false;

  /// 当前数据目录是否来自便携包的 `portable/data`。
  bool get isPortableMode => _isPortableMode;

  /// 数据目录是否退化为系统临时目录（重启后可能被系统清理）。
  bool get isVolatileBaseDir => _isVolatileBaseDir;

  Future<String> getBaseDir() async {
    if (_resolvedBaseDir != null) return _resolvedBaseDir!;
    if (_overrideBaseDir != null && _overrideBaseDir.isNotEmpty) {
      await _ensureRuntimeDir(_overrideBaseDir);
      _resolvedBaseDir = _overrideBaseDir;
      return _overrideBaseDir;
    }

    String dirPath;
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        final nativeDir = await _mobileChannel.invokeMethod<String>(
          'getDataDir',
        );
        dirPath = (nativeDir != null && nativeDir.isNotEmpty)
            ? nativeDir
            : '${Directory.systemTemp.path}/dev.meridian.singbox';
      } catch (_) {
        dirPath = '${Directory.systemTemp.path}/dev.meridian.singbox';
      }
      _isVolatileBaseDir =
          dirPath.startsWith('${Directory.systemTemp.path}${Platform.pathSeparator}');
    } else if (Platform.isMacOS) {
      final home = Platform.environment['HOME'] ?? Directory.current.path;
      dirPath = '$home/Library/Application Support/dev.meridian.singbox';
    } else if (Platform.isWindows) {
      final resolved = resolveWindowsBaseDir(
        executablePath: Platform.resolvedExecutable,
        environment: Platform.environment,
        systemTempDir: Directory.systemTemp.path,
      );
      dirPath = resolved.path;
      _isPortableMode = resolved.isPortable;
      _isVolatileBaseDir = resolved.isVolatileTemp;
      final explicitDataDir =
          Platform.environment['MERIDIAN_DATA_DIR']?.trim() ?? '';
      if (explicitDataDir.isEmpty &&
          !resolved.isPortable &&
          !resolved.isVolatileTemp) {
        final exeDir = _parentPath(Platform.resolvedExecutable);
        if (exeDir.isNotEmpty) {
          final legacyDir = _joinPath(_joinPath(exeDir, 'portable'), 'data');
          migrateLegacyPortableDataIfNeeded(
            targetDirPath: dirPath,
            legacyPortableDirPath: legacyDir,
          );
        }
      }
    } else {
      final xdg = Platform.environment['XDG_DATA_HOME'];
      final home = Platform.environment['HOME'] ?? Directory.current.path;
      dirPath = (xdg != null && xdg.isNotEmpty)
          ? '$xdg/dev.meridian.singbox'
          : '$home/.local/share/dev.meridian.singbox';
    }

    await _ensureRuntimeDir(dirPath);
    _resolvedBaseDir = dirPath;
    return dirPath;
  }

  /// 应用缓存目录（Windows 为 `%LOCALAPPDATA%\dev.meridian.singbox\cache`）。
  ///
  /// 创建失败仅记录 [lastWriteError]，不向上抛异常。
  Future<String> getCacheDir() async {
    String dir;
    if (_overrideBaseDir != null && _overrideBaseDir.isNotEmpty) {
      dir = _joinPath(_overrideBaseDir, 'cache');
    } else if (Platform.isWindows) {
      dir = resolveWindowsCacheDir(
        overrideBaseDir: _overrideBaseDir,
        environment: Platform.environment,
        systemTempDir: Directory.systemTemp.path,
      );
    } else if (Platform.isMacOS) {
      final home = Platform.environment['HOME'] ?? Directory.current.path;
      dir = '$home/Library/Caches/dev.meridian.singbox';
    } else if (Platform.isLinux) {
      final xdg = Platform.environment['XDG_CACHE_HOME'];
      final home = Platform.environment['HOME'] ?? Directory.current.path;
      dir = (xdg != null && xdg.isNotEmpty)
          ? '$xdg/dev.meridian.singbox'
          : '$home/.cache/dev.meridian.singbox';
    } else {
      final base = await getBaseDir();
      dir = _joinPath(base, 'cache');
    }

    try {
      await Directory(dir).create(recursive: true);
    } on FileSystemException catch (error) {
      _recordWriteError(error);
    }
    return dir;
  }

  Future<String> getRuntimeWorkDir() async {
    final base = await getBaseDir();
    final work = '$base/runtime';
    await _ensureRuntimeDir(base);
    return work;
  }

  /// 规则集本地缓存目录（`<base>/rulesets`）。
  ///
  /// 目录创建失败只记录 [lastWriteError]，和其余持久化路径一样不向上抛：
  /// 缓存不可写时配置合成会跳过未缓存的 remote 规则集，隧道仍能启动。
  Future<String> getRuleSetsDir() async {
    final base = await getBaseDir();
    final dir = '$base${Platform.pathSeparator}rulesets';
    try {
      await Directory(dir).create(recursive: true);
    } on FileSystemException catch (error) {
      _recordWriteError(error);
    }
    return dir;
  }

  /// 最近一次落盘失败的原因；为 null 表示上次写入成功。
  ///
  /// 数据目录可能被系统策略、杀软或受管环境（EDR）拒绝写入。这里只记录、
  /// 不向上抛异常：一次持久化失败不该让整个界面停在启动白屏
  /// （见 main.dart 的启动兜底与顶部告警条）。
  String? lastWriteError;
  String? _recipeReadError;
  String? get recipeReadError => _recipeReadError;
  Future<void> _writeQueue = Future<void>.value();
  Zone? _writeQueueZone;
  bool _writeInFlight = false;

  Future<void> _enqueueWrite(Future<void> Function() action) {
    final zone = Zone.current;
    final Future<void> next;
    if (!_writeInFlight || !identical(_writeQueueZone, zone)) {
      next = action();
    } else {
      next = _writeQueue.then(
        (_) => action(),
        onError: (_) => action(),
      );
    }
    _writeQueueZone = zone;
    _writeInFlight = true;
    final tracked = next.catchError((_) {});
    _writeQueue = tracked;
    tracked.whenComplete(() {
      if (identical(_writeQueue, tracked)) {
        _writeInFlight = false;
      }
    });
    return next;
  }

  /// 释放存储资源（当前 SQLite 存储按操作开关句柄，此方法为兼容清理钩子）。
  void close() {}

  SqliteConfigStore _storeFor(String base) =>
      SqliteConfigStore.inDirectory(base);

  Future<void> _ensureRuntimeDir(String base) async {
    try {
      await Directory('$base/runtime').create(recursive: true);
    } on FileSystemException catch (error) {
      _recordWriteError(error);
    }
  }

  void _recordWriteError(FileSystemException error) {
    _recordStorageError(error, path: error.path);
  }

  void _recordStorageError(Object error, {String? path}) {
    if (error is FileSystemException) {
      lastWriteError = error.message;
      stderr.writeln(
        'StorageService: 写入失败 ${path ?? error.path ?? ''}: ${error.message}',
      );
      return;
    }
    if (error is SqliteException) {
      lastWriteError = error.message;
      stderr.writeln(
        'StorageService: SQLite 操作失败 ${path ?? ''}: ${error.message}',
      );
      return;
    }
    lastWriteError = '$error';
    stderr.writeln('StorageService: 存储操作失败 ${path ?? ''}: $error');
  }

  bool _safeWrite(void Function() action, {String? path}) {
    try {
      action();
      lastWriteError = null;
      return true;
    } on SqliteException catch (error) {
      _recordStorageError(error, path: path);
      return false;
    } on FileSystemException catch (error) {
      _recordWriteError(error);
      return false;
    }
  }

  T _safeRead<T>(T Function() action, T fallback, {String? path}) {
    try {
      return action();
    } on SqliteException catch (error) {
      _recordStorageError(error, path: path);
      return fallback;
    } on FileSystemException catch (error) {
      _recordWriteError(error);
      return fallback;
    } on FormatException catch (error) {
      _recordStorageError(error, path: path);
      return fallback;
    }
  }

  static const String _recipeReadErrorMessage =
      '无法读取 generator_recipes.json，已保留原文件。请修复文件后重新载入，当前仅可临时使用内置方案。';

  /// 一次性无损导入旧 JSON 文件至 `meridian.db`，不删除任何原文件。
  ///
  /// 若同时触发了旧版 `profiles.json` / `settings.json` → 三层模型的转换，
  /// 返回对应的 [StorageMigrationResult]。
  Future<StorageMigrationResult?> _ensureJsonMigratedIfNeeded(
    String base,
  ) async {
    final store = _storeFor(base);
    final migratedAt = _safeRead<String?>(
      () => store.getMeta(SqliteConfigStore.metaJsonMigratedAt),
      null,
      path: store.dbPath,
    );
    if (migratedAt != null) return null;

    final appSettingsFile = File(
      _joinPath(base, StorageMigrator.appSettingsFileName),
    );
    final subsFile = File(
      _joinPath(base, StorageMigrator.subscriptionsFileName),
    );
    final configsFile = File(
      _joinPath(base, StorageMigrator.kernelConfigsFileName),
    );
    final recipesFile = File(
      _joinPath(base, StorageMigrator.legacyRecipesFileName),
    );
    final deployFile = File(_joinPath(base, 'deploy_settings.json'));
    final journalFile = File(_joinPath(base, 'system_proxy_journal.json'));
    final profilesFile = File(
      _joinPath(base, StorageMigrator.legacyProfilesFileName),
    );
    final settingsFile = File(
      _joinPath(base, StorageMigrator.legacySettingsFileName),
    );
    final activeProfileFile = File(
      _joinPath(base, StorageMigrator.legacyActiveProfileFileName),
    );

    final hasAnyJsonFile =
        appSettingsFile.existsSync() ||
        subsFile.existsSync() ||
        configsFile.existsSync() ||
        recipesFile.existsSync() ||
        deployFile.existsSync() ||
        journalFile.existsSync() ||
        profilesFile.existsSync() ||
        settingsFile.existsSync() ||
        activeProfileFile.existsSync();
    if (!hasAnyJsonFile) return null;

    AppSettingsBundle? appSettingsBundle;
    if (appSettingsFile.existsSync()) {
      try {
        final decoded = jsonDecode(await appSettingsFile.readAsString());
        if (decoded is Map) {
          appSettingsBundle = AppSettingsBundle.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      } catch (_) {}
    }

    List<Subscription>? subscriptions;
    if (subsFile.existsSync()) {
      try {
        final decoded = jsonDecode(await subsFile.readAsString());
        final list = decoded is Map
            ? (decoded['subscriptions'] as List? ?? const <dynamic>[])
            : (decoded is List ? decoded : const <dynamic>[]);
        subscriptions = list
            .whereType<Map>()
            .map(
              (item) => Subscription.fromJson(Map<String, dynamic>.from(item)),
            )
            .toList();
      } catch (_) {}
    }

    List<KernelConfig>? kernelConfigs;
    String? activeKernelConfigId;
    if (configsFile.existsSync()) {
      try {
        final decoded = jsonDecode(await configsFile.readAsString());
        if (decoded is Map) {
          final rawList = decoded['configs'] as List? ?? const <dynamic>[];
          kernelConfigs = rawList
              .whereType<Map>()
              .map(
                (item) =>
                    KernelConfig.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList();
          final rawActive = (decoded['activeConfigId'] as String?)?.trim();
          if (rawActive != null && rawActive.isNotEmpty) {
            activeKernelConfigId = rawActive;
          }
        }
      } catch (_) {}
    }

    List<ConfigGeneratorRecipe>? generatorRecipes;
    var hadRecipeParseError = false;
    if (recipesFile.existsSync()) {
      try {
        final decoded = jsonDecode(await recipesFile.readAsString());
        if (decoded is! List) {
          throw const FormatException('generator_recipes.json must be a list');
        }
        generatorRecipes = decoded
            .cast<Map>()
            .map(
              (item) => ConfigGeneratorRecipe.fromJson(
                Map<String, dynamic>.from(item),
              ),
            )
            .toList();
      } catch (_) {
        hadRecipeParseError = true;
        _recipeReadError = _recipeReadErrorMessage;
      }
    }

    OpenWrtDeploySettings? deploySettings;
    if (deployFile.existsSync()) {
      try {
        final decoded = jsonDecode(await deployFile.readAsString());
        if (decoded is Map) {
          deploySettings = OpenWrtDeploySettings.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      } catch (_) {}
    }

    SystemProxyJournal? systemProxyJournal;
    if (journalFile.existsSync()) {
      try {
        systemProxyJournal = SystemProxyJournal.fromJsonString(
          await journalFile.readAsString(),
        );
      } catch (_) {}
    }

    List<ProfileEntry>? legacyProfiles;
    if (profilesFile.existsSync()) {
      try {
        final decoded = jsonDecode(await profilesFile.readAsString());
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

    AppSettings? legacySettings;
    if (settingsFile.existsSync()) {
      try {
        final decoded = jsonDecode(await settingsFile.readAsString());
        if (decoded is Map) {
          legacySettings = AppSettings.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      } catch (_) {}
    }

    String? activeProfileId;
    if (activeProfileFile.existsSync()) {
      try {
        final raw = (await activeProfileFile.readAsString()).trim();
        if (raw.isNotEmpty) activeProfileId = raw;
      } catch (_) {}
    }

    StorageMigrationResult? legacyMigrationResult;
    final hasThreeLayerInDb = _safeRead<bool>(
      () => store.hasSubscriptions() || store.hasKernelConfigs(),
      false,
      path: store.dbPath,
    );
    if (!hasThreeLayerInDb && subscriptions == null && kernelConfigs == null) {
      legacyMigrationResult = await const StorageMigrator()
          .migrateDirectoryIfNeeded(base);
      if (legacyMigrationResult != null) {
        subscriptions = legacyMigrationResult.subscriptions;
        kernelConfigs = legacyMigrationResult.kernelConfigs;
        activeKernelConfigId = legacyMigrationResult.activeKernelConfigId;
        appSettingsBundle ??= legacyMigrationResult.settingsBundle;
      }
    }

    final hasPayloadToWrite =
        appSettingsBundle != null ||
        legacySettings != null ||
        subscriptions != null ||
        kernelConfigs != null ||
        generatorRecipes != null ||
        deploySettings != null ||
        systemProxyJournal != null ||
        legacyProfiles != null ||
        activeProfileId != null;

    if (!hasPayloadToWrite && hadRecipeParseError) {
      return null;
    }

    _safeWrite(() {
      store.applyMigrationBatch(
        SqliteMigrationBatch(
          appSettingsBundle: appSettingsBundle,
          legacySettings: legacySettings,
          subscriptions: subscriptions,
          kernelConfigs: kernelConfigs,
          activeKernelConfigId: activeKernelConfigId,
          generatorRecipes: generatorRecipes,
          deploySettings: deploySettings,
          systemProxyJournal: systemProxyJournal,
          legacyProfiles: legacyProfiles,
          activeProfileId: activeProfileId,
          markJsonMigrated: !hadRecipeParseError,
        ),
      );
    }, path: store.dbPath);

    return legacyMigrationResult;
  }

  Future<AppSettings> loadSettings() async {
    final base = await getBaseDir();
    await _ensureJsonMigratedIfNeeded(base);
    final store = _storeFor(base);
    return _safeRead<AppSettings>(
      () => store.loadLegacySettings() ?? const AppSettings(),
      const AppSettings(),
      path: store.dbPath,
    );
  }

  Future<void> saveSettings(AppSettings settings) {
    return _enqueueWrite(() async {
      final base = await getBaseDir();
      final store = _storeFor(base);
      _safeWrite(() => store.saveLegacySettings(settings), path: store.dbPath);
    });
  }

  Future<String?> loadActiveProfileId() async {
    final base = await getBaseDir();
    await _ensureJsonMigratedIfNeeded(base);
    final store = _storeFor(base);
    final id = _safeRead<String?>(
      () => store.getMeta(SqliteConfigStore.metaActiveProfileId)?.trim(),
      null,
      path: store.dbPath,
    );
    return (id == null || id.isEmpty) ? null : id;
  }

  Future<void> saveActiveProfileId(String id) {
    return _enqueueWrite(() async {
      final base = await getBaseDir();
      final store = _storeFor(base);
      _safeWrite(
        () => store.setMeta(SqliteConfigStore.metaActiveProfileId, id),
        path: store.dbPath,
      );
    });
  }

  Future<List<ProfileEntry>> loadProfiles() async {
    final base = await getBaseDir();
    await _ensureJsonMigratedIfNeeded(base);
    final store = _storeFor(base);
    final entries = _safeRead<List<ProfileEntry>>(
      () => store.loadLegacyProfiles(),
      const <ProfileEntry>[],
      path: store.dbPath,
    );
    if (entries.isEmpty) {
      return _seedStarterProfiles();
    }
    return entries;
  }

  Future<void> saveProfiles(List<ProfileEntry> profiles) {
    return _enqueueWrite(() async {
      final base = await getBaseDir();
      final store = _storeFor(base);
      _safeWrite(() => store.saveLegacyProfiles(profiles), path: store.dbPath);
    });
  }

  Future<List<ProfileEntry>> _seedStarterProfiles() async {
    const starterPayload = '''
vless://7c8d9e0f-1a2b-4c3d-8e9f-0a1b2c3d4e5f@hk-eqx-01.merdian.example:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.cloudflare.com&fp=chrome&pbk=mK7vR2xP9qL4wN8zB5tY1cF6hJ3dG0sA7uE2iO4pQ8A&sid=6ba85179e30d4fc2#香港%20Equinix%20Reality%2001
hysteria2://merdian-hy2-secret@tyo-bbix-02.merdian.example:8443?sni=tyo-bbix-02.merdian.example&alpn=h3#东京%20BBIX%20Hysteria2
trojan://merdian-trojan-pass@sgp-ntt-01.merdian.example:443?security=tls&sni=sgp-ntt-01.merdian.example&type=ws&path=%2Fws-stream&host=sgp-ntt-01.merdian.example#新加坡%20NTT%20Trojan
ss://YWVzLTI1Ni1nY206bWVyaWRpYW4tc3MtMjU2LWtleQ@lax-cn2-01.merdian.example:8388#洛杉矶%20GIA%20Shadowsocks
vless://3f4a5b6c-7d8e-4f9a-8b1c-2d3e4f5a6b7c@fra-decix-01.merdian.example:443?encryption=none&security=tls&sni=fra-decix-01.merdian.example&type=grpc&serviceName=merdian-tun#法兰克福%20DE-CIX%20gRPC
''';

    final parsed = ShareUriParser.parsePayload(starterPayload);
    final expireSec =
        DateTime.now().add(const Duration(days: 28)).millisecondsSinceEpoch ~/
        1000;
    final starterEntry = ProfileEntry(
      id: 'starter-global-mesh',
      name: '示例多协议节点组',
      kind: ProfileKind.builtIn,
      updatedAt: DateTime.now(),
      nodes: parsed.nodes,
      selectedOutboundTag: parsed.nodes.isNotEmpty
          ? parsed.nodes.first.tag
          : 'direct',
      quota: SubscriptionQuota(
        uploadBytes: 4 * 1024 * 1024 * 1024,
        downloadBytes: 38 * 1024 * 1024 * 1024,
        totalBytes: 200 * 1024 * 1024 * 1024,
        expireEpochSec: expireSec,
      ),
    );

    await saveProfiles([starterEntry]);
    await saveActiveProfileId(starterEntry.id);
    return [starterEntry];
  }

  /// 读取配置生成器方案列表；首次使用时写入内置场景预设。
  Future<List<ConfigGeneratorRecipe>> loadGeneratorRecipes() async {
    _recipeReadError = null;
    final base = await getBaseDir();
    await _ensureJsonMigratedIfNeeded(base);
    if (_recipeReadError != null) {
      return ConfigGeneratorCatalog.builtIns;
    }
    final store = _storeFor(base);
    final recipes = _safeRead<List<ConfigGeneratorRecipe>>(
      () => store.loadGeneratorRecipes(),
      const <ConfigGeneratorRecipe>[],
      path: store.dbPath,
    );
    if (recipes.isEmpty) {
      final builtIns = ConfigGeneratorCatalog.builtIns;
      await saveGeneratorRecipes(builtIns);
      return builtIns;
    }
    return _mergeBuiltInRecipes(recipes);
  }

  /// 补齐新增的内置场景预设，同时保留用户对方案的修改与自建方案。
  Future<List<ConfigGeneratorRecipe>> _mergeBuiltInRecipes(
    List<ConfigGeneratorRecipe> stored,
  ) async {
    final storedIds = stored.map((recipe) => recipe.id).toSet();
    final merged = List<ConfigGeneratorRecipe>.from(stored);
    var changed = false;

    for (final builtIn in ConfigGeneratorCatalog.builtIns) {
      if (storedIds.contains(builtIn.id)) continue;
      merged.add(builtIn);
      changed = true;
    }

    if (!changed) return stored;
    return merged;
  }

  /// 写入配置生成器方案列表至 SQLite。
  Future<void> saveGeneratorRecipes(
    List<ConfigGeneratorRecipe> recipes,
  ) {
    if (_recipeReadError != null) {
      lastWriteError = _recipeReadError;
      return Future<void>.value();
    }
    return _enqueueWrite(() async {
      final base = await getBaseDir();
      final store = _storeFor(base);
      _safeWrite(
        () => store.saveGeneratorRecipes(recipes),
        path: store.dbPath,
      );
    });
  }

  /// 读取 OpenWrt 部署设置；不存在或读取失败时返回默认网关地址。
  Future<OpenWrtDeploySettings> loadDeploySettings() async {
    final base = await getBaseDir();
    await _ensureJsonMigratedIfNeeded(base);
    final store = _storeFor(base);
    return _safeRead<OpenWrtDeploySettings>(
      () =>
          store.loadDeploySettings() ??
          OpenWrtDeploySettings.fromJson(const <String, dynamic>{
            'host': '192.168.31.1',
          }),
      OpenWrtDeploySettings.fromJson(const <String, dynamic>{
        'host': '192.168.31.1',
      }),
      path: store.dbPath,
    );
  }

  /// 写入 OpenWrt 部署设置至 SQLite（密码按调用方要求明文保存在本机）。
  Future<void> saveDeploySettings(OpenWrtDeploySettings settings) {
    return _enqueueWrite(() async {
      final base = await getBaseDir();
      final store = _storeFor(base);
      _safeWrite(() => store.saveDeploySettings(settings), path: store.dbPath);
    });
  }

  /// 读取系统代理接管日志；不存在或损坏时视为「未接管」。
  ///
  /// 损坏时返回 clean 而不是报错：日志读不出来时最安全的假设是「我们没有
  /// 改过系统代理」，乱恢复反而会覆盖用户当前的设置。
  Future<SystemProxyJournal> loadSystemProxyJournal() async {
    final base = await getBaseDir();
    await _ensureJsonMigratedIfNeeded(base);
    final store = _storeFor(base);
    return _safeRead<SystemProxyJournal>(
      () =>
          store.loadSystemProxyJournal() ??
          const SystemProxyJournal(dirty: false),
      const SystemProxyJournal(dirty: false),
      path: store.dbPath,
    );
  }

  /// 写入系统代理接管日志至 SQLite。
  ///
  /// 必须在真正改动系统代理**之前**调用并确认成功：这是崩溃后恢复的唯一
  /// 依据，先改系统再落盘等于没有保护。
  Future<void> saveSystemProxyJournal(SystemProxyJournal journal) {
    return _enqueueWrite(() async {
      final base = await getBaseDir();
      final store = _storeFor(base);
      _safeWrite(
        () => store.saveSystemProxyJournal(journal),
        path: store.dbPath,
      );
    });
  }

  // =========================================================================
  // 三层解耦持久化 API（SQLite `meridian.db` 存储）
  // =========================================================================

  /// 若检测到存量旧版 JSON 文件或 SQLite 内尚未迁移的旧表记录，
  /// 执行一次性无损迁移并落盘至 `meridian.db`。旧 JSON 文件保持原样不删除。
  Future<StorageMigrationResult?> ensureMigratedIfNeeded() async {
    final base = await getBaseDir();
    final fromJson = await _ensureJsonMigratedIfNeeded(base);
    if (fromJson != null) return fromJson;

    final store = _storeFor(base);
    final hasThreeLayer = _safeRead<bool>(
      () => store.hasSubscriptions() || store.hasKernelConfigs(),
      false,
      path: store.dbPath,
    );
    if (hasThreeLayer) return null;

    final legacyProfiles = _safeRead<List<ProfileEntry>>(
      () => store.loadLegacyProfiles(),
      const <ProfileEntry>[],
      path: store.dbPath,
    );
    final legacySettings = _safeRead<AppSettings?>(
      () => store.loadLegacySettings(),
      null,
      path: store.dbPath,
    );
    final legacyRecipes = _safeRead<List<ConfigGeneratorRecipe>>(
      () => store.loadGeneratorRecipes(),
      const <ConfigGeneratorRecipe>[],
      path: store.dbPath,
    );
    final hasLegacyInDb =
        legacyProfiles.isNotEmpty ||
        legacySettings != null ||
        legacyRecipes.isNotEmpty;
    if (!hasLegacyInDb) return null;

    final legacyActiveId = _safeRead<String?>(
      () => store.getMeta(SqliteConfigStore.metaActiveProfileId),
      null,
      path: store.dbPath,
    );
    final result = const StorageMigrator().migrateInMemory(
      legacySettings: legacySettings ?? const AppSettings(),
      legacyProfiles: legacyProfiles,
      legacyActiveProfileId: legacyActiveId,
      legacyRecipes: legacyRecipes,
    );
    _safeWrite(() {
      store.applyMigrationBatch(
        SqliteMigrationBatch(
          appSettingsBundle: result.settingsBundle,
          subscriptions: result.subscriptions,
          kernelConfigs: result.kernelConfigs,
          activeKernelConfigId: result.activeKernelConfigId,
          markJsonMigrated: false,
        ),
      );
    }, path: store.dbPath);
    return result;
  }

  Future<AppSettingsBundle> loadAppSettingsBundle() async {
    await ensureMigratedIfNeeded();
    final base = await getBaseDir();
    final store = _storeFor(base);
    return _safeRead<AppSettingsBundle>(
      () => store.loadAppSettingsBundle() ?? const AppSettingsBundle(),
      const AppSettingsBundle(),
      path: store.dbPath,
    );
  }

  Future<void> saveAppSettingsBundle(AppSettingsBundle bundle) {
    return _enqueueWrite(() async {
      final base = await getBaseDir();
      final store = _storeFor(base);
      _safeWrite(
        () => store.saveAppSettingsBundle(bundle),
        path: store.dbPath,
      );
    });
  }

  Future<List<Subscription>> loadSubscriptions() async {
    await ensureMigratedIfNeeded();
    final base = await getBaseDir();
    final store = _storeFor(base);
    final hasSaved = _safeRead<bool>(
      () => store.hasSubscriptions(),
      false,
      path: store.dbPath,
    );
    if (!hasSaved) {
      return _seedStarterSubscriptions();
    }
    return _safeRead<List<Subscription>>(
      () => store.loadSubscriptions(),
      const <Subscription>[],
      path: store.dbPath,
    );
  }

  Future<void> saveSubscriptions(List<Subscription> subscriptions) {
    return _enqueueWrite(() async {
      final base = await getBaseDir();
      final store = _storeFor(base);
      _safeWrite(
        () => store.saveSubscriptions(subscriptions),
        path: store.dbPath,
      );
    });
  }

  Future<({List<KernelConfig> configs, String activeConfigId})>
  loadKernelConfigs() async {
    await ensureMigratedIfNeeded();
    final base = await getBaseDir();
    final store = _storeFor(base);
    final loaded = _safeRead<
      ({List<KernelConfig> configs, String? activeConfigId})
    >(
      () => store.loadKernelConfigs(),
      (configs: const <KernelConfig>[], activeConfigId: null),
      path: store.dbPath,
    );
    if (loaded.configs.isEmpty) {
      final builtIns = KernelConfigCatalog.builtIns(timestamp: DateTime.now());
      const activeId = KernelConfigCatalog.defaultManagedId;
      await saveKernelConfigs(builtIns, activeConfigId: activeId);
      return (configs: builtIns, activeConfigId: activeId);
    }
    final merged = _mergeBuiltInKernelConfigs(loaded.configs);
    final rawActive = loaded.activeConfigId?.trim() ?? '';
    final activeId = merged.any((c) => c.id == rawActive)
        ? rawActive
        : merged.first.id;
    return (configs: merged, activeConfigId: activeId);
  }

  Future<void> saveKernelConfigs(
    List<KernelConfig> configs, {
    required String activeConfigId,
  }) {
    return _enqueueWrite(() async {
      final base = await getBaseDir();
      final store = _storeFor(base);
      _safeWrite(
        () => store.saveKernelConfigs(configs, activeConfigId: activeConfigId),
        path: store.dbPath,
      );
    });
  }

  List<KernelConfig> _mergeBuiltInKernelConfigs(List<KernelConfig> stored) {
    final storedIds = stored.map((c) => c.id).toSet();
    final merged = List<KernelConfig>.from(stored);
    for (final builtIn in KernelConfigCatalog.builtIns(timestamp: DateTime.now())) {
      if (!storedIds.contains(builtIn.id)) {
        merged.add(builtIn);
      }
    }
    return merged;
  }

  Future<List<Subscription>> _seedStarterSubscriptions() async {
    const starterPayload = '''
vless://7c8d9e0f-1a2b-4c3d-8e9f-0a1b2c3d4e5f@hk-eqx-01.merdian.example:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.cloudflare.com&fp=chrome&pbk=mK7vR2xP9qL4wN8zB5tY1cF6hJ3dG0sA7uE2iO4pQ8A&sid=6ba85179e30d4fc2#香港%20Equinix%20Reality%2001
hysteria2://merdian-hy2-secret@tyo-bbix-02.merdian.example:8443?sni=tyo-bbix-02.merdian.example&alpn=h3#东京%20BBIX%20Hysteria2
trojan://merdian-trojan-pass@sgp-ntt-01.merdian.example:443?security=tls&sni=sgp-ntt-01.merdian.example&type=ws&path=%2Fws-stream&host=sgp-ntt-01.merdian.example#新加坡%20NTT%20Trojan
ss://YWVzLTI1Ni1nY206bWVyaWRpYW4tc3MtMjU2LWtleQ@lax-cn2-01.merdian.example:8388#洛杉矶%20GIA%20Shadowsocks
vless://3f4a5b6c-7d8e-4f9a-8b1c-2d3e4f5a6b7c@fra-decix-01.merdian.example:443?encryption=none&security=tls&sni=fra-decix-01.merdian.example&type=grpc&serviceName=merdian-tun#法兰克福%20DE-CIX%20gRPC
''';
    final nodes = ShareUriParser.parseNodesOnly(starterPayload);
    final expireSec =
        DateTime.now().add(const Duration(days: 28)).millisecondsSinceEpoch ~/
        1000;
    final starter = Subscription(
      id: 'starter-global-mesh',
      name: '示例多协议节点组',
      kind: SubscriptionKind.builtIn,
      enabled: true,
      updatedAt: DateTime.now(),
      nodes: nodes,
      quota: SubscriptionQuota(
        uploadBytes: 4 * 1024 * 1024 * 1024,
        downloadBytes: 38 * 1024 * 1024 * 1024,
        totalBytes: 200 * 1024 * 1024 * 1024,
        expireEpochSec: expireSec,
      ),
    );
    await saveSubscriptions([starter]);
    return [starter];
  }
}
