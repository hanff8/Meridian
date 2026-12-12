import 'dart:convert';

import 'builtin_template.dart';
import 'config_policy.dart';
import 'subscribe_template.dart';
import '../models/app_settings.dart';
import '../models/profile_entry.dart';
import '../models/proxy_node.dart';

/// 合成结果。warnings 用于向 UI 暴露旧格式归一化、被移除的占位符、空分组与冲突标签。
class TemplateSynthesizeResult {
  const TemplateSynthesizeResult({
    required this.configJson,
    required this.nodeCount,
    required this.groupTags,
    this.warnings = const [],
  });

  final String configJson;
  final int nodeCount;
  final List<String> groupTags;
  final List<String> warnings;
}

/// 占位符：{all}、{机场1}、{机场2|❤️ }。
/// label 为分组名，prefix 为可选的节点前缀；分隔符后的空格会保留。
class _Placeholder {
  const _Placeholder(this.label, this.prefix);
  final String label;
  final String prefix;
}

class _ResolvedGroup {
  const _ResolvedGroup(this.key, this.nodes);
  final String key;
  final List<ProxyNode> nodes;
}

class _AutoDns {
  const _AutoDns(this.proxyTag, this.directTag);
  final String proxyTag;
  final String directTag;
}

class _Candidate {
  const _Candidate(this.tag, this.groupKey, this.label);
  final String tag;
  final String groupKey;
  final String label;
}

/// 旧版 dns.servers[].address 的解析结果。
class _LegacyDnsAddress {
  const _LegacyDnsAddress(
    this.type,
    this.server,
    this.port,
    this.path,
    this.serverName,
  );
  final String type;
  final String server;
  final int? port;
  final String path;
  final String serverName;
}

/// 把订阅模板 + 多订阅分组合成为 sing-box v1.14 config.json。
///
/// 前缀有两种入口（都不需要新增公开 API）：
/// 1. 模板占位符「{分组|前缀}」，前缀按模板指定；
/// 2. ProxyNode.outboundConfig 中的 subscription_prefix / group_prefix /
///    prefix / 节点前缀，适合由 UI 在导入订阅时写入。
/// 两种方式都会从最终出站中剥离前缀元数据并改写 tag。
class SubscribeTemplateSynthesizer {
  const SubscribeTemplateSynthesizer();

  static const JsonEncoder _encoder = JsonEncoder.withIndent('  ');

  // 允许从 route.rules 复制到 dns.rules 的匹配键（sing-box 1.14）。
  static const List<String> _dnsRuleKeys = [
    'inbound',
    'ip_version',
    'network',
    'protocol',
    'domain',
    'domain_suffix',
    'domain_keyword',
    'domain_regex',
    'geosite',
    'source_geoip',
    'source_ip_cidr',
    'source_port',
    'source_port_range',
    'port',
    'port_range',
    'process_name',
    'process_path',
    'package_name',
    'user',
    'user_id',
    'clash_mode',
    'invert',
  ];

  static const List<String> _prefixKeys = [
    'subscription_prefix',
    'group_prefix',
    'prefix',
    '节点前缀',
  ];

