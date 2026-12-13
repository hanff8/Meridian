import 'dart:convert';

import 'package:flutter/services.dart';

import '../models/app_settings.dart';
import '../models/telemetry_snapshot.dart';
import 'sing_box_engine.dart';

class MobileMethodChannelEngine implements SingBoxEngine {
  static const MethodChannel _channel = MethodChannel(
    'dev.meridian.singbox/vpn',
  );

  int _lastSeq = 0;
  PerAppProxyMode perAppProxyMode = PerAppProxyMode.all;
  List<String> perAppProxyPackages = const [];

  bool get _isAndroid =>
      AppSettings.effectiveMobilePlatform == TargetPlatform.android;

  /// Android 专属桥接在桌面 / iOS 或旧版原生端上安全降级。
  Future<List<Map<String, dynamic>>> getInstalledApps() async {
    if (!_isAndroid) return const [];
    try {
      final apps = await _channel.invokeListMethod<dynamic>('getInstalledApps');
      return apps?.whereType<Map>().map((app) => Map<String, dynamic>.from(app)).toList() ?? const [];
    } catch (_) {
      return const [];
    }
  }

  Future<String> getDeviceAbi() async {
    if (!_isAndroid) return '';
    try {
      return await _channel.invokeMethod<String>('getDeviceAbi') ?? '';
    } catch (_) {
      return '';
    }
  }

  /// true 表示应用已获准忽略电池优化；不支持时返回 false。
  Future<bool> getBatteryOptimizationStatus() async {
    if (!_isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('getBatteryOptimizationStatus') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestIgnoreBatteryOptimizations() async {
    if (!_isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('requestIgnoreBatteryOptimizations') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 通过 Android 系统浏览器打开外部链接（供移动端 Sub-Store 等使用）。
  Future<bool> openExternalUrl(String url) async {
    if (!_isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openExternalUrl', {'url': url}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Map<String, dynamic> _vpnArguments(String configJson, String workDir) => {
    'config': configJson,
    'workDir': workDir,
    if (_isAndroid) ...{
      'perAppMode': perAppProxyMode.id,
      'perAppPackages': perAppProxyPackages,
    },
  };

  @override
  String get driverId => 'mobile';

  @override
  String get driverLabel => AppSettings.effectiveMobilePlatform == TargetPlatform.iOS
      ? 'iOS NetworkExtension (Libbox)'
      : 'Android VpnService (libbox)';

  @override
  Future<bool> isAvailable() async {
    return AppSettings.isMobileHost;
  }

  @override
  Future<String> getCoreVersion() async {
    if (!await isAvailable() || !supportsCoreCheck) return '';
    try {
      final version = await _channel.invokeMethod<String>('getVersion');
      return version ?? '';
    } catch (_) {
      return '';
    }
  }

  // Runner 目前只能调用 JSONSerialization，Boxcore 仅链接在隧道扩展中。
  bool get supportsCoreCheck => AppSettings.effectiveMobilePlatform != TargetPlatform.iOS;

  @override
  Future<void> checkConfig(String configJson, {required String workDir}) async {
    // Validate valid JSON structure locally first, then ask native mobile core
    final decoded = jsonDecode(configJson);
    if (decoded is! Map) {
      throw const FormatException('sing-box 配置必须是 JSON 对象');
    }
    if (!await isAvailable()) return;
    final res = await _channel.invokeMapMethod<String, dynamic>('checkConfig', {
      'config': configJson,
    });
    if (res?['ok'] != true) {
      throw Exception(res?['error'] ?? '移动端核心配置校验失败');
    }
  }

  @override
  Future<void> start(String configJson, {required String workDir}) async {
    final res = await _channel.invokeMapMethod<String, dynamic>(
      'startVpn', _vpnArguments(configJson, workDir),
    );
    if (res != null && res['ok'] == false) {
      throw Exception(res['error'] ?? '启动系统 VPN 隧道失败');
    }
  }

  @override
  Future<void> reload(String configJson, {required String workDir}) async {
    final res = await _channel.invokeMapMethod<String, dynamic>(
      'reloadVpn', _vpnArguments(configJson, workDir),
    );
    if (res != null && res['ok'] == false) {
      throw Exception(res['error'] ?? '重载系统 VPN 隧道失败');
    }
  }

  @override
  Future<void> stop() async {
    await _channel.invokeMethod<void>('stopVpn');
  }

  @override
  Future<EngineRuntimeStatus> getStatus() async {
    if (!await isAvailable()) {
      return EngineRuntimeStatus(running: false, driverName: driverLabel);
    }
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getStatus');
      if (res == null) {
        return EngineRuntimeStatus(running: false, driverName: driverLabel);
      }
      final startedMs = (res['startedAt'] as num?)?.toInt() ?? 0;
      return EngineRuntimeStatus(
        running: (res['running'] as bool?) ?? false,
        driverName: driverLabel,
        coreVersion: (res['version'] as String?) ?? '',
        startedAt: startedMs > 0
            ? DateTime.fromMillisecondsSinceEpoch(startedMs)
            : null,
        memoryBytes: (res['memoryBytes'] as num?)?.toInt() ?? 0,
        lastError: res['lastError'] as String?,
      );
    } catch (e) {
      return EngineRuntimeStatus(
        running: false,
        driverName: driverLabel,
        lastError: '$e',
      );
    }
  }

  @override
  Future<List<CoreLogEntry>> drainEngineLogs() async {
    if (!await isAvailable()) return const [];
    try {
      final raw = await _channel.invokeMethod<String>('readLogs', {
        'sinceSeq': _lastSeq,
      });
      if (raw == null || raw.isEmpty) return const [];
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final nextSeq = (map['nextSeq'] as num?)?.toInt() ?? _lastSeq;
      if (nextSeq > _lastSeq) _lastSeq = nextSeq;
      final list = (map['logs'] as List?) ?? const [];
      return list.whereType<Map>().map((item) {
        final ts = (item['timestamp'] as num?)?.toInt() ?? 0;
        return CoreLogEntry(
          sequence: (item['seq'] as num?)?.toInt() ?? 0,
          timestamp: ts > 0
              ? DateTime.fromMillisecondsSinceEpoch(ts)
              : DateTime.now(),
          level: (item['level'] as String?) ?? 'info',
          message: (item['message'] as String?) ?? '',
          source: 'libbox-mobile',
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }
}
