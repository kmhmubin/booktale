package app.booktale

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.ServiceInfo
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import app.booktale.Notify.quietly
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.ForegroundInfo
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONObject

/**
 * Runs the Rust download queue (Figma 7.16) without the Flutter engine, so downloads go on with the app closed and
 * pick up again after a restart (WorkManager keeps the request). One run fetches for a few minutes, then queues the
 * next run while chapters are left.
 */
class DownloadWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        // A foreground run: Android doesn't stop a long queue, and the shade says what's happening. Android may
        // refuse (a start from the background on 12+); the run then goes on as plain background work.
        try {
            setForegroundAsync(foregroundInfo(applicationContext)).get()
        } catch (_: Exception) {
        }
        val json = JSONObject(RustDownloads.run(applicationContext.filesDir.path, RUN_SECONDS))
        if (json.has("error")) return Result.retry()
        if (json.optBoolean("notify", true)) notifyFinished(applicationContext, json)
        if (json.optInt("waiting") > 0) start(applicationContext, wifiOnly, append = true)
        return Result.success()
    }

    private val wifiOnly get() = inputData.getBoolean("wifi", true)

    companion object {
        private const val WORK = "downloads"
        private const val CHANNEL = "downloads"
        private const val ID = 4050
        private const val RUNNING_ID = 4053

        private fun channel(context: Context) = context.getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel(CHANNEL, "Downloads", NotificationManager.IMPORTANCE_LOW))

        fun foregroundInfo(context: Context): ForegroundInfo {
            channel(context)
            val n = NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_notify)
                .setColor(0xFF9C4128.toInt())
                .setContentTitle("Downloading chapters")
                .setContentText("Keeps going with Booktale closed")
                .setContentIntent(UpdateWorker.open(context, "downloads", 3))
                .setOngoing(true)
                .setSilent(true)
                .build()
            return if (Build.VERSION.SDK_INT >= 29) {
                ForegroundInfo(RUNNING_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                ForegroundInfo(RUNNING_ID, n)
            }
        }
        private const val RUN_SECONDS = 8 * 60

        /** Start (or queue after the running one) a download run. */
        fun start(context: Context, wifiOnly: Boolean, append: Boolean = false) {
            val request = OneTimeWorkRequestBuilder<DownloadWorker>()
                .setConstraints(
                    Constraints.Builder()
                        .setRequiredNetworkType(if (wifiOnly) NetworkType.UNMETERED else NetworkType.CONNECTED)
                        .build(),
                )
                .setInputData(androidx.work.workDataOf("wifi" to wifiOnly))
                .build()
            WorkManager.getInstance(context).enqueueUniqueWork(
                WORK,
                if (append) ExistingWorkPolicy.APPEND_OR_REPLACE else ExistingWorkPolicy.KEEP,
                request,
            )
        }

        /** "Downloaded · Trash of the Count's Family" when novels finished in this run. */
        private fun notifyFinished(context: Context, summary: JSONObject) {
            val finished = summary.optJSONArray("finished") ?: return
            if (finished.length() == 0 || !UpdateWorker.allowed(context)) return
            context.getSystemService(NotificationManager::class.java)
                .createNotificationChannel(NotificationChannel(CHANNEL, "Downloads", NotificationManager.IMPORTANCE_LOW))
            val titles = (0 until finished.length()).map { finished.getString(it) }
            val title = if (titles.size == 1) "Downloaded · ${titles[0]}" else "Downloaded ${titles.size} novels"
            val open = UpdateWorker.open(context, "downloads", 3)
            NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_notify)
                .setColor(0xFF9C4128.toInt())
                .setContentTitle(title)
                .setContentText(if (titles.size == 1) "Ready to read offline" else titles.joinToString(", "))
                .setContentIntent(open)
                .setAutoCancel(true)
                .quietly(context)
                .build()
                .let { NotificationManagerCompat.from(context).notify(ID, it) }
        }
    }
}
