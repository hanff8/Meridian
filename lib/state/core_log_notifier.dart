import 'package:flutter/foundation.dart';

import '../core/models/telemetry_snapshot.dart';

/// 内核日志流。日志按行高频追加，独立成 [ChangeNotifier] 后只有日志页和
/// 明确订阅日志的组件会重建，不再牵动控制台与外壳。
class CoreLogNotifier extends ChangeNotifier {
  static const int maxEntries = 600;

  final List<CoreLogEntry> _logs = [];

  List<CoreLogEntry> get logs => List.unmodifiable(_logs);

  bool get isEmpty => _logs.isEmpty;

  int get length => _logs.length;

  void add(CoreLogEntry entry) {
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
