/// 出站引用图校验。
///
/// 所有模板最终都要交给 sing-box。selector / urltest 的成员、路由规则的
/// `outbound` 与 `route.final` 必须指向真实存在的出站 tag，分组之间也不能
/// 互相引用成环（例如 proxy → app-* → proxy）。这类问题 Dart 层不会报错，
/// 只会在内核校验或 Clash 面板里表现为「策略回环」或「出站不存在」。
///
/// 这里只做纯逻辑检查，不依赖 Flutter，也不修改传入的配置。
library;

import 'node_grouper.dart';

/// sing-box 约定俗成的特殊出站 tag。
///
/// 这些 tag 通常由模板显式声明（type 为 direct / block / dns）；即使模板
/// 省略了声明，引用它们也不算悬空，避免把「内置类型」误报成错误。
const Set<String> _builtinTags = {'direct', 'block', 'dns-out'};

/// 返回配置中的出站引用问题；空列表表示引用图健康。
///
/// 检查项：
///   1. selector / urltest 的成员引用了不存在的出站 tag；
///   2. urltest 只能包含真实节点，不能嵌套其他分组；
///   3. app-* / connect / final 只能按约定方向引用其他分组；
///   4. app-* 必须排在所有 region-* 之前；
///   5. 分组引用图存在环（返回从环上某个 tag 出发的完整路径）；
///   6. `route.rules[].outbound` 或 `route.final` 指向不存在的 tag。
///      没有 `outbound` 的规则（如 `action: sniff`）直接跳过。
List<String> findOutboundGraphIssues(
  Map<String, dynamic> config, {
  bool enforceTemplate = true,
}) {
  final issues = <String>[];

  final declaredTags = <String>{};
  final groupMembers = <String, List<String>>{};
  final outbounds = _asMapList(config['outbounds']);

  for (final outbound in outbounds) {
    final tag = outbound['tag'];
    if (tag is! String || tag.isEmpty) continue;
    if (!declaredTags.add(tag)) {
      issues.add('出站 tag 重复：$tag');
    }
    final type = outbound['type'];
    if (type == 'selector' || type == 'urltest') {
      final members = _stringList(outbound['outbounds']);
      groupMembers.putIfAbsent(tag, () => members);
      if (members.isEmpty) {
        issues.add('出站分组 $tag 的 outbounds 为空');
      }
      if (type == 'selector') {
        final defaultTag = outbound['default'];
        if (defaultTag is String &&
            defaultTag.isNotEmpty &&
            !members.contains(defaultTag)) {
          issues.add('selector $tag 的 default $defaultTag 不在成员列表中');
        }
      }
    }
  }

  final knownTags = {
    ...declaredTags,
    if (enforceTemplate) ..._builtinTags,
    for (final endpoint in _asMapList(config['endpoints']))
      if (endpoint['tag'] is String) endpoint['tag'] as String,
  };

  // (a) 分组成员必须指向已声明的出站。
  for (final entry in groupMembers.entries) {
    for (final member in entry.value) {
      if (!knownTags.contains(member)) {
        issues.add('出站分组 ${entry.key} 引用了不存在的出站 tag：$member');
      }
    }
  }

  if (enforceTemplate) _collectStructureIssues(outbounds, groupMembers, issues);

  // (b) 分组之间不能成环。
  _collectCycles(groupMembers, issues);

  // (c) 路由规则与兜底出站。
  final route = config['route'];
  if (route is Map) {
    final rules = route['rules'];
    if (rules is List) {
      for (var index = 0; index < rules.length; index++) {
        final rule = rules[index];
        if (rule is! Map) continue;
        // 没有 outbound 的规则（action / sniff 等）不参与检查。
        for (final target in _stringList(rule['outbound'])) {
          if (!knownTags.contains(target)) {
            issues.add('路由规则 #${index + 1} 引用了不存在的出站 tag：$target');
          }
        }
      }
    }
    final finalTag = route['final'];
    if (finalTag is! String || finalTag.isEmpty) {
      if (enforceTemplate) issues.add('route.final 缺失');
    } else if (!knownTags.contains(finalTag)) {
      issues.add('route.final 指向不存在的出站 tag：$finalTag');
    }
  } else if (enforceTemplate) {
    issues.add('route.final 缺失');
  }

  return issues;
}

