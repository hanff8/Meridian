import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../core/models/dns_connection_record.dart';
import '../core/models/telemetry_snapshot.dart';

/// 高频运行遥测：实时流量、会话累计、请求 / DNS 计数、内存与活动连接。
///
/// 这些值由 Clash API 轮询（约 1.2 秒）和 WebSocket 流量流持续刷新。此前它们
/// 挂在 [AppController] 上，任何一次刷新都会重建整棵界面树。拆成独立
/// [ChangeNotifier] 后，只有显式监听本对象的页面子块会重建；生命周期、设置、
/// 配置文件等低频状态仍由 AppController 负责。
///
/// 通知策略：轮询、会话切换、连接关闭会通知；日志解析只改计数（不通知），
/// 由紧接着的轮询统一带出。流量采样值未变化时不通知。
class TelemetryNotifier extends ChangeNotifier {
  TelemetryNotifier() {
    _seedZeroTraffic();
    _syncChannelNotifiers();
  }

  static const int maxTrafficSamples = 60;
  static const int _maxTrackedIds = 10000;
  static const Duration _dnsCoalesceWindow = Duration(milliseconds: 120);

  /// DNS 记录环形上限。DNS 解析远高于连接数，但界面只需要近期样本；
  /// 500 条足够覆盖一次排障会话，又不会无限增长。
  static const int maxDnsRecords = 500;

  /// 已关闭连接历史上限，按最近关闭顺序保留，供断开后回溯。
  static const int maxClosedConnections = 500;

  final List<TrafficSample> _trafficHistory = [];
  late final UnmodifiableListView<TrafficSample> _trafficHistoryView =
      UnmodifiableListView<TrafficSample>(_trafficHistory);
  List<TrafficSample> get trafficHistory => _trafficHistoryView;

  int _trafficRevision = 0;
  int get trafficRevision => _trafficRevision;

  int _connectionsRevision = 0;
  int get connectionsRevision => _connectionsRevision;

  int _dnsRevision = 0;
  int get dnsRevision => _dnsRevision;

  int _metricsRevision = 0;
  int get metricsRevision => _metricsRevision;

  final ValueNotifier<int> _trafficTickNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> _connectionsRevisionNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> _closedConnectionsRevisionNotifier =
      ValueNotifier<int>(0);
  final ValueNotifier<int> _dnsRevisionNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> _metricsRevisionNotifier = ValueNotifier<int>(0);

  ValueListenable<int> get trafficTickListenable => _trafficTickNotifier;
  ValueListenable<int> get connectionsRevisionListenable =>
      _connectionsRevisionNotifier;
  ValueListenable<int> get closedConnectionsRevisionListenable =>
      _closedConnectionsRevisionNotifier;
  ValueListenable<int> get dnsRevisionListenable => _dnsRevisionNotifier;
  ValueListenable<int> get metricsRevisionListenable => _metricsRevisionNotifier;

  Timer? _dnsCoalesceTimer;
  bool _pendingDnsNotify = false;
  bool _disposed = false;

  void _syncChannelNotifiers() {
    if (_disposed) return;
    if (_trafficTickNotifier.value != _trafficRevision) {
      _trafficTickNotifier.value = _trafficRevision;
    }
    if (_connectionsRevisionNotifier.value != _connectionsRevision) {
      _connectionsRevisionNotifier.value = _connectionsRevision;
    }
    if (_closedConnectionsRevisionNotifier.value !=
        _closedConnectionsRevision) {
      _closedConnectionsRevisionNotifier.value = _closedConnectionsRevision;
    }
    if (_dnsRevisionNotifier.value != _dnsRevision) {
      _dnsRevisionNotifier.value = _dnsRevision;
    }
    if (_metricsRevisionNotifier.value != _metricsRevision) {
      _metricsRevisionNotifier.value = _metricsRevision;
    }
  }

  void _scheduleDnsNotify() {
    if (_disposed) return;
    if (_dnsCoalesceTimer == null) {
      notifyListeners();
      _dnsCoalesceTimer = Timer(_dnsCoalesceWindow, () {
        _dnsCoalesceTimer = null;
        if (_disposed) return;
        if (_pendingDnsNotify) {
          _pendingDnsNotify = false;
          notifyListeners();
        }
      });
    } else {
      _pendingDnsNotify = true;
    }
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    _syncChannelNotifiers();
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _dnsCoalesceTimer?.cancel();
    _dnsCoalesceTimer = null;
    _trafficTickNotifier.dispose();
    _connectionsRevisionNotifier.dispose();
    _closedConnectionsRevisionNotifier.dispose();
    _dnsRevisionNotifier.dispose();
    _metricsRevisionNotifier.dispose();
    super.dispose();
  }