  TemplateSynthesizeResult synthesize({
    required SubscribeTemplate template,
    required ProfileEntry profile,
    required AppSettings settings,
    // groups['all'] 表示用户在「占位符变量」里显式绑定了 {all}；没有该键时
    // 仍按 `{all}` 语义汇总 profile.nodes 与各分组（见 _resolveGroup）。
    Map<String, List<ProxyNode>> groups = const {},
    Map<String, String> customTextVariables = const {},
    Map<String, String> localRuleSetPaths = const <String, String>{},
    bool skipUncachedRemoteRuleSets = false,
  }) {
    final warnings = <String>[];

    // 分组增强模板不是静态 JSON：它要按当前配置里的节点动态生成
    // 地区组与应用组，所以模板体里只存一个标记，这里直接分流。
    if (template.configJson.contains(_groupedMarker)) {
      return _synthesizeGrouped(
        profile: profile,
        settings: settings,
        groups: groups,
        localRuleSetPaths: localRuleSetPaths,
        skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
      );
    }

    final root = _decodeTemplate(template.configJson);

    // 文本型自定义变量：在占位符解析之前把字符串值里的 {key} 替换成
    // 用户配置的文本（例如自定义 DNS 地址）。只替换已配置且非空的变量，
    // 未配置的 {机场1} / {机场2|前缀} 仍交给下面的节点组解析。
    if (customTextVariables.isNotEmpty) {
      _applyTextVariables(root, customTextVariables);
    }

    // 用户常直接粘贴上游旧模板；先做无副作用的 v1.14 字段归一化。
    _normalizeLegacy(root, warnings);

    final autoDns = _takeAutoSetOutboundsDns(root);
    final normalizedGroups = _normalizeGroups(groups);
    final rawOutbounds = _asMapList(root['outbounds']);
    final templateTags = <String>{
      for (final outbound in rawOutbounds)
        if (outbound['tag'] is String && (outbound['tag'] as String).isNotEmpty)
          outbound['tag'] as String,
    };

    // 先扫描占位符前缀，避免同一节点同时以「带前缀」和「不带前缀」追加两次。
    final groupPrefixes = _scanGroupPrefixes(rawOutbounds, normalizedGroups, profile);
    final nodeGroups = _buildNodeGroups(normalizedGroups, profile);

    final preparedByTag = <String, Map<String, dynamic>>{};
    void remember(Map<String, dynamic> prepared) {
      final tag = (prepared['tag'] as String?) ?? '';
      if (tag.isEmpty) return;
      final previous = preparedByTag[tag];
      if (previous != null) {
        if (_canonicalJson(previous) != _canonicalJson(prepared)) {
          warnings.add('节点出站标签 $tag 重复，已保留首次出现的配置');
        }
        return;
      }
      preparedByTag[tag] = prepared;
    }

    // 全部节点（含未被模板引用的分组）都要追加，保持 profile -> groups 顺序。
    final allNodes = <ProxyNode>[];
    final seenNodes = Set<ProxyNode>.identity();
    void addNodes(Iterable<ProxyNode> nodes) {
      for (final node in nodes) {
        if (seenNodes.add(node)) {
          allNodes.add(node);
        }
      }
    }

    addNodes(profile.nodes);
    for (final list in normalizedGroups.values) {
      addNodes(list);
    }
    for (final node in allNodes) {
      final prepared = _prepareNode(
        node,
        _prefixForNode(node, nodeGroups, groupPrefixes),
      );
      if (prepared != null) remember(prepared);
    }

    final groupTags = <String>[];
    final outboundsOut = <Map<String, dynamic>>[];

    for (final outbound in rawOutbounds) {
      final copy = Map<String, dynamic>.from(outbound);
      final rawList = copy['outbounds'];
      if (rawList is List) {
        final original = List<dynamic>.from(rawList);
        final expanded = <String>[];
        final candidates = <_Candidate>[];
        var hadPlaceholder = false;
        var hadKnownPlaceholder = false;
        var hadUnknownPlaceholder = false;

        for (final item in original) {
          if (item is! String) {
            final literal = item.toString();
            if (literal.isNotEmpty) {
              expanded.add(literal);
              candidates.add(_Candidate(literal, '', ''));
            }
            continue;
          }
          final parsed = _parsePlaceholder(item);
          if (parsed == null) {
            expanded.add(item);
            candidates.add(_Candidate(item, '', ''));
            continue;
          }
          hadPlaceholder = true;
          final resolved = _resolveGroup(parsed.label, normalizedGroups, profile);
          if (resolved == null) {
            hadUnknownPlaceholder = true;
            warnings.add('未知占位符 {${parsed.label}}，已移除');
            continue;
          }
          hadKnownPlaceholder = true;
          _addUnique(groupTags, resolved.key);
          if (resolved.nodes.isEmpty) {
            warnings.add('分组 ${resolved.key} 没有节点，占位符 {${parsed.label}} 已移除');
          }
          for (final node in resolved.nodes) {
            final prefix = parsed.prefix.isNotEmpty
                ? parsed.prefix
                : _prefixForNode(node, nodeGroups, groupPrefixes);
            final prepared = _prepareNode(node, prefix);
            if (prepared == null) continue;
            final tag = prepared['tag'] as String;
            remember(prepared);
            expanded.add(tag);
            candidates.add(_Candidate(tag, resolved.key, parsed.label));
          }
        }

        var finalTags = _applyFilters(
          candidates: candidates,
          filter: copy['filter'],
          warnings: warnings,
          outboundTag: (copy['tag'] as String?) ?? '未知出站',
          defaultAliases: _defaultAliases(profile),
        );
        finalTags = _dedupeTags(finalTags);

        if (hadPlaceholder &&
            finalTags.isEmpty &&
            hadKnownPlaceholder &&
            !hadUnknownPlaceholder) {
          warnings.add('出站 ${copy['tag'] ?? '未知出站'} 展开后为空，已保留模板原样');
          copy['outbounds'] = original;
        } else {
          copy['outbounds'] = finalTags;
        }
      }
      // filter 是模板扩展字段，无论是否解析成功都不能进入最终配置。
      copy.remove('filter');
      outboundsOut.add(copy);
    }

    final appendedTags = <String>{};
    for (final entry in preparedByTag.entries) {
      final tag = entry.key;
      if (templateTags.contains(tag)) {
        warnings.add('节点 $tag 与模板出站重名，已跳过追加');
        continue;
      }
      if (appendedTags.add(tag)) outboundsOut.add(entry.value);
    }
    root['outbounds'] = outboundsOut;

    _injectClashApi(root, settings);
    if (autoDns != null) {
      _applyAutoSetOutboundsDns(
        root: root,
        auto: autoDns,
        outbounds: outboundsOut,
        warnings: warnings,
      );
    }

    // 模板只负责出站拓扑；日志、入站、Clash 控制面、DNS/路由的设置项
    // 由 App 设置统一覆盖，保证模板预览 / 部署 / 运行三份配置一致。
    final patched = applySettingsOverlay(
      root,
      settings,
      origin: ConfigOrigin.template,
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    );

    return TemplateSynthesizeResult(
      configJson: _encoder.convert(patched),
      nodeCount: appendedTags.length,
      groupTags: groupTags,
      warnings: warnings,
    );
  }

