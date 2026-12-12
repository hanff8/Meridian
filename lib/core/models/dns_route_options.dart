// 「路由与 DNS」页的扩展配置模型：自定义 DNS 服务器与路由规则集。
//
// 这两个模型是 AppSettings 与 sing-box v1.14 配置之间的持久化载体，
// 同时负责把自身翻译成合法的 `dns.servers[]` / `route.rule_set[]` 条目。
//
// 纯 Dart：不 import Flutter，也不依赖任何 UI 层。

import '../config/config_policy.dart'
    show isIpAddress, knownDnsTlsServerName, resolveDnsDetour;

/// sing-box v1.14 新式 DNS 服务器类型。
///
/// 旧版 `address` 写法（`"address": "https://..."`）在 1.12 起已被移除，
/// 1.14 只接受带 `type` 的 typed server。
enum CustomDnsServerType {
  udp('udp', 'UDP'),
  tcp('tcp', 'TCP'),
  https('https', 'HTTPS (DoH)'),
  tls('tls', 'TLS (DoT)'),
  quic('quic', 'QUIC (DoQ)'),
  h3('h3', 'HTTP/3 (DoH3)'),
  local('local', '本地'),
  hosts('hosts', 'Hosts'),
  fakeip('fakeip', 'FakeIP'),
  dhcp('dhcp', 'DHCP');

  const CustomDnsServerType(this.id, this.label);

  final String id;
  final String label;

  /// 需要 `server` 地址的联网类型。
  bool get isNetwork =>
      this == udp ||
      this == tcp ||
      this == https ||
      this == tls ||
      this == quic ||
      this == h3;

  /// 需要 TLS 配置的类型。
  bool get usesTls => this == https || this == tls || this == quic || this == h3;

  /// 支持 `path` 的类型（DoH / DoH3 的请求路径）。
  bool get usesPath => this == https || this == h3;

  static CustomDnsServerType fromId(String? id) {
    final normalized = id?.trim().toLowerCase();
    return CustomDnsServerType.values.firstWhere(
      (item) => item.id == normalized,
      orElse: () => CustomDnsServerType.udp,
    );
  }
}

/// 自定义 DNS 服务器（`dns.servers[]` 中的一条）。
class CustomDnsServer {
  const CustomDnsServer({
    required this.id,
    required this.tag,
    this.type = CustomDnsServerType.udp,
    this.server = '',
    this.serverPort,
    this.path = '',
    this.tlsServerName = '',
    this.detour = '',
    this.domainResolver = '',
    this.strategy = '',
    this.inet4Range = defaultInet4Range,
    this.inet6Range = defaultInet6Range,
    this.enabled = true,
  });

  /// FakeIP 默认地址池。sing-box 的内置默认值会随版本变化，这里显式写出，
  /// 保证生成结果稳定。
  static const String defaultInet4Range = '198.18.0.0/15';
  static const String defaultInet6Range = 'fc00::/18';

  final String id;

  /// 服务器 tag，必填且唯一。`dns.final` 与 DNS 规则靠它引用。
  final String tag;
  final CustomDnsServerType type;

  /// 主机 / IP。`dhcp` 类型下表示接口名（可留空）。
  final String server;
  final int? serverPort;

  /// DoH / DoH3 的请求路径，空则用 `/dns-query`。
  final String path;

  /// TLS SNI。留空时按主机名或已知公共 DNS 的证书域名推断。
  final String tlsServerName;

  /// 拨号出站 tag。空表示直连拨号。
  final String detour;

  /// 解析本服务器地址所用的 DNS 服务器 tag。
  final String domainResolver;

  /// 历史遗留的解析策略字段。
  ///
  /// **不会写进配置**：sing-box 1.14 的新式 typed DNS server 没有 `strategy`
  /// 字段，`domain_strategy` 也已标记为 1.14 移除，写进去会被真实内核拒绝。
  /// 保留字段只是为了能解析旧 settings.json，不丢失用户数据。
  final String strategy;

  /// `type == fakeip` 时使用的地址池。
  final String inet4Range;
  final String inet6Range;
  final bool enabled;

