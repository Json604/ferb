package com.ferb.app.terminal

import android.annotation.SuppressLint
import android.graphics.Color as AndroidColor
import android.os.Handler
import android.os.Looper
import android.view.ViewGroup
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.viewinterop.AndroidView
import org.json.JSONObject

/** What Terminal draws into: xterm.js in a WebView ([XtermSurface]), or a test's stand-in. Main thread only. */
interface TerminalSurface {
    /** Clears the terminal (`attached`, `reset`). */
    fun reset()

    /** Writes bytes given as standard base64 (xterm.js gets them as a Uint8Array, trap 4). */
    fun write(b64: String)

    /** The replay is in: to the bottom, and fit. */
    fun replayed()

    /**
     * Mac Width: the terminal keeps the Mac's [cols] columns and [rows] rows and scrolls over them (a program that
     * places its lines by row number, as Claude Code does, draws them where the Mac does); 0, 0 fits the phone again.
     */
    fun setFixedSize(cols: Int, rows: Int)
    fun scrollToBottom()
}

/**
 * The terminal on screen (kb PHN-857; the owner's experiment's TerminalController): calls into the bundled xterm.js
 * page. A session is attached only once the page said it is ready (TerminalModel waits for [onReady], which carries the
 * page's size), so its replay always lands on a page that is up; a call made before that waits in order, as the
 * experiment's pre-ready queue did. Every call is made on the main thread. What the Mac sends reaches the page only as
 * data: a base64 string checked against the alphabet and quoted, never as code.
 */
class XtermSurface : TerminalSurface {
    /** The page is up, at this size. */
    var onReady: ((cols: Int, rows: Int) -> Unit)? = null

    /** The page fit itself to a new size (the keyboard, a turn, the font). */
    var onResize: ((cols: Int, rows: Int) -> Unit)? = null

    /** Keys the page sends itself (a swipe in a full-screen program is an arrow key). */
    var onInput: ((data: String) -> Unit)? = null

    /** A tap on the terminal: the keyboard comes up. */
    var onTap: (() -> Unit)? = null

    private var webView: WebView? = null
    private var ready = false
    private val pending = ArrayList<String>()
    private var pendingChars = 0L

    internal fun attach(view: WebView) {
        webView = view
    }

    internal fun detach() {
        ready = false
        pending.clear()
        pendingChars = 0
        webView?.let { wv ->
            wv.removeJavascriptInterface(BRIDGE)
            wv.destroy()
        }
        webView = null
    }

    internal fun pageReady(cols: Int, rows: Int) {
        val wv = webView ?: return
        ready = true
        for (call in pending) wv.evaluateJavascript(call, null)
        pending.clear()
        pendingChars = 0
        if (cols > 0 && rows > 0) onReady?.invoke(cols, rows)
    }

    private fun js(call: String) {
        val wv = webView
        if (wv != null && ready) {
            wv.evaluateJavascript(call, null)
            return
        }
        // bounded: a page that never comes up holds no more than this
        if (pendingChars + call.length > PENDING_MAX_CHARS) return
        pending += call
        pendingChars += call.length
    }

    override fun reset() {
        // what waited is cleared by the reset anyway
        pending.clear()
        pendingChars = 0
        js("window.TermApi && window.TermApi.reset();")
    }

    override fun write(b64: String) {
        if (b64.isEmpty() || !BASE64.matches(b64)) return
        js("window.TermApi && window.TermApi.writeB64(${JSONObject.quote(b64)});")
    }

    override fun replayed() = js("window.TermApi && window.TermApi.replayed();")

    override fun setFixedSize(cols: Int, rows: Int) =
        js("window.TermApi && window.TermApi.setFixedSize(${cols.coerceIn(0, 1000)}, ${rows.coerceIn(0, 1000)});")

    override fun scrollToBottom() = js("window.TermApi && window.TermApi.scrollToBottom();")

    fun adjustFontSize(delta: Int) = js("window.TermApi && window.TermApi.adjustFontSize(${delta.coerceIn(-4, 4)});")

    fun fitNow() = js("window.TermApi && window.TermApi.fitNow();")

    companion object {
        /** The name the page calls the app by. */
        const val BRIDGE = "AndroidBridge"

        /** Standard base64 (RFC 4648, padded): nothing else reaches the page. */
        private val BASE64 = Regex("^[A-Za-z0-9+/]*={0,2}$")

        /** About 6 MiB of terminal bytes as base64: far more than a replay (384 KiB) and a page load's output. */
        private const val PENDING_MAX_CHARS = 8L * 1024 * 1024

        /** The only keys the page itself sends: a swipe up or down in a full-screen program. */
        internal val PAGE_KEYS = setOf("\u001b[A", "\u001b[B")
    }
}

/**
 * What the page may call (window.AndroidBridge), on the WebView's own thread: each is handed to the main thread. A
 * named class so the release build keeps its @JavascriptInterface methods (proguard-rules.pro).
 */
class TerminalBridge(private val surface: XtermSurface) {
    private val main = Handler(Looper.getMainLooper())

    @JavascriptInterface
    fun onReady(cols: Int, rows: Int) {
        main.post { surface.pageReady(cols, rows) }
    }

    @JavascriptInterface
    fun onTerminalResize(cols: Int, rows: Int) {
        if (cols > 0 && rows > 0) main.post { surface.onResize?.invoke(cols, rows) }
    }

    @JavascriptInterface
    fun onInput(data: String) {
        if (data in XtermSurface.PAGE_KEYS) main.post { surface.onInput?.invoke(data) }
    }

    @JavascriptInterface
    fun onTerminalTap() {
        main.post { surface.onTap?.invoke() }
    }
}

/**
 * The bundled xterm.js page (assets/terminal: @xterm/xterm 5.5.0 and @xterm/addon-fit 0.10.0, offline). The WebView
 * never takes the keyboard's focus (trap 6: touching or scrolling it leaves the keyboard on LiveTerminalInputView), and
 * goes nowhere but its own page.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
fun XtermView(surface: XtermSurface, modifier: Modifier = Modifier) {
    val bridge = remember(surface) { TerminalBridge(surface) }
    DisposableEffect(surface) {
        onDispose { surface.detach() }
    }
    AndroidView(
        modifier = modifier,
        factory = { ctx ->
            WebView(ctx).apply {
                layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
                setBackgroundColor(AndroidColor.BLACK)
                isFocusable = false
                isFocusableInTouchMode = false
                isVerticalScrollBarEnabled = false
                isHorizontalScrollBarEnabled = false
                overScrollMode = WebView.OVER_SCROLL_NEVER
                settings.apply {
                    javaScriptEnabled = true
                    // the page and its two scripts are assets: no file or content access, nothing stored
                    allowFileAccess = false
                    allowContentAccess = false
                    domStorageEnabled = false
                    cacheMode = WebSettings.LOAD_NO_CACHE
                    textZoom = 100
                    setSupportZoom(false)
                    setGeolocationEnabled(false)
                }
                addJavascriptInterface(bridge, XtermSurface.BRIDGE)
                webViewClient = object : WebViewClient() {
                    // a link in the terminal (or anything else) never takes the page anywhere
                    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean = true
                }
                surface.attach(this)
                loadUrl(PAGE)
            }
        },
    )
}

/** The terminal's page in the app's assets. */
const val PAGE = "file:///android_asset/terminal/index.html"