  /// 分组增强模板的识别标记。模板体里出现该字符串即走动态生成。
  static const String _groupedMarker = '__builtin_grouped__';

  /// 动态生成分组模板的配置。
  ///
  /// 节点来源：
  ///   * `groups['all']` 存在表示用户在「占位符变量」里显式绑定了 `{all}`
  ///     （可能是另一个订阅或「合并全部订阅」）。此时**只**用绑定的节点，
  ///     不再混入 profile.nodes——否则用户明确选择的订阅会被悄悄覆盖。
  ///   * 没有显式绑定时保持旧行为：合并各订阅分组节点与当前配置节点。
  TemplateSynthesizeResult _synthesizeGrouped({
    required ProfileEntry profile,
    required AppSettings settings,
    required Map<String, List<ProxyNode>> groups,
    required Map<String, String> localRuleSetPaths,
    required bool skipUncachedRemoteRuleSets,
  }) {
    // 与 _resolveGroup 一致，按大小写不敏感识别显式绑定的 {all}。
    List<ProxyNode>? explicitAll;
    for (final entry in groups.entries) {
      if (entry.key.toLowerCase() == 'all') {
        explicitAll = entry.value;
        break;
      }
    }
    final nodes = <ProxyNode>[
      if (explicitAll != null)
        ...explicitAll
      else ...[
        for (final entry in groups.entries)
          if (entry.key.toLowerCase() != 'all') ...entry.value,
        ...profile.nodes,
      ],
    ];

    // 按 tag 去重，避免分组与配置里出现同一节点
    final seen = <String>{};
    final unique = <ProxyNode>[
      for (final node in nodes)
        if (seen.add(node.tag)) node,
    ];

    // 显式绑定即使为空也照用（生成无节点配置）；只有未绑定时才回退到
    // profile，避免用户选择空订阅后又悄悄生成当前配置的节点。
    final effective = unique.isEmpty && explicitAll == null
        ? profile
        : profile.copyWith(nodes: unique);

    final configJson = BuiltinTemplate.synthesize(
      profile: effective,
      settings: settings,
      localRuleSetPaths: localRuleSetPaths,
      skipUncachedRemoteRuleSets: skipUncachedRemoteRuleSets,
    );
    final map = jsonDecode(configJson) as Map<String, dynamic>;
    final outbounds = (map['outbounds'] as List?) ?? const [];
    final groupTags = <String>[
      for (final o in outbounds)
        if (o is Map && o['type'] == 'selector' && o['tag'] is String)
          o['tag'] as String,
    ];

    return TemplateSynthesizeResult(
      configJson: configJson,
      nodeCount: unique.length,
      groupTags: groupTags,
      warnings: const [],
    );
  }

  /// 扫描模板 JSON 中的 `{变量名}` / `{变量名|前缀}` 占位符。
  ///
  /// 优先把模板解析为 JSON AST，遍历所有字符串值（以及字符串键）提取
  /// `{...}`，彻底避免把 JSON 结构花括号误判为变量，同时正确处理 JSON
  /// 转义（如 `\u007b`、`\"`）与嵌入在 URL / 文本中的多个占位符；
  /// 若模板暂不是合法 JSON（如含注释的草稿），则回退到正则扫描。
  ///
  /// 按出现顺序、大小写不敏感去重返回变量名（不含花括号）。`{all}` 也是
  /// 可绑定变量：它默认绑定当前活动订阅，用户可以在「占位符变量」里改绑到
  /// 其他订阅。分组增强模板的模板体只有动态标记，但它的骨架固定用 `{all}`
  /// 汇总节点，所以直接返回 `['all']`，保证面板能立即显示并允许绑定。
  static List<String> extractPlaceholders(String templateJson) {
    if (templateJson.isEmpty) return const <String>[];
    if (templateJson.contains(_groupedMarker)) {
      return const <String>['all'];
    }
    final cached = _placeholderCache[templateJson];
    if (cached != null) return cached;

    final result = <String>[];
    final seen = <String>{};

    void recordLabel(String rawInner) {
      final inner = rawInner.trim();
      if (inner.isEmpty) return;
      final label = inner.split('|').first.trim();
      if (label.isEmpty) return;
      // `{All}` 与 `{all}` 是同一个变量，保留首次出现的写法。
      if (seen.add(label.toLowerCase())) result.add(label);
    }

    void scanString(String text) {
      if (!text.contains('{')) return;
      for (final match in _stringPlaceholderPattern.allMatches(text)) {
        final inner = match.group(1);
        if (inner != null) recordLabel(inner);
      }
    }

    void walk(Object? node) {
      if (node is String) {
        scanString(node);
        return;
      }
      if (node is Map) {
        for (final entry in node.entries) {
          if (entry.key is String) scanString(entry.key as String);
          walk(entry.value);
        }
        return;
      }
      if (node is List) {
        for (final item in node) {
          walk(item);
        }
      }
    }

    var parsedJson = false;
    try {
      final decoded = jsonDecode(templateJson);
      parsedJson = true;
      walk(decoded);
    } on FormatException {
      // 非合法 JSON（例如带注释或正在编辑的草稿）：回退到原文本正则扫描。
    }

    if (!parsedJson) {
      for (final match in _rawPlaceholderPattern.allMatches(templateJson)) {
        final inner = match.group(1);
        if (inner != null) recordLabel(inner);
      }
    }

    final frozen = List<String>.unmodifiable(result);
    if (_placeholderCache.length >= _maxPlaceholderCacheEntries) {
      _placeholderCache.remove(_placeholderCache.keys.first);
    }
    _placeholderCache[templateJson] = frozen;
    return frozen;
  }

