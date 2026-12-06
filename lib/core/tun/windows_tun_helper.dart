import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Result of asking the Windows shell to launch the elevated helper.
class WindowsTunLaunchResult {
  const WindowsTunLaunchResult({required this.code, this.lastError = 0});

  /// Raw `ShellExecuteW` return value. Values greater than 32 mean success;
  /// everything else is either a shell error code or the legacy
  /// `SE_ERR_*` range.
  final int code;

  /// `GetLastError()` captured immediately after `ShellExecuteW`.
  final int lastError;

  bool get succeeded => code > 32;
}

/// Launches the helper through `ShellExecuteW`. Injectable so unit tests can
/// simulate both an accepted and a cancelled UAC prompt without showing one.
typedef WindowsTunLauncher =
    WindowsTunLaunchResult Function({
      required String executable,
      required List<String> arguments,
      required String workingDirectory,
    });

/// Returns whether the current process already has an elevated token.
typedef WindowsElevationProbe = bool Function();

/// Returns whether a PID is still running.
typedef WindowsProcessAliveProbe = bool Function(int pid);

/// Runs the TUN-capable sing-box core in a UAC-elevated helper process.
///
/// Windows only lets an elevated process create a WinTun adapter. When Meridian
/// itself is not running as Administrator, starting the tunnel with TUN enabled
/// must hand the work to `meridian-tun-helper.exe` through `ShellExecuteW`
/// (`runas`), which shows the UAC prompt. The GUI stays unprivileged and keeps
/// controlling the core through the Clash API.
///
/// The GUI cannot obtain a process handle for an elevated process launched by
/// the shell, so the helper is driven by files in a per-user runtime directory:
///
///   * `.ready` — helper wrote it after sing-box started successfully.
///   * `.err`   — helper wrote the startup error before exiting.
///   * `.pid`   — helper's PID, used to tell whether it is still alive.
///   * `.stop`  — GUI creates it; the helper stops sing-box and exits.
///   * `.reload` — GUI creates it after rewriting `tun-config.json`; the helper
///     reloads and writes `ok` / `err:<msg>` to `.reload.result`.
///
/// Stop and reload therefore never trigger a second UAC prompt.
class WindowsTunHelper {
  WindowsTunHelper({
    String? helperPath,
    WindowsTunLauncher? launcher,
    WindowsElevationProbe? elevationProbe,
    WindowsProcessAliveProbe? processAliveProbe,
    this.readyTimeout = const Duration(seconds: 15),
    this.stopTimeout = const Duration(seconds: 12),
    this.reloadTimeout = const Duration(seconds: 12),
    this.pollInterval = const Duration(milliseconds: 150),
  }) : _helperOverride = helperPath,
       _launcher = launcher,
       _elevationProbe = elevationProbe,
       _processAliveProbe = processAliveProbe;

  final String? _helperOverride;
  final WindowsTunLauncher? _launcher;
  final WindowsElevationProbe? _elevationProbe;
  final WindowsProcessAliveProbe? _processAliveProbe;

  /// How long [start] waits for the `.ready` file after the UAC prompt.
  final Duration readyTimeout;

  /// How long [stop] waits for the helper to remove its `.pid` file.
  final Duration stopTimeout;

  /// How long [reload] waits for `.reload.result`.
  final Duration reloadTimeout;

  /// Poll interval used by all wait loops.
  final Duration pollInterval;

  static const String helperFileName = 'meridian-tun-helper.exe';

  bool get isSupported => Platform.isWindows;

  /// Whether Meridian already runs elevated. An elevated GUI can create the
  /// WinTun adapter itself, so no helper (and no UAC prompt) is needed.
  bool isCurrentProcessElevated() {
    final probe = _elevationProbe;
    if (probe != null) return probe();
    return _defaultElevationCheck();
  }