  /// 能否安全地生成配置：有 tag，且联网类型填了地址。
  ///
  /// 不满足时调用方应跳过，否则内核会以「server is required」拒绝整份配置。
  bool get isUsable {
    final trimmedTag = tag.trim();
    if (trimmedTag.isEmpty) return false;
    if (type.isNetwork) return server.trim().isNotEmpty;
    return true;
  }

  CustomDnsServer copyWith({
    String? id,
    String? tag,
    CustomDnsServerType? type,
    String? server,
    Object? serverPort = _unset,
    String? path,
    String? tlsServerName,
    String? detour,
    String? domainResolver,
    String? strategy,
    String? inet4Range,
    String? inet6Range,
    bool? enabled,
  }) {
    return CustomDnsServer(
      id: id ?? this.id,
      tag: tag ?? this.tag,
      type: type ?? this.type,
      server: server ?? this.server,
      serverPort: identical(serverPort, _unset)
          ? this.serverPort
          : serverPort as int?,
      path: path ?? this.path,
      tlsServerName: tlsServerName ?? this.tlsServerName,
      detour: detour ?? this.detour,
      domainResolver: domainResolver ?? this.domainResolver,
      strategy: strategy ?? this.strategy,
      inet4Range: inet4Range ?? this.inet4Range,
      inet6Range: inet6Range ?? this.inet6Range,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'tag': tag,
        'type': type.id,
        'server': server,
        'serverPort': serverPort,
        'path': path,
        'tlsServerName': tlsServerName,
        'detour': detour,
        'domainResolver': domainResolver,
        'strategy': strategy,
        'inet4Range': inet4Range,
        'inet6Range': inet6Range,
        'enabled': enabled,
      };

  factory CustomDnsServer.fromJson(Map<String, dynamic> json) {
    return CustomDnsServer(
      id: (json['id'] as String?) ?? 'dns-server',
      tag: (json['tag'] as String?) ?? '',
      type: CustomDnsServerType.fromId(json['type'] as String?),
      server: (json['server'] as String?) ?? '',
      serverPort: (json['serverPort'] as num?)?.toInt(),
      path: (json['path'] as String?) ?? '',
      tlsServerName: (json['tlsServerName'] as String?) ?? '',
      detour: (json['detour'] as String?) ?? '',
      domainResolver: (json['domainResolver'] as String?) ?? '',
      strategy: (json['strategy'] as String?) ?? '',
      inet4Range: (json['inet4Range'] as String?) ?? defaultInet4Range,
      inet6Range: (json['inet6Range'] as String?) ?? defaultInet6Range,
      enabled: (json['enabled'] as bool?) ?? true,
    );
  }
}

/// 把 [server] 翻译成 sing-box v1.14 的 `dns.servers[]` 条目。
///
/// [outbounds] 用于判断 `detour` 是否指向一个「空 direct 出站」——那种
/// detour 会被内核以 `detour to an empty direct outbound makes no sense`
/// 拒绝，必须省略；提供了出站列表时，指向不存在 tag 的 detour 也一并省略。
/// [serverTags] 是本次配置里真实存在的 DNS server tag，不在其中的
/// `domain_resolver` 一律省略，避免悬空引用。
Map<String, dynamic> buildCustomDnsServerEntry(
  CustomDnsServer server, {
  Iterable<Map> outbounds = const <Map>[],
  Set<String> serverTags = const <String>{},
}) {
  final tag = server.tag.trim();
  final type = server.type;
  final entry = <String, dynamic>{
    'type': type.id,
    'tag': tag,
  };
  final host = server.server.trim();
  final resolver = server.domainResolver.trim();
  final hasResolver = resolver.isNotEmpty && serverTags.contains(resolver);
  // detour 只在出站真实存在时输出：DNS server 的 detour 在拨号器启动时
  // 才解析，悬空 tag 会让内核 start 失败，而 check config 抓不到。
  // 调用方没有提供出站信息时退回 [resolveDnsDetour] 的宽松行为。
  final wantedDetour = server.detour.trim();
  final knownOutbounds = <String>{
    for (final outbound in outbounds)
      if (outbound['tag'] is String) outbound['tag'] as String,
  };
  final detour = wantedDetour.isEmpty
      ? null
      : (knownOutbounds.isEmpty || knownOutbounds.contains(wantedDetour)
          ? resolveDnsDetour(wantedDetour, outbounds)
          : null);

  void applyDialFields() {
    if (detour != null && detour.isNotEmpty) entry['detour'] = detour;
    if (hasResolver) entry['domain_resolver'] = resolver;
  }

  void applyPort() {
    final port = server.serverPort;
    if (port != null && port > 0) entry['server_port'] = port;
  }

  switch (type) {
    case CustomDnsServerType.udp:
    case CustomDnsServerType.tcp:
      entry['server'] = host;
      applyPort();
      applyDialFields();
    case CustomDnsServerType.https:
    case CustomDnsServerType.tls:
    case CustomDnsServerType.quic:
    case CustomDnsServerType.h3:
      entry['server'] = host;
      applyPort();
      if (type.usesPath) {
        final rawPath = server.path.trim();
        entry['path'] = rawPath.isEmpty
            ? '/dns-query'
            : (rawPath.startsWith('/') ? rawPath : '/$rawPath');
      }
      final tls = <String, dynamic>{'enabled': true};
      final sni = server.tlsServerName.trim();
      if (sni.isNotEmpty) {
        tls['server_name'] = sni;
      } else if (host.isNotEmpty) {
        // 域名直接用主机名；已知公共 DNS 的裸 IP 反查证书域名；其余裸 IP
        // 不写 server_name，交给内核按 IP 校验证书（乱猜 SNI 会让 DoH 全挂）。
        final known = isIpAddress(host) ? knownDnsTlsServerName(host) : host;
        if (known != null && known.isNotEmpty) tls['server_name'] = known;
      }
      entry['tls'] = tls;
      applyDialFields();
    case CustomDnsServerType.local:
      // 本地解析器没有任何额外字段。
      break;
    case CustomDnsServerType.hosts:
      final rawPath = server.path.trim();
      if (rawPath.isNotEmpty) entry['path'] = rawPath;
      applyDialFields();
    case CustomDnsServerType.fakeip:
      final inet4 = server.inet4Range.trim();
      final inet6 = server.inet6Range.trim();
      entry['inet4_range'] =
          inet4.isEmpty ? CustomDnsServer.defaultInet4Range : inet4;
      entry['inet6_range'] =
          inet6.isEmpty ? CustomDnsServer.defaultInet6Range : inet6;
    case CustomDnsServerType.dhcp:
      // DHCP 服务器的 `interface` 可选；模型复用 server 字段存接口名。
      if (host.isNotEmpty) entry['interface'] = host;
      applyDialFields();
  }
  return entry;
}

/// 规则集类型。
enum RouteRuleSetType {
  remote('remote', '远程'),
  local('local', '本地');

