package io.github.imzlzl.dsh_mobile

import android.annotation.SuppressLint
import android.app.AlertDialog
import android.content.Context
import android.graphics.Color
import android.view.View
import android.webkit.JsResult
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.ByteArrayInputStream

/**
 * 离线沙箱 HTML 预览（`dsh-html-view`）：给 `ui/html_preview_page.dart` 用。
 *
 * 不引第三方 WebView 插件（保持本仓"两端零第三方平台插件、不卡鸿蒙 fork"的边界）。
 * 安全边界（用户数据只在本地渲染，不落到网络）：
 * - 允许内联 CSS / JS / data: 图片与字体（让 LLM 生成的交互页面可运行）；
 * - 禁止 `http(s)://` / `file://` / `content://` 的全部请求（`blockNetworkLoads` +
 *   `shouldInterceptRequest` 双保险）与外部跳转（`shouldOverrideUrlLoading` 恒拦）；
 * - 禁止文件访问与跨源文件访问。
 *
 * Note: 取舍见 `.agents/notes/implemented/2026-12-17-image-and-html-preview.md`。
 */
class DshHtmlViewFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        DshHtmlView(context, args as? Map<*, *>)
}

@SuppressLint("SetJavaScriptEnabled", "ViewConstructor")
class DshHtmlView(context: Context, args: Map<*, *>?) : PlatformView {
    private val blockedBody = ByteArray(0)

    private fun blocked(): WebResourceResponse =
        WebResourceResponse("text/plain", "utf-8", 403, "Forbidden", emptyMap(), ByteArrayInputStream(blockedBody))

    private val webView = WebView(context).apply {
        setBackgroundColor(Color.WHITE)
        settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            builtInZoomControls = false
            displayZoomControls = false
            loadWithOverviewMode = true
            useWideViewPort = true
            mediaPlaybackRequiresUserGesture = true
            blockNetworkLoads = true
            blockNetworkImage = true
            @Suppress("DEPRECATION")
            allowFileAccessFromFileURLs = false
            @Suppress("DEPRECATION")
            allowUniversalAccessFromFileURLs = false
        }
        webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(
                view: WebView?,
                request: WebResourceRequest?,
            ): WebResourceResponse? {
                val url = request?.url ?: return blocked()
                val scheme = url.scheme?.lowercase() ?: ""
                return when (scheme) {
                    "http", "https", "file", "content" -> blocked()
                    else -> super.shouldInterceptRequest(view, request)
                }
            }

            override fun shouldOverrideUrlLoading(
                view: WebView?,
                request: WebResourceRequest?,
            ): Boolean = true

            @Suppress("DEPRECATION")
            override fun shouldOverrideUrlLoading(view: WebView?, url: String?): Boolean = true
        }
        webChromeClient = object : WebChromeClient() {
            override fun onJsAlert(
                view: WebView?,
                url: String?,
                message: String?,
                result: JsResult?,
            ): Boolean {
                val dialogContext = view?.context ?: context
                AlertDialog.Builder(dialogContext)
                    .setMessage(message ?: "")
                    .setPositiveButton("确定") { _, _ -> result?.confirm() }
                    .setOnCancelListener { result?.cancel() }
                    .show()
                return true
            }

            override fun onJsConfirm(
                view: WebView?,
                url: String?,
                message: String?,
                result: JsResult?,
            ): Boolean {
                val dialogContext = view?.context ?: context
                AlertDialog.Builder(dialogContext)
                    .setMessage(message ?: "")
                    .setPositiveButton("确定") { _, _ -> result?.confirm() }
                    .setNegativeButton("取消") { _, _ -> result?.cancel() }
                    .setOnCancelListener { result?.cancel() }
                    .show()
                return true
            }
        }
    }

    init {
        val html = args?.get("html") as? String ?: ""
        webView.loadDataWithBaseURL("https://dsh-preview.local/", html, "text/html", "UTF-8", null)
    }

    override fun getView(): View = webView

    override fun dispose() {
        webView.stopLoading()
        webView.destroy()
    }
}
