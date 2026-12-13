import 'package:flutter/foundation.dart';

/// 节点延迟与测速状态：延迟表、单节点测速中标记、批量测速开关。
///
/// 单节点 / 批量测速会连续写入大量延迟值，独立成 [ChangeNotifier] 后策略组页
/// 可以只监听这一份状态；批量写入时用 `notify: false` 合并为一次通知。
class NodeLatencyNotifier extends ChangeNotifier {
  final Map<String, int> _delaysMs = {};
  final Set<String> _testingTags = {};
  final Set<String> _testingGroups = {};
  final Set<String> _testingSubscriptions = {};
  bool _isBatchTesting = false;

  int? latencyForTag(String tag) => _delaysMs[tag];

  bool isTestingTag(String tag) => _testingTags.contains(tag);

  bool isTestingGroup(String groupName) => _testingGroups.contains(groupName);

  bool isTestingSubscription(String subscriptionId) =>
      _testingSubscriptions.contains(subscriptionId);

  bool get isBatchTesting => _isBatchTesting;

  /// 启动时把配置文件里持久化的延迟导入查找表，不通知。
  void seedDelay(String tag, int ms) {
    if (ms > 0) _delaysMs[tag] = ms;
  }

  /// 批量合并来自 Clash API 的延迟表。
  void mergeDelays(Map<String, int> delays, {bool notify = true}) {
    if (delays.isEmpty) return;
    _delaysMs.addAll(delays);
    if (notify) notifyListeners();
  }

  void setDelay(String tag, int ms, {bool notify = true}) {
    _delaysMs[tag] = ms;
    if (notify) notifyListeners();
  }

  void clearDelay(String tag, {bool notify = true}) {
    if (_delaysMs.remove(tag) == null) return;
    if (notify) notifyListeners();
  }

  void beginTest(String tag) {
    _testingTags.add(tag);
    notifyListeners();
  }

  void endTest(String tag) {
    _testingTags.remove(tag);
    notifyListeners();
  }

  void setBatchTesting(bool testing) {
    if (_isBatchTesting == testing) return;
    _isBatchTesting = testing;
    notifyListeners();
  }

  void beginGroupTest(String groupName) {
    if (_testingGroups.add(groupName)) notifyListeners();
  }

  void endGroupTest(String groupName) {
    if (_testingGroups.remove(groupName)) notifyListeners();
  }

  void beginSubscriptionTest(String subscriptionId) {
    if (_testingSubscriptions.add(subscriptionId)) notifyListeners();
  }

  void endSubscriptionTest(String subscriptionId) {
    if (_testingSubscriptions.remove(subscriptionId)) notifyListeners();
  }
}
