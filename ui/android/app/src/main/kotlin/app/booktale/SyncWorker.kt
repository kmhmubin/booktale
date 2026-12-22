package app.booktale

import android.content.Context
import android.os.Build
import android.provider.Settings
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.api.Scope
import com.google.android.gms.tasks.Tasks
import org.json.JSONObject
import java.util.concurrent.TimeUnit

/** Background sync on the Sync Settings schedule (30 minutes … weekly), like Komikku's. Runs Rust over JNI, no
 *  Flutter engine. Drive: Play services hands out a token silently once access was granted; if it can't, Rust
 *  gets no token, Drive refuses, and the app shows Couldn't sync › Sign In (7.33). Dropbox: the sealed refresh
 *  token the app keeps. */
class SyncWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        val dir = applicationContext.filesDir.path
        val state = JSONObject(RustSync.state(dir))
        if (state.has("error")) return Result.retry()
        if (!state.optBoolean("on")) return Result.success()
        val provider = state.optString("provider").ifEmpty { "drive" }
        val (token, key) = if (provider == "dropbox") {
            val sealed = state.optString("dropbox_token")
            (if (sealed.isEmpty()) "" else Secrets.open(sealed) ?: "") to state.optString("dropbox_key")
        } else {
            driveToken() to ""
        }
        val problem = RustSync.run(dir, provider, token, key, device(applicationContext))
        // Offline or the service was down: try again later. A sign-in problem waits for the person.
        return if (problem.startsWith("Couldn’t reach")) Result.retry() else Result.success()
    }

    private fun driveToken(): String = runCatching {
        val request = AuthorizationRequest.builder()
            .setRequestedScopes(listOf(Scope("https://www.googleapis.com/auth/drive.appdata"))).build()
        val r = Tasks.await(Identity.getAuthorizationClient(applicationContext).authorize(request), 30, TimeUnit.SECONDS)
        if (r.hasResolution()) "" else r.accessToken ?: ""
    }.getOrDefault("")

    companion object {
        private const val WORK = "sync"

        /** "Pixel 8": the name the person gave the phone, else its model. */
        fun device(context: Context): String =
            Settings.Global.getString(context.contentResolver, "device_name")?.takeIf { it.isNotBlank() } ?: Build.MODEL

        /** From the last schedule the app sent (mirrored here so it survives without Flutter). 0 minutes = off. */
        fun schedule(context: Context) {
            val prefs = context.getSharedPreferences("sync", Context.MODE_PRIVATE)
            val minutes = prefs.getInt("minutes", 0)
            val wm = WorkManager.getInstance(context)
            if (minutes <= 0) {
                wm.cancelUniqueWork(WORK)
                return
            }
            val constraints = Constraints.Builder()
                .setRequiredNetworkType(if (prefs.getBoolean("wifi", false)) NetworkType.UNMETERED else NetworkType.CONNECTED)
                .build()
            // WorkManager's shortest period is 15 minutes; the list starts at 30.
            val request = PeriodicWorkRequestBuilder<SyncWorker>(minutes.toLong(), TimeUnit.MINUTES)
                .setConstraints(constraints)
                .setInitialDelay(minutes.toLong(), TimeUnit.MINUTES)
                .build()
            wm.enqueueUniquePeriodicWork(WORK, ExistingPeriodicWorkPolicy.UPDATE, request)
        }

        /** Debug builds only: `adb shell am start -n app.booktale/.MainActivity --ez syncWorker true` runs one
         *  background sync now (WorkManager won't start the periodic one early, even when forced). */
        fun debugRun(context: Context, intent: android.content.Intent?) {
            if (intent?.getBooleanExtra("syncWorker", false) != true ||
                context.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE == 0) return
            WorkManager.getInstance(context).enqueue(androidx.work.OneTimeWorkRequestBuilder<SyncWorker>().build())
        }

        fun setSchedule(context: Context, minutes: Int, wifi: Boolean) {
            context.getSharedPreferences("sync", Context.MODE_PRIVATE).edit()
                .putInt("minutes", minutes).putBoolean("wifi", wifi).apply()
            schedule(context)
        }
    }
}
