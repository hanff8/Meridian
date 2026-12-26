import '../models/telemetry_snapshot.dart';

/// 单条内核日志的结构化解析结果。
///
/// 纯 Dart，不依赖 Flutter UI。非结构化日志（如 `debug-line-01`）的
/// [body] 严格等于 `entry.message.trim()`。
class StructuredCoreLog {
  StructuredCoreLog({
    required this.entry,
    required this.body,
    this.contextId,
    this.elapsed,
    this.module,
    this.protocol,
    this.tag,
    this.action,
    this.target,
    this.routeTarget,
    this.ruleMatch,
  });

  final CoreLogEntry entry;
  final String? contextId;
  final String? elapsed;
  final String? module;
  final String? protocol;
  final String? tag;
  final String? action;
  final String? target;
  final String? routeTarget;
  final String? ruleMatch;
  final String body;

  bool get isStructured =>
      contextId != null ||
      module != null ||
      protocol != null ||
      tag != null ||
      target != null ||
      routeTarget != null ||
      ruleMatch != null;

  String get moduleDisplay =>
      protocol != null && module != null ? '$module/$protocol' : (module ?? '');

  /// 用于关键字过滤的小写拼接串，首次访问时计算并缓存。
  late final String searchableLower = [
    entry.message,
    entry.source,
    module,
    protocol,
    tag,
    contextId,
    action,
    target,
    routeTarget,
    ruleMatch,
  ].whereType<String>().where((s) => s.isNotEmpty).join('\n').toLowerCase();

  Map<String, String> get displayFields {
    final fields = <String, String>{};
    void put(String label, String? value) {
      if (value != null && value.isNotEmpty) fields[label] = value;
    }

    put('上下文 ID', contextId);
    put('耗时', elapsed);
    put('模块', module);
    put('协议', protocol);
    put('标签', tag);
    put('动作', action);
    put('目标地址', target);
    put('命中规则', ruleMatch);
    put('路由去向', routeTarget);
    put('来源', entry.source);
    put('原始消息', entry.message);
    return fields;
  }
}

class StructuredLogParser {
  const StructuredLogParser._();

  static final RegExp _timestamp = RegExp(
    r'^(?:[+-]\d{4}\s+)?\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}'
    r'(?:[.,]\d+)?(?:Z|[+-]\d{2}:?\d{2})?\s+',
  );
  static final RegExp _level = RegExp(
    r'^(?:TRACE|DEBUG|INFO|WARN|WARNING|ERROR|FATAL|PANIC)(?:\[\d+\])?:?\s+',
  );
  static final RegExp _context = RegExp(
    r'^\[([0-9A-Za-z]+)\s+'
    r'((?:\d+(?:\.\d+)?(?:ns|µs|μs|us|ms|s|m|h))+)\]\s*',
  );
  static final RegExp _modulePrefix = RegExp(
    r'^([A-Za-z][A-Za-z0-9_-]*)(?:/([A-Za-z0-9][A-Za-z0-9_.+-]*))?'
    r'(?:\[([^\]]+)\])?:(?:\s+|$)',
  );

  static const Set<String> _knownModules = {
    'inbound',
    'outbound',
    'router',
    'route',
    'dns',
    'clash-api',
    'network',
    'cache-file',
    'ntp',
    'log',
    'meridian',
    'platform',
    'box',
    'endpoint',
    'service',
    'transport',
    'tls',
  };

  static final RegExp _inboundConn = RegExp(
    r'^inbound\s+(?:packet\s+)?connection\s+(?:from|to)\s+(\S+)',
  );
  static final RegExp _outboundConn = RegExp(
    r'^outbound\s+(?:packet\s+)?connection\s+to\s+(\S+)',
  );
  static final RegExp _match = RegExp(r'^match\[(\d+)\]\s+(.*?)\s*=>\s*(.+)$');
  static final RegExp _processPath = RegExp(r'^found process path:\s*(.+)$');
  static final RegExp _lookupDomain = RegExp(r'^lookup domain\s+(\S+)');
  static final RegExp _lookupResult = RegExp(
    r'^lookup (succeed|failed|rejected) for\s+(\S+?)(?::(?:\s|$)|\s|$)',
  );
  static final RegExp _exchangeFailed = RegExp(
    r'^exchange (?:failed|error) for\s+(\S+?)(?::(?:\s|$)|\s|$)',
  );
  static final RegExp _exchanged = RegExp(r'^exchanged\s+(\S+)');
  static final RegExp _cached = RegExp(
    r'^(?:cached|optimistic|refreshed)\s+(\S+)',
  );
  static final RegExp _rejected = RegExp(r'^rejected\s+(\S+)');
  static final RegExp _dial = RegExp(r'\bdial (?:tcp|udp)\d*\s+(\S+)');
  static final RegExp _listening = RegExp(
    r'(?:listening at|server started at)\s+(\S+)',
  );
  static final RegExp _lifecycle = RegExp(
    r'^(?:sing-box\s+(?:started|stopped|closed|starting|stopping)|'
    r'(?:started|stopped|closed)\b)',
  );

