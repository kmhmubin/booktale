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
 * Background update check (spec §9.8): every 12 hours on Wi-Fi (Figma 4.10 defaults), then one
 * "New Chapters" notification (Figma 4.35). Runs Rust over JNI, no Flutter engine.
 */
// ponytail: fixed 12 h / Wi-Fi; Update Settings (4.10), Mark Read/Download actions and the
// "didn't update" notification come with their slices.
class UpdateWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        val json = JSONObject(RustUpdates.check(applicationContext.filesDir.path))
        if (json.has("error")) return Result.retry()
        notify(applicationContext, json)
        return Result.success()
    }

    companion object {
        const val CHANNEL = "new_chapters"
        private const val WORK = "update-check"
        const val ID = 4035

        fun schedule(context: Context) {
            val request = PeriodicWorkRequestBuilder<UpdateWorker>(12, TimeUnit.HOURS)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.UNMETERED).build())
                .build()
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(WORK, ExistingPeriodicWorkPolicy.UPDATE, request)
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
