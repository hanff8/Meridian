import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../core/models/telemetry_snapshot.dart';
import '../core/util/log_level.dart';

/// 内核日志流。日志按行高频追加，独立成 [ChangeNotifier] 后只有日志页和
/// 明确订阅日志的组件会重建，不再牵动控制台与外壳。
class CoreLogNotifier extends ChangeNotifier {
  static const int maxEntries = 600;
  static const Duration _coalesceWindow = Duration(milliseconds: 80);

  final List<CoreLogEntry> _logs = [];
  late final UnmodifiableListView<CoreLogEntry> _logsView =
      UnmodifiableListView<CoreLogEntry>(_logs);
  String _minLevel = 'info';

  int _revision = 0;
  final ValueNotifier<int> _revisionNotifier = ValueNotifier<int>(0);
  Timer? _coalesceTimer;
  bool _pendingNotify = false;
  bool _disposed = false;

  /// 当前生效的最低日志级别阈值（规范小写值，默认 `info`）。
  String get minLevel => _minLevel;

  List<CoreLogEntry> get logs => _logsView;

  int get revision => _revision;

  ValueListenable<int> get revisionListenable => _revisionNotifier;

  bool get isEmpty => _logs.isEmpty;

  int get length => _logs.length;

  /// 更新日志过滤阈值，并立即清理缓冲区中低于新阈值的旧日志。
  void setMinLevel(String level) {
    final normalized = normalizeLogLevel(level);
    final levelChanged = _minLevel != normalized;
    _minLevel = normalized;
    final before = _logs.length;
    _logs.removeWhere(
      (entry) => !shouldIncludeLogLevel(entry.level, minLevel: _minLevel),
    );
    if (levelChanged || _logs.length != before) {
      _scheduleNotify(immediate: true);
    }
  }

  void add(CoreLogEntry entry) {
    if (!shouldIncludeLogLevel(entry.level, minLevel: _minLevel)) {
      return;
    }
    _logs.add(entry);
    if (_logs.length > maxEntries) {
      _logs.removeRange(0, _logs.length - maxEntries);
    }
    _scheduleNotify();
  }

  /// 批量追加过滤后的日志条目，只裁剪一次并合并为单次通知。
  void addAll(Iterable<CoreLogEntry> entries) {
    var added = false;
    for (final entry in entries) {
      if (!shouldIncludeLogLevel(entry.level, minLevel: _minLevel)) {
        continue;
      }
      _logs.add(entry);
      added = true;
    }
    if (!added) return;
    if (_logs.length > maxEntries) {
      _logs.removeRange(0, _logs.length - maxEntries);
    }
    _scheduleNotify();
  }

  void clear() {
    if (_logs.isEmpty) return;
    _logs.clear();
    _scheduleNotify(immediate: true);
  }

  void _scheduleNotify({bool immediate = false}) {
    if (_disposed) return;
    if (immediate) {
      _coalesceTimer?.cancel();
      _coalesceTimer = null;
      _pendingNotify = false;
      _flushNotify();
      return;
    }
    if (_coalesceTimer == null) {
      _flushNotify();
      _coalesceTimer = Timer(_coalesceWindow, _onCooldownEnd);
    } else {
      _pendingNotify = true;
    }
  }

  void _onCooldownEnd() {
    _coalesceTimer = null;
    if (_disposed) return;
    if (_pendingNotify) {
      _pendingNotify = false;
      _flushNotify();
    }
  }

  void _flushNotify() {
    if (_disposed) return;
    _revision++;
    _revisionNotifier.value = _revision;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _coalesceTimer?.cancel();
    _coalesceTimer = null;
    _revisionNotifier.dispose();
    super.dispose();
  }
}
