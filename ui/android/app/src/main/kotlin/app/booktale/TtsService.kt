package app.booktale

import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import java.io.File
import java.util.Locale

/**
 * Read-aloud playback that survives the UI closing.
 * Pulls sentences from Rust, synthesizes each to a file with Android TextToSpeech,
 * and plays the files through one Media3 player (lock screen + headset controls for free).
 */
// ponytail: Phase 0.5 spike. English voice only, 3 segments ahead, no cache reuse or engine router yet.
class TtsService : MediaSessionService() {
    private lateinit var player: ExoPlayer
    private lateinit var session: MediaSession
    private lateinit var tts: TextToSpeech
    private val main = Handler(Looper.getMainLooper())
    private val dir by lazy { File(cacheDir, "tts") }
    private val texts = HashMap<String, String>()
    private var ttsReady = false
    private var produced = 0
    private var inFlight = 0
    private var finished = false

    override fun onCreate() {
        super.onCreate()
        val speech = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_SPEECH)
            .build()
        player = ExoPlayer.Builder(this)
            .setAudioAttributes(speech, /* handleAudioFocus = */ true)
            .setHandleAudioBecomingNoisy(true)
            .build()
        player.addListener(object : Player.Listener {
            override fun onMediaItemTransition(item: MediaItem?, reason: Int) {
                item?.mediaId?.toIntOrNull()?.let(RustTts::setPlaying)
                fill()
            }

            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_ENDED && finished && inFlight == 0) stopSelf()
            }
        })
        session = MediaSession.Builder(this, player).build()
        // Started by an Intent, not a MediaController, so attach the session ourselves:
        // Media3 then posts the media notification and keeps the service in the foreground.
        addSession(session)
        tts = TextToSpeech(this) { status ->
            if (status != TextToSpeech.SUCCESS) {
                Log.e(TAG, "TextToSpeech init failed: $status")
                return@TextToSpeech
            }
            tts.language = Locale.US
            tts.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(id: String) {}
                override fun onDone(id: String) = main.post { onSynthesized(id) }.let {}
                @Deprecated("Deprecated in Java")
                override fun onError(id: String) = main.post { inFlight--; fill() }.let {}
            })
            ttsReady = true
            fill()
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_START) reset()
        return super.onStartCommand(intent, flags, startId)
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo) = session

    override fun onDestroy() {
        session.release()
        player.release()
        tts.shutdown()
        super.onDestroy()
    }

    private fun reset() {
        player.clearMediaItems()
        tts.stop()
        texts.clear()
        produced = 0
        inFlight = 0
        finished = false
        dir.deleteRecursively()
        dir.mkdirs()
        fill()
    }

    /** Keep [AHEAD] segments synthesized or in synthesis beyond the one playing. */
    private fun fill() {
        if (!ttsReady) return
        while (!finished && inFlight + player.mediaItemCount - player.currentMediaItemIndex - 1 < AHEAD) {
            val text = RustTts.nextSegment()
            if (text.isEmpty()) {
                finished = true
                break
            }
            val id = (produced++).toString()
            texts[id] = text
            inFlight++
            tts.synthesizeToFile(text, null, File(dir, "$id.wav"), id)
        }
    }

    private fun onSynthesized(id: String) {
        inFlight--
        val item = MediaItem.Builder()
            .setMediaId(id)
            .setUri(Uri.fromFile(File(dir, "$id.wav")))
            .setMediaMetadata(
                MediaMetadata.Builder().setTitle(texts[id]).setArtist("Booktale").build()
            )
            .build()
        player.addMediaItem(item)
        if (player.playbackState == Player.STATE_IDLE || player.playbackState == Player.STATE_ENDED) {
            player.prepare()
            player.play()
        }
        Log.i(TAG, "segment $id ready from Rust: ${texts[id]?.take(40)}")
        fill()
    }

    companion object {
        const val ACTION_START = "app.booktale.tts.START"
        private const val AHEAD = 3
        private const val TAG = "BooktaleTts"
    }
}