  const RouteRuleSetType(this.id, this.label);
  final String id;
  final String label;

  static RouteRuleSetType fromId(String? id) {
    return RouteRuleSetType.values.firstWhere(
      (item) => item.id == id?.trim().toLowerCase(),
      orElse: () => RouteRuleSetType.remote,
    );
  }
}

/// 规则集格式。
enum RouteRuleSetFormat {
  binary('binary', '二进制 (.srs)'),
  source('source', '源码 (.json)');

  const RouteRuleSetFormat(this.id, this.label);
  final String id;
  final String label;

  static RouteRuleSetFormat fromId(String? id) {
    return RouteRuleSetFormat.values.firstWhere(
      (item) => item.id == id?.trim().toLowerCase(),
      orElse: () => RouteRuleSetFormat.binary,
    );
  }
}

/// 规则集来源（自定义下载源）。
///
/// 多个来源按 [AppSettings.ruleSetSources] 的顺序依次回退。模板支持
/// `{tag}`（规则集 tag）、`{kind}`（`geoip` / `geosite`）与 `{ext}`
/// （`srs` / `json`），由 `rule_set_catalog.dart` 的渲染函数展开。
class RuleSetSource {
  const RuleSetSource({
    required this.id,
    required this.name,
    required this.urlTemplate,
    this.enabled = true,
  });

  final String id;
  final String name;
  final String urlTemplate;
  final bool enabled;