  /// The helper shipped next to `Meridian.exe`, or `native/windows` in dev.
  Future<String> resolveBundledHelperPath() async {
    final override = _helperOverride;
    if (override != null && override.isNotEmpty) return override;

    final executable = Platform.resolvedExecutable;
    final candidates = <String>[
      _join(_parent(executable), helperFileName),
      _join(_join(Directory.current.path, 'native/windows'), helperFileName),
    ];
    for (final candidate in candidates) {
      if (await File(candidate).exists()) return candidate;
    }
    throw Exception(
      '找不到 Windows TUN 助手 ($helperFileName)，请先运行 '
      'scripts/build_core.sh windows 或重新安装 Meridian',
    );
  }

  /// 特权进程专用的工作目录，与普通 FFI 引擎的 `<base>/runtime` 分开。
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
  String stopPathFor(String workDir) =>
      _join(privilegedDir(workDir), 'tun-helper.stop');
  String reloadPathFor(String workDir) =>
      _join(privilegedDir(workDir), 'tun-helper.reload');
  String reloadResultPathFor(String workDir) =>
      '${reloadPathFor(workDir)}.result';

  /// Writes the TUN config and launches the helper through UAC.
  ///
  /// Throws with a clear Chinese message when the user cancels the prompt, and
  /// surfaces the helper's own startup error (via `.err` / log tail) otherwise.
  /// Returns the log file path.
  Future<String> start({
    required String workDir,
    required String configJson,
  }) async {
    final executable = await resolveBundledHelperPath();
    final privDir = privilegedDir(workDir);
    await Directory(privDir).create(recursive: true);

    // 上一次 GUI 崩溃可能留下一个仍在运行的提权助手，它会占着端口和网卡。
    if (await isRunning(workDir)) {
      await stop(workDir);
    }

    // 上一次助手崩溃可能留下一个已失效的 pid 文件；必须删掉，否则新助手
    // 还没来得及写自己的 pid 时，_waitForReady 会把旧 pid 当成「已退出」。
    await _deleteIfExists(pidPathFor(workDir));
    await _deleteIfExists(readyPathFor(workDir));
    await _deleteIfExists(errPathFor(workDir));
    await _deleteIfExists(stopPathFor(workDir));
    await _deleteIfExists(reloadPathFor(workDir));
    await _deleteIfExists(reloadResultPathFor(workDir));
    await _writeFileAtomic(configPathFor(workDir), configJson);

    final result = _launch(executable, [
      '-config',
      configPathFor(workDir),
      '-workdir',
      privDir,
      // 父进程监视：GUI 崩溃/被强杀时助手会自行退出，不留下持有 WinTun
      // 的提权孤儿进程。
      '-parent-pid',
      '$pid',
      '-pid-file',
      pidPathFor(workDir),
      '-ready-file',
      readyPathFor(workDir),
      '-err-file',
      errPathFor(workDir),
      '-log-file',
      logPathFor(workDir),
      '-stop-file',
      stopPathFor(workDir),
      '-reload-file',
      reloadPathFor(workDir),
    ], workingDirectory: privDir);

    if (!result.succeeded) {
      throw Exception(_describeLaunchFailure(result));
    }

    await _waitForReady(workDir);
    return logPathFor(workDir);
  }

  /// Applies a new config through the running helper — no extra UAC prompt.
  Future<void> reload({
    required String workDir,
    required String configJson,
  }) async {
    final helperPid = await _readPid(workDir);
    if (helperPid == null || !_isProcessAlive(helperPid)) {
      throw Exception('TUN 提权助手已退出，需要重新授权启动');
    }

    await _deleteIfExists(reloadResultPathFor(workDir));
    await _writeFileAtomic(configPathFor(workDir), configJson);
    await _writeFileAtomic(reloadPathFor(workDir), 'reload');

    final deadline = DateTime.now().add(reloadTimeout);
    while (DateTime.now().isBefore(deadline)) {
      final resultFile = File(reloadResultPathFor(workDir));
      if (await resultFile.exists()) {
        final text = (await resultFile.readAsString()).trim();
        await _deleteIfExists(reloadResultPathFor(workDir));
        if (text == 'ok') return;
        if (text.startsWith('err:')) {
          final message = text.substring(4).trim();
          throw Exception(message.isEmpty ? 'TUN 提权助手热重载失败' : message);
        }
        throw Exception('TUN 提权助手热重载返回未知结果: $text');
      }
      if (!await File(pidPathFor(workDir)).exists() ||
          !_isProcessAlive(helperPid)) {
        throw Exception('TUN 提权助手在热重载过程中退出');
      }
      await Future<void>.delayed(pollInterval);
    }
    await _deleteIfExists(reloadPathFor(workDir));
    throw Exception('等待 TUN 提权助手热重载超时');
  }

