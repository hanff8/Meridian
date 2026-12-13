import '../models/proxy_node.dart';

/// 按关键词匹配当前配置的节点 tag（大小写不敏感，任一关键词命中即可）。
List<String> matchNodeTags(Iterable<String> tags, List<String> keywords) {
  final normalized = keywords
      .map((item) => item.trim().toLowerCase())
      .where((item) => item.isNotEmpty)
      .toList(growable: false);
  if (normalized.isEmpty) return const [];
  final matches = <String>{};
  for (final raw in tags) {
    final tag = raw.trim();
    if (tag.isEmpty || matches.contains(tag)) continue;
    final lower = tag.toLowerCase();
    if (normalized.any(lower.contains)) matches.add(tag);
  }
  return matches.toList();
}

/// 哪些 sing-box outbound 类型会被当成「策略组」展示。
///
/// 兼容 Clash/Mihomo 风格的别名（`select` / `url-test`），订阅里偶尔会出现。
const Set<String> _selectorTypes = {'selector', 'select'};
const Set<String> _urlTestTypes = {'urltest', 'url-test'};

/// 从一份「已合成」的 sing-box 配置里提取策略组。
///
/// 只读取顶层 `outbounds`，不展开组内成员：成员既可能是真实节点 tag，
/// 也可能是另一个组的 tag，UI 仍按原样展示、可点击切换。
///
/// [selectedTag] 用于还原用户上次选择的节点：没有运行时 Clash API 时，
/// 内核不会告诉我们 `now`，只能从配置里的 `default` 与用户选择推断。
/// [selectedByGroup] 按组名记录用户上次选择，优先于标量 [selectedTag]。
///
/// 顺序保持配置原样，但 `proxy` 组提到最前面——它是用户最常打开的入口。
List<ProxyGroup> strategyGroupsFromConfig(
  Map<String, dynamic> config, {
  String selectedTag = '',
  Map<String, String> selectedByGroup = const {},
}) {
  final outbounds = config['outbounds'];
  if (outbounds is! List) return const [];

  final groups = <ProxyGroup>[];
  for (final raw in outbounds) {
    if (raw is! Map) continue;

    final tag = raw['tag'];
    // 空 tag 无法被引用，展示出来也没有意义。
    if (tag is! String || tag.isEmpty) continue;
    // Clash API 自动注入的全局组，不是用户定义的策略组。
    if (tag == 'GLOBAL') continue;

    final type = raw['type'];
    if (type is! String) continue;
    final normalized = type.toLowerCase();
    final isSelector = _selectorTypes.contains(normalized);
    final isUrlTest = _urlTestTypes.contains(normalized);
    if (!isSelector && !isUrlTest) continue;

    final members = <String>[
      for (final member in (raw['outbounds'] as List? ?? const []))
        if (member is String && member.isNotEmpty) member,
    ];
    if (members.isEmpty) continue;

    final String now;
    if (isSelector) {
      final saved = selectedByGroup[tag];
      final hasSaved = saved != null && saved.isNotEmpty;
      final defaultTag = raw['default'];
      if (hasSaved && members.contains(saved)) {
        now = saved;
      } else if (!hasSaved &&
          selectedTag.isNotEmpty &&
          members.contains(selectedTag)) {
        now = selectedTag;
      } else if (defaultTag is String && members.contains(defaultTag)) {
        now = defaultTag;
      } else {
        now = members.first;
      }
    } else {
      // urltest 没有 default，休息时优先使用首个成员。
      now = members.first;
    }

    groups.add(
      ProxyGroup(
        name: tag,
        type: isSelector ? 'Selector' : 'URLTest',
        now: now,
        all: members,
      ),
    );
  }

  final proxyIndex = groups.indexWhere((g) => g.name == 'proxy');
  if (proxyIndex > 0) {
    final proxy = groups.removeAt(proxyIndex);
    groups.insert(0, proxy);
  }
  return groups;
}
