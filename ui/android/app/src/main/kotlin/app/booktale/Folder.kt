package app.booktale

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.util.Log
import java.io.FileNotFoundException
import java.util.concurrent.ConcurrentHashMap

/**
 * The Booktale folder (Downloads, Backups, Local, Logs) in a folder the person picked: Storage Access Framework, no
 * permission. Rust calls [open], [remove], [list] by relative path (crates/bt-ffi/src/jni_folder.rs) and gets file
 * descriptors back, so it reads and writes normally.
 *
 * Slots: 0 is the folder in use, 1 a newly picked one while Rust moves everything there; [commit] settles it. 2 is the
 * folder that was picked, around slot 0 (or the same): the person's own books are looked for there, never written.
 * Only phone storage and SD cards (`com.android.externalstorage.documents`) are accepted: their document ids are
 * paths, so a file's id is built from its relative path without walking folders.
 */
object Folder {
    private const val AUTHORITY = "com.android.externalstorage.documents"
    const val REQUEST = 31
    private const val TAG = "BooktaleFolder"
    private lateinit var app: Context
    private val prefs get() = app.getSharedPreferences("folder", Context.MODE_PRIVATE)

    /** Folders known to exist, so writing many chapters doesn't ask the provider each time. */
    private val dirs = ConcurrentHashMap.newKeySet<String>()

    init {
        System.loadLibrary("bt_ffi")
    }

    @JvmStatic private external fun attach()

    /** At process start (Application), before Flutter or a background worker opens the library. */
    fun setup(context: Context) {
        app = context.applicationContext
        attach()
    }

    private fun key(slot: Int) = if (slot == 0) "tree" else "pending"

    /** The picked tree and the document id of its Booktale folder inside it. */
    private fun at(slot: Int): Pair<Uri, String>? {
        if (slot == 2) return at(0)?.first?.let { it to DocumentsContract.getTreeDocumentId(it) }
        val tree = prefs.getString(key(slot), null)?.let(Uri::parse) ?: return null
        val base = prefs.getString("${key(slot)}.base", null) ?: return null
        return tree to base
    }

    private fun uri(tree: Uri, id: String) = DocumentsContract.buildDocumentUriUsingTree(tree, id)

    private fun id(base: String, rel: String) = if (rel.isEmpty()) base else if (base.endsWith(':')) "$base$rel" else "$base/$rel"

    private fun exists(u: Uri): Boolean = try {
        app.contentResolver.query(u, arrayOf(Document.COLUMN_DOCUMENT_ID), null, null, null)?.use { it.count > 0 } ?: false
    } catch (_: Exception) {
        false
    }

    /** Make the folder `rel` (and its parents). */
    @Synchronized private fun ensureDir(tree: Uri, base: String, rel: String) {
        val id = id(base, rel)
        if (id in dirs) return
        if (rel.isNotEmpty() && !exists(uri(tree, id))) {
            val parent = rel.substringBeforeLast('/', "")
            ensureDir(tree, base, parent)
            DocumentsContract.createDocument(
                app.contentResolver, uri(tree, id(base, parent)), Document.MIME_TYPE_DIR, rel.substringAfterLast('/'),
            ) ?: throw FileNotFoundException("Couldn't make $rel")
        }
        dirs += id
    }

    @Synchronized private fun createFile(tree: Uri, base: String, rel: String) {
        val u = uri(tree, id(base, rel))
        if (exists(u)) return
        val parent = rel.substringBeforeLast('/', "")
        ensureDir(tree, base, parent)
        // octet-stream: the provider keeps the name as given (no extension added).
        DocumentsContract.createDocument(
            app.contentResolver, uri(tree, id(base, parent)), "application/octet-stream", rel.substringAfterLast('/'),
        ) ?: throw FileNotFoundException("Couldn't make $rel")
    }

    @JvmStatic fun has(slot: Int): Boolean = at(slot) != null

    /** mode 0 read, 1 write (create or truncate), 2 append. The descriptor, -1 when missing, -2 on other errors. */
    @JvmStatic fun open(slot: Int, rel: String, mode: Int): Int {
        val (tree, base) = at(slot) ?: return -2
        return try {
            if (mode != 0) createFile(tree, base, rel)
            // "rwt": plain "w" doesn't truncate on some Android versions.
            val m = when (mode) { 0 -> "r"; 1 -> "rwt"; else -> "wa" }
            app.contentResolver.openFileDescriptor(uri(tree, id(base, rel)), m)?.detachFd() ?: -2
        } catch (_: FileNotFoundException) {
            -1
        } catch (e: Exception) {
            Log.w(TAG, "open $rel", e)
            -2
        }
    }

    /** A file, or a folder with everything in it. Already gone is fine. */
    @JvmStatic fun remove(slot: Int, rel: String): Boolean {
        val (tree, base) = at(slot) ?: return false
        val id = id(base, rel)
        dirs.removeAll { it == id || it.startsWith("$id/") }
        val u = uri(tree, id)
        return try {
            !exists(u) || DocumentsContract.deleteDocument(app.contentResolver, u)
        } catch (e: Exception) {
            Log.w(TAG, "remove $rel", e)
            false
        }
    }

