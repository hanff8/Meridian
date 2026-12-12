package dev.meridian.singbox.merdian

import android.app.Activity
import android.app.ActivityManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.ApplicationInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.Process
import android.provider.Settings
import android.util.Base64
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors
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
    private var pendingPerAppMode = "all"
    private var pendingPerAppPackages = arrayListOf<String>()
    private val appExecutor = Executors.newSingleThreadExecutor()
    private var substoreBound = false
    private val substoreServiceConn = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, service: IBinder?) {}
        override fun onServiceDisconnected(name: ComponentName?) {}
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        flutterEngine.platformViewsController.registry.registerViewFactory(
            SubStoreWebViewFactory.VIEW_TYPE,
            SubStoreWebViewFactory(flutterEngine.dartExecutor.binaryMessenger)
        )

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDataDir" -> {
                        result.success(filesDir.absolutePath)
                    }
                    "getVersion" -> {
                        result.success(BoxMobileCore.version())
                    }
                    "getInstalledApps" -> {
                        // 包管理器和图标压缩都可能很慢，不占用 Flutter/UI 线程。
                        appExecutor.execute {
                            val apps = try {
                                @Suppress("DEPRECATION")
                                packageManager.getInstalledApplications(0).map { app ->
                                    mapOf(
                                        "name" to packageManager.getApplicationLabel(app).toString(),
                                        "packageName" to app.packageName,
                                        "isSystem" to ((app.flags and ApplicationInfo.FLAG_SYSTEM) != 0),
                                        "iconBase64" to appIconBase64(app)
                                    )
                                }.sortedBy { it["name"].toString().lowercase() }
                            } catch (_: Exception) {
                                emptyList()
                            }
                            runOnUiThread { result.success(apps) }
                        }
                    }
                    "getDeviceAbi" -> {
                        result.success(try { Build.SUPPORTED_ABIS.firstOrNull() ?: "" } catch (_: Exception) { "" })
                    }
                    "getBatteryOptimizationStatus" -> {
                        result.success(try {
                            Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
                                getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName)
                        } catch (_: Exception) { false })
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        result.success(requestBatteryOptimizationExemption())
                    }
                    "openExternalUrl" -> {
                        val url = call.argument<String>("url")?.trim().orEmpty()
                        result.success(openExternalUrl(url))
                    }
                    "substoreCheckAvailable" -> {
                        result.success(checkAndroidSubStoreAvailable())
                    }
                    "substoreStart" -> {
                        val port = (call.argument<Number>("port")?.toInt() ?: 3001).coerceIn(1024, 65535)
                        val dataDir = call.argument<String>("dataDir")?.takeIf { it.isNotBlank() }
                            ?: File(filesDir, "substore_data").absolutePath
                        result.success(startAndroidSubStore(port, dataDir))
                    }
                    "substoreStop" -> {
                        stopAndroidSubStore()
                        result.success(true)
                    }
                    "substoreReadLogs" -> {
                        result.success(readAndroidSubStoreLogs())
                    }
                    "substoreIsRunning" -> {
                        result.success(isSubStoreProcessRunning())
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
                        if (pendingResult != null) {
                            result.success(mapOf("ok" to false, "error" to "正在等待 Android VPN 授权"))
                            return@setMethodCallHandler
                        }
                        val perAppMode = call.argument<String>("perAppMode") ?: "all"
                        val perAppPackages = ArrayList(call.argument<List<String>>("perAppPackages") ?: emptyList())
                        val prepareIntent = VpnService.prepare(this)
                        if (prepareIntent != null) {
                            pendingStartConfig = cfg
                            pendingWorkDir = workDir
                            pendingResult = result
                            pendingPerAppMode = perAppMode
                            pendingPerAppPackages = perAppPackages
                            @Suppress("DEPRECATION")
                            startActivityForResult(prepareIntent, VPN_PERMISSION_REQUEST)
                        } else {
                            dispatchStartService(cfg, workDir, perAppMode, perAppPackages, result)
                        }
                    }
                    "reloadVpn" -> {
                        val cfg = call.argument<String>("config") ?: "{}"
                        val workDir = call.argument<String>("workDir") ?: filesDir.absolutePath
                        val intent = Intent(this, BoxVpnService::class.java).apply {
                            action = BoxVpnService.ACTION_RELOAD
                            putExtra(BoxVpnService.EXTRA_CONFIG, cfg)
                            putExtra(BoxVpnService.EXTRA_WORKDIR, workDir)
                            putExtra(BoxVpnService.EXTRA_PER_APP_MODE, call.argument<String>("perAppMode") ?: "all")
                            putStringArrayListExtra(BoxVpnService.EXTRA_PER_APP_PACKAGES,
                                ArrayList(call.argument<List<String>>("perAppPackages") ?: emptyList()))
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

    private fun appIconBase64(app: ApplicationInfo): String = try {
        val bitmap = Bitmap.createBitmap(48, 48, Bitmap.Config.ARGB_8888)
        try {
            packageManager.getApplicationIcon(app).apply {
                setBounds(0, 0, 48, 48)
                draw(Canvas(bitmap))
            }
            ByteArrayOutputStream().use { stream ->
                bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream)
                Base64.encodeToString(stream.toByteArray(), Base64.NO_WRAP)
            }
        } finally {
            bitmap.recycle()
        }
    } catch (_: Exception) { "" }

    private fun requestBatteryOptimizationExemption(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        return try {
            startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                Uri.parse("package:$packageName")))
            true
        } catch (_: Exception) {
            try {
                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                true
            } catch (_: Exception) { false }
        }
    }

    private fun openExternalUrl(url: String): Boolean {
        if (!url.startsWith("http://") && !url.startsWith("https://")) return false
        return try {
            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun substoreLogFile(): File = File(File(filesDir, "substore"), "runtime.log")

    private fun checkAndroidSubStoreAvailable(): Map<String, Any> {
        val nativeDir = File(applicationInfo.nativeLibraryDir)
        val hasNode = File(nativeDir, "libnode.so").exists()
        val hasJni = File(nativeDir, "libsubstore_jni.so").exists()
        val hasAsset = try {
            assets.open("substore/substore.js").use { true }
        } catch (_: Throwable) {
            false
        }
        val available = hasNode && hasJni && hasAsset
        val reason = when {
            available -> ""
            !hasNode || !hasJni -> "当前 APK 未打包内嵌 Node.js 运行时（libnode.so）"
            else -> "当前 APK 缺少 Sub-Store 脚本资源（assets/substore/substore.js）"
        }
        return mapOf(
            "available" to available,
            "reason" to reason,
            "dataDir" to File(filesDir, "substore_data").absolutePath,
        )
    }

    private fun startAndroidSubStore(port: Int, dataDir: String): Map<String, Any> {
        val check = checkAndroidSubStoreAvailable()
        if (check["available"] != true) {
            return mapOf(
                "ok" to false,
                "error" to (check["reason"]?.toString() ?: "内嵌 Sub-Store 不可用"),
            )
        }
        return try {
            unbindSubStoreService()
            killStaleSubStoreProcess()
            val logFile = substoreLogFile()
            logFile.parentFile?.mkdirs()
            runCatching { logFile.writeText("") }
            val intent = Intent(this, SubStoreBackendService::class.java).apply {
                action = SubStoreBackendService.ACTION_START
                putExtra(SubStoreBackendService.EXTRA_PORT, port)
                putExtra(SubStoreBackendService.EXTRA_DATA_DIR, dataDir)
                putExtra(SubStoreBackendService.EXTRA_LOG_FILE, logFile.absolutePath)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(intent)
            } else {
                startService(intent)
            }
            // 绑定到主 Activity，把 :substore 进程优先级与前台界面绑定，
            // 防止 ColorOS Nirvana 等系统清理器把独立进程误判为后台空转进程回收。
            bindSubStoreService()
            mapOf("ok" to true, "logFile" to logFile.absolutePath)
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to (t.message ?: t.toString()))
        }
    }

    private fun bindSubStoreService() {
        if (substoreBound) return
        runCatching {
            val bindIntent = Intent(this, SubStoreBackendService::class.java)
            substoreBound = bindService(
                bindIntent,
                substoreServiceConn,
                Context.BIND_AUTO_CREATE or Context.BIND_IMPORTANT,
            )
        }
    }

    private fun unbindSubStoreService() {
        if (!substoreBound) return
        substoreBound = false
        runCatching { unbindService(substoreServiceConn) }
    }

    private fun isSubStoreProcessRunning(): Boolean {
        return runCatching {
            val am = getSystemService(ActivityManager::class.java) ?: return false
            val targetName = "$packageName:substore"
            am.runningAppProcesses.orEmpty().any {
                it.processName == targetName && it.pid != Process.myPid()
            }
        }.getOrDefault(false)
    }

    private fun stopAndroidSubStore() {
        unbindSubStoreService()
        if (isSubStoreProcessRunning()) {
            runCatching {
                val intent = Intent(this, SubStoreBackendService::class.java).apply {
                    action = SubStoreBackendService.ACTION_STOP
                }
                startService(intent)
            }
        }
        runCatching {
            stopService(Intent(this, SubStoreBackendService::class.java))
        }
        killStaleSubStoreProcess()
    }

    private fun killStaleSubStoreProcess() {
        runCatching {
            val am = getSystemService(ActivityManager::class.java) ?: return
            val targetName = "$packageName:substore"
            for (proc in am.runningAppProcesses.orEmpty()) {
                if (proc.processName == targetName && proc.pid != Process.myPid()) {
                    Process.killProcess(proc.pid)
                }
            }
        }
    }

    private fun readAndroidSubStoreLogs(): List<String> {
        val f = substoreLogFile()
        if (!f.exists()) return emptyList()
        return try {
            val lines = f.readLines()
            if (lines.size > 500) lines.takeLast(500) else lines
        } catch (_: Throwable) {
            emptyList()
        }
    }

    override fun onDestroy() {
        unbindSubStoreService()
        appExecutor.shutdown()
        pendingResult?.success(mapOf("ok" to false, "error" to "Android VPN 授权页面已关闭"))
        pendingResult = null
        super.onDestroy()
    }

    private fun dispatchStartService(
        configJson: String,
        workDir: String,
        perAppMode: String,
        perAppPackages: ArrayList<String>,
        result: MethodChannel.Result
    ) {
        val intent = Intent(this, BoxVpnService::class.java).apply {
            action = BoxVpnService.ACTION_START
            putExtra(BoxVpnService.EXTRA_CONFIG, configJson)
            putExtra(BoxVpnService.EXTRA_WORKDIR, workDir)
            putExtra(BoxVpnService.EXTRA_PER_APP_MODE, perAppMode)
            putStringArrayListExtra(BoxVpnService.EXTRA_PER_APP_PACKAGES, perAppPackages)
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
            val perAppMode = pendingPerAppMode
            val perAppPackages = pendingPerAppPackages
            pendingPerAppMode = "all"
            pendingPerAppPackages = arrayListOf()
            pendingResult = null
            pendingStartConfig = null
            pendingWorkDir = null

            if (res != null) {
                if (resultCode == Activity.RESULT_OK && cfg != null && dir != null) {
                    dispatchStartService(cfg, dir, perAppMode, perAppPackages, res)
                } else {
                    res.success(mapOf("ok" to false, "error" to "用户取消了 Android VPN 授权"))
                }
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }
}