  RuleSetSource copyWith({
    String? id,
    String? name,
    String? urlTemplate,
    bool? enabled,
  }) {
    return RuleSetSource(
      id: id ?? this.id,
      name: name ?? this.name,
      urlTemplate: urlTemplate ?? this.urlTemplate,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'urlTemplate': urlTemplate,
        'enabled': enabled,
      };

  factory RuleSetSource.fromJson(Map<String, dynamic> json) {
    return RuleSetSource(
      id: (json['id'] as String?) ?? 'source',
      name: (json['name'] as String?) ?? '',
      urlTemplate: (json['urlTemplate'] as String?) ?? '',
      enabled: (json['enabled'] as bool?) ?? true,
    );
  }
}

/// `route.rule_set[]` 中的一条规则集定义。
class RouteRuleSetEntry {
  const RouteRuleSetEntry({
    required this.id,
    required this.tag,
    this.type = RouteRuleSetType.remote,
    this.format = RouteRuleSetFormat.binary,
    this.url = '',
    this.path = '',
    this.downloadDetour = '',
    this.updateInterval = '',
    this.sourceId = '',
    this.enabled = true,
  });

  final String id;

  /// 规则集 tag，路由 / DNS 规则的 `rule_set` 靠它引用。
  final String tag;
  final RouteRuleSetType type;
  final RouteRuleSetFormat format;

  /// remote 类型的下载地址。
  final String url;

  /// local 类型的本地文件路径。
  final String path;

  /// remote 类型的下载出站 tag（sing-box 1.14 起已废弃，1.16 移除；
  /// 仍然写出，指向无效出站时会被省略）。
  final String downloadDetour;

  /// remote 类型的更新间隔，例如 `1d`。
  final String updateInterval;

  /// 关联的 [RuleSetSource.id]。
  ///
  /// 空字符串表示「跟随规则集中心模板」或使用自身 [url]；非空时优先用
  /// 该来源的模板渲染下载地址。旧版 settings.json 没有这个键，按空处理。
  final String sourceId;
  final bool enabled;

  RouteRuleSetEntry copyWith({
    String? id,
    String? tag,
    RouteRuleSetType? type,
    RouteRuleSetFormat? format,
    String? url,
    String? path,
    String? downloadDetour,
    String? updateInterval,
    String? sourceId,
    bool? enabled,
  }) {
    return RouteRuleSetEntry(
      id: id ?? this.id,
      tag: tag ?? this.tag,
      type: type ?? this.type,
      format: format ?? this.format,
      url: url ?? this.url,
      path: path ?? this.path,
      downloadDetour: downloadDetour ?? this.downloadDetour,
      updateInterval: updateInterval ?? this.updateInterval,
      sourceId: sourceId ?? this.sourceId,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'tag': tag,
        'type': type.id,
        'format': format.id,
        'url': url,
        'path': path,
        'downloadDetour': downloadDetour,
        'updateInterval': updateInterval,
        'sourceId': sourceId,
        'enabled': enabled,
      };

  factory RouteRuleSetEntry.fromJson(Map<String, dynamic> json) {
    return RouteRuleSetEntry(
      id: (json['id'] as String?) ?? 'rule-set',
      tag: (json['tag'] as String?) ?? '',
      type: RouteRuleSetType.fromId(json['type'] as String?),
      format: RouteRuleSetFormat.fromId(json['format'] as String?),
      url: (json['url'] as String?) ?? '',
      path: (json['path'] as String?) ?? '',
      downloadDetour: (json['downloadDetour'] as String?) ?? '',
      updateInterval: (json['updateInterval'] as String?) ?? '',
      sourceId: (json['sourceId'] as String?) ?? '',
      enabled: (json['enabled'] as bool?) ?? true,
    );
  }
}

/// 规则集的来源角色。
enum RuleSetOrigin {
  activeConfig('activeConfig', '配置文件自带'),
  userCustom('userCustom', '用户自定义'),
  preset('preset', '预设');

  const RuleSetOrigin(this.id, this.label);

  final String id;
  final String label;
}

/// 规则集本地缓存状态。
enum RuleSetDownloadState {
  notCached('notCached', '未下载'),
  downloading('downloading', '下载中'),
  cached('cached', '已缓存'),
  failed('failed', '下载失败'),
  localFile('localFile', '本地文件');

  const RuleSetDownloadState(this.id, this.label);

