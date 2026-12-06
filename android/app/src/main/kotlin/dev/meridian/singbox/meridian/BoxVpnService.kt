package dev.meridian.singbox.merdian

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.net.ProxyInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import org.json.JSONObject

object BoxMobileCore {
    private const val CLASS_NAME = "boxmobile.Boxmobile"

    private fun clazz(): Class<*> = Class.forName(CLASS_NAME)

    fun isPresent(): Boolean = try {
        clazz()
        true
    } catch (_: Throwable) {
        false
    }

    fun version(): String = try {
        clazz().getMethod("version").invoke(null) as? String ?: "1.14.6"
    } catch (_: Throwable) {
        "1.14.6"
    }

    fun checkConfig(configJson: String) {
        clazz().getMethod("checkConfig", String::class.java).invoke(null, configJson)
    }

    fun start(configJson: String, workDir: String) {
        clazz().getMethod("start", String::class.java, String::class.java)
            .invoke(null, configJson, workDir)
    }

    fun reload(configJson: String, workDir: String) {
        clazz().getMethod("reload", String::class.java, String::class.java)
            .invoke(null, configJson, workDir)
    }

    fun stop() {
        try {
            clazz().getMethod("stop").invoke(null)
        } catch (_: Throwable) {
        }
    }

    fun statusJson(): String = try {
        clazz().getMethod("statusJSON").invoke(null) as? String ?: "{}"
    } catch (_: Throwable) {
        "{}"
    }

    fun readLogsJson(sinceSeq: Long): String = try {
        clazz().getMethod("readLogsJSON", Long::class.javaPrimitiveType)
            .invoke(null, sinceSeq) as? String ?: "{}"
    } catch (_: Throwable) {
        "{}"
    }
}

class BoxVpnService : VpnService() {
    companion object {
        const val ACTION_START = "dev.meridian.singbox.START_VPN"
        const val ACTION_RELOAD = "dev.meridian.singbox.RELOAD_VPN"
        const val ACTION_STOP = "dev.meridian.singbox.STOP_VPN"
        const val EXTRA_CONFIG = "config_json"
        const val EXTRA_WORKDIR = "work_dir"
        const val EXTRA_PER_APP_MODE = "per_app_mode"
        const val EXTRA_PER_APP_PACKAGES = "per_app_packages"

        private const val CHANNEL_ID = "meridian_vpn_channel"
        private const val NOTIFICATION_ID = 1042

        @Volatile
        var isTunnelRunning: Boolean = false
            private set

        @Volatile
        var startedAtMs: Long = 0L
            private set

        @Volatile
        var lastError: String? = null
            private set
    }

