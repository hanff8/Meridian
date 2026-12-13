import '../models/app_preferences.dart';
import '../models/device_runtime_settings.dart';
import '../models/kernel_config.dart';
import '../models/subscription.dart';

/// 传给 [SingBoxCompiler] 的完整只读编译输入快照。
///
/// 设计为纯不可变值对象，方便在后台 Isolate (`compute`) 中安全传输。
class SingBoxCompileInput {
  const SingBoxCompileInput({
    required this.config,
    required this.subscriptions,
    required this.runtime,
    required this.preferences,
    this.localRuleSetPaths = const <String, String>{},
    this.skipUncachedRemoteRuleSets = false,
    this.effectiveMixedPortOverride,
    this.effectiveClashApiPortOverride,
    this.effectiveClashApiSecretOverride,
    this.forRemoteExport = false,
  });

  final KernelConfig config;
  final List<Subscription> subscriptions;
  final DeviceRuntimeSettings runtime;
  final AppPreferences preferences;

  /// 本地已缓存的 `.srs` 规则集路径（tag -> 绝对路径）。
  final Map<String, String> localRuleSetPaths;

  /// 跳过尚未缓存到本地的远程规则集，确保无网环境下隧道仍可启动。
  final bool skipUncachedRemoteRuleSets;

  /// 运行时端口冲突回退后的实际 Mixed 端口；不写回持久化配置。
  final int? effectiveMixedPortOverride;

  /// 运行时端口冲突回退后的实际 Clash API 端口；不写回持久化配置。
  final int? effectiveClashApiPortOverride;

  /// 运行时轮换后的 Clash API 凭据；为空时回退 [runtime.clashApiSecret]。
  final String? effectiveClashApiSecretOverride;

  /// 为 OpenWrt 等远端设备导出时置 true：若配置方案开启了入站覆写，则完整使用方案
  /// 自身的监听地址/端口/面板，不被本机动态端口覆盖。
  final bool forRemoteExport;

  int get effectiveMixedPort => effectiveMixedPortOverride ?? runtime.mixedPort;

  int get effectiveClashApiPort =>
      effectiveClashApiPortOverride ?? runtime.clashApiPort;

  String get effectiveClashApiSecret {
    final override = effectiveClashApiSecretOverride?.trim() ?? '';
    if (override.isNotEmpty) return override;
    return runtime.clashApiSecret;
  }
}
