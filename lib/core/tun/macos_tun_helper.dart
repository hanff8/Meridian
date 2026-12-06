import 'dart:convert';
import 'dart:io';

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
  MacosTunHelper({String? helperPath}) : _helperOverride = helperPath;

  final String? _helperOverride;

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
    await Process.run('chmod', ['755', tmpTarget]);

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

    // Refresh when the bundled binary is newer than the installed copy.
    final installedMtime = await File(target).lastModified();
    final bundledMtime = await File(bundled).lastModified();
    return !bundledMtime.isAfter(installedMtime);
  }

  Future<bool> _isSetuidRootRegularFile(String target) async {
    final stat = await Process.run('stat', ['-f', '%HT|%u|%g|%p', target]);
    if (stat.exitCode != 0) return false;
    final fields = '${stat.stdout}'.trim().split('|');
    if (fields.length < 4) return false;
    final type = fields[0].trim();
    final uid = fields[1].trim();
    final gid = fields[2].trim();
    final modeOctal = int.tryParse(fields[3].trim()) ?? 0;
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
    await Process.run('chmod', ['700', dir]);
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
    await File(configPath).writeAsString(configJson);
    // 配置只含出站/入站参数，但仍是特权进程读取的内容；收紧到仅属主可读。
    await Process.run('chmod', ['600', configPath]);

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
      ],
      workingDirectory: privDir,
      environment: {'HOME': Platform.environment['HOME'] ?? privDir},
    );
    await File(pidPath).writeAsString('${process.pid}');
    // Stream child output into the log file without blocking.
    process.stdout.listen(sink.add);
    process.stderr.listen(sink.add);
    _active = process;
    _logSink = sink;

    // Give the core a moment to fail fast if utun cannot be created.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final exitCode = await process.exitCode.timeout(
      const Duration(milliseconds: 1),
      onTimeout: () => -1000,
    );
    if (exitCode != -1000 && exitCode != 0) {
      final tail = await readLogTail(workDir, lines: 20);
      throw Exception(tail.isEmpty ? 'TUN 内核启动即退出（code=$exitCode）' : tail);
    }
    return logPath;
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
        await Process.run('kill', ['-TERM', '$pid']);
        for (var i = 0; i < 20; i++) {
          final alive = await Process.run('kill', ['-0', '$pid']);
          if (alive.exitCode != 0) break;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        await Process.run('kill', ['-KILL', '$pid']);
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
      final probe = await Process.run('kill', ['-0', '$pid']);
      if (probe.exitCode == 0) return true;
    }
    return false;
  }

  Future<String> readLogTail(String workDir, {int lines = 120}) async {
    final logPath = logPathFor(workDir);
    if (!await File(logPath).exists()) return '';
    final result = await Process.run('tail', ['-n', '$lines', logPath]);
    return result.exitCode == 0 ? '${result.stdout}' : '';
  }

  Future<ProcessResult> _runWithAdmin(String shellCommand) {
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