  int _currentUpBps = 0;
  int get currentUpBps => _currentUpBps;

  int _currentDownBps = 0;
  int get currentDownBps => _currentDownBps;

  int _peakUpBps = 0;
  int get peakUpBps => _peakUpBps;

  int _peakDownBps = 0;
  int get peakDownBps => _peakDownBps;

  int _sessionUploadBytes = 0;
  int get sessionUploadBytes => _sessionUploadBytes;

  int _sessionDownloadBytes = 0;
  int get sessionDownloadBytes => _sessionDownloadBytes;

  int get totalSessionTrafficBytes =>
      _sessionDownloadBytes + _sessionUploadBytes;

  int _totalRequests = 0;
  int get totalRequests => _totalRequests;

  int _totalDnsQueries = 0;
  int get totalDnsQueries => _totalDnsQueries;

  /// Clash API `/connections` 报告的内核内存；0 表示本轮没有可用值，
  /// 由 AppController 回退到引擎状态里的采样。
  int _coreMemoryBytes = 0;
  int get coreMemoryBytes => _coreMemoryBytes;

  int _appMemoryBytes = 0;
  int get appMemoryBytes => _appMemoryBytes;

  List<ActiveConnection> _connections = const [];
  List<ActiveConnection> get connections => _connections;

  final List<ActiveConnection> _closedConnections = [];
  late final UnmodifiableListView<ActiveConnection> _closedConnectionsView =
      UnmodifiableListView<ActiveConnection>(_closedConnections);
  List<ActiveConnection> get closedConnections => _closedConnectionsView;

  int _closedConnectionsRevision = 0;
  int get closedConnectionsRevision => _closedConnectionsRevision;

  int get activeConnectionsCount => _connections.length;

  DateTime? _lastTrafficWsTick;
  Map<String, ({int up, int down, DateTime at})> _connSpeedBaseline = {};

  final LinkedHashSet<String> _seenConnectionIds = LinkedHashSet<String>();
  final LinkedHashSet<String> _seenDnsContexts = LinkedHashSet<String>();

  /// DNS 解析记录：按时间正序保存，对外按「最新在前」返回。
  /// 同一上下文 id 的多行日志合并到同一条记录，避免界面出现碎片行。
  final _dnsRecords = <String, DnsConnectionRecord>{};
  int _dnsEventSeq = 0;
  bool _dnsRecordsDirty = false;
  List<DnsConnectionRecord> _dnsRecordsCache = const [];
  List<DnsConnectionRecord> _activeDnsRecordsCache = const [];
  List<DnsConnectionRecord> _closedDnsRecordsCache = const [];

  void _ensureDnsCaches() {
    if (!_dnsRecordsDirty) return;
    if (_dnsRecords.isEmpty) {
      _dnsRecordsCache = const [];
      _activeDnsRecordsCache = const [];
      _closedDnsRecordsCache = const [];
    } else {
      final values = _dnsRecords.values.toList(growable: false);
      final all = <DnsConnectionRecord>[];
      final active = <DnsConnectionRecord>[];
      final closed = <DnsConnectionRecord>[];
      for (var i = values.length - 1; i >= 0; i--) {
        final record = values[i];
        all.add(record);
        if (record.isActive) active.add(record);
        if (record.isClosed) closed.add(record);
      }
      _dnsRecordsCache = UnmodifiableListView<DnsConnectionRecord>(all);
      _activeDnsRecordsCache = UnmodifiableListView<DnsConnectionRecord>(
        active,
      );
      _closedDnsRecordsCache = UnmodifiableListView<DnsConnectionRecord>(
        closed,
      );
    }
    _dnsRecordsDirty = false;
  }

  List<DnsConnectionRecord> get dnsRecords {
    _ensureDnsCaches();
    return _dnsRecordsCache;
  }

  List<DnsConnectionRecord> get activeDnsRecords {
    _ensureDnsCaches();
    return _activeDnsRecordsCache;
  }

