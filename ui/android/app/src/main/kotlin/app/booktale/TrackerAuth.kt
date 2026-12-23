package app.booktale

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.MessageDigest
import java.security.SecureRandom

/** Tracker sign-in (Settings › Tracking, Figma 7.56; 2.24i): OAuth in the browser, back through
 *  `app.booktale://oauth/<service>`. Dart says where to go; this adds PKCE and `state`, checks them on return and
 *  gives Dart the code and verifier (Rust swaps them for tokens) or, for AniList's implicit grant, the token. */
object TrackerAuth {
    private var pending: MethodChannel.Result? = null
    private var service = ""
    private var verifier = ""
    private var state = ""
    private var redirect = ""
    private var issuer: String? = null
    private var got = false

    /** The client id this build has for [service] ("" = none; local.properties `tracker.<service>.clientId`). */
    fun clientId(activity: Activity, service: String): String {
        val id = activity.resources.getIdentifier("tracker_$service", "string", activity.packageName)
        return if (id == 0) "" else activity.getString(id)
    }

    private fun random(bytes: Int) = ByteArray(bytes).also { SecureRandom().nextBytes(it) }
        .let { Base64.encodeToString(it, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP) }

    /** Args: service, authorize (URL), pkce ("S256", "plain" or "none"), implicit (token in the fragment),
     *  scope (optional), issuer (optional, checked against `iss`), redirect (optional https hand-off page). Answers a map, or null when the person came
     *  back without allowing. */
    fun signIn(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        service = call.argument<String>("service")!!
        val client = clientId(activity, service)
        if (client.isEmpty()) return result.error("noclient", "Sign-in isn't set up in this build.", null)
        val pkce = call.argument<String>("pkce") ?: "S256"
        val implicit = call.argument<Boolean>("implicit") ?: false
        issuer = call.argument<String>("issuer")
        // An https redirect (Hoshika) is a page that hands the code on to app.booktale://oauth/<service>; the
        // token request must still name the https one.
        redirect = call.argument<String>("redirect") ?: "app.booktale://oauth/$service"
        verifier = random(48) // 64 characters, inside PKCE's 43–128
        state = random(16)
        val url = Uri.parse(call.argument<String>("authorize")!!).buildUpon()
            .appendQueryParameter("client_id", client)
            .appendQueryParameter("response_type", if (implicit) "token" else "code")
        if (!implicit) {
            url.appendQueryParameter("redirect_uri", redirect).appendQueryParameter("state", state)
            when (pkce) {
                "S256" -> url.appendQueryParameter(
                    "code_challenge",
                    MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray())
                        .let { Base64.encodeToString(it, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP) },
                ).appendQueryParameter("code_challenge_method", "S256")
                "plain" -> url.appendQueryParameter("code_challenge", verifier)
                    .appendQueryParameter("code_challenge_method", "plain")
            }
        }
        call.argument<String>("scope")?.let { url.appendQueryParameter("scope", it) }
        pending?.success(null) // a newer request replaces an unanswered one
        pending = result
        got = false
        activity.startActivity(Intent(Intent.ACTION_VIEW, url.build()))
    }

    /** The redirect. True when it was a tracker's. */
    fun onIntent(intent: Intent?): Boolean {
        val data = intent?.data ?: return false
        if (data.scheme != "app.booktale" || data.host != "oauth") return false
        got = true
        val back = data.lastPathSegment
        // AniList's implicit grant puts the token in the fragment.
        val fragment = data.fragment?.let { Uri.parse("x:/?$it") }
        val token = fragment?.getQueryParameter("access_token")
        // A refusal other than the person saying no (a wrong redirect, scope or client): pass the service's words on.
        val error = data.getQueryParameter("error") ?: fragment?.getQueryParameter("error")
        if (back == service && error != null && error != "access_denied") {
            val why = data.getQueryParameter("error_description") ?: fragment?.getQueryParameter("error_description")
            pending?.error("oauth", listOfNotNull(error, why).joinToString(": "), null)
            pending = null
            return true
        }
        val answer: Map<String, Any?>? = when {
            back != service -> null
            token != null -> mapOf("token" to token, "expiresIn" to fragment.getQueryParameter("expires_in"))
            data.getQueryParameter("state") != state || data.getQueryParameter("code") == null -> null
            issuer != null && data.getQueryParameter("iss")?.let { it != issuer } == true -> null
            else -> mapOf("code" to data.getQueryParameter("code"), "verifier" to verifier, "redirect" to redirect)
        }
        pending?.success(answer)
        pending = null
        return true
    }

    /** Back in the app without the redirect (browser closed): answer null after a moment, since the redirect,
     *  when there is one, arrives just before this. */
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
