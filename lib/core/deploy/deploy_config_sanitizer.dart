import 'dart:convert';

/// 推送到 OpenWrt 的配置在传输前的最后一道改写。
///
/// 模板页生成的配置面向「本机运行」，它的 `experimental.clash_api` 带的是
/// 本机控制面凭据与本机端口。直接推到路由器会同时泄露本机凭据，并让路由器
/// 监听一个 App 并不使用的控制面端口。这里在推送前把它们换掉。

/// 把配置里的 `experimental.clash_api` 换成部署专用凭据与端口。
///
/// [secret] 为空时保留原配置的 secret（不做改写），只调整监听地址。
/// [listen] 为空时保留原监听地址。
///
/// 配置不是合法 JSON 对象时原样返回：交给后续的远端 `python3 -m json.tool`
/// 校验去报错，这里不做二次抛错，避免把「远端校验失败」变成「本地推送失败」。
String applyDeployClashApiOverride(
  String configJson, {
  required String secret,
  String? listen,
}) {
  if (secret.trim().isEmpty && (listen == null || listen.trim().isEmpty)) {
    return configJson;
  }

  Object? decoded;
  try {
    decoded = jsonDecode(configJson);
  } on FormatException {
    return configJson;
  }
  if (decoded is! Map) return configJson;

  final root = Map<String, dynamic>.from(decoded);
  final experimental = root['experimental'] is Map
      ? Map<String, dynamic>.from(root['experimental'] as Map)
      : <String, dynamic>{};
  final clashApi = experimental['clash_api'] is Map
      ? Map<String, dynamic>.from(experimental['clash_api'] as Map)
      : <String, dynamic>{};

  if (secret.trim().isNotEmpty) {
    clashApi['secret'] = secret.trim();
  }
  if (listen != null && listen.trim().isNotEmpty) {
    clashApi['external_controller'] = listen.trim();
  }

  experimental['clash_api'] = clashApi;
  root['experimental'] = experimental;
  return const JsonEncoder.withIndent('  ').convert(root);
}

/// 部署到路由器时控制面的默认监听地址。
///
/// 固定回环：路由器上的控制面只应被路由器本机的 luci / 诊断脚本访问。
/// 绑到 0.0.0.0 会把它暴露给整个 LAN，而 LAN 上的设备不该有能力切换
/// 路由器的出站。
const String kDeployClashApiListen = '127.0.0.1:9090';
