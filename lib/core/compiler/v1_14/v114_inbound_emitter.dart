import '../../models/device_runtime_settings.dart';
import '../../models/kernel_config.dart';
import '../singbox_compile_input.dart';

/// sing-box v1.14 入站与控制面发射器。
class V114InboundEmitter {
  const V114InboundEmitter();

  /// 构建托管模式的 `inbounds`（默认继承本机 [DeviceRuntimeSettings]；
  /// 方案开启 [InboundOverrideSpec.enabled] 时使用方案覆写）。
  List<Map<String, dynamic>> emitManagedInbounds({
    required SingBoxCompileInput input,
    required InboundOverrideSpec override,
    required List<String> warnings,
  }) {
    final inbounds = <Map<String, dynamic>>[];

    if (override.enabled) {
      final mixedPort =
          (!input.forRemoteExport && input.effectiveMixedPortOverride != null)
          ? input.effectiveMixedPortOverride!
          : override.mixedPort;
      if (override.enableMixedInbound) {
        inbounds.add({
          'type': 'mixed',
          'tag': 'mixed-in',
          'listen': override.mixedListen,
          'listen_port': mixedPort,
        });
      }
      if (override.enableTunInbound) {
        inbounds.add({
          'type': 'tun',
          'tag': 'tun-in',
          'address': <String>[
            '172.19.0.1/30',
            if (override.enableIpv6) 'fdfe:dcba:9876::1/126',
          ],
          'mtu': override.tunMtu,
          'auto_route': override.tunAutoRoute,
          'strict_route': override.tunStrictRoute,
          'stack': override.tunStack,
        });
      }
      if (inbounds.isEmpty) {
        warnings.add('Mixed 与 TUN 入站均未开启，已自动补充本地 Mixed 入站保证配置可运行。');
        inbounds.add({
          'type': 'mixed',
          'tag': 'mixed-in',
          'listen': '127.0.0.1',
          'listen_port': mixedPort,
        });
      }
      return inbounds;
    }

    return emitLocalDeviceInbounds(input);
  }

  /// 构建仅基于本机 [DeviceRuntimeSettings] 的标准 v1.14 Mixed + 可选 TUN 入站。
  List<Map<String, dynamic>> emitLocalDeviceInbounds(
    SingBoxCompileInput input,
  ) {
    final runtime = input.runtime;
    final inbounds = <Map<String, dynamic>>[
      {
        'type': 'mixed',
        'tag': 'mixed-in',
        'listen': runtime.mixedListenAddress,
        'listen_port': input.effectiveMixedPort,
      },
    ];
    if (runtime.tunEnabled) {
      inbounds.add({
        'type': 'tun',
        'tag': 'tun-in',
        'interface_name': 'meridian0',
        'address': <String>['172.19.0.1/30'],
        'mtu': runtime.tunMtu,
        'auto_route': true,
        'strict_route': runtime.tunStrictRoute,
        'stack': runtime.tunStack.value,
      });
    }
    return inbounds;
  }

  /// 构建 `experimental.clash_api` 对象。
  Map<String, dynamic> emitClashApi({
    required SingBoxCompileInput input,
    required InboundOverrideSpec override,
  }) {
    if (override.enabled && input.forRemoteExport) {
      final secret = override.clashApiSecret.trim().isNotEmpty
          ? override.clashApiSecret.trim()
          : input.effectiveClashApiSecret;
      return <String, dynamic>{
        'external_controller': override.clashApiListen,
        if (override.clashApiExternalUi.trim().isNotEmpty)
          'external_ui': override.clashApiExternalUi.trim(),
        'secret': secret,
        'default_mode': override.clashApiDefaultMode,
      };
    }

    final controller =
        override.enabled && input.effectiveClashApiPortOverride == null
        ? override.clashApiListen
        : '127.0.0.1:${input.effectiveClashApiPort}';
    final secret =
        override.enabled &&
            override.clashApiSecret.trim().isNotEmpty &&
            input.effectiveClashApiSecretOverride == null
        ? override.clashApiSecret.trim()
        : input.effectiveClashApiSecret;
    final defaultMode = override.enabled
        ? override.clashApiDefaultMode
        : input.runtime.routingMode.apiValue;

    return <String, dynamic>{
      'external_controller': controller,
      if (override.enabled && override.clashApiExternalUi.trim().isNotEmpty)
        'external_ui': override.clashApiExternalUi.trim(),
      'secret': secret,
      'default_mode': defaultMode,
    };
  }
}
