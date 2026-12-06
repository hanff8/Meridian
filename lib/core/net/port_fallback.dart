import 'port_inspector.dart';

/// 端口占用回退的解析结果。
class PortFallbackResult {
  const PortFallbackResult({
    required this.requestedPort,
    required this.effectivePort,
    required this.occupant,
    this.fellBack = false,
  });

  /// 用户在设置里填的端口。
  final int requestedPort;

  /// 实际用于启动的端口。
  final int effectivePort;

  /// 占用原端口的进程；未占用时为 null。
  final PortOccupant? occupant;

  /// 是否发生了回退（effectivePort != requestedPort）。
  final bool fellBack;

  bool get isFree => occupant == null;
}

/// 探测端口占用并在必要时回退到下一个可用端口。
///
/// 为什么需要回退：用户设置的 Mixed / Clash API 端口可能被别的进程占用
/// （另一个 sing-box 实例、开发工具、本地服务）。原先的做法是弹窗问用户
/// 要不要杀掉占用进程——但杀掉别人的进程不该是唯一出路，而且 Clash API
/// 端口被占用时内核根本起不来。回退到相邻端口既不打断用户，也不要求提权。
///
/// 端口必须在合成配置之前定下来：inbound 的 listen_port 与
/// `external_controller` 都写进了配置，内核启动后就不能改了。
///
/// 只在 [Platform.isWindows] / macOS / Linux 上做回退；移动端由系统 VPN
/// 分配端口，不适用。
Future<PortFallbackResult> resolvePortWithFallback({
  required int requestedPort,
  required String serviceName,
  int maxAttempts = 20,
  Future<PortOccupant?> Function(int port)? inspectPort,
}) async {
  final inspector = inspectPort ?? PortInspector().inspectPort;

  final occupant = await inspector(requestedPort);
  if (occupant == null) {
    return PortFallbackResult(
      requestedPort: requestedPort,
      effectivePort: requestedPort,
      occupant: null,
    );
  }

  // 端口已被占用：从 requested+1 起顺序找第一个空闲端口。
  // 顺序扫描而不是随机：让同一台机器上重复启动的结果可预期，
  // 也便于用户在日志里对上号。
  for (var offset = 1; offset <= maxAttempts; offset++) {
    final candidate = requestedPort + offset;
    if (candidate > 65535) break;
    final candidateOccupant = await inspector(candidate);
    if (candidateOccupant == null) {
      return PortFallbackResult(
        requestedPort: requestedPort,
        effectivePort: candidate,
        occupant: occupant,
        fellBack: true,
      );
    }
  }

  // 连续 maxAttempts 个端口都被占用：放弃回退，交给调用方报错。
  return PortFallbackResult(
    requestedPort: requestedPort,
    effectivePort: requestedPort,
    occupant: occupant,
  );
}

/// 描述一次回退，用于日志与界面提示。
String describePortFallback(String serviceName, PortFallbackResult result) {
  if (!result.fellBack) return '';
  final occupant = result.occupant;
  final who = occupant?.processName != null
      ? '（被 ${occupant!.processName} PID ${occupant.pid ?? '?'} 占用）'
      : '';
  return '$serviceName 端口 ${result.requestedPort} 已被占用$who，'
      '本次改用 ${result.effectivePort}';
}
