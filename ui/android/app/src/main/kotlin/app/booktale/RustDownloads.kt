package app.booktale

/** JNI bridge to the Rust download queue (crates/bt-ffi/src/jni_downloads.rs). */
object RustDownloads {
    init {
        System.loadLibrary("bt_ffi")
    }

    /** Fetch queued chapters for up to [seconds]; JSON summary (see jni_downloads.rs). */
    @JvmStatic external fun run(dataDir: String, seconds: Int): String
}
