package app.booktale

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebView
import android.webkit.WebViewClient
import org.json.JSONObject
import java.util.UUID

/**
 * Challenge ladder step 4 (spec §9.1): requests run as `fetch()` inside a hidden WebView sitting on
 * the site's origin, so TLS, HTTP/2, cookies and User-Agent are the real browser's. Needed for hosts
 * that bind Cloudflare clearance to the browser fingerprint (ScribbleHub). Destroyed after idling.
 */
// ponytail: one WebView, one origin, callers take turns; a per-host pool if sources need it concurrently.
object WebFetcher {
    private const val IDLE_MS = 120_000L
    private const val READY_TIMEOUT_MS = 30_000L

    private val main = Handler(Looper.getMainLooper())
    private var web: WebView? = null
    private var origin: String? = null // origin the WebView has passed the check on
    private val pending = HashMap<String, (Map<String, Any?>) -> Unit>()
    private val idle = Runnable { destroy() }

    /** GET [url]; [done] gets {status, body, ms} or {error}. Main thread only. */
    fun get(context: Context, url: String, done: (Map<String, Any?>) -> Unit) {
        main.removeCallbacks(idle)
        val started = SystemClock.elapsedRealtime()
        val finish = { r: Map<String, Any?> ->
            main.postDelayed(idle, IDLE_MS)
            done(r + ("ms" to SystemClock.elapsedRealtime() - started))
        }
        val target = Uri.parse(url).let { "${it.scheme}://${it.host}/" }
        val w = web ?: create(context.applicationContext).also { web = it }
        if (origin == target) return inPageFetch(w, url, finish)

        // Load the origin first; Cloudflare's check runs here and usually passes by itself.
        origin = null
        var settled = false
        w.webViewClient = object : WebViewClient() {
            override fun onPageFinished(view: WebView, pageUrl: String) {
                if (settled || view.title.orEmpty().contains("Just a moment", ignoreCase = true)) return
                settled = true
                origin = target
                inPageFetch(view, url, finish)
            }
        }
        main.postDelayed({
            if (!settled) {
                settled = true
                finish(mapOf("error" to "challenge")) // needs the visible ChallengeActivity (user tap)
            }
        }, READY_TIMEOUT_MS)
        w.loadUrl(target)
    }

    fun destroy() {
        main.removeCallbacks(idle)
        web?.destroy()
        web = null
        origin = null
        pending.clear()
    }

    private fun inPageFetch(w: WebView, url: String, finish: (Map<String, Any?>) -> Unit) {
        val id = UUID.randomUUID().toString() // only replies carrying a live id are accepted
        pending[id] = finish
        val js = """
            (async () => {
              try {
                const r = await fetch(${JSONObject.quote(url)}, { credentials: 'include' });
                BooktaleFetch.done('$id', r.status, await r.text());
              } catch (e) { BooktaleFetch.fail('$id', String(e)); }
            })();
        """.trimIndent()
        w.evaluateJavascript(js, null)
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun create(context: Context) = WebView(context).apply {
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        settings.blockNetworkImage = true // HTML only; no image traffic for a hidden page
        CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
        addJavascriptInterface(Bridge, "BooktaleFetch")
    }

    /** Called from page JavaScript. The page can call it too, so unknown ids are ignored. */
    private object Bridge {
        @JavascriptInterface
        fun done(id: String, status: Int, body: String) {
            main.post { pending.remove(id)?.invoke(mapOf("status" to status, "body" to body)) }
        }

        @JavascriptInterface
        fun fail(id: String, message: String) {
            main.post { pending.remove(id)?.invoke(mapOf("error" to message)) }
        }
    }
}