  static const int _maxPlaceholderCacheEntries = 32;
  static final Map<String, List<String>> _placeholderCache =
      <String, List<String>>{};

  /// 已解码 JSON 字符串值内的 `{...}` 占位符匹配。
  /// 不跨行且不含嵌套花括号，兼容嵌入文本、空格、符号、引号、数字与 `|前缀`。
  static final RegExp _stringPlaceholderPattern = RegExp(r'\{([^{}\r\n]+)\}');

  /// 非合法 JSON 时的原文本回退正则：首个字符不能是引号/花括号/空白，
  /// 避免把 `{"tag": "x"}` 等 JSON 对象结构误判为占位符。
  static final RegExp _rawPlaceholderPattern =
      RegExp(r'\{\s*([^"{}|\s\r\n][^{}|\r\n]*?)\s*(?:\|[^{}\r\n]*)?\}');

  /// 文本变量不能覆盖的占位符名：`{all}` / `{default}` / `{默认}` 是节点组
  /// 别名，由合成器统一展开成节点列表。它们可以在「占位符变量」面板里显示
  /// 并绑定订阅，但文本替换若命中它们会把模板里的节点引用变成普通字符串，
  /// 出站会因此为空，所以这里单独保留。
  static const Set<String> _textReservedLabels = {
    'all',
    'default',
    '默认',
  };

  static bool _isReservedPlaceholder(String label) {
    return _textReservedLabels.contains(label) ||
        _textReservedLabels.contains(label.toLowerCase());
  }

  /// 递归替换模板 JSON 字符串值（及字符串键）里的文本型变量占位符。
  static void _applyTextVariables(Object? node, Map<String, String> variables) {
    final normalized = <String, String>{};
    for (final entry in variables.entries) {
      final key = entry.key.trim();
      final value = entry.value;
      if (key.isEmpty || value.isEmpty) continue;
      // 内置占位符不能当文本变量覆盖，避免破坏 {all} 的节点展开。
      if (_isReservedPlaceholder(key)) continue;
      normalized[key] = value;
    }
    if (normalized.isEmpty) return;
    _applyNormalizedTextVariables(node, normalized);
  }

  static void _applyNormalizedTextVariables(
    Object? node,
    Map<String, String> variables,
  ) {
    if (node is Map) {
      final entries = node.entries.toList(growable: false);
      var keyChanged = false;
      final nextEntries = <MapEntry<Object?, Object?>>[];
      for (final entry in entries) {
        var nextKey = entry.key;
        if (nextKey is String) {
          final replacedKey = _replaceTextVariables(nextKey, variables);
          if (replacedKey != nextKey) {
            nextKey = replacedKey;
            keyChanged = true;
          }
        }
        var nextValue = entry.value;
        if (nextValue is String) {
          nextValue = _replaceTextVariables(nextValue, variables);
        } else {
          _applyNormalizedTextVariables(nextValue, variables);
        }
        nextEntries.add(MapEntry<Object?, Object?>(nextKey, nextValue));
      }
      if (keyChanged) {
        node.clear();
        for (final entry in nextEntries) {
          node[entry.key] = entry.value;
        }
      } else {
        for (var i = 0; i < entries.length; i++) {
          if (!identical(nextEntries[i].value, entries[i].value)) {
            node[entries[i].key] = nextEntries[i].value;
          }
        }
      }
      return;
    }
    if (node is List) {
      for (var i = 0; i < node.length; i++) {
        final value = node[i];
        if (value is String) {
          final replaced = _replaceTextVariables(value, variables);
          if (replaced != value) node[i] = replaced;
        } else {
          _applyNormalizedTextVariables(value, variables);
        }
      }
    }
  }

  static String _replaceTextVariables(
    String source,
    Map<String, String> variables,
  ) {
    if (!source.contains('{')) return source;
    return source.replaceAllMapped(_stringPlaceholderPattern, (match) {
      final inner = (match.group(1) ?? '').trim();
      if (inner.isEmpty) return match.group(0)!;
      final label = inner.split('|').first.trim();
      if (label.isEmpty || _isReservedPlaceholder(label)) {
        return match.group(0)!;
      }
      final replacement = variables[label];
      return replacement ?? match.group(0)!;
    });
  }

  static Map<String, dynamic> _decodeTemplate(String source) {
    try {
      final decoded = jsonDecode(source);
      if (decoded is! Map) {
        throw const FormatException('订阅模板根节点必须是 JSON 对象');
      }
      return Map<String, dynamic>.from(decoded);
    } on FormatException catch (error) {
      if (error.message.startsWith('订阅模板')) rethrow;
      throw FormatException(
        '订阅模板 JSON 解析失败：${error.message}',
        source,
        error.offset,
      );
    }
  }

