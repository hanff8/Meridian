import 'dart:convert';

import 'package:collection/collection.dart';

import 'outbound_graph.dart';

/// 原文用于回退，树用于只读检查。写操作只修改副本，不经 UI 模型往返。
class ConfigDocument {
  ConfigDocument._(this.source, this.root);

  factory ConfigDocument.parse(String source) {
    final value = jsonDecode(source);
    if (value is! Map<String, dynamic>) {
      throw const FormatException('配置文件根节点必须是 JSON 对象');
    }
    return ConfigDocument._(source, value);
  }

  static const encoder = JsonEncoder.withIndent('  ');
  final String source;
  final Map<String, dynamic> root;
  String get formatted => encoder.convert(root);

  /// RFC 7396：对象逐键合并，null 删除，数组按用户给出的顺序整体替换。
  /// 不用 tag 或数组下标猜测身份，避免改变规则优先级。
  ConfigDocument overlay(Map<String, dynamic> patch) {
    Map<String, dynamic> merge(Object? base, Map changes) {
      final next = base is Map
          ? Map<String, dynamic>.from(base)
          : <String, dynamic>{};
      for (final entry in changes.entries) {
        final key = entry.key as String;
        final value = entry.value;
        if (value == null) {
          next.remove(key);
        } else {
          next[key] = value is Map ? merge(next[key], value) : value;
        }
      }
      return next;
    }

    return ConfigDocument.parse(encoder.convert(merge(root, patch)));
  }

  /// 差异列表只显示路径与操作，避免在提示条泄漏密码和节点密钥。
  List<String> changesTo(Map<String, dynamic> other) {
    final changes = <String>[];
    void compare(dynamic a, dynamic b, String path) {
      if (a is Map && b is Map) {
        for (final key in {...a.keys, ...b.keys}) {
          final child = path.isEmpty ? '$key' : '$path.$key';
          if (!b.containsKey(key)) {
            changes.add('删除  $child');
          } else if (!a.containsKey(key)) {
            changes.add('新增  $child');
          } else {
            compare(a[key], b[key], child);
          }
        }
      } else if (!const DeepCollectionEquality().equals(a, b)) {
        changes.add(
          a is List && b is List
              ? '替换数组  $path  (${a.length} → ${b.length})'
              : '覆盖  $path',
        );
      }
    }

    compare(root, other, '');
    return changes;
  }

  /// 对可确定的引用做本地检查。未知扩展交给用户选择的内核。
  List<String> issues({bool grouped = false}) {
    final errors = <String>[];
    List<Map> entries(dynamic value, String path) {
      if (value == null) return const [];
      if (value is! List || value.any((item) => item is! Map)) {
        errors.add('$path 必须是对象数组');
        return const [];
      }
      return value.cast<Map>();
    }

    for (final key in ['log', 'dns', 'route', 'experimental', 'ntp']) {
      if (root.containsKey(key) && root[key] is! Map) errors.add('$key 必须是对象');
    }
    final dns = root['dns'] is Map ? root['dns'] as Map : const {};
    final route = root['route'] is Map ? root['route'] as Map : const {};
    final servers = entries(dns['servers'], 'dns.servers');
    final sets = entries(route['rule_set'], 'route.rule_set');
    final inbound = entries(root['inbounds'], 'inbounds');
    final outbound = entries(root['outbounds'], 'outbounds');
    final endpoints = entries(root['endpoints'], 'endpoints');
    final tags = {
      ...outbound.map((o) => o['tag']),
      ...endpoints.map((o) => o['tag']),
    };
    final dnsTags = servers.map((o) => o['tag']).toSet();
    final setTags = sets.map((o) => o['tag']).toSet();
    for (final group in {
      'dns.servers': servers,
      'route.rule_set': sets,
      'inbounds': inbound,
    }.entries) {
      final seen = <String>{};
      for (final (i, item) in group.value.indexed) {
        final tag = item['tag'];
        if (tag is String && tag.isNotEmpty && !seen.add(tag)) {
          errors.add('${group.key}[$i].tag 重复：$tag');
        }
      }
    }
    void reference(Object? value, Set<dynamic> known, String path) {
      for (final target in value is List ? value : [value]) {
        if (target is String && target.isNotEmpty && !known.contains(target)) {
          errors.add('$path 引用了不存在的标签 $target');
        }
      }
    }

    void resolver(dynamic value, String path) =>
        reference(value is Map ? value['server'] : value, dnsTags, path);
    reference(dns['final'], dnsTags, 'dns.final');
    for (final (i, set) in sets.indexed) {
      reference(
        set['download_detour'],
        tags,
        'route.rule_set[$i].download_detour',
      );
    }
    final ntp = root['ntp'];
    if (ntp is Map) {
      reference(ntp['detour'], tags, 'ntp.detour');
      resolver(ntp['domain_resolver'], 'ntp.domain_resolver');
    }
    resolver(route['default_domain_resolver'], 'route.default_domain_resolver');
    for (final group in {
      'inbounds': inbound,
      'outbounds': outbound,
      'endpoints': endpoints,
      'dns.servers': servers,
    }.entries) {
      for (final (index, item) in group.value.indexed) {
        final path = '${group.key}[$index]';
        resolver(item['domain_resolver'], '$path.domain_resolver');
        if (group.key != 'inbounds') {
          reference(item['detour'], tags, '$path.detour');
        }
      }
    }
    void rules(dynamic raw, String path, bool isDns) {
      for (final (index, rule) in entries(raw, path).indexed) {
        final here = '$path[$index]';
        reference(rule['rule_set'], setTags, '$here.rule_set');
        if (isDns || rule['action'] == 'resolve') {
          reference(rule['server'], dnsTags, '$here.server');
        }
        if (rule['type'] == 'logical') {
          rules(rule['rules'], '$here.rules', isDns);
        }
      }
    }

    rules(dns['rules'], 'dns.rules', true);
    rules(route['rules'], 'route.rules', false);
    errors.addAll(findOutboundGraphIssues(root, enforceTemplate: grouped));
    return errors;
  }

  void validate({bool grouped = false}) {
    final problems = issues(grouped: grouped);
    if (problems.isNotEmpty) throw FormatException(problems.join('；'));
  }
}
