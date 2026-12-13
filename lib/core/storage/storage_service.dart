import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/app_settings.dart';
import '../models/app_settings_bundle.dart';
import '../models/config_generator_recipe.dart';
import '../models/deploy_settings.dart';
import '../models/kernel_config.dart';
import '../models/profile_entry.dart';
import '../models/subscription.dart';
import '../parser/share_uri_parser.dart';
import '../system_proxy/system_proxy_snapshot.dart';
import 'storage_migrator.dart';

/// Windows 便携包标记文件。
///
/// 只有便携 ZIP 里会带这个文件；Inno / WiX 安装目录不带，避免安装版把数据
/// 写到 `Program Files` 旁边。
const String kPortableMarkerFileName = 'portable.flag';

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

  Future<void> _ensureRuntimeDir(String base) async {
    try {
      await Directory('$base/runtime').create(recursive: true);
    } on FileSystemException catch (error) {
      _recordWriteError(error);
    }
  }

  Future<void> _writeJsonAtomically(
    File tmp,
    File target,
    String encoded,
  ) async {
    try {
      await tmp.writeAsString(encoded, flush: true);
      await _renameReplacing(tmp, target);
      lastWriteError = null;
    } on FileSystemException catch (error) {
      _recordWriteError(error);
    }
  }

  /// Windows 上目标文件可能被杀软 / 索引器短暂占用；rename 失败时先删除
  /// 旧文件再重试几次。POSIX 的 rename 本身是原子替换，不需要这段逻辑。
  Future<void> _renameReplacing(File source, File target) async {
    for (var attempt = 0; ; attempt++) {
      try {
        await source.rename(target.path);
        return;
      } on FileSystemException {
        if (!Platform.isWindows || attempt >= 4) rethrow;
        try {
          if (await target.exists()) await target.delete();
        } on FileSystemException {
          // 占用方还没释放，等下一轮。
        }
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    }
  }

  Future<void> _writeText(File target, String contents) async {
    try {
      await target.writeAsString(contents, flush: true);
      lastWriteError = null;
    } on FileSystemException catch (error) {
      _recordWriteError(error);
    }
  }

  void _recordWriteError(FileSystemException error) {
    lastWriteError = error.message;
    stderr.writeln(
      'StorageService: 写入失败 ${error.path ?? ''}: ${error.message}',
    );
  }

  Future<AppSettings> loadSettings() async {
    final base = await getBaseDir();
    final file = File('$base/settings.json');
    if (!file.existsSync()) {
      return const AppSettings();
    }
    try {
      final raw = await file.readAsString();
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return AppSettings.fromJson(map);
    } catch (_) {
      return const AppSettings();
    }
  }

  Future<void> saveSettings(AppSettings settings) async {
    final base = await getBaseDir();
    final file = File('$base/settings.json');
    final tmp = File('$base/settings.json.tmp');
    await _writeJsonAtomically(
      tmp,
      file,
      const JsonEncoder.withIndent('  ').convert(settings.toJson()),
    );
  }

  Future<String?> loadActiveProfileId() async {
    final base = await getBaseDir();
    final file = File('$base/active_profile.txt');
    if (!file.existsSync()) return null;
    final id = (await file.readAsString()).trim();
    return id.isEmpty ? null : id;
  }

  Future<void> saveActiveProfileId(String id) async {
    final base = await getBaseDir();
    final file = File('$base/active_profile.txt');
    await _writeText(file, id);
  }

  Future<List<ProfileEntry>> loadProfiles() async {
    final base = await getBaseDir();
    final indexFile = File('$base/profiles.json');
    if (!indexFile.existsSync()) {
      return _seedStarterProfiles();
    }
    try {
      final raw = await indexFile.readAsString();
      final list = jsonDecode(raw) as List<dynamic>;
      final entries = list
          .whereType<Map>()
          .map((item) => ProfileEntry.fromJson(Map<String, dynamic>.from(item)))
          .toList();
      if (entries.isEmpty) {
        return _seedStarterProfiles();
      }
      return entries;
    } catch (_) {
      return _seedStarterProfiles();
    }
  }

  Future<void> saveProfiles(List<ProfileEntry> profiles) async {
    final base = await getBaseDir();
    final indexFile = File('$base/profiles.json');
    final tmp = File('$base/profiles.json.tmp');
    final encoded = const JsonEncoder.withIndent(
      '  ',
    ).convert(profiles.map((p) => p.toJson()).toList());
    await _writeJsonAtomically(tmp, indexFile, encoded);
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
    final file = File('$base/generator_recipes.json');
    if (!file.existsSync()) {
      final builtIns = ConfigGeneratorCatalog.builtIns;
      await saveGeneratorRecipes(builtIns);
      return builtIns;
    }
    try {
      final raw = await file.readAsString();
      final list = jsonDecode(raw) as List<dynamic>;
      final recipes = list
          .cast<Map>()
          .map(
            (item) => ConfigGeneratorRecipe.fromJson(
              Map<String, dynamic>.from(item),
            ),
          )
          .toList();
      if (recipes.isEmpty) return ConfigGeneratorCatalog.builtIns;
      return _mergeBuiltInRecipes(recipes);
    } catch (_) {
      _recipeReadError = '无法读取 generator_recipes.json，已保留原文件。请修复文件后重新载入，当前仅可临时使用内置方案。';
      return ConfigGeneratorCatalog.builtIns;
    }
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

  /// 原子写入配置生成器方案列表。
  Future<void> saveGeneratorRecipes(
    List<ConfigGeneratorRecipe> recipes,
  ) async {
    if (_recipeReadError != null) {
      lastWriteError = _recipeReadError;
      return;
    }
    final base = await getBaseDir();
    final file = File('$base/generator_recipes.json');
    final tmp = File('$base/generator_recipes.json.tmp');
    final encoded = const JsonEncoder.withIndent(
      '  ',
    ).convert(recipes.map((recipe) => recipe.toJson()).toList());
    await _writeJsonAtomically(tmp, file, encoded);
  }

  /// 读取 OpenWrt 部署设置；文件不存在或解析失败时返回默认网关地址。
  Future<OpenWrtDeploySettings> loadDeploySettings() async {
    final base = await getBaseDir();
    final file = File('$base/deploy_settings.json');
    if (!file.existsSync()) {
      return OpenWrtDeploySettings.fromJson(const <String, dynamic>{
        'host': '192.168.31.1',
      });
    }
    try {
      final raw = await file.readAsString();
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return OpenWrtDeploySettings.fromJson(map);
    } catch (_) {
      return OpenWrtDeploySettings.fromJson(const <String, dynamic>{
        'host': '192.168.31.1',
      });
    }
  }

  /// 原子写入 OpenWrt 部署设置（密码按调用方要求明文保存在本机）。
  Future<void> saveDeploySettings(OpenWrtDeploySettings settings) async {
    final base = await getBaseDir();
    final file = File('$base/deploy_settings.json');
    final tmp = File('$base/deploy_settings.json.tmp');
    await _writeJsonAtomically(
      tmp,
      file,
      const JsonEncoder.withIndent('  ').convert(settings.toJson()),
    );
  }

  /// 读取系统代理接管日志；文件不存在或损坏时视为「未接管」。
  ///
  /// 损坏时返回 clean 而不是报错：日志读不出来时最安全的假设是「我们没有
  /// 改过系统代理」，乱恢复反而会覆盖用户当前的设置。
  Future<SystemProxyJournal> loadSystemProxyJournal() async {
    final base = await getBaseDir();
    final file = File('$base/system_proxy_journal.json');
    if (!file.existsSync()) return const SystemProxyJournal(dirty: false);
    try {
      return SystemProxyJournal.fromJsonString(await file.readAsString());
    } catch (_) {
      return const SystemProxyJournal(dirty: false);
    }
  }

  /// 原子写入系统代理接管日志。
  ///
  /// 必须在真正改动系统代理**之前**调用并确认成功：这是崩溃后恢复的唯一
  /// 依据，先改系统再落盘等于没有保护。
  Future<void> saveSystemProxyJournal(SystemProxyJournal journal) async {
    final base = await getBaseDir();
    final file = File('$base/system_proxy_journal.json');
    final tmp = File('$base/system_proxy_journal.json.tmp');
    await _writeJsonAtomically(tmp, file, journal.toJsonString());
  }

  // =========================================================================
  // 三层解耦持久化 API：subscriptions.json / kernel_configs.json / app_settings.json
  // =========================================================================

  /// 若检测到存量旧版文件且尚未生成新三层文件，执行一次性无损迁移并落盘。
  /// 旧文件保持原样不删除，方便必要时回退。
  Future<StorageMigrationResult?> ensureMigratedIfNeeded() async {
    final base = await getBaseDir();
    final result = await const StorageMigrator().migrateDirectoryIfNeeded(base);
    if (result == null) return null;
    await saveSubscriptions(result.subscriptions);
    await saveKernelConfigs(
      result.kernelConfigs,
      activeConfigId: result.activeKernelConfigId,
    );
    await saveAppSettingsBundle(result.settingsBundle);
    return result;
  }

  Future<AppSettingsBundle> loadAppSettingsBundle() async {
    await ensureMigratedIfNeeded();
    final base = await getBaseDir();
    final file = File('$base/${StorageMigrator.appSettingsFileName}');
    if (!file.existsSync()) {
      return const AppSettingsBundle();
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        return AppSettingsBundle.fromJson(Map<String, dynamic>.from(decoded));
      }
      return const AppSettingsBundle();
    } catch (_) {
      return const AppSettingsBundle();
    }
  }

  Future<void> saveAppSettingsBundle(AppSettingsBundle bundle) async {
    final base = await getBaseDir();
    final file = File('$base/${StorageMigrator.appSettingsFileName}');
    final tmp = File('$base/${StorageMigrator.appSettingsFileName}.tmp');
    await _writeJsonAtomically(
      tmp,
      file,
      const JsonEncoder.withIndent('  ').convert(bundle.toJson()),
    );
  }

  Future<List<Subscription>> loadSubscriptions() async {
    await ensureMigratedIfNeeded();
    final base = await getBaseDir();
    final file = File('$base/${StorageMigrator.subscriptionsFileName}');
    if (!file.existsSync()) {
      return _seedStarterSubscriptions();
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      final list = decoded is Map
          ? (decoded['subscriptions'] as List? ?? const <dynamic>[])
          : (decoded is List ? decoded : const <dynamic>[]);
      return list
          .whereType<Map>()
          .map(
            (item) => Subscription.fromJson(Map<String, dynamic>.from(item)),
          )
          .toList();
    } catch (_) {
      return _seedStarterSubscriptions();
    }
  }

  Future<void> saveSubscriptions(List<Subscription> subscriptions) async {
    final base = await getBaseDir();
    final file = File('$base/${StorageMigrator.subscriptionsFileName}');
    final tmp = File('$base/${StorageMigrator.subscriptionsFileName}.tmp');
    final payload = <String, dynamic>{
      'schemaVersion': 1,
      'subscriptions': subscriptions.map((s) => s.toJson()).toList(),
    };
    await _writeJsonAtomically(
      tmp,
      file,
      const JsonEncoder.withIndent('  ').convert(payload),
    );
  }

  Future<({List<KernelConfig> configs, String activeConfigId})>
  loadKernelConfigs() async {
    await ensureMigratedIfNeeded();
    final base = await getBaseDir();
    final file = File('$base/${StorageMigrator.kernelConfigsFileName}');
    if (!file.existsSync()) {
      final builtIns = KernelConfigCatalog.builtIns(timestamp: DateTime.now());
      const activeId = KernelConfigCatalog.defaultManagedId;
      await saveKernelConfigs(builtIns, activeConfigId: activeId);
      return (configs: builtIns, activeConfigId: activeId);
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) {
        final builtIns = KernelConfigCatalog.builtIns(timestamp: DateTime.now());
        return (
          configs: builtIns,
          activeConfigId: KernelConfigCatalog.defaultManagedId,
        );
      }
      final rawList = decoded['configs'] as List? ?? const <dynamic>[];
      final stored = rawList
          .whereType<Map>()
          .map(
            (item) => KernelConfig.fromJson(Map<String, dynamic>.from(item)),
          )
          .toList();
      final merged = _mergeBuiltInKernelConfigs(stored);
      final rawActive = (decoded['activeConfigId'] as String?)?.trim() ?? '';
      final activeId = merged.any((c) => c.id == rawActive)
          ? rawActive
          : merged.first.id;
      return (configs: merged, activeConfigId: activeId);
    } catch (_) {
      final builtIns = KernelConfigCatalog.builtIns(timestamp: DateTime.now());
      return (
        configs: builtIns,
        activeConfigId: KernelConfigCatalog.defaultManagedId,
      );
    }
  }

  Future<void> saveKernelConfigs(
    List<KernelConfig> configs, {
    required String activeConfigId,
  }) async {
    final base = await getBaseDir();
    final file = File('$base/${StorageMigrator.kernelConfigsFileName}');
    final tmp = File('$base/${StorageMigrator.kernelConfigsFileName}.tmp');
    final payload = <String, dynamic>{
      'schemaVersion': 1,
      'activeConfigId': activeConfigId,
      'configs': configs.map((c) => c.toJson()).toList(),
    };
    await _writeJsonAtomically(
      tmp,
      file,
      const JsonEncoder.withIndent('  ').convert(payload),
    );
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