  /// 把上游旧模板字段归一化为 sing-box 1.14 字段，所有变更写入 warnings。
  static void _normalizeLegacy(Map<String, dynamic> root, List<String> warnings) {
    if (root['dns'] is Map) {
      final dns = Map<String, dynamic>.from(root['dns'] as Map);
      final servers = _asMapList(dns['servers']);
      final normalizedServers = <Map<String, dynamic>>[];

      for (final server in servers) {
        final copy = Map<String, dynamic>.from(server);
        final tag = (copy['tag'] as String?) ?? '未命名 DNS 服务器';
        if (copy.containsKey('address')) {
          final address = copy.remove('address');
          if (address is String && address.trim().isNotEmpty) {
            final parsed = _parseLegacyDnsAddress(address.trim());
            copy.putIfAbsent('type', () => parsed.type);
            if (parsed.server.isNotEmpty) {
              copy.putIfAbsent('server', () => parsed.server);
            }
            if (parsed.port != null) {
              copy.putIfAbsent('server_port', () => parsed.port);
            }
            if (parsed.path.isNotEmpty && parsed.path != '/') {
              copy.putIfAbsent('path', () => parsed.path);
            }
            if (parsed.type == 'https' || parsed.type == 'tls') {
              final tls = copy['tls'] is Map
                  ? Map<String, dynamic>.from(copy['tls'] as Map)
                  : <String, dynamic>{};
              tls.putIfAbsent('enabled', () => true);
              if (parsed.serverName.isNotEmpty) {
                tls.putIfAbsent('server_name', () => parsed.serverName);
              }
              copy['tls'] = tls;
            }
          }
          warnings.add(
            '旧格式归一化：DNS 服务器 $tag 的 address 已转换为 server（type=${copy['type'] ?? 'udp'}）',
          );
        }
        if (copy.containsKey('address_resolver')) {
          final resolver = copy.remove('address_resolver');
          copy.putIfAbsent('domain_resolver', () => resolver);
          warnings.add('旧格式归一化：DNS 服务器 $tag 的 address_resolver 已转换为 domain_resolver');
        }
        if (copy.containsKey('address_strategy')) {
          final strategy = copy.remove('address_strategy');
          copy.putIfAbsent('strategy', () => strategy);
          warnings.add('旧格式归一化：DNS 服务器 $tag 的 address_strategy 已转换为 strategy');
        }
        normalizedServers.add(copy);
      }
      if (dns.containsKey('servers')) dns['servers'] = normalizedServers;

      final serverTags = <String>{
        for (final server in normalizedServers)
          if (server['tag'] is String) server['tag'] as String,
      };
      final rules = _asMapList(dns['rules']);
      final normalizedRules = <Map<String, dynamic>>[];
      for (final rule in rules) {
        final copy = Map<String, dynamic>.from(rule);
        if (copy.containsKey('outbound')) {
          final targets = _outboundTargets(copy.remove('outbound'));
          final serverTargets = targets.where(serverTags.contains).toList();
          if (serverTargets.isNotEmpty) {
            copy.putIfAbsent('server', () => serverTargets.first);
            warnings.add(
              '旧格式归一化：DNS 规则的 outbound ${serverTargets.join(',')} 已转换为 server',
            );
          } else if (targets.isNotEmpty) {
            warnings.add(
              '旧格式归一化：DNS 规则的 outbound ${targets.join(',')} 不是 DNS server tag，已移除',
            );
          }
        }
        normalizedRules.add(copy);
      }
      if (dns.containsKey('rules')) dns['rules'] = normalizedRules;
      root['dns'] = dns;
    }

    if (root.containsKey('inbounds')) {
      final inbounds = _asMapList(root['inbounds']);
      final normalized = <Map<String, dynamic>>[];
      for (final inbound in inbounds) {
        final copy = Map<String, dynamic>.from(inbound);
        final addresses = <String>[];
        for (final key in ['inet4_address', 'inet6_address']) {
          if (!copy.containsKey(key)) continue;
          final value = copy.remove(key);
          if (value is String && value.trim().isNotEmpty) {
            addresses.add(value.trim());
          } else if (value is List) {
            addresses.addAll(value.whereType<String>());
          }
          warnings.add('旧格式归一化：入站 $key 已转换为 address');
        }
        if (addresses.isNotEmpty) {
          final existing = copy['address'];
          if (existing is List) {
            addresses.insertAll(0, existing.whereType<String>());
          } else if (existing is String && existing.isNotEmpty) {
            addresses.insert(0, existing);
          }
          copy['address'] = addresses;
        }
        normalized.add(copy);
      }
      root['inbounds'] = normalized;
    }
  }

  static _LegacyDnsAddress _parseLegacyDnsAddress(String address) {
    final lower = address.toLowerCase();
    if (lower.startsWith('https://') || lower.startsWith('tls://')) {
      try {
        final uri = Uri.parse(address);
        return _LegacyDnsAddress(
          lower.startsWith('https://') ? 'https' : 'tls',
          uri.host,
          uri.hasPort ? uri.port : null,
          uri.path == '/' ? '' : uri.path,
          uri.host,
        );
      } catch (_) {
        // 退回到普通 host:port 解析。
      }
    }
    if (lower.startsWith('udp://')) {
      try {
        final uri = Uri.parse(address);
        return _LegacyDnsAddress(
          'udp',
          uri.host,
          uri.hasPort ? uri.port : null,
          '',
          '',
        );
      } catch (_) {
        // 退回到普通 host:port 解析。
      }
    }
    if (lower.startsWith('rcode://')) {
      return const _LegacyDnsAddress('local', '', null, '', '');
    }
    final parts = address.split(':');
    final host = parts.first;
    final port = parts.length == 2 ? int.tryParse(parts[1]) : null;
    return _LegacyDnsAddress('udp', host, port, '', '');
  }

