import 'dart:convert';
import 'dart:io';

import '../models/deploy_settings.dart';

/// OpenWrt 上 sing-box 服务的状态。
enum OpenWrtServiceState { running, stopped, unknown }

/// 根据 /etc/init.d/serviceName status 的输出推断服务状态。
///
/// 暴露为顶层辅助函数，便于 UI 与测试直接复用。
OpenWrtServiceState parseOpenWrtServiceState(String output) {
  final text = output.toLowerCase();
  if (text.contains('not running') ||
      text.contains('stopped') ||
      text.contains('inactive') ||
      text.contains('dead')) {
    return OpenWrtServiceState.stopped;
  }
  if (text.contains('running') ||
      text.contains('active') ||
      text.contains('started') ||
      RegExp(r'\bpid\s+\d+').hasMatch(text)) {
    return OpenWrtServiceState.running;
  }
  return OpenWrtServiceState.unknown;
}

/// 一次远程操作的结果。stdout/stderr 只反映命令的真实输出，不含密码或配置正文。
class DeployResult {
  const DeployResult({
    required this.success,
    required this.stdout,
    required this.stderr,
    this.exitCode,
  });

  final bool success;
  final String stdout;
  final String stderr;
  final int? exitCode;
}

/// 可注入的进程执行器，用于测试时替换真实的 ssh 调用。
///
/// [environment] 是要覆盖/追加的环境变量；调用方只传 stdin 时保持向后兼容。
abstract class ProcessRunner {
  Future<ProcessResult> run(
    String executable,
    List<String> args, {
    String? stdin,
    Map<String, String>? environment,
  });
}

/// 基于 dart:io 的真实进程执行器。
///
/// 当 [stdin] 非空时使用 [Process.start] 把内容写入标准输入后关闭，
/// 避免通过命令行参数传递配置正文或密码。环境变量会与当前进程环境合并，
/// 以免丢失 PATH 等系统变量。
class SystemProcessRunner implements ProcessRunner {
  const SystemProcessRunner();

  @override
  Future<ProcessResult> run(
    String executable,
    List<String> args, {
    String? stdin,
    Map<String, String>? environment,
  }) async {
    final merged = environment == null
        ? null
        : <String, String>{...Platform.environment, ...environment};
    if (stdin == null) {
      return Process.run(executable, args, environment: merged);
    }
    final process = await Process.start(executable, args, environment: merged);
    final stdoutFuture = utf8.decodeStream(process.stdout);
    final stderrFuture = utf8.decodeStream(process.stderr);
    process.stdin.write(stdin);
    await process.stdin.close();
    final stdoutText = await stdoutFuture;
    final stderrText = await stderrFuture;
    final code = await process.exitCode;
    return ProcessResult(process.pid, code, stdoutText, stderrText);
  }
}

enum _TransportKind { sshpass, askpass, plainSsh }

class _TransportInfo {
  const _TransportInfo(this.kind, {this.hint});

  final _TransportKind kind;
  final String? hint;
}

/// Windows 下 SSH_ASKPASS 方案的临时脚本。
///
/// 脚本内容固定为 @echo off + echo %MERDIAN_SSH_PASSWORD%，
/// 密码只通过环境变量传入，绝不写入脚本文件。
class _AskPassSession {
  _AskPassSession._(this._directory, this.scriptPath);

  final Directory _directory;
  final String scriptPath;

  static Future<_AskPassSession> create() async {
    final directory = await Directory.systemTemp.createTemp('merdian_askpass_');
    final scriptPath =
        '${directory.path}${Platform.pathSeparator}askpass.cmd';
    await File(scriptPath).writeAsString(
          '@echo off\necho %MERDIAN_SSH_PASSWORD%\n',
        );
    return _AskPassSession._(directory, scriptPath);
  }

  Map<String, String> environmentFor(String password) => <String, String>{
        'MERDIAN_SSH_PASSWORD': password,
        'SSH_ASKPASS': scriptPath,
        'SSH_ASKPASS_REQUIRE': 'force',
        'DISPLAY': ':0',
      };

  Future<void> dispose() async {
    try {
      await _directory.delete(recursive: true);
    } catch (_) {
      // 临时目录清理失败不影响部署结果。
    }
  }
}

/// 把生成的 sing-box 配置推送到局域网 OpenWrt 路由器并管理远程服务。
class OpenWrtDeployer {
  OpenWrtDeployer({
    required this.settings,
    ProcessRunner? runner,
    this.workDir,
  }) : runner = runner ?? const SystemProcessRunner();

  final OpenWrtDeploySettings settings;
  final ProcessRunner runner;
  final String? workDir;

