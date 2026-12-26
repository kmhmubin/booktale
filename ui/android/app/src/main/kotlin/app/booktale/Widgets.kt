package app.booktale

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Shader
import android.os.Bundle
import android.text.format.DateFormat
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.io.File
import java.util.Date
import java.util.TimeZone

/**
 * Home-screen widgets (Figma 8.1–8.4). They draw `widget_state.json`, which Rust writes when the app is left and
 * after background work ([refresh]); drawing never starts Flutter or Rust. The file has no names in Incognito, and
 * never hidden novels.
 */
object Widgets {
    private val all = listOf(WidgetReading::class.java, WidgetNews::class.java, WidgetStreak::class.java, WidgetGoal::class.java)

    fun offsetMinutes() = TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 60_000

    /** Have Rust write the file, then redraw what is on the home screen. Off the main thread. */
    fun refresh(context: Context) {
        RustUpdates.widgets(context.filesDir.path, offsetMinutes())
        val manager = AppWidgetManager.getInstance(context) ?: return
        for (kind in all) {
            val ids = manager.getAppWidgetIds(ComponentName(context, kind))
            if (ids.isNotEmpty()) draw(context, manager, ids, kind.getDeclaredConstructor().newInstance())
        }
    }

    internal fun draw(context: Context, manager: AppWidgetManager, ids: IntArray, kind: BooktaleWidget) {
        val state = runCatching { JSONObject(File(context.filesDir, "widget_state.json").readText()) }.getOrNull()
        for (id in ids) {
            val size = manager.getAppWidgetOptions(id)
            fun at(option: String) = kind.views(context, state, size.getInt(option).takeIf { it > 0 } ?: 180)
            // The launcher's heights: the smaller is the landscape one.
            val upright = at(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)
            manager.updateAppWidget(id, RemoteViews(at(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT), upright))
        }
    }

    /** The day number Rust uses: days since 1970 in the phone's own time zone. */
    fun today() = Math.floorDiv(System.currentTimeMillis() / 1000 + offsetMinutes() * 60, 86_400L)

    /** [path] scaled down to [height] px with rounded corners: a widget's pictures cross to the launcher in one parcel. */
    fun cover(context: Context, path: String?, height: Int, radius: Float): Bitmap? {
        if (path.isNullOrEmpty()) return null
        return runCatching {
            val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, size)
            val step = Integer.highestOneBit((size.outHeight / height).coerceAtLeast(1))
            val src = BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = step }) ?: return null
            val width = height * 2 / 3
            // Fill 2:3, cropping what sticks out, like covers in the app.
            val scale = maxOf(width / src.width.toFloat(), height / src.height.toFloat())
            val fit = Matrix().apply {
                setScale(scale, scale)
                postTranslate((width - src.width * scale) / 2, (height - src.height * scale) / 2)
            }
            val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply {
                shader = BitmapShader(src, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply { setLocalMatrix(fit) }
            }
            Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also {
                Canvas(it).drawRoundRect(0f, 0f, width.toFloat(), height.toFloat(), radius, radius, paint)
            }
        }.getOrNull()
    }
}

abstract class BooktaleWidget : AppWidgetProvider() {
    /** The widget for [s], or its empty state when the app hasn't written the file yet. Short ones ([height] dp) leave parts out. */
    abstract fun views(context: Context, s: JSONObject?, height: Int): RemoteViews

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = Widgets.draw(context, manager, ids, this)

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) =
        Widgets.draw(context, manager, intArrayOf(id), this)

    protected fun RemoteViews.show(id: Int, on: Boolean) = setViewVisibility(id, if (on) View.VISIBLE else View.GONE)

    /** Opens the app at [target] (HomeShell.openTab). */
    protected fun RemoteViews.opens(context: Context, target: String, code: Int, id: Int = android.R.id.background) =
        setOnClickPendingIntent(id, UpdateWorker.open(context, target, code))

    protected fun plural(n: Int, one: String) = "${"%,d".format(n)} $one${if (n == 1) "" else "s"}"

    protected fun dp(context: Context, v: Int) = (v * context.resources.displayMetrics.density).toInt()
}

class WidgetReading : BooktaleWidget() {
    override fun views(context: Context, s: JSONObject?, height: Int) = RemoteViews(context.packageName, R.layout.widget_reading).apply {
        val book = s?.optJSONObject("reading")
        val incognito = s?.optBoolean("incognito") == true
        show(R.id.eye, incognito)
        show(R.id.bar, book != null)
        show(R.id.button, height >= 140) // tapping anywhere does the same
        setInt(R.id.title, "setMaxLines", if (height >= 165) 2 else 1)
        setInt(R.id.detail, "setMaxLines", if (book == null) 2 else 1) // no bar under it then
        val unread = book?.optInt("count") ?: 0
        show(R.id.badge, unread > 0)
        setTextViewText(R.id.badge, if (unread > 999) "999+" else "$unread")
        val cover = Widgets.cover(context, book?.optString("cover"), dp(context, 144), dp(context, 6).toFloat())
        if (cover != null) setImageViewBitmap(R.id.cover, cover) else setImageViewResource(R.id.cover, R.drawable.widget_blank)
        if (book == null) {
            setTextViewText(R.id.label, "Booktale")
            setTextViewText(R.id.title, if (incognito) "Incognito is on" else "Nothing open yet")
            setTextViewText(R.id.detail, if (incognito) "What you read stays private" else "Your last novel shows here")
            setTextViewText(R.id.button, "Open")
            opens(context, "library", 20)
            return@apply
        }
        val fraction = book.optDouble("fraction", 0.0)
        val total = maxOf(book.optInt("total"), book.optInt("chapter"))
        setTextViewText(R.id.label, "Continue reading")
        setTextViewText(R.id.title, book.optString("title"))
        setTextViewText(R.id.detail, "Ch %,d of %,d · %d%%".format(book.optInt("chapter"), total, (fraction * 100).toInt()))
        setProgressBar(R.id.bar, 1000, (fraction * 1000).toInt(), false) // the same percentage as the line above
        setTextViewText(R.id.button, "Resume")
        opens(context, "read:${book.optLong("id")}", 21)
    }
}

