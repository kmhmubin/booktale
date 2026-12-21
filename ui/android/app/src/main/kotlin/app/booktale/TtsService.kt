package app.booktale

import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import java.io.File
import java.util.Locale

/**
 * Read-aloud playback that survives the UI closing.
 * Pulls segments from Rust, synthesizes each to a file with Android TextToSpeech,
 * and plays the files through one Media3 player (lock screen + headset controls for free).
 *
 * Utterance and media ids are "<generation>-<segment index>": every restart bumps the
 * generation, so late callbacks from a previous run are ignored instead of corrupting this one.
 */
// ponytail: Phase 0.5 spike. No engine router, WAV files (opus cache comes with Phase 3).
class TtsService : MediaSessionService() {
    private lateinit var player: ExoPlayer
    private lateinit var session: MediaSession
    private lateinit var tts: TextToSpeech
    private val main = Handler(Looper.getMainLooper())
    private val dir by lazy { File(cacheDir, "tts") }
    private val texts = HashMap<String, String>()
    private val chapters = HashMap<String, Long>() // media id -> chapter id
    private var voiceName = "" // chosen device voice ("" = default for the language)
    private var bookTitle = "Booktale"
    private var cover: Uri? = null
    private var sleepAtChapterEnd = false
    private var sleepAt = 0L // elapsedRealtime when the sleep timer pauses; 0 = off
    private val sleep = Runnable { player.pause(); sleepAt = 0 }
    private var countdownUntil = 0L // next chapter starts then (Figma 3.41b); 0 = none
    private val countdown = Runnable { countdownUntil = 0; player.play() }
    private val defaultLocale = Locale.US
    private var voiceLang = "" // language of the voice currently set ("" = default)
    private var ttsReady = false
    private var generation = 0
    private var produced = 0
    private var inFlight = 0
    private var finished = false
    private var resetting = false
    private var startPaused = false // restart while paused: queue up, don't play
    private var paused = false // what the user sees: false while the first sentence is still being synthesized

    // Stress-test metrics, read by Flutter through the "stats" channel call.
    private val synthStart = HashMap<String, Long>()
    private val synthMs = ArrayList<Long>()
    private val errors = ArrayList<String>()
    private var maxChars = 0
    private var underruns = 0
    private var underrunAt = 0L
    private var gapMs = 0L

