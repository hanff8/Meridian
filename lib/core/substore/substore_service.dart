import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../net/port_inspector.dart';

/// Sub-Store 后端运行状态。
enum SubStoreStatus {
  /// 未安装/未找到运行时。
  unavailable,

  /// 已就绪但未启动。
  stopped,

  /// 正在启动（进程中）。
  starting,

  /// 正在运行且健康检查通过。
  running,

  /// 运行中但健康检查失败。
  unhealthy,
}

/// Sub-Store Node 后端的托管服务。
///
/// Meridian 不内嵌 Node 运行时本体，而是托管一个随包/外部提供的 Sub-Store
/// 服务（官方 substore 包通过 node substore.js 或单文件产物启动）。
/// 该类负责：
///   * 定位可执行的 Node（或 Sub-Store 自带的可执行产物）；
///   * 定位 Sub-Store 入口脚本（substore.js / app.js）；
///   * 启动 / 停止 / 重启子进程；
///   * 健康检查（HTTP GET /api/app/healths，回退到 GET /）；
///   * 通过 Stream 暴露进程日志与状态。
///
/// 所有敏感信息（订阅路径、远端 token）都存放在 Sub-Store 自己的数据目录，
/// 本服务不写日志、不序列化任何密钥。
class SubStoreService {
  SubStoreService({
    this.port = 3001,
    this.dataDir = '',
    this.nodeBinary = '',
    this.substoreEntry = '',
  });

  /// Web UI / API 监听端口。
  int port;

  /// Sub-Store 数据目录（SQLite/JSON 存储位置）。
  String dataDir;

  /// 自定义 Node 可执行文件路径；为空则自动探测。
  String nodeBinary;

  /// 自定义 Sub-Store 入口脚本路径；为空则自动探测。
  String substoreEntry;

  static const MethodChannel _androidChannel = MethodChannel(
    'dev.meridian.singbox/vpn',
  );

  bool get _useAndroidNative => Platform.isAndroid;

  Process? _process;
  Timer? _androidLogTimer;
  int _androidPollTick = 0;
  bool _checkingAndroidAlive = false;
  SubStoreStatus _status = SubStoreStatus.unavailable;
  String _lastError = '';
  final List<String> _logBuffer = <String>[];
  final StreamController<List<String>> _logController =
      StreamController<List<String>>.broadcast();
  final StreamController<SubStoreStatus> _statusController =
      StreamController<SubStoreStatus>.broadcast();
  DateTime? _startedAt;

  SubStoreStatus get status => _status;
  String get lastError => _lastError;
  DateTime? get startedAt => _startedAt;
  List<String> get logs => List.unmodifiable(_logBuffer);
  Stream<SubStoreStatus> get statusStream => _statusController.stream;
  Stream<List<String>> get logStream => _logController.stream;

  /// 访问 Sub-Store 后端的本地根地址。
  String get baseUrl => 'http://127.0.0.1:$port';

  /// 访问 Sub-Store 前端 UI 的地址（自动通过 `?api=` 绑定本机后端，免手动配置）。
  String get frontendUrl =>
      '$baseUrl/?api=${Uri.encodeQueryComponent(baseUrl)}';

  bool get isRunning => _status == SubStoreStatus.running;

  final PortInspector _portInspector = PortInspector();

  /// 启动前探测目标端口是否已被其他进程占用；空闲或为当前已托管实例返回 `null`。
  Future<PortOccupant?> checkPortConflict() async {
    if (_useAndroidNative) return null;
    if (_process != null && _status == SubStoreStatus.running) {
      return null;
    }
    return _portInspector.inspectPort(port);
  }

  /// 按用户确认终止占用进程并等待端口释放。
  Future<bool> killPortOccupant(PortOccupant occupant) async {
    if (!occupant.canKill) return false;
    final targetPid = occupant.pid!;
    final label = occupant.processName != null
        ? '${occupant.processName} (PID $targetPid)'
        : 'PID $targetPid';
    _log('按用户确认终止占用端口 ${occupant.port} 的进程: $label');
    final killed = await _portInspector.killProcess(targetPid);
    if (!killed) {
      _log('[err] 无法终止进程 $label（可能需要管理员权限）');
      return false;
    }
    final freed = await _portInspector.waitPortFree(occupant.port);
    if (!freed) {
      _log('[err] 进程 $label 已终止，但端口 ${occupant.port} 仍未释放');
      return false;
    }
    _log('端口 ${occupant.port} 已释放');
    return true;
  }

  void _setStatus(SubStoreStatus status) {
    if (_status == status) return;
    _status = status;
    if (!_statusController.isClosed) _statusController.add(status);
  }

