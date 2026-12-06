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

  String configPathFor(String workDir) => _join(workDir, 'tun-config.json');
  String logPathFor(String workDir) => _join(workDir, 'tun-helper.log');
  String pidPathFor(String workDir) => _join(workDir, 'tun-helper.pid');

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

  Future<bool> _isInstalledValid(String target, String bundled) async {
    final stat = await Process.run('stat', ['-f', '%u:%g:%p', target]);
    if (stat.exitCode != 0) return false;
    // uid 0 (root), group 0 (wheel), setuid bit present.
    final fields = '${stat.stdout}'.trim().split(':');
    if (fields.length < 3) return false;
    final uid = fields[0];
    final gid = fields[1];
    final modeOctal = int.tryParse(fields[2]) ?? 0;
    // macOS stat reports the full mode including file-type bits (e.g.
    // 104755). The low 12 bits carry the permission + setuid/setgid bits.
    final perms = modeOctal & 0xFFF;
    final hasSetuid = (perms & 0x800) != 0;
    if (uid != '0' || gid != '0' || !hasSetuid) return false;

    // Refresh when the bundled binary is newer than the installed copy.
    final installedMtime = await File(target).lastModified();
    final bundledMtime = await File(bundled).lastModified();
    return !bundledMtime.isAfter(installedMtime);
  }

  /// Writes the TUN config and starts the setuid helper as the current user.
  ///
  /// The helper's effective uid is 0 so utun creation succeeds; no second
  /// admin prompt appears here because it is already setuid.
  Future<String> start({
    required String workDir,
    required String configJson,
  }) async {
    final helper = await resolveBundledHelperPath();
    final installed = _installedForStart;
    await Directory(workDir).create(recursive: true);

    final configPath = configPathFor(workDir);
    final logPath = logPathFor(workDir);
    final pidPath = pidPathFor(workDir);
    await File(configPath).writeAsString(configJson);

    final sink = File(logPath).openWrite();
    final process = await Process.start(
      installed ?? helper,
      ['-config', configPath, '-workdir', workDir],
      workingDirectory: workDir,
      environment: {'HOME': Platform.environment['HOME'] ?? workDir},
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
    final pidPath = pidPathFor(workDir);
    final pidFile = File(pidPath);
    if (await pidFile.exists()) {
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

  Future<bool> isRunning(String workDir) async {
    final pidPath = pidPathFor(workDir);
    final pidFile = File(pidPath);
    if (!await pidFile.exists()) return false;
    final pid = int.tryParse((await pidFile.readAsString()).trim());
    if (pid == null || pid <= 0) return false;
    final probe = await Process.run('kill', ['-0', '$pid']);
    return probe.exitCode == 0;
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