  /// Stops the helper through the `.stop` sentinel — no extra UAC prompt.
  Future<void> stop(String workDir) async {
    final helperPid = await _readPid(workDir);
    if (helperPid == null || !_isProcessAlive(helperPid)) {
      await _cleanupControlFiles(workDir);
      return;
    }

    await _writeFileAtomic(stopPathFor(workDir), 'stop');

    final deadline = DateTime.now().add(stopTimeout);
    while (DateTime.now().isBefore(deadline)) {
      // 助手收尾时会删掉 pid 文件，这比「PID 是否存活」更可靠（PID 可能被复用）。
      if (!await File(pidPathFor(workDir)).exists() ||
          !_isProcessAlive(helperPid)) {
        await _cleanupControlFiles(workDir);
        return;
      }
      await Future<void>.delayed(pollInterval);
    }
    throw Exception('等待 TUN 提权助手退出超时，请稍后重试或重启应用');
  }

  Future<bool> isRunning(String workDir) async {
    final helperPid = await _readPid(workDir);
    if (helperPid == null) return false;
    return _isProcessAlive(helperPid);
  }

  Future<String> readLogTail(String workDir, {int lines = 120}) async {
    final file = File(logPathFor(workDir));
    if (!await file.exists()) return '';
    try {
      final content = await file.readAsString();
      final all = content.split(RegExp(r'\r?\n'));
      while (all.isNotEmpty && all.last.isEmpty) {
        all.removeLast();
      }
      if (all.length <= lines) return all.join('\n');
      return all.sublist(all.length - lines).join('\n');
    } catch (_) {
      return '';
    }
  }

  Future<void> _waitForReady(String workDir) async {
    final deadline = DateTime.now().add(readyTimeout);
    while (DateTime.now().isBefore(deadline)) {
      if (await File(readyPathFor(workDir)).exists()) return;

      final errFile = File(errPathFor(workDir));
      if (await errFile.exists()) {
        final message = (await errFile.readAsString()).trim();
        throw Exception(message.isEmpty ? 'TUN 提权助手启动失败' : message);
      }

      // 助手可能在写 err 之前就被系统结束（例如杀软拦截）；PID 消失时立刻失败，
      // 不必等到超时。
      final helperPid = await _readPid(workDir);
      if (helperPid != null && !_isProcessAlive(helperPid)) {
        final tail = await readLogTail(workDir, lines: 20);
        throw Exception(
          tail.isEmpty ? 'TUN 提权助手启动后立即退出' : 'TUN 提权助手启动失败：$tail',
        );
      }
      await Future<void>.delayed(pollInterval);
    }
    final tail = await readLogTail(workDir, lines: 20);
    throw Exception(tail.isEmpty ? '等待 TUN 提权助手就绪超时' : '等待 TUN 提权助手就绪超时：$tail');
  }

