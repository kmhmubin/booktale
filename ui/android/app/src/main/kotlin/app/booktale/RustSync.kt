package app.booktale

/** JNI bridge to Rust sync (crates/bt-ffi/src/jni_sync.rs) for the background job. */
object RustSync {
    init {
        System.loadLibrary("bt_ffi")
    }

    /** {"on","provider","dropbox_token","dropbox_key"} or {"error"}. */
    @JvmStatic external fun state(dataDir: String): String

    /** One sync round: "" when it worked, else why. */
    @JvmStatic external fun run(dataDir: String, provider: String, token: String, appKey: String, device: String): String
}