    override fun onCreate() {
        super.onCreate()
        instance = this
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
                // Sleep timer "At End of Chapter" (Figma 3.41): pause as the next chapter begins.
                if (resetting || item == null || player.mediaItemCount == 0) return // clearMediaItems() in reset
                val prev = player.getMediaItemAt(maxOf(0, player.currentMediaItemIndex - 1)).mediaId
                val newChapter = chapters[item.mediaId] != chapters[prev] && prev != item.mediaId
                if (newChapter && sleepAtChapterEnd) {
                    sleepAtChapterEnd = false
                    player.pause()
                } else if (newChapter && reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO) {
                    // A 3 s breath between chapters, with Stop Here.
                    player.pause()
                    countdownUntil = SystemClock.elapsedRealtime() + COUNTDOWN_MS
                    main.postDelayed(countdown, COUNTDOWN_MS)
                }
                RustTts.setPlaying(indexOf(item.mediaId))
                dropPlayed()
                fill()
            }

            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                if (player.mediaItemCount > 0 && !resetting) paused = !playWhenReady
            }

            override fun onPlaybackStateChanged(state: Int) {
                if (state != Player.STATE_ENDED || resetting) return
                if (finished && inFlight == 0) {
                    stopSelf()
                } else {
                    underruns++
                    underrunAt = SystemClock.elapsedRealtime()
                }
            }

            // One bad file must not silence the rest: skip it and keep going.
            override fun onPlayerError(error: PlaybackException) {
                errors += "player: ${error.errorCodeName}"
                if (player.hasNextMediaItem()) player.seekToNextMediaItem()
                player.prepare()
                player.play()
            }
        })
        // Lock screen and headset ⏮ / ⏭ move by chapter; the queue itself is sentences.
        val chapterSkips = object : ForwardingPlayer(player) {
            override fun seekToNext() = skipChapter(1)
            override fun seekToNextMediaItem() = skipChapter(1)
            override fun seekToPrevious() = skipChapter(-1)
            override fun seekToPreviousMediaItem() = skipChapter(-1)
            override fun getAvailableCommands(): Player.Commands = super.getAvailableCommands().buildUpon()
                .addAll(*SKIPS.toIntArray()).build()
            override fun isCommandAvailable(command: Int) = command in SKIPS || super.isCommandAvailable(command)
        }
        session = MediaSession.Builder(this, chapterSkips).build()
        // Started by an Intent, not a MediaController, so attach the session ourselves:
        // Media3 then posts the media notification and keeps the service in the foreground.
        addSession(session)
        tts = TextToSpeech(this) { status ->
            if (status != TextToSpeech.SUCCESS) {
                errors += "tts init failed: $status"
                return@TextToSpeech
            }
            tts.language = defaultLocale
            tts.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(id: String) {
                    main.post { if (isCurrent(id)) synthStart[id] = SystemClock.elapsedRealtime() }
                }

                override fun onDone(id: String) = main.post { if (isCurrent(id)) onSynthesized(id) }.let {}

                override fun onError(id: String, errorCode: Int) = main.post {
                    if (!isCurrent(id)) return@post
                    errors += "synth $id (${texts[id]?.length} chars): code $errorCode"
                    inFlight--
                    fill()
                }.let {}

                @Deprecated("Deprecated in Java")
                override fun onError(id: String) = onError(id, -1)
            })
            ttsReady = true
            fill()
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_START) {
            intent.getFloatExtra("speed", 0f).takeIf { it > 0 }?.let { player.setPlaybackSpeed(it) }
            voiceName = intent.getStringExtra("voice").orEmpty()
            bookTitle = intent.getStringExtra("book") ?: "Booktale"
            cover = intent.getStringExtra("cover")?.let { Uri.fromFile(File(it)) }
            voiceLang = "\u0000" // re-pick the voice for the first segment
            reset()
        }
        return super.onStartCommand(intent, flags, startId)
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo) = session

    override fun onDestroy() {
        instance = null
        main.removeCallbacks(sleep)
        main.removeCallbacks(retry)
        main.removeCallbacks(countdown)
        session.release()
        player.release()
        tts.shutdown()
        super.onDestroy()
    }

    private fun skipChapter(dir: Int) {
        Thread {
            if (RustTts.skipChapter(dir)) main.post {
                // The 3 s countdown pauses the player; a skip during it still plays.
                startPaused = !player.playWhenReady && countdownUntil == 0L
                cancelCountdown()
                reset()
            }
        }.start()
    }

    fun control(method: String, arg: Any?) {
        when (method) {
            "speed" -> {
                player.setPlaybackSpeed((arg as Number).toFloat())
                fill() // faster playback needs more segments ready
            }
            "next" -> player.seekToNextMediaItem()
            "previous" -> player.seekToPreviousMediaItem()
            "restart" -> { // Rust moved the queue (±15 s, another chapter): play from there
                startPaused = !player.playWhenReady
                reset()
            }
            "pause" -> { cancelCountdown(); paused = true; startPaused = player.mediaItemCount == 0; player.pause() }
            "play" -> { cancelCountdown(); paused = false; startPaused = false; player.play() }
            "voice" -> { // applies from the next synthesized sentence
                voiceName = arg as String
                voiceLang = "\u0000"
            }
            "sleep" -> { // minutes; -1 = at end of chapter; 0 = off
                main.removeCallbacks(sleep)
                sleepAt = 0
                val m = (arg as Number).toInt()
                sleepAtChapterEnd = m == -1
                if (m > 0) {
                    sleepAt = SystemClock.elapsedRealtime() + m * 60_000L
                    main.postAtTime(sleep, sleepAt)
                }
            }
        }
    }

    /** For the UI: playing, speed, sleep timer. */
    fun state(): Map<String, Any?> = mapOf(
        "playing" to !paused,
        "speed" to player.playbackParameters.speed.toDouble(),
        "sleep_ms" to if (sleepAt > 0) sleepAt - SystemClock.elapsedRealtime() else null,
        "sleep_chapter" to sleepAtChapterEnd,
        "countdown_ms" to if (countdownUntil > 0) countdownUntil - SystemClock.elapsedRealtime() else null,
        "finished" to (finished && inFlight == 0 && player.playbackState == Player.STATE_ENDED),
    )

    /** Installed device voices (Figma 3.39, 7.53): name, language tag, needs network. */
    fun voices(): List<Map<String, Any>> = if (!ttsReady) emptyList() else voiceList(tts)

    fun stats(): Map<String, Any?> {
        val files = dir.listFiles().orEmpty()
        return mapOf(
            "synthesized" to synthMs.size,
            "synth_avg_ms" to if (synthMs.isEmpty()) 0 else synthMs.average().toInt(),
            "synth_max_ms" to (synthMs.maxOrNull() ?: 0),
            "max_chars" to maxChars,
            "underruns" to underruns,
            "gap_ms" to gapMs,
            "errors" to errors.toList(),
            "items_in_player" to player.mediaItemCount,
            "in_flight" to inFlight,
            "cache_files" to files.size,
            "cache_kb" to files.sumOf { it.length() } / 1024,
            "speed" to player.playbackParameters.speed.toDouble(),
            "playing" to player.isPlaying,
            "bengali_voice" to tts.isLanguageAvailable(Locale.forLanguageTag("bn")),
        )
    }

    private fun isCurrent(id: String) = id.substringBefore('-') == generation.toString()

    private fun indexOf(id: String) = id.substringAfter('-').toInt()

    private fun reset() {
        generation++
        // clearMediaItems() fires player listeners synchronously (fill(), ENDED -> stopSelf);
        // ignore them until the new run's state is ready.
        resetting = true
        tts.stop()
        player.clearMediaItems()
        texts.clear()
        chapters.clear()
        main.removeCallbacks(retry)
        cancelCountdown()
        paused = startPaused
        produced = 0
        inFlight = 0
        synthStart.clear()
        synthMs.clear()
        errors.clear()
        maxChars = 0
        underruns = 0
        underrunAt = 0
        gapMs = 0
        dir.deleteRecursively()
        dir.mkdirs()
        finished = false
        resetting = false
        fill()
    }

    /** Keep the playlist and disk bounded: drop everything older than the previous item. */
    private fun dropPlayed() {
        while (player.currentMediaItemIndex > 1) {
            val old = player.getMediaItemAt(0)
            player.removeMediaItem(0)
            File(dir, "${old.mediaId}.wav").delete()
            texts.remove(old.mediaId)
        }
    }

    /** Keep [AHEAD] x speed segments synthesized or in synthesis beyond the one playing. */
    private fun fill() {
        if (!ttsReady || resetting) return
        val ahead = (AHEAD * maxOf(1f, player.playbackParameters.speed)).toInt()
        while (!finished && inFlight + player.mediaItemCount - player.currentMediaItemIndex - 1 < ahead) {
            val next = RustTts.nextSegment()
            if (next.isEmpty()) {
                finished = true
                break
            }
            if (next == "~") { // next chapter still loading in Rust: ask again shortly
                main.removeCallbacks(retry)
                main.postDelayed(retry, 400)
                break
            }
            val chapter = next.substringBefore('|').toLong()
            val lang = next.substringAfter('|').substringBefore(':')
            val text = next.substringAfter(':')
            useVoice(lang)
            val id = "$generation-${produced++}"
            texts[id] = text
            chapters[id] = chapter
            maxChars = maxOf(maxChars, text.length)
            inFlight++
            tts.synthesizeToFile(text, null, File(dir, "$id.wav"), id)
        }
    }

    private val retry = Runnable { fill() }

    private fun cancelCountdown() {
        main.removeCallbacks(countdown)
        countdownUntil = 0
    }

    /** Switch voice when the segment's language changes; report (once) when no voice exists. The chosen voice
     *  is used for segments in its language (book default ""); other scripts get the language's default voice. */
    private fun useVoice(lang: String) {
        if (lang == voiceLang) return
        voiceLang = lang
        val chosen = tts.voices.orEmpty().firstOrNull { it.name == voiceName }
        if (chosen != null && (lang.isEmpty() || chosen.locale.language == Locale.forLanguageTag(lang).language)) {
            tts.voice = chosen
            return
        }
        val result = tts.setLanguage(if (lang.isEmpty()) defaultLocale else Locale.forLanguageTag(lang))
        if (result < TextToSpeech.LANG_AVAILABLE) {
            errors += "no voice for '$lang' ($result), using default"
            tts.language = defaultLocale
        }
    }

    private fun onSynthesized(id: String) {
        inFlight--
        synthStart.remove(id)?.let { synthMs += SystemClock.elapsedRealtime() - it }
        // Some engines report success but write only a WAV header (e.g. voice data not downloaded).
        if (File(dir, "$id.wav").length() <= WAV_HEADER_BYTES) {
            errors += "empty audio for $id (voice '$voiceLang' missing data?)"
            fill()
            return
        }
        val item = MediaItem.Builder()
            .setMediaId(id)
            .setUri(Uri.fromFile(File(dir, "$id.wav")))
            .setMediaMetadata(
                // Lock screen (Figma 3.41c): chapter, book, cover.
                MediaMetadata.Builder()
                    .setTitle(chapters[id]?.let { c -> RustTts.chapterTitle(c).ifEmpty { null } } ?: texts[id])
                    .setArtist(bookTitle)
                    .setArtworkUri(cover)
                    .build()
            )
            .build()
        player.addMediaItem(item)
        when (player.playbackState) {
            Player.STATE_IDLE -> {
                // Prime ~PRIME_CHARS of speech first: short opening lines ("Chapter 1.", a title)
                // would otherwise finish before the next segment is synthesized and leave a gap.
                val readyChars = (0 until player.mediaItemCount).sumOf { texts[player.getMediaItemAt(it).mediaId]?.length ?: 0 }
                val bufferFull = player.mediaItemCount >= AHEAD // fill() won't add more: start now or never
                if (readyChars >= PRIME_CHARS || bufferFull || (finished && inFlight == 0)) {
                    player.prepare()
                    // `paused`, not just `startPaused`: Pause can land while the opening lines are still priming.
                    player.playWhenReady = !startPaused && !paused
                    startPaused = false
                }
            }
            Player.STATE_ENDED -> { // ran dry: resume on the item that just arrived
                if (underrunAt > 0) gapMs += SystemClock.elapsedRealtime() - underrunAt
                underrunAt = 0
                player.seekTo(player.mediaItemCount - 1, 0)
                if (!paused) player.play()
            }
        }
        fill()
    }

    companion object {
        const val ACTION_START = "app.booktale.tts.START"
        private const val AHEAD = 3
        private const val COUNTDOWN_MS = 3000L
        private const val WAV_HEADER_BYTES = 44L
        private const val PRIME_CHARS = 150
        private val SKIPS = listOf(
            Player.COMMAND_SEEK_TO_NEXT, Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
            Player.COMMAND_SEEK_TO_PREVIOUS, Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
        )

        fun voiceList(tts: TextToSpeech): List<Map<String, Any>> = tts.voices.orEmpty()
            .filter { !it.features.contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED) }
            .sortedWith(compareBy({ it.locale.toLanguageTag() }, { it.name }))
            .map {
                mapOf(
                    "name" to it.name,
                    "lang" to it.locale.toLanguageTag(),
                    // In English, like the rest of the app for now.
                    "language" to it.locale.getDisplayLanguage(Locale.ENGLISH),
                    "network" to it.isNetworkConnectionRequired,
                )
            }

        /** Running service, for the spike's debug channel calls. */
        var instance: TtsService? = null
            private set
    }
}