  Future<void> _cleanupControlFiles(String workDir) async {
    for (final path in [
      stopPathFor(workDir),
      readyPathFor(workDir),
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
    final probe = _processAliveProbe;
    if (probe != null) return probe(pid);
    return _defaultProcessAlive(pid);
  }

  WindowsTunLaunchResult _launch(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
  }) {
    final launcher = _launcher;
    if (launcher != null) {
      return launcher(
        executable: executable,
        arguments: arguments,
        workingDirectory: workingDirectory,
      );
    }
    return _shellExecuteRunAs(
      executable: executable,
      arguments: arguments,
      workingDirectory: workingDirectory,
    );
  }

  String _describeLaunchFailure(WindowsTunLaunchResult result) {
    // 1223 = ERROR_CANCELLED（UAC 对话框点了「否」），5 = SE_ERR_ACCESSDENIED
    // （ShellExecute 的旧错误码，常见于用户拒绝提升）。
    if (result.lastError == 1223 || result.code == 5) {
      return '已取消 Windows 管理员（UAC）授权，TUN 模式未开启';
    }
    if (result.code == 2 || result.code == 3) {
      return '找不到 Windows TUN 助手可执行文件，请重新安装 Meridian';
    }
    return '启动 Windows TUN 助手失败'
        '（ShellExecuteW=${result.code}, GetLastError=${result.lastError}）';
  }

  Future<void> _writeFileAtomic(String path, String content) async {
    final tmp = File('$path.tmp');
    await tmp.writeAsString(content, flush: true);
    await tmp.rename(path);
  }

  Future<void> _deleteIfExists(String path) async {
    final file = File(path);
    if (await file.exists()) {
      try {
        await file.delete();
      } catch (_) {
        // 助手可能正持有该文件；清理失败不应阻断启动/停止流程。
      }
    }
  }

  String _join(String dir, String name) {
    final trimmed = dir.endsWith('\\') || dir.endsWith('/')
        ? dir.substring(0, dir.length - 1)
        : dir;
    return '$trimmed\\$name';
  }

  String _parent(String path) {
    final index = path.lastIndexOf(RegExp(r'[\\/]'));
    return index <= 0 ? path : path.substring(0, index);
  }
}

// ---------------------------------------------------------------------------
// Win32 bindings (dart:ffi)
// ---------------------------------------------------------------------------

typedef _BoolNative = ffi.Int32 Function();
typedef _BoolDart = int Function();

typedef _ShellExecuteWNative = ffi.IntPtr Function(
  ffi.IntPtr hwnd,
  ffi.Pointer<Utf16> operation,
  ffi.Pointer<Utf16> file,
  ffi.Pointer<Utf16> parameters,
  ffi.Pointer<Utf16> directory,
  ffi.Int32 showCmd,
);
typedef _ShellExecuteWDart = int Function(
  int hwnd,
  ffi.Pointer<Utf16> operation,
  ffi.Pointer<Utf16> file,
  ffi.Pointer<Utf16> parameters,
  ffi.Pointer<Utf16> directory,
  int showCmd,
);

typedef _GetLastErrorNative = ffi.Uint32 Function();
typedef _GetLastErrorDart = int Function();

typedef _OpenProcessNative = ffi.IntPtr Function(
  ffi.Uint32 desiredAccess,
  ffi.Int32 inheritHandle,
  ffi.Uint32 processId,
);
typedef _OpenProcessDart = int Function(int desiredAccess, int inheritHandle, int processId);

typedef _WaitForSingleObjectNative = ffi.Uint32 Function(
  ffi.IntPtr handle,
  ffi.Uint32 milliseconds,
);
typedef _WaitForSingleObjectDart = int Function(int handle, int milliseconds);

typedef _CloseHandleNative = ffi.Int32 Function(ffi.IntPtr handle);
typedef _CloseHandleDart = int Function(int handle);

class _WindowsApi {
  _WindowsApi()
    : _shell32 = ffi.DynamicLibrary.open('shell32.dll'),
      _kernel32 = ffi.DynamicLibrary.open('kernel32.dll') {
    isUserAnAdmin = _shell32.lookupFunction<_BoolNative, _BoolDart>(
      'IsUserAnAdmin',
    );
    shellExecuteW = _shell32.lookupFunction<
      _ShellExecuteWNative,
      _ShellExecuteWDart
    >('ShellExecuteW');
    getLastError = _kernel32.lookupFunction<_GetLastErrorNative, _GetLastErrorDart>(
      'GetLastError',
    );
    openProcess = _kernel32.lookupFunction<_OpenProcessNative, _OpenProcessDart>(
      'OpenProcess',
    );
    waitForSingleObject = _kernel32.lookupFunction<
      _WaitForSingleObjectNative,
      _WaitForSingleObjectDart
    >('WaitForSingleObject');
    closeHandle = _kernel32.lookupFunction<_CloseHandleNative, _CloseHandleDart>(
      'CloseHandle',
    );
  }

