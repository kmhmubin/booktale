package app.booktale

import java.io.File
import android.annotation.SuppressLint
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.os.Process
import android.os.SystemClock
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.ViewOutlineProvider
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import org.json.JSONArray
import org.json.JSONObject

/**
 * Verify Site (Figma 5.24), challenge ladder step 2 (spec §9.1). The site opens in the platform WebView, which
 * passes Cloudflare's check on its own or lets the user complete it. When `cf_clearance` is set and the check
 * page is gone (or the user taps Done), returns the cookies and the WebView's own User-Agent: Rust replays both.
 *
 * Runs in the `:web` process (see the manifest), which ends when the sheet closes, so the WebView renderer's
 * memory goes with it (Phase 0.5 found it otherwise stays for the life of the app).
 */
class ChallengeActivity : Activity() {
    private lateinit var web: WebView
    private val main = Handler(Looper.getMainLooper())
    private val started = SystemClock.elapsedRealtime()
    private lateinit var url: String
    private lateinit var placeholder: TextView

    /** Sign In on a source's site (Figma 5.63): no automatic finish; Done returns the account's cookies. */
    private var signIn = false

    /**
     * Hidden solve (as Kothagolp and Komikku do): the page loads unseen and untouchable while Cloudflare's own check
     * runs in the WebView. Not passed within [HIDDEN_MS] (an interactive check): the Verify Site sheet appears.
     */
    private var hidden = false

    /** Render for a plugin (`bt.http.render`): finish when this CSS selector shows text, returning its HTML. */
    private var wait: String? = null
    private var probing = false
    private lateinit var root: View
    private lateinit var site: TextView
    private lateinit var page: FrameLayout
    private var popup: WebView? = null

    /** The `cf_clearance` kept from an earlier check: the site refused it, so only a different one counts. */
    private var stale: String? = null

    /** The site answered the last page with an error (a check is a 403 or 503). */
    private var refused = false

    private val colors by lazy { intent.getIntArrayExtra(EXTRA_COLORS)?.takeIf { it.size == PAPER.size } ?: PAPER }
    private val base get() = colors[0]
    private val raised get() = colors[1]
    private val fg get() = colors[2]
    private val fg2 get() = colors[3]
    private val accent get() = colors[4]
    private val onAccent get() = colors[5]

