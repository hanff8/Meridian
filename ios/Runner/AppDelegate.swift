import Flutter
import NetworkExtension
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  private let channelName = "dev.meridian.singbox/vpn"
  private let appGroupId = "group.dev.meridian.singbox"
  private let tunnelBundleId = "dev.meridian.singbox.merdian.PacketTunnel"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    if let controller = window?.rootViewController as? FlutterViewController {
      let vpnChannel = FlutterMethodChannel(
        name: channelName,
        binaryMessenger: controller.binaryMessenger
      )
      vpnChannel.setMethodCallHandler { [weak self] call, result in
        self?.handleVpnCall(call: call, result: result)
      }
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func resolveSharedDataDir() -> String {
    if let groupUrl = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroupId
    ) {
      return groupUrl.path
    }
    let paths = NSSearchPathForDirectoriesInDomains(
      .applicationSupportDirectory,
      .userDomainMask,
      true
    )
    return paths.first ?? NSTemporaryDirectory()
  }

  private func handleVpnCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getDataDir":
      result(resolveSharedDataDir())

    case "getVersion":
      // Only the tunnel extension links Boxcore. Runner cannot report its version.
      result("")

    case "checkConfig":
      let args = call.arguments as? [String: Any]
      let config = (args?["config"] as? String) ?? "{}"
      if let data = config.data(using: .utf8),
         (try? JSONSerialization.jsonObject(with: data)) != nil {
        result(["ok": true])
      } else {
        result(["ok": false, "error": "无效的 sing-box JSON 配置"])
      }

    case "startVpn":
      let args = call.arguments as? [String: Any]
      let config = (args?["config"] as? String) ?? "{}"
      let workDir = (args?["workDir"] as? String) ?? resolveSharedDataDir()
      startPacketTunnel(config: config, workDir: workDir, result: result)

    case "reloadVpn":
      let args = call.arguments as? [String: Any]
      let config = (args?["config"] as? String) ?? "{}"
      sendTunnelMessage(["cmd": "reload", "config": config]) { response in
        result(response ?? ["ok": true])
      }

    case "stopVpn":
      NETunnelProviderManager.loadAllFromPreferences { managers, _ in
        managers?.first?.connection.stopVPNTunnel()
        result(nil)
      }

    case "getStatus":
      NETunnelProviderManager.loadAllFromPreferences { managers, _ in
        guard let manager = managers?.first else {
          result(["running": false, "version": "", "startedAt": 0, "memoryBytes": 0])
          return
        }
        let status = manager.connection.status
        let isRunning = (status == .connected)
        let startedMs = Int64((manager.connection.connectedDate?.timeIntervalSince1970 ?? 0) * 1000)
        result([
          "running": isRunning,
          "version": "",
          "startedAt": startedMs,
          "memoryBytes": 0
        ])
      }

    case "readLogs":
      let args = call.arguments as? [String: Any]
      let sinceSeq = (args?["sinceSeq"] as? Int) ?? 0
      sendTunnelMessage(["cmd": "logs", "sinceSeq": sinceSeq]) { response in
        if let jsonStr = response?["payload"] as? String {
          result(jsonStr)
        } else {
          result("{\"nextSeq\":\(sinceSeq),\"logs\":[]}")
        }
      }

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func startPacketTunnel(
    config: String,
    workDir: String,
    result: @escaping FlutterResult
  ) {
    NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, loadError in
      guard let self = self else { return }
      if let loadError = loadError {
        result(["ok": false, "error": loadError.localizedDescription])
        return
      }

      let manager = managers?.first ?? NETunnelProviderManager()
      let proto = (manager.protocolConfiguration as? NETunnelProviderProtocol)
        ?? NETunnelProviderProtocol()
      proto.providerBundleIdentifier = self.tunnelBundleId
      proto.serverAddress = "Meridian sing-box"
      proto.providerConfiguration = [
        "config": config,
        "workDir": workDir
      ]

      manager.protocolConfiguration = proto
      manager.localizedDescription = "Meridian"
      manager.isEnabled = true

      manager.saveToPreferences { saveError in
        if let saveError = saveError {
          result(["ok": false, "error": saveError.localizedDescription])
          return
        }
        manager.loadFromPreferences { reloadError in
          if let reloadError = reloadError {
            result(["ok": false, "error": reloadError.localizedDescription])
            return
          }
          do {
            try (manager.connection as? NETunnelProviderSession)?.startVPNTunnel(options: [
              "config": config as NSString,
              "workDir": workDir as NSString
            ])
            result(["ok": true])
          } catch {
            result(["ok": false, "error": error.localizedDescription])
          }
        }
      }
    }
  }

  private func sendTunnelMessage(
    _ payload: [String: Any],
    completion: @escaping ([String: Any]?) -> Void
  ) {
    NETunnelProviderManager.loadAllFromPreferences { managers, _ in
      guard let session = managers?.first?.connection as? NETunnelProviderSession,
            session.status == .connected,
            let data = try? JSONSerialization.data(withJSONObject: payload) else {
        completion(nil)
        return
      }
      try? session.sendProviderMessage(data) { responseData in
        guard let responseData = responseData,
              let map = try? JSONSerialization.jsonObject(with: responseData) as? [String: Any] else {
          completion(nil)
          return
        }
        completion(map)
      }
    }
  }
}
