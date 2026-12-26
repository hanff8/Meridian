import 'telemetry_snapshot.dart';

/// 单条 DNS 解析 / DNS 连接记录的状态。
///
/// sing-box v1.14 的 DNS 日志没有统一的结构化事件，只有一行行文本；这里把
/// 「一次解析」会产生的多行日志（match → exchanged → lookup succeed）归并成
/// 一个状态，界面只按最终状态展示。
enum DnsRecordStatus {
  /// 成功拿到应答（`exchanged` / `lookup succeed`）。
  resolved('成功'),

  /// 命中缓存（`cached` / `optimistic` / `refreshed`）。
  cached('缓存'),

  /// 被规则拒绝（`rejected` / `lookup rejected`）。
  rejected('拒绝'),

  /// 解析失败（`exchange failed` / `lookup failed`）。
  failed('失败'),

  /// Clash API `/connections` 里仍处于活动状态的 DNS 连接。
  active('连接中'),

  /// 已开始解析但还没拿到结果。
  querying('解析中');

  const DnsRecordStatus(this.label);

  final String label;
}

/// 运行期间产生的一条 DNS 解析 / DNS 连接。
///
/// 数据来源有两类：
/// 1. 内核日志（`dns:` / `router:` 行），由 [DnsLogParser] 解析；
/// 2. Clash API `/connections` 中目标端口为 53/853、命中 hijack-dns 或链路含
///    `dns-out` 的活动连接，由 `TelemetryNotifier.syncDnsConnections` 合并。
///
/// 同一上下文 id 的多行日志会经 `TelemetryNotifier.recordDnsEvent` 合并成
/// 一条记录，所以字段允许在解析过程中被逐行补全。
class DnsConnectionRecord {
  const DnsConnectionRecord({
    required this.id,
    required this.timestamp,
    required this.domain,
    required this.queryType,
    required this.status,
    this.answers = const [],
    this.server = '',
    this.rule = '',
    this.source = '',
    this.latencyMs,
    this.network = 'DNS',
    this.rawDetail = '',
  });

  /// 记录唯一键：日志记录用 sing-box 上下文 id，连接记录用连接 id。
  final String id;

  /// 该记录最近一次被更新的时刻。
  final DateTime timestamp;

  /// 查询域名 / 目标主机；连接记录里是 `host:port`。
  final String domain;

  /// 记录类型或传输方式：A / AAAA / HTTPS / CNAME / UDP / TCP。
  final String queryType;

  final DnsRecordStatus status;

  /// 解析结果：IP、CNAME 或失败时的错误文本。
  final List<String> answers;

  /// DNS 服务器 tag / 出站链路（如 `dns-remote`、`hijack-dns`）。
  final String server;

  /// 命中的 DNS / 路由规则描述。
  final String rule;

  /// 入站 / 客户端 / 进程名（可得时）。
  final String source;

  /// 从日志上下文前缀 `[id 12ms]` 解析出的耗时；未知时为 null。
  final int? latencyMs;

  /// `DNS`（日志解析）或 `UDP` / `TCP`（连接）。
  final String network;

  /// 原始日志行或连接摘要，供详情弹窗查看与复制。
  final String rawDetail;

  bool get isFailure =>
      status == DnsRecordStatus.failed || status == DnsRecordStatus.rejected;

  bool get isActive =>
      status == DnsRecordStatus.active || status == DnsRecordStatus.querying;

  bool get isClosed => !isActive;

  DnsConnectionRecord copyWith({
    String? id,
    DateTime? timestamp,
    String? domain,
    String? queryType,
    DnsRecordStatus? status,
    List<String>? answers,
    String? server,
    String? rule,
    String? source,
    int? latencyMs,
    String? network,
    String? rawDetail,
  }) {
    return DnsConnectionRecord(
      id: id ?? this.id,
      timestamp: timestamp ?? this.timestamp,
      domain: domain ?? this.domain,
      queryType: queryType ?? this.queryType,
      status: status ?? this.status,
      answers: answers ?? this.answers,
      server: server ?? this.server,
      rule: rule ?? this.rule,
      source: source ?? this.source,
      latencyMs: latencyMs ?? this.latencyMs,
      network: network ?? this.network,
      rawDetail: rawDetail ?? this.rawDetail,
    );
  }