  static Map<String, List<ProxyNode>> _normalizeGroups(
    Map<String, List<ProxyNode>> groups,
  ) {
    final result = <String, List<ProxyNode>>{};
    for (final entry in groups.entries) {
      final key = entry.key.trim();
      if (key.isEmpty) continue;
      result[key] = List<ProxyNode>.from(entry.value);
    }
    return result;
  }

  static Set<String> _defaultAliases(ProfileEntry profile) => {
        'all',
        'default',
        '默认',
        '{all}',
        profile.name,
      };

  static _Placeholder? _parsePlaceholder(String value) {
    final trimmed = value.trim();
    if (trimmed.length < 2 ||
        !trimmed.startsWith('{') ||
        !trimmed.endsWith('}')) {
      return null;
    }
    final inner = trimmed.substring(1, trimmed.length - 1);
    if (inner.trim().isEmpty || inner.contains('{') || inner.contains('}')) {
      return null;
    }
    final parts = inner.split('|');
    final label = parts.first.trim();
    if (label.isEmpty) return null;
    // 只吃掉 | 后的第一个空格，保留「前缀 + 空格」里的尾随空格。
    var prefix = parts.sublist(1).join('|');
    if (prefix.startsWith(' ')) prefix = prefix.substring(1);
    return _Placeholder(label, prefix);
  }

  static _ResolvedGroup? _resolveGroup(
    String label,
    Map<String, List<ProxyNode>> groups,
    ProfileEntry profile,
  ) {
    // 用户显式绑定的变量优先，包括 {all}：groups['all'] 表示用户把 {all}
    // 绑到了某个订阅或「合并全部订阅」，必须先于下面的别名汇总分支命中。
    if (groups.containsKey(label)) {
      return _ResolvedGroup(label, groups[label] ?? const <ProxyNode>[]);
    }
    for (final entry in groups.entries) {
      if (entry.key.toLowerCase() == label.toLowerCase()) {
        return _ResolvedGroup(entry.key, entry.value);
      }
    }
    if (_defaultAliases(profile).contains(label) ||
        _isReservedPlaceholder(label)) {
      if (groups.containsKey('all')) {
        return _ResolvedGroup('all', groups['all'] ?? const <ProxyNode>[]);
      }
      // 页面按订阅前缀分组时，groups 里只有「默认分组」「机场1」这类键，
      // 没有显式的 all。此时 {all} / {default} 仍必须汇总所有节点，
      // 否则会被误判成未知占位符整条移除（模板的 proxy / auto 就空了）。
      final merged = <ProxyNode>[];
      final seenTags = <String>{};
      void addAll(Iterable<ProxyNode> nodes) {
        for (final node in nodes) {
          if (seenTags.add(node.tag)) merged.add(node);
        }
      }

      addAll(profile.nodes);
      for (final entry in groups.entries) {
        addAll(entry.value);
      }
      return _ResolvedGroup('all', merged);
    }
    return null;
  }

  static Map<String, String> _scanGroupPrefixes(
    List<Map<String, dynamic>> outbounds,
    Map<String, List<ProxyNode>> groups,
    ProfileEntry profile,
  ) {
    final result = <String, String>{};
    for (final outbound in outbounds) {
      final raw = outbound['outbounds'];
      if (raw is! List) continue;
      for (final item in raw) {
        if (item is! String) continue;
        final parsed = _parsePlaceholder(item);
        if (parsed == null || parsed.prefix.isEmpty) continue;
        final resolved = _resolveGroup(parsed.label, groups, profile);
        if (resolved != null) {
          result.putIfAbsent(resolved.key, () => parsed.prefix);
        }
      }
    }
    return result;
  }

  static Map<ProxyNode, List<String>> _buildNodeGroups(
    Map<String, List<ProxyNode>> groups,
    ProfileEntry profile,
  ) {
    final result = <ProxyNode, List<String>>{};
    for (final entry in groups.entries) {
      for (final node in entry.value) {
        result.putIfAbsent(node, () => <String>[]).add(entry.key);
      }
    }
    for (final node in profile.nodes) {
      result.putIfAbsent(node, () => <String>[]).add('all');
    }
    return result;
  }

  static String _prefixForNode(
    ProxyNode node,
    Map<ProxyNode, List<String>> nodeGroups,
    Map<String, String> groupPrefixes,
  ) {
    for (final key in nodeGroups[node] ?? const <String>[]) {
      final prefix = groupPrefixes[key];
      if (prefix != null && prefix.isNotEmpty) return prefix;
    }
    for (final key in _prefixKeys) {
      final value = node.outboundConfig[key];
      if (value is String && value.isNotEmpty) return value;
    }
    return '';
  }

