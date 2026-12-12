package dev.meridian.singbox.merdian

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.net.ConnectivityManager
import android.net.IpPrefix
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.ProxyInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import org.json.JSONArray
import org.json.JSONObject
import java.lang.reflect.Proxy
import java.net.Inet4Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.util.concurrent.Executors

object BoxMobileCore {
    private const val CLASS_NAME = "boxmobile.Boxmobile"
    private const val BRIDGE_INTERFACE = "boxmobile.PlatformBridge"
    private const val LISTENER_INTERFACE = "boxmobile.InterfaceUpdateListener"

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

    fun registerPlatformBridge(bridge: AndroidPlatformBridge?) {
        val coreClass = clazz()
        val bridgeClass = Class.forName(BRIDGE_INTERFACE)
        if (bridge == null) {
            coreClass.getMethod("registerPlatformBridge", bridgeClass).invoke(null, null)
            return
        }
        val proxy = Proxy.newProxyInstance(
            bridgeClass.classLoader,
            arrayOf(bridgeClass)
        ) { proxyInstance, method, args ->
            when (method.name.lowercase()) {
                "protectsocket" -> bridge.protectSocket((args?.getOrNull(0) as? Number)?.toInt() ?: -1)
                "opentun" -> bridge.openTun(args?.getOrNull(0) as? String ?: "{}")
                "startdefaultinterfacemonitor" -> {
                    bridge.startDefaultInterfaceMonitor(args?.getOrNull(0))
                    null
                }
                "closedefaultinterfacemonitor" -> {
                    bridge.closeDefaultInterfaceMonitor()
                    null
                }
                "getinterfacesjson" -> bridge.getInterfacesJson()
                "cleardnscache" -> {
                    bridge.clearDnsCache()
                    null
                }
                "tostring" -> "MeridianAndroidPlatformBridge"
                "hashcode" -> System.identityHashCode(proxyInstance)
                "equals" -> args?.getOrNull(0) === proxyInstance
                else -> null
            }
        }
        coreClass.getMethod("registerPlatformBridge", bridgeClass).invoke(null, proxy)
    }