    private var tunInterface: ParcelFileDescriptor? = null
    private var activePerAppMode = "all"
    private var activePerAppPackages = emptyList<String>()

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopTunnelInternal()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_RELOAD -> {
                val cfg = intent.getStringExtra(EXTRA_CONFIG) ?: return START_STICKY
                val workDir = intent.getStringExtra(EXTRA_WORKDIR) ?: filesDir.absolutePath
                reloadTunnelInternal(cfg, workDir,
                    intent.getStringExtra(EXTRA_PER_APP_MODE) ?: "all",
                    intent.getStringArrayListExtra(EXTRA_PER_APP_PACKAGES) ?: emptyList())
                return START_STICKY
            }
            ACTION_START -> {
                val cfg = intent.getStringExtra(EXTRA_CONFIG) ?: return START_NOT_STICKY
                val workDir = intent.getStringExtra(EXTRA_WORKDIR) ?: filesDir.absolutePath
                startForeground(NOTIFICATION_ID, buildNotification("Meridian 隧道运行中"))
                startTunnelInternal(cfg, workDir,
                    intent.getStringExtra(EXTRA_PER_APP_MODE) ?: "all",
                    intent.getStringArrayListExtra(EXTRA_PER_APP_PACKAGES) ?: emptyList())
                return START_STICKY
            }
        }
        return START_NOT_STICKY
    }

    private fun startTunnelInternal(configJson: String, workDir: String,
        perAppMode: String, perAppPackages: List<String>) {
        try {
            lastError = null
            val mixedPort = extractMixedPort(configJson)
            establishTun(perAppMode, perAppPackages, mixedPort)

            if (!BoxMobileCore.isPresent()) {
                throw IllegalStateException("未找到 boxcore.aar，请先执行 ./scripts/build_core.sh android")
            }

            // Mobile VpnService manages its own TUN descriptor; strip duplicate desktop tun inbound if present
            val mobileConfig = stripDuplicateTunInbound(configJson)
            BoxMobileCore.start(mobileConfig, workDir)

            isTunnelRunning = true
            startedAtMs = System.currentTimeMillis()
        } catch (t: Throwable) {
            val cause = t.cause ?: t
            lastError = cause.message ?: cause.toString()
            isTunnelRunning = false
            tunInterface?.close()
            tunInterface = null
            stopForeground(STOP_FOREGROUND_REMOVE)
        }
    }

    /// 分应用名单属于 VpnService.Builder 的建立期参数，reload 无法原地修改，
    /// 名单变化时必须重建 TUN，否则界面里的选择不会真正生效。
    private fun establishTun(perAppMode: String, perAppPackages: List<String>, mixedPort: Int) {
        val builder = Builder()
            .setSession("Meridian")
            .setMtu(9000)
            .addAddress("172.19.0.1", 30)
            .addAddress("fdfe:dcba:9876::1", 126)
            .addDnsServer("1.1.1.1")
            .addRoute("0.0.0.0", 0)
            .addRoute("::", 0)

        val packages = perAppPackages.filter { it.isNotBlank() && it != packageName }.distinct()
        activePerAppMode = perAppMode
        activePerAppPackages = packages
        when (perAppMode) {
            "allowlist" -> {
                var allowedCount = 0
                for (pkg in packages) {
                    try {
                        builder.addAllowedApplication(pkg)
                        allowedCount++
                    } catch (_: android.content.pm.PackageManager.NameNotFoundException) {
                        // 应用可能已卸载；白名单全部失效时不能退化为全应用代理。
                    }
                }
                require(allowedCount > 0) { "请至少选择一个已安装的代理应用（不能是 Meridian 自身）" }
            }
            "disallowlist" -> {
                builder.addDisallowedApplication(packageName)
                for (pkg in packages) {
                    try {
                        builder.addDisallowedApplication(pkg)
                    } catch (_: android.content.pm.PackageManager.NameNotFoundException) {
                    }
                }
            }
            else -> builder.addDisallowedApplication(packageName)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && mixedPort > 0) {
            builder.setHttpProxy(ProxyInfo.buildDirectProxy("127.0.0.1", mixedPort))
        }

        tunInterface?.close()
        tunInterface = builder.establish()
            ?: throw IllegalStateException("Android VPN 授权失效，请重新连接")
    }

    private fun reloadTunnelInternal(configJson: String, workDir: String,
        perAppMode: String, perAppPackages: List<String>) {
        try {
            val packages = perAppPackages.filter { it.isNotBlank() && it != packageName }.distinct()
            if (perAppMode != activePerAppMode || packages != activePerAppPackages) {
                establishTun(perAppMode, packages, extractMixedPort(configJson))
            }
            val mobileConfig = stripDuplicateTunInbound(configJson)
            BoxMobileCore.reload(mobileConfig, workDir)
            lastError = null
        } catch (t: Throwable) {
            val cause = t.cause ?: t
            lastError = cause.message ?: cause.toString()
        }
    }

    private fun stopTunnelInternal() {
        BoxMobileCore.stop()
        try {
            tunInterface?.close()
        } catch (_: Throwable) {
        }
        tunInterface = null
        isTunnelRunning = false
        startedAtMs = 0L
        stopForeground(STOP_FOREGROUND_REMOVE)
    }

    override fun onRevoke() {
        stopTunnelInternal()
        super.onRevoke()
    }

    override fun onDestroy() {
        stopTunnelInternal()
        super.onDestroy()
    }

    private fun extractMixedPort(configJson: String): Int {
        return try {
            val root = JSONObject(configJson)
            val inbounds = root.optJSONArray("inbounds") ?: return 7890
            for (i in 0 until inbounds.length()) {
                val item = inbounds.optJSONObject(i) ?: continue
                if (item.optString("type") == "mixed") {
                    return item.optInt("listen_port", 7890)
                }
            }
            7890
        } catch (_: Throwable) {
            7890
        }
    }

    private fun stripDuplicateTunInbound(configJson: String): String {
        return try {
            val root = JSONObject(configJson)
            val inbounds = root.optJSONArray("inbounds") ?: return configJson
            val filtered = org.json.JSONArray()
            for (i in 0 until inbounds.length()) {
                val item = inbounds.optJSONObject(i) ?: continue
                if (item.optString("type") != "tun") {
                    filtered.put(item)
                }
            }
            root.put("inbounds", filtered)
            root.toString()
        } catch (_: Throwable) {
            configJson
        }
    }

    private fun buildNotification(contentText: String): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Meridian VPN 服务",
                NotificationManager.IMPORTANCE_LOW
            )
            manager.createNotificationChannel(channel)
        }
        val launchIntent = Intent(this, MainActivity::class.java)
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pendingIntent = PendingIntent.getActivity(this, 0, launchIntent, pendingFlags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        return builder
            .setContentTitle("Meridian")
            .setContentText(contentText)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .build()
    }
}
