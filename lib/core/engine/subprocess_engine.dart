import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/app_settings.dart';
import '../models/telemetry_snapshot.dart';
import 'sing_box_engine.dart';

class SubprocessSingBoxEngine implements SingBoxEngine {
  SubprocessSingBoxEngine({this.customBinaryPath = '', this.managedDir = ''});

  String customBinaryPath;

  /// 应用托管的核心目录（由「核心下载」页维护）。
  String managedDir;
  Process? _process;
  DateTime? _startedAt;
  String? _lastError;
  String _cachedVersion = '';
  int _seq = 0;
  final List<CoreLogEntry> _pendingLogs = [];

  @override
  String get driverId => 'process';

  @override
  String get driverLabel => '外部 sing-box 进程';

  /// 探测外部 sing-box 可执行文件。
  ///
  /// 只认两个来源，绝不扫描系统 PATH 或常见安装目录：
  ///   1. [customPath]：用户在设置里显式指定的路径；
  ///   2. [managedDir]：应用自己托管的核心目录（由「核心下载」页写入）。
  ///
  /// 早期版本会依次尝试 `$exeDir/sing-box.exe`、`C:\Program Files\sing-box`
  /// 以及 PATH。问题是 GUI 与核心常常同名（同为 `merdian.exe` / `sing-box`），
  /// 自动探测会把别的实例当成核心拉起来，导致端口冲突和"杀错进程"。
  /// 现在改为显式来源，避免这类误伤。
  ///
  /// 测试用：[debugSimulateMissingBinary] 置为 true 时所有探测都返回 null。
  /// 与 `FfiSingBoxEngine.debugSimulateMissingLibrary` 同理——探测状态行进了
  /// golden，而结果随开发机上的核心文件变化。golden 用例里钉成「未找到」。
  static bool debugSimulateMissingBinary = false;

  static String? resolveBinaryPath({
    String customPath = '',
    String managedDir = '',
  }) {
    if (debugSimulateMissingBinary) return null;
    final trimmed = customPath.trim();
    if (trimmed.isNotEmpty && File(trimmed).existsSync()) {
      return trimmed;
    }

    // 托管目录：应用自己下载/解压的核心，按平台固定文件名查找。
    if (managedDir.trim().isNotEmpty) {
      final names = Platform.isWindows
          ? const ['sing-box.exe', 'merdian-core.exe']
          : const ['sing-box', 'merdian-core'];
      for (final name in names) {
        final candidate = File('${managedDir.trim()}/$name');
        if (candidate.existsSync()) return candidate.path;
      }
    }

    return null;
  }

  String _requireBinary() {
    final path = resolveBinaryPath(
      customPath: customBinaryPath,
      managedDir: managedDir,
    );
    if (path == null) {
      throw Exception('未检测到外部 sing-box 可执行文件，请在设置中指定路径或切换为内嵌核心');
    }
    return path;
  }

  @override
  Future<bool> isAvailable() async {
    if (AppSettings.isMobileHost) return false;
    return resolveBinaryPath(
          customPath: customBinaryPath,
          managedDir: managedDir,
        ) !=
        null;
  }

  @override
  Future<String> getCoreVersion() async {
    if (_cachedVersion.isNotEmpty) return _cachedVersion;
    final bin = resolveBinaryPath(
      customPath: customBinaryPath,
      managedDir: managedDir,
    );
    if (bin == null) return '';
    try {
      final res = await Process.run(bin, const ['version']);
      if (res.exitCode == 0) {
        final out = '${res.stdout}'.trim();
        final match = RegExp(r'sing-box version\s+([^\s]+)').firstMatch(out);
        _cachedVersion = match?.group(1) ?? out.split('\n').first;
        return _cachedVersion;
      }
    } catch (_) {}
    return '';
  }

