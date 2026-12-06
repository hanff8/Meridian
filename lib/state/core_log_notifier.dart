import 'package:flutter/foundation.dart';

import '../core/models/telemetry_snapshot.dart';
import '../core/util/log_level.dart';

/// 内核日志流。日志按行高频追加，独立成 [ChangeNotifier] 后只有日志页和
/// 明确订阅日志的组件会重建，不再牵动控制台与外壳。
class CoreLogNotifier extends ChangeNotifier {
  static const int maxEntries = 600;

  final List<CoreLogEntry> _logs = [];
  String _minLevel = 'info';

  /// 当前生效的最低日志级别阈值（规范小写值，默认 `info`）。
  String get minLevel => _minLevel;

  List<CoreLogEntry> get logs => List.unmodifiable(_logs);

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
      notifyListeners();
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
    notifyListeners();
  }

  void clear() {
    if (_logs.isEmpty) return;
    _logs.clear();
    notifyListeners();
  }
}
