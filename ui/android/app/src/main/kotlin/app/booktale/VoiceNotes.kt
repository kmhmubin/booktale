package app.booktale

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.LinkedBlockingQueue
import kotlin.math.abs

/**
 * Voice notes in the reader (Figma 3.79–3.81): record AAC into a file the Dart side names, report the level
 * for the waveform, play it back. One recording and one playback at a time.
 *
 * Android 13+ also writes down what is said while recording (3.80): the app opens the microphone once and the
 * same sound goes to the file and to the phone's speech service. Older phones record without a transcript.
 */
class VoiceNotes(private val activity: MainActivity) {
    private var recorder: MediaRecorder? = null
    private var capture: Capture? = null
    private var last: Capture? = null // the finished one: its last words still arrive for a moment
    private var player: MediaPlayer? = null
    private var startedAt = 0L
    private var pending: Pair<String, MethodChannel.Result>? = null

    fun handle(method: String, arg: Any?, result: MethodChannel.Result) {
        when (method) {
            "record" -> {
                val path = arg as String
                if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                    result.success(start(path))
                } else {
                    pending?.second?.success(false)
                    pending = path to result
                    activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST)
                }
            }
            "level" -> result.success(capture?.level ?: runCatching { recorder?.maxAmplitude ?: 0 }.getOrDefault(0))
            "transcript" -> result.success((capture ?: last)?.transcript() ?: "")
            "stop" -> result.success(stop())
            "cancel" -> {
                stop()
                result.success(null)
            }
            "play" -> {
                player?.release()
                player = runCatching {
                    MediaPlayer().apply {
                        setDataSource(arg as String)
                        prepare()
                        setOnCompletionListener { it.release(); if (player === it) player = null }
                        start()
                    }
                }.getOrNull()
                result.success(player?.duration)
            }
            "position" -> result.success(runCatching { player?.currentPosition }.getOrNull())
            "pause" -> {
                player?.release()
                player = null
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    fun onPermission(requestCode: Int, granted: Boolean): Boolean {
        if (requestCode != REQUEST) return false
        val (path, result) = pending ?: return true
        pending = null
        result.success(granted && start(path))
        return true
    }

    private fun start(path: String): Boolean {
        stop()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            capture = runCatching { Capture(path) }.getOrNull()
            if (capture != null) {
                startedAt = SystemClock.elapsedRealtime()
                return true
            }
        }
        val r = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) MediaRecorder(activity) else @Suppress("DEPRECATION") MediaRecorder()
        return runCatching {
            r.setAudioSource(MediaRecorder.AudioSource.MIC)
            r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            r.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            r.setAudioEncodingBitRate(64_000)
            r.setAudioSamplingRate(44_100)
            r.setOutputFile(path)
            r.prepare()
            r.start()
            recorder = r
            startedAt = SystemClock.elapsedRealtime()
            true
        }.getOrElse {
            r.release()
            false
        }
    }

    /** Milliseconds recorded, or null when nothing was recording (or it was too short to keep). */
    private fun stop(): Long? {
        val ms = SystemClock.elapsedRealtime() - startedAt
        capture?.let {
            capture = null
            last = it
            return if (it.stop()) ms else null
        }
        val r = recorder ?: return null
        recorder = null
        val ok = runCatching { r.stop() }.isSuccess
        r.release()
        return if (ok) ms else null
    }

    /**
     * One microphone capture (16 kHz mono PCM) feeding an AAC encoder into [path] and, through a pipe, the speech
     * service for the live transcript. The speech side gets its own writer thread so a slow service never holds
     * up the recording.
     */
    private inner class Capture(path: String) {
        private val rate = 16_000
        private val mic = AudioRecord(
            MediaRecorder.AudioSource.MIC, rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT,
            maxOf(AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT), rate),
        )
        private val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        private val muxer = MediaMuxer(path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        private var track = -1
        // The speech service's end of the sound; a new pipe for each listening session.
        @Volatile private var out: java.io.OutputStream? = null
        private var readEnd: ParcelFileDescriptor? = null
        private var restarting = false
        private val toSpeech = LinkedBlockingQueue<ByteArray>()
        private var speech: SpeechRecognizer? = null
        private val said = StringBuilder()
        @Volatile private var hearing = ""
        @Volatile private var running = true
        @Volatile var level = 0

        private val reader = Thread { runCatching { read() } }
        private val writer = Thread {
            while (true) {
                val b = toSpeech.take()
                if (b.isEmpty()) break
                runCatching { out?.write(b) } // a finished session closes its pipe: the next one takes over
            }
            runCatching { out?.close() } // end of sound: the service finishes the last words
        }

        init {
            if (mic.state != AudioRecord.STATE_INITIALIZED) {
                mic.release()
                throw IllegalStateException("microphone")
            }
            codec.configure(
                MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, 1).apply {
                    setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                    setInteger(MediaFormat.KEY_BIT_RATE, 64_000)
                    setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 8192)
                },
                null, null, MediaCodec.CONFIGURE_FLAG_ENCODE,
            )
            codec.start()
            mic.startRecording()
            listen()
            reader.start()
            writer.start()
        }

        fun transcript() = synchronized(said) { (said.toString() + " " + hearing).trim() }

        private fun listen() {
            if (!SpeechRecognizer.isRecognitionAvailable(activity)) return
            val s = SpeechRecognizer.createSpeechRecognizer(activity)
            speech = s
            s.setRecognitionListener(object : RecognitionListener {
                private fun add(b: Bundle?) {
                    // An empty final result still means the words heard so far stand.
                    val text = b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.trim()
                        ?.takeIf { it.isNotEmpty() } ?: hearing.trim()
                    synchronized(said) {
                        if (!text.isNullOrEmpty()) said.append(if (said.isEmpty()) "" else " ").append(text)
                        hearing = ""
                    }
                }

                override fun onPartialResults(b: Bundle?) {
                    hearing = b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull() ?: hearing
                }

                // The service may end a session at a pause: while recording, start the next one.
                fun again() {
                    if (!running || restarting) return
                    restarting = true
                    activity.window.decorView.postDelayed({
                        restarting = false
                        if (running) session(s)
                    }, 200)
                }

                override fun onSegmentResults(b: Bundle) = add(b)
                override fun onResults(b: Bundle?) {
                    add(b)
                    again()
                }

                override fun onEndOfSegmentedSession() = again()
                override fun onError(error: Int) {
                    add(null)
                    again()
                }
                override fun onReadyForSpeech(p: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rms: Float) {}
                override fun onBufferReceived(b: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onEvent(type: Int, p: Bundle?) {}
            })
            session(s)
        }

        private fun session(s: SpeechRecognizer) {
            val p = ParcelFileDescriptor.createPipe()
            val old = out
            out = ParcelFileDescriptor.AutoCloseOutputStream(p[1])
            runCatching { old?.close() }
            runCatching { readEnd?.close() }
            readEnd = p[0]
            runCatching {
                s.startListening(
                    Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                        .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                        .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, p[0])
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, rate)
                        // One session for the whole note: it ends when the sound does.
                        .putExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION, RecognizerIntent.EXTRA_AUDIO_SOURCE),
                )
            }
        }

        private fun read() {
            val buf = ByteArray(4096)
            var samples = 0L
            while (running) {
                val n = mic.read(buf, 0, buf.size)
                if (n <= 0) continue
                var peak = 0
                for (i in 0 until n - 1 step 2) peak = maxOf(peak, abs((buf[i].toInt() and 0xFF) or (buf[i + 1].toInt() shl 8)))
                level = peak
                toSpeech.put(buf.copyOf(n))
                encode(buf, n, samples * 1_000_000 / rate, false)
                samples += n / 2
            }
            encode(buf, 0, samples * 1_000_000 / rate, true)
        }

        private fun encode(buf: ByteArray, n: Int, us: Long, end: Boolean) {
            var off = 0
            var ended = false
            while (off < n || (end && !ended)) {
                val i = codec.dequeueInputBuffer(10_000)
                if (i >= 0) {
                    val input = codec.getInputBuffer(i)!!
                    val take = minOf(n - off, input.remaining())
                    input.put(buf, off, take)
                    off += take
                    ended = end && off >= n
                    codec.queueInputBuffer(i, 0, take, us, if (ended) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
                }
                drain(false)
            }
            if (end) drain(true)
        }

        private fun drain(toEnd: Boolean) {
            val info = MediaCodec.BufferInfo()
            var waits = 0
            while (true) {
                val o = codec.dequeueOutputBuffer(info, if (toEnd) 10_000 else 0)
                when {
                    o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        track = muxer.addTrack(codec.outputFormat)
                        muxer.start()
                    }
                    o >= 0 -> {
                        val config = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                        if (!config && info.size > 0 && track >= 0) muxer.writeSampleData(track, codec.getOutputBuffer(o)!!, info)
                        codec.releaseOutputBuffer(o, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                    }
                    o == MediaCodec.INFO_TRY_AGAIN_LATER -> if (!toEnd || ++waits > 100) return
                }
            }
        }

        /** True when the file holds sound. */
        fun stop(): Boolean {
            running = false
            reader.join(5000)
            toSpeech.put(ByteArray(0)) // the speech service hears the end of the sound and finishes
            mic.stop()
            mic.release()
            runCatching { codec.stop() }
            codec.release()
            val ok = track >= 0 && runCatching { muxer.stop() }.isSuccess
            muxer.release()
            // Let the last words arrive, then let go of the service.
            activity.window.decorView.postDelayed({ speech?.destroy(); runCatching { readEnd?.close() } }, 1500)
            return ok
        }
    }

    companion object {
        private const val REQUEST = 9
    }
}
