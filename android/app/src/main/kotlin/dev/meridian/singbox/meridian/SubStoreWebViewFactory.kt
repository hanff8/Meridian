package dev.meridian.singbox.merdian

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.view.View
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/// Android 原生 Sub-Store 内嵌 WebView PlatformView。
///
/// 直接复用系统 WebView，零额外 Flutter 插件依赖、几乎 0 包体增量；
/// 开启 DOM Storage 与 Mixed Content 兼容模式以完整支持 Sub-Store Vue 前端
/// 连接局域网 HTTP 后端或 HTTPS 远端后端。
class SubStoreWebViewFactory(
    private val messenger: BinaryMessenger
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    companion object {
        const val VIEW_TYPE = "dev.meridian.singbox/substore_webview"
    }

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        @Suppress("UNCHECKED_CAST")
        val params = args as? Map<String, Any?> ?: emptyMap()
        val initialUrl = (params["url"] as? String)?.trim().orEmpty()
        return SubStoreWebView(context, messenger, viewId, initialUrl)
    }
}

class SubStoreWebView(
    context: Context,
    messenger: BinaryMessenger,
    viewId: Int,
    initialUrl: String
) : PlatformView, MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, "dev.meridian.singbox/substore_webview_$viewId")
    private val webView: WebView = WebView(context)

    init {
        configureWebView()
        channel.setMethodCallHandler(this)
        if (initialUrl.isNotEmpty()) {
            webView.loadUrl(initialUrl)
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun configureWebView() {
        webView.setBackgroundColor(Color.TRANSPARENT)
        val s = webView.settings
        s.javaScriptEnabled = true
        s.domStorageEnabled = true
        s.useWideViewPort = true
        s.loadWithOverviewMode = true
        s.builtInZoomControls = false
        s.displayZoomControls = false
        s.mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE

        webView.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                channel.invokeMethod("onProgress", newProgress)
            }
        }
        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView?,
                request: WebResourceRequest?
            ): Boolean {
                // 保持 Sub-Store 内所有 http(s) 导航留在内嵌视图内。
                val scheme = request?.url?.scheme?.lowercase() ?: return false
                return scheme != "http" && scheme != "https"
            }

            override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                channel.invokeMethod("onPageStarted", url ?: "")
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                channel.invokeMethod(
                    "onPageFinished",
                    mapOf(
                        "url" to (url ?: ""),
                        "canGoBack" to (view?.canGoBack() == true)
                    )
                )
            }

            override fun onReceivedError(
                view: WebView?,
                request: WebResourceRequest?,
                error: WebResourceError?
            ) {
                if (request?.isForMainFrame == true) {
                    val desc = error?.description?.toString() ?: "页面加载失败"
                    channel.invokeMethod("onError", desc)
                }
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "loadUrl" -> {
                val url = call.argument<String>("url")?.trim().orEmpty()
                if (url.isNotEmpty()) webView.loadUrl(url)
                result.success(null)
            }
            "reload" -> {
                webView.reload()
                result.success(null)
            }
            "goBack" -> {
                val moved = if (webView.canGoBack()) {
                    webView.goBack()
                    true
                } else {
                    false
                }
                result.success(moved)
            }
            "canGoBack" -> {
                result.success(webView.canGoBack())
            }
            "currentUrl" -> {
                result.success(webView.url ?: "")
            }
            else -> result.notImplemented()
        }
    }

    override fun getView(): View = webView

    override fun dispose() {
        channel.setMethodCallHandler(null)
        try {
            webView.stopLoading()
            webView.destroy()
        } catch (_: Throwable) {
        }
    }
}