  static Map<String, dynamic>? _prepareNode(ProxyNode node, String prefix) {
    final config = node.outboundConfig.isEmpty
        ? <String, dynamic>{
            'type': node.protocol,
            'tag': node.tag,
            if (node.server.isNotEmpty) 'server': node.server,
            if (node.serverPort > 0) 'server_port': node.serverPort,
          }
        : ProxyNode.sanitizeOutbound(Map<String, dynamic>.from(node.outboundConfig));

    // 前缀元数据不是 sing-box 字段，必须剥离。
    for (final key in _prefixKeys) {
      config.remove(key);
    }

    final rawTag = config['tag'];
    final tag = rawTag is String && rawTag.isNotEmpty ? rawTag : node.tag;
    if (tag.trim().isEmpty) return null;
    config['tag'] = '$prefix$tag';
    return config;
  }

  static List<String> _applyFilters({
    required List<_Candidate> candidates,
    required Object? filter,
    required List<String> warnings,
    required String outboundTag,
    required Set<String> defaultAliases,
  }) {
    if (filter == null) {
      return candidates.map((candidate) => candidate.tag).toList();
    }
    if (filter is! List) {
      warnings.add('出站 $outboundTag 的 filter 必须是数组，已忽略');
      return candidates.map((candidate) => candidate.tag).toList();
    }

    var current = List<_Candidate>.from(candidates);
    for (final raw in filter) {
      if (raw is! Map) continue;
      final action = (raw['action'] as String?)?.trim().toLowerCase();
      final keywords = (raw['keywords'] is List)
          ? (raw['keywords'] as List)
              .whereType<String>()
              .where((keyword) => keyword.isNotEmpty)
              .toList()
          : <String>[];
      if (keywords.isEmpty) continue;
      final forKeys = (raw['for'] is List)
          ? (raw['for'] as List)
              .whereType<String>()
              .map((key) => key.trim())
              .where((key) => key.isNotEmpty)
              .toList()
          : <String>[];

      bool appliesTo(_Candidate candidate) {
        if (forKeys.isEmpty) return true;
        for (final key in forKeys) {
          if (key == candidate.groupKey ||
              key == candidate.label ||
              (candidate.groupKey == 'all' && defaultAliases.contains(key))) {
            return true;
          }
        }
        return false;
      }

      bool matches(String tag) =>
          keywords.any((keyword) => tag.contains(keyword));

      if (action == 'include') {
        current = current
            .where((candidate) =>
                !appliesTo(candidate) || matches(candidate.tag))
            .toList();
      } else if (action == 'exlude' || action == 'exclude') {
        current = current
            .where((candidate) =>
                !appliesTo(candidate) || !matches(candidate.tag))
            .toList();
      } else {
        warnings.add('出站 $outboundTag 存在未知 filter action：$action，已忽略');
      }
    }
    return current.map((candidate) => candidate.tag).toList();
  }

  static List<String> _dedupeTags(Iterable<String> tags) {
    final seen = <String>{};
    final result = <String>[];
    for (final tag in tags) {
      if (tag.isEmpty) continue;
      if (seen.add(tag)) result.add(tag);
    }
    return result;
  }

  static void _addUnique(List<String> values, String value) {
    if (value.isNotEmpty && !values.contains(value)) values.add(value);
  }

  static void _injectClashApi(Map<String, dynamic> root, AppSettings settings) {
    final experimental = root['experimental'] is Map
        ? Map<String, dynamic>.from(root['experimental'] as Map)
        : <String, dynamic>{};
    final clashApi = experimental['clash_api'] is Map
        ? Map<String, dynamic>.from(experimental['clash_api'] as Map)
        : <String, dynamic>{};
    clashApi['external_controller'] = settings.clashApiAddress;
    clashApi['secret'] = settings.clashApiSecret;
    clashApi['default_mode'] = settings.routingMode.apiValue;
    experimental['clash_api'] = clashApi;
    root['experimental'] = experimental;
  }

  /// 读取并移除模板中的 providers 元数据。
  /// auto_set_outbounds_dns 可放在根节点、providers 或 providers.settings 下。
  static _AutoDns? _takeAutoSetOutboundsDns(Map<String, dynamic> root) {
    Object? raw = root['auto_set_outbounds_dns'];
    final providers = root['providers'];
    if (raw == null && providers is Map) {
      final map = Map<String, dynamic>.from(providers);
      raw = map['auto_set_outbounds_dns'];
      if (raw == null && map['settings'] is Map) {
        final nested = Map<String, dynamic>.from(map['settings'] as Map);
        raw = nested['auto_set_outbounds_dns'];
      }
    }
    if (raw == null && root['subscribe_template'] is Map) {
      final meta = Map<String, dynamic>.from(root['subscribe_template'] as Map);
      raw = meta['auto_set_outbounds_dns'];
    }

    root.remove('auto_set_outbounds_dns');
    root.remove('providers');
    root.remove('subscribe_template');

    if (raw is! Map) return null;
    final proxyTag = (raw['proxy'] as String?)?.trim();
    final directTag = (raw['direct'] as String?)?.trim();
    if (proxyTag == null ||
        proxyTag.isEmpty ||
        directTag == null ||
        directTag.isEmpty) {
      return null;
    }
    return _AutoDns(proxyTag, directTag);
  }

