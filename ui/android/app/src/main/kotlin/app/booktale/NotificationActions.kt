package app.booktale

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationManagerCompat

/**
 * Buttons on the update notifications (Figma 4.35): Mark Read, Download, "Turn Off for <source>".
 * Runs Rust over JNI off the main thread, then clears the notification.
 */
class NotificationActions : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.getStringExtra(ACTION) ?: return
        val arg = intent.getStringExtra(ARG) ?: return
        val notification = intent.getIntExtra(NOTIFICATION, 0)
        val pending = goAsync()
        Thread {
            try {
                val queued = RustUpdates.act(context.filesDir.path, action, arg)
                if (queued > 0) {
                    val wifi = context.getSharedPreferences("downloads", Context.MODE_PRIVATE).getBoolean("wifi", true)
                    DownloadWorker.start(context, wifi)
                }
                NotificationManagerCompat.from(context).cancel(notification)
                Widgets.refresh(context)
            } finally {
                pending.finish()
            }
        }.start()
    }

    companion object {
        private const val ACTION = "action"
        private const val ARG = "arg"
        private const val NOTIFICATION = "notification"

        fun intent(context: Context, action: String, arg: String, notification: Int, code: Int): PendingIntent =
            PendingIntent.getBroadcast(
                context, code,
                Intent(context, NotificationActions::class.java)
                    .putExtra(ACTION, action).putExtra(ARG, arg).putExtra(NOTIFICATION, notification),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
    }
}