  final ffi.DynamicLibrary _shell32;
  final ffi.DynamicLibrary _kernel32;

  late final _BoolDart isUserAnAdmin;
  late final _ShellExecuteWDart shellExecuteW;
  late final _GetLastErrorDart getLastError;
  late final _OpenProcessDart openProcess;
  late final _WaitForSingleObjectDart waitForSingleObject;
  late final _CloseHandleDart closeHandle;
}

_WindowsApi? _windowsApi;

_WindowsApi get _api => _windowsApi ??= _WindowsApi();

bool _defaultElevationCheck() {
  if (!Platform.isWindows) return false;
  try {
    return _api.isUserAnAdmin() != 0;
  } catch (_) {
    // 无法加载 shell32 时保守地按非管理员处理：走 UAC 助手比静默失败安全。
    return false;
  }
}

bool _defaultProcessAlive(int processId) {
  if (!Platform.isWindows || processId <= 0) return false;
  const synchronize = 0x00100000;
  const queryLimitedInformation = 0x1000;
  final handle = _api.openProcess(
    synchronize | queryLimitedInformation,
    0,
    processId,
  );
  if (handle == 0) return false;
  try {
    // WAIT_TIMEOUT 表示进程仍在运行；WAIT_OBJECT_0 表示已退出。
    const waitTimeout = 0x102;
    return _api.waitForSingleObject(handle, 0) == waitTimeout;
  } finally {
    _api.closeHandle(handle);
  }
}

/// 通过 `ShellExecuteW` 以 `runas` 动词启动助手，`SW_HIDE` 避免黑框闪一下。
WindowsTunLaunchResult _shellExecuteRunAs({
  required String executable,
  required List<String> arguments,
  required String workingDirectory,
}) {
  final operation = 'runas'.toNativeUtf16();
  final file = executable.toNativeUtf16();
  final parameters = _quoteWindowsArguments(arguments).toNativeUtf16();
  final directory = workingDirectory.toNativeUtf16();
  try {
    final code = _api.shellExecuteW(
      0,
      operation,
      file,
      parameters,
      directory,
      0, // SW_HIDE
    );
    return WindowsTunLaunchResult(code: code, lastError: _api.getLastError());
  } finally {
    malloc.free(operation);
    malloc.free(file);
    malloc.free(parameters);
    malloc.free(directory);
  }
}

/// Quotes an argument list for `CommandLineToArgvW` parsing.
String _quoteWindowsArguments(List<String> arguments) =>
    arguments.map(_quoteWindowsArgument).join(' ');

String _quoteWindowsArgument(String value) {
  if (value.isEmpty) return '""';
  final needsQuotes = value.contains(RegExp(r'[\s"]'));
  if (!needsQuotes) return value;

  final buffer = StringBuffer('"');
  var backslashes = 0;
  for (final codeUnit in value.codeUnits) {
    if (codeUnit == 0x5C) {
      backslashes++;
      continue;
    }
    if (codeUnit == 0x22) {
      buffer.write('\\' * (backslashes * 2 + 1));
      buffer.write('"');
      backslashes = 0;
      continue;
    }
    if (backslashes > 0) {
      buffer.write('\\' * backslashes);
      backslashes = 0;
    }
    buffer.writeCharCode(codeUnit);
  }
  // 结尾的反斜杠会被当作转义引号，必须翻倍。
  if (backslashes > 0) buffer.write('\\' * (backslashes * 2));
  buffer.write('"');
  return buffer.toString();
}
