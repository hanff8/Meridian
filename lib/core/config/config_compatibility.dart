import 'config_document.dart';

/// 与 core/go.mod 同步。版本相关的变换只在显式升级时运行。
/// 依据 sing-box v1.14.6 docs/migration.md 和 docs/deprecated.md。
class ConfigCompatibility {
  static const bundledVersion = '1.14.6';

  static String normalize(String version) =>
      version.trim().replaceFirst(RegExp(r'^v(?=\d)'), '');

  static bool supports(String version) =>
      RegExp(r'^1\.14\.\d+(?:\+[^ ]+)?$').hasMatch(normalize(version));

  static MigrationPlan preview(String source, {required String target}) {
    final original = ConfigDocument.parse(source);
    final next = ConfigDocument.parse(source).root;
    final changes = <String>[];
    final conflicts = <String>[];
    final notes = <String>[];
    if (!supports(target)) {
      conflicts.add('尚未适配该内核版本的自动迁移，请使用原文校验。');
    } else {
      _Migration114(changes, conflicts, notes).apply(next);
    }
    return MigrationPlan._(
      original,
      normalize(target),
      changes.isEmpty
          ? original
          : ConfigDocument.parse(ConfigDocument.encoder.convert(next)),
      List.unmodifiable(changes),
      List.unmodifiable(conflicts),
      List.unmodifiable(notes),
    );
  }
}

class MigrationPlan {
  const MigrationPlan._(
    this.original,
    this.target,
    this.candidate,
    this.changes,
    this.conflicts,
    this.notes,
  );
  final ConfigDocument original;
  final String target;
  final ConfigDocument candidate;
  final List<String> changes;
  final List<String> conflicts;
  final List<String> notes;
  bool get applicable => changes.isNotEmpty && conflicts.isEmpty;
}

class _Migration114 {
  _Migration114(this.changes, this.conflicts, this.notes);
  final List<String> changes;
  final List<String> conflicts;
  final List<String> notes;

  Iterable<Map> _objects(dynamic value) =>
      value is List ? value.whereType<Map>() : const <Map>[];

  void apply(Map<String, dynamic> root) {
    for (final (i, inbound) in _objects(root['inbounds']).indexed) {
      final path = 'inbounds[$i]';
      if (inbound['type'] == 'tun') {
        for (final key in [
          'address',
          'route_address',
          'route_exclude_address',
        ]) {
          final legacy = [
            'inet4_$key',
            'inet6_$key',
          ].where(inbound.containsKey).toList();
          if (legacy.isEmpty) continue;
          final values = [
            for (final old in legacy)
              if (inbound[old] is List)
                ...inbound[old] as List
              else
                inbound[old],
          ];
          if (inbound.containsKey(key) || values.any((v) => v is! String)) {
            conflicts.add('$path.$key 与旧地址字段冲突或格式无效，请手动合并');
            continue;
          }
          inbound[key] = values;
          for (final old in legacy) {
            inbound.remove(old);
          }
          changes.add('$path  ${legacy.join(' + ')} → $key');
        }
      }
      for (final key in [
        'sniff',
        'sniff_override_destination',
        'sniff_timeout',
        'domain_strategy',
        'udp_disable_domain_unmapping',
      ]) {
        if (inbound.containsKey(key)) {
          conflicts.add('$path.$key 需要根据入站范围手动迁移为路由动作');
        }
      }
    }
    final dns = root['dns'];
    if (dns is Map) {
      for (final (i, server) in _objects(dns['servers']).indexed) {
        if (server.containsKey('address')) {
          _dnsServer(server, 'dns.servers[$i]');
        }
      }
      if (dns.containsKey('independent_cache')) {
        dns.remove('independent_cache');
        changes.add('移除已弃用的 dns.independent_cache');
      }
      for (final (i, rule) in _objects(dns['rules']).indexed) {
        if (rule.containsKey('outbound')) {
          conflicts.add('dns.rules[$i].outbound 需按实际出站指定 domain_resolver');
        }
        if (rule['match_response'] != true &&
            (rule.containsKey('ip_cidr') ||
                rule.containsKey('ip_is_private'))) {
          conflicts.add('dns.rules[$i] 的地址过滤需要手动确认响应匹配顺序');
        }
      }
      if (dns.containsKey('fakeip')) {
        conflicts.add('dns.fakeip 需手动配置为独立的 fakeip 服务器与规则');
      }
    }
    final experimental = root['experimental'];
    final cache = experimental is Map ? experimental['cache_file'] : null;
    if (cache is Map && cache.containsKey('store_rdrc')) {
      if (cache.containsKey('store_dns')) {
        conflicts.add('experimental.cache_file 同时指定 store_rdrc 和 store_dns');
      } else {
        cache['store_dns'] = cache.remove('store_rdrc');
        changes.add('experimental.cache_file.store_rdrc → store_dns');
        if (cache['store_dns'] == true) {
          notes.add('store_dns 会持久化完整 DNS 缓存，范围比旧设置更大。');
        }
      }
    }
    _specialOutbounds(root);
  }