  /// 允许通过 [controlService] 执行的服务动作白名单。
  static const Set<String> allowedServiceActions = <String>{
    'start',
    'stop',
    'restart',
    'enable',
    'disable',
  };

  _TransportInfo? _cachedTransport;

  /// 描述当前使用的密码注入方式，绝不返回真实密码。
  String describeTransport() {
    if (settings.password.isEmpty) {
      return '普通 SSH（密钥认证，不注入密码）';
    }
    if (Platform.isWindows) {
      return 'Windows SSH_ASKPASS：临时 .cmd 仅回显环境变量 MERDIAN_SSH_PASSWORD，'
          '密码不写入脚本、命令行或日志';
    }
    return 'sshpass -p <密码> ssh（macOS/Linux）；未安装时退回普通 SSH（密钥认证）';
  }

  Future<DeployResult> checkConnection() {
    return _runRemote(remoteCommand: 'echo ok', label: '连接检查');
  }

  /// 部署页「连通性测试」入口；与 [checkConnection] 等价，命名对齐 UI。
  Future<DeployResult> testConnection() => checkConnection();

  /// 把配置内容写到远端，内容通过 stdin 传递，不出现在命令行中。
  Future<DeployResult> pushConfig(String configJson) {
    final path = settings.remoteConfigPath;
    final command =
        'test -d \$(dirname "$path") || mkdir -p \$(dirname "$path"); cat > "$path"';
    return _runRemote(
      remoteCommand: command,
      stdin: configJson,
      label: '推送配置',
    );
  }

  /// 控制远程 init.d 服务；仅接受白名单动作，防止命令注入。
  Future<DeployResult> controlService(String action) async {
    final normalized = action.trim().toLowerCase();
    if (!allowedServiceActions.contains(normalized)) {
      return DeployResult(
        success: false,
        stdout: '',
        stderr: '不支持的服务操作：$action（仅允许 start/stop/restart/enable/disable）',
      );
    }
    return _runRemote(
      remoteCommand: '/etc/init.d/${settings.serviceName} $normalized',
      label: '服务控制',
    );
  }

  Future<DeployResult> serviceStatus() {
    return _runRemote(
      remoteCommand: '/etc/init.d/${settings.serviceName} status',
      label: '查询服务状态',
    );
  }

  /// 读取路由器端最近 [lines] 行 sing-box 日志。
  ///
  /// OpenWrt 默认用 `logread`；不支持的固件返回失败，由 UI 决定是否展示。
  /// 命令只包含固定参数与白名单服务名，日志正文原样返回，不写入本地。
  Future<DeployResult> recentLogs({int lines = 20}) {
    final safeLines = lines.clamp(1, 200);
    return _runRemote(
      remoteCommand: 'logread -e sing-box | tail -n $safeLines',
      label: '读取内核日志',
    );
  }

  /// 解析后的服务状态，供部署结果卡片展示。
  Future<OpenWrtServiceState> serviceState() async {
    final result = await serviceStatus();
    return parseOpenWrtServiceState('${result.stdout}\n${result.stderr}');
  }

  /// 一键部署：备份旧配置 -> 推送 -> 校验 JSON -> 重启服务。
  ///
  /// [autoBackup] 为 false 时跳过备份阶段（用户显式关闭「推送前自动备份」）。
  /// 备份文件名带时间戳，避免覆盖已有的 .bak 备份。
  /// 任一步失败立即返回，并在 stderr 前附加中文阶段说明。
  Future<DeployResult> deployAndStart(
    String configJson, {
    bool autoBackup = true,
  }) async {
    final path = settings.remoteConfigPath;
    final stamp = _timestampTag(DateTime.now());
    final backupPath = '$path.bak-$stamp';

    if (autoBackup) {
      final backup = await _runRemote(
        remoteCommand:
            'if [ -f "$path" ]; then cp -f "$path" "$backupPath"; fi',
        label: '备份旧配置',
      );
      if (!backup.success) {
        return _withHint(backup, '备份旧配置失败');
      }
    }

    final push = await pushConfig(configJson);
    if (!push.success) {
      return _withHint(push, '推送配置失败');
    }

    final validate = await _runRemote(
      remoteCommand: 'python3 -m json.tool "$path" >/dev/null',
      label: '校验配置',
    );
    if (!validate.success) {
      return _withHint(validate, '配置校验失败，已保留备份 $backupPath');
    }

    final restart = await controlService('restart');
    if (!restart.success) {
      return _withHint(restart, '配置已写入并通过校验，但服务重启失败');
    }
    return restart;
  }

