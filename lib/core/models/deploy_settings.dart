/// OpenWrt 远程部署相关设置。
///
/// 仅保存连接参数与认证材料；密码只允许通过构造函数或 [copyWith] 注入，
/// 任何序列化结果都不应被写入日志。
class OpenWrtDeploySettings {
  const OpenWrtDeploySettings({
    this.host = '192.168.31.1',
    this.user = 'root',
    this.password = '',
    this.port = 22,
    this.remoteConfigPath = '/etc/sing-box/config.json',
    this.serviceName = 'sing-box',
    this.timeoutSeconds = 20,
    this.remoteClashApiSecret = '',
  });

  final String host;
  final String user;
  final String password;
  final int port;
  final String remoteConfigPath;
  final String serviceName;
  final int timeoutSeconds;

  /// 推到路由器的配置里 `experimental.clash_api.secret` 用的独立凭据。
  ///
  /// 刻意与本机控制面凭据（`AppSettings.clashApiSecret`）分开：路由器上的
  /// 配置会被备份、可能被其他人读取、也可能被同步到别处，共用凭据等于把
  /// 本机控制面的访问权一并交出去。空值表示「沿用推送配置里已有的值」，
  /// 不做改写。
  final String remoteClashApiSecret;

  /// SSH 目标，格式为 user@host。
  String get sshTarget => '$user@$host';

  OpenWrtDeploySettings copyWith({
    String? host,
    String? user,
    String? password,
    int? port,
    String? remoteConfigPath,
    String? serviceName,
    int? timeoutSeconds,
    String? remoteClashApiSecret,
  }) {
    return OpenWrtDeploySettings(
      host: host ?? this.host,
      user: user ?? this.user,
      password: password ?? this.password,
      port: port ?? this.port,
      remoteConfigPath: remoteConfigPath ?? this.remoteConfigPath,
      serviceName: serviceName ?? this.serviceName,
      timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
      remoteClashApiSecret:
          remoteClashApiSecret ?? this.remoteClashApiSecret,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'host': host,
      'user': user,
      'password': password,
      'port': port,
      'remoteConfigPath': remoteConfigPath,
      'serviceName': serviceName,
      'timeoutSeconds': timeoutSeconds,
      'remoteClashApiSecret': remoteClashApiSecret,
    };
  }

  factory OpenWrtDeploySettings.fromJson(Map<String, dynamic> json) {
    return OpenWrtDeploySettings(
      host: (json['host'] as String?) ?? '192.168.31.1',
      user: (json['user'] as String?) ?? 'root',
      password: (json['password'] as String?) ?? '',
      port: (json['port'] as num?)?.toInt() ?? 22,
      remoteConfigPath: (json['remoteConfigPath'] as String?) ??
          '/etc/sing-box/config.json',
      serviceName: (json['serviceName'] as String?) ?? 'sing-box',
      timeoutSeconds: (json['timeoutSeconds'] as num?)?.toInt() ?? 20,
      remoteClashApiSecret:
          (json['remoteClashApiSecret'] as String?) ?? '',
    );
  }
}