    /** When the site's own page, not a check, finished loading; 0 until then. */
    private var openedAt = 0L

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        alive++
        url = intent.getStringExtra(EXTRA_URL) ?: return finish()
        val name = intent.getStringExtra(EXTRA_NAME) ?: Uri.parse(url).host.orEmpty()
        signIn = intent.getBooleanExtra(EXTRA_SIGN_IN, false)
        hidden = !signIn && intent.getBooleanExtra(EXTRA_HIDDEN, false)
        wait = intent.getStringExtra(EXTRA_WAIT)?.takeIf { it.isNotBlank() && !signIn }
        useOwnData()
        val cookies = CookieManager.getInstance()
        if (intent.getBooleanExtra(EXTRA_FRESH, false)) cookies.removeAllCookies(null)
        stale = clearance()
        if (stale != null && !signIn && wait == null) dropClearance()
        web = WebView(this).apply {
            settings.javaScriptEnabled = true // Cloudflare's check is JavaScript
            settings.domStorageEnabled = true
            setBackgroundColor(Color.TRANSPARENT)
            if (signIn) {
                settings.setSupportMultipleWindows(true)
                webChromeClient = Windows()
            } else addJavascriptInterface(CheckEvents(), "BooktaleCheck")
            webViewClient = object : WebViewClient() {
                override fun onPageCommitVisible(view: WebView, pageUrl: String) {
                    placeholder.visibility = View.GONE // the page draws now; the hint must not show through
                }

                override fun onPageStarted(view: WebView, pageUrl: String, favicon: Bitmap?) {
                    refused = false
                    openedAt = 0
                    if (popup == null) show(pageUrl)
                    if (!signIn) view.evaluateJavascript(CHECK_LISTENER, null)
                }

                override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) {
                    if (request.isForMainFrame) refused = true
                }

                override fun onPageFinished(view: WebView, pageUrl: String) {
                    if (!refused && !checking()) openedAt = SystemClock.elapsedRealtime()
                    check()
                }

                // The renderer crashed or was killed for memory: end this check, not the process with a crash.
                override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                    cancel()
                    return true
                }
            }
        }
        cookies.setAcceptCookie(true)
        cookies.setAcceptThirdPartyCookies(web, true)
        root = sheet(Uri.parse(url).host.orEmpty().removePrefix("www."), name)
        setContentView(root)
        if (hidden) {
            window.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            window.addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)
            // ponytail: near-zero, not zero: a fully transparent WebView may skip drawing, and checks watch frames.
            root.alpha = 0.004f
        }
        web.loadUrl(url)
        poll()
    }

    // A sheet from just under the status bar to the bottom edge, so the site gets the whole width and nearly all the
    // height: Cancel (or close) | the site shown now | Done; one line of help; the page.
    private fun sheet(host: String, name: String): View {
        val root = FrameLayout(this)
        val corner = dp(28).toFloat()
        val sheet = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = GradientDrawable().apply {
                setColor(raised)
                cornerRadii = floatArrayOf(corner, corner, corner, corner, 0f, 0f, 0f, 0f)
            }
            elevation = dp(8).toFloat()
        }
        val width = resources.displayMetrics.widthPixels.let { if (it > dp(900)) dp(820) else MATCH_PARENT } // a tablet's
        root.addView(sheet, FrameLayout.LayoutParams(width, MATCH_PARENT, Gravity.CENTER_HORIZONTAL))
        WindowCompat.setDecorFitsSystemWindows(window, false)
        // The sheet's own colour behind the phone's buttons, not the system's grey.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) window.isNavigationBarContrastEnforced = false
        WindowCompat.getInsetsController(window, root).isAppearanceLightNavigationBars = ColorUtils.calculateLuminance(raised) > 0.5
        window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
        ViewCompat.setOnApplyWindowInsetsListener(root) { _, all ->
            val bars = all.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
            val keyboard = all.getInsets(WindowInsetsCompat.Type.ime())
            root.setPadding(bars.left, bars.top + dp(8), bars.right, 0)
            sheet.setPadding(0, 0, 0, maxOf(bars.bottom, keyboard.bottom)) // the page ends above the keyboard
            all
        }

        site = text(host, 17f, 600, fg).apply {
            gravity = Gravity.CENTER
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            // A long address gets smaller before it is cut: it says whose page this is.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) setAutoSizeTextTypeUniformWithConfiguration(12, 17, 1, TypedValue.COMPLEX_UNIT_SP)
        }
        val header = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(20), dp(8), dp(20), 0)
        }
        if (signIn) {
            // Figma 5.63: Cancel · host · Done, as text.
            header.addView(text("Cancel", 16f, 400, fg2).apply {
                setOnClickListener { cancel() }
                setPadding(0, dp(10), dp(12), dp(10))
            }, LinearLayout.LayoutParams(dp(76), WRAP_CONTENT))
            header.addView(site, LinearLayout.LayoutParams(0, MATCH_PARENT, 1f))
            header.addView(text("Done", 17f, 600, accent).apply {
                gravity = Gravity.END
                // Google's window closes itself once it has answered the site: Done on it is too early to be signed in.
                setOnClickListener { if (popup != null) closePopup() else done(manual = true) }
                setPadding(dp(12), dp(10), 0, dp(10))
            }, LinearLayout.LayoutParams(dp(76), WRAP_CONTENT))
        } else {
            header.addView(Circle(this, base, Icon.CLOSE, fg).apply {
                contentDescription = "Close"
                setOnClickListener { cancel() }
            }, LinearLayout.LayoutParams(dp(40), dp(40)).apply { marginEnd = dp(12) })
            header.addView(site, LinearLayout.LayoutParams(0, MATCH_PARENT, 1f))
            header.addView(Circle(this, accent, Icon.TICK, onAccent).apply {
                contentDescription = "Done"
                setOnClickListener { done(manual = true) }
            }, LinearLayout.LayoutParams(dp(40), dp(40)).apply { marginStart = dp(12) })
        }
        sheet.addView(header, LinearLayout.LayoutParams(MATCH_PARENT, dp(56)))

        val help = when {
            signIn -> "Booktale never sees your password."
            webViewOutdated() -> "This device’s web view is out of date, so the check may not pass. Update Android System WebView in the Play Store."
            else -> "$name asks visitors to pass a quick check. Complete it, then tap Done."
        }
        sheet.addView(text(help, 12f, 400, fg2).apply {
            gravity = Gravity.CENTER
            setPadding(dp(20), 0, dp(20), dp(10))
        }, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))

        page = FrameLayout(this).apply { setBackgroundColor(base) }
        placeholder = text(if (signIn) "$name’s sign-in page appears here" else "The site’s check appears here", 14f, 400, fg2).apply { gravity = Gravity.CENTER }
        page.addView(placeholder, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        page.addView(web, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        sheet.addView(page, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))
        root.setOnClickListener { cancel() } // tap the dim to close
        sheet.isClickable = true
        return root
    }

    /** The header names the site on screen: a sign-in can pass through another one (Google). */
    private fun show(pageUrl: String?) {
        site.text = Uri.parse(pageUrl ?: return).host?.removePrefix("www.") ?: return
    }

    /**
     * A second window the page opens, over the first. "Continue with Google" uses one and hands its answer to the
     * page that opened it, so loading it in the same view would lose the sign-in.
     */
    @SuppressLint("SetJavaScriptEnabled")
    private inner class Windows : WebChromeClient() {
        override fun onCreateWindow(view: WebView, isDialog: Boolean, isUserGesture: Boolean, resultMsg: Message): Boolean {
            closePopup()
            val w = WebView(this@ChallengeActivity).apply {
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                webViewClient = object : WebViewClient() {
                    override fun onPageStarted(view: WebView, pageUrl: String, favicon: Bitmap?) = show(pageUrl)

                    override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                        cancel()
                        return true
                    }
                }
                webChromeClient = object : WebChromeClient() {
                    override fun onCloseWindow(window: WebView) = closePopup()
                }
            }
            CookieManager.getInstance().setAcceptThirdPartyCookies(w, true)
            popup = w
            page.addView(w, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
            (resultMsg.obj as WebView.WebViewTransport).webView = w
            resultMsg.sendToTarget()
            return true
        }
    }

    private fun closePopup() {
        val w = popup ?: return
        popup = null
        page.removeView(w)
        main.post { w.destroy() } // not inside its own callback
        show(web.url)
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (popup != null) closePopup() else cancel()
    }

    private fun poll() {
        if (isFinishing) return
        if (!signIn && SystemClock.elapsedRealtime() - started > TIMEOUT_MS) return cancel()
        if (hidden && SystemClock.elapsedRealtime() - started > HIDDEN_MS) reveal()
        check()
        main.postDelayed(::poll, 500)
    }

    /** The check wants a person: show the Verify Site sheet. */
    private fun reveal() {
        if (!hidden || isFinishing) return
        hidden = false
        window.clearFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)
        window.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
        window.setDimAmount(0.25f)
        root.alpha = 1f
    }

    private fun check() {
        if (isFinishing || signIn) return
        if (wait != null) return probe()
        if (checking()) return
        val fresh = clearance()
        if (fresh != null && fresh != stale) return done(manual = false)
        // The browser gets the page with no check at all: nothing to wait for (the app then reads it in the browser).
        if (openedAt > 0 && SystemClock.elapsedRealtime() - openedAt > OPEN_MS) done(manual = false, open = true)
    }

    private fun checking() = web.title.orEmpty().contains("Just a moment", ignoreCase = true)

    private fun clearance(): String? = CookieManager.getInstance().getCookie(url)?.split(';')
        ?.map { it.trim() }?.firstOrNull { it.startsWith("cf_clearance=") }

    /** Forget the refused clearance, so the site runs its check again instead of refusing the old one. */
    private fun dropClearance() = expire(url, "cf_clearance")

    /** Cloudflare's checks stop passing in old browser engines. */
    private fun webViewOutdated(): Boolean {
        val major = Regex("Chrome/(\\d+)").find(android.webkit.WebSettings.getDefaultUserAgent(this))?.groupValues?.get(1)?.toIntOrNull()
        return major != null && major < MIN_WEBVIEW
    }

    /** The check's own messages: it wants a tap, or failed. The page can call this too; all it does is show the sheet. */
    private inner class CheckEvents {
        @JavascriptInterface
        fun event(name: String) {
            if (name == "interactiveBegin" || name == "fail") main.post { reveal() }
        }
    }

    /** Render mode: the [wait] elements' HTML once they hold real text (the site's own script has built it). */
    private var lastProbe: String? = null

    private fun probe() {
        if (probing) return
        probing = true
        val js = "(function(){var n=document.querySelectorAll(${JSONObject.quote(wait)}),t='',h='';" +
            "for(var i=0;i<n.length;i++){var e=n[i];" +
            // Only what a reader sees: sites hide decoy rows (1px, clipped, aria-hidden) among the text.
            "if(e.offsetWidth<=1||e.offsetHeight<=1||e.closest('[aria-hidden=\"true\"]'))continue;" +
            "t+=e.innerText;h+=e.outerHTML}return t.trim().length>200?h:''})()"
        web.evaluateJavascript(js) { v ->
            probing = false
            val html = runCatching { JSONArray("[$v]").getString(0) }.getOrNull()
            // Taken once two reads in a row match: the page has stopped filling in.
            if (!html.isNullOrEmpty() && html == lastProbe) done(manual = false, html = html)
            lastProbe = html
        }
    }

    /** Return the site's cookies. Done also returns them without `cf_clearance`: some checks set other cookies. */
    private fun done(manual: Boolean, html: String? = null, open: Boolean = false) {
        if (isFinishing) return
        // Only the source's own site's (its sign-in can be on another of its hosts). Never those of the page on screen:
        // Done tapped on Google's page would save the Google account's cookies here and send them to the source.
        val jar = CookieManager.getInstance()
        val cookie = listOfNotNull(jar.getCookie(url), intent.getStringExtra(EXTRA_HOME)?.let { jar.getCookie(it) })
            .flatMap { it.split(';') }.map { it.trim() }.filter { it.isNotEmpty() }.distinct()
            .joinToString("; ").ifEmpty { null }
        if (cookie == null && html == null && !open) return if (manual) cancel() else Unit
        CookieManager.getInstance().flush()
        setResult(
            RESULT_OK,
            Intent()
                .putExtra("cookie", cookie ?: if (open) "" else null)
                .putExtra("userAgent", web.settings.userAgentString)
                .putExtra("ms", SystemClock.elapsedRealtime() - started)
                // A rendered page can pass Binder's 1 MB limit (TransactionTooLargeException): hand it over as a file.
                .putExtra("htmlFile", html?.let { File(cacheDir, "render.html").apply { writeText(it) }.path }),
        )
        finish()
    }

    private fun cancel() {
        if (isFinishing) return
        setResult(RESULT_CANCELED)
        finish()
    }

    override fun onDestroy() {
        main.removeCallbacksAndMessages(null)
        popup?.destroy()
        web.destroy()
        super.onDestroy()
        alive--
        // The result is already with the app; ending :web frees the WebView renderer. Not while another check runs
        // here: a plugin that renders several pages starts the next one at once, in this same process.
        // ponytail: a 2 s grace for that start; a bound service would know for sure.
        if (isFinishing) endSoon()
    }

    private fun dp(v: Int) =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), resources.displayMetrics).toInt()

    private fun text(s: String, size: Float, weight: Int, color: Int) = TextView(this).apply {
        text = s
        textSize = size
        setTextColor(color)
        typeface = inter(weight)
    }

    private fun inter(weight: Int): Typeface =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Typeface.Builder(assets, "flutter_assets/assets/fonts/Inter.ttf")
                .setFontVariationSettings("'wght' $weight")
                .build() ?: Typeface.DEFAULT
        } else {
            Typeface.DEFAULT
        }

    private enum class Icon { CLOSE, TICK }

    /** 40 px round button with an 18 px stroke icon (Hugeicons close / tick, drawn: no SVG on this side). */
    private class Circle(
        context: Context,
        private val fill: Int,
        private val icon: Icon,
        private val ink: Int,
    ) : View(context) {
        private val d = context.resources.displayMetrics.density
        private val pen = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 1.5f * d
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
            color = ink
        }

        init {
            isClickable = true
            elevation = 4 * d
            outlineProvider = ViewOutlineProvider.BACKGROUND
            background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(fill) }
        }

        override fun onDraw(canvas: Canvas) {
            val r = width / 2f
            val s = 18 * d / 24 // icon units are a 24 grid drawn at 18 px
            val o = r - 9 * d
            val p = Path()
            when (icon) {
                Icon.CLOSE -> {
                    p.moveTo(o + 6 * s, o + 6 * s); p.lineTo(o + 18 * s, o + 18 * s)
                    p.moveTo(o + 18 * s, o + 6 * s); p.lineTo(o + 6 * s, o + 18 * s)
                }
                Icon.TICK -> {
                    p.moveTo(o + 5 * s, o + 14 * s); p.lineTo(o + 8.5f * s, o + 17.5f * s); p.lineTo(o + 19 * s, o + 6.5f * s)
                }
            }
            canvas.drawPath(p, pen)
        }
    }

    companion object {
        /** Checks open in this process; it ends itself once none is left. */
        private var alive = 0
        const val EXTRA_URL = "url"
        const val EXTRA_NAME = "name"
        const val EXTRA_HOME = "home"
        const val EXTRA_FRESH = "fresh"
        const val EXTRA_SIGN_IN = "signIn"
        const val EXTRA_HIDDEN = "hidden"
        const val EXTRA_WAIT = "wait"
        private const val HIDDEN_MS = 15_000L
        private const val OPEN_MS = 2_500L
        private const val MIN_WEBVIEW = 110

        /** Passes on what Cloudflare's widget tells the page. */
        private const val CHECK_LISTENER = "window.addEventListener('message',function(m){var d=m.data;" +
            "if(d&&d.source==='cloudflare-challenge'&&window.BooktaleCheck)BooktaleCheck.event(String(d.event))})"
        private const val TIMEOUT_MS = 180_000L
        private var suffixSet = false

        /** Before this process's first WebView or cookie: a second process may not share the main one's data. */
        fun useOwnData() {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P || suffixSet) return
            WebView.setDataDirectorySuffix("web")
            suffixSet = true
        }

        /** Deletes cookie [name] of [url], set on the site's own domain or any above it. */
        fun expire(url: String, name: String) {
            val jar = CookieManager.getInstance()
            val gone = "$name=; Max-Age=0; path=/"
            jar.setCookie(url, gone)
            jar.setCookie(url, "$gone; Secure") // a __Host- cookie is only replaced by a secure one
            var domain = Uri.parse(url).host ?: return
            while ('.' in domain) {
                jar.setCookie(url, "$gone; domain=.$domain; Secure")
                domain = domain.substringAfter('.')
            }
        }

        fun endSoon() {
            Handler(Looper.getMainLooper()).postDelayed({ if (alive == 0) Process.killProcess(Process.myPid()) }, 2000)
        }

        /** The app theme's page, sheet, text, second text, accent and on-accent colours. */
        const val EXTRA_COLORS = "colors"

        // The Paper theme's, when none came.
        private val PAPER = longArrayOf(0xFFF6F1E7, 0xFFFFFDF8, 0xFF1E1A15, 0xFF655B4C, 0xFF9C4128, 0xFFF6F1E7)
            .map { it.toInt() }.toIntArray()
    }
}

/** Sign Out: deletes the cookies of these sites in the sign-in page's browser, whose data only `:web` can open. */
class ForgetSites : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        ChallengeActivity.useOwnData()
        val jar = CookieManager.getInstance()
        for (url in intent.getStringArrayExtra("urls").orEmpty()) {
            jar.getCookie(url)?.split(';')?.forEach { ChallengeActivity.expire(url, it.substringBefore('=').trim()) }
        }
        jar.flush()
        ChallengeActivity.endSoon()
    }
}
