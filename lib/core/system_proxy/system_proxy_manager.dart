import 'dart:io';

import 'system_proxy_snapshot.dart';

class SystemProxyState {
  const SystemProxyState({
    required this.enabled,
    this.host = '',
    this.port = 0,
    this.services = const [],
  });

  final bool enabled;
  final String host;
  final int port;
  final List<String> services;
}

class SystemProxyManager {
  static const List<String> _defaultBypass = <String>[
    '127.0.0.1',
    'localhost',
    '*.local',
    '10.0.0.0/8',
    '172.16.0.0/12',
    '192.168.0.0/16',
    '100.64.0.0/10',
  ];

  bool get isSupportedOnCurrentPlatform =>
      Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  /// 捕获当前系统代理设置，供退出或崩溃后原样恢复。
  ///
  /// 必须在下一次 [enable] 之前调用：一旦覆盖，原值就再也读不回来了。
  Future<SystemProxySnapshot> captureSnapshot({int? ownedPort}) async {
    if (Platform.isWindows) return _captureWindows(ownedPort);
    if (Platform.isMacOS) return _captureMacOS(ownedPort);
    if (Platform.isLinux) return _captureLinux(ownedPort);
    return SystemProxySnapshot(
      platform: 'unsupported',
      data: const {},
      capturedAt: DateTime.now(),
      ownedPort: ownedPort,
    );
  }

  /// 把系统代理恢复成 [snapshot] 记录的原样。
  ///
  /// 与 [disable] 的区别：[disable] 只关掉代理（把 enable 置 0 / mode 置
  /// none），用户原本的代理服务器与绕过列表会丢失；这里逐字段写回原值。
  /// 快照为空或平台不匹配时退回 [disable]。
  Future<void> restoreSnapshot(SystemProxySnapshot? snapshot) async {
    if (snapshot == null) {
      await disable();
      return;
    }
    switch (snapshot.platform) {
      case 'windows':
        await _restoreWindows(snapshot);
      case 'macos':
        await _restoreMacOS(snapshot);
      case 'linux':
        await _restoreLinux(snapshot);
      default:
        await disable();
    }
  }

  /// 系统当前状态是否仍然是我们接管时设的那个样子。
  ///
  /// 启动时用它决定要不要自动恢复：用户在 App 崩溃后自己改过系统代理
  /// （换了别的代理工具、手工关掉了代理），就不该再覆盖他的选择。
  Future<bool> matchesSnapshot(SystemProxySnapshot? snapshot) async {
    if (snapshot == null) return false;
    try {
      final current = await captureSnapshot();
      if (current.platform != snapshot.platform) return false;
      return _canonical(current.data) == _canonical(snapshot.data);
    } catch (_) {
      return false;
    }
  }

  static String _canonical(Map<String, dynamic> data) {
    final keys = data.keys.toList()..sort();
    return keys.map((k) => '$k=${data[k]}').join(';');
  }

  // ---------------------------------------------------------------------------
  // Windows 捕获 / 恢复
  // ---------------------------------------------------------------------------

  Future<SystemProxySnapshot> _captureWindows(int? ownedPort) async {
    final res = await Process.run('reg', [
      'query',
      _winRegKey,
    ]);
    final out = res.exitCode == 0 ? '${res.stdout}' : '';
    return SystemProxySnapshot(
      platform: 'windows',
      data: {
        'ProxyEnable': _regDword(out, 'ProxyEnable') ?? '0',
        'ProxyServer': _regString(out, 'ProxyServer') ?? '',
        'ProxyOverride': _regString(out, 'ProxyOverride') ?? '',
      },
      capturedAt: DateTime.now(),
      ownedPort: ownedPort,
    );
  }

  static String? _regDword(String out, String name) {
    final match = RegExp('$name\\s+REG_DWORD\\s+(\\S+)').firstMatch(out);
    return match?.group(1);
  }

  static String? _regString(String out, String name) {
    final match = RegExp('$name\\s+REG_SZ\\s+(.*)').firstMatch(out);
    return match?.group(1)?.trim();
  }

