package app.booktale

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Base64
import io.flutter.plugin.common.MethodChannel
import java.security.MessageDigest
import java.security.SecureRandom

/** Dropbox sign-in for Sync (docs/sync.md): OAuth 2 PKCE with offline access in the browser, back through
 *  `db-<app key>://1/connect`. Gives Dart the code and verifier; Rust swaps them for a refresh token. */
object DropboxAuth {
    private var pending: MethodChannel.Result? = null
    private var verifier = ""
    private var state = ""
    private var got = false

    fun key(activity: Activity) = activity.getString(R.string.dropbox_key)
    private fun redirect(activity: Activity) = "db-${key(activity)}://1/connect"

    private fun random(bytes: Int) = ByteArray(bytes).also { SecureRandom().nextBytes(it) }
        .let { Base64.encodeToString(it, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP) }

    /** {"code", "verifier", "key", "redirect"}; null when the person came back without allowing. */
    fun signIn(activity: Activity, result: MethodChannel.Result) {
        val key = key(activity)
        if (key.isEmpty()) return result.error("nokey", "Dropbox isn’t set up in this build.", null)
        verifier = random(48)
        state = random(16)
        val challenge = MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray())
            .let { Base64.encodeToString(it, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP) }
        val url = Uri.parse("https://www.dropbox.com/oauth2/authorize").buildUpon()
            .appendQueryParameter("client_id", key)
            .appendQueryParameter("response_type", "code")
            .appendQueryParameter("token_access_type", "offline")
            .appendQueryParameter("code_challenge", challenge)
            .appendQueryParameter("code_challenge_method", "S256")
            .appendQueryParameter("redirect_uri", redirect(activity))
            .appendQueryParameter("state", state)
            .build()
        pending?.success(null) // a newer request replaces an unanswered one
        pending = result
        got = false
        activity.startActivity(Intent(Intent.ACTION_VIEW, url))
    }

    /** The redirect. True when it was Dropbox's. */
    fun onIntent(activity: Activity, intent: Intent?): Boolean {
        val data = intent?.data ?: return false
        if (data.scheme != "db-${key(activity)}") return false
        got = true
        val ok = data.getQueryParameter("state") == state && data.getQueryParameter("code") != null
        pending?.success(
            if (!ok) null else mapOf(
                "code" to data.getQueryParameter("code"),
                "verifier" to verifier,
                "key" to key(activity),
                "redirect" to redirect(activity),
            )
        )
        pending = null
        return true
    }

    /** Back in the app without the redirect (browser closed): answer null. The redirect, when there is one,
     *  arrives just before this, so wait a moment first. */
    fun onResume() {
        if (pending == null) return
        Handler(Looper.getMainLooper()).postDelayed({
            if (!got) {
                pending?.success(null)
                pending = null
            }
        }, 800)
    }
}