/// 分组方向与顺序约束。
///
/// 分组模板的出站图必须保持单向：
///   app-* → connect / region-* → 真实节点
///   connect → auto / region-* → 真实节点
///   final → connect / auto / region-* → 真实节点
/// 任何反向引用（app→app、Connect→app、Final→app、region→region）都会
/// 让 Clash 面板出现「策略回环」；urltest 嵌套分组还会让延迟测到组而不是
/// 节点。这些约束只检查约定名称的分组，自定义静态模板的结构不强行套用。
void _collectStructureIssues(
  List<Map<String, dynamic>> outbounds,
  Map<String, List<String>> groupMembers,
  List<String> issues,
) {
  final groupTags = groupMembers.keys.toSet();
  const nonNodeTypes = {'selector', 'urltest', 'direct', 'block', 'dns'};
  final outboundTypes = <String, String>{
    for (final outbound in outbounds)
      if (outbound['tag'] is String && outbound['type'] is String)
        outbound['tag'] as String: outbound['type'] as String,
  };

  // urltest 的成员必须是真实节点。组 tag 是嵌套，direct/block 之类是内置
  // 出站，都不是可测速的节点。tag 根本不存在的问题已在前面报告。
  for (final outbound in outbounds) {
    final tag = outbound['tag'];
    if (outbound['type'] != 'urltest' || tag is! String) continue;
    for (final member in _stringList(outbound['outbounds'])) {
      if (groupTags.contains(member)) {
        issues.add('urltest $tag 不能包含分组 $member，只能包含真实节点');
      } else if (outboundTypes.containsKey(member) &&
          nonNodeTypes.contains(outboundTypes[member])) {
        issues.add('urltest $tag 的成员 $member 不是真实节点');
      }
    }
  }

  // 兼容旧版 region-* 与新版带国旗地区标签（例如 `🇭🇰 香港`）。
  bool isRegion(String tag) => isRegionGroupTag(tag);
  bool isApp(String tag) => tag.startsWith('app-');

  for (final entry in groupMembers.entries) {
    final tag = entry.key;
    final allowed = switch (tag) {
      'connect' =>
        (String member) =>
            member == 'auto' || isRegion(member) || member == 'direct',
      'final' =>
        (String member) =>
            member == 'connect' ||
            member == 'auto' ||
            isRegion(member) ||
            member == 'direct',
      _ when isApp(tag) =>
        (String member) =>
            member == 'connect' || isRegion(member) || member == 'direct',
      _ => null,
    };
    if (allowed == null) continue;
    for (final member in entry.value) {
      if (!allowed(member)) {
        issues.add('出站分组 $tag 不允许引用 $member');
      }
    }
  }

  // app-* 必须排在所有 region-* 之前，方便面板按应用优先展示。
  final firstRegion = outbounds.indexWhere(
    (outbound) =>
        outbound['tag'] is String && isRegion(outbound['tag'] as String),
  );
  if (firstRegion >= 0) {
    for (var index = 0; index < outbounds.length; index++) {
      final tag = outbounds[index]['tag'];
      if (tag is String && isApp(tag) && index > firstRegion) {
        issues.add('应用分组 $tag 必须排在所有 region-* 之前');
        break;
      }
    }
  }
}

/// DFS 找环。只沿分组（selector / urltest）的边遍历，节点出站是叶子。
void _collectCycles(Map<String, List<String>> graph, List<String> issues) {
  // 0 = 未访问，1 = 当前 DFS 路径上，2 = 已完成。
  final state = <String, int>{};
  final stack = <String>[];
  final reported = <String>{};

  void visit(String tag) {
    state[tag] = 1;
    stack.add(tag);
    for (final member in graph[tag] ?? const <String>[]) {
      // 悬空成员已经在 (a) 中报告，不能当作环继续走。
      if (!graph.containsKey(member)) continue;
      final memberState = state[member] ?? 0;
      if (memberState == 1) {
        final start = stack.indexOf(member);
        if (start < 0) continue;
        final cycle = [...stack.sublist(start), member];
        // 同一环可能从不同起点被再次发现，用旋转后的规范化串去重。
        if (reported.add(_cycleKey(cycle))) {
          issues.add('出站分组存在循环引用：${cycle.join(' -> ')}');
        }
      } else if (memberState == 0) {
        visit(member);
      }
    }
    stack.removeLast();
    state[tag] = 2;
  }

  for (final tag in graph.keys) {
    if ((state[tag] ?? 0) == 0) visit(tag);
  }
}

/// 把环（首尾相同）旋转到字典序最小的起点，便于去重。
String _cycleKey(List<String> cycle) {
  final nodes = cycle.sublist(0, cycle.length - 1);
  if (nodes.isEmpty) return '';
  var best = 0;
  for (var i = 1; i < nodes.length; i++) {
    if (nodes[i].compareTo(nodes[best]) < 0) best = i;
  }
  final rotated = [...nodes.sublist(best), ...nodes.sublist(0, best)];
  return rotated.join('\u0000');
}

List<Map<String, dynamic>> _asMapList(Object? value) {
  if (value is! List) return const [];
  return value
      .whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item))
      .toList();
}

List<String> _stringList(Object? value) {
  if (value is String) return value.isEmpty ? const [] : [value];
  if (value is! List) return const [];
  return value.whereType<String>().where((item) => item.isNotEmpty).toList();
}
