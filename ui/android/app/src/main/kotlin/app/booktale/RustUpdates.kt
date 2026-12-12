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
}
