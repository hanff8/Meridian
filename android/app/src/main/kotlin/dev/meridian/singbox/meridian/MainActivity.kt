package dev.meridian.singbox.merdian

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "dev.meridian.singbox/vpn"
        private const val VPN_PERMISSION_REQUEST = 4091
    }

    private var pendingStartConfig: String? = null
    private var pendingWorkDir: String? = null
    private var pendingResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDataDir" -> {
                        result.success(filesDir.absolutePath)
                    }
                    "getVersion" -> {
                        result.success(BoxMobileCore.version())
                    }
                    "checkConfig" -> {
                        val cfg = call.argument<String>("config") ?: "{}"
                        try {
                            if (BoxMobileCore.isPresent()) {
                                BoxMobileCore.checkConfig(cfg)
                            } else {
                                JSONObject(cfg)
                            }
                            result.success(mapOf("ok" to true))
                        } catch (t: Throwable) {
                            val cause = t.cause ?: t
                            result.success(
                                mapOf(
                                    "ok" to false,
                                    "error" to (cause.message ?: cause.toString())
                                )
                            )
                        }
                    }
                    "startVpn" -> {
                        val cfg = call.argument<String>("config") ?: "{}"
                        val workDir = call.argument<String>("workDir") ?: filesDir.absolutePath
                        val prepareIntent = VpnService.prepare(this)
                        if (prepareIntent != null) {
                            pendingStartConfig = cfg
                            pendingWorkDir = workDir
                            pendingResult = result
                            @Suppress("DEPRECATION")
                            startActivityForResult(prepareIntent, VPN_PERMISSION_REQUEST)
                        } else {
                            dispatchStartService(cfg, workDir, result)
                        }
                    }
                    "reloadVpn" -> {
                        val cfg = call.argument<String>("config") ?: "{}"
                        val workDir = call.argument<String>("workDir") ?: filesDir.absolutePath
                        val intent = Intent(this, BoxVpnService::class.java).apply {
                            action = BoxVpnService.ACTION_RELOAD
                            putExtra(BoxVpnService.EXTRA_CONFIG, cfg)
                            putExtra(BoxVpnService.EXTRA_WORKDIR, workDir)
                        }
                        startService(intent)
                        result.success(mapOf("ok" to true))
                    }
                    "stopVpn" -> {
                        val intent = Intent(this, BoxVpnService::class.java).apply {
                            action = BoxVpnService.ACTION_STOP
                        }
                        startService(intent)
                        result.success(null)
                    }
                    "getStatus" -> {
                        val statusMap = mutableMapOf<String, Any?>(
                            "running" to BoxVpnService.isTunnelRunning,
                            "version" to BoxMobileCore.version(),
                            "startedAt" to BoxVpnService.startedAtMs,
                            "memoryBytes" to 0L,
                            "lastError" to BoxVpnService.lastError
                        )
                        try {
                            val raw = JSONObject(BoxMobileCore.statusJson())
                            if (raw.has("memoryBytes")) {
                                statusMap["memoryBytes"] = raw.optLong("memoryBytes", 0L)
                            }
                        } catch (_: Throwable) {
                        }
                        result.success(statusMap)
                    }
                    "readLogs" -> {
                        val since = (call.argument<Number>("sinceSeq")?.toLong()) ?: 0L
                        result.success(BoxMobileCore.readLogsJson(since))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun dispatchStartService(
        configJson: String,
        workDir: String,
        result: MethodChannel.Result
    ) {
        val intent = Intent(this, BoxVpnService::class.java).apply {
            action = BoxVpnService.ACTION_START
            putExtra(BoxVpnService.EXTRA_CONFIG, configJson)
            putExtra(BoxVpnService.EXTRA_WORKDIR, workDir)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
        result.success(mapOf("ok" to true))
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == VPN_PERMISSION_REQUEST) {
            val res = pendingResult
            val cfg = pendingStartConfig
            val dir = pendingWorkDir
            pendingResult = null
            pendingStartConfig = null
            pendingWorkDir = null

            if (res != null) {
                if (resultCode == Activity.RESULT_OK && cfg != null && dir != null) {
                    dispatchStartService(cfg, dir, res)
                } else {
                    res.success(mapOf("ok" to false, "error" to "用户取消了 Android VPN 授权"))
                }
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }
}