  List<DnsConnectionRecord> get closedDnsRecords {
    _ensureDnsCaches();
    return _closedDnsRecordsCache;
  }

  void _seedZeroTraffic() {
    _trafficHistory.clear();
    final now = DateTime.now();
    for (var i = maxTrafficSamples - 1; i >= 0; i--) {
      _trafficHistory.add(
        TrafficSample(
          timestamp: now.subtract(Duration(seconds: i)),
          uplinkBps: 0,
          downlinkBps: 0,
        ),
      );
    }
    _trafficRevision++;
  }

  /// 开始一次新的代理会话：请求 / DNS 计数、峰值、速度与本会话流量清零。
  void beginSession() {
    _totalRequests = 0;
    _totalDnsQueries = 0;
    _seenConnectionIds.clear();
    _seenDnsContexts.clear();
    if (_dnsRecords.isNotEmpty) {
      _dnsRecords.clear();
      _dnsRecordsCache = const [];
      _activeDnsRecordsCache = const [];
      _closedDnsRecordsCache = const [];
      _dnsRecordsDirty = false;
      _dnsRevision++;
    }
    _dnsEventSeq = 0;
    _resetLiveData();
    _sessionUploadBytes = 0;
    _sessionDownloadBytes = 0;
    _seedZeroTraffic();
    _metricsRevision++;
    notifyListeners();
  }

  /// 断开连接：归档剩余活动连接与进行中的 DNS 记录，清掉运行态峰值/速度/内存。
  /// 保留 [_closedConnections] 与 [_dnsRecords] 供断开后回溯。
  void endSession() {
    _archiveVanishedConnections(const []);
    _settleActiveDnsRecords();
    _resetLiveData();
    _metricsRevision++;
    notifyListeners();
  }

  void _archiveVanishedConnections(List<ActiveConnection> nextConnections) {
    if (_connections.isEmpty) return;
    final nextIds = <String>{for (final conn in nextConnections) conn.id};
    var changed = false;
    for (final prev in _connections) {
      if (!nextIds.contains(prev.id)) {
        _archiveClosedConnection(prev);
        changed = true;
      }
    }
    if (changed) {
      _closedConnectionsRevision++;
    }
  }

  void _archiveClosedConnection(ActiveConnection conn) {
    final archived = conn.copyWith(uploadSpeed: 0, downloadSpeed: 0);
    if (archived.id.isNotEmpty) {
      _closedConnections.removeWhere((item) => item.id == archived.id);
    }
    _closedConnections.insert(0, archived);
    if (_closedConnections.length > maxClosedConnections) {
      _closedConnections.removeRange(
        maxClosedConnections,
        _closedConnections.length,
      );
    }
  }

  void _settleActiveDnsRecords() {
    var changed = false;
    for (final key in _dnsRecords.keys.toList(growable: false)) {
      final record = _dnsRecords[key]!;
      if (!record.isActive) continue;
      final nextStatus = record.answers.isNotEmpty
          ? DnsRecordStatus.resolved
          : DnsRecordStatus.failed;
      _dnsRecords[key] = record.copyWith(status: nextStatus);
      changed = true;
    }
    if (changed) {
      _dnsRecordsDirty = true;
      _dnsRevision++;
    }
  }

  void clearClosedConnections() {
    if (_closedConnections.isEmpty) return;
    _closedConnections.clear();
    _closedConnectionsRevision++;
    notifyListeners();
  }

  void _resetLiveData() {
    _connSpeedBaseline.clear();
    _lastTrafficWsTick = null;
    _peakDownBps = 0;
    _peakUpBps = 0;
    _currentUpBps = 0;
    _currentDownBps = 0;
    _coreMemoryBytes = 0;
    if (_connections.isNotEmpty) {
      _connections = const [];
      _connectionsRevision++;
    }
  }

  /// 记录一次采样。值未变化（含峰值）时仍追加样本，但不触发通知。
  void recordTrafficSample(int upBps, int downBps, {bool notify = true}) {
    final now = DateTime.now();
    _lastTrafficWsTick = now;
    if (_appendTrafficSample(upBps, downBps, now) && notify) {
      notifyListeners();
    }
  }

