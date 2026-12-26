package app.booktale

import com.k2fsa.sherpa.onnx.GeneratedAudio
import com.k2fsa.sherpa.onnx.GenerationConfig
import com.k2fsa.sherpa.onnx.OfflineTts
import com.k2fsa.sherpa.onnx.OfflineTtsConfig
import com.k2fsa.sherpa.onnx.OfflineTtsKokoroModelConfig
import com.k2fsa.sherpa.onnx.OfflineTtsModelConfig
import com.k2fsa.sherpa.onnx.OfflineTtsSupertonicModelConfig
import java.io.File

/**
 * Neural voices that run on the phone through sherpa-onnx: Supertonic ("supertonic:<n>") and Kokoro ("kokoro:<n>").
 * The Voice page downloads a model; Rust ([RustTts.localPlan], bt-core local_tts.rs) says where it is, which speaker
 * to use and, for Kokoro, how the words sound. One model is loaded at a time, on first use.
 * Callers run off the main thread; one sentence at a time.
 */
object LocalVoice {
    private var tts: OfflineTts? = null
    private var loaded = ""

    fun isLocal(voice: String) = voice.startsWith("supertonic:") || voice.startsWith("kokoro:")

    /**
     * Write [text] in [voice] to [out] (WAV), quickly enough to play at [speed]. "" on success, else "!reason" so the
     * device voice reads it instead.
     */
    fun synth(voice: String, text: String, lang: String, speed: Float, out: File): String = runCatching {
        val audio = generate(voice, text, lang, steps(speed)).first
        when {
            audio.samples.isEmpty() -> "!no audio"
            !audio.save(out.path) -> "!couldn’t save the audio"
            else -> ""
        }
    }.getOrElse { "!${it.message}" }

    /**
     * Seconds of work per second of speech (above 1 it can't keep up), saved as "<model>.speed" by the voice's page:
     * "0.77,1.90" for Supertonic (Fast, Best), "3.20" for Kokoro, "" if it failed.
     */
    fun measure(model: String): String = runCatching {
        val line = "The old lighthouse keeper climbed the stairs slowly, counting each step as he went."
        generate("$model:0", "Warming up.", "en", FAST) // the first run loads the model
        (if (model == "supertonic") listOf(FAST, BEST) else listOf(FAST))
            .joinToString(",") { "%.2f".format(java.util.Locale.ROOT, generate("$model:0", line, "en", it).second) }
    }.getOrElse {
        android.util.Log.w("LocalVoice", "measure $model", it)
        ""
    }

    /** Supertonic's quality, 3 to 8 passes over each sentence: the reader's choice, or the best that keeps up at [speed]. */
    private fun steps(speed: Float): Int {
        when (RustTts.pref("supertonic.quality")) {
            "best" -> return BEST
            "fast" -> return FAST
        }
        val (fast, best) = RustTts.pref("supertonic.speed").split(',').mapNotNull { it.toFloatOrNull() }
            .takeIf { it.size == 2 } ?: return FAST
        val each = maxOf(0.001f, (best - fast) / (BEST - FAST)) // time grows evenly with every pass
        return (FAST + ((KEEPS_UP / maxOf(speed, 0.1f) - fast) / each).toInt()).coerceIn(FAST, BEST)
    }

    /** The audio, and seconds of work per second of it. */
    @Synchronized
    private fun generate(voice: String, text: String, lang: String, steps: Int): Pair<GeneratedAudio, Float> {
        val plan = RustTts.localPlan(voice, text, lang)
        check(!plan.startsWith("!")) { plan.drop(1) }
        val (dir, sid, extra) = plan.split('\n', limit = 3)
        val cores = RustTts.fastCores() // this thread works too, and a new model's threads inherit it
        val engine = tts?.takeIf { loaded == dir } ?: load(dir, voice.startsWith("kokoro:"), cores)
        val config = GenerationConfig().apply { this.sid = sid.toInt() }
        val t0 = android.os.SystemClock.elapsedRealtime()
        val audio = if (voice.startsWith("kokoro:")) {
            config.phonemeCodepoints = arrayOf(extra.codePoints().toArray())
            engine.generateWithConfig("", config)
        } else {
            config.numSteps = steps
            config.extra = mapOf("lang" to extra)
            engine.generateWithConfig(text, config)
        }
        val ms = android.os.SystemClock.elapsedRealtime() - t0
        val secs = audio.samples.size.toFloat() / maxOf(1, audio.sampleRate)
        val rtf = ms / 1000f / maxOf(secs, 0.01f)
        android.util.Log.i("LocalVoice", "$voice steps $steps cores $cores: ${text.length} chars in $ms ms for ${"%.1f".format(secs)} s (RTF ${"%.2f".format(rtf)})")
        return audio to rtf
    }

    private fun load(dir: String, kokoro: Boolean, cores: Int): OfflineTts {
        release()
        val cfg = OfflineTtsModelConfig().apply {
            if (kokoro) {
                this.kokoro = OfflineTtsKokoroModelConfig().apply {
                    model = "$dir/model.onnx"
                    voices = "$dir/voices.bin"
                    tokens = "$dir/tokens.txt"
                    lexicon = "$dir/lexicon-us-en.txt" // required, unused: Rust sends phonemes
                }
            } else {
                supertonic = OfflineTtsSupertonicModelConfig().apply {
                    durationPredictor = "$dir/duration_predictor.int8.onnx"
                    textEncoder = "$dir/text_encoder.int8.onnx"
                    vectorEstimator = "$dir/vector_estimator.int8.onnx"
                    vocoder = "$dir/vocoder.int8.onnx"
                    ttsJson = "$dir/tts.json"
                    unicodeIndexer = "$dir/unicode_indexer.bin"
                    voiceStyle = "$dir/voice.bin"
                }
            }
            // More threads only contend with the player and the UI.
            numThreads = minOf(4, if (cores > 0) cores else Runtime.getRuntime().availableProcessors())
            provider = "cpu"
        }
        // assetManager = null: load from files, not APK assets.
        return OfflineTts(null, OfflineTtsConfig().apply { model = cfg }).also {
            tts = it
            loaded = dir
        }
    }

    /** Free the model's memory (hundreds of MB) when listening stops. */
    @Synchronized
    fun release() {
        tts?.release()
        tts = null
        loaded = ""
    }

    private const val FAST = 3
    private const val BEST = 8
    private const val KEEPS_UP = 0.8f // leaves room for the player, the UI and a warm phone
}
