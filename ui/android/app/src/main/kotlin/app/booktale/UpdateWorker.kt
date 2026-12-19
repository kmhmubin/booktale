package app.booktale

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import app.booktale.Notify.quietly
import org.json.JSONObject
import java.util.concurrent.TimeUnit

/**
 * Background update check (spec §9.8) on the Update Settings schedule (Figma 4.10), then one
 * "New Chapters" notification (Figma 4.35). Runs Rust over JNI, no Flutter engine.
 */
class UpdateWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        val json = JSONObject(RustUpdates.check(applicationContext.filesDir.path))
        if (json.has("error")) return Result.retry()
        if (json.optBoolean("notify", true)) notify(applicationContext, json)
        if (json.optBoolean("notify_problems", true)) notifyProblems(applicationContext, json)
        if (json.optBoolean("backup_failed")) Notify.backupFailed(applicationContext)
        if (json.optInt("queued") > 0) {
            val wifi = applicationContext.getSharedPreferences("downloads", Context.MODE_PRIVATE).getBoolean("wifi", true)
            DownloadWorker.start(applicationContext, wifi)
        }
        return Result.success()
    }

    companion object {
        const val CHANNEL = "new_chapters"
        private const val WORK = "update-check"
        const val ID = 4035
        const val PROBLEMS_ID = 4036

        /**
         * Schedule from the last settings the app sent (Rust keeps the real ones; these mirror
         * the schedule so it survives without the Flutter engine). Defaults: Figma 4.10.
         */
        fun schedule(context: Context) {
            val prefs = context.getSharedPreferences("updates", Context.MODE_PRIVATE)
            val hours = prefs.getInt("hours", 12)
            val wm = WorkManager.getInstance(context)
            if (hours <= 0) {
                wm.cancelUniqueWork(WORK)
                return
            }
            val constraints = Constraints.Builder()
                .setRequiredNetworkType(if (prefs.getBoolean("wifi", true)) NetworkType.UNMETERED else NetworkType.CONNECTED)
                .setRequiresCharging(prefs.getBoolean("charging", false))
                .build()
            val request = PeriodicWorkRequestBuilder<UpdateWorker>(hours.toLong(), TimeUnit.HOURS)
                .setConstraints(constraints)
                .build()
            wm.enqueueUniquePeriodicWork(WORK, ExistingPeriodicWorkPolicy.UPDATE, request)
        }

        fun setSchedule(context: Context, hours: Int, wifi: Boolean, charging: Boolean) {
            context.getSharedPreferences("updates", Context.MODE_PRIVATE).edit()
                .putInt("hours", hours).putBoolean("wifi", wifi).putBoolean("charging", charging).apply()
            schedule(context)
        }

        internal fun allowed(context: Context) = Build.VERSION.SDK_INT < 33 ||
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

        private fun channel(context: Context) = context.getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel(CHANNEL, "New Chapters", NotificationManager.IMPORTANCE_DEFAULT))

        internal fun open(context: Context, tab: String, code: Int) = PendingIntent.getActivity(
            context, code,
            Intent(context, MainActivity::class.java).putExtra(MainActivity.EXTRA_TAB, tab)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        /** "2 novels didn't update" (Figma 4.35), only for novels that started failing in this check. */
        fun notifyProblems(context: Context, summary: JSONObject) {
            val n = summary.optInt("new_problems")
            if (n == 0 || !allowed(context)) return
            channel(context)
            val review = open(context, "problems", 1)
            val text = "${summary.optString("problem_text")}. Your downloads still open."
            NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_notify)
                .setColor(0xFF9C4128.toInt())
                .setContentTitle("$n novel${if (n == 1) "" else "s"} didn’t update")
                .setContentText(text)
                .setStyle(NotificationCompat.BigTextStyle().bigText(text))
                .setContentIntent(review)
                .addAction(0, "Review", review)
                .apply {
                    val source = summary.optString("problem_source")
                    val name = summary.optString("problem_source_name")
                    if (source.isNotEmpty() && summary.isNull("problem_source").not()) {
                        addAction(0, "Turn Off for $name", NotificationActions.intent(context, "off", source, PROBLEMS_ID, 12))
                    }
                }
                .setAutoCancel(true)
                .quietly(context)
                .build()
                .let { NotificationManagerCompat.from(context).notify(PROBLEMS_ID, it) }
        }

        /** "20 new chapters in 3 novels", one line per novel. */
        fun notify(context: Context, summary: JSONObject) {
            val novels = summary.getJSONArray("novels")
            if (novels.length() == 0) return
            if (!allowed(context)) return
            channel(context)
            var total = 0
            val inbox = NotificationCompat.InboxStyle()
            for (i in 0 until novels.length()) {
                val n = novels.getJSONObject(i)
                val count = n.getInt("count")
                total += count
                val first = n.getInt("first")
                val last = n.getInt("last")
                val range = if (first == last) "Ch $first" else "Ch $first–$last"
                inbox.addLine("${n.getString("title")} · $count new · $range")
            }
            val title = "$total new chapter${if (total == 1) "" else "s"} in ${novels.length()} novel${if (novels.length() == 1) "" else "s"}"
            val open = open(context, "recent", 0)
            val n = NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_notify)
                .setColor(0xFF9C4128.toInt())
                .setContentTitle(title)
                .setContentText((0 until novels.length()).joinToString(", ") { novels.getJSONObject(it).getString("title") })
                .setStyle(inbox.setBigContentTitle(title))
                .setContentIntent(open)
                .apply {
                    val ids = summary.optJSONArray("chapter_ids")
                    val arg = (0 until (ids?.length() ?: 0)).joinToString(",") { ids!!.getLong(it).toString() }
                    if (arg.isNotEmpty()) {
                        addAction(0, "Mark Read", NotificationActions.intent(context, "read", arg, ID, 10))
                        if (summary.optInt("queued") == 0) {
                            addAction(0, "Download", NotificationActions.intent(context, "download", arg, ID, 11))
                        }
                    }
                }
                .addAction(0, "Open Recent", open)
                .setAutoCancel(true)
                .quietly(context)
                .build()
            NotificationManagerCompat.from(context).notify(ID, n)
        }
    }
}
