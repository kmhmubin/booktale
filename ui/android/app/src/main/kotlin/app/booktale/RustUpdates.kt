package app.booktale

/** JNI bridge to the Rust update check (crates/bt-ffi/src/jni_updates.rs). */
object RustUpdates {
    init {
        System.loadLibrary("bt_ffi")
    }

    /** Check every library novel; JSON summary (see jni_updates.rs). */
    @JvmStatic external fun check(dataDir: String): String

    /** A notification button: `read`/`download` chapter ids (comma-separated) or `off` a source id. */
    @JvmStatic external fun act(dataDir: String, action: String, arg: String): Int

    /** The automatic backup if it's due: 1 made, 0 not due, -1 failed. */
    @JvmStatic external fun backup(dataDir: String): Int

    /** Reading reminder as "title\ntext", or "" when today's goal is met (no reminder). */
    @JvmStatic external fun reminder(dataDir: String, offsetMinutes: Int): String

    /** Write `widget_state.json` for the home-screen widgets (Widgets.kt). */
    @JvmStatic external fun widgets(dataDir: String, offsetMinutes: Int): Boolean
}
