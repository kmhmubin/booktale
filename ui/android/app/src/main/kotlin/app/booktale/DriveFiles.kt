package app.booktale

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Books from a cloud drive through its own app: the reader picks files there, and Booktale gets copies of only those.
 *  Needs no sign-in or app key of ours. */
object DriveFiles {
    const val REQUEST = 12

    private val apps = mapOf(
        "gdrive" to "com.google.android.apps.docs",
        "onedrive" to "com.microsoft.skydrive",
        "dropbox" to "com.dropbox.android",
    )
    private var pending: MethodChannel.Result? = null

    /** The drives whose app is on this phone. */
    fun installed(activity: Activity): List<String> =
        apps.filterValues { activity.packageManager.getLaunchIntentForPackage(it) != null }.keys.toList()

    /** Answers `[{name, path}]`, empty when nothing was picked, or the error "missing" without the drive's app. */
    fun pick(activity: Activity, drive: String, result: MethodChannel.Result) {
        if (drive !in installed(activity)) return result.error("missing", null, null)
        val intent = Intent(Intent.ACTION_GET_CONTENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        pending?.success(emptyList<Any>())
        pending = result
        try {
            activity.startActivityForResult(Intent(intent).setPackage(apps[drive]), REQUEST)
        } catch (_: ActivityNotFoundException) {
            // This version of its app has no picker of its own; Android's lists every drive on the phone.
            try {
                activity.startActivityForResult(intent, REQUEST)
            } catch (_: ActivityNotFoundException) {
                pending = null
                result.success(emptyList<Any>())
            }
        }
    }

    fun onResult(activity: Activity, resultCode: Int, data: Intent?) {
        val result = pending ?: return
        pending = null
        val clip = data?.clipData
        val picked = when {
            resultCode != Activity.RESULT_OK -> emptyList()
            clip != null -> List(clip.itemCount) { clip.getItemAt(it).uri }
            else -> listOfNotNull(data?.data)
        }.filterNotNull().filter {
            // Another app chose these: never a path into our own files.
            it.scheme == ContentResolver.SCHEME_CONTENT && it.authority?.startsWith(activity.packageName) != true
        }
        val app = activity.applicationContext
        Thread {
            val dir = File(app.cacheDir, "drive_books").apply { deleteRecursively() }
            val copies = runCatching {
                picked.mapIndexed { i, uri ->
                    val name = name(app.contentResolver, uri)
                    val to = File(dir, "$i/$name").apply { parentFile!!.mkdirs() }
                    app.contentResolver.openInputStream(uri)!!.use { from -> to.outputStream().use(from::copyTo) }
                    mapOf("name" to name, "path" to to.path)
                }
            }
            activity.runOnUiThread {
                copies.fold({ result.success(it) }, { result.error("copy", it.message, null) })
            }
        }.start()
    }

    private fun name(resolver: ContentResolver, uri: Uri): String {
        val shown = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null }
        return shown?.substringAfterLast('/')?.takeLast(120)?.takeUnless { it.isBlank() || it == "." || it == ".." } ?: "Book"
    }
}
