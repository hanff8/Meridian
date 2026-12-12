import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

typedef MacosProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);
typedef MacosProcessAliveProbe = bool Function(int pid);
typedef MacosFileDigest = Future<String> Function(String path);
typedef MacosAdminRunner = Future<ProcessResult> Function(String shellCommand);
typedef MacosStatRunner = Future<ProcessResult> Function(String path);

/// Runs the TUN-capable sing-box core in a setuid-root helper process on macOS.
///
/// macOS only lets a process open a `utun` interface when that process has an
/// effective uid of 0. A plain `do shell script ... with administrator
/// privileges` *authenticates* the user but the command still runs as the
/// logged-in user (uid 501), so it cannot create utun — this is the exact bug
/// that made the previous "launch helper via osascript" approach fail with
/// `Connect: operation not permitted`.
///
/// The approach that actually works (and is what FlClash does with its
/// setuid-root Core binary) is:
///
///   1. On first TUN enable, install the bundled `meridian-tun-helper` into a
///      per-user directory and make it **setuid root** (`chown root:wheel`,
///      `chmod 4755`) through one administrator-authorised shell command.
///   2. Launch that setuid binary as the normal user. Its real uid stays 501
///      but its effective uid becomes 0, which is what utun creation needs.
///      Because the real uid is still 501, the GUI can `kill` it normally and
///      receive another admin prompt only when reinstalling.
class MacosTunHelper {
  MacosTunHelper({
    String? helperPath,
    MacosProcessRunner? processRunner,
    MacosProcessAliveProbe? processAliveProbe,
    MacosFileDigest? fileDigest,
    MacosAdminRunner? adminRunner,
    MacosStatRunner? statRunner,
    this.readyTimeout = const Duration(seconds: 15),
    this.stopTimeout = const Duration(seconds: 12),
    this.reloadTimeout = const Duration(seconds: 12),
    this.pollInterval = const Duration(milliseconds: 150),
  }) : _helperOverride = helperPath,
       _processRunner = processRunner,
       _processAliveProbe = processAliveProbe,
       _fileDigest = fileDigest,
       _adminRunner = adminRunner,
       _statRunner = statRunner;

  final String? _helperOverride;
  final MacosProcessRunner? _processRunner;
  final MacosProcessAliveProbe? _processAliveProbe;
  final MacosFileDigest? _fileDigest;
  final MacosAdminRunner? _adminRunner;
  final MacosStatRunner? _statRunner;

  final Duration readyTimeout;
  final Duration stopTimeout;
  final Duration reloadTimeout;
  final Duration pollInterval;

  static const String helperFileName = 'meridian-tun-helper';

  bool get isSupported => Platform.isMacOS;

  String _join(String dir, String name) =>
      '$dir/${name.startsWith('/') ? name.substring(1) : name}';

  String _parent(String path) {
    final index = path.lastIndexOf('/');
    return index <= 0 ? '/' : path.substring(0, index);
  }

  /// The shipped (non-setuid) helper inside the app bundle.
  Future<String> resolveBundledHelperPath() async {
    final override = _helperOverride;
    if (override != null && override.isNotEmpty) return override;

    final executable = Platform.resolvedExecutable;
    final candidates = <String>[
      _join(_join(_parent(_parent(executable)), 'Resources'), helperFileName),
      _join(_parent(executable), helperFileName),
      _join(_join(Directory.current.path, 'native/macos'), helperFileName),
    ];
    for (final candidate in candidates) {
      if (await File(candidate).exists()) return candidate;
    }
    throw Exception(
      '找不到 TUN 助手 ($helperFileName)，请先运行 scripts/build_core.sh macos',
    );
  }

  /// Per-user directory that holds the setuid copy of the helper.
  String installedHelperPath(String appSupportDir) =>
      _join(_join(appSupportDir, 'bin'), helperFileName);