    /**
     * One line per entry: `name\tsize\td|f`. Empty when the folder doesn't exist; "!" when it does but can't be read now,
     * which must never pass for empty: a move deletes what it has copied.
     */
    @JvmStatic fun list(slot: Int, rel: String): String {
        val (tree, base) = at(slot) ?: return ""
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id(base, rel))
        val cols = arrayOf(Document.COLUMN_DISPLAY_NAME, Document.COLUMN_SIZE, Document.COLUMN_MIME_TYPE)
        return try {
            app.contentResolver.query(children, cols, null, null, null)?.use { c ->
                buildString {
                    while (c.moveToNext()) {
                        val dir = c.getString(2) == Document.MIME_TYPE_DIR
                        append(c.getString(0)).append('\t').append(c.getLong(1)).append('\t').append(if (dir) 'd' else 'f').append('\n')
                    }
                }
            } ?: if (exists(uri(tree, id(base, rel)))) "!" else ""
        } catch (e: Exception) {
            Log.w(TAG, "list $rel", e)
            if (exists(uri(tree, id(base, rel)))) "!" else ""
        }
    }

    /** 0: the move failed, forget the new pick. 1: the new pick becomes the folder. 2: forget the folder. */
    @JvmStatic fun commit(outcome: Int) {
        val old = prefs.getString("tree", null)
        val new = prefs.getString("pending", null)
        val e = prefs.edit()
        when (outcome) {
            1 -> e.putString("tree", new).putString("tree.base", prefs.getString("pending.base", null))
            2 -> e.remove("tree").remove("tree.base")
        }
        e.remove("pending").remove("pending.base").apply()
        dirs.clear()
        // Give back folder access no longer used.
        val unused = when (outcome) {
            0 -> listOf(new).filter { it != old }
            1 -> listOf(old).filter { it != new }
            else -> listOf(old, new)
        }
        unused.filterNotNull().forEach(::release)
    }

    private fun release(tree: String) = try {
        val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        app.contentResolver.releasePersistableUriPermission(Uri.parse(tree), flags)
    } catch (_: Exception) {
    }

    /** Where the folder is, as people see it in a file manager ("Documents/Booktale", "SD card/Booktale"). */
    fun where(slot: Int = 0): String? = at(slot)?.second?.let(::label)

    /** The name of the folder that was picked. */
    fun root(): String? = at(2)?.second?.let(::label)?.substringAfterLast('/')

    private fun label(id: String): String {
        val (volume, path) = id.split(':', limit = 2).let { it[0] to it.getOrElse(1) { "" } }
        return if (volume == "primary") path.ifEmpty { "Device storage" } else "SD card" + (if (path.isEmpty()) "" else "/$path")
    }

    /**
     * A folder is chosen but Android no longer lets us in (seen after the app's data was put back by hand). Every
     * read and write there fails quietly until it is picked again.
     */
    fun lost(): Boolean {
        val tree = at(0)?.first ?: return false
        return app.contentResolver.persistedUriPermissions.none { it.uri == tree && it.isWritePermission }
    }

    /** The system folder picker, opening at Documents. */
    fun pickIntent(): Intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
        putExtra(DocumentsContract.EXTRA_INITIAL_URI, DocumentsContract.buildDocumentUri(AUTHORITY, "primary:Documents"))
        addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
        )
    }

    /**
     * The picker answered. Keeps access, makes a Booktale folder inside the pick unless it is one, and saves it as the
     * new location (slot 1). Returns "where" it is, or an error message (null: nothing picked). When that is the Booktale
     * folder in use (access [lost] and given back, or simply picked again) it is in use at once, with nothing to move:
     * "again" is then "same", or "other" when a different folder around it was picked.
     */
    fun picked(resultCode: Int, data: Intent?): Result<Map<String, String>>? {
        val tree = data?.data?.takeIf { resultCode == Activity.RESULT_OK } ?: return null
        if (tree.authority != AUTHORITY) {
            return Result.failure(Exception("Pick a folder on this device or its SD card."))
        }
        return try {
            val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            app.contentResolver.takePersistableUriPermission(tree, flags)
            val picked = DocumentsContract.getTreeDocumentId(tree)
            val isBooktale = picked.substringAfterLast('/').substringAfterLast(':').equals("Booktale", ignoreCase = true)
            val base = if (isBooktale) picked else "$picked${if (picked.endsWith(':')) "" else "/"}Booktale"
            val same = prefs.getString("tree.base", null) == base
            val old = prefs.getString("tree", null)
            val slot = if (same) "tree" else "pending"
            prefs.edit().putString(slot, tree.toString()).putString("$slot.base", base).commit()
            if (same) {
                dirs.clear()
                if (old != null && old != tree.toString()) release(old)
            }
            // The Booktale folder itself, made inside the pick.
            if (!isBooktale && !exists(uri(tree, base))) {
                DocumentsContract.createDocument(app.contentResolver, uri(tree, picked), Document.MIME_TYPE_DIR, "Booktale")
                    ?: throw FileNotFoundException("Couldn't make the Booktale folder")
            }
            val again = if (!same) emptyMap() else mapOf("again" to if (old == tree.toString()) "same" else "other")
            Result.success(mapOf("where" to label(base)) + again)
        } catch (e: Exception) {
            Log.w(TAG, "pick", e)
            Result.failure(Exception("Booktale can't use that folder. Try another."))
        }
    }
}