  bool _appendTrafficSample(int upBps, int downBps, DateTime now) {
    final unchanged =
        upBps == _currentUpBps &&
        downBps == _currentDownBps &&
        upBps <= _peakUpBps &&
        downBps <= _peakDownBps;
    _currentUpBps = upBps;
    _currentDownBps = downBps;
    if (downBps > _peakDownBps) _peakDownBps = downBps;
    if (upBps > _peakUpBps) _peakUpBps = upBps;
    _trafficHistory.add(
      TrafficSample(timestamp: now, uplinkBps: upBps, downlinkBps: downBps),
    );
    if (_trafficHistory.length > maxTrafficSamples) {
      _trafficHistory.removeRange(
        0,
        _trafficHistory.length - maxTrafficSamples,
      );
    }
    _trafficRevision++;
    return !unchanged;
  }

  /// 一次 Clash API 轮询的结果，统一通知一次，避免多个字段各触发一遍。
  void applyPollingSnapshot({
    required List<ActiveConnection> connections,
    required int sessionUploadBytes,
    required int sessionDownloadBytes,
    required int coreMemoryBytes,
    required int appMemoryBytes,
    DateTime? sampledAt,
  }) {
    final now = sampledAt ?? DateTime.now();
    final lastTraffic = _lastTrafficWsTick;
    if (lastTraffic == null ||
        now.difference(lastTraffic) > const Duration(seconds: 2)) {
      // 流量流中断时补零，复用本轮快照的通知。
      _appendTrafficSample(0, 0, now);
    }
    _archiveVanishedConnections(connections);
    final hadConnections = _connections.isNotEmpty;
    _connections = connections.isEmpty
        ? const []
        : List<ActiveConnection>.unmodifiable(
            _withConnectionSpeeds(connections, now),
          );
    if (hadConnections || _connections.isNotEmpty) {
      _connectionsRevision++;
    }
    syncDnsConnections(_connections, notify: false);
    _sessionUploadBytes = sessionUploadBytes;
    _sessionDownloadBytes = sessionDownloadBytes;
    _coreMemoryBytes = coreMemoryBytes;
    _appMemoryBytes = appMemoryBytes;
    _metricsRevision++;
    notifyListeners();
  }

  /// 基于相邻两次轮询的累计字节差，为每条连接计算实时上传/下载速度。
  List<ActiveConnection> _withConnectionSpeeds(
    List<ActiveConnection> raw,
    DateTime now,
  ) {
    final next = <String, ({int up, int down, DateTime at})>{};
    final enriched = <ActiveConnection>[];
    for (final conn in raw) {
      noteRequest(conn.id.trim());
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
    _connSpeedBaseline = next;
    return enriched;
  }

  /// 关闭连接后直接从本地列表移除并归档，不等下一次轮询。
  void replaceConnections(List<ActiveConnection> connections) {
    _archiveVanishedConnections(connections);
    final hadConnections = _connections.isNotEmpty;
    _connections = connections.isEmpty
        ? const []
        : List<ActiveConnection>.unmodifiable(connections);
    if (hadConnections || _connections.isNotEmpty) {
      _connectionsRevision++;
    }
    notifyListeners();
  }

  /// 应用内存采样（轮询之外的初始化阶段也使用），不单独通知。
  void setAppMemoryBytes(int bytes) {
    _appMemoryBytes = bytes;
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

  /// 引擎日志与 Clash WS 可能送来同一事件，共用会话内的有界去重集合。
  /// 返回本次是否变更了 DNS 记录。
  bool ingestLog(String message, {bool notify = true}) {
    final text = message.trim();
    if (text.isEmpty) return false;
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
        noteRequest(contextId.trim());
      } else if (lower.contains('connection from')) {
        incrementRequest();
      }
    }

    if (_dnsLogMarkers.any(lower.contains)) {
      if (contextId != null && contextId.isNotEmpty) {
        noteDnsContext(contextId);
      } else {
        incrementDnsQuery();
      }
    }

    // 「DNS 查询」页的数据源：把 dns: / router: 行解析成结构化记录。
    // 只消费已经到手的文本，不改变日志页的可见内容；Clash API 的 /logs 流
    // 本身按 settings.logLevel 过滤，FFI 环形日志包含各等级。sing-box
    // v1.14 的逐条记录与 lookup succeed 都是 info 级，默认级别下也能看到
    // 域名、类型与解析结果。
    final dnsEvent = DnsLogParser.parse(text);
    if (dnsEvent != null) {
      final changed = _recordDnsEventInternal(dnsEvent);
      if (changed && notify) {
        _scheduleDnsNotify();
      }
      return changed;
    }
    return false;
  }

