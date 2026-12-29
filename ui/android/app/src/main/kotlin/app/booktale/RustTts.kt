package app.booktale

/** JNI bridge to the Rust read-aloud queue (crates/bt-ffi/src/jni_tts.rs). */
object RustTts {
    init {
        // Same library Flutter loads; safe to load twice. Lets the service run without the Flutter engine.
        System.loadLibrary("bt_ffi")
    }

    /** Next segment as "<index>|<chapter id>|<lang>:<text>" (lang may be empty), "~" while the next chapter loads, or "" when finished. */
    @JvmStatic external fun nextSegment(): String

    /** Tell Rust which segment is audible now. */
    @JvmStatic external fun setPlaying(index: Int, offsetMinutes: Int)

    /** Everything was played: the last chapter counts as heard. */
    @JvmStatic external fun finished(offsetMinutes: Int)

    /** Add listening time to Statistics. */
    @JvmStatic external fun listened(bookId: Long, seconds: Int, offsetMinutes: Int)

    /** Title of a chapter of the book being read aloud ("" if unknown). */
    @JvmStatic external fun chapterTitle(chapterId: Long): String

    /** Queue the chapter before (dir < 0) or after the one being spoken; false at the ends. Blocks on a fetch. */
    @JvmStatic external fun skipChapter(dir: Int): Boolean

    /** One segment in an online voice ("gemini:…", "eleven:…"): audio file path, or "!reason". Network: off main. */
    @JvmStatic external fun synth(voice: String, key: String, text: String): String

    /** How to say [text] with a downloaded model (bt-core local_tts.rs): "folder\nspeaker\nextra", or "!reason". */
    @JvmStatic external fun localPlan(voice: String, text: String, lang: String): String

    /** Keep this thread and those it starts on the fast CPU cores; returns how many, 0 if they're all alike. */
    @JvmStatic external fun fastCores(): Int

    /** An app setting ("" when unset). */
    @JvmStatic external fun pref(key: String): String

    fun isCloud(voice: String) = voice.substringBefore(':', "") in setOf("gemini", "eleven")

    /** The key saved for a cloud voice's service (More › AI Providers), unsealed; null when none or sealed elsewhere. */
    fun cloudKey(voice: String): String? {
        val service = voice.substringBefore(':')
        fun from(pref: String) = runCatching { org.json.JSONObject(pref(pref)) }.getOrNull()?.optString(service).orEmpty()
        // voice.keys: before the app's first start after the upgrade moves them (cloud_voices.dart migrateVoiceKeys).
        val v = from("ai.providers").ifEmpty { from("voice.keys") }.ifEmpty { return null }
        return if (v.startsWith("ks1:")) Secrets.open(v.removePrefix("ks1:")) else v
    }
}