  /// 把同一上下文的后续日志合并进当前记录。
  ///
  /// 规则：
  /// - 文本字段只被非空值覆盖（先到的 match 行可能没有域名，后到的 exchanged
  ///   行补全域名与类型）；
  /// - 解析结果取并集，避免 A / AAAA 两条记录互相覆盖；
  /// - 耗时取最大值：上下文前缀的耗时会随解析推进而增长；
  /// - 已经落定的状态（成功 / 缓存 / 拒绝 / 失败）不会被后到的「解析中」
  ///   覆盖，但新的失败/成功状态可以改写旧状态（重试场景）。
  DnsConnectionRecord mergeUpdate(DnsConnectionRecord update) {
    final mergedAnswers = <String>[...answers];
    for (final answer in update.answers) {
      if (answer.isEmpty) continue;
      if (!mergedAnswers.contains(answer)) mergedAnswers.add(answer);
    }

    final keepSettled = status != DnsRecordStatus.querying &&
        status != DnsRecordStatus.active &&
        (update.status == DnsRecordStatus.querying ||
            update.status == DnsRecordStatus.active);

    final nextLatency = switch ((latencyMs, update.latencyMs)) {
      (null, final int next) => next,
      (final int current, null) => current,
      (final int current, final int next) => next > current ? next : current,
      _ => null,
    };

    final nextRaw = update.rawDetail.isEmpty
        ? rawDetail
        : rawDetail.isEmpty
        ? update.rawDetail
        : rawDetail.endsWith(update.rawDetail)
        ? rawDetail
        : '$rawDetail\n${update.rawDetail}';
    // 原始日志只保留最近 4000 字符，避免长连接反复刷新撑大内存。
    final clippedRaw = nextRaw.length > 4000
        ? nextRaw.substring(nextRaw.length - 4000)
        : nextRaw;

    return DnsConnectionRecord(
      id: id,
      timestamp: update.timestamp.isAfter(timestamp)
          ? update.timestamp
          : timestamp,
      domain: update.domain.isNotEmpty ? update.domain : domain,
      queryType: update.queryType.isNotEmpty ? update.queryType : queryType,
      status: keepSettled ? status : update.status,
      answers: mergedAnswers,
      server: update.server.isNotEmpty ? update.server : server,
      rule: update.rule.isNotEmpty ? update.rule : rule,
      source: update.source.isNotEmpty ? update.source : source,
      latencyMs: nextLatency,
      network: update.network.isNotEmpty ? update.network : network,
      rawDetail: clippedRaw,
    );
  }

