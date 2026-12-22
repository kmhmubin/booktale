package app.booktale

/** JNI bridge to the Rust read-aloud queue (crates/bt-ffi/src/jni_tts.rs). */
object RustTts {
    init {
        // Same library Flutter loads; safe to load twice. Lets the service run without the Flutter engine.
        System.loadLibrary("bt_ffi")
    }

    /** Next segment as "<lang>:<text>" (lang may be empty), or "" when finished. */
    @JvmStatic external fun nextSegment(): String

    /** Tell Rust which segment is audible now. */
    @JvmStatic external fun setPlaying(index: Int)

    /** Title of a chapter of the book being read aloud ("" if unknown). */
    @JvmStatic external fun chapterTitle(chapterId: Long): String

    /** Queue the chapter before (dir < 0) or after the one being spoken; false at the ends. Blocks on a fetch. */
    @JvmStatic external fun skipChapter(dir: Int): Boolean

    /** One segment in an online voice ("gemini:…", "eleven:…"): audio file path, or "!reason". Network: off main. */
    @JvmStatic external fun synth(voice: String, key: String, text: String): String

    /** Folder of the downloaded Kokoro model, or "" (bt-core local_tts.rs). */
    @JvmStatic external fun kokoroDir(): String

    /** An app setting ("" when unset). */
    @JvmStatic external fun pref(key: String): String

    fun isCloud(voice: String) = voice.substringBefore(':', "") in setOf("gemini", "eleven")

    /** The key saved for a cloud voice's service (Voice page), unsealed; null when none or sealed on another phone. */
    /** Gemini falls back to the AI features' Gemini key (More › AI): one Google AI Studio key does both. */
    fun cloudKey(voice: String): String? {
        val service = voice.substringBefore(':')
        fun from(pref: String) = runCatching { org.json.JSONObject(pref(pref)) }.getOrNull()?.optString(service).orEmpty()
        val v = from("voice.keys").ifEmpty { if (service == "gemini") from("ai.providers") else "" }.ifEmpty { return null }
        return if (v.startsWith("ks1:")) Secrets.open(v.removePrefix("ks1:")) else v
    }
}
