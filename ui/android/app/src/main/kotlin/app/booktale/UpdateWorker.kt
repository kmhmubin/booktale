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
import org.json.JSONObject
import java.util.concurrent.TimeUnit

/**
 * Background update check (spec §9.8) on the Update Settings schedule (Figma 4.10), then one
 * "New Chapters" notification (Figma 4.35). Runs Rust over JNI, no Flutter engine.
 */
// ponytail: Mark Read/Download actions and the "didn't update" notification come with their slices.
class UpdateWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        val json = JSONObject(RustUpdates.check(applicationContext.filesDir.path))
        if (json.has("error")) return Result.retry()
        if (json.optBoolean("notify", true)) notify(applicationContext, json)
        return Result.success()
    }

    companion object {
        const val CHANNEL = "new_chapters"
        private const val WORK = "update-check"
        const val ID = 4035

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

        /** "20 new chapters in 3 novels", one line per novel. */
        fun notify(context: Context, summary: JSONObject) {
            val novels = summary.getJSONArray("novels")
            if (novels.length() == 0) return
            if (Build.VERSION.SDK_INT >= 33 &&
                context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
            ) return
            val nm = context.getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "New Chapters", NotificationManager.IMPORTANCE_DEFAULT)
            )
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
            val open = PendingIntent.getActivity(
                context, 0,
                Intent(context, MainActivity::class.java).putExtra(MainActivity.EXTRA_TAB, "recent")
                    .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val n = NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_notify)
                .setColor(0xFF9C4128.toInt())
                .setContentTitle(title)
                .setContentText((0 until novels.length()).joinToString(", ") { novels.getJSONObject(it).getString("title") })
                .setStyle(inbox.setBigContentTitle(title))
                .setContentIntent(open)
                .addAction(0, "Open Recent", open)
                .setAutoCancel(true)
                .build()
            NotificationManagerCompat.from(context).notify(ID, n)
        }
    }
}