  /// 特权进程专用的工作目录。
  ///
  /// 不能与普通 FFI 引擎共用 `<base>/runtime`：该进程以 euid 0 运行，会在
  /// 这里读取配置、写日志和 pid。如果它读写的目录同时被非特权用户当作
  /// 「普通运行目录」，用户就能在写入与读取之间替换配置文件、或把日志/pid
  /// 路径换成符号链接，从而把 root 的写入引到别处。独立子目录 + 校验不是
  /// 符号链接 + 收紧权限，把攻击面限制在预期范围内。
  String privilegedDir(String workDir) => _join(workDir, 'tun-helper');

  String configPathFor(String workDir) =>
      _join(privilegedDir(workDir), 'tun-config.json');
  String logPathFor(String workDir) =>
      _join(privilegedDir(workDir), 'tun-helper.log');
  String pidPathFor(String workDir) =>
      _join(privilegedDir(workDir), 'tun-helper.pid');
  String readyPathFor(String workDir) =>
      _join(privilegedDir(workDir), 'tun-helper.ready');
  String errPathFor(String workDir) =>
      _join(privilegedDir(workDir), 'tun-helper.err');
  String reloadPathFor(String workDir) =>
      _join(privilegedDir(workDir), 'tun-helper.reload');
  String reloadResultPathFor(String workDir) =>
      '${reloadPathFor(workDir)}.result';

  /// Makes sure the setuid copy of the helper is installed and up to date.
  ///
  /// Returns `true` if an administrator prompt was needed (first install or
  /// upgrade), `false` if the existing installed helper was already valid.
  Future<bool> ensureInstalled(String appSupportDir) async {
    final bundled = await resolveBundledHelperPath();
    final target = installedHelperPath(appSupportDir);
    await Directory(_parent(target)).create(recursive: true);

    if (await _isInstalledValid(target, bundled)) {
      return false;
    }

    // Copy as the current user (owned by 501), then elevate ownership+mode.
    final tmpTarget = '$target.new';
    await File(bundled).copy(tmpTarget);
    await _runProcess('chmod', ['755', tmpTarget]);

    // Single one-line shell command — multi-line scripts through `do shell
    // script` behaved unreliably on this host, a one-liner does not.
    final command =
        '/bin/mv -f ${_quote(tmpTarget)} ${_quote(target)} && '
        '/usr/sbin/chown root:wheel ${_quote(target)} && '
        '/bin/chmod 4755 ${_quote(target)}';
    final result = await _runWithAdmin(command);
    if (result.exitCode != 0) {
      throw Exception(_describeFailure(result.stderr));
    }

    if (!await _isInstalledValid(target, bundled)) {
      throw Exception('TUN 助手授权后仍未获得 setuid 权限，请重试');
    }
    return true;
  }

  /// 校验一个路径上的文件是否是我们期望的 setuid-root 助手。
  ///
  /// 必须同时满足：**常规文件**（不是符号链接——否则攻击者可以把它换成指向
  /// 别的可执行文件的链接）、uid 0、gid 0（wheel）、带 setuid 位。macOS 的
  /// `stat` 默认不跟随符号链接（lstat 语义），所以 `%HT` 能如实报告
  /// `Symbolic Link`。
  Future<bool> _isInstalledValid(String target, String bundled) async {
    if (!await _isSetuidRootRegularFile(target)) return false;
    // mtime 会被拷贝、备份工具改写，不能作为「需要重新授权」的依据。
    // 只比较内容摘要：升级包里的二进制变了才重新安装并请求授权。
    try {
      final installedDigest = await _digestFor(target);
      final bundledDigest = await _digestFor(bundled);
      return installedDigest == bundledDigest;
    } catch (_) {
      return false;
    }
  }