  static StructuredCoreLog parse(CoreLogEntry entry) {
    final raw = entry.message.trim();
    var rest = raw;

    rest = _strip(rest, _timestamp);
    rest = _strip(rest, _level);
    rest = _strip(rest, _timestamp);

    String? contextId;
    String? elapsed;
    String? module;
    String? protocol;
    String? tag;

    void takeContext() {
      final m = _context.firstMatch(rest);
      if (m != null && contextId == null) {
        contextId = m.group(1);
        elapsed = m.group(2);
        rest = rest.substring(m.end);
      }
    }

    takeContext();

    final mm = _modulePrefix.firstMatch(rest);
    if (mm != null) {
      final name = mm.group(1)!;
      final proto = mm.group(2);
      final tg = mm.group(3);
      final lower = name.toLowerCase();
      final known = _knownModules.contains(lower);
      final looksLikeModule =
          (proto != null || tg != null) &&
          RegExp(r'^[a-z][a-z0-9-]*$').hasMatch(name);
      if (known || looksLikeModule) {
        module = lower == 'route' ? 'router' : lower;
        protocol = proto?.toLowerCase();
        tag = tg;
        rest = rest.substring(mm.end);
        takeContext();
      }
    }

    final body = rest.trim();

    String? action;
    String? target;
    String? routeTarget;
    String? ruleMatch;

    void set(String a, {String? t, String? route, String? rule}) {
      action = a;
      target = t;
      routeTarget = route;
      ruleMatch = rule;
    }

    String? domain(String? s) {
      if (s == null) return null;
      return s.endsWith('.') && s.length > 1 ? s.substring(0, s.length - 1) : s;
    }

    RegExpMatch? m;
    if (module == 'inbound' && (m = _inboundConn.firstMatch(body)) != null) {
      set('inbound_conn', t: m!.group(1));
    } else if (module == 'outbound' &&
        (m = _outboundConn.firstMatch(body)) != null) {
      set('outbound_conn', t: m!.group(1));
    } else if ((module == 'router' || module == 'dns') &&
        (m = _match.firstMatch(body)) != null) {
      set(
        module == 'dns' ? 'dns_match' : 'route_match',
        route: m!.group(3)!.trim(),
        rule: m.group(2)!.trim(),
      );
    } else if (module == 'router' &&
        (m = _processPath.firstMatch(body)) != null) {
      set('process', t: m!.group(1)!.trim());
    } else if (module == 'dns') {
      if ((m = _lookupDomain.firstMatch(body)) != null) {
        set('dns_lookup', t: domain(m!.group(1)));
      } else if ((m = _lookupResult.firstMatch(body)) != null) {
        set(
          m!.group(1) == 'succeed' ? 'dns_lookup' : 'dns_error',
          t: domain(m.group(2)),
        );
      } else if ((m = _exchangeFailed.firstMatch(body)) != null) {
        set('dns_error', t: domain(m!.group(1)));
      } else if ((m = _exchanged.firstMatch(body)) != null) {
        set('dns_exchange', t: domain(m!.group(1)));
      } else if ((m = _cached.firstMatch(body)) != null) {
        set('dns_cache', t: domain(m!.group(1)));
      } else if ((m = _rejected.firstMatch(body)) != null) {
        set('dns_error', t: domain(m!.group(1)));
      }
    }

    if (action == null) {
      if ((m = _dial.firstMatch(body)) != null) {
        var addr = m!.group(1)!;
        if (addr.endsWith(':')) addr = addr.substring(0, addr.length - 1);
        set('dial_error', t: addr);
      } else if ((m = _listening.firstMatch(body)) != null) {
        set('lifecycle', t: m!.group(1));
      } else if (_lifecycle.hasMatch(body)) {
        set('lifecycle');
      }
    }

    final structured =
        contextId != null ||
        module != null ||
        protocol != null ||
        tag != null ||
        target != null ||
        routeTarget != null ||
        ruleMatch != null;

    return StructuredCoreLog(
      entry: entry,
      contextId: contextId,
      elapsed: elapsed,
      module: module,
      protocol: protocol,
      tag: tag,
      action: action,
      target: target,
      routeTarget: routeTarget,
      ruleMatch: ruleMatch,
      body: structured && body.isNotEmpty ? body : raw,
    );
  }