  void _log(String line) {
    final trimmed = line.trimRight();
    if (trimmed.isEmpty) return;
    _logBuffer.add(trimmed);
    if (_logBuffer.length > 500) {
      _logBuffer.removeRange(0, _logBuffer.length - 500);
    }
    if (!_logController.isClosed) {
      _logController.add(List.unmodifiable(_logBuffer));
    }
  }

  /// 探测 Node 可执行文件。按 [nodeBinary] -> 随包目录 -> PATH 顺序查找。
  Future<String?> resolveNodeBinary() async {
    if (nodeBinary.trim().isNotEmpty && File(nodeBinary.trim()).existsSync()) {
      return nodeBinary.trim();
    }
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidates = <String>[
      if (Platform.isWindows)
        '$exeDir\\substore\\node.exe'
      else
        '$exeDir/substore/node',
      if (dataDir.isNotEmpty)
        Platform.isWindows ? '$dataDir\\node.exe' : '$dataDir/node',
    ];
    for (final c in candidates) {
      if (File(c).existsSync()) return c;
    }
    try {
      final result = await Process.run(
        Platform.isWindows ? 'where' : 'which',
        const <String>['node'],
      );
      if (result.exitCode == 0) {
        final first = '${result.stdout}'
            .split(RegExp(r'[\r\n]+'))
            .firstWhere((l) => l.trim().isNotEmpty, orElse: () => '')
            .trim();
        if (first.isNotEmpty && File(first).existsSync()) return first;
      }
    } catch (_) {}
    return null;
  }

  /// 探测 Sub-Store 入口脚本。
  Future<String?> resolveEntryScript() async {
    if (substoreEntry.trim().isNotEmpty &&
        File(substoreEntry.trim()).existsSync()) {
      return substoreEntry.trim();
    }
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final cwd = Directory.current.path;
    final candidates = <String>[
      if (Platform.isWindows) ...<String>[
        '$exeDir\\substore\\substore.js',
        '$exeDir\\substore\\app.js',
        '$cwd\\tool\\substore\\substore.js',
      ] else ...<String>[
        '$exeDir/substore/substore.js',
        '$exeDir/substore/app.js',
        '$cwd/tool/substore/substore.js',
      ],
      if (dataDir.isNotEmpty)
        Platform.isWindows ? '$dataDir\\substore.js' : '$dataDir/substore.js',
    ];
    for (final c in candidates) {
      if (File(c).existsSync()) return c;
    }
    return null;
  }

  /// 定位随包的 Sub-Store 前端静态目录（含 index.html）。
  /// 用于 merge 模式：UI 与 API 同端口服务。
  String? _resolveFrontendDir(String entry) {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final cwd = Directory.current.path;
    final sep = Platform.isWindows ? '\\' : '/';
    final candidates = <String>[
      '$exeDir${sep}substore${sep}frontend',
      '${File(entry).parent.path}${sep}frontend',
      '$cwd${sep}tool${sep}substore${sep}frontend',
    ];
    for (final c in candidates) {
      final indexHtml = '$c${sep}index.html';
      if (Directory(c).existsSync() && File(indexHtml).existsSync()) return c;
    }
    return null;
  }

  /// 刷新可用性：桌面端检查 Node + 脚本，Android 检查内置 libnode.so + 资源。
  Future<bool> probeAvailability() async {
    if (_useAndroidNative) {
      try {
        final raw = await _androidChannel.invokeMapMethod<String, dynamic>(
          'substoreCheckAvailable',
        );
        final available = raw?['available'] == true;
        final nativeDataDir = raw?['dataDir']?.toString() ?? '';
        if (dataDir.trim().isEmpty && nativeDataDir.isNotEmpty) {
          dataDir = nativeDataDir;
        }
        if (!available && _status != SubStoreStatus.running) {
          _lastError = raw?['reason']?.toString().trim().isNotEmpty == true
              ? raw!['reason'].toString().trim()
              : '当前 APK 未打包内嵌 Sub-Store 后端运行时';
          _setStatus(SubStoreStatus.unavailable);
        } else if (available && _status == SubStoreStatus.unavailable) {
          _lastError = '';
          _setStatus(SubStoreStatus.stopped);
        }
        return available;
      } catch (e) {
        if (_status != SubStoreStatus.running) {
          _lastError = '探测 Android 内嵌 Sub-Store 失败：$e';
          _setStatus(SubStoreStatus.unavailable);
        }
        return false;
      }
    }
    final node = await resolveNodeBinary();
    final entry = await resolveEntryScript();
    final available = node != null && entry != null;
    if (!available && _status != SubStoreStatus.running) {
      _lastError = node == null
          ? '未找到 Node 运行时（可随包携带 substore/node.exe 或在设置中指定）'
          : '未找到 Sub-Store 入口脚本（substore.js）';
      _setStatus(SubStoreStatus.unavailable);
    } else if (available && _status == SubStoreStatus.unavailable) {
      _lastError = '';
      _setStatus(SubStoreStatus.stopped);
    }
    return available;
  }