  /// 校验已安装助手与随包二进制是否一致（供 AppController 在崩溃重启前
  /// 判断能否直接复用，不触发授权）。
  Future<bool> isInstalledHelperValid(String appSupportDir) async {
    try {
      final bundled = await resolveBundledHelperPath();
      return _isInstalledValid(installedHelperPath(appSupportDir), bundled);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _isSetuidRootRegularFile(String target) async {
    final stat = await _stat(target);
    if (stat.exitCode != 0) return false;
    return parseSetuidRootStat('${stat.stdout}');
  }

  /// 解析 macOS `stat -f '%HT|%u|%g|%p'` 的输出。
  ///
  /// `%p` 是八进制字符串（例如 104755）。Dart 的 int.tryParse 默认十进制，
  /// 必须显式 radix: 8，否则 104755 会被解析成完全不同的位图。
  static bool parseSetuidRootStat(String raw) {
    final fields = raw.trim().split('|');
    if (fields.length < 4) return false;
    final type = fields[0].trim();
    final uid = fields[1].trim();
    final gid = fields[2].trim();
    final modeOctal = int.tryParse(fields[3].trim(), radix: 8) ?? 0;
    // macOS stat reports the full mode including file-type bits (e.g.
    // 104755). The low 12 bits carry the permission + setuid/setgid bits.
    final perms = modeOctal & 0xFFF;
    final hasSetuid = (perms & 0x800) != 0;
    // 拒绝符号链接：只接受常规文件。
    if (type != 'Regular File') return false;
    return uid == '0' && gid == '0' && hasSetuid;
  }

  /// 准备特权工作目录：拒绝符号链接，创建后收紧到仅属主可访问。
  Future<void> _preparePrivilegedDir(String dir) async {
    final existing = FileSystemEntity.typeSync(dir, followLinks: false);
    if (existing == FileSystemEntityType.link) {
      throw Exception('特权工作目录是符号链接，拒绝使用: $dir');
    }
    await Directory(dir).create(recursive: true);
    await _runProcess('chmod', ['700', dir]);
  }

  /// Writes the TUN config and starts the setuid helper as the current user.
  ///
  /// The helper's effective uid is 0 so utun creation succeeds; no second
  /// admin prompt appears here because it is already setuid.
  Future<String> start({
    required String workDir,
    required String configJson,
  }) async {
    // 只允许运行已安装的 setuid 助手。回退到随包的未提权二进制在 macOS 上
    // 根本创建不了 utun，却会把「权限不足」伪装成普通启动失败；更危险的是
    // 若有人把安装路径换成非 setuid 或符号链接文件，这里必须拒绝而不是
    // 静默执行。
    final installed = _installedForStart;
    if (installed == null || installed.isEmpty) {
      throw Exception('TUN 助手尚未安装，请重试（需要管理员授权）');
    }
    if (!await _isSetuidRootRegularFile(installed)) {
      throw Exception('TUN 助手校验失败：不是 setuid-root 常规文件，请重新安装');
    }

    final privDir = privilegedDir(workDir);
    await _preparePrivilegedDir(privDir);

    final configPath = configPathFor(workDir);
    final logPath = logPathFor(workDir);
    final pidPath = pidPathFor(workDir);
    final readyPath = readyPathFor(workDir);
    final errPath = errPathFor(workDir);
    final reloadPath = reloadPathFor(workDir);

    // 上次崩溃可能留下失效的 pid / ready / err / reload 文件；不清理会让
    // 新进程还没写自己的状态时被误判成「已就绪」或「已退出」。
    for (final path in [
      pidPath,
      readyPath,
      errPath,
      reloadPath,
      reloadResultPathFor(workDir),
    ]) {
      await _deleteIfExists(path);
    }

    await _writeFileAtomic(configPath, configJson);

    final sink = File(logPath).openWrite();
    final process = await Process.start(
      installed,
      [
        '-config',
        configPath,
        '-workdir',
        privDir,
        // 父进程监视：GUI 崩溃/被强杀时子进程会自行退出，避免留下一个
        // 持有 utun 与控制端口的 root 孤儿进程。
        '-parent-pid',
        '$pid',
        '-pid-file',
        pidPath,
        '-ready-file',
        readyPath,
        '-err-file',
        errPath,
        '-reload-file',
        reloadPath,
      ],
      workingDirectory: privDir,
      environment: {'HOME': Platform.environment['HOME'] ?? privDir},
    );
    // Stream child output into the log file without blocking.
    process.stdout.listen(sink.add);
    process.stderr.listen(sink.add);
    _active = process;
    _logSink = sink;

    await _waitForReady(workDir);
    return logPath;
  }

  /// 通过 `.reload` 哨兵让已运行的助手原地热重载，不重新授权。
  ///
  /// 助手已经退出时抛出包含「已退出」的异常，调用方据此决定是否直接复用
  /// 有效的已装助手重新拉起。
  Future<void> reload({
    required String workDir,
    required String configJson,
  }) async {
    final helperPid = await _readPid(workDir);
    if (helperPid == null || !_isProcessAlive(helperPid)) {
      throw Exception('TUN 助手已退出，需要重新拉起');
    }

    final resultPath = reloadResultPathFor(workDir);
    final reloadPath = reloadPathFor(workDir);
    await _deleteIfExists(resultPath);
    await _writeFileAtomic(configPathFor(workDir), configJson);
    await _deleteIfExists(reloadPath);
    await _writeFileAtomic(reloadPath, 'reload');

    final deadline = DateTime.now().add(reloadTimeout);
    while (DateTime.now().isBefore(deadline)) {
      final resultFile = File(resultPath);
      if (await resultFile.exists()) {
        final text = (await resultFile.readAsString()).trim();
        await _deleteIfExists(resultPath);
        if (text == 'ok') return;
        if (text.startsWith('err:')) {
          final message = text.substring(4).trim();
          throw Exception(message.isEmpty ? 'TUN 助手热重载失败' : message);
        }
        throw Exception('TUN 助手热重载返回未知结果: $text');
      }
      if (!await File(pidPathFor(workDir)).exists() ||
          !_isProcessAlive(helperPid)) {
        throw Exception('TUN 助手在热重载过程中已退出');
      }
      await Future<void>.delayed(pollInterval);
    }
    await _deleteIfExists(reloadPath);
    throw Exception('等待 TUN 助手热重载超时');
  }

  Process? _active;
  IOSink? _logSink;
  String? _installedForStart;

  /// Remembers the installed helper path so [start] can use it directly.
  set installedHelper(String path) => _installedForStart = path;

  /// Stops the running helper. The process's real uid is still 501, so a
  /// plain `kill` is permitted without another admin prompt.
  Future<void> stop(String workDir) async {
    // 兼容旧版本的 pid 位置（直接放在 runtime 根目录），避免升级后旧助手
    // 变成无人回收的 root 孤儿进程。
    for (final pidPath in _pidPathCandidates(workDir)) {
      final pidFile = File(pidPath);
      if (!await pidFile.exists()) continue;
      final pid = int.tryParse((await pidFile.readAsString()).trim());
      if (pid != null && pid > 0) {
        await _runProcess('kill', ['-TERM', '$pid']);
        for (var i = 0; i < 20; i++) {
          final alive = await _runProcess('kill', ['-0', '$pid']);
          if (alive.exitCode != 0) break;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        await _runProcess('kill', ['-KILL', '$pid']);
      }
      await pidFile.delete().catchError((_) => pidFile);
    }
    await _active?.exitCode.timeout(
      const Duration(seconds: 2),
      onTimeout: () => -1,
    );
    _active = null;
    await _logSink?.flush();
    await _logSink?.close();
    _logSink = null;
    await _cleanupControlFiles(workDir);
  }

  List<String> _pidPathCandidates(String workDir) => [
        pidPathFor(workDir),
        _join(workDir, 'tun-helper.pid'),
      ];

  Future<bool> isRunning(String workDir) async {
    for (final pidPath in _pidPathCandidates(workDir)) {
      final pidFile = File(pidPath);
      if (!await pidFile.exists()) continue;
      final pid = int.tryParse((await pidFile.readAsString()).trim());
      if (pid == null || pid <= 0) continue;
      if (_isProcessAlive(pid)) return true;
    }
    return false;
  }

  Future<String> readLogTail(String workDir, {int lines = 120}) async {
    final logPath = logPathFor(workDir);
    if (!await File(logPath).exists()) return '';
    final result = await Process.run('tail', ['-n', '$lines', logPath]);
    return result.exitCode == 0 ? '${result.stdout}' : '';
  }

  Future<void> _waitForReady(String workDir) async {
    final deadline = DateTime.now().add(readyTimeout);
    while (DateTime.now().isBefore(deadline)) {
      if (await File(readyPathFor(workDir)).exists()) return;
      final errFile = File(errPathFor(workDir));
      if (await errFile.exists()) {
        final message = (await errFile.readAsString()).trim();
        throw Exception(message.isEmpty ? 'TUN 助手启动失败' : message);
      }
      final helperPid = await _readPid(workDir);
      if (helperPid != null && !_isProcessAlive(helperPid)) {
        final tail = await readLogTail(workDir, lines: 20);
        throw Exception(tail.isEmpty ? 'TUN 助手启动后立即退出' : tail);
      }
      await Future<void>.delayed(pollInterval);
    }
    final tail = await readLogTail(workDir, lines: 20);
    throw Exception(tail.isEmpty ? '等待 TUN 助手就绪超时' : '等待 TUN 助手就绪超时：$tail');
  }

  Future<void> _cleanupControlFiles(String workDir) async {
    for (final path in [
      readyPathFor(workDir),
      errPathFor(workDir),
      reloadPathFor(workDir),
      reloadResultPathFor(workDir),
    ]) {
      await _deleteIfExists(path);
    }
  }

  Future<int?> _readPid(String workDir) async {
    final file = File(pidPathFor(workDir));
    if (!await file.exists()) return null;
    final value = int.tryParse((await file.readAsString()).trim());
    return value != null && value > 0 ? value : null;
  }

  bool _isProcessAlive(int pid) {
    final injected = _processAliveProbe;
    if (injected != null) return injected(pid);
    return _defaultProcessAlive(pid);
  }

  bool _defaultProcessAlive(int pid) {
    try {
      final result = Process.runSync('kill', ['-0', '$pid']);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<ProcessResult> _runProcess(
    String executable,
    List<String> arguments,
  ) {
    final injected = _processRunner;
    if (injected != null) return injected(executable, arguments);
    return Process.run(executable, arguments);
  }

  Future<ProcessResult> _stat(String path) {
    final injected = _statRunner;
    if (injected != null) return injected(path);
    return Process.run('stat', ['-f', '%HT|%u|%g|%p', path]);
  }

  Future<String> _digestFor(String path) async {
    final injected = _fileDigest;
    if (injected != null) return injected(path);
    final bytes = await File(path).readAsBytes();
    return sha256.convert(bytes).toString();
  }

  Future<void> _writeFileAtomic(String path, String content) async {
    final tmp = File('$path.${DateTime.now().microsecondsSinceEpoch}.tmp');
    try {
      await tmp.writeAsString(content, flush: true);
      final target = File(path);
      if (await target.exists()) await target.delete();
      await tmp.rename(path);
      final chmod = await _runProcess('chmod', ['600', path]);
      if (chmod.exitCode != 0) {
        throw Exception('设置 TUN 配置文件权限失败: ${chmod.stderr}');
      }
    } catch (_) {
      if (await tmp.exists()) {
        try {
          await tmp.delete();
        } catch (_) {
          // 清理失败不掩盖原始错误。
        }
      }
      rethrow;
    }
  }

  Future<void> _deleteIfExists(String path) async {
    final file = File(path);
    if (!await file.exists()) return;
    try {
      await file.delete();
    } catch (_) {
      // 助手可能正持有该文件；清理失败不阻断启动 / 停止。
    }
  }

  Future<ProcessResult> _runWithAdmin(String shellCommand) {
    final injected = _adminRunner;
    if (injected != null) return injected(shellCommand);
    final encoded = base64.encode(utf8.encode(shellCommand));
    final appleScript =
        'do shell script "echo $encoded | /usr/bin/base64 -D | /bin/bash" '
        'with administrator privileges';
    return Process.run('osascript', ['-e', appleScript]);
  }

  String _quote(String value) => "'${value.replaceAll("'", "'\"'\"'")}'";

  String _describeFailure(String raw) {
    final text = raw.trim();
    if (text.toLowerCase().contains('user canceled') ||
        text.contains('已取消') ||
        text.toLowerCase().contains('cancelled')) {
      return '已取消管理员授权，TUN 模式未开启';
    }
    return text.isEmpty ? '管理员授权失败' : text;
  }
}