  /// 从 Clash API `/connections` 的活动连接构造 DNS 记录。
  factory DnsConnectionRecord.fromActiveConnection(ActiveConnection conn) {
    return DnsConnectionRecord(
      id: conn.id,
      timestamp: conn.startTime,
      domain: conn.destination,
      queryType: conn.network,
      status: DnsRecordStatus.active,
      server: conn.chains.isEmpty ? '' : conn.chains.join(' › '),
      rule: conn.rule,
      source: conn.processName,
      network: conn.network,
      rawDetail:
          '${conn.network} ${conn.destination} · ${conn.rule}'
          '${conn.chains.isEmpty ? '' : ' · ${conn.chains.join(' › ')}'}',
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DnsConnectionRecord &&
        other.id == id &&
        other.timestamp == timestamp &&
        other.domain == domain &&
        other.queryType == queryType &&
        other.status == status &&
        _sameAnswers(other.answers) &&
        other.server == server &&
        other.rule == rule &&
        other.source == source &&
        other.latencyMs == latencyMs &&
        other.network == network &&
        other.rawDetail == rawDetail;
  }

  bool _sameAnswers(List<String> other) {
    if (other.length != answers.length) return false;
    for (var i = 0; i < answers.length; i++) {
      if (answers[i] != other[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    id,
    timestamp,
    domain,
    queryType,
    status,
    Object.hashAll(answers),
    server,
    rule,
    source,
    latencyMs,
    network,
    rawDetail,
  );
}

/// 判断一条 Clash API 活动连接是否是 DNS 连接。
///
/// sing-box 的 Clash API 会把 outbound 类型为 `dns` 的连接从 `/connections`
/// 里过滤掉（见 experimental/clashapi/connections.go），所以这里主要兜住
/// 「直连远端 53/853 端口」「规则命中 hijack-dns」「链路含 dns-out」三类。
bool looksLikeDnsConnection(ActiveConnection conn) {
  final destination = conn.destination.toLowerCase();
  if (destination.endsWith(':53') || destination.endsWith(':853')) return true;

  final rule = conn.rule.toLowerCase();
  if (rule.contains('hijack-dns') || rule.contains('dns-out')) return true;

  for (final chain in conn.chains) {
    final tag = chain.toLowerCase();
    if (tag == 'dns' || tag == 'dns-out' || tag.startsWith('dns-')) return true;
  }

  return conn.type.toLowerCase() == 'dns';
}

/// sing-box v1.14 DNS 日志解析器。
///
/// 真实日志来自 `log/observable.go` 的 `FormatSimple`：
/// `[<contextId> <elapsed>] <tag>: <message>`。桌面 FFI 的平台日志还会在前面
/// 加 `INFO[0000] ` 这类前缀，这里一并剥掉。
///
/// v1.14 的日志级别很关键：逐条记录（`exchanged A example.com. 120 IN A
/// 1.2.3.4`）、`lookup succeed for ...`、`rejected` 是 **info**；只有
/// `exchanged <domain> <RCODE> <ttl>` 汇总行和 `match[...]` 是 **debug**。
/// 因此本解析器在 info 级别也能拿到域名、类型与解析结果，无需把
/// Clash API 的 `/logs` 流改成 debug（那会让日志页越过 settings.logLevel）。
class DnsLogParser {
  DnsLogParser._();

  static const Set<String> recordTypes = <String>{
    'A',
    'AAAA',
    'CNAME',
    'MX',
    'TXT',
    'NS',
    'SOA',
    'SRV',
    'PTR',
    'CAA',
    'HTTPS',
    'SVCB',
    'NAPTR',
    'DS',
    'DNSKEY',
    'RRSIG',
    'TLSA',
  };

  static const Set<String> rcodeNames = <String>{
    'NOERROR',
    'FORMERR',
    'SERVFAIL',
    'NXDOMAIN',
    'NOTIMP',
    'REFUSED',
  };

  static final RegExp _levelPrefix = RegExp(
    r'^\s*(?:TRACE|DEBUG|INFO|WARN|ERROR|FATAL|PANIC)\[\d+\]\s+',
  );
  static final RegExp _timestampLevelPrefix = RegExp(
    r'^\s*\d{4}[-/]\d{2}[-/]\d{2}[ T][\d:.,]+\s+'
    r'(?:TRACE|DEBUG|INFO|WARN|ERROR|FATAL|PANIC)\s+',
  );
  static final RegExp _contextPrefix = RegExp(
    r'^\[([^\]\s]+)\s+([0-9][^\]\s]*)\]\s*',
  );
  static final RegExp _tagPrefix = RegExp(
    r'^([A-Za-z][\w./\-]*)(?:\[[^\]]*\])?\s*:\s*',
  );
  static final RegExp _spaces = RegExp(r'\s+');
  static final RegExp _matchLine = RegExp(r'^match\[(\d+)\]\s*(.*?)\s*=>\s*(.+)$');
  static final RegExp _recordBody = RegExp(
    r'^(\S+)\s+(\d+)\s+IN\s+(\S+)\s+(.*)$',
  );
  static final RegExp _routeAction = RegExp(r'^route\(([^)]*)\)');
  static final RegExp _ruleDomain = RegExp(
    r'(?:^|\s)(?:domain|domain_suffix)=([^\s,]+)',
  );
  static final RegExp _lookupSucceed = RegExp(
    r'^lookup succeed for\s+(.+?):\s*(.*)$',
  );
  static final RegExp _lookupFailed = RegExp(
    r'^lookup failed for\s+(.+?):\s*(.*)$',
  );
  static final RegExp _lookupRejected = RegExp(r'^lookup rejected for\s+(.+)$');
  static final RegExp _exchangeFailed = RegExp(
    r'^exchange failed for\s+(.+?)(?::\s*(.*))?$',
  );
  static final RegExp _lookupDomain = RegExp(r'^lookup domain\s+(.+)$');
  static final RegExp _lookup = RegExp(r'^lookup\s+(.+)$');
  static final RegExp _responseLine = RegExp(
    r'^(exchanged|cached|optimistic|refreshed|rejected)\s+(.+)$',
  );
  static final RegExp _questionType = RegExp(r'\bIN\s+(\S+)$');
  static final RegExp _minuteDuration = RegExp(r'^(\d+)m(\d+)s$');
  static final RegExp _shortDuration = RegExp(
    r'^(\d+(?:\.\d+)?)\s*(ms|µs|us|s)$',
  );

  /// 解析一行内核日志；不是 DNS 相关行时返回 null。
  ///
  /// [now] 仅用于测试注入固定时间。
  static DnsConnectionRecord? parse(String raw, {DateTime? now}) {
    var text = raw.trim();
    if (text.isEmpty) return null;

    text = text.replaceFirst(_levelPrefix, '');
    text = text.replaceFirst(_timestampLevelPrefix, '');

    String? contextId;
    int? latencyMs;
    final context = _contextPrefix.firstMatch(text);
    if (context != null) {
      contextId = context.group(1);
      latencyMs = _parseDurationToken(context.group(2)!);
      text = text.substring(context.end);
    }

    String? tag;
    final tagMatch = _tagPrefix.firstMatch(text);
    if (tagMatch != null) {
      tag = tagMatch.group(1)!.toLowerCase();
      text = text.substring(tagMatch.end);
    }

    final stamp = now ?? DateTime.now();

    if (tag == 'dns') {
      return _parseDnsBody(
        text,
        contextId: contextId,
        latencyMs: latencyMs,
        raw: raw.trim(),
        now: stamp,
      );
    }

    // 路由层命中 hijack-dns：连接被转交给 DNS 模块处理。它和后续的
    // `dns:` 行共享同一个上下文 id，会合并成同一条记录。
    if (tag == 'router' || tag == 'route') {
      final match = _matchLine.firstMatch(text.trim());
      if (match == null) return null;
      final action = (match.group(3) ?? '').trim();
      if (!action.contains('hijack-dns')) return null;
      final rule = (match.group(2) ?? '').trim();
      return DnsConnectionRecord(
        id: contextId ?? '',
        timestamp: stamp,
        domain: _domainFromRule(rule),
        queryType: '',
        status: DnsRecordStatus.querying,
        server: 'hijack-dns',
        rule: rule,
        network: 'DNS',
        rawDetail: raw.trim(),
        latencyMs: latencyMs,
      );
    }

    return null;
  }

  static DnsConnectionRecord? _parseDnsBody(
    String body, {
    required String? contextId,
    required int? latencyMs,
    required String raw,
    required DateTime now,
  }) {
    final text = body.trim();
    if (text.isEmpty) return null;

    final match = _matchLine.firstMatch(text);
    if (match != null) {
      final rule = (match.group(2) ?? '').trim();
      final action = (match.group(3) ?? '').trim();
      return _record(
        contextId: contextId,
        latencyMs: latencyMs,
        raw: raw,
        now: now,
        domain: _domainFromRule(rule),
        status: action.startsWith('reject')
            ? DnsRecordStatus.rejected
            : DnsRecordStatus.querying,
        server: _serverFromAction(action),
        rule: rule,
      );
    }

    var m = _lookupSucceed.firstMatch(text);
    if (m != null) {
      final answers = m
          .group(2)!
          .split(_spaces)
          .where((item) => item.isNotEmpty)
          .map(_stripTrailingDot)
          .toList();
      return _record(
        contextId: contextId,
        latencyMs: latencyMs,
        raw: raw,
        now: now,
        domain: _stripTrailingDot(m.group(1)!.trim()),
        status: DnsRecordStatus.resolved,
        answers: answers,
      );
    }

    m = _lookupFailed.firstMatch(text);
    if (m != null) {
      final error = m.group(2)!.trim();
      return _record(
        contextId: contextId,
        latencyMs: latencyMs,
        raw: raw,
        now: now,
        domain: _stripTrailingDot(m.group(1)!.trim()),
        status: DnsRecordStatus.failed,
        answers: error.isEmpty ? const <String>[] : <String>[error],
      );
    }

    m = _lookupRejected.firstMatch(text);
    if (m != null) {
      return _record(
        contextId: contextId,
        latencyMs: latencyMs,
        raw: raw,
        now: now,
        domain: _stripTrailingDot(m.group(1)!.trim()),
        status: DnsRecordStatus.rejected,
      );
    }

    m = _exchangeFailed.firstMatch(text);
    if (m != null) {
      final question = m.group(1)!.trim();
      final error = (m.group(2) ?? '').trim();
      return _record(
        contextId: contextId,
        latencyMs: latencyMs,
        raw: raw,
        now: now,
        domain: _domainFromQuestion(question),
        queryType: _typeFromQuestion(question),
        status: DnsRecordStatus.failed,
        answers: error.isEmpty ? const <String>[] : <String>[error],
      );
    }

    m = _lookupDomain.firstMatch(text);
    if (m != null) {
      return _record(
        contextId: contextId,
        latencyMs: latencyMs,
        raw: raw,
        now: now,
        domain: _stripTrailingDot(m.group(1)!.trim()),
        status: DnsRecordStatus.querying,
      );
    }

    m = _lookup.firstMatch(text);
    if (m != null) {
      return _record(
        contextId: contextId,
        latencyMs: latencyMs,
        raw: raw,
        now: now,
        domain: _stripTrailingDot(m.group(1)!.trim()),
        status: DnsRecordStatus.querying,
      );
    }

    m = _responseLine.firstMatch(text);
    if (m != null) {
      return _parseResponseLine(
        verb: m.group(1)!.toLowerCase(),
        rest: m.group(2)!.trim(),
        contextId: contextId,
        latencyMs: latencyMs,
        raw: raw,
        now: now,
      );
    }

    return null;
  }

  /// 解析 `exchanged|cached|optimistic|refreshed|rejected` 之后的内容。
  ///
  /// 兼容三种真实形态：
  /// - 逐条记录：`A example.com. 120 IN A 93.184.216.34`（info）
  /// - 汇总行：`example.com NOERROR 120`（debug）
  /// - 旧格式/测试行：`example.com A 1.2ms`
  static DnsConnectionRecord? _parseResponseLine({
    required String verb,
    required String rest,
    required String? contextId,
    required int? latencyMs,
    required String raw,
    required DateTime now,
  }) {
    final parts = rest.split(_spaces).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return null;

    DnsRecordStatus statusForVerb() {
      if (verb == 'rejected') return DnsRecordStatus.rejected;
      if (verb == 'cached' ||
          verb == 'optimistic' ||
          verb == 'refreshed') {
        return DnsRecordStatus.cached;
      }
      return DnsRecordStatus.resolved;
    }

    // 逐条记录：首 token 是记录类型，后面跟着标准资源记录文本。
    final firstUpper = parts.first.toUpperCase();
    if (recordTypes.contains(firstUpper) &&
        (rest.contains(' IN ') || parts.length >= 3)) {
      final recordText = rest.substring(parts.first.length).trim();
      final record = _recordBody.firstMatch(recordText);
      final domain = record != null
          ? _stripTrailingDot(record.group(1)!)
          : _stripTrailingDot(parts.length > 1 ? parts[1] : '');
      final answer = record != null
          ? _stripTrailingDot(record.group(4)!.trim())
          : '';
      return _record(
        contextId: contextId,
        latencyMs: latencyMs,
        raw: raw,
        now: now,
        domain: domain,
        queryType: firstUpper,
        status: statusForVerb(),
        answers: answer.isEmpty ? const <String>[] : <String>[answer],
      );
    }

    // 汇总行：`example.com NOERROR 120`。
    if (parts.length >= 2 && rcodeNames.contains(parts[1].toUpperCase())) {
      final rcode = parts[1].toUpperCase();
      final ok = rcode == 'NOERROR';
      return _record(
        contextId: contextId,
        latencyMs: latencyMs,
        raw: raw,
        now: now,
        domain: _stripTrailingDot(parts.first),
        status: ok ? statusForVerb() : DnsRecordStatus.failed,
        answers: ok ? const <String>[] : <String>[rcode],
      );
    }

    // 旧格式：`example.com A 1.2ms`。
    if (parts.length >= 2 && recordTypes.contains(parts[1].toUpperCase())) {
      final type = parts[1].toUpperCase();
      final parsedLatency = parts.length >= 3
          ? _parseDurationToken(parts[2])
          : null;
      return _record(
        contextId: contextId,
        latencyMs: parsedLatency ?? latencyMs,
        raw: raw,
        now: now,
        domain: _stripTrailingDot(parts.first),
        queryType: type,
        status: statusForVerb(),
      );
    }

    return _record(
      contextId: contextId,
      latencyMs: latencyMs,
      raw: raw,
      now: now,
      domain: _stripTrailingDot(parts.first),
      status: statusForVerb(),
    );
  }

  static DnsConnectionRecord _record({
    required String? contextId,
    required int? latencyMs,
    required String raw,
    required DateTime now,
    required String domain,
    required DnsRecordStatus status,
    String queryType = '',
    List<String> answers = const <String>[],
    String server = '',
    String rule = '',
    String source = '',
    String network = 'DNS',
  }) {
    return DnsConnectionRecord(
      id: contextId ?? '',
      timestamp: now,
      domain: domain,
      queryType: queryType,
      status: status,
      answers: answers,
      server: server,
      rule: rule,
      source: source,
      latencyMs: latencyMs,
      network: network,
      rawDetail: raw,
    );
  }

  static String _serverFromAction(String action) {
    if (action == 'hijack-dns') return 'hijack-dns';
    final route = _routeAction.firstMatch(action);
    if (route == null) return '';
    final server = route.group(1)!.split(',').first.trim();
    return server;
  }

  static String _domainFromRule(String rule) {
    final match = _ruleDomain.firstMatch(rule);
    if (match == null) return '';
    return _stripTrailingDot(match.group(1)!.trim());
  }

  /// `example.com. IN A` → `example.com`
  static String _domainFromQuestion(String question) {
    final token = question.split(_spaces).first;
    return _stripTrailingDot(token);
  }

  /// `example.com. IN A` → `A`
  static String _typeFromQuestion(String question) {
    final match = _questionType.firstMatch(question);
    return match?.group(1)?.toUpperCase() ?? '';
  }

  static String _stripTrailingDot(String value) {
    if (value.length > 1 && value.endsWith('.')) {
      return value.substring(0, value.length - 1);
    }
    return value;
  }

  static int? _parseDurationToken(String token) {
    final trimmed = token.trim();
    // sing-box 的 writeDuration：<1s 用 ms，<1min 用 `1.25s`，更长用 `2m5s`。
    final minutes = _minuteDuration.firstMatch(trimmed);
    if (minutes != null) {
      return int.parse(minutes.group(1)!) * 60000 +
          int.parse(minutes.group(2)!) * 1000;
    }
    final match = _shortDuration.firstMatch(trimmed);
    if (match == null) return null;
    return _durationToMs(match.group(1)!, match.group(2)!);
  }

  static int _durationToMs(String value, String unit) {
    final amount = double.tryParse(value) ?? 0;
    final ms = switch (unit) {
      's' => amount * 1000,
      'µs' || 'us' => amount / 1000,
      _ => amount,
    };
    return ms.round();
  }
}