  static String _strip(String s, RegExp re) {
    final m = re.firstMatch(s);
    return m == null ? s : s.substring(m.end);
  }
}

/// 结构化字段谓词种类。
enum StructuredLogField {
  module,
  protocol,
  tag,
  id,
  target,
  route,
  rule,
  source,
  level,
}

/// 搜索框输入的解析结果：字段谓词（AND）+ 自由文本词（AND）。
class StructuredLogQuery {
  const StructuredLogQuery._(this.fieldTerms, this.freeTerms);

  /// 各字段的小写谓词值，同字段多个值同样 AND。
  final Map<StructuredLogField, List<String>> fieldTerms;

  /// 小写自由文本词，匹配 [StructuredCoreLog.searchableLower]。
  final List<String> freeTerms;

  static const Map<String, StructuredLogField> _prefixes = {
    'module': StructuredLogField.module,
    'mod': StructuredLogField.module,
    'm': StructuredLogField.module,
    'proto': StructuredLogField.protocol,
    'protocol': StructuredLogField.protocol,
    'tag': StructuredLogField.tag,
    't': StructuredLogField.tag,
    'id': StructuredLogField.id,
    'ctx': StructuredLogField.id,
    'cid': StructuredLogField.id,
    'target': StructuredLogField.target,
    'host': StructuredLogField.target,
    'domain': StructuredLogField.target,
    'route': StructuredLogField.route,
    'out': StructuredLogField.route,
    'to': StructuredLogField.route,
    'rule': StructuredLogField.rule,
    'source': StructuredLogField.source,
    'src': StructuredLogField.source,
    'level': StructuredLogField.level,
    'lvl': StructuredLogField.level,
  };

  static const StructuredLogQuery empty = StructuredLogQuery._({}, []);

  static StructuredLogQuery parse(String rawQuery) {
    final tokens = _tokenize(rawQuery);
    final fields = <StructuredLogField, List<String>>{};
    final free = <String>[];
    for (final token in tokens) {
      final idx = token.indexOf(':');
      if (idx > 0) {
        final field = _prefixes[token.substring(0, idx).toLowerCase()];
        if (field != null) {
          final value = token.substring(idx + 1).trim().toLowerCase();
          // 输入到一半的 `tag:` 不产生过滤。
          if (value.isNotEmpty) {
            fields.putIfAbsent(field, () => []).add(value);
          }
          continue;
        }
      }
      final term = token.trim().toLowerCase();
      if (term.isNotEmpty) free.add(term);
    }
    return StructuredLogQuery._(fields, free);
  }

  bool get isEmpty => fieldTerms.isEmpty && freeTerms.isEmpty;

  bool matches(StructuredCoreLog log) {
    for (final e in fieldTerms.entries) {
      final candidates = _candidates(log, e.key);
      for (final v in e.value) {
        if (!candidates.any((c) => c.contains(v))) return false;
      }
    }
    if (freeTerms.isNotEmpty) {
      final hay = log.searchableLower;
      for (final t in freeTerms) {
        if (!hay.contains(t)) return false;
      }
    }
    return true;
  }

  static List<String> _candidates(StructuredCoreLog log, StructuredLogField f) {
    final List<String?> values;
    switch (f) {
      case StructuredLogField.module:
        values = [log.module, log.moduleDisplay];
      case StructuredLogField.protocol:
        values = [log.protocol];
      case StructuredLogField.tag:
        values = [log.tag];
      case StructuredLogField.id:
        values = [log.contextId];
      case StructuredLogField.target:
        values = [log.target];
      case StructuredLogField.route:
        values = [log.routeTarget];
      case StructuredLogField.rule:
        values = [log.ruleMatch];
      case StructuredLogField.source:
        values = [log.entry.source];
      case StructuredLogField.level:
        values = [log.entry.level];
    }
    return [
      for (final v in values)
        if (v != null && v.isNotEmpty) v.toLowerCase(),
    ];
  }

  /// 按空白切词，双引号内的空白保留，引号本身丢弃。
  static List<String> _tokenize(String input) {
    final tokens = <String>[];
    final buf = StringBuffer();
    var inQuote = false;
    var hasToken = false;
    void flush() {
      if (hasToken) tokens.add(buf.toString());
      buf.clear();
      hasToken = false;
    }

    for (final rune in input.runes) {
      final ch = String.fromCharCode(rune);
      if (ch == '"') {
        inQuote = !inQuote;
        hasToken = true;
      } else if (!inQuote && ch.trim().isEmpty) {
        flush();
      } else {
        buf.write(ch);
        hasToken = true;
      }
    }
    flush();
    return tokens;
  }
}
