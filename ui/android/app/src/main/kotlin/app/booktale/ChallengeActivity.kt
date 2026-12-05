package app.booktale

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.webkit.CookieManager
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.LinearLayout
import android.widget.TextView

/**
 * Challenge ladder step 2 (spec §9.1): the site is opened in the platform WebView, which passes
 * Cloudflare's check on its own or lets the user tap the checkbox. When `cf_clearance` is set and
 * the challenge page is gone, returns the cookies and the WebView's own User-Agent (replays must match it).
 */
// ponytail: Phase 0.5 spike UI; the real sheet follows the Figma design in Phase 2.
class ChallengeActivity : Activity() {
    private lateinit var web: WebView
    private val main = Handler(Looper.getMainLooper())
    private val started = SystemClock.elapsedRealtime()
    private lateinit var url: String

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        url = intent.getStringExtra(EXTRA_URL) ?: return finish()
        val cookies = CookieManager.getInstance()
        if (intent.getBooleanExtra(EXTRA_FRESH, false)) {
            cookies.removeAllCookies(null) // spike: prove a solve from scratch
        }
        web = WebView(this).apply {
            settings.javaScriptEnabled = true // Cloudflare's check is JavaScript
            settings.domStorageEnabled = true
            webViewClient = object : WebViewClient() {
                override fun onPageFinished(view: WebView, pageUrl: String) = check()
            }
        }
        cookies.setAcceptCookie(true)
        cookies.setAcceptThirdPartyCookies(web, true)
        setContentView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(TextView(context).apply {
                text = "Checking the site… If you see a box, tap it."
                setPadding(32, 48, 32, 16)
            })
            addView(web, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))
        })
        web.loadUrl(url)
        poll()
    }

    private fun poll() {
        if (isFinishing) return
        if (SystemClock.elapsedRealtime() - started > TIMEOUT_MS) {
            setResult(RESULT_CANCELED)
            finish()
            return
        }
        check()
        main.postDelayed(::poll, 500)
    }

    private fun check() {
        if (isFinishing) return
        val cookie = CookieManager.getInstance().getCookie(url) ?: return
        val stillChallenge = web.title.orEmpty().contains("Just a moment", ignoreCase = true)
        if ("cf_clearance=" !in cookie || stillChallenge) return
        CookieManager.getInstance().flush()
        setResult(
            RESULT_OK,
            Intent()
                .putExtra("cookie", cookie)
                .putExtra("userAgent", web.settings.userAgentString)
                .putExtra("ms", SystemClock.elapsedRealtime() - started),
        )
        finish()
    }

    override fun onDestroy() {
        main.removeCallbacksAndMessages(null)
        web.destroy()
        super.onDestroy()
    }

    companion object {
        const val EXTRA_URL = "url"
        const val EXTRA_FRESH = "fresh"
        private const val TIMEOUT_MS = 120_000L
    }
}