  void _dnsServer(Map server, String path) {
    final address = server['address'];
    if (address is! String ||
        address.isEmpty ||
        [
          'type',
          'server',
          'server_port',
          'path',
          'domain_resolver',
          'strategy',
          'address_strategy',
          'client_subnet',
          'address_fallback_delay',
        ].any(server.containsKey)) {
      conflicts.add('$path 含混合格式或旧解析策略，请手动转换');
      return;
    }
    if (address == 'local' && !server.containsKey('address_resolver')) {
      server['type'] = 'local';
    } else {
      final plain = !address.contains('://');
      final uri = Uri.tryParse(plain ? 'udp://$address' : address);
      if (uri == null ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment ||
          !const {
            'udp',
            'tcp',
            'tls',
            'https',
            'quic',
            'h3',
          }.contains(uri.scheme) ||
          (plain &&
              !RegExp(
                r'^[\d.]+(:\d+)?$|^\[[\da-fA-F:]+\](:\d+)?$',
              ).hasMatch(address)) ||
          (uri.path.isNotEmpty &&
              !const {'https', 'h3'}.contains(uri.scheme))) {
        conflicts.add('$path.address 不是可安全转换的 DNS 地址，请手动指定 type 和 server');
        return;
      }
      server['type'] = uri.scheme;
      server['server'] = uri.host;
      if (uri.hasPort) server['server_port'] = uri.port;
      if (uri.path.isNotEmpty) server['path'] = uri.path;
      if (server.containsKey('address_resolver')) {
        server['domain_resolver'] = server.remove('address_resolver');
      }
      if (!server.containsKey('detour')) {
        notes.add('$path 未指定 detour，请确认新 DNS 服务器的出站路径。');
      }
    }
    server.remove('address');
    changes.add('$path.address → ${server['type']} 类型服务器');
  }

  void _specialOutbounds(Map<String, dynamic> root) {
    final outbounds = root['outbounds'];
    if (outbounds is! List) return;
    final route = root['route'];
    final rules = _objects(route is Map ? route['rules'] : null).toList();
    final implicitDefault =
        (route is! Map || (route['final'] ?? '') == '') && outbounds.isNotEmpty
        ? outbounds.first
        : null;
    for (final outbound in outbounds.whereType<Map>().toList()) {
      final type = outbound['type'];
      if (type == 'wireguard') conflicts.add('WireGuard 出站需要手动转换为 endpoint');
      if (type != 'block' && type != 'dns') continue;
      final tag = outbound['tag'];
      final uses = rules.where((r) => r['outbound'] == tag).toList();
      if (tag is! String ||
          identical(outbound, implicitDefault) ||
          tag.isEmpty ||
          uses.isEmpty ||
          outbound.keys.any((key) => key != 'tag' && key != 'type') ||
          uses.any((r) => r.containsKey('action') && r['action'] != 'route') ||
          outbounds.whereType<Map>().where((o) => o['tag'] == tag).length !=
              1) {
        conflicts.add('旧 $type 出站存在额外设置或用途不明确，请手动迁移');
        continue;
      }
      // 其他用途（例如组成员、兜底出站）不能直接改成动作。
      if ((route is Map && route['final'] == tag) ||
          outbounds.whereType<Map>().any(
            (o) =>
                o['detour'] == tag ||
                (o['outbounds'] is List &&
                    (o['outbounds'] as List).contains(tag)),
          )) {
        conflicts.add('旧 $type 出站仍有引用，请先手动调整');
        continue;
      }
      final action = type == 'block' ? 'reject' : 'hijack-dns';
      for (final rule in uses) {
        rule.remove('outbound');
        rule['action'] = action;
      }
      outbounds.remove(outbound);
      changes.add('移除 $type 出站，原位转换 ${uses.length} 条规则为 $action');
      if (type == 'dns') notes.add('请确认 DNS 匹配规则之前已有需要的 sniff 动作。');
    }
  }
}
