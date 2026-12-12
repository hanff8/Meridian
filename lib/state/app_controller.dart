import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/clash_api/clash_api_client.dart';
import '../core/clash_api/clash_api_secret.dart';
import '../core/config/config_importer.dart';
import '../core/config/config_policy.dart';
import '../core/config/config_synthesizer.dart';
import '../core/config/dns_route_builder.dart';
import '../core/config/dynamic_rule_parser.dart';
import '../core/config/outbound_graph.dart';
import '../core/config/rule_set_catalog.dart';
import '../core/config/rule_set_service.dart';
import '../core/config/strategy_groups.dart';
import '../core/engine/ffi_engine.dart';
import '../core/engine/mobile_engine.dart';
import '../core/engine/sing_box_engine.dart';
import '../core/engine/core_download_service.dart';
import '../core/engine/core_watchdog.dart';
import '../core/engine/subprocess_engine.dart';
import '../core/models/app_settings.dart';
import '../core/models/dns_connection_record.dart';
import '../core/models/dns_route_options.dart';
import '../core/models/profile_entry.dart';
import '../core/models/proxy_node.dart';
import '../core/models/strategy_group_config.dart';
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
       _macosTunHelper = macosTunHelper ?? MacosTunHelper();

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

  AppSettings _settings = const AppSettings();
  AppSettings get settings => _settings;

  /// 仅承载主题明暗的 [ValueListenable]。
  ///
  /// 根节点只监听它，避免任何 AppController 通知（例如一次设置保存）都把
  /// 整个 `MaterialApp` 连同当前页面重建一遍。
  final ValueNotifier<bool> _darkMode = ValueNotifier<bool>(false);
  ValueListenable<bool> get darkModeListenable => _darkMode;

  /// 每次通知前同步主题值；值未变化时 [ValueNotifier] 不会触发监听者。
  @override
  void notifyListeners() {
    _darkMode.value = _settings.darkMode;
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
  AppSettings get effectiveSettings => _settings.copyWith(
    mixedPort: _effectiveMixedPort ?? _settings.mixedPort,
    clashApiPort: _effectiveClashApiPort ?? _settings.clashApiPort,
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

  List<ProfileEntry> _profiles = const [];
  List<ProfileEntry> get profiles => List.unmodifiable(_profiles);

  String _activeProfileId = '';
  String get activeProfileId => _activeProfileId;

  /// 当前配置文件里无法在界面中编辑的 DNS / 路由规则。
  ///
  /// 只放在内存里（不持久化）：它们是「当前生效配置」的派生物，切换配置
  /// 后立即重算。非空时「路由与 DNS」页会提示用户这些规则运行时仍然生效。
  List<Map<String, dynamic>> _unsupportedDnsRules = const [];
  List<Map<String, dynamic>> get unsupportedDnsRules =>
      List.unmodifiable(_unsupportedDnsRules);

  List<Map<String, dynamic>> _unsupportedRouteRules = const [];
  List<Map<String, dynamic>> get unsupportedRouteRules =>
      List.unmodifiable(_unsupportedRouteRules);

  /// 最近一次配置导入的说明（没有 dns 块、服务器角色无法识别等）。
  List<String> _configImportNotes = const [];
  List<String> get configImportNotes => List.unmodifiable(_configImportNotes);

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
  ///
  /// 合成运行配置时传给 [ConfigSynthesizer.synthesize]，把已缓存的 remote
  /// 条目改写为 `type: local`，内核启动 / 热重载零网络 I/O。
  Map<String, String> _localRuleSetPaths = const {};

  /// 最近一次成功启动 / 热重载的运行配置，用于热重载失败时回滚保活。
  String? _lastGoodConfigJson;

  ProfileEntry? get activeProfile {
    if (_profiles.isEmpty) return null;
    for (final p in _profiles) {
      if (p.id == _activeProfileId) return p;
    }
    return _profiles.first;
  }

  /// 把「真实 tag」恢复成精简合成的约定名，返回设置是否发生变化。
  ///
  /// 规则与最终出口的引用也一并改回逻辑名，见
  /// [resetDnsRouteTagsToGenerated]；当前订阅里真实存在的节点 tag 与 `auto`
  /// 组一并传入，避免重启时把用户指向节点或 `auto` 的分流规则误复位成 `proxy`。
  bool _resetDnsRouteTagsToGenerated(ProfileEntry profile) {
    final validOutboundTags = <String>{
      if (profile.nodes.isNotEmpty) 'auto',
      for (final node in profile.nodes)
        if (node.tag.trim().isNotEmpty) node.tag.trim(),
    };
    final reset = resetDnsRouteTagsToGenerated(
      _settings,
      validOutboundTags: validOutboundTags,
    );
    if (identical(reset, _settings)) return false;
    _settings = reset;
    return true;
  }

  /// 应用当前配置后，把配置文件里的 DNS / 路由反向写回设置。
  ///
  /// 「覆盖原配置」关闭（默认）时配置文件是运行时的唯一真源，界面必须
  /// 展示它的真实内容而不是另一份设置。只有带 rawSingBoxJson 的配置需要
  /// 反向导入：精简合成的订阅本来就由设置生成，反向覆盖只会把用户设置改乱。
  ///
  /// [preserveUserOverrides] 为 true 时用于启动恢复与订阅刷新：保留已持久化
  /// 的覆盖开关、用户在覆盖模式下自定义的 DNS/路由设置，以及混合模式下的
  /// 动态分流规则（`dyn-*`），防止重启或刷新后已配置的分流规则丢失。
  ///
  /// 必须在 [reloadTunnelIfRunning] 之前调用，否则热重载用的还是旧设置。
  Future<void> _syncDnsRouteFromActiveProfile({
    bool preserveUserOverrides = false,
  }) async {
    final profile = activeProfile;
    if (profile == null) {
      // 没有活动配置时仍要扫描用户自定义规则集，规则集页不能空白。
      await refreshRuleSetStatuses();
      return;
    }

    if (!profile.hasRawJson) {
      // 切回由设置生成的配置：真实 tag 恢复默认，其余 DNS / 路由设置保留
      // 用户值（精简合成正是按这些值生成配置的）。
      _unsupportedDnsRules = const [];
      _unsupportedRouteRules = const [];
      _configImportNotes = const [];
      if (_resetDnsRouteTagsToGenerated(profile)) {
        await _storage.saveSettings(_settings);
      }
      await refreshRuleSetStatuses();
      return;
    }

    Map<String, dynamic>? config;
    try {
      final decoded = jsonDecode(profile.rawSingBoxJson!);
      if (decoded is Map) config = Map<String, dynamic>.from(decoded);
    } catch (_) {
      config = null;
    }
    if (config == null) {
      _unsupportedDnsRules = const [];
      _unsupportedRouteRules = const [];
      _configImportNotes = const ['配置文件不是合法的 JSON 对象，未同步 DNS 与路由设置'];
      await refreshRuleSetStatuses();
      return;
    }

    final result = preserveUserOverrides
        ? syncDnsRouteFromConfigPreservingUserChanges(config, _settings)
        : importDnsRouteFromConfig(config, _settings);
    _settings = result.settings;
    _unsupportedDnsRules = result.unsupportedDnsRules;
    _unsupportedRouteRules = result.unsupportedRouteRules;
    _configImportNotes = result.notes;
    await _storage.saveSettings(_settings);
    await refreshRuleSetStatuses();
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

    final entries = List<RouteRuleSetEntry>.from(updated.routeRuleSets);
    final existingTags = <String>{
      for (final entry in entries)
        if (entry.tag.trim().isNotEmpty) entry.tag.trim(),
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

  /// 未连接内核时，从当前生效配置推导出的策略组缓存。
  ///
  /// `displayGroups` 会被仪表盘以秒级频率重建，而重新合成配置需要
  /// 遍历全部节点并序列化 JSON。这里按「影响组的输入」缓存结果，
  /// 输入变化由各写入口显式调用 [_invalidateConfigGroupsCache] 失效。
  List<ProxyGroup>? _configGroupsCache;
  String _configGroupsCacheKey = '';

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

  List<CoreLogEntry> get logs => _coreLogs.logs;

  /// 每条连接上一次采样的累计字节数与采样时刻，用于差分出实时速度。
  final Map<String, ({int up, int down, DateTime at})> _connSpeedBaseline = {};
  int _localLogSeq = 100000;
  DateTime _lastTrafficWsTick = DateTime.fromMillisecondsSinceEpoch(0);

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

  static final RegExp _logContextIdPattern = RegExp(r'^\s*\[([^\]\s]+)');

  static const List<String> _dnsLogMarkers = <String>[
    'dns:',
    'lookup succeed for ',
    'exchanged ',
    'cached ',
    'optimistic ',
    'rejected ',
    'hijack-dns',
  ];

  /// 从内核日志中提取「新建请求」与「DNS 查询」计数。
  ///
  /// 公开给单测直接注入日志行，避免测试必须起真实内核。同一条日志同时
  /// 喂给 `_pullEngineLogs`（FFI/进程）和 Clash WS `/logs` 时不会重复：
  /// 行首上下文 id 会进入同一个有界去重集合。
  @visibleForTesting
  void ingestTelemetryLog(String message) {
    final text = message.trim();
    if (text.isEmpty) return;
    final lower = text.toLowerCase();
    final contextId = _logContextIdPattern.firstMatch(text)?.group(1);

    // sing-box 入站日志：`inbound/mixed[mixed-in]: inbound connection from ...`
    // 与 `... connection to ...`。有上下文 id 时按 id 去重；没有 id 时只数
    // `connection from`（一次连接会同时产生 from / to 两行，全数会翻倍）。
    final isInboundRequest =
        lower.contains('inbound/') &&
        (lower.contains('connection from') || lower.contains('connection to'));
    if (isInboundRequest) {
      if (contextId != null && contextId.isNotEmpty) {
        _telemetry.noteRequest(contextId.trim());
      } else if (lower.contains('connection from')) {
        _telemetry.incrementRequest();
      }
    }

    var isDnsLog = false;
    for (final marker in _dnsLogMarkers) {
      if (lower.contains(marker)) {
        isDnsLog = true;
        break;
      }
    }
    if (isDnsLog) {
      if (contextId != null && contextId.isNotEmpty) {
        _telemetry.noteDnsContext(contextId);
      } else {
        _telemetry.incrementDnsQuery();
      }
    }

    // 「DNS 查询」页的数据源：把 dns: / router: 行解析成结构化记录。
    // 只消费已经到手的文本，不改变日志页的可见内容；Clash API 的 /logs 流
    // 本身按 settings.logLevel 过滤，FFI 环形日志包含各等级。sing-box
    // v1.14 的逐条记录与 lookup succeed 都是 info 级，默认级别下也能看到
    // 域名、类型与解析结果。
    final dnsEvent = DnsLogParser.parse(text);
    if (dnsEvent != null) {
      _telemetry.recordDnsEvent(dnsEvent);
    }
  }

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
    _settings = await _storage.loadSettings();
    _coreLogs.setMinLevel(_settings.logLevel);
    _profiles = await _storage.loadProfiles();
    final savedActiveId = await _storage.loadActiveProfileId();
    if (savedActiveId != null &&
        _profiles.any((item) => item.id == savedActiveId)) {
      _activeProfileId = savedActiveId;
    } else if (_profiles.isNotEmpty) {
      _activeProfileId = _profiles.first.id;
    }

    // 控制面凭据每次启动轮换：旧版本写死的常量所有安装共享，等同于没有
    // 凭据。轮换后立刻落盘，保证下次启动与内核配置用的是同一份。
    await _rotateClashApiSecretIfNeeded();

    // 上次崩溃或被强杀时不会走 stopTunnel，系统代理会一直指向已消失的
    // 入站。这里在启动最早阶段兜底恢复。
    await _recoverDanglingSystemProxy();

    // 恢复的当前配置如果是原生 JSON，需要对齐未覆盖部分与不可编辑规则，
    // 同时保留用户已持久化的覆盖开关、自定义 DNS/路由配置与动态规则。
    await _syncDnsRouteFromActiveProfile(preserveUserOverrides: true);

    // Seed stored node latencies into lookup map
    for (final profile in _profiles) {
      for (final node in profile.nodes) {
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
    // 移动端没有 Sub-Store 运行时，不尝试启动。
    if (_settings.substoreAutoStart && !AppSettings.isMobileHost) {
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
    if (!ClashApiSecret.needsRotation(_settings.clashApiSecret)) return;
    _settings = _settings.copyWith(clashApiSecret: ClashApiSecret.generate());
    await _storage.saveSettings(_settings);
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
    if (_settings.substoreEnabled == enabled) return;
    _settings = _settings.copyWith(substoreEnabled: enabled);
    await _storage.saveSettings(_settings);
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
    _settings = _settings.copyWith(
      substoreNodeBinary: nodeBinary.trim(),
      substorePort: port,
      substoreDataDir: dataDir.trim(),
      substoreAutoStart: autoStart,
    );
    await _storage.saveSettings(_settings);
    await applySubstoreSettings();
    notifyListeners();
  }

  /// 更新移动端远端 / 局域网 Sub-Store 地址，不重启本地核心或 Node 进程。
  Future<void> updateSubstoreRemoteSettings({
    required String remoteUrl,
    required bool useOfficialUi,
  }) async {
    _settings = _settings.copyWith(
      substoreRemoteUrl: remoteUrl.trim(),
      substoreRemoteUseOfficialUi: useOfficialUi,
    );
    await _storage.saveSettings(_settings);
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
  // Synthesized Config & Effective Proxy Groups / Nodes
  // ---------------------------------------------------------------------------

  String buildActiveConfigJson() {
    final profile = activeProfile;
    if (profile == null) return '{}';
    return ConfigSynthesizer.synthesize(
      profile: profile,
      settings: effectiveSettings,
      localRuleSetPaths: _localRuleSetPaths,
      skipUncachedRemoteRuleSets: true,
    );
  }

  List<ProxyNode> get activeNodes => activeProfile?.nodes ?? const [];

  int? latencyForTag(String tag) => _nodeLatency.latencyForTag(tag);

  bool isTestingTag(String tag) => _nodeLatency.isTestingTag(tag);

  ProxyNode? findNodeByTag(String tag) {
    for (final node in activeNodes) {
      if (node.tag == tag) return node;
    }
    if (tag == 'direct') {
      return const ProxyNode(tag: 'direct', protocol: 'direct');
    }
    if (tag == 'auto') {
      return const ProxyNode(tag: 'auto', protocol: 'urltest');
    }
    return null;
  }

  /// 缓存键只包含真正影响策略组的输入，避免每次 getter 调用都 jsonEncode
  /// 整个 settings。`updatedAt` 覆盖订阅刷新 / 节点增删 / raw JSON 改写；
  /// 每个策略组的选择都会影响 `now`，必须全部纳入缓存键，否则切换
  /// `final` / `app-*` / 自定义组后仍会拿到旧缓存。
  String _configGroupsKeyFor(ProfileEntry profile) {
    final selectedByGroup = profile.selectedOutboundsByGroup.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return '${profile.id}|${profile.updatedAt.millisecondsSinceEpoch}'
        '|${profile.selectedOutboundTag}'
        '|${jsonEncode([
          for (final e in selectedByGroup) [e.key, e.value],
        ])}'
        '|${jsonEncode([
          for (final group in _settings.customStrategyGroups) group.toJson(),
        ])}';
  }

  void _invalidateConfigGroupsCache() {
    _configGroupsCache = null;
    _configGroupsCacheKey = '';
  }

  /// 合成配置可能因为节点缺少 `outboundConfig` 而被清空（旧数据、测试与
  /// golden 的 demo profile），此时配置里的组只剩 `proxy:[direct]`，
  /// 直接展示会让仪表盘误报「已直连」。只要所有组员与当前节点 tag
  /// 完全没有交集，就视为配置未包含当前节点，交给旧逻辑按节点合成。
  List<ProxyGroup> _dropConfigGroupsWithoutNodes(
    List<ProxyGroup> groups,
    ProfileEntry profile,
  ) {
    if (groups.isEmpty || profile.nodes.isEmpty) return groups;
    final nodeTags = profile.nodes.map((n) => n.tag).toSet();
    final hasNodeMember = groups.any(
      (group) => group.all.any(nodeTags.contains),
    );
    return hasNodeMember ? groups : const [];
  }

  /// 从 [ConfigSynthesizer.synthesize] 的当前生效配置推导策略组。
  ///
  /// 这一路径覆盖导入的 raw JSON、模板生成的配置和普通精简配置，
  /// 保证「策略组」页展示的组与核心实际加载的一致。
  List<ProxyGroup> _groupsFromActiveConfig(ProfileEntry profile) {
    final key = _configGroupsKeyFor(profile);
    final cached = _configGroupsCache;
    if (cached != null && _configGroupsCacheKey == key) {
      return cached;
    }

    List<ProxyGroup> groups = const [];
    try {
      final configJson = ConfigSynthesizer.synthesize(
        profile: profile,
        settings: effectiveSettings,
        localRuleSetPaths: _localRuleSetPaths,
        skipUncachedRemoteRuleSets: true,
      );
      final decoded = jsonDecode(configJson);
      if (decoded is Map) {
        groups = _dropConfigGroupsWithoutNodes(
          strategyGroupsFromConfig(
            Map<String, dynamic>.from(decoded),
            selectedTag: profile.selectedOutboundTag,
            selectedByGroup: profile.selectedOutboundsByGroup,
          ),
          profile,
        );
      }
    } catch (_) {
      // 配置暂不可解析（如用户正在编辑 raw JSON）时退回旧合成逻辑，
      // 不把异常抛给高频重建的 UI。
      groups = const [];
    }

    _configGroupsCacheKey = key;
    _configGroupsCache = groups;
    return groups;
  }

  List<ProxyGroup> get displayGroups {
    if (isConnected && _runtimeGroups.isNotEmpty) {
      // sing-box 的 Clash API 总会自动注入一个同时包含全部节点的 GLOBAL
      // selector。它不是用户定义的策略组，规则分流下展示它会让人误以为
      // 正在走“全局代理”。这里把它过滤掉，只保留用户自己的策略组
      // （proxy selector / auto urltest 等）；若过滤后为空则原样返回，
      // 避免某些自定义配置只有 GLOBAL 可点。
      final userGroups = _runtimeGroups
          .where((g) => g.name != 'GLOBAL')
          .toList();
      return userGroups.isEmpty ? _runtimeGroups : userGroups;
    }
    final profile = activeProfile;
    if (profile == null) return const [];

    // 未连接时不再手拼固定的 proxy/auto，而是读取当前生效配置里的真实组
    // （地区组、应用组、订阅自带的 selector 等）。配置里没有可展示的组
    // （例如只有 direct）时才回退到旧行为。
    final fromConfig = _groupsFromActiveConfig(profile);
    if (fromConfig.isNotEmpty) return fromConfig;

    final tags = profile.nodes.map((n) => n.tag).toList();
    final selectorMembers = <String>[
      if (tags.isNotEmpty) 'auto',
      ...tags,
      'direct',
    ];
    final currentSelected =
        (profile.selectedOutboundTag.isNotEmpty &&
            selectorMembers.contains(profile.selectedOutboundTag))
        ? profile.selectedOutboundTag
        : (tags.isNotEmpty ? tags.first : 'direct');

    return <ProxyGroup>[
      ProxyGroup(
        name: 'proxy',
        type: 'Selector',
        now: currentSelected,
        all: selectorMembers,
      ),
      if (tags.isNotEmpty)
        ProxyGroup(name: 'auto', type: 'URLTest', now: tags.first, all: tags),
    ];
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

  /// 编辑对话框的候选成员。
  ///
  /// urltest 只能包含真实节点；selector 还能引用已有策略组与 direct。
  /// [excludeTag] 用于编辑时排除自身，避免把组加进自己形成环。
  List<String> availableMembersForStrategyGroup(
    StrategyGroupType type, {
    String? excludeTag,
  }) {
    final exclude = excludeTag?.trim() ?? '';
    final nodes = <String>[];
    for (final node in activeProfile?.nodes ?? const <ProxyNode>[]) {
      final tag = node.tag.trim();
      if (tag.isEmpty || tag == exclude || nodes.contains(tag)) continue;
      nodes.add(tag);
    }
    if (type == StrategyGroupType.urltest) return nodes;

    final members = <String>[...nodes];
    for (final group in displayGroups) {
      final tag = group.name.trim();
      if (tag.isEmpty ||
          tag == 'GLOBAL' ||
          tag == exclude ||
          members.contains(tag)) {
        continue;
      }
      members.add(tag);
    }
    if (exclude != logicalDirectTag && !members.contains(logicalDirectTag)) {
      members.add(logicalDirectTag);
    }
    return members;
  }

  /// 按关键词匹配当前配置的节点 tag（大小写不敏感，任一关键词命中即可）。
  List<String> matchNodesByKeywords(List<String> keywords) {
    final normalized = keywords
        .map((item) => item.trim().toLowerCase())
        .where((item) => item.isNotEmpty)
        .toList(growable: false);
    if (normalized.isEmpty) return const [];
    final matches = <String>[];
    for (final node in activeProfile?.nodes ?? const <ProxyNode>[]) {
      final tag = node.tag.trim();
      if (tag.isEmpty || matches.contains(tag)) continue;
      final lower = tag.toLowerCase();
      if (normalized.any(lower.contains)) matches.add(tag);
    }
    return matches;
  }

  /// 保存前的完整校验；返回空列表表示可以落盘。
  List<String> validateCustomStrategyGroup(
    CustomStrategyGroup draft, {
    String? editingId,
  }) {
    final errors = <String>[];
    final tag = draft.tag.trim();
    if (tag.isEmpty) errors.add('策略组 tag 不能为空');
    if (kReservedStrategyGroupTags.contains(tag)) {
      errors.add('tag「$tag」是保留名称，不能用作策略组');
    }

    CustomStrategyGroup? editing;
    if (editingId != null) {
      for (final group in _settings.customStrategyGroups) {
        if (group.id == editingId) {
          editing = group;
          break;
        }
      }
    }
    final oldTag = editing?.tag.trim() ?? '';

    for (final group in _settings.customStrategyGroups) {
      if (group.id == editingId) continue;
      if (group.tag.trim() == tag) {
        errors.add('策略组 tag「$tag」已存在');
        break;
      }
    }
    if (tag.isNotEmpty &&
        (activeProfile?.nodes.any((node) => node.tag.trim() == tag) ?? false)) {
      errors.add('tag「$tag」与现有节点重名');
    }
    for (final group in displayGroups) {
      final name = group.name.trim();
      if (name.isEmpty || name == oldTag) continue;
      if (name == tag) errors.add('tag「$tag」与现有策略组重名');
    }

    final members = <String>[];
    for (final raw in draft.members) {
      final member = raw.trim();
      if (member.isNotEmpty && !members.contains(member)) {
        members.add(member);
      }
    }
    if (members.isEmpty) {
      errors.add('至少选择一个成员');
    }
    final available = availableMembersForStrategyGroup(
      draft.type,
      excludeTag: oldTag.isEmpty ? tag : oldTag,
    ).toSet();
    for (final member in members) {
      if (!available.contains(member)) {
        errors.add(
          draft.type == StrategyGroupType.urltest
              ? 'urltest 成员「$member」不是真实节点'
              : '成员「$member」不存在或不允许被引用',
        );
      }
    }
    if (draft.type == StrategyGroupType.selector) {
      final defaultMember = draft.defaultMember.trim();
      if (defaultMember.isNotEmpty && !members.contains(defaultMember)) {
        errors.add('默认成员「$defaultMember」不在成员列表中');
      }
    } else {
      if (draft.interval.trim().isEmpty) errors.add('测速间隔不能为空');
      if (draft.tolerance < 0) errors.add('容差不能为负数');
    }

    // 环检测：只看自定义组之间的引用；已有模板组是单向的，不需要重复建图。
    final graph = <String, List<String>>{
      for (final group in _settings.customStrategyGroups)
        if (group.id != editingId &&
            group.enabled &&
            group.tag.trim().isNotEmpty)
          group.tag.trim(): [
            for (final member in group.members)
              if (member.trim().isNotEmpty) member.trim(),
          ],
      if (tag.isNotEmpty) tag: members,
    };
    bool reaches(String from, Set<String> visiting) {
      if (from == tag) return true;
      if (!graph.containsKey(from) || !visiting.add(from)) return false;
      for (final next in graph[from]!) {
        if (reaches(next, visiting)) return true;
      }
      visiting.remove(from);
      return false;
    }

    if (tag.isNotEmpty &&
        members.any((member) => reaches(member, <String>{}))) {
      errors.add('策略组之间存在循环引用');
    }

    return errors;
  }

  /// 保存自定义策略组；落盘前用真实合成结果跑一遍出站图校验。
  Future<({bool ok, String? error})> saveCustomStrategyGroup(
    CustomStrategyGroup group,
  ) async {
    final errors = validateCustomStrategyGroup(
      group,
      editingId: group.id.trim().isEmpty ? null : group.id,
    );
    if (errors.isNotEmpty) {
      return (ok: false, error: errors.join('；'));
    }

    final tag = group.tag.trim();
    final uniqueMembers = <String>[];
    for (final raw in group.members) {
      final member = raw.trim();
      if (member.isNotEmpty && !uniqueMembers.contains(member)) {
        uniqueMembers.add(member);
      }
    }
    final normalized = group.copyWith(
      id: group.id.trim().isEmpty
          ? 'group-${DateTime.now().microsecondsSinceEpoch}'
          : group.id.trim(),
      tag: tag,
      members: uniqueMembers,
      filterKeywords: <String>[
        for (final keyword in group.filterKeywords)
          if (keyword.trim().isNotEmpty) keyword.trim(),
      ],
      defaultMember: group.type == StrategyGroupType.selector
          ? group.defaultMember.trim()
          : '',
      interruptExistConnections:
          group.type == StrategyGroupType.selector &&
              group.interruptExistConnections,
    );

    final groups = List<CustomStrategyGroup>.from(
      _settings.customStrategyGroups,
    );
    final index = groups.indexWhere((item) => item.id == normalized.id);
    if (index >= 0) {
      groups[index] = normalized;
    } else {
      groups.add(normalized);
    }
    final updated = _settings.copyWith(customStrategyGroups: groups);

    final profile = activeProfile;
    if (profile != null) {
      try {
        final decoded = jsonDecode(
          ConfigSynthesizer.synthesize(
            profile: profile,
            settings: updated,
            localRuleSetPaths: _localRuleSetPaths,
            skipUncachedRemoteRuleSets: true,
          ),
        );
        if (decoded is Map) {
          final issues = findOutboundGraphIssues(
            Map<String, dynamic>.from(decoded),
          );
          if (issues.isNotEmpty) {
            return (
              ok: false,
              error: '策略组会让配置出现悬空引用：${issues.take(3).join('；')}',
            );
          }
        }
      } catch (error) {
        return (ok: false, error: '策略组配置合成失败：$error');
      }
    }

    await updateSettings(updated, reloadCore: true);
    return (ok: true, error: null);
  }

  /// 删除自定义策略组，并把引用它的规则 / 最终出口复位到当前代理出口。
  Future<({bool ok, String? error})> deleteCustomStrategyGroup(String id) async {
    final index = _settings.customStrategyGroups.indexWhere(
      (group) => group.id == id,
    );
    if (index < 0) {
      return (ok: false, error: '策略组不存在或已被删除');
    }
    final tag = _settings.customStrategyGroups[index].tag.trim();
    final proxyTag = _settings.effectiveRouteProxyOutboundTag;
    final groups = <CustomStrategyGroup>[];
    for (final group in _settings.customStrategyGroups) {
      if (group.id == id) continue;
      if (!group.members.contains(tag)) {
        groups.add(group);
        continue;
      }
      final members = [
        for (final member in group.members)
          if (member.trim() != tag) member,
      ];
      groups.add(
        group.copyWith(
          members: members,
          defaultMember: members.contains(group.defaultMember)
              ? group.defaultMember
              : '',
        ),
      );
    }
    final updated = _settings.copyWith(
      customStrategyGroups: groups,
      routeRules: [
        for (final rule in _settings.routeRules)
          rule.outbound == tag ? rule.copyWith(outbound: proxyTag) : rule,
      ],
      routeFinal: _settings.routeFinal == tag
          ? proxyTag
          : _settings.routeFinal,
    );

    final profile = activeProfile;
    if (profile != null &&
        profile.selectedOutboundsByGroup.containsKey(tag)) {
      final selections = Map<String, String>.from(
        profile.selectedOutboundsByGroup,
      )..remove(tag);
      _profiles = [
        for (final item in _profiles)
          item.id == profile.id
              ? item.copyWith(selectedOutboundsByGroup: selections)
              : item,
      ];
      await _storage.saveProfiles(_profiles);
      _invalidateConfigGroupsCache();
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
    final profile = activeProfile;
    if (profile == null) {
      _errorBanner = '请先添加或选择一个配置文件';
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
      final configJson = ConfigSynthesizer.synthesize(
        profile: profile,
        settings: effectiveSettings,
        localRuleSetPaths: _localRuleSetPaths,
        skipUncachedRemoteRuleSets: true,
      );

      useWindowsHelper = _needsWindowsTunHelper;
      final useMacosHelper = Platform.isMacOS && _settings.tunEnabled;
      if (useWindowsHelper) {
        _pushAppLog('info', '正在请求 Windows 管理员（UAC）授权以启动 TUN 内核...');
        await _windowsTunHelper.start(workDir: workDir, configJson: configJson);
        _tunHelperActive = true;
        _engineStatus = EngineRuntimeStatus(
          running: true,
          driverName: '特权 TUN 助手 (UAC)',
          coreVersion: _engineStatus.coreVersion,
          startedAt: DateTime.now(),
        );
        _pushAppLog('info', '管理员授权成功，TUN 虚拟网卡已挂载');
      } else if (useMacosHelper) {
        await _ensureTunHelperInstalled();
        _pushAppLog('info', '正在以特权（setuid root）方式启动 TUN 内核...');
        await _macosTunHelper.start(workDir: workDir, configJson: configJson);
        _tunHelperActive = true;
        _engineStatus = EngineRuntimeStatus(
          running: true,
          driverName: '特权 TUN 助手 (root)',
          coreVersion: _engineStatus.coreVersion,
          startedAt: DateTime.now(),
        );
        _pushAppLog('info', '管理员授权成功，TUN 虚拟网卡已挂载');
      } else {
        _pushAppLog('info', '正在通过 ${engine.driverLabel} 启动隧道...');
        await engine.start(configJson, workDir: workDir);

        // Drain initial startup logs
        await _pullEngineLogs(engine);
        _engineStatus = await engine.getStatus();
      }

      // Connect Clash API control plane
      final api = ClashApiClient(
        address: effectiveSettings.clashApiAddress,
        secret: _settings.clashApiSecret,
      );
      _clashApi = api;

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
        await api.setRoutingMode(_settings.routingMode);
        await _refreshProxiesFromApi();
        await _restorePersistedSelectionsToRuntime(
          api,
          activeProfile ?? profile,
        );
        await _bindRealtimeStreams(api);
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
          if (Platform.isWindows) {
            // Windows 提权助手走 .stop 哨兵文件，不需要第二次 UAC。
            await _windowsTunHelper.stop(helperWorkDir);
          } else {
            await _macosTunHelper.stop(helperWorkDir);
          }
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
    final profile = activeProfile;
    if (profile == null) return;

    final engine = await _currentEngine();
    final workDir = await _storage.getRuntimeWorkDir();
    final configJson = ConfigSynthesizer.synthesize(
      profile: profile,
      settings: effectiveSettings,
      localRuleSetPaths: _localRuleSetPaths,
      skipUncachedRemoteRuleSets: true,
    );

    try {
      await _applyRunningConfig(
        engine: engine,
        profile: profile,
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
            profile: profile,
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
    required ProfileEntry profile,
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
      _tunHelperActive = true;
      _engineStatus = EngineRuntimeStatus(
        running: true,
        driverName: '特权 TUN 助手 (UAC)',
        coreVersion: _engineStatus.coreVersion,
        startedAt: DateTime.now(),
      );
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
      _tunHelperActive = true;
      _engineStatus = EngineRuntimeStatus(
        running: true,
        driverName: '特权 TUN 助手 (root)',
        coreVersion: _engineStatus.coreVersion,
        startedAt: DateTime.now(),
      );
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
      final api = ClashApiClient(
        address: effectiveSettings.clashApiAddress,
        secret: _settings.clashApiSecret,
      );
      _clashApi = api;

      for (var attempt = 0; attempt < 12; attempt++) {
        if (await api.ping()) break;
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
      await api.setRoutingMode(_settings.routingMode);
      await _refreshProxiesFromApi();
      await _restorePersistedSelectionsToRuntime(api, activeProfile ?? profile);
      await _bindRealtimeStreams(api);
    } catch (e) {
      _pushAppLog('warn', '配置已生效，但控制面重连失败: $e');
    }
  }

  Future<void> _bindRealtimeStreams(ClashApiClient api) async {
    await api.startTrafficStream(
      onTraffic: (upBps, downBps) {
        _lastTrafficWsTick = DateTime.now();
        _recordTrafficSample(upBps, downBps);
      },
    );
    await api.startLogStream(
      level: _settings.logLevel,
      onLog: (level, payload) {
        _pushAppLog(level, payload, source: 'clash-ws');
      },
    );
  }

  void _recordTrafficSample(int upBps, int downBps) {
    _telemetry.recordTrafficSample(upBps, downBps);
  }

  /// 遥测轮询代号。每次启动/停止自增；回调闭包持有启动时的代号，代号不
  /// 匹配说明这一轮已经被停止或被新的轮询取代，必须直接丢弃。
  int _telemetryGeneration = 0;

  void _stopTelemetryPolling() {
    _telemetryGeneration++;
    _telemetryTimer?.cancel();
    _telemetryTimer = null;
  }

  void _startTelemetryPolling(SingBoxEngine? engine) {
    // 重入守卫：已有活动轮询时直接返回。重复进入会并列两个定时器，两份
    // 连接差分互相覆盖，实时速率会抖动，看门狗也会被反复重建。
    if (_telemetryTimer != null) return;
    final generation = ++_telemetryGeneration;
    _startWatchdog();
    _telemetryTimer = Timer.periodic(const Duration(milliseconds: 1200), (
      _,
    ) async {
      if (generation != _telemetryGeneration || !isConnected) return;
      // 单次轮询可能超过 1.2s（内核繁忙 / 连接数多）。没有守卫时回调会重叠，
      // 后完成的旧请求会覆盖新结果，连接速度差分也会算错。
      if (_polling) return;
      _polling = true;
      try {
        if (engine != null && !_tunHelperActive) {
          await _pullEngineLogs(engine);
          _engineStatus = await engine.getStatus();
        }

        final api = _clashApi;
        if (api != null) {
          final ConnectionsSnapshot connSnap;
          try {
            connSnap = await api.fetchConnections();
          } on ClashUnauthorizedException {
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
          final connections = _withConnectionSpeeds(connSnap.connections);
          for (final connection in connSnap.connections) {
            _telemetry.noteRequest(connection.id.trim());
          }
          _sampleAppMemory();

          if (DateTime.now().difference(_lastTrafficWsTick) >
              const Duration(seconds: 2)) {
            _recordTrafficSample(0, 0);
          }

          // 轮询期间隧道可能已停止或热重载换了一代；此时不要再写入。
          if (generation != _telemetryGeneration) return;

          // 先把 DNS 连接并入 DNS 记录（不单独通知），再统一由
          // applyPollingSnapshot 通知一次，避免每个轮询重建两遍页面。
          _telemetry.syncDnsConnections(connections, notify: false);

          // 轮询只通知遥测子 Notifier。AppController 的监听者（生命周期、
          // 设置、侧边栏徽章等）与这次刷新无关，不再整页重建。
          _telemetry.applyPollingSnapshot(
            connections: connections,
            sessionUploadBytes: connSnap.uploadTotalBytes,
            sessionDownloadBytes: connSnap.downloadTotalBytes,
            coreMemoryBytes: connSnap.memoryBytes > 0
                ? connSnap.memoryBytes
                : _engineStatus.memoryBytes,
            appMemoryBytes: _telemetry.appMemoryBytes,
          );
        }
      } finally {
        _polling = false;
      }
    });
  }

  bool _polling = false;

  /// 基于相邻两次轮询的累计字节差，为每条连接计算实时上传/下载速度。
  List<ActiveConnection> _withConnectionSpeeds(List<ActiveConnection> raw) {
    final now = DateTime.now();
    final next = <String, ({int up, int down, DateTime at})>{};
    final enriched = <ActiveConnection>[];
    for (final conn in raw) {
      final prev = _connSpeedBaseline[conn.id];
      var upSpeed = 0;
      var downSpeed = 0;
      if (prev != null) {
        final dtMs = now.difference(prev.at).inMilliseconds;
        if (dtMs > 0) {
          upSpeed = ((conn.uploadBytes - prev.up) * 1000 / dtMs).round();
          downSpeed = ((conn.downloadBytes - prev.down) * 1000 / dtMs).round();
          if (upSpeed < 0) upSpeed = 0;
          if (downSpeed < 0) downSpeed = 0;
        }
      }
      next[conn.id] = (up: conn.uploadBytes, down: conn.downloadBytes, at: now);
      enriched.add(
        conn.copyWith(uploadSpeed: upSpeed, downloadSpeed: downSpeed),
      );
    }
    _connSpeedBaseline
      ..clear()
      ..addAll(next);
    return enriched;
  }

  Future<void> _pullEngineLogs(SingBoxEngine engine) async {
    final entries = await engine.drainEngineLogs();
    if (entries.isEmpty) return;
    for (final entry in entries) {
      _appendLog(entry);
    }
  }

  /// 统一的内核日志落库入口：所有来源（FFI/进程轮询、Clash WS、应用自身）
  /// 都经这里，过滤 ANSI 控制符与不可打印字符（解决“乱码”），按当前配置的
  /// `settings.logLevel` 过滤，并按 600 条上限裁剪。
  void _appendLog(CoreLogEntry entry) {
    final clean = sanitizeLogText(entry.message);
    if (clean.isEmpty) return;
    // 先提取遥测计数（连接数 / DNS 查询数），避免展示级过滤影响统计。
    ingestTelemetryLog(clean);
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

  void _pushAppLog(String level, String message, {String source = 'merdian'}) {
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
    ProfileEntry profile,
  ) async {
    if (_runtimeGroups.isEmpty) return;
    var synced = false;
    for (final group in _runtimeGroups) {
      if (group.name == 'GLOBAL') continue;
      if (!group.isSelectable) continue;
      final saved = profile.selectedOutboundForGroup(group.name);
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

    // 所有可切换的 Selector 组（proxy / connect / final / app-* / 自定义组）
    // 都按组名落盘；proxy/connect 同时维护旧标量字段，兼容旧版本与旧数据。
    final profile = activeProfile;
    if (profile != null) {
      final selectedByGroup = Map<String, String>.from(
        profile.selectedOutboundsByGroup,
      )..[groupName] = outboundTag;
      final updated = profile.copyWith(
        selectedOutboundsByGroup: selectedByGroup,
        selectedOutboundTag: (groupName == 'proxy' || groupName == 'connect')
            ? outboundTag
            : null,
      );
      await _replaceProfile(updated);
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
        for (final tag in tags) {
          final measured = results[tag];
          if (measured != null) {
            _nodeLatency.setDelay(tag, measured, notify: false);
            await _persistNodeLatency(tag, measured);
          } else {
            // 未返回（失败/超时/被跳过）→ 清除旧值，避免残留"假在线"延迟
            _nodeLatency.clearDelay(tag, notify: false);
          }
        }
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

  Future<void> _persistNodeLatency(String tag, int ms) async {
    final profile = activeProfile;
    if (profile == null) return;
    var changed = false;
    final updatedNodes = profile.nodes.map((node) {
      if (node.tag == tag) {
        changed = true;
        return node.copyWith(latencyMs: ms);
      }
      return node;
    }).toList();
    if (changed) {
      await _replaceProfile(
        profile.copyWith(nodes: updatedNodes),
        silent: true,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // System Proxy, TUN, Routing Mode & Settings
  // ---------------------------------------------------------------------------

  /// 切换核心下载来源仓库。
  Future<void> updateCoreRepo(String repo) async {
    final normalized = repo.trim();
    if (_settings.coreRepo == normalized) {
      _coreDownloader.repo = normalized.isEmpty
          ? CoreDownloadService.defaultRepo
          : normalized;
      return;
    }
    _settings = _settings.copyWith(coreRepo: normalized);
    await _storage.saveSettings(_settings);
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
    if (_settings.routingMode == mode) return;
    _settings = _settings.copyWith(routingMode: mode);
    await _storage.saveSettings(_settings);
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
    _settings = _settings.copyWith(systemProxyEnabled: enabled);
    await _storage.saveSettings(_settings);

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

    final previous = _settings.tunEnabled;
    _settings = _settings.copyWith(tunEnabled: enabled);
    await _storage.saveSettings(_settings);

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
    if (Platform.isWindows &&
        (_tunHelperActive || !_windowsTunHelper.isCurrentProcessElevated())) {
      await _toggleWindowsTun(enabled: enabled, previous: previous);
      return;
    }

    if (Platform.isMacOS) {
      await _toggleMacosTun(enabled: enabled, previous: previous);
      return;
    }

    try {
      final engine = await _currentEngine();
      final workDir = await _storage.getRuntimeWorkDir();
      final configJson = ConfigSynthesizer.synthesize(
        profile: activeProfile!,
        settings: effectiveSettings,
        localRuleSetPaths: _localRuleSetPaths,
        skipUncachedRemoteRuleSets: true,
      );
      await _clashApi?.closeStreams();
      await engine.reload(configJson, workDir: workDir);
      final api = ClashApiClient(
        address: effectiveSettings.clashApiAddress,
        secret: _settings.clashApiSecret,
      );
      _clashApi = api;
      for (var i = 0; i < 10; i++) {
        if (await api.ping()) break;
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
      await api.setRoutingMode(_settings.routingMode);
      await _refreshProxiesFromApi();
      await _restorePersistedSelectionsToRuntime(api, activeProfile!);
      await _bindRealtimeStreams(api);
      _infoBanner = enabled ? 'TUN 虚拟网卡已挂载生效' : 'TUN 虚拟网卡已卸载';
      _pushAppLog('info', _infoBanner!);
      notifyListeners();
    } catch (e) {
      // Roll back TUN toggle cleanly so existing Mixed inbound stays online
      _settings = _settings.copyWith(tunEnabled: previous);
      await _storage.saveSettings(_settings);
      await reloadTunnelIfRunning();
      _errorBanner =
          '开启 TUN 虚拟网卡需要系统管理员 (root) 权限，已自动保持 Mixed 代理在线 (${'$e'.replaceFirst('Exception: ', '')})';
      _pushAppLog('warn', _errorBanner!);
      notifyListeners();
    }
  }

  /// macOS cannot open utun from an unprivileged GUI process. Hand the
  /// TUN-enabled config to a root helper (after an osascript auth prompt) and
  /// keep controlling it over the same Clash API.
  Future<void> _toggleMacosTun({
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
        final configJson = ConfigSynthesizer.synthesize(
          profile: activeProfile!,
          settings: effectiveSettings,
          localRuleSetPaths: _localRuleSetPaths,
          skipUncachedRemoteRuleSets: true,
        );
        await _ensureTunHelperInstalled();
        _pushAppLog('info', '正在以特权（setuid root）方式启动 TUN 内核...');
        await _macosTunHelper.start(workDir: workDir, configJson: configJson);
        _tunHelperActive = true;
        _engineStatus = EngineRuntimeStatus(
          running: true,
          driverName: '特权 TUN 助手 (root)',
          coreVersion: _engineStatus.coreVersion,
          startedAt: DateTime.now(),
        );
        _pushAppLog('info', 'TUN 虚拟网卡已由特权进程挂载');
      } else {
        if (wasHelperActive) {
          _pushAppLog('info', '正在停止 TUN 特权进程...');
          await _macosTunHelper.stop(workDir);
          _tunHelperActive = false;
        }
        final configJson = ConfigSynthesizer.synthesize(
          profile: activeProfile!,
          settings: effectiveSettings,
          localRuleSetPaths: _localRuleSetPaths,
          skipUncachedRemoteRuleSets: true,
        );
        await engine.start(configJson, workDir: workDir);
        _engineStatus = await engine.getStatus();
        _pushAppLog('info', 'TUN 已卸载，已回到普通权限 Mixed 代理模式');
      }

      final api = ClashApiClient(
        address: effectiveSettings.clashApiAddress,
        secret: _settings.clashApiSecret,
      );
      _clashApi = api;
      var ready = false;
      for (var i = 0; i < 20; i++) {
        if (await api.ping()) {
          ready = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      if (ready) {
        await api.setRoutingMode(_settings.routingMode);
        await _refreshProxiesFromApi();
        await _restorePersistedSelectionsToRuntime(api, activeProfile!);
        await _bindRealtimeStreams(api);
      }
      _startTelemetryPolling(enabled ? null : engine);
      _infoBanner = enabled ? 'TUN 虚拟网卡已挂载（管理员授权）' : 'TUN 虚拟网卡已卸载';
      _pushAppLog('info', _infoBanner!);
    } catch (e) {
      final message = '$e'.replaceFirst('Exception: ', '');
      _settings = _settings.copyWith(tunEnabled: previous);
      await _storage.saveSettings(_settings);

      if (_tunHelperActive) {
        // Enabling succeeded, but a later step failed: tear the helper down.
        try {
          await _macosTunHelper.stop(workDir);
        } catch (_) {}
        _tunHelperActive = false;
      }

      if (wasHelperActive && !enabled) {
        // User declined the stop prompt; the helper is still the live core.
        final api = ClashApiClient(
          address: effectiveSettings.clashApiAddress,
          secret: _settings.clashApiSecret,
        );
        _clashApi = api;
        for (var i = 0; i < 12; i++) {
          if (await api.ping()) break;
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
        await _bindRealtimeStreams(api);
        _startTelemetryPolling(null);
        _errorBanner = '已取消管理员授权，TUN 模式保持开启 ($message)';
      } else {
        try {
          await engine.stop();
          final restoreJson = ConfigSynthesizer.synthesize(
            profile: activeProfile!,
            settings: effectiveSettings,
            localRuleSetPaths: _localRuleSetPaths,
            skipUncachedRemoteRuleSets: true,
          );
          await engine.start(restoreJson, workDir: workDir);
          final api = ClashApiClient(
            address: effectiveSettings.clashApiAddress,
            secret: _settings.clashApiSecret,
          );
          _clashApi = api;
          for (var i = 0; i < 12; i++) {
            if (await api.ping()) break;
            await Future<void>.delayed(const Duration(milliseconds: 120));
          }
          await _bindRealtimeStreams(api);
          _engineStatus = await engine.getStatus();
          _startTelemetryPolling(engine);
        } catch (restoreError) {
          _pushAppLog('error', '恢复普通代理失败: $restoreError');
        }
        _errorBanner = 'TUN 切换失败，已保持 Mixed 代理在线 ($message)';
      }
      _pushAppLog('warn', _errorBanner!);
    }
    notifyListeners();
  }

  /// Windows 普通用户无法在自己的进程里创建 WinTun 网卡。开启 TUN 时通过
  /// `ShellExecuteW(runas)` 拉起提权助手（弹一次 UAC）；停止与后续热重载
  /// 全部走控制文件，不再弹第二次。
  ///
  /// 与 macOS 版本的区别：Windows 没有 setuid，提权必须经过 UAC，所以
  /// 用户取消授权时要干净地回滚 `tunEnabled` 并恢复普通 Mixed 代理，保证
  /// 用户不会因为一次取消就断网。
  Future<void> _toggleWindowsTun({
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
        final configJson = ConfigSynthesizer.synthesize(
          profile: activeProfile!,
          settings: effectiveSettings,
          localRuleSetPaths: _localRuleSetPaths,
          skipUncachedRemoteRuleSets: true,
        );
        _pushAppLog('info', '正在请求 Windows 管理员（UAC）授权以挂载 TUN 网卡...');
        await _windowsTunHelper.start(workDir: workDir, configJson: configJson);
        _tunHelperActive = true;
        _engineStatus = EngineRuntimeStatus(
          running: true,
          driverName: '特权 TUN 助手 (UAC)',
          coreVersion: _engineStatus.coreVersion,
          startedAt: DateTime.now(),
        );
        _pushAppLog('info', 'TUN 虚拟网卡已由提权助手挂载');
      } else {
        if (wasHelperActive) {
          _pushAppLog('info', '正在停止 TUN 提权助手...');
          await _windowsTunHelper.stop(workDir);
          _tunHelperActive = false;
        }
        final configJson = ConfigSynthesizer.synthesize(
          profile: activeProfile!,
          settings: effectiveSettings,
          localRuleSetPaths: _localRuleSetPaths,
          skipUncachedRemoteRuleSets: true,
        );
        await engine.start(configJson, workDir: workDir);
        _engineStatus = await engine.getStatus();
        _pushAppLog('info', 'TUN 已卸载，已回到普通权限 Mixed 代理模式');
      }

      final api = ClashApiClient(
        address: effectiveSettings.clashApiAddress,
        secret: _settings.clashApiSecret,
      );
      _clashApi = api;
      var ready = false;
      for (var i = 0; i < 20; i++) {
        if (await api.ping()) {
          ready = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      if (ready) {
        await api.setRoutingMode(_settings.routingMode);
        await _refreshProxiesFromApi();
        await _restorePersistedSelectionsToRuntime(api, activeProfile!);
        await _bindRealtimeStreams(api);
      }
      _startTelemetryPolling(enabled ? null : engine);
      _infoBanner = enabled ? 'TUN 虚拟网卡已挂载（UAC 授权）' : 'TUN 虚拟网卡已卸载';
      _pushAppLog('info', _infoBanner!);
    } catch (e) {
      final message = '$e'.replaceFirst('Exception: ', '');
      // 回滚设置：UAC 被取消时 tunEnabled 不能停留在 true，否则下次启动
      // 还会继续尝试提权。
      _settings = _settings.copyWith(tunEnabled: previous);
      await _storage.saveSettings(_settings);

      if (enabled) {
        // 兜底停止：start() 可能已经拉起助手、但在等待 .ready 时超时；
        // 不停掉的话它会和接下来恢复的 Mixed 代理抢同一批端口。
        try {
          await _windowsTunHelper.stop(workDir);
        } catch (_) {}
        _tunHelperActive = false;
      }

      if (wasHelperActive && !enabled) {
        // 停止助手失败：助手仍是当前内核，重新接回控制面保持 TUN 可用。
        final api = ClashApiClient(
          address: effectiveSettings.clashApiAddress,
          secret: _settings.clashApiSecret,
        );
        _clashApi = api;
        for (var i = 0; i < 12; i++) {
          if (await api.ping()) break;
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
        await _bindRealtimeStreams(api);
        _startTelemetryPolling(null);
        _errorBanner = '停止 TUN 提权助手失败，TUN 模式保持开启 ($message)';
      } else {
        // 常见于用户取消 UAC：恢复普通 Mixed 代理，保证用户仍然在线。
        try {
          await engine.stop();
          final restoreJson = ConfigSynthesizer.synthesize(
            profile: activeProfile!,
            settings: effectiveSettings,
            localRuleSetPaths: _localRuleSetPaths,
            skipUncachedRemoteRuleSets: true,
          );
          await engine.start(restoreJson, workDir: workDir);
          final api = ClashApiClient(
            address: effectiveSettings.clashApiAddress,
            secret: _settings.clashApiSecret,
          );
          _clashApi = api;
          for (var i = 0; i < 12; i++) {
            if (await api.ping()) break;
            await Future<void>.delayed(const Duration(milliseconds: 120));
          }
          await _bindRealtimeStreams(api);
          _engineStatus = await engine.getStatus();
          _startTelemetryPolling(engine);
        } catch (restoreError) {
          _pushAppLog('error', '恢复普通代理失败: $restoreError');
        }
        _errorBanner = message.contains('已取消')
            ? message
            : 'TUN 切换失败，已保持 Mixed 代理在线 ($message)';
      }
      _pushAppLog('warn', _errorBanner!);
    }
    notifyListeners();
  }

  Future<void> toggleDarkMode() async {
    _settings = _settings.copyWith(darkMode: !_settings.darkMode);
    await _storage.saveSettings(_settings);
    notifyListeners();
  }

  Future<void> updateSettings(
    AppSettings updated, {
    bool reloadCore = false,
  }) async {
    final previousLogLevel = normalizeLogLevel(_settings.logLevel);
    final nextLogLevel = normalizeLogLevel(updated.logLevel);
    final logLevelChanged = previousLogLevel != nextLogLevel;
    _settings = updated.copyWith(logLevel: nextLogLevel);
    _coreLogs.setMinLevel(nextLogLevel);
    _invalidateConfigGroupsCache();
    await _storage.saveSettings(_settings);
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
        level: _settings.logLevel,
        onLog: (level, payload) {
          _pushAppLog(level, payload, source: 'clash-ws');
        },
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Subscriptions & Profiles Management
  // ---------------------------------------------------------------------------

  Future<void> selectProfile(String id) async {
    if (_activeProfileId == id) return;
    _activeProfileId = id;
    _invalidateConfigGroupsCache();
    await _storage.saveActiveProfileId(id);
    // 新配置可能是原生 JSON：先把它的 DNS / 路由读进设置，再热重载。
    await _syncDnsRouteFromActiveProfile();
    notifyListeners();
    if (isConnected) {
      await reloadTunnelIfRunning();
    }
  }

  Future<ProfileEntry> importSubscriptionUrl({
    required String url,
    String? customName,
  }) async {
    final result = await _fetcher.fetchFromUrl(url);
    final id = 'sub-${DateTime.now().millisecondsSinceEpoch}';
    final resolvedName = (customName != null && customName.trim().isNotEmpty)
        ? customName.trim()
        : (result.suggestedName ?? Uri.parse(url.trim()).host);

    final entry = ProfileEntry(
      id: id,
      name: resolvedName.isEmpty ? '远程订阅' : resolvedName,
      kind: ProfileKind.subscription,
      updatedAt: DateTime.now(),
      subscriptionUrl: url.trim(),
      nodes: result.payload.nodes,
      rawSingBoxJson: result.payload.rawSingBoxJson,
      selectedOutboundTag: result.payload.nodes.isNotEmpty
          ? result.payload.nodes.first.tag
          : 'direct',
      quota: result.quota,
      autoUpdateHours: result.updateIntervalHours ?? 24,
    );

    _profiles = [..._profiles, entry];
    _activeProfileId = entry.id;
    _invalidateConfigGroupsCache();
    await _storage.saveProfiles(_profiles);
    await _storage.saveActiveProfileId(_activeProfileId);
    await _syncDnsRouteFromActiveProfile();
    _pushAppLog('info', '已导入订阅「${entry.name}」(${entry.nodes.length} 个节点)');
    notifyListeners();
    if (isConnected) {
      await reloadTunnelIfRunning();
    }
    return entry;
  }

  Future<ProfileEntry> importLocalContent({
    required String name,
    required String content,
  }) async {
    final parsed = ShareUriParser.parsePayload(content);
    if (parsed.nodes.isEmpty && parsed.rawSingBoxJson == null) {
      throw const FormatException('未能识别节点链接或有效的 sing-box JSON 配置，请检查输入格式');
    }

    final id = 'local-${DateTime.now().millisecondsSinceEpoch}';
    final entry = ProfileEntry(
      id: id,
      name: name.trim().isEmpty ? '本地导入配置' : name.trim(),
      kind: ProfileKind.localConfig,
      updatedAt: DateTime.now(),
      nodes: parsed.nodes,
      rawSingBoxJson: parsed.rawSingBoxJson,
      selectedOutboundTag: parsed.nodes.isNotEmpty
          ? parsed.nodes.first.tag
          : 'direct',
    );

    _profiles = [..._profiles, entry];
    _activeProfileId = entry.id;
    _invalidateConfigGroupsCache();
    await _storage.saveProfiles(_profiles);
    await _storage.saveActiveProfileId(_activeProfileId);
    await _syncDnsRouteFromActiveProfile();
    _pushAppLog('info', '已导入本地配置「${entry.name}」(${entry.nodes.length} 个节点)');
    notifyListeners();
    if (isConnected) {
      await reloadTunnelIfRunning();
    }
    return entry;
  }

  Future<void> refreshSubscription(String profileId) async {
    final idx = _profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;
    final target = _profiles[idx];
    if (target.subscriptionUrl.trim().isEmpty) return;

    final result = await _fetcher.fetchFromUrl(target.subscriptionUrl);
    final keepSelected = result.payload.nodes.any(
      (n) => n.tag == target.selectedOutboundTag,
    );
    final updated = target.copyWith(
      updatedAt: DateTime.now(),
      nodes: result.payload.nodes,
      rawSingBoxJson: result.payload.rawSingBoxJson,
      selectedOutboundTag: keepSelected
          ? target.selectedOutboundTag
          : (result.payload.nodes.isNotEmpty
                ? result.payload.nodes.first.tag
                : 'direct'),
      quota: result.quota ?? target.quota,
    );
    await _replaceProfile(updated);
    // 订阅内容变了，raw JSON 里的 DNS / 路由也可能跟着变；只有它是当前
    // 生效配置时才需要重新对齐，但必须保留用户已开启的覆盖与动态规则。
    if (_activeProfileId == updated.id) {
      await _syncDnsRouteFromActiveProfile(preserveUserOverrides: true);
    }
    _infoBanner = '订阅「${updated.name}」已更新 (${updated.nodes.length} 个节点)';
    _pushAppLog('info', _infoBanner!);
    if (isConnected && _activeProfileId == updated.id) {
      await reloadTunnelIfRunning();
    }
    notifyListeners();
  }

  /// 更新单个远程订阅的自动更新策略（开关 / 间隔 / 启动时静默刷新）。
  ///
  /// 只改这一个配置并落盘；不触发内核重载——策略本身不影响运行配置。
  Future<void> updateProfileAutoUpdate(
    String profileId, {
    bool? autoUpdateEnabled,
    int? autoUpdateHours,
    bool? updateOnStartup,
  }) async {
    final idx = _profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;
    final target = _profiles[idx];
    if (target.kind != ProfileKind.subscription) return;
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
    await _replaceProfile(updated, silent: true);
    notifyListeners();
  }

  /// 启动时静默刷新到期的远程订阅。
  ///
  /// 规则：`updateOnStartup == true` 的订阅每次启动都刷新；其余订阅仅在
  /// 开启自动更新且距上次刷新已达到 [ProfileEntry.autoUpdateHours] 时刷新。
  /// 全程不弹错误横幅、不切换活动配置、不触发内核重载——离线或订阅失效
  /// 时只是这条订阅本轮没更新，不能影响应用启动与单元测试。
  Future<void> refreshDueSubscriptionsSilently() async {
    if (_profiles.isEmpty) return;
    final now = DateTime.now();
    final due = _profiles
        .where((profile) {
          if (profile.kind != ProfileKind.subscription) return false;
          if (profile.subscriptionUrl.trim().isEmpty) return false;
          if (profile.updateOnStartup) return true;
          if (!profile.autoUpdateEnabled) return false;
          return now.difference(profile.updatedAt).inHours >=
              profile.autoUpdateHours;
        })
        .toList(growable: false);
    if (due.isEmpty) return;

    var refreshed = 0;
    var activeRefreshed = false;
    for (final target in due) {
      try {
        final result = await _fetcher.fetchFromUrl(target.subscriptionUrl);
        final keepSelected = result.payload.nodes.any(
          (node) => node.tag == target.selectedOutboundTag,
        );
        final updated = target.copyWith(
          updatedAt: DateTime.now(),
          nodes: result.payload.nodes,
          rawSingBoxJson: result.payload.rawSingBoxJson,
          selectedOutboundTag: keepSelected
              ? target.selectedOutboundTag
              : (result.payload.nodes.isNotEmpty
                    ? result.payload.nodes.first.tag
                    : 'direct'),
          quota: result.quota ?? target.quota,
        );
        await _replaceProfile(updated, silent: true);
        refreshed++;
        if (target.id == _activeProfileId) activeRefreshed = true;
      } catch (_) {
        // 离线 / 订阅端错误一律静默：启动期不打扰用户。
      }
    }
    if (refreshed > 0) {
      // 活动配置的 raw JSON 可能带新的 DNS / 路由，必须重新对齐设置，
      // 但不能把用户已配置的覆盖设置与动态分流规则洗掉。
      if (activeRefreshed) {
        await _syncDnsRouteFromActiveProfile(preserveUserOverrides: true);
      }
      _pushAppLog('info', '已静默刷新 $refreshed 个到期订阅');
      notifyListeners();
    }
  }

  Future<void> saveCustomRawJson(String profileId, String rawJson) async {
    final idx = _profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;
    final parsed = ShareUriParser.parsePayload(rawJson);
    if (parsed.rawSingBoxJson == null) {
      throw const FormatException('输入内容不是合法的 JSON 对象');
    }
    final engine = await _resolveEngine();
    final workDir = await _storage.getRuntimeWorkDir();
    final patched = ConfigSynthesizer.synthesize(
      profile: _profiles[idx].copyWith(
        rawSingBoxJson: parsed.rawSingBoxJson,
        nodes: parsed.nodes,
      ),
      settings: effectiveSettings,
      localRuleSetPaths: _localRuleSetPaths,
      skipUncachedRemoteRuleSets: true,
    );
    if (await engine.isAvailable()) {
      await engine.checkConfig(patched, workDir: workDir);
    }

    final updated = _profiles[idx].copyWith(
      updatedAt: DateTime.now(),
      nodes: parsed.nodes,
      rawSingBoxJson: parsed.rawSingBoxJson,
    );
    await _replaceProfile(updated);
    if (_activeProfileId == profileId) {
      // 用户刚改的就是当前配置：界面上的 DNS / 路由要跟着新 JSON 走。
      await _syncDnsRouteFromActiveProfile();
    }
    _infoBanner = 'JSON 配置已通过核心校验并保存';
    if (isConnected && _activeProfileId == profileId) {
      await reloadTunnelIfRunning();
    }
    notifyListeners();
  }

  Future<String> validateConfigJson(String configJson) async {
    final engine = await _resolveEngine();
    final workDir = await _storage.getRuntimeWorkDir();
    await engine.checkConfig(configJson, workDir: workDir);
    return '配置通过 ${engine.driverLabel} 语法与结构校验';
  }

  Future<void> deleteProfile(String profileId) async {
    if (_profiles.length <= 1) {
      _errorBanner = '至少保留一个配置文件';
      notifyListeners();
      return;
    }
    _profiles = _profiles.where((p) => p.id != profileId).toList();
    _invalidateConfigGroupsCache();
    if (_activeProfileId == profileId) {
      _activeProfileId = _profiles.first.id;
      await _storage.saveActiveProfileId(_activeProfileId);
      await _syncDnsRouteFromActiveProfile();
      if (isConnected) {
        await reloadTunnelIfRunning();
      }
    }
    await _storage.saveProfiles(_profiles);
    notifyListeners();
  }

  Future<void> _replaceProfile(
    ProfileEntry updated, {
    bool silent = false,
  }) async {
    _profiles = _profiles
        .map((item) => item.id == updated.id ? updated : item)
        .toList();
    _invalidateConfigGroupsCache();
    await _storage.saveProfiles(_profiles);
    if (!silent) {
      notifyListeners();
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
    add(logicalDirectTag);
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
    final knownOutbounds = <String>{logicalProxyTag, logicalDirectTag};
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
      _recordTrafficSample(upBps, downBps);

  /// 测试钩子：启动/停止轮询，验证重入守卫与代号失效。
  @visibleForTesting
  void debugStartTelemetryPolling() => _startTelemetryPolling(null);

  @visibleForTesting
  void debugStopTelemetryPolling() => _stopTelemetryPolling();

  @visibleForTesting
  bool get debugIsTelemetryPolling => _telemetryTimer != null;

  @visibleForTesting
  int get debugTelemetryGeneration => _telemetryGeneration;

  /// 测试钩子：走统一日志入口追加一行，验证日志不触发 AppController 通知。
  @visibleForTesting
  void debugAppendLog(
    String message, {
    String level = 'info',
    String source = 'merdian',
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
    _telemetry.dispose();
    _coreLogs.dispose();
    _nodeLatency.dispose();
    _darkMode.dispose();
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