  /// 从 Android `:substore` 进程日志文件同步最新输出行。
  Future<void> refreshAndroidLogs() async {
    if (!_useAndroidNative) return;
    try {
      final raw = await _androidChannel.invokeListMethod<dynamic>(
        'substoreReadLogs',
      );
      if (raw == null) return;
      final lines = raw
          .map((e) => '$e'.trimRight())
          .where((l) => l.isNotEmpty)
          .toList();
      if (lines.isEmpty) return;
      final trimmed = lines.length > 500
          ? lines.sublist(lines.length - 500)
          : lines;
      final changed = trimmed.length != _logBuffer.length ||
          (trimmed.isNotEmpty &&
              _logBuffer.isNotEmpty &&
              trimmed.last != _logBuffer.last);
      if (changed) {
        _logBuffer
          ..clear()
          ..addAll(trimmed);
        if (!_logController.isClosed) {
          _logController.add(List.unmodifiable(_logBuffer));
        }
      }
    } catch (_) {}
  }

  void _startAndroidLogPolling() {
    _androidLogTimer?.cancel();
    _androidPollTick = 0;
    _androidLogTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) {
        unawaited(refreshAndroidLogs());
        _androidPollTick++;
        if (_status == SubStoreStatus.running &&
            _androidPollTick % 4 == 0 &&
            !_checkingAndroidAlive) {
          unawaited(_verifyAndroidProcessAlive());
        }
      },
    );
  }

  Future<void> _verifyAndroidProcessAlive() async {
    if (_checkingAndroidAlive || _status != SubStoreStatus.running) return;
    _checkingAndroidAlive = true;
    try {
      bool? procAlive;
      try {
        procAlive = await _androidChannel.invokeMethod<bool>(
          'substoreIsRunning',
        );
      } catch (_) {}
      if (procAlive == true) return;
      // 进程名未命中时再以 HTTP ping 兜底确认，避免误报。
      if (await ping()) return;
      if (_status != SubStoreStatus.running) return;
      _stopAndroidLogPolling();
      _startedAt = null;
      _lastError = 'Sub-Store 后端进程已被系统回收，请重新启动';
      _log('[err] $_lastError');
      _setStatus(SubStoreStatus.stopped);
    } finally {
      _checkingAndroidAlive = false;
    }
  }

  void _stopAndroidLogPolling() {
    _androidLogTimer?.cancel();
    _androidLogTimer = null;
  }

  Future<void> _startAndroidNative() async {
    final available = await probeAvailability();
    if (!available) {
      throw StateError(
        _lastError.isNotEmpty ? _lastError : 'Android 内嵌 Sub-Store 不可用',
      );
    }
    _logBuffer.clear();
    _log('启动 Android 内嵌 Sub-Store 后端 (127.0.0.1:$port)...');
    final resp = await _androidChannel.invokeMapMethod<String, dynamic>(
      'substoreStart',
      <String, dynamic>{
        'port': port,
        'dataDir': dataDir,
      },
    );
    if (resp?['ok'] != true) {
      throw StateError(resp?['error']?.toString() ?? '无法拉起 Sub-Store 后台服务');
    }
    _startedAt = DateTime.now();
    _startAndroidLogPolling();
    // 首次启动需要解压前端静态文件并初始化 V8，预留 35 秒健康检查窗口；
    // 若后端进程异常提前退出则立即中止等待。
    final ok = await _waitHealthy(
      const Duration(seconds: 35),
      abortCheck: () async {
        await refreshAndroidLogs();
        return _logBuffer.any(
          (l) =>
              l.contains('[meridian] Node.js 进程退出') ||
              l.contains('[err] Sub-Store 启动异常'),
        );
      },
    );
    await refreshAndroidLogs();
    if (ok) {
      _setStatus(SubStoreStatus.running);
      _log('Sub-Store 已就绪: $baseUrl');
    } else {
      _stopAndroidLogPolling();
      _setStatus(SubStoreStatus.unhealthy);
      _lastError = 'Sub-Store 启动失败或健康检查超时（请查看运行日志）';
      _log(_lastError);
    }
  }

  /// 启动 Sub-Store 后端。
  Future<void> start() async {
    if (_status == SubStoreStatus.running ||
        _status == SubStoreStatus.starting) {
      return;
    }
    _lastError = '';
    _setStatus(SubStoreStatus.starting);
    try {
      if (_useAndroidNative) {
        await _startAndroidNative();
        return;
      }
      final node = await resolveNodeBinary();
      final entry = await resolveEntryScript();
      if (node == null || entry == null) {
        await probeAvailability();
        throw StateError(
          _lastError.isNotEmpty ? _lastError : 'Sub-Store 运行时不可用',
        );
      }
      if (dataDir.isNotEmpty) {
        await Directory(dataDir).create(recursive: true);
      }
      final env = Map<String, String>.from(Platform.environment);
      env['SUB_STORE_BACKEND_API_PORT'] = '$port';
      env['SUB_STORE_BACKEND_API_HOST'] = '127.0.0.1';
      env['SUB_STORE_CORS_ALLOWED_ORIGINS'] =
          'http://127.0.0.1:$port,http://localhost:$port';
      if (dataDir.isNotEmpty) env['SUB_STORE_DATA_BASE_PATH'] = dataDir;
      final feDir = _resolveFrontendDir(entry);
      if (feDir != null) {
        env['SUB_STORE_FRONTEND_PATH'] = feDir;
        env['SUB_STORE_BACKEND_MERGE'] = 'true';
        env['SUB_STORE_FRONTEND_BACKEND_PATH'] = '/';
      }

      _log('启动 Sub-Store: $node $entry (port $port)');
      final proc = await Process.start(
        node,
        <String>[entry],
        environment: env,
        workingDirectory:
            dataDir.isNotEmpty ? dataDir : File(entry).parent.path,
      );
      _process = proc;
      _startedAt = DateTime.now();
      proc.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_log);
      proc.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((l) => _log('[err] $l'));
      proc.exitCode.then((code) {
        if (_process == proc) {
          _process = null;
          _startedAt = null;
          if (_status != SubStoreStatus.stopped) {
            _lastError = 'Sub-Store 进程退出，代码 $code';
            _setStatus(SubStoreStatus.stopped);
          }
        }
      });
      final ok = await _waitHealthy(const Duration(seconds: 20));
      if (ok) {
        _setStatus(SubStoreStatus.running);
        _log('Sub-Store 已就绪: $baseUrl');
      } else {
        _setStatus(SubStoreStatus.unhealthy);
        _lastError = 'Sub-Store 启动后健康检查超时';
        _log(_lastError);
      }
    } catch (e) {
      _lastError = '$e'.replaceFirst('Bad state: ', '');
      _log('启动失败: $_lastError');
      _setStatus(SubStoreStatus.unavailable);
    }
  }

  Future<bool> _waitHealthy(
    Duration timeout, {
    Future<bool> Function()? abortCheck,
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (await ping()) return true;
      if (abortCheck != null && await abortCheck()) return false;
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    return false;
  }

  /// HTTP 健康检查。优先 /api/app/healths，回退根路径。
  Future<bool> ping() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 2);
    try {
      for (final path in const <String>['/api/utils/env', '/']) {
        try {
          final req = await client.getUrl(Uri.parse('$baseUrl$path'));
          final resp =
              await req.close().timeout(const Duration(seconds: 2));
          await resp.drain<void>();
          if (resp.statusCode >= 200 && resp.statusCode < 500) return true;
        } catch (_) {}
      }
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// 停止 Sub-Store 后端。
  Future<void> stop() async {
    _stopAndroidLogPolling();
    if (_useAndroidNative) {
      _startedAt = null;
      try {
        await _androidChannel.invokeMethod<bool>('substoreStop');
      } catch (_) {}
      _log('Sub-Store 已停止');
      _setStatus(SubStoreStatus.stopped);
      return;
    }
    final proc = _process;
    _process = null;
    _startedAt = null;
    if (proc != null) {
      try {
        proc.kill();
        await proc.exitCode.timeout(
          const Duration(seconds: 5),
          onTimeout: () {
            proc.kill(ProcessSignal.sigkill);
            return -1;
          },
        );
      } catch (_) {}
      _log('Sub-Store 已停止');
    }
    _setStatus(SubStoreStatus.stopped);
  }

  /// 重启。
  Future<void> restart() async {
    await stop();
    await start();
  }

  Future<void> dispose() async {
    await stop();
    await _logController.close();
    await _statusController.close();
  }
}
