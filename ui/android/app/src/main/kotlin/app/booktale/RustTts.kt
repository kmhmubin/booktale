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
}
