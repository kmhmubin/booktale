package app.booktale

import android.content.Context
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

/** Automatic backup (Backup & Sync › Back Up Automatically), apart from the update check so it still runs with
 *  update checks off. Every 12 hours; Rust makes one only when the last is 20 hours old and the setting is on,
 *  so it's daily, and a failed one is tried again 12 hours later. */
class BackupWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        if (RustUpdates.backup(applicationContext.filesDir.path) < 0) Notify.backupFailed(applicationContext)
        return Result.success()
    }

    companion object {
        fun schedule(context: Context) {
            val request = PeriodicWorkRequestBuilder<BackupWorker>(12, TimeUnit.HOURS)
                .setConstraints(Constraints.Builder().setRequiresBatteryNotLow(true).build())
                .build()
            WorkManager.getInstance(context).enqueueUniquePeriodicWork("backup", ExistingPeriodicWorkPolicy.KEEP, request)
        }
    }
}
