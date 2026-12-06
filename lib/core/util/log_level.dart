import 'log_text.dart';

/// 内核日志级别与严重度比较工具。
///
/// 与 sing-box `log.Level` 保持同一套级别体系：
/// `trace` < `debug` < `info` < `warn`/`warning` < `error` < `fatal` < `panic`。
/// 数值越大表示严重度越高；某条日志当且仅当其严重度 >= 配置阈值时才应输出。
enum CoreLogLevel {
  trace(0, 'trace', 'Trace'),
  debug(1, 'debug', 'Debug'),
  info(2, 'info', 'Info'),
  warn(3, 'warn', 'Warn'),
  error(4, 'error', 'Error'),
  fatal(5, 'fatal', 'Fatal'),
  panic(6, 'panic', 'Panic');

  const CoreLogLevel(this.severity, this.apiValue, this.label);

  /// 严重度顺序（越大越严重）。
  final int severity;

  /// 写入 sing-box 配置与 Clash API `/logs?level=...` 的规范小写值。
  final String apiValue;

  /// 界面展示用标签。
  final String label;

  /// 把任意日志级别字符串归一化为 [CoreLogLevel]。
  ///
  /// 支持 `warn`/`warning`、`err`/`error` 以及大小写与前后空白；
  /// 无法识别时回退到 [fallback]（默认 `info`）。
  static CoreLogLevel parse(
    String? raw, {
    CoreLogLevel fallback = CoreLogLevel.info,
  }) {
    final normalized = (raw ?? '').trim().toLowerCase();
    switch (normalized) {
      case 'trace':
        return CoreLogLevel.trace;
      case 'debug':
        return CoreLogLevel.debug;
      case 'info':
        return CoreLogLevel.info;
      case 'warn':
      case 'warning':
        return CoreLogLevel.warn;
      case 'error':
      case 'err':
        return CoreLogLevel.error;
      case 'fatal':
        return CoreLogLevel.fatal;
      case 'panic':
        return CoreLogLevel.panic;
      default:
        return fallback;
    }
  }
}

/// 归一化日志级别字符串为 sing-box / Clash API 认可的小写值。
String normalizeLogLevel(String? raw, {String fallback = 'info'}) =>
    CoreLogLevel.parse(raw, fallback: CoreLogLevel.parse(fallback)).apiValue;

/// 判断一条级别为 [entryLevel] 的日志是否满足最低输出阈值 [minLevel]。
///
/// 例如：
/// - `minLevel == 'warn'` 时允许 `warn`/`warning`/`error`/`fatal`/`panic`，
///   过滤 `info`/`debug`/`trace`；
/// - `minLevel == 'error'` 时仅允许 `error`/`fatal`/`panic`；
/// - `minLevel == 'info'` 时允许 `info` 及以上，过滤 `debug`/`trace`；
/// - `minLevel == 'debug'` 时允许 `debug` 及以上，过滤 `trace`。
bool shouldIncludeLogLevel(String? entryLevel, {required String? minLevel}) {
  final entry = CoreLogLevel.parse(entryLevel);
  final threshold = CoreLogLevel.parse(minLevel);
  return entry.severity >= threshold.severity;
}

/// 日志级别的界面展示名（Trace/Debug/Info/Warn/Error/Fatal/Panic）。
String formatLogLevelLabel(String? raw) => CoreLogLevel.parse(raw).label;

/// sing-box 命令行输出的日志级别前缀匹配。
///
/// 覆盖 sing-box `log.Formatter` 的三种格式（见 sing-box/log/format.go）：
/// 1. 完整时间戳：`+0800 2026-12-06 17:30:00 INFO ...`
/// 2. 相对秒数：`INFO[0001] ...`
/// 3. 无时间戳：`INFO ...`
/// 只匹配行首（或紧跟时间戳之后）的级别令牌，避免正文里出现 `error` / `debug`
/// 等普通单词时把 `INFO` 日志误判为更高级别。
final RegExp _subprocessLevelPattern = RegExp(
  r'^(?:(?:[+-]\d{4}\s+)?\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:?\d{2})?\s+)?'
  r'(TRACE|DEBUG|INFO|WARN|WARNING|ERROR|FATAL|PANIC)'
  r'(?:\[\d+\]|\s|:|$)',
  caseSensitive: false,
);

/// 从外部 sing-box 进程的 stdout/stderr 行解析规范日志级别。
String parseSubprocessLogLevel(String line, {String fallback = 'info'}) {
  final cleaned = sanitizeLogText(line).trim();
  if (cleaned.isEmpty) return normalizeLogLevel(fallback);
  final match = _subprocessLevelPattern.firstMatch(cleaned);
  if (match != null) {
    return normalizeLogLevel(match.group(1), fallback: fallback);
  }
  return normalizeLogLevel(fallback);
}
