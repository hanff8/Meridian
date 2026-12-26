import 'package:flutter/foundation.dart';

class _TagLatencyNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

/// 节点延迟与测速状态：延迟表、单节点测速中标记、批量测速开关。
///
/// 单节点 / 批量测速会连续写入大量延迟值，独立成 [ChangeNotifier] 后策略组页
/// 可以只监听这一份状态；批量写入时用 `notify: false` 合并为一次通知，
/// 单节点组件也可通过 [listenableForTag] 精确订阅单个 tag。
class NodeLatencyNotifier extends ChangeNotifier {
  final Map<String, int> _delaysMs = {};
  final Set<String> _testingTags = {};
  final Set<String> _failedTags = <String>{};
  final Set<String> _testingGroups = {};
  final Set<String> _testingSubscriptions = {};
  final Map<String, _TagLatencyNotifier> _tagNotifiers = {};
  bool _isBatchTesting = false;

  int? latencyForTag(String tag) => _delaysMs[tag];

  bool isTestingTag(String tag) => _testingTags.contains(tag);

  bool isFailedTag(String tag) => _failedTags.contains(tag);

  bool isTestingGroup(String groupName) => _testingGroups.contains(groupName);

  bool isTestingSubscription(String subscriptionId) =>
      _testingSubscriptions.contains(subscriptionId);

  bool get isBatchTesting => _isBatchTesting;

  /// 返回仅在指定 [tag] 的延迟、测速中或失败状态变更时触发的 [Listenable]。
  Listenable listenableForTag(String tag) =>
      _tagNotifiers.putIfAbsent(tag, _TagLatencyNotifier.new);

  void _notifyTag(String tag) => _tagNotifiers[tag]?.notify();

  /// 启动时把配置文件里持久化的延迟导入查找表，不通知。
  void seedDelay(String tag, int ms) {
    if (ms > 0) {
      _delaysMs[tag] = ms;
      _failedTags.remove(tag);
    }
  }

  /// 批量合并来自 Clash API 的延迟表。
  void mergeDelays(Map<String, int> delays, {bool notify = true}) {
    if (delays.isEmpty) return;
    final affected = <String>[];
    delays.forEach((tag, ms) {
      final prev = _delaysMs[tag];
      _delaysMs[tag] = ms;
      final failedChanged =
          ms > 0 ? _failedTags.remove(tag) : _failedTags.add(tag);
      if (prev != ms || failedChanged) {
        affected.add(tag);
      }
    });
    for (final tag in affected) {
      _notifyTag(tag);
    }
    if (notify) notifyListeners();
  }

  void setDelay(String tag, int ms, {bool notify = true}) {
    final prev = _delaysMs[tag];
    _delaysMs[tag] = ms;
    final failedChanged =
        ms > 0 ? _failedTags.remove(tag) : _failedTags.add(tag);
    if (prev != ms || failedChanged) {
      _notifyTag(tag);
    }
    if (notify) notifyListeners();
  }

  void clearDelay(String tag, {bool notify = true}) {
    final removed = _delaysMs.remove(tag) != null;
    final markedFailed = _failedTags.add(tag);
    if (!removed && !markedFailed) return;
    _notifyTag(tag);
    if (notify) notifyListeners();
  }

  void beginTest(String tag) {
    _testingTags.add(tag);
    _notifyTag(tag);
    notifyListeners();
  }

  void endTest(String tag) {
    final wasTesting = _testingTags.remove(tag);
    final delay = _delaysMs[tag];
    final failedChanged = (delay == null || delay <= 0)
        ? _failedTags.add(tag)
        : _failedTags.remove(tag);
    if (wasTesting || failedChanged) {
      _notifyTag(tag);
      notifyListeners();
    }
  }

  /// 批量标记多个节点进入测速状态，合并为一次全局通知。
  void beginTestBatch(Iterable<String> tags) {
    final affected = <String>[];
    for (final tag in tags) {
      if (_testingTags.add(tag)) {
        affected.add(tag);
      }
    }
    if (affected.isEmpty) return;
    for (final tag in affected) {
      _notifyTag(tag);
    }
    notifyListeners();
  }

  /// 批量结束多个节点的测速状态，合并为一次全局通知。
  void endTestBatch(Iterable<String> tags) {
    final affected = <String>[];
    for (final tag in tags) {
      final wasTesting = _testingTags.remove(tag);
      final delay = _delaysMs[tag];
      final failedChanged = (delay == null || delay <= 0)
          ? _failedTags.add(tag)
          : _failedTags.remove(tag);
      if (wasTesting || failedChanged) {
        affected.add(tag);
      }
    }
    if (affected.isEmpty) return;
    for (final tag in affected) {
      _notifyTag(tag);
    }
    notifyListeners();
  }

  /// 批量应用测速结果（正值更新延迟并清除失败标记；null/非正值清除延迟并标记失败）。
  void applyBatchResults(Map<String, int?> results, {bool notify = true}) {
    if (results.isEmpty) return;
    final affected = <String>[];
    results.forEach((tag, ms) {
      if (ms != null && ms > 0) {
        final prev = _delaysMs[tag];
        _delaysMs[tag] = ms;
        final failedChanged = _failedTags.remove(tag);
        if (prev != ms || failedChanged) {
          affected.add(tag);
        }
      } else {
        final removed = _delaysMs.remove(tag) != null;
        final markedFailed = _failedTags.add(tag);
        if (removed || markedFailed) {
          affected.add(tag);
        }
      }
    });
    if (affected.isEmpty) return;
    for (final tag in affected) {
      _notifyTag(tag);
    }
    if (notify) notifyListeners();
  }

  void setBatchTesting(bool testing) {
    if (_isBatchTesting == testing) return;
    _isBatchTesting = testing;
    notifyListeners();
  }

  void beginGroupTest(String groupName) {
    if (_testingGroups.add(groupName)) {
      _notifyTag(groupName);
      notifyListeners();
    }
  }

  void endGroupTest(String groupName) {
    if (_testingGroups.remove(groupName)) {
      _notifyTag(groupName);
      notifyListeners();
    }
  }

  void beginSubscriptionTest(String subscriptionId) {
    if (_testingSubscriptions.add(subscriptionId)) notifyListeners();
  }

  void endSubscriptionTest(String subscriptionId) {
    if (_testingSubscriptions.remove(subscriptionId)) notifyListeners();
  }

  @override
  void dispose() {
    for (final notifier in _tagNotifiers.values) {
      notifier.dispose();
    }
    _tagNotifiers.clear();
    super.dispose();
  }
}
