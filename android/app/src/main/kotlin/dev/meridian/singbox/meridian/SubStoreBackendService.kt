package dev.meridian.singbox.merdian

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Binder
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Process
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 托管内置 Node.js + Sub-Store 完整后端的独立进程前台服务（`android:process=":substore"`）。
 *
 * 独立进程带来的两个关键收益：
 * 1. `nodejs-mobile` 的 `node::Start()` 在同一 OS 进程内只能运行一次；
 *    独立进程可在停止/重启时安全终止自身并释放端口与 V8 内存，实现无限次干净重启。
 * 2. 主 UI 进程未启用 Sub-Store 时不加载 `libnode.so`，零额外常驻内存。
 */
class SubStoreBackendService : Service() {
    companion object {
        const val ACTION_START = "dev.meridian.singbox.substore.START"
        const val ACTION_STOP = "dev.meridian.singbox.substore.STOP"

        const val EXTRA_PORT = "port"
        const val EXTRA_DATA_DIR = "dataDir"
        const val EXTRA_LOG_FILE = "logFile"

        private const val CHANNEL_ID = "meridian_substore"
        private const val NOTIFICATION_ID = 4093
        private const val ASSET_ROOT = "substore"
    }

    private val started = AtomicBoolean(false)
    private var logFile: File? = null
    private val binder = Binder()

    override fun onBind(intent: Intent?): IBinder = binder

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                appendLog("[meridian] 收到停止指令，正在关闭 Sub-Store 后端进程...")
                shutdownProcess()
                return START_NOT_STICKY
            }
            ACTION_START, null -> {
                val port = (intent?.getIntExtra(EXTRA_PORT, 3001) ?: 3001).coerceIn(1024, 65535)
                val dataDirPath = intent?.getStringExtra(EXTRA_DATA_DIR)?.takeIf { it.isNotBlank() }
                    ?: File(filesDir, "substore_data").absolutePath
                val logPath = intent?.getStringExtra(EXTRA_LOG_FILE)?.takeIf { it.isNotBlank() }
                    ?: File(File(filesDir, "substore"), "runtime.log").absolutePath

                startForegroundBanner(port)

                if (!started.compareAndSet(false, true)) {
                    appendLog("[meridian] Sub-Store 后端已在当前进程中运行")
                    return START_NOT_STICKY
                }

                val lf = File(logPath)
                lf.parentFile?.mkdirs()
                runCatching { lf.writeText("") }
                logFile = lf

                Thread({
                    runNodeBackend(port, File(dataDirPath), lf)
                }, "meridian-substore-node").start()
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        super.onDestroy()
        if (started.get()) {
            Handler(Looper.getMainLooper()).postDelayed({
                Process.killProcess(Process.myPid())
            }, 80)
        }
    }

    private fun runNodeBackend(port: Int, dataDir: File, logFile: File) {
        try {
            dataDir.mkdirs()
            val bundleDir = File(File(filesDir, "substore"), "bundle")
            appendLog("[meridian] 准备 Sub-Store 后端与前端资源...")
            extractAssetsIfNeeded(bundleDir)

            val entryJs = File(bundleDir, "android_entry.js")
            val frontendDir = File(bundleDir, "frontend")
            if (!entryJs.exists() || !File(bundleDir, "substore.js").exists()) {
                appendLog("[err] 未找到随包 Sub-Store 脚本资源")
                shutdownProcess()
                return
            }

            val env = linkedMapOf(
                "SUB_STORE_BACKEND_API_PORT" to port.toString(),
                "SUB_STORE_BACKEND_API_HOST" to "127.0.0.1",
                "SUB_STORE_CORS_ALLOWED_ORIGINS" to "http://127.0.0.1:$port,http://localhost:$port",
                "SUB_STORE_DATA_BASE_PATH" to dataDir.absolutePath,
                "SUB_STORE_FRONTEND_PATH" to frontendDir.absolutePath,
                "SUB_STORE_BACKEND_MERGE" to "true",
                "SUB_STORE_FRONTEND_BACKEND_PATH" to "/",
                "HOME" to dataDir.absolutePath,
                "TMPDIR" to cacheDir.absolutePath,
                "NODE_ENV" to "production",
            )

            appendLog("[meridian] 启动内嵌 Node.js 后端 (127.0.0.1:$port)...")
            val code = SubStoreNative.startNode(
                args = arrayOf("node", entryJs.absolutePath),
                env = env,
                logFilePath = logFile.absolutePath,
            )
            appendLog("[meridian] Node.js 进程退出，代码 $code")
        } catch (t: Throwable) {
            appendLog("[err] Sub-Store 启动异常: ${t.message ?: t}")
        } finally {
            shutdownProcess()
        }
    }

    private fun extractAssetsIfNeeded(targetDir: File) {
        val bundledStamp = readAssetText("$ASSET_ROOT/bundle_stamp.txt")?.trim().orEmpty()
        val stampFile = File(targetDir, "bundle_stamp.txt")
        val existingStamp = runCatching { stampFile.readText().trim() }.getOrNull().orEmpty()
        val ready = bundledStamp.isNotEmpty() &&
            existingStamp == bundledStamp &&
            File(targetDir, "substore.js").exists() &&
            File(targetDir, "android_entry.js").exists() &&
            File(targetDir, "frontend/index.html").exists()
        if (ready) {
            return
        }

        appendLog("[meridian] 首次运行或版本更新，正在释放 Sub-Store 资源 ($bundledStamp)...")
        if (targetDir.exists()) {
            targetDir.deleteRecursively()
        }
        targetDir.mkdirs()
        copyAssetTree(ASSET_ROOT, targetDir)
        if (bundledStamp.isNotEmpty()) {
            stampFile.writeText("$bundledStamp\n")
        }
        appendLog("[meridian] 资源释放完成")
    }

    private fun readAssetText(assetPath: String): String? = try {
        assets.open(assetPath).bufferedReader().use { it.readText() }
    } catch (_: Throwable) {
        null
    }

    private fun copyAssetTree(assetPath: String, dest: File) {
        val children = assets.list(assetPath)
        if (children == null || children.isEmpty()) {
            dest.parentFile?.mkdirs()
            assets.open(assetPath).use { input ->
                FileOutputStream(dest).use { output ->
                    input.copyTo(output, bufferSize = 32 * 1024)
                }
            }
            return
        }
        dest.mkdirs()
        for (child in children) {
            copyAssetTree("$assetPath/$child", File(dest, child))
        }
    }

    private fun appendLog(line: String) {
        val lf = logFile ?: return
        runCatching {
            lf.appendText("$line\n")
        }
    }

    private fun startForegroundBanner(port: Int) {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Meridian Sub-Store",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "本地 Sub-Store 后端服务状态"
                setShowBadge(false)
            }
            manager.createNotificationChannel(channel)
        }

        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        val pendingIntent = PendingIntent.getActivity(this, 1002, launchIntent, pendingFlags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setContentTitle("Meridian Sub-Store")
            .setContentText("本地后端运行中 · 127.0.0.1:$port")
            .setSmallIcon(android.R.drawable.stat_sys_upload_done)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun shutdownProcess() {
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        }
        runCatching { stopSelf() }
        Handler(Looper.getMainLooper()).postDelayed({
            Process.killProcess(Process.myPid())
        }, 60)
    }
}
