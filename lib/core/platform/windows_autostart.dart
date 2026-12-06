import 'dart:io';

/// `reg` 命令执行器；测试注入替身，避免真的改动注册表。
typedef WindowsAutostartRunner = Future<ProcessResult> Function(
  String executable,
  List<String> args,
);

/// Windows 开机自启动（HKCU Run 项）的纯 Dart 实现。
///
/// 只写当前用户 (`HKCU`) 的 `Run` 键，不需要管理员权限，也不会影响
/// 其他用户。非 Windows 宿主上一律 no-op：Linux/macOS 有各自的启动项
/// 机制，桌面端目前只在 Windows 暴露这个开关。
class WindowsAutostart {
  WindowsAutostart({
    WindowsAutostartRunner? runner,
    bool? debugIsWindows,
  })  : _runner = runner ?? _defaultRunner,
        _isWindows = debugIsWindows ?? Platform.isWindows;

  static const String registryKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const String valueName = 'Meridian';

  final WindowsAutostartRunner _runner;
  final bool _isWindows;

  bool get isSupported => _isWindows;

  /// 开启时写入带引号的可执行文件路径，关闭时删除该值。
  ///
  /// 返回 false 表示当前平台不支持或 `reg` 执行失败。调用方不应把
  /// 返回值当作设置是否保存的依据——开关状态本身仍写入 settings.json。
  Future<bool> setEnabled(bool enabled, {String? executablePath}) async {
    if (!_isWindows) return false;
    final exe = (executablePath ?? '').trim().isNotEmpty
        ? executablePath!.trim()
        : Platform.resolvedExecutable;
    try {
      if (enabled) {
        final result = await _runner('reg', <String>[
          'add',
          registryKey,
          '/v',
          valueName,
          '/t',
          'REG_SZ',
          '/d',
          '"$exe"',
          '/f',
        ]);
        return result.exitCode == 0;
      }
      final result = await _runner('reg', <String>[
        'delete',
        registryKey,
        '/v',
        valueName,
        '/f',
      ]);
      // 值不存在时 reg 也返回非 0，但对「关闭自启」来说结果一致。
      return result.exitCode == 0 ||
          '${result.stderr}'.toLowerCase().contains('unable to find');
    } catch (_) {
      return false;
    }
  }

  /// 读取当前登记的命令；未登记或读取失败返回 null。
  Future<String?> registeredCommand() async {
    if (!_isWindows) return null;
    try {
      final result = await _runner('reg', <String>[
        'query',
        registryKey,
        '/v',
        valueName,
      ]);
      if (result.exitCode != 0) return null;
      final text = '${result.stdout}';
      final match = RegExp(
        RegExp.escape(valueName) + r'\s+REG_SZ\s+(.+)$',
        multiLine: true,
      ).firstMatch(text);
      final value = match?.group(1)?.trim();
      if (value == null || value.isEmpty) return null;
      return value.replaceAll('"', '');
    } catch (_) {
      return null;
    }
  }

  static Future<ProcessResult> _defaultRunner(
    String executable,
    List<String> args,
  ) {
    return Process.run(executable, args);
  }
}