  /// 批量消费引擎日志：内部逐行禁用通知，仅在 DNS 记录发生变更时合并触发一次通知。
  void ingestLogsBatch(Iterable<String> messages) {
    var dnsChanged = false;
    for (final message in messages) {
      if (ingestLog(message, notify: false)) {
        dnsChanged = true;
      }
    }
    if (dnsChanged) {
      _scheduleDnsNotify();
    }
  }

  /// 请求去重：同一上下文 id（from/to 两行）只计一次。
  bool noteRequest(String contextId) {
    if (!_seenConnectionIds.add(contextId)) return false;
    _totalRequests++;
    _metricsRevision++;
    _trim(_seenConnectionIds);
    return true;
  }

  /// 没有上下文 id 的请求日志（只数 `connection from` 的一行）。
  void incrementRequest() {
    _totalRequests++;
    _metricsRevision++;
  }

  /// DNS 查询去重：同一上下文 id 的 A/AAAA 多条记录只计一次。
  bool noteDnsContext(String contextId) {
    if (!_seenDnsContexts.add(contextId)) return false;
    _totalDnsQueries++;
    _metricsRevision++;
    _trim(_seenDnsContexts);
    return true;
  }

  /// 没有上下文 id 的 DNS 日志逐条计数。
  void incrementDnsQuery() {
    _totalDnsQueries++;
    _metricsRevision++;
  }

  /// 记录一条由内核日志解析出的 DNS 事件。
  ///
  /// 有上下文 id 的事件按 id 合并（一次解析的 match / exchanged /
  /// lookup succeed 多行归一）；没有 id 的日志（应用自身或旧格式）各自
  /// 生成独立 id，避免不同查询互相覆盖。
  void recordDnsEvent(DnsConnectionRecord event, {bool notify = true}) {
    if (!_recordDnsEventInternal(event)) return;
    if (notify) _scheduleDnsNotify();
  }

  bool _recordDnsEventInternal(DnsConnectionRecord event) {
    var record = event;
    if (record.id.trim().isEmpty) {
      record = record.copyWith(id: 'log-${++_dnsEventSeq}');
    }
    if (!_mergeDnsRecord(record)) return false;
    _trimDnsRecords();
    return true;
  }

  /// 把 Clash API `/connections` 里的 DNS 连接并入记录列表。
  ///
  /// 轮询期间调用方传 `notify: false`，由同一次
  /// [applyPollingSnapshot] 统一通知，避免每 1.2 秒重建两遍页面。
  void syncDnsConnections(
    List<ActiveConnection> connections, {
    bool notify = true,
  }) {
    var changed = false;
    for (final connection in connections) {
      if (!looksLikeDnsConnection(connection)) continue;
      final record = DnsConnectionRecord.fromActiveConnection(connection);
      if (record.id.isEmpty) continue;
      if (_mergeDnsRecord(record)) changed = true;
    }
    if (!changed) return;
    _trimDnsRecords();
    if (notify) notifyListeners();
  }

  void clearDnsRecords() {
    if (_dnsRecords.isEmpty) return;
    _dnsRecords.clear();
    _dnsRecordsCache = const [];
    _activeDnsRecordsCache = const [];
    _closedDnsRecordsCache = const [];
    _dnsRecordsDirty = false;
    _dnsRevision++;
    notifyListeners();
  }

  // 更新同一 id 不改变插入顺序，淘汰最早记录时无需重建索引。
  bool _mergeDnsRecord(DnsConnectionRecord record) {
    final previous = _dnsRecords[record.id];
    final merged = previous?.mergeUpdate(record) ?? record;
    if (merged == previous) return false;
    _dnsRecords[record.id] = merged;
    _dnsRecordsDirty = true;
    _dnsRevision++;
    return true;
  }

  void _trimDnsRecords() {
    var trimmed = false;
    while (_dnsRecords.length > maxDnsRecords) {
      _dnsRecords.remove(_dnsRecords.keys.first);
      trimmed = true;
    }
    if (trimmed) {
      _dnsRecordsDirty = true;
    }
  }

  void _trim(LinkedHashSet<String> seen) {
    while (seen.length > _maxTrackedIds) {
      seen.remove(seen.first);
    }
  }
}