  Future<void> _restoreWindows(SystemProxySnapshot snapshot) async {
    final enable = '${snapshot.data['ProxyEnable'] ?? '0'}';
    // reg 的 REG_DWORD 接受 0x 前缀或十进制，原样写回即可。
    await Process.run('reg', [
      'add', _winRegKey, '/v', 'ProxyEnable', '/t', 'REG_DWORD', '/d', enable, '/f',
    ]);
    final server = '${snapshot.data['ProxyServer'] ?? ''}';
    if (server.isNotEmpty) {
      await Process.run('reg', [
        'add', _winRegKey, '/v', 'ProxyServer', '/t', 'REG_SZ', '/d', server, '/f',
      ]);
    }
    final override = '${snapshot.data['ProxyOverride'] ?? ''}';
    if (override.isNotEmpty) {
      await Process.run('reg', [
        'add', _winRegKey, '/v', 'ProxyOverride', '/t', 'REG_SZ', '/d', override, '/f',
      ]);
    }
  }

  // ---------------------------------------------------------------------------
  // macOS 捕获 / 恢复
  // ---------------------------------------------------------------------------

  Future<SystemProxySnapshot> _captureMacOS(int? ownedPort) async {
    final services = await _listMacOSHardwareServices();
    final perService = <String, dynamic>{};
    for (final service in services) {
      final web = await _macOSProxyTriple(service, '-getwebproxy');
      final secure = await _macOSProxyTriple(service, '-getsecurewebproxy');
      final socks = await _macOSProxyTriple(service, '-getsocksfirewallproxy');
      final bypass = await Process.run('networksetup', [
        '-getproxybypassdomains',
        service,
      ]);
      perService[service] = {
        'web': web,
        'secure': secure,
        'socks': socks,
        'bypass': '${bypass.stdout}'.trim(),
      };
    }
    return SystemProxySnapshot(
      platform: 'macos',
      data: {'services': perService},
      capturedAt: DateTime.now(),
      ownedPort: ownedPort,
    );
  }

  static Future<Map<String, String>> _macOSProxyTriple(
    String service,
    String flag,
  ) async {
    final res = await Process.run('networksetup', [flag, service]);
    final out = res.exitCode == 0 ? '${res.stdout}' : '';
    return {
      'enabled': RegExp(r'^Enabled:\s*Yes', multiLine: true).hasMatch(out)
          ? 'on'
          : 'off',
      'server': RegExp(r'^Server:\s*(.+)$', multiLine: true)
              .firstMatch(out)
              ?.group(1)
              ?.trim() ??
          '',
      'port': RegExp(r'^Port:\s*(\d+)', multiLine: true)
              .firstMatch(out)
              ?.group(1) ??
          '',
    };
  }

