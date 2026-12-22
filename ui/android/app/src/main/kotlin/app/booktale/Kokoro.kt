package app.booktale

import com.k2fsa.sherpa.onnx.OfflineTts
import com.k2fsa.sherpa.onnx.OfflineTtsConfig
import com.k2fsa.sherpa.onnx.OfflineTtsKokoroModelConfig
import com.k2fsa.sherpa.onnx.OfflineTtsModelConfig
import java.io.File

/**
 * Kokoro, an open on-device neural voice ("kokoro:<speaker>"), run by sherpa-onnx. The model is downloaded
 * from the Voice page into the folder [RustTts.kokoroDir] reports (bt-core local_tts.rs) and loaded on first use.
 * Callers run off the main thread; one sentence at a time.
 */
object Kokoro {
    private var tts: OfflineTts? = null
    private var loaded = ""

    fun isKokoro(voice: String) = voice.startsWith("kokoro:")

    /** Write [text] in [voice] to [out] (WAV). "" on success, else "!reason" so the device voice reads it instead. */
    @Synchronized
    fun synth(voice: String, text: String, out: File): String = runCatching {
        val dir = RustTts.kokoroDir()
        if (dir.isEmpty()) return "!the Kokoro voice isn’t downloaded"
        val t0 = android.os.SystemClock.elapsedRealtime()
        val engine = tts?.takeIf { loaded == dir } ?: load(dir)
        val t1 = android.os.SystemClock.elapsedRealtime()
        val audio = engine.generate(text, voice.substringAfter(':').toIntOrNull() ?: 0, 1.0f)
        val ms = android.os.SystemClock.elapsedRealtime() - t1
        val secs = audio.samples.size.toFloat() / maxOf(1, audio.sampleRate)
        android.util.Log.i("Kokoro", "load ${t1 - t0} ms, ${text.length} chars in $ms ms for ${"%.1f".format(secs)} s audio (RTF ${"%.2f".format(ms / 1000f / maxOf(secs, 0.01f))})")
        when {
            audio.samples.isEmpty() -> "!Kokoro made no audio"
            !audio.save(out.path) -> "!couldn’t save Kokoro audio"
            else -> ""
        }
    }.getOrElse { "!Kokoro: ${it.message}" }

    private fun load(dir: String): OfflineTts {
        tts?.release()
        val kokoro = OfflineTtsKokoroModelConfig().apply {
            model = listOf("model.onnx", "model.int8.onnx").map { "$dir/$it" }.first { File(it).exists() }
            voices = "$dir/voices.bin"
            tokens = "$dir/tokens.txt"
            dataDir = "$dir/espeak-ng-data"
        }
        val model = OfflineTtsModelConfig().apply {
            this.kokoro = kokoro
            // The big cores; more threads only contend with the player and the UI.
            numThreads = minOf(4, Runtime.getRuntime().availableProcessors())
            provider = "cpu"
        }
        // assetManager = null: load from files, not APK assets.
        return OfflineTts(null, OfflineTtsConfig().apply { this.model = model }).also {
            tts = it
            loaded = dir
        }
    }

    /** Free the model's memory (~200 MB) when listening stops. */
    @Synchronized
    fun release() {
        tts?.release()
        tts = null
        loaded = ""
    }
}