  /// 写出核心配置并收紧权限。
  ///
  /// 配置里带节点凭据（密码、uuid、私钥）与 Clash API secret，落盘后不能
  /// 停留在默认的 0644——同机其他用户可读。macOS TUN 助手路径已同样
  /// `chmod 600`（见 macos_tun_helper.dart），外部进程路径不能漏。
  ///
  /// Windows 上 `%APPDATA%` 本身就是用户专属目录，ACL 默认只给当前用户
  /// 与管理员，没有 `chmod` 可用，也不该为此拉起子进程。
  ///
  /// 公开而非私有：权限断言需要直接调用它，而项目没有引入 `package:meta`
  /// （`@visibleForTesting` 会带来新依赖）。
  Future<void> writeConfigFile(File file, String configJson) async {
    await file.writeAsString(configJson);
    if (Platform.isWindows) return;
    // chmod 失败不致命：权限收紧是加固，不该让配置写不出来。
    try {
      await Process.run('chmod', ['600', file.path]);
    } catch (_) {}
  }

  @override
  Future<void> checkConfig(String configJson, {required String workDir}) async {
    final bin = _requireBinary();
    await Directory(workDir).create(recursive: true);
    final checkFile = File('$workDir/check-config.json');
    await writeConfigFile(checkFile, configJson);
    final res = await Process.run(
      bin,
      ['check', '-c', checkFile.path, '-D', workDir],
    );
    if (res.exitCode != 0) {
      final errText = '${res.stderr}\n${res.stdout}'.trim();
      throw Exception('sing-box check 失败: $errText');
    }
  }

  @override
  Future<void> start(String configJson, {required String workDir}) async {
    await stop();
    final bin = _requireBinary();
    await Directory(workDir).create(recursive: true);
    final runtimeFile = File('$workDir/runtime-config.json');
    await writeConfigFile(runtimeFile, configJson);

    final proc = await Process.start(
      bin,
      ['run', '-c', runtimeFile.path, '-D', workDir, '--disable-color'],
      workingDirectory: workDir,
    );

    _process = proc;
    _startedAt = DateTime.now();
    _lastError = null;

    proc.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) => _pushLog('info', line));
    proc.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) => _pushLog('info', line));

    proc.exitCode.then((code) {
      if (_process == proc) {
        _process = null;
        if (code != 0) {
          _lastError = 'sing-box 进程退出 (code $code)';
          _pushLog('error', _lastError!);
        }
      }
    });

    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (_process == null) {
      throw Exception(_lastError ?? 'sing-box 进程启动后立即退出');
    }
  }

  @override
  Future<void> reload(String configJson, {required String workDir}) async {
    await start(configJson, workDir: workDir);
  }

  @override
  Future<void> stop() async {
    final proc = _process;
    _process = null;
    _startedAt = null;
    if (proc != null) {
      proc.kill(ProcessSignal.sigterm);
      await proc.exitCode.timeout(
        const Duration(seconds: 3),
        onTimeout: () {
          proc.kill(ProcessSignal.sigkill);
          return -9;
        },
      );
    }
  }

  @override
  Future<EngineRuntimeStatus> getStatus() async {
    return EngineRuntimeStatus(
      running: _process != null,
      driverName: driverLabel,
      coreVersion: await getCoreVersion(),
      startedAt: _startedAt,
      lastError: _lastError,
    );
  }

  @override
  Future<List<CoreLogEntry>> drainEngineLogs() async {
    if (_pendingLogs.isEmpty) return const [];
    final copy = List<CoreLogEntry>.from(_pendingLogs);
    _pendingLogs.clear();
    return copy;
  }

  void _pushLog(String fallbackLevel, String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return;
    var level = fallbackLevel;
    final lower = trimmed.toLowerCase();
    if (lower.contains('error') || lower.contains('fatal')) {
      level = 'error';
    } else if (lower.contains('warn')) {
      level = 'warn';
    } else if (lower.contains('debug')) {
      level = 'debug';
    }
    _seq++;
    _pendingLogs.add(
      CoreLogEntry(
        sequence: _seq,
        timestamp: DateTime.now(),
        level: level,
        message: trimmed,
        source: 'sing-box-cli',
      ),
    );
    if (_pendingLogs.length > 500) {
      _pendingLogs.removeRange(0, _pendingLogs.length - 500);
    }
  }
}