class WidgetNews : BooktaleWidget() {
    override fun views(context: Context, s: JSONObject?, height: Int) = RemoteViews(context.packageName, R.layout.widget_news).apply {
        val rows = s?.optJSONArray("news")
        val count = s?.optInt("news_chapters") ?: 0
        val incognito = s?.optBoolean("incognito") == true
        // The clock time, not "5 min ago": nothing redraws the widget between checks.
        val at = s?.optLong("checked_at") ?: 0
        setTextViewText(R.id.checked, if (at > 0) checked(context, at) else "")
        val lines = listOf(
            listOf(R.id.row1, R.id.cover1, R.id.title1, R.id.count1),
            listOf(R.id.row2, R.id.cover2, R.id.title2, R.id.count2),
            listOf(R.id.row3, R.id.cover3, R.id.title3, R.id.count3),
        )
        val fit = ((height - 54) / 38).coerceIn(1, 3)
        for ((i, ids) in lines.withIndex()) {
            val (row, cover, title, chip) = ids
            val book = rows?.optJSONObject(i)
            // An empty row keeps its place, so one novel's row isn't stretched over the whole widget.
            setViewVisibility(row, if (rows == null || rows.length() == 0 || i >= fit) View.GONE else if (book == null) View.INVISIBLE else View.VISIBLE)
            if (book == null) continue
            setTextViewText(title, book.optString("title"))
            setTextViewText(chip, "+%,d".format(book.optInt("count")))
            val art = Widgets.cover(context, book.optString("cover"), dp(context, 36), dp(context, 3).toFloat())
            if (art != null) setImageViewBitmap(cover, art) else setImageViewResource(cover, R.drawable.widget_blank)
        }
        show(R.id.message, rows == null || rows.length() == 0)
        val novels = plural(s?.optInt("news_novels") ?: 0, "novel")
        setTextViewText(R.id.line, if (incognito && count > 0) "${plural(count, "new chapter")} in $novels" else "All caught up")
        setTextViewText(
            R.id.sub,
            if (incognito && count > 0) "Names are hidden while Incognito is on." else "New chapters in your library show here.",
        )
        opens(context, "recent", 22)
    }

    private fun checked(context: Context, at: Long): String {
        val then = Date(at * 1000)
        return if (System.currentTimeMillis() - then.time < 12 * 3_600_000) DateFormat.getTimeFormat(context).format(then)
        else DateFormat.format("d MMM", then).toString()
    }
}

class WidgetStreak : BooktaleWidget() {
    override fun views(context: Context, s: JSONObject?, height: Int) = RemoteViews(context.packageName, R.layout.widget_streak).apply {
        show(R.id.cat, height >= 135)
        val today = Widgets.today()
        val streak = if (s == null || today > s.optLong("streak_until")) 0 else s.optInt("streak")
        val week = if (s == null || today >= s.optLong("week") + 7) 0 else s.optInt("week_chapters")
        setTextViewText(R.id.streak, if (streak == 0) "No streak" else "%,d-day streak".format(streak))
        setTextViewText(R.id.week, if (week == 0 && streak == 0) "Read today to start one" else "${plural(week, "chapter")} this week")
        opens(context, "stats", 23)
    }
}

class WidgetGoal : BooktaleWidget() {
    override fun views(context: Context, s: JSONObject?, height: Int) = RemoteViews(context.packageName, R.layout.widget_goal).apply {
        show(R.id.goal, height >= 115)
        show(R.id.left, height >= 145)
        val minutes = if (s != null && s.optLong("day") == Widgets.today()) s.optInt("minutes") else 0
        val goal = s?.optInt("goal") ?: 30
        setTextViewText(R.id.minutes, "%,d".format(minutes))
        setProgressBar(R.id.ring, 1000, if (goal == 0) (if (minutes > 0) 1000 else 0) else minOf(1000, minutes * 1000 / goal), false)
        setTextViewText(R.id.goal, if (goal == 0) "$minutes min today" else "$minutes of $goal min")
        setTextViewText(
            R.id.left,
            when {
                goal == 0 -> "No daily goal"
                minutes >= goal -> "Goal met today"
                else -> "${plural(goal - minutes, "minute")} to go today"
            },
        )
        opens(context, "stats", 23)
    }
}
