package app.booktale

import android.app.Activity
import android.content.Intent
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.ClearTokenRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.auth.api.identity.RevokeAccessRequest
import com.google.android.gms.common.api.Scope
import io.flutter.plugin.common.MethodChannel

/** Google Drive access for Sync (Figma 7.32–7.35, 0.10–0.12) through Google Identity Services'
 *  AuthorizationClient, Google's current way to get Drive scopes on Android: no client secret, no redirect, and
 *  Play services keeps and refreshes the grant. Needs an Android OAuth client for this package and signing
 *  certificate in Google Cloud (see docs/sync.md); without one Google answers with a DEVELOPER_ERROR. */
object Drive {
    const val REQUEST = 21
    private val SCOPE = Scope("https://www.googleapis.com/auth/drive.appdata")
    private var pending: MethodChannel.Result? = null

    /** {"token", "email"}; null when the person needs to pick an account or allow access and [interactive] is
     *  false, or when they closed the sheet. */
    fun token(activity: Activity, interactive: Boolean, result: MethodChannel.Result) {
        val request = AuthorizationRequest.builder().setRequestedScopes(listOf(SCOPE)).build()
        Identity.getAuthorizationClient(activity).authorize(request)
            .addOnSuccessListener { r ->
                val intent = r.pendingIntent
                when {
                    !r.hasResolution() -> result.success(answer(r))
                    !interactive || intent == null -> result.success(null)
                    else -> {
                        pending?.success(null) // a newer request replaces an unanswered one
                        pending = result
                        activity.startIntentSenderForResult(intent.intentSender, REQUEST, null, 0, 0, 0)
                    }
                }
            }
            .addOnFailureListener { result.error("auth", it.message, null) }
    }

    /** The account sheet (0.11) closed. */
    fun onResult(activity: Activity, data: Intent?) {
        val r = runCatching { Identity.getAuthorizationClient(activity).getAuthorizationResultFromIntent(data) }.getOrNull()
        pending?.success(r?.let(::answer))
        pending = null
    }

    /** Drop a token Drive refused, so the next [token] asks Google for a new one. */
    fun clear(activity: Activity, token: String, result: MethodChannel.Result) {
        Identity.getAuthorizationClient(activity)
            .clearToken(ClearTokenRequest.builder().setToken(token).build())
            .addOnCompleteListener { result.success(null) }
    }

    /** Not the right account? Change (0.12): take back [email]'s Drive grant, so the next interactive [token]
     *  shows Google's account sheet again. */
    fun forget(activity: Activity, email: String, result: MethodChannel.Result) {
        val request = RevokeAccessRequest.builder()
            .setAccount(android.accounts.Account(email, "com.google")).setScopes(listOf(SCOPE)).build()
        Identity.getAuthorizationClient(activity).revokeAccess(request).addOnCompleteListener { result.success(null) }
    }

    private fun answer(r: com.google.android.gms.auth.api.identity.AuthorizationResult) =
        r.accessToken?.let { mapOf("token" to it, "email" to r.toGoogleSignInAccount()?.email) }
}
