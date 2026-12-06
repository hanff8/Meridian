import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/telemetry_snapshot.dart';
import 'sing_box_engine.dart';

class MobileMethodChannelEngine implements SingBoxEngine {
  static const MethodChannel _channel = MethodChannel(
    'dev.meridian.singbox/vpn',
  );

  int _lastSeq = 0;

  @override
  String get driverId => 'mobile';

  @override
  String get driverLabel => Platform.isIOS
      ? 'iOS NetworkExtension (Libbox)'
      : 'Android VpnService (libbox)';

  @override
  Future<bool> isAvailable() async {
    return Platform.isAndroid || Platform.isIOS;
  }

  @override
  Future<String> getCoreVersion() async {
    if (!await isAvailable()) return '';
    try {
      final version = await _channel.invokeMethod<String>('getVersion');
      return version ?? '1.14.6';
    } catch (_) {
      return '1.14.6';
    }
  }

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
    if (res != null && res['ok'] == false) {
      throw Exception(res['error'] ?? '移动端核心配置校验失败');
    }
  }

  @override
  Future<void> start(String configJson, {required String workDir}) async {
    final res = await _channel.invokeMapMethod<String, dynamic>('startVpn', {
      'config': configJson,
      'workDir': workDir,
    });
    if (res != null && res['ok'] == false) {
      throw Exception(res['error'] ?? '启动系统 VPN 隧道失败');
    }
  }

  @override
  Future<void> reload(String configJson, {required String workDir}) async {
    final res = await _channel.invokeMapMethod<String, dynamic>('reloadVpn', {
      'config': configJson,
      'workDir': workDir,
    });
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
        coreVersion: (res['version'] as String?) ?? '1.14.6',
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
