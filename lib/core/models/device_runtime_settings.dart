import 'app_settings.dart';

/// 本机设备相关的 sing-box 运行时参数。
///
/// 作为托管内核配置的本机默认覆盖层：切换内核配置方案时不会意外篡改本机
/// 代理端口、TUN 开关、Clash API 端口或 Android 分应用策略。
class DeviceRuntimeSettings {
  const DeviceRuntimeSettings({
    this.mixedPort = 7890,
    this.clashApiPort = 19090,
    this.clashApiSecret = '',
    this.allowLan = false,
    this.routingMode = RoutingMode.rule,
    this.tunEnabled = false,
    this.tunStack = TunStack.mixed,
    this.tunMtu = 9000,
    this.tunStrictRoute = true,
    this.logLevel = 'info',
    this.perAppProxyMode = PerAppProxyMode.all,
    this.perAppProxyPackages = const <String>[],
    this.androidNetworkSwitchBehavior = 'auto',
  });

  final int mixedPort;
  final int clashApiPort;
  final String clashApiSecret;
  final bool allowLan;
  final RoutingMode routingMode;
  final bool tunEnabled;
  final TunStack tunStack;
  final int tunMtu;
  final bool tunStrictRoute;
  final String logLevel;
  final PerAppProxyMode perAppProxyMode;
  final List<String> perAppProxyPackages;
  final String androidNetworkSwitchBehavior;

  String get mixedListenAddress => allowLan ? '0.0.0.0' : '127.0.0.1';

  String get clashApiController => '127.0.0.1:$clashApiPort';

  DeviceRuntimeSettings copyWith({
    int? mixedPort,
    int? clashApiPort,
    String? clashApiSecret,
    bool? allowLan,
    RoutingMode? routingMode,
    bool? tunEnabled,
    TunStack? tunStack,
    int? tunMtu,
    bool? tunStrictRoute,
    String? logLevel,
    PerAppProxyMode? perAppProxyMode,
    List<String>? perAppProxyPackages,
    String? androidNetworkSwitchBehavior,
  }) {
    return DeviceRuntimeSettings(
      mixedPort: mixedPort ?? this.mixedPort,
      clashApiPort: clashApiPort ?? this.clashApiPort,
      clashApiSecret: clashApiSecret ?? this.clashApiSecret,
      allowLan: allowLan ?? this.allowLan,
      routingMode: routingMode ?? this.routingMode,
      tunEnabled: tunEnabled ?? this.tunEnabled,
      tunStack: tunStack ?? this.tunStack,
      tunMtu: tunMtu ?? this.tunMtu,
      tunStrictRoute: tunStrictRoute ?? this.tunStrictRoute,
      logLevel: logLevel ?? this.logLevel,
      perAppProxyMode: perAppProxyMode ?? this.perAppProxyMode,
      perAppProxyPackages: perAppProxyPackages ?? this.perAppProxyPackages,
      androidNetworkSwitchBehavior:
          androidNetworkSwitchBehavior ?? this.androidNetworkSwitchBehavior,
    );
  }

  Map<String, dynamic> toJson() => {
    'mixedPort': mixedPort,
    'clashApiPort': clashApiPort,
    'clashApiSecret': clashApiSecret,
    'allowLan': allowLan,
    'routingMode': routingMode.apiValue,
    'tunEnabled': tunEnabled,
    'tunStack': tunStack.value,
    'tunMtu': tunMtu,
    'tunStrictRoute': tunStrictRoute,
    'logLevel': logLevel,
    'perAppProxyMode': perAppProxyMode.id,
    'perAppProxyPackages': perAppProxyPackages,
    'androidNetworkSwitchBehavior': androidNetworkSwitchBehavior,
  };

  factory DeviceRuntimeSettings.fromJson(Map<String, dynamic> json) {
    final rawPackages = json['perAppProxyPackages'];
    final packages = rawPackages is List
        ? rawPackages
              .whereType<String>()
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList()
        : const <String>[];
    return DeviceRuntimeSettings(
      mixedPort: (json['mixedPort'] as num?)?.toInt() ?? 7890,
      clashApiPort: (json['clashApiPort'] as num?)?.toInt() ?? 19090,
      clashApiSecret: (json['clashApiSecret'] as String?) ?? '',
      allowLan: (json['allowLan'] as bool?) ?? false,
      routingMode: RoutingMode.fromApi(json['routingMode'] as String?),
      tunEnabled: (json['tunEnabled'] as bool?) ?? false,
      tunStack: TunStack.fromValue(json['tunStack'] as String?),
      tunMtu: (json['tunMtu'] as num?)?.toInt() ?? 9000,
      tunStrictRoute: (json['tunStrictRoute'] as bool?) ?? true,
      logLevel: (json['logLevel'] as String?) ?? 'info',
      perAppProxyMode: PerAppProxyMode.fromId(
        json['perAppProxyMode'] as String?,
      ),
      perAppProxyPackages: packages,
      androidNetworkSwitchBehavior:
          (json['androidNetworkSwitchBehavior'] as String?) ?? 'auto',
    );
  }

  factory DeviceRuntimeSettings.fromLegacyAppSettings(AppSettings legacy) {
    return DeviceRuntimeSettings(
      mixedPort: legacy.mixedPort,
      clashApiPort: legacy.clashApiPort,
      clashApiSecret: legacy.clashApiSecret,
      allowLan: legacy.allowLan,
      routingMode: legacy.routingMode,
      tunEnabled: legacy.tunEnabled,
      tunStack: legacy.tunStack,
      tunMtu: legacy.tunMtu,
      tunStrictRoute: legacy.tunStrictRoute,
      logLevel: legacy.logLevel,
      perAppProxyMode: legacy.perAppProxyMode,
      perAppProxyPackages: legacy.perAppProxyPackages,
      androidNetworkSwitchBehavior: legacy.androidNetworkSwitchBehavior,
    );
  }
}
