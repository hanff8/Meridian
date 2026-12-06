import 'dart:collection';

import 'package:flutter/foundation.dart';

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
  }

  static const int maxTrafficSamples = 60;
  static const int _maxTrackedIds = 10000;

  final List<TrafficSample> _trafficHistory = [];
  List<TrafficSample> get trafficHistory => List.unmodifiable(_trafficHistory);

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
  List<ActiveConnection> get connections => List.unmodifiable(_connections);

  int get activeConnectionsCount => _connections.length;

  final LinkedHashSet<String> _seenConnectionIds = LinkedHashSet<String>();
  final LinkedHashSet<String> _seenDnsContexts = LinkedHashSet<String>();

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
  }

  /// 开始一次新的代理会话：请求 / DNS 计数、峰值、速度与本会话流量清零。
  void beginSession() {
    _totalRequests = 0;
    _totalDnsQueries = 0;
    _seenConnectionIds.clear();
    _seenDnsContexts.clear();
    _peakDownBps = 0;
    _peakUpBps = 0;
    _currentUpBps = 0;
    _currentDownBps = 0;
    _sessionUploadBytes = 0;
    _sessionDownloadBytes = 0;
    _coreMemoryBytes = 0;
    _seedZeroTraffic();
    notifyListeners();
  }

  /// 断开连接：清掉只对运行中内核有意义的峰值、速度、内存与连接列表。
  void endSession() {
    _peakDownBps = 0;
    _peakUpBps = 0;
    _currentUpBps = 0;
    _currentDownBps = 0;
    _coreMemoryBytes = 0;
    _connections = const [];
    notifyListeners();
  }

  /// 记录一次采样。值未变化（含峰值）时仍追加样本，但不触发通知。
  void recordTrafficSample(int upBps, int downBps) {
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
      TrafficSample(
        timestamp: DateTime.now(),
        uplinkBps: upBps,
        downlinkBps: downBps,
      ),
    );
    if (_trafficHistory.length > maxTrafficSamples) {
      _trafficHistory.removeRange(
        0,
        _trafficHistory.length - maxTrafficSamples,
      );
    }
    if (!unchanged) notifyListeners();
  }

  /// 一次 Clash API 轮询的结果，统一通知一次，避免多个字段各触发一遍。
  void applyPollingSnapshot({
    required List<ActiveConnection> connections,
    required int sessionUploadBytes,
    required int sessionDownloadBytes,
    required int coreMemoryBytes,
    required int appMemoryBytes,
  }) {
    _connections = connections;
    _sessionUploadBytes = sessionUploadBytes;
    _sessionDownloadBytes = sessionDownloadBytes;
    _coreMemoryBytes = coreMemoryBytes;
    _appMemoryBytes = appMemoryBytes;
    notifyListeners();
  }

  /// 关闭连接后直接从本地列表移除，不等下一次轮询。
  void replaceConnections(List<ActiveConnection> connections) {
    _connections = connections;
    notifyListeners();
  }

  /// 应用内存采样（轮询之外的初始化阶段也使用），不单独通知。
  void setAppMemoryBytes(int bytes) {
    _appMemoryBytes = bytes;
  }

  /// 请求去重：同一上下文 id（from/to 两行）只计一次。
  bool noteRequest(String contextId) {
    if (!_seenConnectionIds.add(contextId)) return false;
    _totalRequests++;
    _trim(_seenConnectionIds);
    return true;
  }

  /// 没有上下文 id 的请求日志（只数 `connection from` 的一行）。
  void incrementRequest() {
    _totalRequests++;
  }

  /// DNS 查询去重：同一上下文 id 的 A/AAAA 多条记录只计一次。
  bool noteDnsContext(String contextId) {
    if (!_seenDnsContexts.add(contextId)) return false;
    _totalDnsQueries++;
    _trim(_seenDnsContexts);
    return true;
  }

  /// 没有上下文 id 的 DNS 日志逐条计数。
  void incrementDnsQuery() {
    _totalDnsQueries++;
  }

  void _trim(LinkedHashSet<String> seen) {
    while (seen.length > _maxTrackedIds) {
      seen.remove(seen.first);
    }
  }
}
