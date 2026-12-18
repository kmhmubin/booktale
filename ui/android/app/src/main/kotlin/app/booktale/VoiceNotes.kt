package app.booktale

import android.Manifest
import android.content.pm.PackageManager
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.os.Build
import android.os.SystemClock
import io.flutter.plugin.common.MethodChannel

/**
 * Voice notes in the reader (Figma 3.79–3.81): record AAC into a file the Dart side names, report the level
 * for the waveform, play it back. One recording and one playback at a time.
 */
class VoiceNotes(private val activity: MainActivity) {
    private var recorder: MediaRecorder? = null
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
            "level" -> result.success(runCatching { recorder?.maxAmplitude ?: 0 }.getOrDefault(0))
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
        val r = recorder ?: return null
        recorder = null
        val ms = SystemClock.elapsedRealtime() - startedAt
        val ok = runCatching { r.stop() }.isSuccess
        r.release()
        return if (ok) ms else null
    }

    companion object {
        private const val REQUEST = 9
    }
}
