package dev.meridian.singbox.merdian

/**
 * 仅在独立的 `:substore` 进程中加载 libnode.so / libsubstore_jni.so，
 * 避免主 UI 进程常驻 Node.js V8 运行时内存，且支持通过退出 `:substore` 进程干净重启。
 */
object SubStoreNative {
    @Volatile
    private var loaded = false

    @Volatile
    private var loadError: String? = null

    fun ensureLoaded(): Boolean {
        if (loaded) return true
        synchronized(this) {
            if (loaded) return true
            return try {
                System.loadLibrary("c++_shared")
                System.loadLibrary("node")
                System.loadLibrary("substore_jni")
                loaded = nativeAvailable()
                loaded
            } catch (t: Throwable) {
                loadError = t.message ?: t.toString()
                false
            }
        }
    }

    fun lastLoadError(): String? = loadError

    fun startNode(
        args: Array<String>,
        env: Map<String, String>,
        logFilePath: String,
    ): Int {
        if (!ensureLoaded()) {
            throw UnsatisfiedLinkError(loadError ?: "Failed to load libnode / libsubstore_jni")
        }
        val keys = ArrayList<String>(env.size)
        val values = ArrayList<String>(env.size)
        for ((k, v) in env) {
            keys.add(k)
            values.add(v)
        }
        return startNodeWithArguments(
            args,
            keys.toTypedArray(),
            values.toTypedArray(),
            logFilePath,
        )
    }

    private external fun nativeAvailable(): Boolean

    private external fun startNodeWithArguments(
        arguments: Array<String>,
        envKeys: Array<String>,
        envValues: Array<String>,
        logFilePath: String,
    ): Int
}
