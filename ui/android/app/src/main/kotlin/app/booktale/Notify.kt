package app.booktale

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.util.Calendar
import java.util.concurrent.TimeUnit

/**
 * Settings › Notifications (Figma 7.51): Backup problems, Reading reminder and Quiet hours. Kept here, not in
 * Rust, because the workers read them without the Flutter engine. Times are minutes after midnight; -1 = off.
 */
object Notify {
    private fun prefs(context: Context) = context.getSharedPreferences("notify", Context.MODE_PRIVATE)

    fun get(context: Context): Map<String, Any> = prefs(context).let {
        mapOf(
            "backup" to it.getBoolean("backup", true),
            "reminder" to it.getInt("reminder", -1),
            "quietFrom" to it.getInt("quietFrom", -1),
            "quietTo" to it.getInt("quietTo", 7 * 60),
        )
    }

    fun set(context: Context, backup: Boolean, reminder: Int, quietFrom: Int, quietTo: Int) {
        prefs(context).edit().putBoolean("backup", backup).putInt("reminder", reminder)
            .putInt("quietFrom", quietFrom).putInt("quietTo", quietTo).apply()
        scheduleReminder(context)
    }

    /** Inside quiet hours: notifications arrive without sound or banner and wait in the shade (and Recent). */
    fun quiet(context: Context, now: Calendar = Calendar.getInstance()): Boolean {
        val from = prefs(context).getInt("quietFrom", -1)
        val to = prefs(context).getInt("quietTo", 7 * 60)
        return inside(now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE), from, to)
    }

    /** `m` within [from, to), which may wrap past midnight (22:00–07:00). */
    fun inside(m: Int, from: Int, to: Int): Boolean = when {
        from < 0 || from == to -> false
        from < to -> m in from until to
        else -> m >= from || m < to
    }

    fun NotificationCompat.Builder.quietly(context: Context): NotificationCompat.Builder =
        if (quiet(context)) setSilent(true).setPriority(NotificationCompat.PRIORITY_LOW) else this

    private const val REMINDER = "reading-reminder"
    private const val CHANNEL = "reminders"
    private const val BACKUP_ID = 4051
    private const val REMINDER_ID = 4052

    /** The next reminder, once; each one schedules the one after, so the time doesn't drift. */
    fun scheduleReminder(context: Context) {
        val at = prefs(context).getInt("reminder", -1)
        val wm = WorkManager.getInstance(context)
        if (at < 0) {
            wm.cancelUniqueWork(REMINDER)
            return
        }
        val now = Calendar.getInstance()
        val next = (now.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, at / 60)
            set(Calendar.MINUTE, at % 60)
            set(Calendar.SECOND, 0)
            if (!after(now)) add(Calendar.DAY_OF_YEAR, 1)
        }
        val request = OneTimeWorkRequestBuilder<ReminderWorker>()
            .setInitialDelay(next.timeInMillis - now.timeInMillis, TimeUnit.MILLISECONDS)
            .build()
        wm.enqueueUniqueWork(REMINDER, ExistingWorkPolicy.REPLACE, request)
    }

    private fun channel(context: Context) = context.getSystemService(NotificationManager::class.java)
        .createNotificationChannel(NotificationChannel(CHANNEL, "Reminders", NotificationManager.IMPORTANCE_DEFAULT))

    fun reminder(context: Context) {
        if (!UpdateWorker.allowed(context)) return
        // Rust words it from today's reading; "" = today's goal is met, so no reminder.
        val offset = java.util.TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 60_000
        val words = RustUpdates.reminder(context.filesDir.path, offset)
        if (words.isEmpty()) return
        channel(context)
        val open = UpdateWorker.open(context, "library", 5)
        NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_notify)
            .setColor(0xFF9C4128.toInt())
            .setContentTitle(words.substringBefore('\n'))
            .setContentText(words.substringAfter('\n'))
            .setContentIntent(open)
            .setAutoCancel(true)
            .quietly(context)
            .build()
            .let { NotificationManagerCompat.from(context).notify(REMINDER_ID, it) }
    }

    /** The automatic backup didn't finish; it runs again at the next update check. */
    fun backupFailed(context: Context) {
        if (!prefs(context).getBoolean("backup", true) || !UpdateWorker.allowed(context)) return
        channel(context)
        val open = UpdateWorker.open(context, "more", 6)
        NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_notify)
            .setColor(0xFF9C4128.toInt())
            .setContentTitle("Backup didn’t finish")
            .setContentText("Booktale tries again at the next update check.")
            .setContentIntent(open)
            .setAutoCancel(true)
            .quietly(context)
            .build()
            .let { NotificationManagerCompat.from(context).notify(BACKUP_ID, it) }
    }
}

class ReminderWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        Notify.reminder(applicationContext)
        Notify.scheduleReminder(applicationContext)
        return Result.success()
    }
}
