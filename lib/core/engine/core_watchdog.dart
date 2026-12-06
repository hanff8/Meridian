import 'dart:async';
import 'dart:io';

/// 内核存活看门狗。
///
/// 遥测轮询在控制面失联时不会停止内核：`_startTelemetryPolling` 遇到 401
/// 只是停掉轮询，遇到连接失败则每 1.2 秒重试一次，界面一直显示「已连接」
/// 而流量早已不通。用户看到的是「连着但上不了网」，只能自己猜。
///
/// 看门狗把「控制面连续失联」翻译成一次明确的失败：连续 [failureThreshold]
/// 次探测失败就回调 [onFailure]，由调用方停核、恢复系统代理并给出原因。
class CoreWatchdog {
  CoreWatchdog({
    required Future<bool> Function() probe,
    required Future<void> Function(String reason) onFailure,
    this.interval = const Duration(seconds: 5),
    this.failureThreshold = 3,
  })  : _probe = probe,
        _onFailure = onFailure;

  final Future<bool> Function() _probe;
  final Future<void> Function(String reason) _onFailure;

  final Duration interval;
  final int failureThreshold;

  Timer? _timer;
  int _consecutiveFailures = 0;
  bool _probing = false;
  bool _tripped = false;

  bool get isRunning => _timer != null;
  bool get hasTripped => _tripped;
  int get consecutiveFailures => _consecutiveFailures;

  void start() {
    stop();
    _tripped = false;
    _timer = Timer.periodic(interval, (_) => _tick());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _probing = false;
    _consecutiveFailures = 0;
  }

  Future<void> _tick() async {
    if (_probing || _tripped) return;
    _probing = true;
    try {
      // 探测本身抛异常（DNS 解析、socket 异常）等同于一次失败，不能让它把
      // 定时器打崩。
      bool alive;
      try {
        alive = await _probe();
      } catch (_) {
        alive = false;
      }
      if (alive) {
        _consecutiveFailures = 0;
        return;
      }
      _consecutiveFailures++;
      if (_consecutiveFailures < failureThreshold) return;

      _tripped = true;
      stop();
      await _onFailure(
        '核心控制面连续 $failureThreshold 次无响应（约 '
        '${interval.inSeconds * failureThreshold} 秒），已判定内核失联',
      );
    } finally {
      _probing = false;
    }
  }

  void dispose() => stop();
}

/// 进程级信号处理。
///
/// `AppLifecycleListener.onExitRequested` 只覆盖用户主动关窗。SIGTERM /
/// SIGINT（被系统注销、被 supervisor 停掉、终端 Ctrl-C）不会触发它，此时
/// 系统代理与内核都会被留下——整机断网直到用户手工修好。
///
/// 在 POSIX 平台上把这两个信号接进统一的退出流程；Windows 没有 POSIX
/// 信号语义，进程被终止时无法拦截，恢复靠启动时的 journal 兜底。
class ProcessSignalGuard {
  ProcessSignalGuard({required Future<void> Function() onShutdown})
      : _onShutdown = onShutdown;

  final Future<void> Function() _onShutdown;

  final List<StreamSubscription<ProcessSignal>> _subscriptions = [];
  bool _handling = false;

  bool get isSupported => Platform.isMacOS || Platform.isLinux;

  void start() {
    if (!isSupported) return;
    for (final signal in const [ProcessSignal.sigterm, ProcessSignal.sigint]) {
      _subscriptions.add(signal.watch().listen((_) => _handle()));
    }
  }

  Future<void> _handle() async {
    // 连续收到多个信号时只走一次退出流程。
    if (_handling) return;
    _handling = true;
    try {
      await _onShutdown();
    } finally {
      exit(0);
    }
  }

  Future<void> dispose() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
  }
}