  /// 生成 YYYYMMDD-HHMMSS 形式的本地时间标签。
  String _timestampTag(DateTime value) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${value.year}${two(value.month)}${two(value.day)}-'
        '${two(value.hour)}${two(value.minute)}${two(value.second)}';
  }

  DeployResult _withHint(DeployResult source, String hint) {
    return DeployResult(
      success: false,
      stdout: source.stdout,
      stderr: '$hint：${source.stderr}',
      exitCode: source.exitCode,
    );
  }

  Future<_TransportInfo> _detectTransport() async {
    final cached = _cachedTransport;
    if (cached != null) return cached;

    late final _TransportInfo info;
    if (settings.password.isEmpty) {
      info = const _TransportInfo(_TransportKind.plainSsh);
    } else if (Platform.isWindows) {
      // 实测 Windows OpenSSH 可用 SSH_ASKPASS，无需额外安装 plink/sshpass。
      info = const _TransportInfo(_TransportKind.askpass);
    } else {
      final exists = await _checkTool('which', 'sshpass');
      if (exists) {
        info = const _TransportInfo(_TransportKind.sshpass);
      } else {
        info = const _TransportInfo(
          _TransportKind.plainSsh,
          hint: '未检测到 sshpass，已退回普通 SSH（假设已配置密钥；如需密码认证请安装 sshpass）',
        );
      }
    }
    _cachedTransport = info;
    return info;
  }

  Future<bool> _checkTool(String checker, String tool) async {
    try {
      final result = await runner.run(checker, <String>[tool]);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  List<String> _sshArgs(String remoteCommand, {required bool batchMode}) {
    return <String>[
      '-p',
      '${settings.port}',
      '-o',
      'StrictHostKeyChecking=no',
      '-o',
      'ConnectTimeout=${settings.timeoutSeconds}',
      if (batchMode) ...const <String>['-o', 'BatchMode=yes'],
      settings.sshTarget,
      remoteCommand,
    ];
  }

  ({String executable, List<String> args}) _buildCommand(
    _TransportInfo transport,
    String remoteCommand,
  ) {
    switch (transport.kind) {
      case _TransportKind.sshpass:
        return (
          executable: 'sshpass',
          args: <String>[
            '-p',
            settings.password,
            'ssh',
            ..._sshArgs(remoteCommand, batchMode: false),
          ],
        );
      case _TransportKind.askpass:
        // 不启用 BatchMode：让 ssh 弹出 askpass 提示并由临时脚本回显密码。
        return (
          executable: 'ssh',
          args: _sshArgs(remoteCommand, batchMode: false),
        );
      case _TransportKind.plainSsh:
        return (
          executable: 'ssh',
          args: _sshArgs(remoteCommand, batchMode: true),
        );
    }
  }

  /// 对异常文本做脱敏，避免密码或配置正文通过错误信息泄漏。
  String _safeError(Object error, String? secret) {
    var text = error.toString();
    if (settings.password.isNotEmpty) {
      text = text.replaceAll(settings.password, '<已隐藏>');
    }
    if (secret != null && secret.isNotEmpty) {
      text = text.replaceAll(secret, '<配置内容已隐藏>');
    }
    return text;
  }

  Future<DeployResult> _runRemote({
    required String remoteCommand,
    String? stdin,
    String label = '远程命令',
  }) async {
    final transport = await _detectTransport();
    final command = _buildCommand(transport, remoteCommand);
    _AskPassSession? session;
    Map<String, String>? environment;
    try {
      if (transport.kind == _TransportKind.askpass) {
        session = await _AskPassSession.create();
        environment = session.environmentFor(settings.password);
      }
      final processResult = await runner.run(
        command.executable,
        command.args,
        stdin: stdin,
        environment: environment,
      );
      final stdout = processResult.stdout is String
          ? processResult.stdout as String
          : processResult.stdout.toString();
      final rawStderr = processResult.stderr is String
          ? processResult.stderr as String
          : processResult.stderr.toString();
      final ok = processResult.exitCode == 0;
      final stderr = !ok && transport.hint != null
          ? '${transport.hint}\n$rawStderr'
          : rawStderr;
      return DeployResult(
        success: ok,
        stdout: stdout,
        stderr: stderr,
        exitCode: processResult.exitCode,
      );
    } catch (error) {
      final hint = transport.hint != null ? '\n${transport.hint}' : '';
      return DeployResult(
        success: false,
        stdout: '',
        stderr: '$label执行失败：${_safeError(error, stdin)}$hint',
      );
    } finally {
      await session?.dispose();
    }
  }
}
