import Foundation
import NetworkExtension

#if canImport(Boxcore)
import Boxcore
#endif

final class PacketTunnelProvider: NEPacketTunnelProvider {
  private let appGroupId = "group.dev.meridian.singbox"
  private var activeWorkDir: String = NSTemporaryDirectory()

  override func startTunnel(
    options: [String: NSObject]?,
    completionHandler: @escaping (Error?) -> Void
  ) {
    let protoConfig = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
    let rawConfig = (options?["config"] as? String)
      ?? (protoConfig?["config"] as? String)
      ?? "{}"
    activeWorkDir = (options?["workDir"] as? String)
      ?? (protoConfig?["workDir"] as? String)
      ?? resolveSharedDir()

    let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "172.19.0.2")
    settings.mtu = 9000

    let ipv4 = NEIPv4Settings(addresses: ["172.19.0.1"], subnetMasks: ["255.255.255.252"])
    ipv4.includedRoutes = [NEIPv4Route.default()]
    settings.ipv4Settings = ipv4

    let ipv6 = NEIPv6Settings(addresses: ["fdfe:dcba:9876::1"], networkPrefixLengths: [126])
    ipv6.includedRoutes = [NEIPv6Route.default()]
    settings.ipv6Settings = ipv6

    let dns = NEDNSSettings(servers: ["1.1.1.1", "223.5.5.5"])
    dns.matchDomains = [""]
    settings.dnsSettings = dns

    let mixedPort = extractMixedPort(configJson: rawConfig)
    if mixedPort > 0 {
      let proxy = NEProxySettings()
      proxy.httpEnabled = true
      proxy.httpServer = NEProxyServer(address: "127.0.0.1", port: mixedPort)
      proxy.httpsEnabled = true
      proxy.httpsServer = NEProxyServer(address: "127.0.0.1", port: mixedPort)
      proxy.excludeSimpleHostnames = true
      proxy.exceptionList = ["127.0.0.1", "localhost", "*.local"]
      settings.proxySettings = proxy
    }

    setTunnelNetworkSettings(settings) { [weak self] error in
      if let error = error {
        completionHandler(error)
        return
      }
      guard let self = self else {
        completionHandler(nil)
        return
      }

      let sanitized = self.stripDesktopTunInbound(configJson: rawConfig)
      #if canImport(Boxcore)
      var startErr: NSError?
      BoxmobileStart(sanitized, self.activeWorkDir, &startErr)
      if let startErr = startErr {
        completionHandler(startErr)
        return
      }
      completionHandler(nil)
      #else
      let missingErr = NSError(
        domain: "dev.meridian.singbox.merdian.PacketTunnel",
        code: 1001,
        userInfo: [
          NSLocalizedDescriptionKey: "缺少 Boxcore.xcframework，请运行 ./scripts/build_core.sh ios 生成"
        ]
      )
      completionHandler(missingErr)
      #endif
    }
  }

  override func stopTunnel(
    with reason: NEProviderStopReason,
    completionHandler: @escaping () -> Void
  ) {
    #if canImport(Boxcore)
    var stopErr: NSError?
    BoxmobileStop(&stopErr)
    #endif
    completionHandler()
  }

  override func handleAppMessage(
    _ messageData: Data,
    completionHandler: ((Data?) -> Void)?
  ) {
    guard let payload = try? JSONSerialization.jsonObject(with: messageData) as? [String: Any],
          let cmd = payload["cmd"] as? String else {
      completionHandler?(nil)
      return
    }

    switch cmd {
    case "reload":
      let cfg = (payload["config"] as? String) ?? "{}"
      let sanitized = stripDesktopTunInbound(configJson: cfg)
      #if canImport(Boxcore)
      var err: NSError?
      BoxmobileReload(sanitized, activeWorkDir, &err)
      let resp: [String: Any] = err == nil
        ? ["ok": true]
        : ["ok": false, "error": err!.localizedDescription]
      #else
      let resp: [String: Any] = ["ok": false, "error": "Boxcore.xcframework not linked"]
      #endif
      completionHandler?(try? JSONSerialization.data(withJSONObject: resp))

    case "logs":
      let sinceSeq = Int64((payload["sinceSeq"] as? Int) ?? 0)
      #if canImport(Boxcore)
      let logsJson = BoxmobileReadLogsJSON(sinceSeq)
      #else
      let logsJson = "{\"nextSeq\":\(sinceSeq),\"logs\":[]}"
      #endif
      let resp: [String: Any] = ["ok": true, "payload": logsJson]
      completionHandler?(try? JSONSerialization.data(withJSONObject: resp))

    default:
      completionHandler?(nil)
    }
  }

  private func resolveSharedDir() -> String {
    if let url = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroupId
    ) {
      return url.path
    }
    return NSTemporaryDirectory()
  }

  private func extractMixedPort(configJson: String) -> Int {
    guard let data = configJson.data(using: .utf8),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let inbounds = root["inbounds"] as? [[String: Any]] else {
      return 7890
    }
    for item in inbounds where (item["type"] as? String) == "mixed" {
      if let port = item["listen_port"] as? Int {
        return port
      }
    }
    return 7890
  }

  private func stripDesktopTunInbound(configJson: String) -> String {
    guard let data = configJson.data(using: .utf8),
          var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let inbounds = root["inbounds"] as? [[String: Any]] else {
      return configJson
    }
    root["inbounds"] = inbounds.filter { ($0["type"] as? String) != "tun" }
    guard let outData = try? JSONSerialization.data(withJSONObject: root),
          let outStr = String(data: outData, encoding: .utf8) else {
      return configJson
    }
    return outStr
  }
}