  static void _applyAutoSetOutboundsDns({
    required Map<String, dynamic> root,
    required _AutoDns auto,
    required List<Map<String, dynamic>> outbounds,
    required List<String> warnings,
  }) {
    if (root['dns'] is! Map || root['route'] is! Map) {
      warnings.add('自动 DNS：模板缺少 dns 或 route 配置，已跳过');
      return;
    }
    final dns = Map<String, dynamic>.from(root['dns'] as Map);
    final route = Map<String, dynamic>.from(root['route'] as Map);
    final servers = _asMapList(dns['servers']);
    final outboundTags = <String>{
      for (final outbound in outbounds)
        if (outbound['tag'] is String) outbound['tag'] as String,
    };

    final proxyTemplate = _serverByTag(servers, auto.proxyTag);
    final directTemplate = _serverByTag(servers, auto.directTag);
    if (proxyTemplate == null || directTemplate == null) {
      warnings.add(
        '自动 DNS：模板 dns.servers 缺少 ${auto.proxyTag} 或 ${auto.directTag}，已跳过',
      );
      return;
    }

    final existingRules = _asMapList(dns['rules']);
    final seenRules = <String>{for (final rule in existingRules) _canonicalJson(rule)};
    final generatedRules = <Map<String, dynamic>>[];
    final generatedServers = <Map<String, dynamic>>[];

    for (final rule in _asMapList(route['rules'])) {
      final outboundTargets = _outboundTargets(rule['outbound']);
      if (outboundTargets.isEmpty) continue;
      final copied = _copyDnsRuleKeys(rule);
      // 只有匹配键的规则才值得派生，避免生成匹配全部查询的 DNS 规则。
      if (copied.isEmpty) continue;

      for (final outbound in outboundTargets) {
        if (outbound == 'block' || outbound == 'dns-out' || outbound == 'any') {
          continue;
        }
        final ruleCopy = Map<String, dynamic>.from(copied);
        if (outbound == 'direct') {
          ruleCopy['server'] = auto.directTag;
        } else {
          final dnsTag = '${outbound}_dns';
          ruleCopy['server'] = dnsTag;
          final serverExists = _serverByTag(servers, dnsTag) != null ||
              _serverByTag(generatedServers, dnsTag) != null;
          if (!serverExists) {
            final clone = Map<String, dynamic>.from(proxyTemplate);
            clone['tag'] = dnsTag;
            // 模板里的代理 DNS 自带 detour 时会被一起克隆；先清掉再按本次
            // 的出站决定。目标是空的 direct 出站时不写 detour：内核会拒绝
            // 「detour to an empty direct outbound」，不写即为直连。
            clone.remove('detour');
            final detour = resolveDnsDetour(outbound, outbounds);
            if (detour != null) clone['detour'] = detour;
            generatedServers.add(clone);
            warnings.add('自动 DNS：已为出站 $outbound 生成 DNS 服务器 $dnsTag');
          }
          if (!outboundTags.contains(outbound)) {
            warnings.add('自动 DNS：出站 $outbound 未在最终配置中找到，仍按名称生成 $dnsTag');
          }
        }
        final key = _canonicalJson(ruleCopy);
        if (seenRules.add(key)) generatedRules.add(ruleCopy);
      }
    }

    if (generatedServers.isNotEmpty) {
      dns['servers'] = [...servers, ...generatedServers];
    }
    if (generatedRules.isNotEmpty) {
      dns['rules'] = [...existingRules, ...generatedRules];
    }
    root['dns'] = dns;
    root['route'] = route;
  }

  static Map<String, dynamic>? _serverByTag(
    List<Map<String, dynamic>> servers,
    String tag,
  ) {
    for (final server in servers) {
      if (server['tag'] == tag) return server;
    }
    return null;
  }

  static List<String> _outboundTargets(Object? value) {
    if (value is String) {
      return value.trim().isEmpty ? const <String>[] : [value.trim()];
    }
    if (value is List) {
      return value
          .whereType<String>()
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toList();
    }
    return const <String>[];
  }

  static Map<String, dynamic> _copyDnsRuleKeys(Map<String, dynamic> rule) {
    final result = <String, dynamic>{};
    for (final key in _dnsRuleKeys) {
      if (!rule.containsKey(key) || rule[key] == null) continue;
      result[key] = _deepCopy(rule[key]);
    }
    return result;
  }

  static Object? _deepCopy(Object? value) {
    if (value is Map) {
      return <String, dynamic>{
        for (final entry in value.entries)
          entry.key.toString(): _deepCopy(entry.value),
      };
    }
    if (value is List) {
      return <dynamic>[for (final item in value) _deepCopy(item)];
    }
    return value;
  }

  static List<Map<String, dynamic>> _asMapList(Object? value) {
    if (value is! List) return <Map<String, dynamic>>[];
    return value
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  static String _canonicalJson(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      final joined = keys
          .map((key) => '${jsonEncode(key)}:${_canonicalJson(value[key])}')
          .join(',');
      return '{$joined}';
    }
    if (value is List) {
      final joined = value.map(_canonicalJson).join(',');
      return '[$joined]';
    }
    return jsonEncode(value);
  }
}
