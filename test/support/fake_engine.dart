import 'dart:convert';
import 'dart:io';

import 'package:meridian/core/engine/sing_box_engine.dart';
import 'package:meridian/core/models/telemetry_snapshot.dart';

/// 只在本机回环地址提供控制面，验证启动、重载与 TUN 切换。
class FakeEngine implements SingBoxEngine {
  int failReloads = 0;
  int reloadAttempts = 0;
  bool running = false;
  void Function(HttpResponse)? onConnections;
  final List<String> startedConfigs = <String>[];
  final List<String> reloadedConfigs = <String>[];
  HttpServer? _clashServer;
  int _clashPort = 0;

  @override
  String get driverId => 'fake';

  @override
  String get driverLabel => 'Fake Engine';

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<String> getCoreVersion() async => 'fake-1.0';

  @override
  Future<void> checkConfig(
    String configJson, {
    required String workDir,
  }) async {}

  @override
  Future<void> start(String configJson, {required String workDir}) async {
    startedConfigs.add(configJson);
    running = true;
    await _ensureClashServer(configJson);
  }

  @override
  Future<void> reload(String configJson, {required String workDir}) async {
    reloadAttempts++;
    reloadedConfigs.add(configJson);
    if (failReloads > 0) {
      failReloads--;
      running = false;
      throw Exception('模拟 reload 失败');
    }
    running = true;
    await _ensureClashServer(configJson);
  }

  @override
  Future<void> stop() async {
    running = false;
    await _clashServer?.close(force: true);
    _clashServer = null;
    _clashPort = 0;
  }

  @override
  Future<EngineRuntimeStatus> getStatus() async =>
      EngineRuntimeStatus(running: running, driverName: driverLabel);

  @override
  Future<List<CoreLogEntry>> drainEngineLogs() async => const [];

  /// 按合成配置里的 Clash API 端口起一个最小 HTTP 控制面。
  ///
  /// 端口在 `_resolvePortFallback` 之后才确定，所以只能在 start/reload
  /// 收到配置时绑定；这样测试不依赖任何本机真实内核或网络。
  Future<void> _ensureClashServer(String configJson) async {
    final decoded = jsonDecode(configJson);
    final experimental = decoded is Map
        ? decoded['experimental'] as Map?
        : null;
    final clashApi = experimental is Map
        ? experimental['clash_api'] as Map?
        : null;
    final address = clashApi is Map
        ? (clashApi['external_controller'] as String?) ?? ''
        : '';
    final port = int.tryParse(address.split(':').last) ?? 0;
    if (port <= 0) return;
    if (_clashServer != null && _clashPort == port) return;
    await _clashServer?.close(force: true);
    _clashPort = port;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _clashServer = server;
    server.listen((request) {
      final response = request.response;
      switch (request.uri.path) {
        case '/version':
          response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write('{"version":"fake-1.0"}');
        case '/proxies':
          response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write('{"proxies":{}}');
        case '/connections':
          final handler = onConnections;
          if (handler != null) {
            handler(response);
            return;
          }
          response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write('{"connections":[],"uploadTotal":0,"downloadTotal":0}');
        case '/configs':
          response.statusCode = 204;
        default:
          response.statusCode = 404;
      }
      response.close();
    });
  }
}
