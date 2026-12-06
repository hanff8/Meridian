import 'dart:io';

/// 端口占用探测结果。
class PortOccupant {
  const PortOccupant({
    required this.port,
    this.pid,
    this.processName,
    this.localAddress,
    this.isCurrentProcess = false,
  });

  final int port;
  final int? pid;
  final String? processName;
  final String? localAddress;
  final bool isCurrentProcess;

  /// 是否允许由用户选择终止该进程（排除系统关键 PID 与当前应用自身）。
  bool get canKill => pid != null && pid! > 4 && !isCurrentProcess;
}

typedef CommandRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// 本地 TCP 端口占用探测器与进程终止工具。
///
/// 优先使用 `ServerSocket.bind(127.0.0.1, port)` 做极速探测（空闲时 <1ms，
/// 不拉起任何子进程）；仅当端口确实被占用时，才调用平台命令解析占用进程 PID 与名称。
class PortInspector {
  PortInspector({
    CommandRunner? commandRunner,
    int? currentPid,
  })  : _run = commandRunner ?? Process.run,
        _currentPid = currentPid ?? pid;

  final CommandRunner _run;
  final int _currentPid;

  /// 检测指定端口是否被占用；空闲返回 `null`，被占用返回 [PortOccupant]。
  Future<PortOccupant?> inspectPort(int port) async {
    if (await _isBindable(port)) return null;
    return lookupListeningProcess(port);
  }

  /// 尝试绑定 `127.0.0.1:<port>` 判断端口是否可用。
  Future<bool> _isBindable(int port) async {
    ServerSocket? server;
    try {
      server = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        port,
        shared: false,
      );
      return true;
    } on SocketException {
      return false;
    } finally {
      try {
        await server?.close();
      } catch (_) {}
    }
  }

  /// 通过操作系统命令查询监听指定端口的进程信息。
  Future<PortOccupant> lookupListeningProcess(int port) async {
    try {
      if (Platform.isWindows) {
        final netstat = await _run('netstat', const <String>['-ano', '-p', 'TCP']);
        final match = parseWindowsNetstat('${netstat.stdout}', port);
        if (match != null) {
          String? name;
          if (match.pid > 4) {
            final tasklist = await _run(
              'tasklist',
              <String>['/FI', 'PID eq ${match.pid}', '/FO', 'CSV', '/NH'],
            );
            name = parseWindowsTasklistCsv('${tasklist.stdout}');
          }
          return PortOccupant(
            port: port,
            pid: match.pid,
            processName: name,
            localAddress: match.localAddress,
            isCurrentProcess: match.pid == _currentPid,
          );
        }
      } else {
        final lsof = await _run(
          'lsof',
          <String>['-nP', '-iTCP:$port', '-sTCP:LISTEN', '-F', 'pc'],
        );
        final parsed = parseLsofOutput('${lsof.stdout}');
        if (parsed != null) {
          return PortOccupant(
            port: port,
            pid: parsed.pid,
            processName: parsed.processName,
            localAddress: '127.0.0.1:$port',
            isCurrentProcess: parsed.pid == _currentPid,
          );
        }
      }
    } catch (_) {}

    return PortOccupant(
      port: port,
      localAddress: '127.0.0.1:$port',
    );
  }

  /// 终止指定 PID 的进程。拒绝终止系统关键 PID（<=4）或当前 Meridian 进程自身。
  Future<bool> killProcess(int targetPid) async {
    if (targetPid <= 4 || targetPid == _currentPid) return false;
    try {
      if (Platform.isWindows) {
        final res = await _run(
          'taskkill',
          <String>['/F', '/PID', '$targetPid'],
        );
        return res.exitCode == 0;
      } else {
        if (Process.killPid(targetPid, ProcessSignal.sigterm)) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
          Process.killPid(targetPid, ProcessSignal.sigkill);
          return true;
        }
        return false;
      }
    } catch (_) {
      return false;
    }
  }

  /// 等待端口释放，直到可绑定或超时。
  Future<bool> waitPortFree(
    int port, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (await _isBindable(port)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    return _isBindable(port);
  }

  /// 解析 Windows `netstat -ano -p TCP` 输出，返回监听目标端口的首个 PID 与地址。
  static ({int pid, String localAddress})? parseWindowsNetstat(
    String stdout,
    int port,
  ) {
    final portSuffix = ':$port';
    for (final rawLine in stdout.split(RegExp(r'[\r\n]+'))) {
      final line = rawLine.trim();
      if (line.isEmpty || !line.toUpperCase().startsWith('TCP')) continue;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 5) continue;
      final localAddr = parts[1];
      final state = parts[3].toUpperCase();
      if (state != 'LISTENING') continue;
      if (!localAddr.endsWith(portSuffix)) continue;
      // 仅匹配会与 127.0.0.1 冲突的本机或通配监听地址
      final hostPart = localAddr.substring(0, localAddr.length - portSuffix.length);
      if (hostPart != '127.0.0.1' &&
          hostPart != '0.0.0.0' &&
          hostPart != '[::]' &&
          hostPart != '[::1]') {
        continue;
      }
      final parsedPid = int.tryParse(parts[4]);
      if (parsedPid != null) {
        return (pid: parsedPid, localAddress: localAddr);
      }
    }
    return null;
  }

  /// 解析 Windows `tasklist /FO CSV /NH` 的首行进程镜像名。
  static String? parseWindowsTasklistCsv(String stdout) {
    for (final rawLine in stdout.split(RegExp(r'[\r\n]+'))) {
      final line = rawLine.trim();
      if (line.isEmpty || !line.startsWith('"')) continue;
      final endQuote = line.indexOf('"', 1);
      if (endQuote > 1) {
        return line.substring(1, endQuote);
      }
    }
    return null;
  }

  /// 解析 Unix `lsof -F pc` 输出。
  static ({int pid, String? processName})? parseLsofOutput(String stdout) {
    int? parsedPid;
    String? name;
    for (final rawLine in stdout.split(RegExp(r'[\r\n]+'))) {
      final line = rawLine.trim();
      if (line.startsWith('p') && parsedPid == null) {
        parsedPid = int.tryParse(line.substring(1));
      } else if (line.startsWith('c') && parsedPid != null && name == null) {
        name = line.substring(1);
        break;
      }
    }
    if (parsedPid == null) return null;
    return (pid: parsedPid, processName: name);
  }
}