    fun notifyDefaultInterface(
        listener: Any,
        interfaceName: String,
        interfaceIndex: Int,
        isExpensive: Boolean,
        isConstrained: Boolean
    ) {
        // 必须通过公开接口 InterfaceUpdateListener 查找方法，避免直接反射 private proxy 类触发 IllegalAccessException。
        val listenerClass = Class.forName(LISTENER_INTERFACE)
        listenerClass.getMethod(
            "updateDefaultInterface",
            String::class.java,
            Int::class.javaPrimitiveType,
            Boolean::class.javaPrimitiveType,
            Boolean::class.javaPrimitiveType
        ).invoke(listener, interfaceName, interfaceIndex, isExpensive, isConstrained)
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

interface AndroidPlatformBridge {
    fun protectSocket(fd: Int): Boolean
    fun openTun(optionsJson: String): Int
    fun startDefaultInterfaceMonitor(listener: Any?)
    fun closeDefaultInterfaceMonitor()
    fun getInterfacesJson(): String
    fun clearDnsCache()
}

class BoxVpnService : VpnService(), AndroidPlatformBridge {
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

    private val vpnExecutor = Executors.newSingleThreadExecutor()
    private val monitorLock = Any()

    private var tunInterface: ParcelFileDescriptor? = null
    private var activePerAppMode = "all"
    private var activePerAppPackages = emptyList<String>()
    private var activeMixedPort = 7890
    private var defaultNetworkCallback: ConnectivityManager.NetworkCallback? = null
    private var interfaceListener: Any? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                vpnExecutor.execute {
                    stopTunnelInternal()
                    stopSelf()
                }
                return START_NOT_STICKY
            }
            ACTION_RELOAD -> {
                val cfg = intent.getStringExtra(EXTRA_CONFIG) ?: return START_STICKY
                val workDir = intent.getStringExtra(EXTRA_WORKDIR) ?: filesDir.absolutePath
                val mode = intent.getStringExtra(EXTRA_PER_APP_MODE) ?: "all"
                val pkgs = intent.getStringArrayListExtra(EXTRA_PER_APP_PACKAGES) ?: emptyList()
                vpnExecutor.execute {
                    reloadTunnelInternal(cfg, workDir, mode, pkgs)
                }
                return START_STICKY
            }
            ACTION_START -> {
                val cfg = intent.getStringExtra(EXTRA_CONFIG) ?: return START_NOT_STICKY
                val workDir = intent.getStringExtra(EXTRA_WORKDIR) ?: filesDir.absolutePath
                val mode = intent.getStringExtra(EXTRA_PER_APP_MODE) ?: "all"
                val pkgs = intent.getStringArrayListExtra(EXTRA_PER_APP_PACKAGES) ?: emptyList()
                startForeground(NOTIFICATION_ID, buildNotification("Meridian 隧道运行中"))
                vpnExecutor.execute {
                    startTunnelInternal(cfg, workDir, mode, pkgs)
                }
                return START_STICKY
            }
        }
        return START_NOT_STICKY
    }

    private fun startTunnelInternal(
        configJson: String,
        workDir: String,
        perAppMode: String,
        perAppPackages: List<String>
    ) {
        try {
            lastError = null
            if (!BoxMobileCore.isPresent()) {
                throw IllegalStateException("未找到 boxcore.aar，请先执行 ./scripts/build_core.sh android")
            }

            activePerAppMode = perAppMode
            activePerAppPackages = perAppPackages.filter { it.isNotBlank() && it != packageName }.distinct()
            activeMixedPort = extractMixedPort(configJson)

            // 必须先注册 Android PlatformBridge，sing-box 才会通过 ConnectivityManager 与
            // VpnService.protect/Builder 接管网络监控、出站保护和 TUN，不再触碰被 Android 禁止的 netlink。
            BoxMobileCore.registerPlatformBridge(this)

            val mobileConfig = prepareAndroidConfig(configJson)
            BoxMobileCore.start(mobileConfig, workDir)

            isTunnelRunning = true
            startedAtMs = System.currentTimeMillis()
        } catch (t: Throwable) {
            val cause = unwrapThrowable(t)
            lastError = cause.message ?: cause.toString()
            isTunnelRunning = false
            closeDefaultInterfaceMonitor()
            closeTunDescriptor()
            stopForeground(STOP_FOREGROUND_REMOVE)
        }
    }

    private fun reloadTunnelInternal(
        configJson: String,
        workDir: String,
        perAppMode: String,
        perAppPackages: List<String>
    ) {
        try {
            activePerAppMode = perAppMode
            activePerAppPackages = perAppPackages.filter { it.isNotBlank() && it != packageName }.distinct()
            activeMixedPort = extractMixedPort(configJson)

            BoxMobileCore.registerPlatformBridge(this)
            val mobileConfig = prepareAndroidConfig(configJson)
            BoxMobileCore.reload(mobileConfig, workDir)
            lastError = null
        } catch (t: Throwable) {
            val cause = unwrapThrowable(t)
            lastError = cause.message ?: cause.toString()
        }
    }

    private fun stopTunnelInternal() {
        try {
            BoxMobileCore.stop()
        } catch (_: Throwable) {
        }
        try {
            BoxMobileCore.registerPlatformBridge(null)
        } catch (_: Throwable) {
        }
        closeDefaultInterfaceMonitor()
        closeTunDescriptor()
        isTunnelRunning = false
        startedAtMs = 0L
        stopForeground(STOP_FOREGROUND_REMOVE)
    }

    private fun closeTunDescriptor() {
        try {
            tunInterface?.close()
        } catch (_: Throwable) {
        }
        tunInterface = null
    }

    private fun unwrapThrowable(t: Throwable): Throwable {
        var current = t
        while (current.cause != null && (current is java.lang.reflect.InvocationTargetException || current.message.isNullOrBlank())) {
            current = current.cause!!
        }
        return current
    }

    // -------------------------------------------------------------------------
    // AndroidPlatformBridge（供 Go 侧 sing-box 回调）
    // -------------------------------------------------------------------------

    override fun protectSocket(fd: Int): Boolean {
        if (fd < 0) return false
        return try {
            protect(fd)
        } catch (_: Throwable) {
            false
        }
    }

    override fun openTun(optionsJson: String): Int {
        val opts = try {
            JSONObject(optionsJson)
        } catch (_: Throwable) {
            JSONObject()
        }
        val mtu = opts.optInt("mtu", 9000).coerceIn(1280, 9000)
        val builder = Builder()
            .setSession("Meridian")
            .setMtu(mtu)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            builder.setMetered(false)
        }

        val inet4Addrs = jsonStringList(opts.optJSONArray("inet4Address"))
            .ifEmpty { listOf("172.19.0.1/30") }
        val inet6Addrs = jsonStringList(opts.optJSONArray("inet6Address"))

        var dnsPeer: String? = null
        for (cidr in inet4Addrs) {
            val parsed = parseCidr(cidr) ?: continue
            builder.addAddress(parsed.first, parsed.second)
            if (dnsPeer == null) {
                dnsPeer = nextIpv4Address(parsed.first)
            }
        }
        for (cidr in inet6Addrs) {
            val parsed = parseCidr(cidr) ?: continue
            builder.addAddress(parsed.first, parsed.second)
        }

        // 将系统 DNS 指向 TUN 网段对端地址（如 172.19.0.2），让设备 DNS 流量进入 TUN 后被 sing-box hijack-dns 接管。
        builder.addDnsServer(dnsPeer ?: "172.19.0.2")

        val autoRoute = opts.optBoolean("autoRoute", true)
        if (autoRoute) {
            val v4Routes = jsonStringList(opts.optJSONArray("inet4RouteAddress"))
            val v6Routes = jsonStringList(opts.optJSONArray("inet6RouteAddress"))
            if (v4Routes.isEmpty() && v6Routes.isEmpty()) {
                builder.addRoute("0.0.0.0", 0)
                if (inet6Addrs.isNotEmpty()) {
                    builder.addRoute("::", 0)
                }
            } else {
                for (cidr in v4Routes) {
                    val parsed = parseCidr(cidr) ?: continue
                    builder.addRoute(parsed.first, parsed.second)
                }
                for (cidr in v6Routes) {
                    val parsed = parseCidr(cidr) ?: continue
                    builder.addRoute(parsed.first, parsed.second)
                }
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val excludes = jsonStringList(opts.optJSONArray("inet4RouteExcludeAddress")) +
                    jsonStringList(opts.optJSONArray("inet6RouteExcludeAddress"))
                for (cidr in excludes) {
                    val parsed = parseCidr(cidr) ?: continue
                    try {
                        builder.excludeRoute(IpPrefix(InetAddress.getByName(parsed.first), parsed.second))
                    } catch (_: Throwable) {
                    }
                }
            }
        }

        applyPerAppRules(builder)

        val proxyPort = opts.optInt("httpProxyPort", 0).let { if (it > 0) it else activeMixedPort }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && proxyPort > 0) {
            val proxyHost = opts.optString("httpProxyServer", "127.0.0.1").ifBlank { "127.0.0.1" }
            builder.setHttpProxy(ProxyInfo.buildDirectProxy(proxyHost, proxyPort))
        }

        closeTunDescriptor()
        val pfd = builder.establish()
            ?: throw IllegalStateException("Android VPN 授权失效，请重新连接")
        tunInterface = pfd
        return pfd.fd
    }

    private fun applyPerAppRules(builder: Builder) {
        when (activePerAppMode) {
            "allowlist" -> {
                var allowedCount = 0
                for (pkg in activePerAppPackages) {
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
                for (pkg in activePerAppPackages) {
                    try {
                        builder.addDisallowedApplication(pkg)
                    } catch (_: android.content.pm.PackageManager.NameNotFoundException) {
                    }
                }
            }
            else -> builder.addDisallowedApplication(packageName)
        }
    }

    override fun startDefaultInterfaceMonitor(listener: Any?) {
        val cm = getSystemService(ConnectivityManager::class.java) ?: return
        synchronized(monitorLock) {
            unregisterNetworkCallbackLocked(cm)
            interfaceListener = listener
            val callback = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    notifyDefaultNetwork(cm, network)
                }

                override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
                    notifyDefaultNetwork(cm, network, linkProperties)
                }

                override fun onCapabilitiesChanged(network: Network, networkCapabilities: NetworkCapabilities) {
                    notifyDefaultNetwork(cm, network, caps = networkCapabilities)
                }

                override fun onLost(network: Network) {
                    val active = cm.activeNetwork
                    if (active == null) {
                        invokeInterfaceListener("", -1, isExpensive = false, isConstrained = false)
                    } else {
                        notifyDefaultNetwork(cm, active)
                    }
                }
            }
            defaultNetworkCallback = callback
            try {
                cm.registerDefaultNetworkCallback(callback)
            } catch (_: Throwable) {
            }
        }
        // 立即推送一次当前活跃网络，确保 sing-box 启动瞬间就能拿到默认出口网卡。
        cm.activeNetwork?.let { notifyDefaultNetwork(cm, it) }
    }

    override fun closeDefaultInterfaceMonitor() {
        val cm = getSystemService(ConnectivityManager::class.java) ?: return
        synchronized(monitorLock) {
            unregisterNetworkCallbackLocked(cm)
            interfaceListener = null
        }
    }

    private fun unregisterNetworkCallbackLocked(cm: ConnectivityManager) {
        val cb = defaultNetworkCallback ?: return
        defaultNetworkCallback = null
        try {
            cm.unregisterNetworkCallback(cb)
        } catch (_: Throwable) {
        }
    }

    private fun notifyDefaultNetwork(
        cm: ConnectivityManager,
        network: Network,
        lp: LinkProperties? = null,
        caps: NetworkCapabilities? = null
    ) {
        try {
            val capabilities = caps ?: cm.getNetworkCapabilities(network) ?: return
            if (!capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)) return
            val linkProps = lp ?: cm.getLinkProperties(network) ?: return
            val ifName = linkProps.interfaceName ?: return
            if (ifName.isBlank()) return
            val ifIndex = try {
                NetworkInterface.getByName(ifName)?.index ?: -1
            } catch (_: Throwable) {
                -1
            }
            if (ifIndex < 0) return
            val isExpensive = !capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
            invokeInterfaceListener(ifName, ifIndex, isExpensive, false)
        } catch (_: Throwable) {
        }
    }

    private fun invokeInterfaceListener(
        interfaceName: String,
        interfaceIndex: Int,
        isExpensive: Boolean,
        isConstrained: Boolean
    ) {
        val listener = synchronized(monitorLock) { interfaceListener } ?: return
        try {
            BoxMobileCore.notifyDefaultInterface(
                listener,
                interfaceName,
                interfaceIndex,
                isExpensive,
                isConstrained
            )
        } catch (_: Throwable) {
        }
    }

    override fun getInterfacesJson(): String {
        val cm = getSystemService(ConnectivityManager::class.java) ?: return "[]"
        val result = JSONArray()
        val seenNames = HashSet<String>()
        @Suppress("DEPRECATION")
        val networks = try {
            cm.allNetworks
        } catch (_: Throwable) {
            emptyArray()
        }
        for (network in networks) {
            try {
                val caps = cm.getNetworkCapabilities(network) ?: continue
                if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)) continue
                val lp = cm.getLinkProperties(network) ?: continue
                val ifName = lp.interfaceName?.trim().orEmpty()
                if (ifName.isEmpty() || !seenNames.add(ifName)) continue

                val netIf = try {
                    NetworkInterface.getByName(ifName)
                } catch (_: Throwable) {
                    null
                }
                val index = netIf?.index ?: continue
                val mtu = when {
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && lp.mtu > 0 -> lp.mtu
                    (netIf.mtu) > 0 -> netIf.mtu
                    else -> 1500
                }

                var flags = 0
                if (netIf.isUp) flags = flags or 1 or 32 // FlagUp | FlagRunning
                if (netIf.isLoopback) flags = flags or 4
                if (netIf.isPointToPoint) flags = flags or 8
                if (netIf.supportsMulticast()) flags = flags or 16
                if (!netIf.isLoopback && !netIf.isPointToPoint) flags = flags or 2 // FlagBroadcast

                val type = when {
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> 0
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> 1
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> 2
                    else -> 3
                }

                val addresses = JSONArray()
                for (la in lp.linkAddresses) {
                    val host = la.address?.hostAddress?.substringBefore('%') ?: continue
                    addresses.put("$host/${la.prefixLength}")
                }
                val dnsServers = JSONArray()
                for (dns in lp.dnsServers) {
                    dns.hostAddress?.substringBefore('%')?.let { dnsServers.put(it) }
                }
                val gateways = JSONArray()
                for (route in lp.routes) {
                    val gw = route.gateway?.hostAddress?.substringBefore('%') ?: continue
                    if (gw.isNotEmpty() && gw != "0.0.0.0" && gw != "::") {
                        gateways.put(gw)
                    }
                }

                val obj = JSONObject()
                    .put("index", index)
                    .put("mtu", mtu)
                    .put("name", ifName)
                    .put("addresses", addresses)
                    .put("flags", flags)
                    .put("type", type)
                    .put("dnsServers", dnsServers)
                    .put("gateways", gateways)
                    .put("metered", !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED))
                result.put(obj)
            } catch (_: Throwable) {
            }
        }
        return result.toString()
    }

    override fun clearDnsCache() {
        // Android DNS cache is managed by system resolver; no-op.
    }

    override fun onRevoke() {
        vpnExecutor.execute {
            stopTunnelInternal()
            stopSelf()
        }
        super.onRevoke()
    }

    override fun onDestroy() {
        stopTunnelInternal()
        vpnExecutor.shutdownNow()
        super.onDestroy()
    }

    // -------------------------------------------------------------------------
    // Android 配置归一化：确保存在受 VpnService 托管的 tun 入站
    // -------------------------------------------------------------------------

    private fun prepareAndroidConfig(configJson: String): String {
        return try {
            val root = JSONObject(configJson)
            val inbounds = root.optJSONArray("inbounds") ?: JSONArray().also { root.put("inbounds", it) }
            var foundTun = false
            for (i in 0 until inbounds.length()) {
                val item = inbounds.optJSONObject(i) ?: continue
                if (item.optString("type") == "tun") {
                    foundTun = true
                    item.remove("interface_name")
                    val mtu = item.optInt("mtu", 9000)
                    if (mtu <= 0 || mtu > 9000) item.put("mtu", 9000)
                    item.put("auto_route", true)
                    item.put("strict_route", false)
                    if (!item.has("address") && !item.has("inet4_address")) {
                        item.put("address", JSONArray().put("172.19.0.1/30").put("fdfe:dcba:9876::1/126"))
                    }
                }
            }
            if (!foundTun) {
                val tunInbound = JSONObject()
                    .put("type", "tun")
                    .put("tag", "tun-in")
                    .put("address", JSONArray().put("172.19.0.1/30").put("fdfe:dcba:9876::1/126"))
                    .put("mtu", 9000)
                    .put("auto_route", true)
                    .put("strict_route", false)
                    .put("stack", "gvisor")
                inbounds.put(tunInbound)
            }
            root.toString()
        } catch (_: Throwable) {
            configJson
        }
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

    private fun jsonStringList(array: JSONArray?): List<String> {
        if (array == null) return emptyList()
        val list = ArrayList<String>(array.length())
        for (i in 0 until array.length()) {
            val v = array.optString(i, "").trim()
            if (v.isNotEmpty()) list.add(v)
        }
        return list
    }

    private fun parseCidr(raw: String): Pair<String, Int>? {
        val parts = raw.trim().split("/")
        if (parts.size != 2) return null
        val ip = parts[0].trim()
        val prefix = parts[1].trim().toIntOrNull() ?: return null
        if (ip.isEmpty() || prefix < 0) return null
        return ip to prefix
    }

    private fun nextIpv4Address(ip: String): String? {
        return try {
            val addr = InetAddress.getByName(ip)
            if (addr !is Inet4Address) return null
            val bytes = addr.address
            val last = (bytes[3].toInt() and 0xFF)
            if (last >= 254) return null
            bytes[3] = (last + 1).toByte()
            InetAddress.getByAddress(bytes).hostAddress
        } catch (_: Throwable) {
            null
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