  Future<void> _restoreMacOS(SystemProxySnapshot snapshot) async {
    final services = snapshot.data['services'];
    if (services is! Map) {
      await _disableMacOS();
      return;
    }
    for (final entry in services.entries) {
      final service = '${entry.key}';
      final value = entry.value;
      if (value is! Map) continue;
      for (final pair in const [
        ('web', '-setwebproxy', '-setwebproxystate'),
        ('secure', '-setsecurewebproxy', '-setsecurewebproxystate'),
        ('socks', '-setsocksfirewallproxy', '-setsocksfirewallproxystate'),
      ]) {
        final triple = value[pair.$1];
        if (triple is! Map) continue;
        final server = '${triple['server'] ?? ''}';
        final port = '${triple['port'] ?? ''}';
        if (server.isNotEmpty && port.isNotEmpty) {
          await Process.run(
            'networksetup',
            [pair.$2, service, server, port],
          );
        }
        await Process.run('networksetup', [
          pair.$3,
          service,
          '${triple['enabled'] ?? 'off'}',
        ]);
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Linux 捕获 / 恢复
  // ---------------------------------------------------------------------------

  Future<SystemProxySnapshot> _captureLinux(int? ownedPort) async {
    final data = <String, dynamic>{};
    try {
      final mode = await Process.run('gsettings', const [
        'get',
        'org.gnome.system.proxy',
        'mode',
      ]);
      data['mode'] = mode.exitCode == 0
          ? '${mode.stdout}'.trim().replaceAll("'", '')
          : 'none';
      for (final proto in const ['http', 'https', 'socks']) {
        final host = await Process.run('gsettings', [
          'get',
          'org.gnome.system.proxy.$proto',
          'host',
        ]);
        final port = await Process.run('gsettings', [
          'get',
          'org.gnome.system.proxy.$proto',
          'port',
        ]);
        data['${proto}_host'] =
            host.exitCode == 0 ? '${host.stdout}'.trim().replaceAll("'", '') : '';
        data['${proto}_port'] =
            port.exitCode == 0 ? '${port.stdout}'.trim().replaceAll("'", '') : '0';
      }
    } catch (_) {
      data['mode'] = 'none';
    }
    return SystemProxySnapshot(
      platform: 'linux',
      data: data,
      capturedAt: DateTime.now(),
      ownedPort: ownedPort,
    );
  }

  Future<void> _restoreLinux(SystemProxySnapshot snapshot) async {
    final mode = '${snapshot.data['mode'] ?? 'none'}';
    await Process.run('gsettings', [
      'set',
      'org.gnome.system.proxy',
      'mode',
      mode,
    ]);
    if (mode != 'manual') return;
    for (final proto in const ['http', 'https', 'socks']) {
      final host = '${snapshot.data['${proto}_host'] ?? ''}';
      final port = '${snapshot.data['${proto}_port'] ?? '0'}';
      if (host.isEmpty) continue;
      await Process.run('gsettings', [
        'set',
        'org.gnome.system.proxy.$proto',
        'host',
        host,
      ]);
      await Process.run('gsettings', [
        'set',
        'org.gnome.system.proxy.$proto',
        'port',
        port,
      ]);
    }
  }

  Future<void> enable({
    String host = '127.0.0.1',
    required int port,
  }) async {
    if (Platform.isMacOS) {
      await _enableMacOS(host, port);
    } else if (Platform.isWindows) {
      await _enableWindows(host, port);
    } else if (Platform.isLinux) {
      await _enableLinux(host, port);
    }
  }

  Future<void> disable() async {
    if (Platform.isMacOS) {
      await _disableMacOS();
    } else if (Platform.isWindows) {
      await _disableWindows();
    } else if (Platform.isLinux) {
      await _disableLinux();
    }
  }

  Future<SystemProxyState> queryState() async {
    if (Platform.isMacOS) {
      return _queryMacOS();
    }
    if (Platform.isWindows) {
      return _queryWindows();
    }
    if (Platform.isLinux) {
      return _queryLinux();
    }
    return const SystemProxyState(enabled: false);
  }

  // ---------------------------------------------------------------------------
  // macOS via networksetup
  // ---------------------------------------------------------------------------

  Future<List<String>> _listMacOSHardwareServices() async {
    final res = await Process.run('networksetup', const [
      '-listallnetworkservices',
    ]);
    if (res.exitCode != 0) return const [];
    final lines = '${res.stdout}'.split('\n');
    final services = <String>[];
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('An asterisk')) continue;
      if (line.startsWith('*')) continue; // Disabled network service
      final lower = line.toLowerCase();
      if (lower.contains('thunderbolt bridge') ||
          lower.contains('bluetooth') ||
          lower.contains('iphone usb')) {
        continue;
      }
      services.add(line);
    }
    return services;
  }

  Future<void> _enableMacOS(String host, int port) async {
    final services = await _listMacOSHardwareServices();
    if (services.isEmpty) {
      throw Exception('未找到可用的 macOS 网络服务');
    }
    final portStr = '$port';
    for (final service in services) {
      await Process.run('networksetup', [
        '-setwebproxy',
        service,
        host,
        portStr,
      ]);
      await Process.run('networksetup', [
        '-setsecurewebproxy',
        service,
        host,
        portStr,
      ]);
      await Process.run('networksetup', [
        '-setsocksfirewallproxy',
        service,
        host,
        portStr,
      ]);
      await Process.run('networksetup', [
        '-setproxybypassdomains',
        service,
        ..._defaultBypass,
      ]);
      await Process.run('networksetup', ['-setwebproxystate', service, 'on']);
      await Process.run('networksetup', [
        '-setsecurewebproxystate',
        service,
        'on',
      ]);
      await Process.run('networksetup', [
        '-setsocksfirewallproxystate',
        service,
        'on',
      ]);
    }
  }

  Future<void> _disableMacOS() async {
    final services = await _listMacOSHardwareServices();
    for (final service in services) {
      await Process.run('networksetup', ['-setwebproxystate', service, 'off']);
      await Process.run('networksetup', [
        '-setsecurewebproxystate',
        service,
        'off',
      ]);
      await Process.run('networksetup', [
        '-setsocksfirewallproxystate',
        service,
        'off',
      ]);
    }
  }

  Future<SystemProxyState> _queryMacOS() async {
    final services = await _listMacOSHardwareServices();
    for (final service in services) {
      final res = await Process.run('networksetup', ['-getwebproxy', service]);
      if (res.exitCode != 0) continue;
      final out = '${res.stdout}';
      final enabled = RegExp(
        r'^Enabled:\s*Yes',
        multiLine: true,
      ).hasMatch(out);
      if (enabled) {
        final serverMatch = RegExp(
          r'^Server:\s*(.+)$',
          multiLine: true,
        ).firstMatch(out);
        final portMatch = RegExp(
          r'^Port:\s*(\d+)',
          multiLine: true,
        ).firstMatch(out);
        return SystemProxyState(
          enabled: true,
          host: serverMatch?.group(1)?.trim() ?? '127.0.0.1',
          port: int.tryParse(portMatch?.group(1) ?? '') ?? 0,
          services: services,
        );
      }
    }
    return SystemProxyState(enabled: false, services: services);
  }

  // ---------------------------------------------------------------------------
  // Windows via HKCU Internet Settings registry
  // ---------------------------------------------------------------------------

  static const String _winRegKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';

  Future<void> _enableWindows(String host, int port) async {
    await Process.run('reg', [
      'add',
      _winRegKey,
      '/v',
      'ProxyEnable',
      '/t',
      'REG_DWORD',
      '/d',
      '1',
      '/f',
    ]);
    await Process.run('reg', [
      'add',
      _winRegKey,
      '/v',
      'ProxyServer',
      '/t',
      'REG_SZ',
      '/d',
      '$host:$port',
      '/f',
    ]);
    await Process.run('reg', [
      'add',
      _winRegKey,
      '/v',
      'ProxyOverride',
      '/t',
      'REG_SZ',
      '/d',
      'localhost;127.*;10.*;172.16.*;192.168.*;<local>',
      '/f',
    ]);
  }

  Future<void> _disableWindows() async {
    await Process.run('reg', [
      'add',
      _winRegKey,
      '/v',
      'ProxyEnable',
      '/t',
      'REG_DWORD',
      '/d',
      '0',
      '/f',
    ]);
  }

  Future<SystemProxyState> _queryWindows() async {
    final res = await Process.run('reg', [
      'query',
      _winRegKey,
      '/v',
      'ProxyEnable',
    ]);
    if (res.exitCode != 0) return const SystemProxyState(enabled: false);
    final enabled = '${res.stdout}'.contains('0x1');
    return SystemProxyState(enabled: enabled);
  }

  // ---------------------------------------------------------------------------
  // Linux via gsettings (GNOME / Ubuntu / Fedora)
  // ---------------------------------------------------------------------------

  Future<void> _enableLinux(String host, int port) async {
    final portStr = '$port';
    await Process.run('gsettings', [
      'set',
      'org.gnome.system.proxy',
      'mode',
      'manual',
    ]);
    for (final proto in const ['http', 'https', 'socks']) {
      await Process.run('gsettings', [
        'set',
        'org.gnome.system.proxy.$proto',
        'host',
        host,
      ]);
      await Process.run('gsettings', [
        'set',
        'org.gnome.system.proxy.$proto',
        'port',
        portStr,
      ]);
    }
  }

  Future<void> _disableLinux() async {
    await Process.run('gsettings', [
      'set',
      'org.gnome.system.proxy',
      'mode',
      'none',
    ]);
  }

  Future<SystemProxyState> _queryLinux() async {
    try {
      final res = await Process.run('gsettings', const [
        'get',
        'org.gnome.system.proxy',
        'mode',
      ]);
      if (res.exitCode == 0 && '${res.stdout}'.contains('manual')) {
        return const SystemProxyState(enabled: true);
      }
    } catch (_) {}
    return const SystemProxyState(enabled: false);
  }
}