  final String id;
  final String label;
}

/// 一条规则集的缓存状态快照，供「规则集」页直接展示。
///
/// 纯展示模型：由 `RuleSetService.inspectRuleSets` 生成，不参与配置合成。
class RuleSetCacheStatus {
  const RuleSetCacheStatus({
    required this.tag,
    required this.origin,
    required this.type,
    required this.format,
    required this.state,
    this.sourceUrl = '',
    this.localPath = '',
    this.sizeBytes = 0,
    this.updatedAt,
    this.lastError = '',
    this.inActiveConfig = false,
  });

  final String tag;
  final RuleSetOrigin origin;
  final RouteRuleSetType type;
  final RouteRuleSetFormat format;
  final RuleSetDownloadState state;

  /// 本次尝试 / 当前配置使用的下载地址。
  final String sourceUrl;

  /// 本地缓存或本地文件的绝对路径；未缓存时为空。
  final String localPath;
  final int sizeBytes;
  final DateTime? updatedAt;
  final String lastError;

  /// 当前生效配置的 `route.rule_set` 是否包含该 tag。
  final bool inActiveConfig;

  RuleSetCacheStatus copyWith({
    String? tag,
    RuleSetOrigin? origin,
    RouteRuleSetType? type,
    RouteRuleSetFormat? format,
    RuleSetDownloadState? state,
    String? sourceUrl,
    String? localPath,
    int? sizeBytes,
    DateTime? updatedAt,
    String? lastError,
    bool? inActiveConfig,
  }) {
    return RuleSetCacheStatus(
      tag: tag ?? this.tag,
      origin: origin ?? this.origin,
      type: type ?? this.type,
      format: format ?? this.format,
      state: state ?? this.state,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      localPath: localPath ?? this.localPath,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      updatedAt: updatedAt ?? this.updatedAt,
      lastError: lastError ?? this.lastError,
      inActiveConfig: inActiveConfig ?? this.inActiveConfig,
    );
  }
}

/// 把 [entry] 翻译成 sing-box v1.14 的 `route.rule_set[]` 条目。
///
/// 必填字段缺失（remote 没有 url、local 没有 path）时返回 null，调用方跳过。
/// `download_detour` 指向不存在的出站或空 direct 出站时同样省略：内核在
/// 下载时才解析它，悬空引用会让整份配置启动失败。
Map<String, dynamic>? buildRouteRuleSetEntry(
  RouteRuleSetEntry entry, {
  Iterable<Map> outbounds = const <Map>[],
  Set<String> outboundTags = const <String>{},
  bool requireExistingTags = false,
}) {
  final tag = entry.tag.trim();
  if (tag.isEmpty) return null;
  final map = <String, dynamic>{
    'type': entry.type.id,
    'tag': tag,
    'format': entry.format.id,
  };

  switch (entry.type) {
    case RouteRuleSetType.remote:
      final url = entry.url.trim();
      if (url.isEmpty) return null;
      map['url'] = url;
      final interval = entry.updateInterval.trim();
      if (interval.isNotEmpty) map['update_interval'] = interval;
      final wanted = entry.downloadDetour.trim();
      if (wanted.isNotEmpty) {
        final resolved = _resolveDownloadDetour(
          wanted,
          outbounds: outbounds,
          outboundTags: outboundTags,
          requireExistingTags: requireExistingTags,
        );
        if (resolved != null) map['download_detour'] = resolved;
      }
    case RouteRuleSetType.local:
      final path = entry.path.trim();
      if (path.isEmpty) return null;
      map['path'] = path;
  }
  return map;
}

/// 下载出站的可用性判定。
///
/// 有完整 outbounds 时按出站定义判断（空 direct 与不存在的 tag 都丢弃）；
/// 只有 tag 集合时退化为存在性检查。
String? _resolveDownloadDetour(
  String wanted, {
  required Iterable<Map> outbounds,
  required Set<String> outboundTags,
  required bool requireExistingTags,
}) {
  if (outbounds.isNotEmpty) {
    final exists = outbounds.any((outbound) => outbound['tag'] == wanted);
    if (!exists) return null;
    return resolveDnsDetour(wanted, outbounds);
  }
  if (outboundTags.isNotEmpty && !outboundTags.contains(wanted)) {
    return requireExistingTags ? null : wanted;
  }
  return wanted;
}

/// copyWith 的哨兵：区分「未传」与「显式清空」。
const Object _unset = Object();
